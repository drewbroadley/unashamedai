"""FastAPI application factory for the Leapmotor C10 local API bridge."""

from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
import hmac
import time
from typing import Any, Callable

from fastapi import Depends, FastAPI, Header, HTTPException, Query
from fastapi.middleware.cors import CORSMiddleware

from .config import ServerConfig
from .models import (
    AuditEntryDTO,
    BootCommandRequest,
    ChargeCommandRequest,
    ChargeLimitRequest,
    ChargesResponse,
    ClimateCommandRequest,
    CommandResponse,
    HealthResponse,
    QuickClimateRequest,
    RucConfigUpdateRequest,
    RucPurchaseCreateRequest,
    RucReceiptImportRequest,
    RucStatusResponse,
    RucSummaryDTO,
    TripsResponse,
    VehicleStatusResponse,
)
from .poller import TelemetryPoller
from .provider import DemoVehicleProvider, LiveLeapmotorProvider, ProviderError, VehicleProvider
from .ruc import (
    DEFAULT_EV_RUC_RATE_NZD,
    DEFAULT_NZTA_ONLINE_FEE_NZD,
    compute_ruc_status,
    parse_nzta_ruc_receipt,
    quote_ruc_blocks,
)
from .sessions import ChargeSessionEngine, TripSessionEngine
from .storage import TelemetryStore


def create_app(
    config: ServerConfig,
    *,
    provider: VehicleProvider | None = None,
    enable_poller: bool = True,
) -> FastAPI:
    store = TelemetryStore(config.db_path)
    resolved_provider: VehicleProvider = provider or (
        DemoVehicleProvider(config, store) if config.demo_mode else LiveLeapmotorProvider(config, store)
    )
    trip_engine = TripSessionEngine(battery_usable_kwh=config.battery_usable_kwh)
    charge_engine = ChargeSessionEngine(
        battery_usable_kwh=config.battery_usable_kwh,
        home_ac_nzd_per_kwh=config.home_ac_nzd_per_kwh,
        public_dc_nzd_per_kwh=config.public_dc_nzd_per_kwh,
    )
    poller = TelemetryPoller(
        config=config,
        provider=resolved_provider,
        store=store,
        trip_engine=trip_engine,
        charge_engine=charge_engine,
    )

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        if enable_poller:
            poller.start()
        try:
            yield
        finally:
            await poller.stop()
            store.close()

    app = FastAPI(
        title="Leapmotor C10 Local API Bridge",
        version="0.1.0",
        lifespan=lifespan,
    )
    app.state.config = config
    app.state.store = store
    app.state.provider = resolved_provider
    app.state.poller = poller

    # Allow localhost, 127.0.0.1, and local file:// HTML prototypes.
    app.add_middleware(
        CORSMiddleware,
        allow_origins=["null"],
        allow_origin_regex=r"^https?://(localhost|127\.0\.0\.1)(:\d+)?$",
        allow_methods=["GET", "POST", "OPTIONS"],
        allow_headers=["Authorization", "Content-Type"],
    )

    def require_auth(authorization: str | None = Header(default=None)) -> None:
        if not config.api_token:
            return
        if not authorization or not authorization.startswith("Bearer "):
            raise HTTPException(status_code=401, detail="Missing Bearer token.")
        presented = authorization[7:].strip()
        if not hmac.compare_digest(presented, config.api_token):
            raise HTTPException(status_code=401, detail="Invalid Bearer token.")

    def _ruc_cfg() -> dict[str, Any]:
        raw = store.kv_get("ruc_config")
        return raw if isinstance(raw, dict) else {}

    def _build_ruc_summary(status: VehicleStatusResponse | None) -> RucSummaryDTO:
        odo = status.driving.odometer_km if status is not None else None
        return compute_ruc_status(odo, _ruc_cfg(), store.daily_avg_km())

    def _attach_ruc(status: VehicleStatusResponse) -> VehicleStatusResponse:
        return status.model_copy(update={"ruc": _build_ruc_summary(status)})

    def _build_ruc_response(latest: VehicleStatusResponse | None = None) -> RucStatusResponse:
        cfg = _ruc_cfg()
        rate = float(cfg.get("rate_per_1000km_nzd", DEFAULT_EV_RUC_RATE_NZD))
        fee = float(cfg.get("admin_fee_nzd", DEFAULT_NZTA_ONLINE_FEE_NZD))
        snap = latest if latest is not None else store.get_latest_snapshot()
        return RucStatusResponse(
            summary=_build_ruc_summary(snap),
            quotes=quote_ruc_blocks(rate, fee),
            purchases=store.list_ruc_purchases(limit=50),
            rate_per_1000km_nzd=rate,
            admin_fee_nzd=fee,
        )

    async def _run_command(action_name: str, fn: Callable[[], dict[str, Any]]) -> CommandResponse:
        start = time.monotonic()
        cached = store.get_latest_snapshot()
        vin_masked = cached.vehicle.vin_masked if cached else "unknown"
        stale_warning = cached.freshness.warning if (cached and cached.freshness.is_stale) else None
        try:
            await asyncio.to_thread(fn)
            status = await asyncio.to_thread(resolved_provider.fetch_status)
            store.insert_snapshot(status)
            trip_engine.ingest(status, store)
            charge_engine.ingest(status, store)
            status = _attach_ruc(status)
            vin_masked = status.vehicle.vin_masked
            elapsed_ms = int((time.monotonic() - start) * 1000)
            store.record_audit(
                method="POST",
                action=action_name,
                vin_masked=vin_masked,
                ok=True,
                latency_ms=elapsed_ms,
                detail=status.freshness.warning if status.freshness.is_stale else "ok",
            )
            return CommandResponse(
                ok=True,
                action=action_name,
                vin_masked=vin_masked,
                latency_ms=elapsed_ms,
                warning=status.freshness.warning if status.freshness.is_stale else stale_warning,
                status=status,
            )
        except ProviderError as exc:
            elapsed_ms = int((time.monotonic() - start) * 1000)
            store.record_audit(
                method="POST",
                action=action_name,
                vin_masked=vin_masked,
                ok=False,
                latency_ms=elapsed_ms,
                detail=str(exc),
            )
            raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc

    @app.get("/api/v1/health", response_model=HealthResponse)
    def health() -> HealthResponse:
        latest = store.get_latest_snapshot()
        return HealthResponse(
            status="ok",
            mode=resolved_provider.mode,
            poller_running=poller.running,
            auth_enabled=bool(config.api_token),
            last_polled_utc=latest.polled_at_utc if latest else None,
            last_collect_nz=latest.freshness.collect_time_nz if latest else None,
            is_stale=latest.freshness.is_stale if latest else False,
            cloud_charge_sync_status=str(store.kv_get("cloud_charge_sync_status", "not_run")),
            counts=store.counts(),
        )

    @app.get("/api/v1/status", response_model=VehicleStatusResponse)
    async def get_status() -> VehicleStatusResponse:
        latest = store.get_latest_snapshot()
        if latest is not None:
            return _attach_ruc(latest)
        try:
            status = await asyncio.to_thread(resolved_provider.fetch_status)
        except ProviderError as exc:
            raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc
        store.insert_snapshot(status)
        trip_engine.ingest(status, store)
        charge_engine.ingest(status, store)
        return _attach_ruc(status)

    @app.post("/api/v1/refresh", response_model=VehicleStatusResponse, dependencies=[Depends(require_auth)])
    async def refresh_status() -> VehicleStatusResponse:
        start = time.monotonic()
        try:
            status = await poller.poll_once(force=False)
            if status is None:
                status = await poller.poll_once(force=True)
            assert status is not None
            status = _attach_ruc(status)
            store.record_audit(
                method="POST",
                action="refresh",
                vin_masked=status.vehicle.vin_masked,
                ok=True,
                latency_ms=int((time.monotonic() - start) * 1000),
                detail="ok",
            )
            return status
        except ProviderError as exc:
            store.record_audit(
                method="POST",
                action="refresh",
                vin_masked="unknown",
                ok=False,
                latency_ms=int((time.monotonic() - start) * 1000),
                detail=str(exc),
            )
            raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc

    @app.post("/api/v1/commands/lock", response_model=CommandResponse, dependencies=[Depends(require_auth)])
    async def cmd_lock() -> CommandResponse:
        return await _run_command("lock_vehicle", resolved_provider.lock)

    @app.post("/api/v1/commands/unlock", response_model=CommandResponse, dependencies=[Depends(require_auth)])
    async def cmd_unlock() -> CommandResponse:
        return await _run_command("unlock_vehicle", resolved_provider.unlock)

    @app.post("/api/v1/commands/boot", response_model=CommandResponse, dependencies=[Depends(require_auth)])
    async def cmd_boot(body: BootCommandRequest) -> CommandResponse:
        return await _run_command(
            "open_trunk" if body.action == "open" else "close_trunk",
            lambda: resolved_provider.boot(body.action),
        )

    @app.post("/api/v1/commands/charge-limit", response_model=CommandResponse, dependencies=[Depends(require_auth)])
    async def cmd_charge_limit(body: ChargeLimitRequest) -> CommandResponse:
        return await _run_command(
            f"set_charge_limit:{body.percent}",
            lambda: resolved_provider.set_charge_limit(body.percent),
        )

    @app.post("/api/v1/commands/charge", response_model=CommandResponse, dependencies=[Depends(require_auth)])
    async def cmd_charge(body: ChargeCommandRequest) -> CommandResponse:
        return await _run_command(
            f"charge:{body.action}",
            lambda: resolved_provider.charge(body.action),
        )

    @app.post("/api/v1/commands/climate", response_model=CommandResponse, dependencies=[Depends(require_auth)])
    async def cmd_climate(body: ClimateCommandRequest) -> CommandResponse:
        return await _run_command(
            "ac_on" if body.active else "ac_off",
            lambda: resolved_provider.climate(body.active, body.target_temp_c),
        )

    @app.post("/api/v1/commands/climate/quick", response_model=CommandResponse, dependencies=[Depends(require_auth)])
    async def cmd_quick_climate(body: QuickClimateRequest) -> CommandResponse:
        mode = body.mode
        if mode == "auto":
            latest = store.get_latest_snapshot()
            if latest is None:
                try:
                    latest = await asyncio.to_thread(resolved_provider.fetch_status)
                except ProviderError as exc:
                    raise HTTPException(status_code=exc.status_code, detail=str(exc)) from exc
            cabin = latest.climate.interior_temp_c
            if cabin is None or latest.freshness.is_stale:
                raise HTTPException(
                    status_code=409,
                    detail="Cabin temperature is unknown or stale; send mode 'cool' or 'heat' explicitly.",
                )
            if abs(cabin - body.target_temp_c) <= 0.5:
                raise HTTPException(
                    status_code=409,
                    detail=f"Cabin is already at {cabin:g} C; nothing sent.",
                )
            mode = "cool" if cabin > body.target_temp_c else "heat"
        resolved_mode = mode
        return await _run_command(
            f"quick_{resolved_mode}:{body.target_temp_c}",
            lambda: resolved_provider.quick_climate(resolved_mode, body.target_temp_c),
        )

    @app.get("/api/v1/trips", response_model=TripsResponse)
    def get_trips(limit: int = Query(default=50, ge=1, le=500)) -> TripsResponse:
        km7, avg_eff, km30 = store.trip_summaries()
        return TripsResponse(
            trips=store.list_trips(limit=limit),
            daily_cloud=store.list_daily_mileage(limit=30),
            summary_7d_km=km7,
            summary_7d_avg_eff=avg_eff,
            summary_30d_km=km30,
        )

    @app.get("/api/v1/charges", response_model=ChargesResponse)
    def get_charges(limit: int = Query(default=50, ge=1, le=500)) -> ChargesResponse:
        kwh, nzd = store.current_month_charge_totals()
        latest = store.get_latest_snapshot()
        active_limit = (
            latest.battery.charge_limit_percent
            if latest is not None
            else int(store.kv_get("charge_limit_percent", 90))
        )
        return ChargesResponse(
            charges=store.list_charges(limit=limit),
            month_total_kwh=kwh,
            month_total_nzd=nzd,
            cloud_sync_status=str(store.kv_get("cloud_charge_sync_status", "not_run")),
            active_limit_percent=active_limit,
        )

    @app.get("/api/v1/ruc", response_model=RucStatusResponse)
    async def get_ruc() -> RucStatusResponse:
        latest = store.get_latest_snapshot()
        if latest is None:
            try:
                latest = await asyncio.to_thread(resolved_provider.fetch_status)
                store.insert_snapshot(latest)
            except ProviderError:
                latest = None
        return _build_ruc_response(latest)

    @app.post("/api/v1/ruc/config", response_model=RucStatusResponse, dependencies=[Depends(require_auth)])
    def update_ruc_config(body: RucConfigUpdateRequest) -> RucStatusResponse:
        cfg = _ruc_cfg()
        block_start = (
            body.block_start_km
            if body.block_start_km is not None and body.block_start_km < body.licensed_to_km
            else max(0, body.licensed_to_km - 1000)
        )
        cfg.update(
            {
                "plate": body.plate.strip().upper() if body.plate else cfg.get("plate"),
                "licensed_to_km": int(body.licensed_to_km),
                "block_start_km": int(block_start),
                "warn_km": int(body.warn_km),
                "critical_km": int(min(body.critical_km, body.warn_km)),
                "rate_per_1000km_nzd": float(cfg.get("rate_per_1000km_nzd", DEFAULT_EV_RUC_RATE_NZD)),
                "admin_fee_nzd": float(cfg.get("admin_fee_nzd", DEFAULT_NZTA_ONLINE_FEE_NZD)),
            }
        )
        store.kv_set("ruc_config", cfg)
        latest = store.get_latest_snapshot()
        store.record_audit(
            method="POST",
            action="ruc:config",
            vin_masked=latest.vehicle.vin_masked if latest else "local",
            ok=True,
            latency_ms=1,
            detail=f"licensed_to_km={body.licensed_to_km}",
        )
        return _build_ruc_response(latest)

    @app.post("/api/v1/ruc/purchases", response_model=RucStatusResponse, dependencies=[Depends(require_auth)])
    def record_ruc_purchase(body: RucPurchaseCreateRequest) -> RucStatusResponse:
        cfg = _ruc_cfg()
        latest = store.get_latest_snapshot()
        rate = float(cfg.get("rate_per_1000km_nzd", DEFAULT_EV_RUC_RATE_NZD))
        fee = float(cfg.get("admin_fee_nzd", DEFAULT_NZTA_ONLINE_FEE_NZD))
        current_limit = int(cfg["licensed_to_km"]) if cfg.get("licensed_to_km") is not None else None
        odo_int = int(round(latest.driving.odometer_km)) if (latest and latest.driving.odometer_km is not None) else 0
        added_km = body.units_1000km * 1000

        if body.end_km is not None:
            end_km = int(body.end_km)
            start_km = max(0, end_km - added_km)
        else:
            start_km = current_limit if current_limit is not None else odo_int
            end_km = start_km + added_km

        cost_nzd = round(body.units_1000km * rate, 2)
        store.insert_ruc_purchase(
            units_1000km=body.units_1000km,
            start_km=start_km,
            end_km=end_km,
            cost_nzd=cost_nzd,
            admin_fee_nzd=fee,
            licence_number=body.licence_number,
            source="manual",
            notes=body.notes,
        )
        cfg["licensed_to_km"] = end_km
        cfg["block_start_km"] = start_km
        cfg.setdefault("warn_km", 500)
        cfg.setdefault("critical_km", 150)
        cfg["rate_per_1000km_nzd"] = rate
        cfg["admin_fee_nzd"] = fee
        store.kv_set("ruc_config", cfg)
        store.record_audit(
            method="POST",
            action="ruc:purchase",
            vin_masked=latest.vehicle.vin_masked if latest else "local",
            ok=True,
            latency_ms=1,
            detail=f"+{added_km}km -> {end_km}km",
        )
        return _build_ruc_response(latest)

    @app.post("/api/v1/ruc/import-receipt", response_model=RucStatusResponse, dependencies=[Depends(require_auth)])
    def import_ruc_receipt(body: RucReceiptImportRequest) -> RucStatusResponse:
        try:
            parsed = parse_nzta_ruc_receipt(body.text)
        except ValueError as exc:
            raise HTTPException(status_code=422, detail=str(exc)) from exc

        cfg = _ruc_cfg()
        latest = store.get_latest_snapshot()
        rate = float(cfg.get("rate_per_1000km_nzd", DEFAULT_EV_RUC_RATE_NZD))
        fee = float(cfg.get("admin_fee_nzd", DEFAULT_NZTA_ONLINE_FEE_NZD))

        end_km = int(parsed["end_km"])
        prev_limit = int(cfg["licensed_to_km"]) if cfg.get("licensed_to_km") is not None else max(0, end_km - 1000)
        start_km = int(parsed["start_km"]) if parsed.get("start_km") is not None else prev_limit
        if start_km >= end_km:
            start_km = max(0, end_km - 1000)
        units = max(1, round((end_km - start_km) / 1000))

        store.insert_ruc_purchase(
            units_1000km=units,
            start_km=start_km,
            end_km=end_km,
            cost_nzd=round(units * rate, 2),
            admin_fee_nzd=fee,
            licence_number=parsed.get("licence_number"),
            source="nzta_receipt",
            notes="Imported from pasted NZTA confirmation text",
        )
        cfg["licensed_to_km"] = end_km
        cfg["block_start_km"] = start_km
        if parsed.get("plate"):
            cfg["plate"] = parsed["plate"]
        cfg.setdefault("warn_km", 500)
        cfg.setdefault("critical_km", 150)
        cfg["rate_per_1000km_nzd"] = rate
        cfg["admin_fee_nzd"] = fee
        store.kv_set("ruc_config", cfg)
        store.record_audit(
            method="POST",
            action="ruc:import_receipt",
            vin_masked=latest.vehicle.vin_masked if latest else "local",
            ok=True,
            latency_ms=1,
            detail=f"end_km={end_km}",
        )
        return _build_ruc_response(latest)

    @app.get("/api/v1/audit", response_model=list[AuditEntryDTO])
    def get_audit(limit: int = Query(default=50, ge=1, le=500)) -> list[AuditEntryDTO]:
        return store.list_audit(limit=limit)

    return app
