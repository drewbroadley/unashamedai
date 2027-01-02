"""Thread-safe SQLite WAL persistence for C10 telemetry, trips, charges, and audit logs."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import sqlite3
import threading
from typing import Any

from .config import NZ_TZ, format_nz, parse_iso_utc, to_utc_iso
from .models import (
    AuditEntryDTO,
    ChargeSessionDTO,
    DailyMileageDTO,
    RucPurchaseDTO,
    TripRecordDTO,
    VehicleStatusResponse,
)

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS snapshots (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    collected_at_utc TEXT,
    polled_at_utc TEXT NOT NULL,
    vin_masked TEXT NOT NULL,
    soc INTEGER,
    precise_soc REAL,
    range_km INTEGER,
    odometer_km REAL,
    charge_state INTEGER,
    charger_state TEXT NOT NULL,
    power_kw REAL NOT NULL DEFAULT 0.0,
    remain_minutes INTEGER,
    locked INTEGER NOT NULL,
    boot_open INTEGER NOT NULL,
    climate_active INTEGER NOT NULL,
    interior_temp_c REAL,
    speed_kmh REAL,
    ignition_on3 INTEGER NOT NULL,
    lat REAL,
    lon REAL,
    status_json TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_snapshots_collected ON snapshots(collected_at_utc);

CREATE TABLE IF NOT EXISTS trips (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    status TEXT NOT NULL,
    started_at_utc TEXT NOT NULL,
    ended_at_utc TEXT,
    start_odometer_km REAL,
    end_odometer_km REAL,
    distance_km REAL NOT NULL DEFAULT 0.0,
    start_soc REAL,
    end_soc REAL,
    energy_used_kwh REAL NOT NULL DEFAULT 0.0,
    efficiency_kwh_per_100km REAL,
    start_lat REAL,
    start_lon REAL,
    end_lat REAL,
    end_lon REAL,
    label TEXT NOT NULL,
    source TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS charges (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    external_key TEXT UNIQUE,
    status TEXT NOT NULL,
    started_at_utc TEXT NOT NULL,
    ended_at_utc TEXT,
    charge_type TEXT NOT NULL,
    start_soc REAL,
    end_soc REAL,
    energy_kwh REAL NOT NULL DEFAULT 0.0,
    peak_kw REAL NOT NULL DEFAULT 0.0,
    charge_limit_percent INTEGER,
    cost_nzd REAL NOT NULL DEFAULT 0.0,
    location_label TEXT NOT NULL,
    source TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS daily_mileage (
    day TEXT PRIMARY KEY,
    odometer_km REAL,
    mileage_km REAL NOT NULL DEFAULT 0.0,
    energy_kwh REAL NOT NULL DEFAULT 0.0,
    updated_at_utc TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS audit_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    created_at_utc TEXT NOT NULL,
    method TEXT NOT NULL,
    action TEXT NOT NULL,
    vin_masked TEXT NOT NULL,
    ok INTEGER NOT NULL,
    latency_ms INTEGER NOT NULL,
    detail TEXT
);

CREATE TABLE IF NOT EXISTS kv_store (
    key TEXT PRIMARY KEY,
    value_json TEXT NOT NULL,
    updated_at_utc TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS ruc_purchases (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    purchased_at_utc TEXT NOT NULL,
    units_1000km INTEGER NOT NULL,
    start_km INTEGER NOT NULL,
    end_km INTEGER NOT NULL,
    cost_nzd REAL NOT NULL,
    admin_fee_nzd REAL NOT NULL,
    licence_number TEXT,
    source TEXT NOT NULL,
    notes TEXT
);
"""


def _now_utc_iso() -> str:
    return to_utc_iso(datetime.now(timezone.utc)) or ""


class TelemetryStore:
    def __init__(self, db_path: Path | str) -> None:
        self.db_path = Path(db_path)
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.Lock()
        self._conn = sqlite3.connect(str(self.db_path), check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        with self._lock:
            self._conn.execute("PRAGMA journal_mode=WAL;")
            self._conn.execute("PRAGMA foreign_keys=ON;")
            self._conn.executescript(SCHEMA_SQL)
            self._conn.commit()

    def close(self) -> None:
        with self._lock:
            self._conn.close()

    # --- KV store ---
    def kv_get(self, key: str, default: Any = None) -> Any:
        with self._lock:
            row = self._conn.execute("SELECT value_json FROM kv_store WHERE key = ?", (key,)).fetchone()
        if row is None:
            return default
        try:
            return json.loads(row["value_json"])
        except json.JSONDecodeError:
            return default

    def kv_set(self, key: str, value: Any) -> None:
        payload = json.dumps(value, separators=(",", ":"))
        now = _now_utc_iso()
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO kv_store(key, value_json, updated_at_utc)
                VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json, updated_at_utc = excluded.updated_at_utc
                """,
                (key, payload, now),
            )
            self._conn.commit()

    # --- Snapshots ---
    def insert_snapshot(self, status: VehicleStatusResponse) -> int:
        with self._lock:
            cur = self._conn.execute(
                """
                INSERT INTO snapshots(
                    collected_at_utc, polled_at_utc, vin_masked, soc, precise_soc,
                    range_km, odometer_km, charge_state, charger_state, power_kw,
                    remain_minutes, locked, boot_open, climate_active, interior_temp_c,
                    speed_kmh, ignition_on3, lat, lon, status_json
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    status.freshness.collect_time_utc,
                    status.polled_at_utc,
                    status.vehicle.vin_masked,
                    status.battery.soc,
                    status.battery.precise_soc,
                    status.battery.range_km,
                    status.driving.odometer_km,
                    status.battery.charge_state_raw,
                    status.battery.charger_state,
                    status.battery.power_kw,
                    status.battery.remain_minutes,
                    int(status.security.locked),
                    int(status.security.boot_open),
                    int(status.climate.active),
                    status.climate.interior_temp_c,
                    status.driving.speed_kmh,
                    int(status.driving.ignition_on3),
                    status.location.lat,
                    status.location.lon,
                    status.model_dump_json(),
                ),
            )
            self._conn.commit()
            return int(cur.lastrowid)

    def get_latest_snapshot(self) -> VehicleStatusResponse | None:
        with self._lock:
            row = self._conn.execute("SELECT status_json FROM snapshots ORDER BY id DESC LIMIT 1").fetchone()
        if row is None:
            return None
        return VehicleStatusResponse.model_validate_json(row["status_json"])

    def get_previous_snapshot_meta(self) -> dict[str, Any] | None:
        """Return odometer & collected_at of the second-most-recent snapshot, or None."""
        with self._lock:
            rows = self._conn.execute(
                "SELECT id, collected_at_utc, odometer_km FROM snapshots ORDER BY id DESC LIMIT 2"
            ).fetchall()
        if len(rows) < 2:
            return None
        return dict(rows[1])

    # --- Trips ---
    def get_open_trip(self) -> dict[str, Any] | None:
        with self._lock:
            row = self._conn.execute(
                "SELECT * FROM trips WHERE status = 'open' ORDER BY id DESC LIMIT 1"
            ).fetchone()
        return dict(row) if row else None

    def open_trip(self, **fields: Any) -> int:
        with self._lock:
            cur = self._conn.execute(
                """
                INSERT INTO trips(
                    status, started_at_utc, start_odometer_km, end_odometer_km,
                    distance_km, start_soc, end_soc, energy_used_kwh,
                    efficiency_kwh_per_100km, start_lat, start_lon, end_lat, end_lon,
                    label, source
                ) VALUES ('open', ?, ?, ?, 0.0, ?, ?, 0.0, NULL, ?, ?, ?, ?, ?, ?)
                """,
                (
                    fields["started_at_utc"],
                    fields.get("start_odometer_km"),
                    fields.get("start_odometer_km"),
                    fields.get("start_soc"),
                    fields.get("start_soc"),
                    fields.get("start_lat"),
                    fields.get("start_lon"),
                    fields.get("start_lat"),
                    fields.get("start_lon"),
                    fields.get("label", "Recorded Drive"),
                    fields.get("source", "local_poller"),
                ),
            )
            self._conn.commit()
            return int(cur.lastrowid)

    def update_trip(self, trip_id: int, **fields: Any) -> None:
        allowed = (
            "status",
            "ended_at_utc",
            "end_odometer_km",
            "distance_km",
            "end_soc",
            "energy_used_kwh",
            "efficiency_kwh_per_100km",
            "end_lat",
            "end_lon",
            "label",
        )
        updates = [(k, fields[k]) for k in allowed if k in fields]
        if not updates:
            return
        set_clause = ", ".join(f"{k} = ?" for k, _ in updates)
        params = [v for _, v in updates] + [trip_id]
        with self._lock:
            self._conn.execute(f"UPDATE trips SET {set_clause} WHERE id = ?", params)
            self._conn.commit()

    def delete_trip(self, trip_id: int) -> None:
        with self._lock:
            self._conn.execute("DELETE FROM trips WHERE id = ?", (trip_id,))
            self._conn.commit()

    def insert_closed_trip(self, **fields: Any) -> int:
        with self._lock:
            cur = self._conn.execute(
                """
                INSERT INTO trips(
                    status, started_at_utc, ended_at_utc, start_odometer_km, end_odometer_km,
                    distance_km, start_soc, end_soc, energy_used_kwh, efficiency_kwh_per_100km,
                    start_lat, start_lon, end_lat, end_lon, label, source
                ) VALUES ('closed', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    fields["started_at_utc"],
                    fields.get("ended_at_utc"),
                    fields.get("start_odometer_km"),
                    fields.get("end_odometer_km"),
                    fields.get("distance_km", 0.0),
                    fields.get("start_soc"),
                    fields.get("end_soc"),
                    fields.get("energy_used_kwh", 0.0),
                    fields.get("efficiency_kwh_per_100km"),
                    fields.get("start_lat"),
                    fields.get("start_lon"),
                    fields.get("end_lat"),
                    fields.get("end_lon"),
                    fields.get("label", "Recorded Drive"),
                    fields.get("source", "local_poller"),
                ),
            )
            self._conn.commit()
            return int(cur.lastrowid)

    def list_trips(self, limit: int = 50) -> list[TripRecordDTO]:
        with self._lock:
            rows = self._conn.execute(
                "SELECT * FROM trips ORDER BY started_at_utc DESC, id DESC LIMIT ?", (limit,)
            ).fetchall()
        out: list[TripRecordDTO] = []
        for r in rows:
            start_dt = parse_iso_utc(r["started_at_utc"])
            end_dt = parse_iso_utc(r["ended_at_utc"]) if r["ended_at_utc"] else None
            out.append(
                TripRecordDTO(
                    id=r["id"],
                    status=r["status"],
                    started_at_utc=r["started_at_utc"],
                    started_at_nz=format_nz(start_dt),
                    ended_at_utc=r["ended_at_utc"],
                    ended_at_nz=format_nz(end_dt) if end_dt else None,
                    start_odometer_km=r["start_odometer_km"],
                    end_odometer_km=r["end_odometer_km"],
                    distance_km=round(r["distance_km"] or 0.0, 1),
                    start_soc=r["start_soc"],
                    end_soc=r["end_soc"],
                    energy_used_kwh=round(r["energy_used_kwh"] or 0.0, 2),
                    efficiency_kwh_per_100km=r["efficiency_kwh_per_100km"],
                    start_lat=r["start_lat"],
                    start_lon=r["start_lon"],
                    end_lat=r["end_lat"],
                    end_lon=r["end_lon"],
                    label=r["label"],
                    source=r["source"],
                )
            )
        return out

    # --- Charges ---
    def get_open_charge(self) -> dict[str, Any] | None:
        with self._lock:
            row = self._conn.execute(
                "SELECT * FROM charges WHERE status = 'open' ORDER BY id DESC LIMIT 1"
            ).fetchone()
        return dict(row) if row else None

    def open_charge(self, **fields: Any) -> int:
        with self._lock:
            cur = self._conn.execute(
                """
                INSERT INTO charges(
                    external_key, status, started_at_utc, charge_type, start_soc, end_soc,
                    energy_kwh, peak_kw, charge_limit_percent, cost_nzd, location_label, source
                ) VALUES (NULL, 'open', ?, ?, ?, ?, 0.0, ?, ?, 0.0, ?, ?)
                """,
                (
                    fields["started_at_utc"],
                    fields.get("charge_type", "AC"),
                    fields.get("start_soc"),
                    fields.get("start_soc"),
                    fields.get("peak_kw", 0.0),
                    fields.get("charge_limit_percent"),
                    fields.get("location_label", "Recorded Charge"),
                    fields.get("source", "local_poller"),
                ),
            )
            self._conn.commit()
            return int(cur.lastrowid)

    def update_charge(self, charge_id: int, **fields: Any) -> None:
        allowed = (
            "status",
            "ended_at_utc",
            "charge_type",
            "end_soc",
            "energy_kwh",
            "peak_kw",
            "charge_limit_percent",
            "cost_nzd",
            "location_label",
        )
        updates = [(k, fields[k]) for k in allowed if k in fields]
        if not updates:
            return
        set_clause = ", ".join(f"{k} = ?" for k, _ in updates)
        params = [v for _, v in updates] + [charge_id]
        with self._lock:
            self._conn.execute(f"UPDATE charges SET {set_clause} WHERE id = ?", params)
            self._conn.commit()

    def upsert_cloud_charge(
        self,
        *,
        external_key: str,
        started_at_utc: str,
        ended_at_utc: str | None,
        charge_type: str,
        energy_kwh: float,
        cost_nzd: float,
        location_label: str,
    ) -> None:
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO charges(
                    external_key, status, started_at_utc, ended_at_utc, charge_type,
                    start_soc, end_soc, energy_kwh, peak_kw, charge_limit_percent,
                    cost_nzd, location_label, source
                ) VALUES (?, 'closed', ?, ?, ?, NULL, NULL, ?, 0.0, NULL, ?, ?, 'cloud_api')
                ON CONFLICT(external_key) DO UPDATE SET
                    ended_at_utc = excluded.ended_at_utc,
                    charge_type = excluded.charge_type,
                    energy_kwh = excluded.energy_kwh,
                    cost_nzd = excluded.cost_nzd,
                    location_label = excluded.location_label
                """,
                (
                    external_key,
                    started_at_utc,
                    ended_at_utc,
                    charge_type,
                    round(energy_kwh, 2),
                    round(cost_nzd, 2),
                    location_label,
                ),
            )
            self._conn.commit()

    def insert_closed_charge(self, **fields: Any) -> int:
        with self._lock:
            cur = self._conn.execute(
                """
                INSERT INTO charges(
                    external_key, status, started_at_utc, ended_at_utc, charge_type,
                    start_soc, end_soc, energy_kwh, peak_kw, charge_limit_percent,
                    cost_nzd, location_label, source
                ) VALUES (?, 'closed', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    fields.get("external_key"),
                    fields["started_at_utc"],
                    fields.get("ended_at_utc"),
                    fields.get("charge_type", "AC"),
                    fields.get("start_soc"),
                    fields.get("end_soc"),
                    fields.get("energy_kwh", 0.0),
                    fields.get("peak_kw", 0.0),
                    fields.get("charge_limit_percent"),
                    fields.get("cost_nzd", 0.0),
                    fields.get("location_label", "Recorded Charge"),
                    fields.get("source", "local_poller"),
                ),
            )
            self._conn.commit()
            return int(cur.lastrowid)

    def list_charges(self, limit: int = 50) -> list[ChargeSessionDTO]:
        with self._lock:
            rows = self._conn.execute(
                "SELECT * FROM charges ORDER BY started_at_utc DESC, id DESC LIMIT ?", (limit,)
            ).fetchall()
        out: list[ChargeSessionDTO] = []
        for r in rows:
            start_dt = parse_iso_utc(r["started_at_utc"])
            end_dt = parse_iso_utc(r["ended_at_utc"]) if r["ended_at_utc"] else None
            out.append(
                ChargeSessionDTO(
                    id=r["id"],
                    status=r["status"],
                    started_at_utc=r["started_at_utc"],
                    started_at_nz=format_nz(start_dt),
                    ended_at_utc=r["ended_at_utc"],
                    ended_at_nz=format_nz(end_dt) if end_dt else None,
                    charge_type="DC" if str(r["charge_type"]).upper() == "DC" else "AC",
                    start_soc=r["start_soc"],
                    end_soc=r["end_soc"],
                    energy_kwh=round(r["energy_kwh"] or 0.0, 2),
                    peak_kw=round(r["peak_kw"] or 0.0, 1),
                    charge_limit_percent=r["charge_limit_percent"],
                    cost_nzd=round(r["cost_nzd"] or 0.0, 2),
                    location_label=r["location_label"],
                    source=r["source"],
                )
            )
        return out

    # --- Daily Mileage ---
    def upsert_daily_mileage(self, day: str, odometer_km: float | None, mileage_km: float, energy_kwh: float) -> None:
        now = _now_utc_iso()
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO daily_mileage(day, odometer_km, mileage_km, energy_kwh, updated_at_utc)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(day) DO UPDATE SET
                    odometer_km = excluded.odometer_km,
                    mileage_km = excluded.mileage_km,
                    energy_kwh = excluded.energy_kwh,
                    updated_at_utc = excluded.updated_at_utc
                """,
                (day, odometer_km, mileage_km, energy_kwh, now),
            )
            self._conn.commit()

    def list_daily_mileage(self, limit: int = 30) -> list[DailyMileageDTO]:
        with self._lock:
            rows = self._conn.execute(
                "SELECT day, odometer_km, mileage_km, energy_kwh FROM daily_mileage ORDER BY day DESC LIMIT ?",
                (limit,),
            ).fetchall()
        return [
            DailyMileageDTO(
                day=r["day"],
                odometer_km=r["odometer_km"],
                mileage_km=round(r["mileage_km"] or 0.0, 1),
                energy_kwh=round(r["energy_kwh"] or 0.0, 2),
            )
            for r in rows
        ]

    # --- Summaries ---
    def trip_summaries(self) -> tuple[float, float | None, float]:
        now_utc = datetime.now(timezone.utc)
        cutoff_7 = (now_utc - timedelta(days=7)).isoformat().replace("+00:00", "Z")
        cutoff_30 = (now_utc - timedelta(days=30)).isoformat().replace("+00:00", "Z")
        with self._lock:
            r7 = self._conn.execute(
                "SELECT COALESCE(SUM(distance_km), 0) AS km, COALESCE(SUM(energy_used_kwh), 0) AS kwh "
                "FROM trips WHERE started_at_utc >= ?",
                (cutoff_7,),
            ).fetchone()
            r30 = self._conn.execute(
                "SELECT COALESCE(SUM(distance_km), 0) AS km FROM trips WHERE started_at_utc >= ?",
                (cutoff_30,),
            ).fetchone()
        km7 = round(float(r7["km"] or 0.0), 1)
        kwh7 = float(r7["kwh"] or 0.0)
        avg_eff = round((kwh7 / km7) * 100.0, 1) if km7 >= 0.5 and kwh7 > 0 else None
        return km7, avg_eff, round(float(r30["km"] or 0.0), 1)

    def current_month_charge_totals(self) -> tuple[float, float]:
        now_nz = datetime.now(NZ_TZ)
        month_start_nz = now_nz.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
        month_start_utc = to_utc_iso(month_start_nz) or ""
        with self._lock:
            row = self._conn.execute(
                "SELECT COALESCE(SUM(energy_kwh), 0) AS kwh, COALESCE(SUM(cost_nzd), 0) AS nzd "
                "FROM charges WHERE started_at_utc >= ?",
                (month_start_utc,),
            ).fetchone()
        return round(float(row["kwh"] or 0.0), 2), round(float(row["nzd"] or 0.0), 2)

    # --- Audit Log ---
    def record_audit(
        self,
        *,
        method: str,
        action: str,
        vin_masked: str,
        ok: bool,
        latency_ms: int,
        detail: str | None = None,
    ) -> int:
        with self._lock:
            cur = self._conn.execute(
                """
                INSERT INTO audit_log(created_at_utc, method, action, vin_masked, ok, latency_ms, detail)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                (_now_utc_iso(), method, action, vin_masked, int(ok), latency_ms, detail),
            )
            self._conn.commit()
            return int(cur.lastrowid)

    def list_audit(self, limit: int = 50) -> list[AuditEntryDTO]:
        with self._lock:
            rows = self._conn.execute(
                "SELECT * FROM audit_log ORDER BY id DESC LIMIT ?", (limit,)
            ).fetchall()
        out: list[AuditEntryDTO] = []
        for r in rows:
            dt = parse_iso_utc(r["created_at_utc"])
            out.append(
                AuditEntryDTO(
                    id=r["id"],
                    created_at_utc=r["created_at_utc"],
                    created_at_nz=format_nz(dt),
                    method=r["method"],
                    action=r["action"],
                    vin_masked=r["vin_masked"],
                    ok=bool(r["ok"]),
                    latency_ms=r["latency_ms"],
                    detail=r["detail"],
                )
            )
        return out

    # --- RUC Purchases ---
    def insert_ruc_purchase(
        self,
        *,
        units_1000km: int,
        start_km: int,
        end_km: int,
        cost_nzd: float,
        admin_fee_nzd: float,
        licence_number: str | None = None,
        source: str = "manual",
        notes: str | None = None,
        purchased_at_utc: str | None = None,
    ) -> int:
        ts = purchased_at_utc or _now_utc_iso()
        with self._lock:
            cur = self._conn.execute(
                """
                INSERT INTO ruc_purchases(
                    purchased_at_utc, units_1000km, start_km, end_km,
                    cost_nzd, admin_fee_nzd, licence_number, source, notes
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    ts,
                    int(units_1000km),
                    int(start_km),
                    int(end_km),
                    round(float(cost_nzd), 2),
                    round(float(admin_fee_nzd), 2),
                    licence_number,
                    source,
                    notes,
                ),
            )
            self._conn.commit()
            return int(cur.lastrowid)

    def list_ruc_purchases(self, limit: int = 50) -> list[RucPurchaseDTO]:
        with self._lock:
            rows = self._conn.execute(
                "SELECT * FROM ruc_purchases ORDER BY purchased_at_utc DESC, id DESC LIMIT ?",
                (limit,),
            ).fetchall()
        out: list[RucPurchaseDTO] = []
        for r in rows:
            dt = parse_iso_utc(r["purchased_at_utc"])
            cost = round(float(r["cost_nzd"] or 0.0), 2)
            fee = round(float(r["admin_fee_nzd"] or 0.0), 2)
            out.append(
                RucPurchaseDTO(
                    id=r["id"],
                    purchased_at_utc=r["purchased_at_utc"],
                    purchased_at_nz=format_nz(dt),
                    units_1000km=int(r["units_1000km"]),
                    start_km=int(r["start_km"]),
                    end_km=int(r["end_km"]),
                    cost_nzd=cost,
                    admin_fee_nzd=fee,
                    total_nzd=round(cost + fee, 2),
                    licence_number=r["licence_number"],
                    source=r["source"],
                    notes=r["notes"],
                )
            )
        return out

    def daily_avg_km(self, days: int = 14) -> float | None:
        cutoff_day = (datetime.now(NZ_TZ).date() - timedelta(days=days)).isoformat()
        with self._lock:
            dm = self._conn.execute(
                "SELECT COUNT(*) AS n, COALESCE(SUM(mileage_km), 0) AS km "
                "FROM daily_mileage WHERE day >= ? AND mileage_km > 0",
                (cutoff_day,),
            ).fetchone()
        if dm and int(dm["n"] or 0) > 0 and float(dm["km"] or 0.0) > 0:
            return round(float(dm["km"]) / int(dm["n"]), 1)
        cutoff_utc = (datetime.now(timezone.utc) - timedelta(days=days)).isoformat().replace("+00:00", "Z")
        with self._lock:
            tr = self._conn.execute(
                "SELECT COALESCE(SUM(distance_km), 0) AS km FROM trips WHERE started_at_utc >= ?",
                (cutoff_utc,),
            ).fetchone()
        total = float(tr["km"] or 0.0) if tr else 0.0
        if total > 0:
            return round(total / max(1, days), 1)
        return None

    def counts(self) -> dict[str, int]:
        with self._lock:
            res: dict[str, int] = {}
            for table in ("snapshots", "trips", "charges", "daily_mileage", "audit_log", "ruc_purchases"):
                row = self._conn.execute(f"SELECT COUNT(*) AS n FROM {table}").fetchone()
                res[table] = int(row["n"])
            return res
