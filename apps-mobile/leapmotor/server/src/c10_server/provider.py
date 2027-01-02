"""Vehicle data/control providers: live leapmotor-api cloud wrapper and stateful demo simulator."""

from __future__ import annotations

from datetime import date, datetime, timedelta, timezone
import threading
from typing import Any, Literal, Protocol

from .pinning import pin_session
from .config import ServerConfig, clamped_api_timezones, format_nz, mask_vin, to_utc_iso
from .models import (
    BatteryDTO,
    CapabilitiesDTO,
    ChargerState,
    ClimateDTO,
    DrivingDTO,
    FreshnessDTO,
    LocationDTO,
    SecurityDTO,
    TiresDTO,
    VehicleStatusResponse,
    VehicleSummary,
)
from .storage import TelemetryStore


class ProviderError(RuntimeError):
    """Raised when a vehicle provider fails a read or remote command."""

    def __init__(self, message: str, *, status_code: int = 502) -> None:
        super().__init__(message)
        self.status_code = status_code


class VehicleProvider(Protocol):
    mode: Literal["live", "demo"]

    def fetch_status(self) -> VehicleStatusResponse: ...
    def sync_cloud_history(self, store: TelemetryStore) -> dict[str, Any]: ...
    def lock(self) -> dict[str, Any]: ...
    def unlock(self) -> dict[str, Any]: ...
    def boot(self, action: Literal["open", "close"]) -> dict[str, Any]: ...
    def set_charge_limit(self, percent: int) -> dict[str, Any]: ...
    def charge(self, action: Literal["start", "stop", "unlock_plug"]) -> dict[str, Any]: ...
    def climate(self, active: bool, target_temp_c: int | None = 21) -> dict[str, Any]: ...
    def quick_climate(self, mode: Literal["cool", "heat"], target_temp_c: int = 21) -> dict[str, Any]: ...


def _kpa_to_psi(kpa: float | None) -> float | None:
    if kpa is None:
        return None
    return round(float(kpa) * 0.1450377, 1)


def _classify_charger(
    charge_state_raw: int | None,
    ac_input: int | None,
    dc_input: int | None,
) -> ChargerState:
    if charge_state_raw == 1:
        return "dc" if dc_input == 1 else "ac"
    if ac_input == 1 or dc_input == 1 or charge_state_raw in (2, 6):
        return "plugged"
    return "unplugged"


def _build_freshness(collect_dt: datetime | None, stale_after_minutes: int) -> FreshnessDTO:
    if collect_dt is None:
        return FreshnessDTO(
            collect_time_utc=None,
            collect_time_nz="unknown",
            age_seconds=None,
            is_stale=True,
            warning="Vehicle telemetry frame timestamp is missing.",
        )
    if collect_dt.tzinfo is None:
        collect_dt = collect_dt.replace(tzinfo=timezone.utc)
    now = datetime.now(timezone.utc)
    age_s = max(0, int((now - collect_dt.astimezone(timezone.utc)).total_seconds()))
    is_stale = age_s > stale_after_minutes * 60
    warning = None
    if is_stale:
        mins = round(age_s / 60, 1)
        warning = (
            f"Car T-Box telemetry is stale ({mins} min old, last frame {format_nz(collect_dt)}). "
            "Check 4G connectivity on the C10 before trusting live actions."
        )
    return FreshnessDTO(
        collect_time_utc=to_utc_iso(collect_dt),
        collect_time_nz=format_nz(collect_dt),
        age_seconds=age_s,
        is_stale=is_stale,
        warning=warning,
    )


def _as_int_enum(val: Any) -> int | None:
    if val is None:
        return None
    return int(getattr(val, "value", val))


class LiveLeapmotorProvider:
    """Thread-safe wrapper around leapmotor-api with HemisphereGuard persistence & NZDT fix."""

    mode: Literal["live", "demo"] = "live"

    def __init__(self, config: ServerConfig, store: TelemetryStore) -> None:
        self.config = config
        self.store = store
        self._op_lock = threading.Lock()
        self._client: Any | None = None
        self._vehicle: Any | None = None
        self._guard: Any | None = None

    def _validate_creds(self) -> None:
        missing = []
        if not self.config.username:
            missing.append("LEAPMOTOR_USERNAME")
        if not self.config.password:
            missing.append("LEAPMOTOR_PASSWORD")
        if not self.config.cert_path.is_file():
            missing.append(f"cert file ({self.config.cert_path})")
        if not self.config.key_path.is_file():
            missing.append(f"key file ({self.config.key_path})")
        if missing:
            raise ProviderError(
                f"Live mode missing required config: {', '.join(missing)}.",
                status_code=503,
            )

    def _ensure_session(self) -> tuple[Any, Any]:
        if self._client is not None and self._vehicle is not None:
            return self._client, self._vehicle
        self._validate_creds()
        try:
            from leapmotor_api import HemisphereGuard, LeapmotorApiClient, LeapmotorAuthError
        except ImportError as exc:
            raise ProviderError(f"leapmotor-api unavailable: {exc}", status_code=500) from exc

        saved_guard = self.store.kv_get("hemisphere_guard")
        self._guard = HemisphereGuard(state=saved_guard if isinstance(saved_guard, dict) else None)

        client = LeapmotorApiClient(
            username=self.config.username or "",
            password=self.config.password or "",
            app_cert_path=self.config.cert_path,
            app_key_path=self.config.key_path,
            operation_password=self.config.operation_password,
            base_url=self.config.base_url,
            hemisphere_guard=self._guard,
        )
        pin_session(client.session, self.config.base_url, self.config.server_pins)
        try:
            client.login()
            vehicles = client.get_vehicle_list()
        except LeapmotorAuthError as exc:
            raise ProviderError(f"Leapmotor login failed: {exc}", status_code=502) from exc
        except Exception as exc:
            raise ProviderError(f"Leapmotor cloud error: {exc}", status_code=502) from exc

        if not vehicles:
            raise ProviderError("No vehicles found on this Leapmotor account.", status_code=404)

        selected = None
        if self.config.vin:
            for v in vehicles:
                if str(v.vin).upper() == self.config.vin.upper():
                    selected = v
                    break
        self._vehicle = selected or vehicles[0]
        self._client = client
        return self._client, self._vehicle

    def _call_with_reauth(self, fn: Any) -> Any:
        from leapmotor_api import LeapmotorApiError, LeapmotorAuthError

        client, vehicle = self._ensure_session()
        try:
            return fn(client, vehicle)
        except LeapmotorAuthError:
            self._client = None
            client, vehicle = self._ensure_session()
            try:
                return fn(client, vehicle)
            except LeapmotorAuthError as exc:
                raise ProviderError(f"Leapmotor auth failed after retry: {exc}", status_code=502) from exc
        except LeapmotorApiError as exc:
            raise ProviderError(f"Leapmotor API error: {exc}", status_code=502) from exc
        except Exception as exc:
            raise ProviderError(f"Leapmotor request failed: {exc}", status_code=502) from exc

    def _require_pin(self) -> None:
        if not self.config.operation_password:
            raise ProviderError(
                "LEAPMOTOR_PIN is required for remote vehicle control commands.",
                status_code=400,
            )

    def fetch_status(self) -> VehicleStatusResponse:
        with self._op_lock:
            vehicle_ref: list[Any] = []

            def _do(client: Any, vehicle: Any) -> Any:
                vehicle_ref.append(vehicle)
                return client.get_vehicle_status(vehicle)

            raw = self._call_with_reauth(_do)
            vehicle = vehicle_ref[-1]
            if self._guard is not None:
                self.store.kv_set("hemisphere_guard", self._guard.export_state())

            bat = raw.battery
            doors = raw.doors
            clim = raw.climate
            tires = raw.tires
            drv = raw.driving
            loc = raw.location
            ign = raw.ignition
            sec = raw.security

            charge_raw = _as_int_enum(bat.charge_state)
            ac_in = _as_int_enum(bat.ac_input_slow_charge)
            dc_in = _as_int_enum(bat.dc_input_fast_charge)
            charger_state = _classify_charger(charge_raw, ac_in, dc_in)

            voltage = float(bat.battery_voltage) if bat.battery_voltage is not None else None
            current = float(bat.battery_current) if bat.battery_current is not None else None
            power_kw = 0.0
            if charger_state in ("ac", "dc") and voltage is not None and current is not None:
                power_kw = round(abs(voltage * current) / 1000.0, 1)

            cached_limit = self.store.kv_get("charge_limit_percent", 90)
            limit_pct = int(bat.charge_plan.soc_setting) if (bat.charge_plan and bat.charge_plan.soc_setting) else int(cached_limit)
            self.store.kv_set("charge_limit_percent", limit_pct)

            fl_kpa = float(tires.front_left_kpa) if tires.front_left_kpa is not None else None
            fr_kpa = float(tires.front_right_kpa) if tires.front_right_kpa is not None else None
            rl_kpa = float(tires.rear_left_kpa) if tires.rear_left_kpa is not None else None
            rr_kpa = float(tires.rear_right_kpa) if tires.rear_right_kpa is not None else None
            tire_states = [
                _as_int_enum(tires.front_left_state),
                _as_int_enum(tires.front_right_state),
                _as_int_enum(tires.rear_left_state),
                _as_int_enum(tires.rear_right_state),
            ]
            all_tires_ok = all(s in (None, 0) for s in tire_states)

            doors_open = any(
                _as_int_enum(d) == 1
                for d in (
                    doors.lbcm_driver_door_status,
                    doors.rbcm_driver_door_status,
                    doors.lbcm_left_rear_door_status,
                    doors.rbcm_right_rear_door_status,
                )
            )
            freshness = _build_freshness(raw.collect_time, self.config.stale_after_minutes)
            can_write = bool(self.config.operation_password)
            cap_reason = None if can_write else "Set LEAPMOTOR_PIN in server environment to enable remote commands."

            return VehicleStatusResponse(
                mode="live",
                polled_at_utc=to_utc_iso(datetime.now(timezone.utc)) or "",
                vehicle=VehicleSummary(
                    vin_masked=mask_vin(vehicle.vin),
                    nickname=vehicle.vehicle_nickname or vehicle.car_type or "Leapmotor C10",
                    car_type=vehicle.car_type,
                    paint_color="jadeGreen",
                ),
                battery=BatteryDTO(
                    soc=bat.soc,
                    precise_soc=float(bat.precise_soc) if bat.precise_soc is not None else None,
                    range_km=bat.expected_mileage,
                    charge_limit_percent=limit_pct,
                    charger_state=charger_state,
                    charge_state_raw=charge_raw,
                    power_kw=power_kw,
                    remain_minutes=bat.charge_remain_time,
                    voltage_v=voltage,
                    current_a=current,
                    healthy_charge=(_as_int_enum(bat.healthy_charge_enabled) == 1)
                    if bat.healthy_charge_enabled is not None
                    else None,
                ),
                security=SecurityDTO(
                    locked=(_as_int_enum(doors.driver_door_lock_status) == 1),
                    boot_open=(_as_int_enum(doors.bbcm_back_door_status) == 1),
                    doors_open=doors_open,
                    sentry_mode=(_as_int_enum(sec.sentry_mode) == 1) if sec.sentry_mode is not None else None,
                ),
                climate=ClimateDTO(
                    active=(_as_int_enum(clim.ac_switch) == 1),
                    interior_temp_c=float(clim.interior_temp) if clim.interior_temp is not None else None,
                    outdoor_temp_c=float(clim.outdoor_temp) if clim.outdoor_temp is not None else None,
                    target_temp_c=float(clim.ac_setting) if clim.ac_setting is not None else None,
                ),
                tires=TiresDTO(
                    fl_kpa=fl_kpa,
                    fr_kpa=fr_kpa,
                    rl_kpa=rl_kpa,
                    rr_kpa=rr_kpa,
                    fl_psi=_kpa_to_psi(fl_kpa),
                    fr_psi=_kpa_to_psi(fr_kpa),
                    rl_psi=_kpa_to_psi(rl_kpa),
                    rr_psi=_kpa_to_psi(rr_kpa),
                    all_ok=all_tires_ok,
                ),
                driving=DrivingDTO(
                    odometer_km=float(drv.total_mileage) if drv.total_mileage is not None else None,
                    speed_kmh=float(drv.speed) if drv.speed is not None else None,
                    ignition_on3=(_as_int_enum(ign.bcm_key_position_on3) == 1),
                    gear=_as_int_enum(drv.gear_status),
                ),
                location=LocationDTO(
                    lat=float(loc.latitude) if loc.latitude is not None else None,
                    lon=float(loc.longitude) if loc.longitude is not None else None,
                    hemisphere_guarded=True,
                ),
                freshness=freshness,
                capabilities=CapabilitiesDTO(can_write=can_write, reason=cap_reason),
            )

    def sync_cloud_history(self, store: TelemetryStore) -> dict[str, Any]:
        result: dict[str, Any] = {"daily_days": 0, "charge_records": 0, "charge_status": "not_run"}
        with self._op_lock:
            now_utc = datetime.now(timezone.utc)
            start_dt = now_utc - timedelta(days=30)
            try:
                hist = self._call_with_reauth(
                    lambda c, v: c.get_mileage_energy_history(v, start=start_dt, end=now_utc)
                )
                for d in hist.days:
                    store.upsert_daily_mileage(
                        day=d.day,
                        odometer_km=float(d.odometer_km) if d.odometer_km is not None else None,
                        mileage_km=float(d.mileage_km or 0.0),
                        energy_kwh=float(d.energy_kwh or 0.0),
                    )
                result["daily_days"] = len(hist.days)
            except ProviderError as exc:
                result["daily_error"] = str(exc)

            # NZDT clamp: try GMT+00:00 then GMT+12:00 with end_time=today (never GMT+13:00).
            end_d = date.today()
            start_d = end_d - timedelta(days=30)
            errors: list[str] = []
            synced = False
            for tz_candidate in clamped_api_timezones():
                try:
                    page = self._call_with_reauth(
                        lambda c, v, tz=tz_candidate: c.get_charging_daily_detail(
                            v.vin, start_time=start_d, end_time=end_d, timezone=tz, page_num=1, page_size=50
                        )
                    )
                    for rec in page.records:
                        ctype = "DC" if _as_int_enum(rec.charge_type) == 2 else "AC"
                        rate = self.config.public_dc_nzd_per_kwh if ctype == "DC" else self.config.home_ac_nzd_per_kwh
                        kwh = float(rec.energy_kwh or 0.0)
                        s_iso = to_utc_iso(rec.start_ts) or to_utc_iso(now_utc) or ""
                        e_iso = to_utc_iso(rec.end_ts)
                        ext_key = f"cloud:{s_iso}:{ctype}:{kwh:.2f}"
                        store.upsert_cloud_charge(
                            external_key=ext_key,
                            started_at_utc=s_iso,
                            ended_at_utc=e_iso,
                            charge_type=ctype,
                            energy_kwh=kwh,
                            cost_nzd=round(kwh * rate, 2),
                            location_label="Cloud DC Session" if ctype == "DC" else "Cloud AC Session",
                        )
                    result["charge_records"] = len(page.records)
                    result["charge_status"] = f"ok (tz={tz_candidate}, {len(page.records)} records)"
                    synced = True
                    break
                except ProviderError as exc:
                    errors.append(f"{tz_candidate}: {exc}")
            if not synced:
                result["charge_status"] = "failed (" + "; ".join(errors) + ")"
            store.kv_set("cloud_charge_sync_status", result["charge_status"])
        return result

    def lock(self) -> dict[str, Any]:
        self._require_pin()
        with self._op_lock:
            return self._call_with_reauth(lambda c, v: c.lock_vehicle(v.vin))

    def unlock(self) -> dict[str, Any]:
        self._require_pin()
        with self._op_lock:
            return self._call_with_reauth(lambda c, v: c.unlock_vehicle(v.vin))

    def boot(self, action: Literal["open", "close"]) -> dict[str, Any]:
        self._require_pin()
        with self._op_lock:
            return self._call_with_reauth(
                lambda c, v: c.open_trunk(v.vin) if action == "open" else c.close_trunk(v.vin)
            )

    def set_charge_limit(self, percent: int) -> dict[str, Any]:
        self._require_pin()
        with self._op_lock:
            res = self._call_with_reauth(lambda c, v: c.set_charge_limit(v.vin, int(percent)))
            self.store.kv_set("charge_limit_percent", int(percent))
            return res

    def charge(self, action: Literal["start", "stop", "unlock_plug"]) -> dict[str, Any]:
        self._require_pin()
        with self._op_lock:
            if action == "start":
                return self._call_with_reauth(lambda c, v: c.start_charging(v.vin))
            if action == "stop":
                return self._call_with_reauth(lambda c, v: c.stop_charging(v.vin))
            return self._call_with_reauth(lambda c, v: c.unlock_charger(v.vin))

    def climate(self, active: bool, target_temp_c: int | None = 21) -> dict[str, Any]:
        self._require_pin()
        with self._op_lock:
            if not active:
                return self._call_with_reauth(lambda c, v: c.ac_off(v.vin))
            temp_str = str(int(target_temp_c or 21))
            return self._call_with_reauth(lambda c, v: c.ac_on(v.vin, params={"temperature": temp_str}))

    def quick_climate(self, mode: Literal["cool", "heat"], target_temp_c: int = 21) -> dict[str, Any]:
        """Leapmotor quick_cool / quick_heat (fan 7, recirculate) with our target temperature.

        The library presets are 18 C (cool) and 32 C (heat). We override only the
        temperature. Whether the car honours the override in quick mode is unverified.
        """
        self._require_pin()
        params = {"temperature": str(int(target_temp_c))}
        with self._op_lock:
            if mode == "cool":
                return self._call_with_reauth(lambda c, v: c.quick_cool(v.vin, params=params))
            return self._call_with_reauth(lambda c, v: c.quick_heat(v.vin, params=params))


class DemoVehicleProvider:
    """Stateful Wellington C10 simulator enabling full end-to-end API testing without a live T-Box."""

    mode: Literal["live", "demo"] = "demo"

    def __init__(self, config: ServerConfig, store: TelemetryStore) -> None:
        self.config = config
        self.store = store
        self._lock = threading.Lock()
        self._vin_masked = "LFZB****DEMO"
        self._state: dict[str, Any] = {
            "precise_soc": 78.4,
            "range_km": 329,
            "charge_limit_percent": int(store.kv_get("charge_limit_percent", 90)),
            "charger_state": "ac",
            "power_kw": 11.0,
            "remain_minutes": 65,
            "locked": True,
            "boot_open": False,
            "climate_active": False,
            "target_temp_c": 21.0,
            "interior_temp_c": 19.5,
            "outdoor_temp_c": 16.0,
            "odometer_km": 4812.0,
        }
        self._seed_demo_history()

    def _seed_demo_history(self) -> None:
        counts = self.store.counts()
        now = datetime.now(timezone.utc)
        if counts["trips"] == 0:
            self.store.insert_closed_trip(
                started_at_utc=to_utc_iso(now - timedelta(hours=3, minutes=24)) or "",
                ended_at_utc=to_utc_iso(now - timedelta(hours=3)) or "",
                start_odometer_km=4793.6,
                end_odometer_km=4812.0,
                distance_km=18.4,
                start_soc=83.0,
                end_soc=78.4,
                energy_used_kwh=3.22,
                efficiency_kwh_per_100km=17.5,
                start_lat=-41.2127,
                start_lon=174.9080,
                end_lat=-41.2865,
                end_lon=174.7762,
                label="Lower Hutt → Wellington CBD",
                source="local_poller",
            )
            self.store.insert_closed_trip(
                started_at_utc=to_utc_iso(now - timedelta(days=1, hours=2)) or "",
                ended_at_utc=to_utc_iso(now - timedelta(days=1, hours=1, minutes=41)) or "",
                start_odometer_km=4779.4,
                end_odometer_km=4793.6,
                distance_km=14.2,
                start_soc=86.5,
                end_soc=83.0,
                energy_used_kwh=2.45,
                efficiency_kwh_per_100km=17.3,
                start_lat=-41.2865,
                start_lon=174.7762,
                end_lat=-41.2244,
                end_lon=174.8819,
                label="Wellington CBD → Petone",
                source="local_poller",
            )
        if counts["charges"] == 0:
            self.store.insert_closed_charge(
                external_key="demo:home-ac-1",
                started_at_utc=to_utc_iso(now - timedelta(hours=10)) or "",
                ended_at_utc=to_utc_iso(now - timedelta(hours=6)) or "",
                charge_type="AC",
                start_soc=24.0,
                end_soc=90.0,
                energy_kwh=46.13,
                peak_kw=11.0,
                charge_limit_percent=90,
                cost_nzd=round(46.13 * self.config.home_ac_nzd_per_kwh, 2),
                location_label="Home Wallbox · 11 kW AC",
                source="local_poller",
            )
            self.store.insert_closed_charge(
                external_key="demo:chargenet-dc-1",
                started_at_utc=to_utc_iso(now - timedelta(days=3)) or "",
                ended_at_utc=to_utc_iso(now - timedelta(days=3) + timedelta(minutes=34)) or "",
                charge_type="DC",
                start_soc=18.0,
                end_soc=85.0,
                energy_kwh=46.83,
                peak_kw=84.5,
                charge_limit_percent=90,
                cost_nzd=round(46.83 * self.config.public_dc_nzd_per_kwh, 2),
                location_label="ChargeNet Kaiwharawhara DC",
                source="local_poller",
            )
        if counts["daily_mileage"] == 0:
            for days_ago, km, kwh in ((1, 32.6, 5.1), (2, 64.8, 11.4), (3, 27.5, 3.8)):
                d_str = (date.today() - timedelta(days=days_ago)).isoformat()
                self.store.upsert_daily_mileage(d_str, 4812.0 - days_ago * 30.0, km, kwh)
        if not self.store.kv_get("cloud_charge_sync_status"):
            self.store.kv_set("cloud_charge_sync_status", "demo_mode (seeded Wellington sessions)")
        if not self.store.kv_get("ruc_config"):
            self.store.kv_set(
                "ruc_config",
                {
                    "plate": "C10EV",
                    "licensed_to_km": 5200,
                    "block_start_km": 200,
                    "warn_km": 500,
                    "critical_km": 150,
                    "rate_per_1000km_nzd": 76.0,
                    "admin_fee_nzd": 12.44,
                },
            )
        if counts["ruc_purchases"] == 0:
            self.store.insert_ruc_purchase(
                units_1000km=5,
                start_km=200,
                end_km=5200,
                cost_nzd=380.0,
                admin_fee_nzd=12.44,
                licence_number="NZTA-DEMO-5K",
                source="demo",
                notes="Initial 5,000 km demo EV RUC licence",
                purchased_at_utc=to_utc_iso(now - timedelta(days=45)) or "",
            )

    def fetch_status(self) -> VehicleStatusResponse:
        with self._lock:
            now = datetime.now(timezone.utc)
            now_iso = to_utc_iso(now) or ""
            s = self._state
            cs: ChargerState = s["charger_state"]
            charge_raw = 1 if cs in ("ac", "dc") else (6 if cs == "plugged" else 0)
            return VehicleStatusResponse(
                mode="demo",
                polled_at_utc=now_iso,
                vehicle=VehicleSummary(
                    vin_masked=self._vin_masked,
                    nickname="C10 Demo (Wellington)",
                    car_type="C10",
                    paint_color="jadeGreen",
                ),
                battery=BatteryDTO(
                    soc=round(s["precise_soc"]),
                    precise_soc=s["precise_soc"],
                    range_km=s["range_km"],
                    charge_limit_percent=s["charge_limit_percent"],
                    charger_state=cs,
                    charge_state_raw=charge_raw,
                    power_kw=s["power_kw"],
                    remain_minutes=s["remain_minutes"],
                    voltage_v=392.4,
                    current_a=28.0 if cs == "ac" else (215.0 if cs == "dc" else 0.0),
                    healthy_charge=(s["charge_limit_percent"] <= 90),
                ),
                security=SecurityDTO(
                    locked=s["locked"],
                    boot_open=s["boot_open"],
                    doors_open=False,
                    sentry_mode=False,
                ),
                climate=ClimateDTO(
                    active=s["climate_active"],
                    interior_temp_c=s["target_temp_c"] if s["climate_active"] else s["interior_temp_c"],
                    outdoor_temp_c=s["outdoor_temp_c"],
                    target_temp_c=s["target_temp_c"],
                ),
                tires=TiresDTO(
                    fl_kpa=250.0,
                    fr_kpa=250.0,
                    rl_kpa=250.0,
                    rr_kpa=250.0,
                    fl_psi=36.3,
                    fr_psi=36.3,
                    rl_psi=36.3,
                    rr_psi=36.3,
                    all_ok=True,
                ),
                driving=DrivingDTO(
                    odometer_km=s["odometer_km"],
                    speed_kmh=0.0,
                    ignition_on3=False,
                    gear=0,
                ),
                location=LocationDTO(lat=-41.2127, lon=174.9080, hemisphere_guarded=True),
                freshness=FreshnessDTO(
                    collect_time_utc=now_iso,
                    collect_time_nz=format_nz(now),
                    age_seconds=0,
                    is_stale=False,
                    warning=None,
                ),
                capabilities=CapabilitiesDTO(can_write=True, reason=None),
            )

    def sync_cloud_history(self, store: TelemetryStore) -> dict[str, Any]:
        status = "demo_mode (seeded Wellington sessions)"
        store.kv_set("cloud_charge_sync_status", status)
        return {"daily_days": 3, "charge_records": 2, "charge_status": status}

    def lock(self) -> dict[str, Any]:
        with self._lock:
            self._state["locked"] = True
        return {"demo": True, "locked": True}

    def unlock(self) -> dict[str, Any]:
        with self._lock:
            self._state["locked"] = False
        return {"demo": True, "locked": False}

    def boot(self, action: Literal["open", "close"]) -> dict[str, Any]:
        with self._lock:
            self._state["boot_open"] = action == "open"
        return {"demo": True, "boot_open": self._state["boot_open"]}

    def set_charge_limit(self, percent: int) -> dict[str, Any]:
        with self._lock:
            self._state["charge_limit_percent"] = int(percent)
            self.store.kv_set("charge_limit_percent", int(percent))
        return {"demo": True, "charge_limit_percent": int(percent)}

    def charge(self, action: Literal["start", "stop", "unlock_plug"]) -> dict[str, Any]:
        with self._lock:
            if action == "start":
                self._state["charger_state"] = "ac"
                self._state["power_kw"] = 11.0
                self._state["remain_minutes"] = 65
            elif action == "stop":
                if self._state["charger_state"] != "unplugged":
                    self._state["charger_state"] = "plugged"
                self._state["power_kw"] = 0.0
                self._state["remain_minutes"] = None
            elif action == "unlock_plug":
                self._state["charger_state"] = "unplugged"
                self._state["power_kw"] = 0.0
                self._state["remain_minutes"] = None
        return {"demo": True, "charger_state": self._state["charger_state"]}

    def climate(self, active: bool, target_temp_c: int | None = 21) -> dict[str, Any]:
        with self._lock:
            self._state["climate_active"] = bool(active)
            if target_temp_c is not None:
                self._state["target_temp_c"] = float(target_temp_c)
        return {"demo": True, "climate_active": self._state["climate_active"]}

    def quick_climate(self, mode: Literal["cool", "heat"], target_temp_c: int = 21) -> dict[str, Any]:
        with self._lock:
            self._state["climate_active"] = True
            self._state["target_temp_c"] = float(target_temp_c)
        return {"demo": True, "quick_climate": mode, "target_temp_c": target_temp_c}
