# Leapmotor C10 — Local Wi-Fi IP Probe & Cloud Health Check

Two read-only CLI checks to get ground truth on why the official Leapmotor app is failing and whether your C10 exposes anything usable over home Wi-Fi:

1. **`probe <ip>`** — Checks whether the car's Wi-Fi IP answers ICMP ping, ARP, common (or all 65,535) TCP ports, HTTP/HTTPS banners, Android ADB (`5555`/`5556`) handshake banner, and unicast SSDP (`UDP 1900`).
2. **`wake <mac>`** — Sends a local Wake-on-LAN (WoL) UDP magic-packet burst and optionally waits for and probes `--ip` if it comes online.
3. **`cloud-check`** — Connects read-only to Leapmotor's cloud gateway via [`leapmotor-api`](https://github.com/markoceri/leapmotor-api) (using mTLS client certs + the NZDT `GMT+13:00 → GMT+12:00` offset clamp) to tell whether **only the official iOS app** is broken or whether the **car's T-Box/eSIM** is genuinely offline.

---

## Setup

Requires Python **3.12+** and [`uv`](https://docs.astral.sh/uv/).

```bash
cd apps-mobile/leapmotor/wifi-probe
uv sync
```

For `cloud-check`, download `app.crt` and `app.key` from [`markoceri/leapmotor-certs`](https://github.com/markoceri/leapmotor-certs) (`v1.0.0`) and save them as `./certs/app_cert.pem` and `./certs/app_key.pem` (already in `.gitignore`), or pass `--cert` / `--key`:

```bash
mkdir -p certs
# Place certs/app_cert.pem (from app.crt) and certs/app_key.pem (from app.key) here
```

---

## Usage

### 1. Probe the C10's Wi-Fi IP

If the car is asleep in the driveway, run with `--wait` and then unlock/wake the car so it joins home Wi-Fi:

```bash
# Quick scan (38 common automotive/Android/IoT/HTTP ports)
uv run python c10_probe.py probe 192.168.1.253 --wait

# Full TCP scan (all 65,535 ports) once awake, saving a report
uv run python c10_probe.py probe 192.168.1.253 --full --json probe-report.json
```

### 2. Send a Wake-on-LAN packet

```bash
uv run python c10_probe.py wake 00:00:5e:00:53:01 --broadcast 192.168.1.255 --ip 192.168.1.253 --wait-timeout 15
```

### 3. Run the read-only cloud health check

Use a **secondary shared Leapmotor account** (invite it from the primary app) so this check doesn't invalidate the official phone app's login token:

```bash
uv run python c10_probe.py cloud-check --test-nzdt-bug

# After pulling RF05 / rebooting the T-Box, watch live for the first fresh frame:
uv run python c10_probe.py cloud-check --watch --interval 15
```

You will be prompted for your username and password (hidden input), or you can supply `LEAPMOTOR_USERNAME` / `LEAPMOTOR_PASSWORD` environment variables.

---

## What It Touches, Data & Security

- **What `probe` does**:
  - Sends read-only ICMP ping, ARP cache lookup, TCP connect probes, HTTP/HTTPS `GET /` banner reads, a passive ADB `CNXN` banner packet on ports `5555`/`5556`, and a unicast UDP SSDP `M-SEARCH` to the target IP you provide.
  - Refuses non-local IPs unless you explicitly pass `--allow-non-local`.
  - Makes **zero** internet requests and writes no files unless you pass `--json`.
- **What `wake` does**:
  - Sends standard 102-byte UDP Wake-on-LAN magic packets to the local broadcast address (ports `9` and `7`) and, if `--ip` is set, unicast UDP port `9` followed by `probe`.
  - Makes **zero** internet requests.
- **What `cloud-check` does**:
  - Makes read-only HTTPS/mTLS calls only to Leapmotor's cloud gateway (`appgateway.leapmotor-international.de` unless overridden with `--base-url`) using your own credentials and `./certs/app_cert.pem` + `./certs/app_key.pem`.
  - Reads vehicle list, current status frame (SoC, range, charge state, lock/boot status, BLE address, timestamp), and recent charging history (clamping `GMT+13:00` NZDT to `GMT+12:00` + `+1d` padding, then displaying in `Pacific/Auckland`).
  - Masks the middle characters of the VIN by default (override with `--show-vin`).
- **What it does NOT do**:
  - Does **not** send any lock, unlock, trunk, charging, climate, or ADB shell commands.
  - Does **not** store, log, or transmit your password, tokens, or certificates to any third-party service.
  - Does **not** bypass firewalls or attempt exploits against the head unit.

## Honest Caveats

- Stock Leap OS (Android 11) typically drops inbound LAN connections on Wi-Fi and puts Wi-Fi to sleep shortly after parking. A negative `probe` result is expected on locked-down firmware — it cleanly proves you need either the cloud bridge (`cloud-check` green), BLE Digital Key reverse-engineering, or an OBD-II Wi-Fi bridge (e.g., WiCAN).
- `cloud-check` relies on `leapmotor-api`'s default international gateway (`appgateway.leapmotor-international.de`). If New Zealand uses a different regional gateway, pass `--base-url`.
- `leapmotor-api` turns certificate checks off, so `cloud-check` compares the gateway's public key with a known one before sending your password. With another `--base-url`, pass that gateway's key with `--pin`.
- Note that `certs/` and `probe-report*.json` are gitignored so certificates and LAN snapshots are never accidentally committed.
