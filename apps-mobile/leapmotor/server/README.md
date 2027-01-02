# Leapmotor C10 Local API Bridge (`server/`)

Self-hosted FastAPI bridge, adaptive background telemetry poller, and SQLite trip/charge logger for the **Leapmotor C10**. Built with `uv` on Python 3.12 and `leapmotor-api>=0.6.0`.

Designed to sit between the Leapmotor cloud gateway and your custom iOS companion app (`../ios-client/`), fixing two major pain points of the official app:

1. **Per-trip & charging session history** — Leapmotor's cloud only serves the latest frame plus daily mileage totals. This server polls adaptively (`60s` active / `600s` idle) and records trips, AC/DC charges, peak kW, kWh, and NZD cost estimates in local SQLite (`WAL` mode).
2. **NZDT (`UTC+13:00`) timezone bug & Southern Hemisphere GPS fix** — Never sends `GMT+13:00` to `get_charging_daily_detail` (tries `GMT+00:00`, then `GMT+12:00` with `end_time=today`), persists `HemisphereGuard` state across restarts, and explicitly flags stale T-Box frames so cached data never masquerades as live.

---

## Quick Start

### 1. Run in stateful demo mode right now (no cloud credentials needed)
```bash
cd apps-mobile/leapmotor/server
uv sync
uv run c10-server --demo
```
Open `http://127.0.0.1:8787/docs` for interactive Swagger UI, or inspect `GET /api/v1/status`, `GET /api/v1/trips`, and `GET /api/v1/charges`.

### 2. Run in live mode (after 4G T-Box recovers)
```bash
cp .env.example .env
# Edit .env with a SECONDARY shared Leapmotor account (recommended), 4-digit PIN, and C10_API_TOKEN
uv run c10-server
```
To expose to your iPhone over LAN/Tailscale:
```bash
export C10_API_TOKEN="$(python3 -c 'import secrets; print(secrets.token_urlsafe(32))')"
uv run c10-server --host 0.0.0.0 --port 8787
```
*(Live mode refuses to start without a `C10_API_TOKEN` of at least 20 characters, even on localhost. `--allow-insecure-lan` only works in demo mode.)*

---

## API Endpoints (`/api/v1/*`)

| Method | Path | Auth (always, except in demo mode without a key) | Purpose |
| :--- | :--- | :--- | :--- |
| `GET` | `/api/v1/health` | Bearer | Server mode, poller state, staleness, DB counts |
| `GET` | `/api/v1/status` | Bearer | Latest vehicle snapshot (battery, lock, boot, climate, tyres, GPS, freshness) |
| `POST` | `/api/v1/refresh` | Bearer | Trigger a 10s-debounced cloud poll |
| `POST` | `/api/v1/commands/lock` | Bearer | Lock doors (`lock_vehicle`) |
| `POST` | `/api/v1/commands/unlock` | Bearer | Unlock doors (`unlock_vehicle`) |
| `POST` | `/api/v1/commands/boot` | Bearer | `{"action": "open" \| "close"}` tailgate |
| `POST` | `/api/v1/commands/charge-limit` | Bearer | `{"percent": 50..100}` (e.g., `90` or `100`) |
| `POST` | `/api/v1/commands/charge` | Bearer | `{"action": "start" \| "stop" \| "unlock_plug"}` |
| `POST` | `/api/v1/commands/climate` | Bearer | `{"active": bool, "target_temp_c": 16..32}` |
| `POST` | `/api/v1/commands/climate/quick` | Bearer | `{"mode": "cool" \| "heat" \| "auto", "target_temp_c": 16..32}` fast cool/heat (`quick_cool` / `quick_heat`); `auto` picks from cabin temp, `409` if unknown, stale or already at target |
| `GET` | `/api/v1/trips` | Bearer | Recorded local trips + cloud daily mileage + 7d/30d summaries |
| `GET` | `/api/v1/charges` | Bearer | Recorded local + cloud charge sessions, monthly kWh/NZD totals |
| `GET` | `/api/v1/ruc` | Bearer | NZ EV RUC balance vs live odometer, alert level, block quotes, purchase log |
| `POST` | `/api/v1/ruc/config` | Bearer | Set plate, `licensed_to_km`, `warn_km`, `critical_km` thresholds |
| `POST` | `/api/v1/ruc/purchases` | Bearer | Log a `1,000 km` block top-up (`$76.00/1k + $12.44` fee) and advance limit |
| `POST` | `/api/v1/ruc/import-receipt` | Bearer | Parse pasted NZTA confirmation email text and update licensed limit |
| `GET` | `/api/v1/audit` | Bearer | Audit trail of every control command & refresh (masked VIN, latency, status) |

---

## What It Touches, Stores, and Sends

- **Local files read**: Optional `.env`, `LEAPMOTOR_CERT_PATH` and `LEAPMOTOR_KEY_PATH` (defaulting to `../wifi-probe/certs/app_cert.pem` and `app_key.pem` in live mode).
- **Local storage written**: Single SQLite WAL file (`C10_DB_PATH`, default `c10_telemetry.db`) containing `snapshots`, `trips`, `charges`, `daily_mileage`, `audit_log`, and `kv_store` (`hemisphere_guard`, `charge_limit_percent`, `cloud_charge_sync_status`). VINs stored in `snapshots` and `audit_log` are masked (`LFZB****0000`).
- **Outbound network**:
  - **Demo mode (`--demo`)**: **Zero** outbound network requests.
  - **Live mode**: Connects **only** to `LEAPMOTOR_BASE_URL` (default `https://appgateway.leapmotor-international.de`) over mTLS using `leapmotor-api`, and only after the server proves it holds a known key. Proxy settings in your environment are ignored.
- **What it does NOT do**:
  - Does not send analytics, telemetry, or credentials to any third-party service.
  - Does not log plaintext passwords, PINs, bearer tokens, or full VINs.
  - Does not fabricate trips or charging sessions from stale frames (`is_stale == true`).
  - Does not connect to your car directly over Wi-Fi (stock Leap OS exposes no local Wi-Fi HTTP/ADB control API).

---

## Honest Security & Operational Caveats

- **Shared secondary account**: Logging into the same Leapmotor account from both this server and the official phone app invalidates session tokens on one side. Create a second account and share the C10 to it.
- **No TLS built into Uvicorn here**: For phone access outside localhost, put this behind **Tailscale**, **WireGuard**, or a reverse proxy with HTTPS, and always set a strong `C10_API_TOKEN`.
- **Cloud-only controls**: Every `POST /api/v1/commands/*` call requires a live 4G T-Box on the C10 and your 4-digit `LEAPMOTOR_PIN`.
- **Every endpoint needs the key**, reads included, because they return the car's location and lock state. Anyone with the key can also unlock the car: the PIN is on the server, so the key is enough.
- **Cost estimates are approximate**: NZD charging costs use flat `C10_HOME_AC_NZD_PER_KWH` / `C10_PUBLIC_DC_NZD_PER_KWH` rates and SoC-delta × `C10_BATTERY_USABLE_KWH` (`69.9` kWh) until cloud session kWh reporting is verified.
- **NZTA RUC integration**: NZTA does not offer a free public consumer RUC lookup/purchase API, and `transact.nzta.govt.nz` requires RealMe/payment authentication. This server tracks your licensed limit locally, compares it to your C10's odometer for low-balance alerts, parses pasted NZTA receipt text, and hands off 1-tap purchases to `https://transact.nzta.govt.nz/transactions/RoadUserCharges/entry`.
- **Secrets are stored in plain text**: `.env` holds your Leapmotor password and PIN, and the SQLite file holds where the car has been. Neither is encrypted beyond your disk's own encryption.
- **Leapmotor's server key is pinned** ([`pinning.py`](src/c10_server/pinning.py)), because `leapmotor-api` turns certificate checks off. If Leapmotor changes it, the server stops and shows the new key. Check it's genuine, then set `LEAPMOTOR_SERVER_PINS`.

---

## Verification

```bash
uv run pytest -v
uvx pip-audit --path .venv/lib/python3.12/site-packages
```
