"""Deterministic trip and charging session synthesizers from C10 telemetry frames."""

from __future__ import annotations

from .models import VehicleStatusResponse
from .storage import TelemetryStore


def _soc_value(status: VehicleStatusResponse) -> float | None:
    if status.battery.precise_soc is not None:
        return float(status.battery.precise_soc)
    if status.battery.soc is not None:
        return float(status.battery.soc)
    return None


class TripSessionEngine:
    """Opens, updates, and closes trip records from sequential non-stale telemetry frames."""

    def __init__(self, *, battery_usable_kwh: float = 69.9, min_trip_km: float = 0.3) -> None:
        self.battery_usable_kwh = battery_usable_kwh
        self.min_trip_km = min_trip_km

    def ingest(self, snapshot: VehicleStatusResponse, store: TelemetryStore) -> str | None:
        if snapshot.freshness.is_stale:
            return None
        frame_ts = snapshot.freshness.collect_time_utc or snapshot.polled_at_utc
        last_ts = store.kv_get("trip_engine_last_frame")
        if last_ts and frame_ts == last_ts:
            return None

        prev_odo = store.kv_get("trip_engine_last_odo")
        cur_odo = snapshot.driving.odometer_km
        cur_soc = _soc_value(snapshot)
        speed = snapshot.driving.speed_kmh or 0.0
        moving = snapshot.driving.ignition_on3 or speed > 1.0
        odo_jumped = (
            cur_odo is not None
            and isinstance(prev_odo, (int, float))
            and (cur_odo - float(prev_odo)) >= 0.4
        )
        parked = not snapshot.driving.ignition_on3 and speed <= 0.5

        store.kv_set("trip_engine_last_frame", frame_ts)
        if cur_odo is not None:
            store.kv_set("trip_engine_last_odo", cur_odo)

        open_trip = store.get_open_trip()
        action: str | None = None

        if open_trip is None:
            if moving or odo_jumped:
                start_odo = float(prev_odo) if (odo_jumped and isinstance(prev_odo, (int, float))) else cur_odo
                trip_id = store.open_trip(
                    started_at_utc=frame_ts,
                    start_odometer_km=start_odo,
                    start_soc=cur_soc,
                    start_lat=snapshot.location.lat,
                    start_lon=snapshot.location.lon,
                    label="Active Drive" if moving else "Recorded Drive",
                )
                if odo_jumped and cur_odo is not None and start_odo is not None:
                    dist = round(max(0.0, cur_odo - start_odo), 1)
                    store.update_trip(
                        trip_id,
                        end_odometer_km=cur_odo,
                        distance_km=dist,
                        end_soc=cur_soc,
                        end_lat=snapshot.location.lat,
                        end_lon=snapshot.location.lon,
                    )
                action = "trip_opened"
                if parked and odo_jumped:
                    # Single-poll odometer jump while already parked: finalize cleanly.
                    dist = round(max(0.0, (cur_odo or 0.0) - (start_odo or 0.0)), 1)
                    if dist < self.min_trip_km:
                        store.delete_trip(trip_id)
                        return "trip_discarded"
                    store.update_trip(
                        trip_id,
                        status="closed",
                        ended_at_utc=frame_ts,
                        label="Recorded Drive",
                    )
                    return "trip_closed"
            return action

        # Update existing open trip
        trip_id = int(open_trip["id"])
        start_odo = open_trip["start_odometer_km"]
        end_odo = cur_odo if cur_odo is not None else open_trip["end_odometer_km"]
        distance_km = open_trip["distance_km"] or 0.0
        if start_odo is not None and end_odo is not None:
            distance_km = round(max(0.0, float(end_odo) - float(start_odo)), 1)

        start_soc = open_trip["start_soc"]
        end_soc = cur_soc if cur_soc is not None else open_trip["end_soc"]
        energy_used = open_trip["energy_used_kwh"] or 0.0
        if start_soc is not None and end_soc is not None:
            energy_used = round(max(0.0, (float(start_soc) - float(end_soc)) / 100.0 * self.battery_usable_kwh), 2)

        eff = round((energy_used / distance_km) * 100.0, 1) if distance_km >= 0.5 else None

        if parked:
            if distance_km < self.min_trip_km:
                store.delete_trip(trip_id)
                return "trip_discarded"
            store.update_trip(
                trip_id,
                status="closed",
                ended_at_utc=frame_ts,
                end_odometer_km=end_odo,
                distance_km=distance_km,
                end_soc=end_soc,
                energy_used_kwh=energy_used,
                efficiency_kwh_per_100km=eff,
                end_lat=snapshot.location.lat if snapshot.location.lat is not None else open_trip["end_lat"],
                end_lon=snapshot.location.lon if snapshot.location.lon is not None else open_trip["end_lon"],
                label="Recorded Drive",
            )
            return "trip_closed"

        store.update_trip(
            trip_id,
            end_odometer_km=end_odo,
            distance_km=distance_km,
            end_soc=end_soc,
            energy_used_kwh=energy_used,
            efficiency_kwh_per_100km=eff,
            end_lat=snapshot.location.lat if snapshot.location.lat is not None else open_trip["end_lat"],
            end_lon=snapshot.location.lon if snapshot.location.lon is not None else open_trip["end_lon"],
        )
        return "trip_updated"


class ChargeSessionEngine:
    """Tracks AC/DC charging sessions, peak power, kWh delivered, and NZD cost estimates."""

    def __init__(
        self,
        *,
        battery_usable_kwh: float = 69.9,
        home_ac_nzd_per_kwh: float = 0.15,
        public_dc_nzd_per_kwh: float = 0.75,
    ) -> None:
        self.battery_usable_kwh = battery_usable_kwh
        self.home_ac_nzd_per_kwh = home_ac_nzd_per_kwh
        self.public_dc_nzd_per_kwh = public_dc_nzd_per_kwh

    def _cost(self, charge_type: str, energy_kwh: float) -> float:
        rate = self.public_dc_nzd_per_kwh if charge_type == "DC" else self.home_ac_nzd_per_kwh
        return round(energy_kwh * rate, 2)

    def ingest(self, snapshot: VehicleStatusResponse, store: TelemetryStore) -> str | None:
        if snapshot.freshness.is_stale:
            return None
        frame_ts = snapshot.freshness.collect_time_utc or snapshot.polled_at_utc
        last_ts = store.kv_get("charge_engine_last_frame")
        if last_ts and frame_ts == last_ts:
            return None
        store.kv_set("charge_engine_last_frame", frame_ts)

        cur_soc = _soc_value(snapshot)
        state = snapshot.battery.charger_state
        is_charging = state in ("ac", "dc")
        open_chg = store.get_open_charge()

        if open_chg is None:
            if is_charging:
                ctype = "DC" if state == "dc" else "AC"
                store.open_charge(
                    started_at_utc=frame_ts,
                    charge_type=ctype,
                    start_soc=cur_soc,
                    peak_kw=round(snapshot.battery.power_kw, 1),
                    charge_limit_percent=snapshot.battery.charge_limit_percent,
                    location_label="Public DC Fast Charger" if ctype == "DC" else "Home Wallbox · AC",
                )
                return "charge_opened"
            return None

        charge_id = int(open_chg["id"])
        ctype = "DC" if (state == "dc" or open_chg["charge_type"] == "DC") else "AC"
        peak_kw = round(max(float(open_chg["peak_kw"] or 0.0), float(snapshot.battery.power_kw or 0.0)), 1)
        start_soc = open_chg["start_soc"]
        end_soc = cur_soc if cur_soc is not None else open_chg["end_soc"]
        energy_kwh = float(open_chg["energy_kwh"] or 0.0)
        if start_soc is not None and end_soc is not None:
            energy_kwh = round(max(0.0, (float(end_soc) - float(start_soc)) / 100.0 * self.battery_usable_kwh), 2)
        cost_nzd = self._cost(ctype, energy_kwh)
        limit_pct = snapshot.battery.charge_limit_percent or open_chg["charge_limit_percent"]
        location_label = "Public DC Fast Charger" if ctype == "DC" else "Home Wallbox · AC"

        if not is_charging or snapshot.battery.charge_state_raw == 2:
            store.update_charge(
                charge_id,
                status="closed",
                ended_at_utc=frame_ts,
                charge_type=ctype,
                end_soc=end_soc,
                energy_kwh=energy_kwh,
                peak_kw=peak_kw,
                charge_limit_percent=limit_pct,
                cost_nzd=cost_nzd,
                location_label=location_label,
            )
            return "charge_closed"

        store.update_charge(
            charge_id,
            charge_type=ctype,
            end_soc=end_soc,
            energy_kwh=energy_kwh,
            peak_kw=peak_kw,
            charge_limit_percent=limit_pct,
            cost_nzd=cost_nzd,
            location_label=location_label,
        )
        return "charge_updated"
