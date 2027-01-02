"""Tests for NZ EV Road User Charges (RUC) calculations, receipt parser, and API endpoints."""

from __future__ import annotations

from pathlib import Path

from fastapi.testclient import TestClient
import pytest

from c10_server.app import create_app
from c10_server.config import ServerConfig
from c10_server.ruc import (
    DEFAULT_EV_RUC_RATE_NZD,
    DEFAULT_NZTA_ONLINE_FEE_NZD,
    compute_ruc_status,
    parse_nzta_ruc_receipt,
    quote_ruc_blocks,
)


def _make_client(tmp_path: Path, *, api_token: str | None = None) -> TestClient:
    cfg = ServerConfig(
        demo_mode=True,
        db_path=tmp_path / "ruc.db",
        api_token=api_token,
    )
    app = create_app(cfg, enable_poller=False)
    return TestClient(app)


def test_ruc_block_quotes_match_nzta_ev_rates() -> None:
    quotes = {q.units_1000km: q for q in quote_ruc_blocks(DEFAULT_EV_RUC_RATE_NZD, DEFAULT_NZTA_ONLINE_FEE_NZD)}
    assert quotes[1].total_nzd == 88.44
    assert quotes[5].total_nzd == 392.44
    assert quotes[10].total_nzd == 772.44
    assert quotes[10].effective_per_1000km_nzd < quotes[1].effective_per_1000km_nzd


def test_compute_ruc_status_alert_levels() -> None:
    assert compute_ruc_status(4812.0, None).alert_level == "unconfigured"

    cfg = {"plate": "C10EV", "licensed_to_km": 5200, "block_start_km": 200, "warn_km": 500, "critical_km": 150}

    ok = compute_ruc_status(4500.0, cfg, daily_avg_km=30.0)
    assert ok.alert_level == "ok"
    assert ok.should_notify is False
    assert ok.remaining_km == 700.0

    warn = compute_ruc_status(4812.0, cfg, daily_avg_km=38.8)
    assert warn.alert_level == "warning"
    assert warn.should_notify is True
    assert warn.remaining_km == 388.0
    assert warn.estimated_days_left == 10.0

    crit = compute_ruc_status(5100.0, cfg, daily_avg_km=25.0)
    assert crit.alert_level == "critical"
    assert crit.should_notify is True

    over = compute_ruc_status(5250.0, cfg, daily_avg_km=25.0)
    assert over.alert_level == "overdue"
    assert over.should_notify is True
    assert over.remaining_km == -50.0


def test_parse_nzta_ruc_receipt() -> None:
    receipt = """
    Waka Kotahi NZ Transport Agency
    Road User Charges confirmation
    Plate: QWE987
    Licence number: 94827165
    Start distance: 5,200 km
    End distance: 10,200 km
    Total paid: $392.44
    """
    parsed = parse_nzta_ruc_receipt(receipt)
    assert parsed["plate"] == "QWE987"
    assert parsed["licence_number"] == "94827165"
    assert parsed["start_km"] == 5200
    assert parsed["end_km"] == 10200

    with pytest.raises(ValueError):
        parse_nzta_ruc_receipt("Thanks for your order — no distance here.")


def test_ruc_api_endpoints_and_purchase_flow(tmp_path: Path) -> None:
    with _make_client(tmp_path, api_token="ruc-secret") as client:
        headers = {"Authorization": "Bearer ruc-secret"}
        st = client.get("/api/v1/status", headers=headers)
        assert st.status_code == 200
        ruc = st.json()["ruc"]
        assert ruc["licensed_to_km"] == 5200
        assert ruc["remaining_km"] == 388.0
        assert ruc["alert_level"] == "warning"
        assert ruc["should_notify"] is True

        r0 = client.get("/api/v1/ruc", headers=headers)
        assert r0.status_code == 200
        assert len(r0.json()["purchases"]) == 1
        assert len(r0.json()["quotes"]) == 4

        # Mutating endpoints require bearer token
        assert client.post("/api/v1/ruc/purchases", json={"units_1000km": 5}).status_code == 401

        # Record a +5,000 km top-up -> 10,200 km, clears warning
        rp = client.post("/api/v1/ruc/purchases", json={"units_1000km": 5, "licence_number": "NZTA-123"}, headers=headers)
        assert rp.status_code == 200
        summary = rp.json()["summary"]
        assert summary["licensed_to_km"] == 10200
        assert summary["alert_level"] == "ok"
        assert summary["should_notify"] is False
        assert len(rp.json()["purchases"]) == 2
        assert rp.json()["purchases"][0]["total_nzd"] == 392.44

        # Update config manually
        rc = client.post(
            "/api/v1/ruc/config",
            json={"plate": "NEWEV1", "licensed_to_km": 4900, "warn_km": 500, "critical_km": 150},
            headers=headers,
        )
        assert rc.status_code == 200
        assert rc.json()["summary"]["plate"] == "NEWEV1"
        assert rc.json()["summary"]["alert_level"] == "critical"

        # Import NZTA receipt text
        imp = client.post(
            "/api/v1/ruc/import-receipt",
            json={"text": "NZTA RUC Receipt\nPlate: MYC10\nStart distance: 4,900 km\nEnd distance: 14,900 km\nLicence number: RUC99881"},
            headers=headers,
        )
        assert imp.status_code == 200
        assert imp.json()["summary"]["licensed_to_km"] == 14900
        assert imp.json()["summary"]["plate"] == "MYC10"
        assert imp.json()["summary"]["alert_level"] == "ok"

        # Invalid receipt returns 422
        bad = client.post("/api/v1/ruc/import-receipt", json={"text": "random text without km"}, headers=headers)
        assert bad.status_code == 422
