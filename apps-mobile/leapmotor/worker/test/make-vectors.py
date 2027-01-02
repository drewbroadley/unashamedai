"""Writes vectors.json: what the original Python code produces for made-up inputs.

Run from ../server:  uv run python ../worker/test/make-vectors.py
"""
import json, random, tempfile
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch

from c10_server import provider as P
from c10_server.config import ServerConfig, format_nz
from c10_server.ruc import compute_ruc_status, parse_nzta_ruc_receipt, quote_ruc_blocks
from c10_server.storage import TelemetryStore
from leapmotor_api import HemisphereGuard, crypto
from leapmotor_api.models import Vehicle, VehicleStatus
from urllib.parse import quote

rnd = random.Random(10)
NOW = datetime(2026, 12, 20, 1, 2, 3, tzinfo=timezone.utc)
out = {}

ids = [(str(rnd.randrange(10**18, 10**19)), "".join(rnd.choices("0123456789abcdef", k=32))) for _ in range(200)]
out["p12"] = [[i, u, crypto.derive_account_p12_password(i, u)] for i, u in ids]
out["sign_key"] = [["ikm", "salt", "info", crypto.derive_sign_key("ikm", "salt", "info").hex()]]
token = "h" * 20 + ".eyJ1c2VyX25hbWUiOiJhLGIsZGV2aWNlOTksZCJ9." + "s" * 40
out["device"] = [[token, "fb", crypto.derive_session_device_id(token, "fb")], ["bad", "fb", crypto.derive_session_device_id("bad", "fb")]]
out["pin"] = [["0000", t, crypto.encrypt_operate_password("0000", t)] for t in (token, "short")]
out["quote"] = [[s, quote(s, safe="")] for s in ("a b+c/d=e&f!'()*~-._", "é中", '{"value":"lock"}')]

with patch.object(crypto.random, "randint", return_value=1234567), patch.object(crypto.time, "time", return_value=1767000000.5):
    key = crypto.derive_sign_key("ikm", "salt", "info")
    base = dict(sign_key=key, device_id="dev")
    out["login_headers"] = crypto.build_login_headers(device_id="dev", username="me@example.com", password="p&ss").to_dict()
    out["signed"] = [
        [{}, crypto.build_signed_headers(**base).sign],
        [{"vin": "VIN1"}, crypto.build_signed_headers(**base, vin="VIN1").sign],
        [{"vin": "VIN1", "operatePassword": "PW"}, crypto.build_operpwd_verify_headers(**base, vin="VIN1", operation_password="PW").sign],
        [{"vin": "VIN1", "operatePassword": "PW", "cmdContent": "{}", "cmdId": "110"}, crypto.build_remote_ctl_write_headers(**base, vin="VIN1", cmd_content="{}", cmd_id="110", operation_password="PW").sign],
        [{"remoteCtlId": "77"}, crypto.build_remote_ctl_result_headers(**base, remote_ctl_id="77").sign],
        [{"refreshToken": "R"}, crypto.build_signed_headers(**base, body_params={"refreshToken": "R"}).sign],
    ]

out["round"] = [[x, n, round(x, n)] for x, n in
    [(0.5, 0), (1.5, 0), (2.5, 0), (-2.5, 0), (2.675, 2), (0.125, 2), (0.375, 2), (36.25, 1), (36.35, 1), (1e-9, 2)] + [(rnd.uniform(-9999, 9999), rnd.randrange(3)) for _ in range(500)]]
out["nz"] = [[t, format_nz(datetime.fromtimestamp(t, timezone.utc))] for t in [1775311199, 1775311200, 1790431199, 1790431200, 1796422628] + [rnd.randrange(1.6e9.__int__(), 1.9e9.__int__()) for _ in range(50)]]


class Clock(datetime):
    @classmethod
    def now(cls, tz=None):
        return NOW.astimezone(tz) if tz else NOW.replace(tzinfo=None)


def status(raw, guard=None):
    store = TelemetryStore(Path(tempfile.mkdtemp()) / "t.db")
    provider = P.LiveLeapmotorProvider(ServerConfig(operation_password="0000"), store)
    provider._guard = HemisphereGuard(state=guard)
    vehicle = Vehicle.from_dict({"vin": "LFZTESTVIN0001234", "carType": "C10", "vinNickname": None}, False)
    provider._call_with_reauth = lambda fn: (fn(type("C", (), {"get_vehicle_status": lambda s, v: provider._guard.apply(v.vin, VehicleStatus.from_dict(raw))})(), vehicle))
    with patch.object(P, "datetime", Clock):
        return json.loads(provider.fetch_status().model_dump_json())


def raw(signal=None, **top):
    s = {"1204": 64, "100003": 64.3, "3260": 270, "1200": 0, "1178": -1.2, "1177": 388.4, "1149": 0, "47": 0, "1197": 0, "48": 1,
         "1319": 0, "1318": 5210, "1010": 0, "1938": 0, "2183": 21, "1349": 24.5, "1298": 1, "1277": 0, "1278": 0, "1279": 0, "1280": 0, "1281": 0,
         "2667": 250, "2653": 247, "2646": 255, "2660": 252, "2641": 0, "2648": 0, "2655": 0, "2662": 0, "1258": 0, "3636": 0, "2": 174.77, "3": -41.28}
    for k, v in (signal or {}).items():
        s.pop(k, None) if v is None else s.__setitem__(k, v)
    return {"signal": s, "config": {"3": {"percent": 90}}, "collectTime": "2026-12-20 01:00:00", **top}

south = {"LFZTESTVIN0001234": {"latitude": {"sign": -1, "last": -41.28}}}
cases = [
    [raw(), None], [raw(collectTime="2026-12-04 22:17:08"), None], [raw(collectTime="nonsense"), None],
    [raw({"1149": 1, "47": 1, "1178": -28.4, "1200": 65}), None], [raw({"1149": 1, "1197": 1, "1178": 215}), None],
    [raw({"1149": 2}), None], [raw({"1149": 6}), None], [raw({"47": 1}), None], [raw({"1149": 9}), None],
    [raw({"1281": 1, "1279": 1, "1298": 0, "3636": 1, "48": 0, "2648": 1}), None],
    [raw({"3": 41.28}), south], [raw({"3": None, "3725": 41.28}), south], [raw({"3": None, "3725": 41.28}), None], [raw({"3": 0.1}), {"LFZTESTVIN0001234": {"latitude": {"sign": -1, "last": -0.2}}}],
    [raw({k: None for k in ("100003", "1178", "3636", "48", "2667", "2641", "1349", "2", "3")}, config={}), None],
    [{"soc": 50, "chargeState": 0, "outdoorTemp": 12, "latitude": 41.0, "longitude": 174.0, "driverDoorLockStatus": True, "collectTime": "2026-12-20 00:59:59"}, None], [{}, None],
]
out["status"] = [[r, g or {}, status(r, g)] for r, g in cases]

cfg = {"plate": "c10ev", "licensed_to_km": 5200, "block_start_km": 200, "warn_km": 500, "critical_km": 150}
out["ruc"] = [[o, c, d, json.loads(compute_ruc_status(o, c, d).model_dump_json())] for o, c, d in
    [(4812.0, {}, None), (4500.0, cfg, 30.0), (4812.0, cfg, 38.8), (5100.0, cfg, 25.0), (5250.0, cfg, 25.0), (None, cfg, 20.0), (4699.5, cfg, None), (14000.2, {"licensed_to_km": 15000}, 40.0)]]
out["quotes"] = [json.loads(q.model_dump_json()) for q in quote_ruc_blocks()]
receipts = ["Plate: QWE987\nLicence number: 94827165\nStart distance: 5,200 km\nEnd distance: 10,200 km", "Licensed to 12,000", "From: 4,000 km to: 9,000 km rego ABC12", "End distance: 5 km", "thanks"]
out["receipts"] = []
for t in receipts:
    try: out["receipts"].append([t, parse_nzta_ruc_receipt(t)])
    except ValueError: out["receipts"].append([t, None])

Path(__file__).with_name("vectors.json").write_text(json.dumps(out, ensure_ascii=False, separators=(",", ":")) + "\n")
print({k: len(v) for k, v in out.items()})
