"""API endpoint, auth, audit log, and LAN bind-safety tests."""

from __future__ import annotations

from pathlib import Path

from fastapi.testclient import TestClient
import pytest

from c10_server.app import create_app
from c10_server.cli import validate_bind_safety
from c10_server.config import ServerConfig


def _make_client(tmp_path: Path, *, api_token: str | None = None) -> TestClient:
    cfg = ServerConfig(
        demo_mode=True,
        db_path=tmp_path / "api.db",
        api_token=api_token,
    )
    app = create_app(cfg, enable_poller=False)
    return TestClient(app)


def test_demo_endpoints_full_lifecycle(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        h = client.get("/api/v1/health")
        assert h.status_code == 200
        assert h.json()["mode"] == "demo"

        st = client.get("/api/v1/status")
        assert st.status_code == 200
        assert st.json()["battery"]["precise_soc"] == 78.4
        assert st.json()["security"]["locked"] is True
        assert st.json()["tires"]["fl_psi"] == 36.3

        # Unlock / Lock
        u = client.post("/api/v1/commands/unlock")
        assert u.status_code == 200
        assert u.json()["status"]["security"]["locked"] is False
        lk = client.post("/api/v1/commands/lock")
        assert lk.status_code == 200
        assert lk.json()["status"]["security"]["locked"] is True

        # Boot open / close
        bo = client.post("/api/v1/commands/boot", json={"action": "open"})
        assert bo.status_code == 200
        assert bo.json()["status"]["security"]["boot_open"] is True
        bc = client.post("/api/v1/commands/boot", json={"action": "close"})
        assert bc.status_code == 200
        assert bc.json()["status"]["security"]["boot_open"] is False

        # Charge limit valid & invalid
        lim100 = client.post("/api/v1/commands/charge-limit", json={"percent": 100})
        assert lim100.status_code == 200
        assert lim100.json()["status"]["battery"]["charge_limit_percent"] == 100
        assert client.post("/api/v1/commands/charge-limit", json={"percent": 10}).status_code == 422

        # Charge stop / start / unlock_plug
        cs = client.post("/api/v1/commands/charge", json={"action": "stop"})
        assert cs.status_code == 200
        assert cs.json()["status"]["battery"]["charger_state"] == "plugged"
        cup = client.post("/api/v1/commands/charge", json={"action": "unlock_plug"})
        assert cup.status_code == 200
        assert cup.json()["status"]["battery"]["charger_state"] == "unplugged"
        cst = client.post("/api/v1/commands/charge", json={"action": "start"})
        assert cst.status_code == 200
        assert cst.json()["status"]["battery"]["charger_state"] == "ac"

        # Climate
        cl = client.post("/api/v1/commands/climate", json={"active": True, "target_temp_c": 22})
        assert cl.status_code == 200
        assert cl.json()["status"]["climate"]["active"] is True
        assert cl.json()["status"]["climate"]["target_temp_c"] == 22.0

        # Refresh
        rf = client.post("/api/v1/refresh")
        assert rf.status_code == 200

        # History endpoints
        trips = client.get("/api/v1/trips")
        assert trips.status_code == 200
        assert len(trips.json()["trips"]) >= 2
        assert trips.json()["summary_7d_km"] > 0

        charges = client.get("/api/v1/charges")
        assert charges.status_code == 200
        assert len(charges.json()["charges"]) >= 2
        assert charges.json()["active_limit_percent"] == 100

        audit = client.get("/api/v1/audit")
        assert audit.status_code == 200
        assert len(audit.json()) >= 9


def test_bearer_token_enforcement_on_every_endpoint(tmp_path: Path) -> None:
    with _make_client(tmp_path, api_token="secret-c10-token") as client:
        for path in ("health", "status", "trips", "charges", "ruc", "audit"):
            assert client.get(f"/api/v1/{path}").status_code == 401, path
            assert client.get(f"/api/v1/{path}", headers={"Authorization": "Bearer secret-c10-token"}).status_code == 200, path

        assert client.post("/api/v1/commands/unlock").status_code == 401
        assert client.post("/api/v1/commands/unlock", headers={"Authorization": "Bearer wrong"}).status_code == 401
        assert client.post("/api/v1/refresh").status_code == 401

        ok = client.post("/api/v1/commands/unlock", headers={"Authorization": "Bearer secret-c10-token"})
        assert ok.status_code == 200
        assert ok.json()["status"]["security"]["locked"] is False


def test_cli_refuses_unauthenticated_lan_bind() -> None:
    unsafe = ServerConfig(demo_mode=True, host="0.0.0.0", port=8787, api_token=None, allow_insecure_lan=False)
    with pytest.raises(SystemExit):
        validate_bind_safety(unsafe)

    # Safe with token, loopback, or explicit override
    validate_bind_safety(ServerConfig(demo_mode=True, host="0.0.0.0", api_token="tok"))
    validate_bind_safety(ServerConfig(demo_mode=True, host="127.0.0.1", api_token=None))
    validate_bind_safety(ServerConfig(demo_mode=True, host="0.0.0.0", api_token=None, allow_insecure_lan=True))
    # A real car always needs a proper key, even on this computer.
    for token in (None, "short"):
        with pytest.raises(SystemExit):
            validate_bind_safety(ServerConfig(demo_mode=False, host="127.0.0.1", api_token=token, allow_insecure_lan=True))
    validate_bind_safety(ServerConfig(demo_mode=False, host="0.0.0.0", api_token="k" * 20))



def test_quick_climate_auto_and_explicit(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        # Demo cabin is 19.5 C, so auto to 21 must choose heat.
        auto = client.post("/api/v1/commands/climate/quick", json={})
        assert auto.status_code == 200
        assert auto.json()["action"] == "quick_heat:21"
        assert auto.json()["status"]["climate"]["active"] is True
        assert auto.json()["status"]["climate"]["target_temp_c"] == 21.0

        cool = client.post("/api/v1/commands/climate/quick", json={"mode": "cool", "target_temp_c": 20})
        assert cool.status_code == 200
        assert cool.json()["action"] == "quick_cool:20"

        # Demo reports cabin == target while climate is active, so auto has nothing to do.
        hold = client.post("/api/v1/commands/climate/quick", json={"mode": "auto", "target_temp_c": 20})
        assert hold.status_code == 409

        bad = client.post("/api/v1/commands/climate/quick", json={"mode": "cool", "target_temp_c": 40})
        assert bad.status_code == 422


def test_quick_climate_requires_token(tmp_path: Path) -> None:
    with _make_client(tmp_path, api_token="secret-token") as client:
        assert client.post("/api/v1/commands/climate/quick", json={"mode": "cool"}).status_code == 401
        ok = client.post(
            "/api/v1/commands/climate/quick",
            json={"mode": "cool"},
            headers={"Authorization": "Bearer secret-token"},
        )
        assert ok.status_code == 200
