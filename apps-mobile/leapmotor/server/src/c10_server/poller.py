"""Adaptive background telemetry poller feeding SQLite and trip/charge session engines."""

from __future__ import annotations

import asyncio
import logging
import time

from .config import ServerConfig
from .models import VehicleStatusResponse
from .provider import ProviderError, VehicleProvider
from .sessions import ChargeSessionEngine, TripSessionEngine
from .storage import TelemetryStore

logger = logging.getLogger("c10_server.poller")


class TelemetryPoller:
    def __init__(
        self,
        *,
        config: ServerConfig,
        provider: VehicleProvider,
        store: TelemetryStore,
        trip_engine: TripSessionEngine,
        charge_engine: ChargeSessionEngine,
    ) -> None:
        self.config = config
        self.provider = provider
        self.store = store
        self.trip_engine = trip_engine
        self.charge_engine = charge_engine
        self._task: asyncio.Task[None] | None = None
        self._stop_event = asyncio.Event()
        self._last_refresh_ts: float = 0.0
        self._last_history_sync_ts: float = 0.0

    @property
    def running(self) -> bool:
        return self._task is not None and not self._task.done()

    def start(self) -> None:
        if self.running:
            return
        self._stop_event.clear()
        self._task = asyncio.create_task(self._loop(), name="c10-telemetry-poller")

    async def stop(self) -> None:
        if not self._task:
            return
        self._stop_event.set()
        try:
            await asyncio.wait_for(self._task, timeout=5.0)
        except (asyncio.TimeoutError, asyncio.CancelledError):
            self._task.cancel()
        self._task = None

    async def poll_once(self, *, force: bool = False) -> VehicleStatusResponse | None:
        now = time.monotonic()
        if not force and (now - self._last_refresh_ts) < 10.0:
            return self.store.get_latest_snapshot()
        self._last_refresh_ts = now
        status = await asyncio.to_thread(self.provider.fetch_status)
        self.store.insert_snapshot(status)
        self.trip_engine.ingest(status, self.store)
        self.charge_engine.ingest(status, self.store)
        if (now - self._last_history_sync_ts) >= 1800.0:
            self._last_history_sync_ts = now
            try:
                await asyncio.to_thread(self.provider.sync_cloud_history, self.store)
            except Exception as exc:
                logger.warning("Cloud history sync skipped: %s", exc)
        return status

    def _next_interval(self, status: VehicleStatusResponse | None) -> int:
        if status is None:
            return self.config.poll_idle_sec
        active = (
            status.driving.ignition_on3
            or (status.driving.speed_kmh or 0.0) > 1.0
            or status.battery.charger_state in ("ac", "dc")
        )
        return self.config.poll_active_sec if active else self.config.poll_idle_sec

    async def _loop(self) -> None:
        last_status: VehicleStatusResponse | None = None
        while not self._stop_event.is_set():
            try:
                last_status = await self.poll_once(force=True)
            except ProviderError as exc:
                logger.warning("Telemetry poll failed: %s", exc)
            except Exception as exc:
                logger.exception("Unexpected poller error: %s", exc)
            wait_sec = self._next_interval(last_status)
            try:
                await asyncio.wait_for(self._stop_event.wait(), timeout=wait_sec)
            except asyncio.TimeoutError:
                continue
