"""Configuration and New Zealand timezone helpers for the Leapmotor C10 server."""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
import os
from pathlib import Path
from zoneinfo import ZoneInfo

from .pinning import GATEWAY_PINS

NZ_TZ = ZoneInfo("Pacific/Auckland")
SERVER_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_BASE_URL = "https://appgateway.leapmotor-international.de"


def load_dotenv(env_path: Path | None = None) -> None:
    """Minimal stdlib .env loader; existing environment variables always win."""
    target = env_path or (SERVER_ROOT / ".env")
    if not target.is_file():
        return
    for raw_line in target.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, val = line.split("=", 1)
        key = key.strip()
        val = val.strip()
        if len(val) >= 2 and val[0] == val[-1] and val[0] in ("'", '"'):
            val = val[1:-1]
        if key and key not in os.environ:
            os.environ[key] = val


def format_nz(dt: datetime | None) -> str:
    if dt is None:
        return "unknown"
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(NZ_TZ).strftime("%Y-%m-%d %H:%M:%S %Z")


def to_utc_iso(dt: datetime | None) -> str | None:
    if dt is None:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")


def parse_iso_utc(raw: str | None) -> datetime | None:
    if not raw:
        return None
    s = raw[:-1] + "+00:00" if raw.endswith("Z") else raw
    dt = datetime.fromisoformat(s)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def mask_vin(vin: str) -> str:
    if not vin or len(vin) <= 8:
        return vin
    return f"{vin[:4]}{'*' * (len(vin) - 8)}{vin[-4:]}"


def clamped_api_timezones(now: datetime | None = None) -> list[str]:
    """Return ordered timezone strings safe for Leapmotor's historical API.

    Leapmotor's backend rejects ``GMT+13:00`` (NZDT) with ``信息校验失败``.
    When local NZ offset exceeds ``+12:00``, return ``["GMT+00:00", "GMT+12:00"]``.
    """
    ref = (now or datetime.now(NZ_TZ)).astimezone(NZ_TZ)
    offset = ref.utcoffset() or timedelta(0)
    total_minutes = int(offset.total_seconds() // 60)
    sign = "+" if total_minutes >= 0 else "-"
    abs_min = abs(total_minutes)
    local_tz = f"GMT{sign}{abs_min // 60:02d}:{abs_min % 60:02d}"
    if offset > timedelta(hours=12):
        return ["GMT+00:00", "GMT+12:00"]
    if local_tz == "GMT+00:00":
        return ["GMT+00:00"]
    return [local_tz, "GMT+00:00"]


def _env_bool(name: str, default: bool = False) -> bool:
    raw = os.environ.get(name)
    if raw is None:
        return default
    return raw.strip().lower() in ("1", "true", "yes", "on")


def _env_int(name: str, default: int) -> int:
    raw = os.environ.get(name, "").strip()
    return int(raw) if raw else default


def _env_float(name: str, default: float) -> float:
    raw = os.environ.get(name, "").strip()
    return float(raw) if raw else default


def _resolve_path(raw: str, base: Path) -> Path:
    p = Path(raw).expanduser()
    return p if p.is_absolute() else (base / p).resolve()


@dataclass(slots=True)
class ServerConfig:
    demo_mode: bool = False
    host: str = "127.0.0.1"
    port: int = 8787
    allow_insecure_lan: bool = False
    api_token: str | None = None
    db_path: Path = SERVER_ROOT / "c10_telemetry.db"
    username: str | None = None
    password: str | None = None
    operation_password: str | None = None
    vin: str | None = None
    cert_path: Path = (SERVER_ROOT / "../wifi-probe/certs/app_cert.pem").resolve()
    key_path: Path = (SERVER_ROOT / "../wifi-probe/certs/app_key.pem").resolve()
    base_url: str = DEFAULT_BASE_URL
    server_pins: tuple[str, ...] = GATEWAY_PINS
    poll_active_sec: int = 60
    poll_idle_sec: int = 600
    stale_after_minutes: int = 60
    battery_usable_kwh: float = 69.9
    home_ac_nzd_per_kwh: float = 0.15
    public_dc_nzd_per_kwh: float = 0.75

    @classmethod
    def from_env(
        cls,
        *,
        env_path: Path | None = None,
        demo_override: bool | None = None,
        host_override: str | None = None,
        port_override: int | None = None,
        db_override: str | None = None,
        allow_insecure_lan: bool = False,
    ) -> ServerConfig:
        load_dotenv(env_path)
        db_raw = db_override or os.environ.get("C10_DB_PATH", "").strip() or "c10_telemetry.db"
        cert_raw = os.environ.get("LEAPMOTOR_CERT_PATH", "").strip() or "../wifi-probe/certs/app_cert.pem"
        key_raw = os.environ.get("LEAPMOTOR_KEY_PATH", "").strip() or "../wifi-probe/certs/app_key.pem"
        token = os.environ.get("C10_API_TOKEN", "").strip() or None
        demo = _env_bool("C10_DEMO", False) if demo_override is None else demo_override
        return cls(
            demo_mode=demo,
            host=host_override or os.environ.get("C10_HOST", "").strip() or "127.0.0.1",
            port=port_override if port_override is not None else _env_int("C10_PORT", 8787),
            allow_insecure_lan=allow_insecure_lan,
            api_token=token,
            db_path=_resolve_path(db_raw, SERVER_ROOT),
            username=os.environ.get("LEAPMOTOR_USERNAME", "").strip() or None,
            password=os.environ.get("LEAPMOTOR_PASSWORD", "").strip() or None,
            operation_password=os.environ.get("LEAPMOTOR_PIN", "").strip() or None,
            vin=os.environ.get("LEAPMOTOR_VIN", "").strip() or None,
            cert_path=_resolve_path(cert_raw, SERVER_ROOT),
            key_path=_resolve_path(key_raw, SERVER_ROOT),
            base_url=os.environ.get("LEAPMOTOR_BASE_URL", "").strip() or DEFAULT_BASE_URL,
            server_pins=tuple(p.strip() for p in os.environ.get("LEAPMOTOR_SERVER_PINS", "").split(",") if p.strip()) or GATEWAY_PINS,
            poll_active_sec=max(15, _env_int("C10_POLL_ACTIVE_SEC", 60)),
            poll_idle_sec=max(60, _env_int("C10_POLL_IDLE_SEC", 600)),
            stale_after_minutes=max(5, _env_int("C10_STALE_AFTER_MIN", 60)),
            battery_usable_kwh=_env_float("C10_BATTERY_USABLE_KWH", 69.9),
            home_ac_nzd_per_kwh=_env_float("C10_HOME_AC_NZD_PER_KWH", 0.15),
            public_dc_nzd_per_kwh=_env_float("C10_PUBLIC_DC_NZD_PER_KWH", 0.75),
        )
