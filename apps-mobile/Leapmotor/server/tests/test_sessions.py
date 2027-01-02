"""Tests for trip/charge session synthesizers and NZDT timezone clamping."""

from __future__ import annotations

from datetime import datetime, timezone
from pathlib import Path

from c10_server.config import NZ_TZ, clamped_api_timezones
from c10_server.models import (
    BatteryDTO,
    CapabilitiesDTO,
    ClimateDTO,
    DrivingDTO,
    FreshnessDTO,
    LocationDTO,
    SecurityDTO,
    TiresDTO,
    VehicleStatusResponse,
    VehicleSummary,
)
from c10_server.sessions import ChargeSessionEngine, TripSessionEngine
from c10_server.storage import TelemetryStore


def _frame(
    ts: str,
    *,
    soc: float = 80.0,
    odo: float = 4800.0,
    speed: float = 0.0,
    on3: bool = False,
    charger: str = "unplugged",
    charge_raw: int = 0,
    power_kw: float = 0.0,
    stale: bool = False,
    limit: int = 90,
) -> VehicleStatusResponse:
    return VehicleStatusResponse(
        mode="live",
        polled_at_utc=ts,
        vehicle=VehicleSummary(vin_masked="LFZB****1455"),
        battery=BatteryDTO(
            soc=round(soc),
            precise_soc=soc,
            range_km=round(soc * 4.2),
            charge_limit_percent=limit,
            charger_state=charger,  # type: ignore[arg-type]
            charge_state_raw=charge_raw,
            power_kw=power_kw,
        ),
        security=SecurityDTO(locked=True, boot_open=False, doors_open=False),
        climate=ClimateDTO(active=False, interior_temp_c=19.5),
        tires=TiresDTO(all_ok=True),
        driving=DrivingDTO(odometer_km=odo, speed_kmh=speed, ignition_on3=on3),
        location=LocationDTO(lat=-41.21, lon=174.91, hemisphere_guarded=True),
        freshness=FreshnessDTO(
            collect_time_utc=ts,
            collect_time_nz=ts,
            age_seconds=90000 if stale else 5,
            is_stale=stale,
            warning="stale" if stale else None,
        ),
        capabilities=CapabilitiesDTO(can_write=True),
    )


def test_nzdt_timezone_clamp_never_emits_gmt_plus_13() -> None:
    summer_nzdt = datetime(2026, 12, 20, 9, 0, tzinfo=NZ_TZ)
    winter_nzst = datetime(2026, 7, 15, 9, 0, tzinfo=NZ_TZ)

    nzdt_candidates = clamped_api_timezones(summer_nzdt)
    assert "GMT+13:00" not in nzdt_candidates
    assert nzdt_candidates == ["GMT+00:00", "GMT+12:00"]

    nzst_candidates = clamped_api_timezones(winter_nzst)
    assert nzst_candidates == ["GMT+12:00", "GMT+00:00"]


def test_trip_engine_synthesizes_trip_and_skips_stale_and_duplicates(tmp_path: Path) -> None:
    store = TelemetryStore(tmp_path / "test.db")
    engine = TripSessionEngine(battery_usable_kwh=69.9, min_trip_km=0.3)

    # Stale frame must never open a trip
    assert engine.ingest(_frame("2026-12-05T00:00:00Z", on3=True, speed=50.0, stale=True), store) is None
    assert store.list_trips() == []

    # Open trip on ignition ON3 + moving
    assert engine.ingest(_frame("2026-12-20T08:00:00Z", soc=84.0, odo=4800.0, speed=42.0, on3=True), store) == "trip_opened"
    # Duplicate frame timestamp is ignored
    assert engine.ingest(_frame("2026-12-20T08:00:00Z", soc=83.0, odo=4805.0, speed=50.0, on3=True), store) is None
    # Mid-drive update
    assert engine.ingest(_frame("2026-12-20T08:10:00Z", soc=81.5, odo=4810.0, speed=60.0, on3=True), store) == "trip_updated"
    # Parked close
    assert engine.ingest(_frame("2026-12-20T08:20:00Z", soc=79.0, odo=4818.4, speed=0.0, on3=False), store) == "trip_closed"

    trips = store.list_trips()
    assert len(trips) == 1
    t = trips[0]
    assert t.status == "closed"
    assert t.distance_km == 18.4
    assert t.energy_used_kwh == round((84.0 - 79.0) / 100.0 * 69.9, 2)
    assert t.efficiency_kwh_per_100km == round((t.energy_used_kwh / 18.4) * 100.0, 1)
    store.close()


def test_trip_engine_discards_micro_noise_trips(tmp_path: Path) -> None:
    store = TelemetryStore(tmp_path / "noise.db")
    engine = TripSessionEngine(min_trip_km=0.3)

    assert engine.ingest(_frame("2026-12-20T09:00:00Z", odo=4800.0, on3=True), store) == "trip_opened"
    assert engine.ingest(_frame("2026-12-20T09:02:00Z", odo=4800.1, on3=False), store) == "trip_discarded"
    assert store.list_trips() == []
    store.close()


def test_charge_engine_tracks_dc_peak_cost_and_cloud_dedupe(tmp_path: Path) -> None:
    store = TelemetryStore(tmp_path / "chg.db")
    engine = ChargeSessionEngine(battery_usable_kwh=69.9, home_ac_nzd_per_kwh=0.15, public_dc_nzd_per_kwh=0.75)

    assert engine.ingest(_frame("2026-12-20T10:00:00Z", soc=20.0, charger="dc", charge_raw=1, power_kw=62.0), store) == "charge_opened"
    assert engine.ingest(_frame("2026-12-20T10:15:00Z", soc=50.0, charger="dc", charge_raw=1, power_kw=84.5), store) == "charge_updated"
    assert engine.ingest(_frame("2026-12-20T10:35:00Z", soc=80.0, charger="plugged", charge_raw=2, power_kw=0.0), store) == "charge_closed"

    charges = store.list_charges()
    assert len(charges) == 1
    c = charges[0]
    assert c.charge_type == "DC"
    assert c.peak_kw == 84.5
    assert c.energy_kwh == round(0.60 * 69.9, 2)
    assert c.cost_nzd == round(c.energy_kwh * 0.75, 2)

    # Upsert cloud charge twice with identical external_key — must stay deduplicated
    now_iso = datetime(2026, 12, 19, 12, 0, tzinfo=timezone.utc).isoformat().replace("+00:00", "Z")
    store.upsert_cloud_charge(
        external_key="cloud:test:AC:40.00",
        started_at_utc=now_iso,
        ended_at_utc=None,
        charge_type="AC",
        energy_kwh=40.0,
        cost_nzd=6.0,
        location_label="Cloud AC Session",
    )
    store.upsert_cloud_charge(
        external_key="cloud:test:AC:40.00",
        started_at_utc=now_iso,
        ended_at_utc=None,
        charge_type="AC",
        energy_kwh=40.0,
        cost_nzd=6.0,
        location_label="Cloud AC Session",
    )
    assert len(store.list_charges()) == 2
    store.close()
