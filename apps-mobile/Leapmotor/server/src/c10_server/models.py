"""Pydantic v2 DTOs shared between the local FastAPI bridge and Swift iOS client."""

from __future__ import annotations

from typing import Literal

from pydantic import BaseModel, Field

ChargerState = Literal["unplugged", "plugged", "ac", "dc"]
RucAlertLevel = Literal["ok", "warning", "critical", "overdue", "unconfigured"]


class VehicleSummary(BaseModel):
    vin_masked: str
    nickname: str = "Leapmotor C10"
    car_type: str | None = None
    paint_color: str = "jadeGreen"


class BatteryDTO(BaseModel):
    soc: int | None = None
    precise_soc: float | None = None
    range_km: int | None = None
    charge_limit_percent: int = 90
    charger_state: ChargerState = "unplugged"
    charge_state_raw: int | None = None
    power_kw: float = 0.0
    remain_minutes: int | None = None
    voltage_v: float | None = None
    current_a: float | None = None
    healthy_charge: bool | None = None


class SecurityDTO(BaseModel):
    locked: bool = True
    boot_open: bool = False
    doors_open: bool = False
    sentry_mode: bool | None = None


class ClimateDTO(BaseModel):
    active: bool = False
    interior_temp_c: float | None = None
    outdoor_temp_c: float | None = None
    target_temp_c: float | None = None


class TiresDTO(BaseModel):
    fl_kpa: float | None = None
    fr_kpa: float | None = None
    rl_kpa: float | None = None
    rr_kpa: float | None = None
    fl_psi: float | None = None
    fr_psi: float | None = None
    rl_psi: float | None = None
    rr_psi: float | None = None
    all_ok: bool = True


class DrivingDTO(BaseModel):
    odometer_km: float | None = None
    speed_kmh: float | None = None
    ignition_on3: bool = False
    gear: int | None = None


class LocationDTO(BaseModel):
    lat: float | None = None
    lon: float | None = None
    hemisphere_guarded: bool = False


class FreshnessDTO(BaseModel):
    collect_time_utc: str | None = None
    collect_time_nz: str = "unknown"
    age_seconds: int | None = None
    is_stale: bool = False
    warning: str | None = None


class CapabilitiesDTO(BaseModel):
    can_write: bool = True
    reason: str | None = None


class RucSummaryDTO(BaseModel):
    plate: str | None = None
    odometer_km: float | None = None
    licensed_to_km: int | None = None
    block_start_km: int | None = None
    remaining_km: float | None = None
    progress_percent: float | None = None
    daily_avg_km: float | None = None
    estimated_days_left: float | None = None
    warn_km: int = 500
    critical_km: int = 150
    alert_level: RucAlertLevel = "unconfigured"
    should_notify: bool = False
    alert_title: str = "Set RUC Limit"
    alert_message: str = "Enter your NZTA RUC licensed-to km to enable low-balance alerts."
    nzta_buy_url: str


class RucQuoteDTO(BaseModel):
    units_1000km: int
    distance_km: int
    ruc_cost_nzd: float
    admin_fee_nzd: float
    total_nzd: float
    effective_per_1000km_nzd: float


class RucPurchaseDTO(BaseModel):
    id: int
    purchased_at_utc: str
    purchased_at_nz: str
    units_1000km: int
    start_km: int
    end_km: int
    cost_nzd: float
    admin_fee_nzd: float
    total_nzd: float
    licence_number: str | None = None
    source: str = "manual"
    notes: str | None = None


class RucStatusResponse(BaseModel):
    summary: RucSummaryDTO
    quotes: list[RucQuoteDTO]
    purchases: list[RucPurchaseDTO]
    rate_per_1000km_nzd: float
    admin_fee_nzd: float


class RucConfigUpdateRequest(BaseModel):
    plate: str | None = None
    licensed_to_km: int = Field(ge=1000, le=2_000_000)
    block_start_km: int | None = Field(default=None, ge=0)
    warn_km: int = Field(default=500, ge=50, le=5000)
    critical_km: int = Field(default=150, ge=10, le=2000)


class RucPurchaseCreateRequest(BaseModel):
    units_1000km: int = Field(ge=1, le=50)
    end_km: int | None = Field(default=None, ge=1000)
    licence_number: str | None = None
    notes: str | None = None


class RucReceiptImportRequest(BaseModel):
    text: str = Field(min_length=5, max_length=20000)


class VehicleStatusResponse(BaseModel):
    mode: Literal["live", "demo"]
    polled_at_utc: str
    vehicle: VehicleSummary
    battery: BatteryDTO
    security: SecurityDTO
    climate: ClimateDTO
    tires: TiresDTO
    driving: DrivingDTO
    location: LocationDTO
    freshness: FreshnessDTO
    capabilities: CapabilitiesDTO
    ruc: RucSummaryDTO | None = None


class BootCommandRequest(BaseModel):
    action: Literal["open", "close"]


class ChargeLimitRequest(BaseModel):
    percent: int = Field(ge=50, le=100)


class ChargeCommandRequest(BaseModel):
    action: Literal["start", "stop", "unlock_plug"]


class ClimateCommandRequest(BaseModel):
    active: bool
    target_temp_c: int | None = Field(default=21, ge=16, le=32)


class QuickClimateRequest(BaseModel):
    """Fast cool / fast heat. ``auto`` picks from the latest cabin temperature."""

    mode: Literal["cool", "heat", "auto"] = "auto"
    target_temp_c: int = Field(default=21, ge=16, le=32)


class CommandResponse(BaseModel):
    ok: bool
    action: str
    vin_masked: str
    latency_ms: int
    warning: str | None = None
    status: VehicleStatusResponse | None = None


class TripRecordDTO(BaseModel):
    id: int
    status: Literal["open", "closed"]
    started_at_utc: str
    started_at_nz: str
    ended_at_utc: str | None = None
    ended_at_nz: str | None = None
    start_odometer_km: float | None = None
    end_odometer_km: float | None = None
    distance_km: float = 0.0
    start_soc: float | None = None
    end_soc: float | None = None
    energy_used_kwh: float = 0.0
    efficiency_kwh_per_100km: float | None = None
    start_lat: float | None = None
    start_lon: float | None = None
    end_lat: float | None = None
    end_lon: float | None = None
    label: str = "Recorded Drive"
    source: str = "local_poller"


class DailyMileageDTO(BaseModel):
    day: str
    odometer_km: float | None = None
    mileage_km: float = 0.0
    energy_kwh: float = 0.0


class TripsResponse(BaseModel):
    trips: list[TripRecordDTO]
    daily_cloud: list[DailyMileageDTO]
    summary_7d_km: float
    summary_7d_avg_eff: float | None = None
    summary_30d_km: float


class ChargeSessionDTO(BaseModel):
    id: int
    status: Literal["open", "closed"]
    started_at_utc: str
    started_at_nz: str
    ended_at_utc: str | None = None
    ended_at_nz: str | None = None
    charge_type: Literal["AC", "DC"] = "AC"
    start_soc: float | None = None
    end_soc: float | None = None
    energy_kwh: float = 0.0
    peak_kw: float = 0.0
    charge_limit_percent: int | None = None
    cost_nzd: float = 0.0
    location_label: str = "Recorded Charge"
    source: str = "local_poller"


class ChargesResponse(BaseModel):
    charges: list[ChargeSessionDTO]
    month_total_kwh: float
    month_total_nzd: float
    cloud_sync_status: str
    active_limit_percent: int


class AuditEntryDTO(BaseModel):
    id: int
    created_at_utc: str
    created_at_nz: str
    method: str
    action: str
    vin_masked: str
    ok: bool
    latency_ms: int
    detail: str | None = None


class HealthResponse(BaseModel):
    status: Literal["ok"]
    mode: Literal["live", "demo"]
    poller_running: bool
    auth_enabled: bool
    last_polled_utc: str | None = None
    last_collect_nz: str | None = None
    is_stale: bool = False
    cloud_charge_sync_status: str
    counts: dict[str, int]
