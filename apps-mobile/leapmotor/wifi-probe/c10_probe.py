#!/usr/bin/env python3
"""Read-only diagnostics + Wake-on-LAN helper for a Leapmotor C10:

1. `probe <ip>`   - Local Wi-Fi IP reachability, TCP port scan, HTTP/HTTPS/ADB
                    banner checks, and unicast SSDP discovery (zero internet calls).
2. `wake <mac>`   - Send a local Wake-on-LAN magic packet burst and optionally
                    wait for & probe the IP if it comes online.
3. `cloud-check`  - Read-only Leapmotor cloud API health check via leapmotor-api
                    to separate an official-app failure from a dead T-Box/eSIM,
                    with the NZDT (UTC+13 -> GMT+12:00) timezone clamp built in.
"""

from __future__ import annotations

import argparse
import asyncio
from datetime import date, datetime, timedelta, timezone
import getpass
import ipaddress
import json
import os
from pathlib import Path
import platform
import re
import socket
import ssl
import subprocess
import sys
import time
from typing import Any
from zoneinfo import ZoneInfo

from pinning import GATEWAY_PINS, pin_session

NZ_TZ = ZoneInfo("Pacific/Auckland")

# Common automotive, Android/ADB, mirroring, MQTT, IoT, and HTTP/HTTPS ports.
COMMON_PORTS: tuple[int, ...] = (
    21,
    22,
    23,
    53,
    80,
    443,
    554,
    1883,
    1900,
    3000,
    3306,
    4000,
    5000,
    5037,
    5353,
    5555,
    5556,
    6000,
    7000,
    7100,
    7777,
    8000,
    8008,
    8080,
    8081,
    8443,
    8883,
    8888,
    9000,
    9090,
    9999,
    10000,
    49152,
    49153,
    49154,
    50000,
    55555,
    62078,
)

# Read-only ADB protocol handshake banner packet (never sends shell/exec).
# Header: command='CNXN', arg0=version 0x01000000, arg1=maxdata 0x00100000,
# data_length=17, data_crc32=sum(payload), magic=command^0xFFFFFFFF.
_ADB_PAYLOAD = b"host::c10probe\x00"
_ADB_MAGIC = 0x4E584E43 ^ 0xFFFFFFFF  # "CNXN" little-endian ^ 0xFFFFFFFF
_ADB_CRC = sum(_ADB_PAYLOAD) & 0xFFFFFFFF
ADB_CNXN_PACKET = (
    b"CNXN"
    + (0x01000000).to_bytes(4, "little")
    + (0x00100000).to_bytes(4, "little")
    + len(_ADB_PAYLOAD).to_bytes(4, "little")
    + _ADB_CRC.to_bytes(4, "little")
    + _ADB_MAGIC.to_bytes(4, "little")
    + _ADB_PAYLOAD
)


def _validate_local_ip(ip_str: str, allow_non_local: bool) -> str:
    try:
        addr = ipaddress.ip_address(ip_str)
    except ValueError as exc:
        raise SystemExit(f"Invalid IP address: {ip_str}") from exc
    if not allow_non_local and not (addr.is_private or addr.is_loopback or addr.is_link_local):
        raise SystemExit(
            f"Refusing to probe non-local IP {ip_str}. "
            "Pass --allow-non-local only if you intentionally own that target."
        )
    return str(addr)


def _ping_once(ip: str) -> dict[str, Any]:
    is_mac = platform.system().lower() == "darwin"
    cmd = ["ping", "-c", "1", "-W", "1000" if is_mac else "1", ip]
    start = time.monotonic()
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=3)
    except (FileNotFoundError, subprocess.TimeoutExpired) as exc:
        return {"reachable": False, "rtt_ms": None, "detail": str(exc)}
    elapsed = round((time.monotonic() - start) * 1000, 1)
    rtt = None
    m = re.search(r"time[=<]([\d.]+)\s*ms", proc.stdout)
    if m:
        rtt = float(m.group(1))
    elif proc.returncode == 0:
        rtt = elapsed
    return {
        "reachable": proc.returncode == 0,
        "rtt_ms": rtt,
        "detail": (proc.stdout.strip().splitlines()[-1] if proc.stdout.strip() else proc.stderr.strip()),
    }


def _arp_lookup(ip: str) -> str | None:
    try:
        proc = subprocess.run(["arp", "-n", ip], capture_output=True, text=True, timeout=3)
    except (FileNotFoundError, subprocess.TimeoutExpired):
        return None
    out = proc.stdout.strip()
    m = re.search(r"(([0-9a-fA-F]{1,2}:){5}[0-9a-fA-F]{1,2})", out)
    if m:
        return m.group(1).lower()
    return None


async def _check_port(ip: str, port: int, timeout: float, sem: asyncio.Semaphore) -> int | None:
    async with sem:
        try:
            conn = asyncio.open_connection(ip, port)
            reader, writer = await asyncio.wait_for(conn, timeout=timeout)
            writer.close()
            try:
                await asyncio.wait_for(writer.wait_closed(), timeout=0.5)
            except Exception:
                pass
            return port
        except Exception:
            return None


def _extract_http_info(raw: bytes) -> dict[str, Any] | None:
    if not raw.startswith(b"HTTP/"):
        return None
    text = raw.decode("utf-8", errors="replace")
    parts = text.split("\r\n\r\n", 1)
    header_lines = parts[0].split("\r\n")
    status_line = header_lines[0].strip() if header_lines else ""
    server = None
    for line in header_lines[1:]:
        if line.lower().startswith("server:"):
            server = line.split(":", 1)[1].strip()
            break
    title = None
    if len(parts) > 1:
        m = re.search(r"<title[^>]*>(.*?)</title>", parts[1], re.I | re.S)
        if m:
            title = re.sub(r"\s+", " ", m.group(1)).strip()[:80]
    return {"status": status_line, "server": server, "title": title}


def _probe_http(ip: str, port: int, use_tls: bool, timeout: float = 1.5) -> dict[str, Any] | None:
    raw = b""
    req = f"GET / HTTP/1.1\r\nHost: {ip}:{port}\r\nConnection: close\r\nUser-Agent: c10-probe/0.1\r\n\r\n".encode()
    try:
        with socket.create_connection((ip, port), timeout=timeout) as sock:
            sock.settimeout(timeout)
            if use_tls:
                # Banner inspection only against a local LAN IP.
                ctx = ssl.create_default_context()
                ctx.check_hostname = False
                ctx.verify_mode = ssl.CERT_NONE
                with ctx.wrap_socket(sock, server_hostname=ip) as ssock:
                    ssock.sendall(req)
                    while len(raw) < 4096:
                        chunk = ssock.recv(1024)
                        if not chunk:
                            break
                        raw += chunk
            else:
                sock.sendall(req)
                while len(raw) < 4096:
                    chunk = sock.recv(1024)
                    if not chunk:
                        break
                    raw += chunk
    except Exception:
        return None
    return _extract_http_info(raw)


def _probe_adb(ip: str, port: int, timeout: float = 1.5) -> str | None:
    try:
        with socket.create_connection((ip, port), timeout=timeout) as sock:
            sock.settimeout(timeout)
            sock.sendall(ADB_CNXN_PACKET)
            resp = sock.recv(256)
    except Exception:
        return None
    if not resp:
        return None
    cmd = resp[:4].decode("ascii", errors="replace")
    if cmd in ("CNXN", "AUTH", "STLS"):
        banner = resp[24:].decode("utf-8", errors="replace").strip("\x00 ")
        return f"ADB {cmd}" + (f": {banner[:120]}" if banner else "")
    return f"non-ADB response ({len(resp)} bytes): {resp[:48]!r}"


def _probe_passive_banner(ip: str, port: int, timeout: float = 1.0) -> str | None:
    try:
        with socket.create_connection((ip, port), timeout=timeout) as sock:
            sock.settimeout(timeout)
            data = sock.recv(256)
    except Exception:
        return None
    if not data:
        return None
    return data.decode("utf-8", errors="replace").strip()[:120]


def _inspect_open_port(ip: str, port: int) -> dict[str, Any]:
    info: dict[str, Any] = {"port": port, "proto": "tcp", "service": None, "detail": None}
    if port in (5555, 5556):
        adb = _probe_adb(ip, port)
        if adb:
            info["service"] = "adb"
            info["detail"] = adb
            return info

    tls_first = port in (443, 8443)
    for use_tls in ((True, False) if tls_first else (False, True)):
        res = _probe_http(ip, port, use_tls=use_tls)
        if res:
            info["service"] = "https" if use_tls else "http"
            info["detail"] = res
            return info

    banner = _probe_passive_banner(ip, port)
    if banner:
        info["service"] = "banner"
        info["detail"] = banner
    else:
        info["service"] = "open (no banner)"
    return info


def _probe_ssdp(ip: str, timeout: float = 1.5) -> list[str]:
    msg = (
        "M-SEARCH * HTTP/1.1\r\n"
        f"HOST: {ip}:1900\r\n"
        'MAN: "ssdp:discover"\r\n'
        "MX: 1\r\n"
        "ST: ssdp:all\r\n"
        "\r\n"
    ).encode("ascii")
    responses: list[str] = []
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
    sock.settimeout(timeout)
    try:
        sock.sendto(msg, (ip, 1900))
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            remaining = max(0.05, deadline - time.monotonic())
            sock.settimeout(remaining)
            try:
                data, _ = sock.recvfrom(2048)
            except socket.timeout:
                break
            text = data.decode("utf-8", errors="replace").strip()
            summary = " | ".join(
                line.strip()
                for line in text.splitlines()
                if line.lower().startswith(("server:", "st:", "location:"))
            )
            responses.append(summary or text.splitlines()[0][:120])
    except OSError:
        pass
    finally:
        sock.close()
    return responses


async def _wait_for_host(ip: str, wait_timeout: int, poll_interval: float = 3.0) -> bool:
    deadline = time.monotonic() + wait_timeout
    attempt = 0
    quick_ports = (80, 443, 5555, 8080, 62078)
    print(f"Waiting up to {wait_timeout}s for {ip} to come online on Wi-Fi...")
    while time.monotonic() < deadline:
        attempt += 1
        ping = _ping_once(ip)
        if ping["reachable"]:
            print(f"  [#{attempt}] {ip} responded to ping ({ping['rtt_ms']} ms).")
            return True
        sem = asyncio.Semaphore(len(quick_ports))
        hits = [
            p
            for p in await asyncio.gather(*(_check_port(ip, p, 0.35, sem) for p in quick_ports))
            if p is not None
        ]
        if hits:
            print(f"  [#{attempt}] {ip} responded on TCP port(s): {hits}.")
            return True
        print(f"  [#{attempt}] offline — retrying in {poll_interval:.0f}s...")
        await asyncio.sleep(poll_interval)
    return False


async def _run_probe(args: argparse.Namespace) -> int:
    ip = _validate_local_ip(args.ip, args.allow_non_local)
    if args.wait:
        came_online = await _wait_for_host(ip, args.wait_timeout)
        if not came_online:
            print(f"\nVerdict: {ip} never responded within {args.wait_timeout}s.")
            return 2

    ports = range(1, 65536) if args.full else COMMON_PORTS
    mode_label = "all 65,535 TCP ports" if args.full else f"{len(COMMON_PORTS)} common ports"
    print(f"\nProbing {ip} ({mode_label}, timeout={args.timeout}s, concurrency={args.concurrency})...")

    ping = _ping_once(ip)
    mac = _arp_lookup(ip)
    print(f"  ICMP ping : {'REACHABLE' if ping['reachable'] else 'NO REPLY'}"
          + (f" ({ping['rtt_ms']} ms)" if ping["rtt_ms"] is not None else ""))
    print(f"  ARP MAC   : {mac or 'not in ARP cache'}")

    sem = asyncio.Semaphore(args.concurrency)
    results = await asyncio.gather(*(_check_port(ip, p, args.timeout, sem) for p in ports))
    open_ports = sorted(p for p in results if p is not None)

    services = [_inspect_open_port(ip, p) for p in open_ports]
    ssdp = _probe_ssdp(ip)

    print(f"  TCP open  : {len(open_ports)}")
    if services:
        print("\n  Port    Service          Detail")
        print("  ------  ---------------  -----------------------------------------")
        for s in services:
            detail = s["detail"]
            if isinstance(detail, dict):
                parts = [detail.get("status") or ""]
                if detail.get("server"):
                    parts.append(f"Server={detail['server']}")
                if detail.get("title"):
                    parts.append(f"Title={detail['title']!r}")
                detail_str = " | ".join(p for p in parts if p)
            else:
                detail_str = str(detail or "")
            print(f"  {s['port']:<6}  {str(s['service']):<15}  {detail_str}")

    if ssdp:
        print(f"\n  SSDP replies ({len(ssdp)}):")
        for entry in ssdp:
            print(f"    - {entry}")
    else:
        print("  SSDP/1900 : no response")

    if services or ssdp:
        verdict = "Services reachable on Wi-Fi IP — inspect banners above before building local calls."
    elif ping["reachable"] or mac:
        verdict = (
            "Host is reachable on Wi-Fi, but zero TCP/SSDP ports responded — "
            "stock Leap OS firewall drops inbound LAN probes. Run `cloud-check` next "
            "or plan for BLE / WiCAN OBD-II."
        )
    else:
        verdict = (
            "Host did not answer ping, ARP, TCP, or SSDP — car is likely asleep/offline "
            "or on a different IP. Wake the C10 on Wi-Fi and re-run with `--wait`."
        )

    print(f"\nVerdict: {verdict}")

    report = {
        "target_ip": ip,
        "timestamp_nz": datetime.now(NZ_TZ).isoformat(),
        "mode": "full" if args.full else "common",
        "ping": ping,
        "arp_mac": mac,
        "open_services": services,
        "ssdp_replies": ssdp,
        "verdict": verdict,
    }
    if args.json:
        out_path = Path(args.json)
        out_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(f"Saved JSON report to {out_path}")

    return 0 if (services or ssdp) else 1


def _mask_vin(vin: str, show_vin: bool) -> str:
    if show_vin or len(vin) <= 8:
        return vin
    return f"{vin[:4]}{'*' * (len(vin) - 8)}{vin[-4:]}"


def _format_nz(dt: datetime | None) -> str:
    if dt is None:
        return "unknown"
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(NZ_TZ).strftime("%Y-%m-%d %H:%M:%S %Z")


def _clamped_api_timezone() -> tuple[str, str]:
    now_nz = datetime.now(NZ_TZ)
    offset = now_nz.utcoffset() or timedelta(0)
    total_minutes = int(offset.total_seconds() // 60)
    sign = "+" if total_minutes >= 0 else "-"
    abs_min = abs(total_minutes)
    raw_tz = f"GMT{sign}{abs_min // 60:02d}:{abs_min % 60:02d}"
    if offset > timedelta(hours=12):
        return raw_tz, "GMT+12:00"
    return raw_tz, raw_tz


def _run_cloud_check(args: argparse.Namespace) -> int:
    try:
        from leapmotor_api import (
            DEFAULT_BASE_URL,
            LeapmotorAccountCertError,
            LeapmotorApiClient,
            LeapmotorApiError,
            LeapmotorAuthError,
            LeapmotorMissingAppCertError,
        )
    except ImportError as exc:
        raise SystemExit(f"leapmotor-api is not installed: {exc}. Run `uv sync` first.") from exc

    cert_path = Path(args.cert).expanduser()
    key_path = Path(args.key).expanduser()
    if not cert_path.is_file() or not key_path.is_file():
        print(
            "Missing mTLS client certificate files:\n"
            f"  cert: {cert_path} ({'found' if cert_path.is_file() else 'MISSING'})\n"
            f"  key : {key_path} ({'found' if key_path.is_file() else 'MISSING'})\n\n"
            "Download app_cert.pem and app_key.pem from markoceri/leapmotor-certs "
            "into ./certs/ (gitignored) or pass --cert / --key."
        )
        return 2

    username = args.username or os.environ.get("LEAPMOTOR_USERNAME")
    if not username:
        username = input("Leapmotor email/username (secondary shared account recommended): ").strip()
    password = args.password or os.environ.get("LEAPMOTOR_PASSWORD")
    if not password:
        password = getpass.getpass("Leapmotor password (hidden): ")

    if not username or not password:
        raise SystemExit("Username and password are required.")

    raw_tz, api_tz = _clamped_api_timezone()
    base_url = args.base_url or DEFAULT_BASE_URL
    print(f"\nConnecting to {base_url} (local TZ={raw_tz}, clamped API TZ={api_tz})...")

    client = LeapmotorApiClient(
        username=username,
        password=password,
        app_cert_path=cert_path,
        app_key_path=key_path,
        base_url=base_url,
    )
    # Checked before the password is sent. Another gateway needs its own key passed with --pin.
    pin_session(client.session, base_url, (args.pin,) if args.pin else GATEWAY_PINS)
    try:
        try:
            client.login()
            print("  Auth       : OK (login succeeded)")
        except LeapmotorMissingAppCertError as exc:
            print(f"  Auth       : FAILED (missing/invalid mTLS app cert): {exc}")
            return 2
        except LeapmotorAccountCertError as exc:
            print(f"  Auth       : FAILED (account cert error): {exc}")
            return 2
        except LeapmotorAuthError as exc:
            print(f"  Auth       : FAILED (bad credentials or region): {exc}")
            return 2

        vehicles = client.get_vehicle_list()
        if not vehicles:
            print("  Vehicles   : 0 vehicles bound to this account.")
            print("\nVerdict: Cloud login works, but no vehicle is bound — check account sharing/VIN binding.")
            return 1

        any_fresh = False
        now_utc = datetime.now(timezone.utc)
        for v in vehicles:
            label = v.vehicle_nickname or v.car_type or "Leapmotor"
            print(f"\n--- {label} ({_mask_vin(v.vin, args.show_vin)}) ---")
            try:
                status = client.get_vehicle_status(v)
            except LeapmotorApiError as exc:
                print(f"  Status     : FAILED ({exc})")
                continue

            bat = status.battery
            doors = status.doors
            conn = status.connectivity
            ts = status.collect_time or status.create_time
            age_min = None
            if ts is not None:
                ts_utc = ts if ts.tzinfo else ts.replace(tzinfo=timezone.utc)
                age_min = round((now_utc - ts_utc).total_seconds() / 60, 1)
                if age_min <= 60:
                    any_fresh = True

            print(f"  SoC        : {bat.soc}% (precise: {bat.precise_soc})")
            print(f"  Range      : {bat.expected_mileage} km")
            print(f"  Charging   : {bat.charge_state} (remain: {bat.charge_remain_time} min)")
            print(f"  Locked     : {doors.driver_door_lock_status} | Boot open: {doors.bbcm_back_door_status}")
            print(f"  BLE / WiFi : bt={conn.bluetooth_state} addr={conn.bluetooth_addr} | hotspot={conn.hotspot_state}")
            print(f"  Frame time : {_format_nz(ts)}" + (f" ({age_min} min ago)" if age_min is not None else ""))

            # Charging history diagnostics: test GMT+00:00 (with today's date, avoiding future-date
            # validation errors) first, then GMT+12:00, and optionally raw GMT+13:00.
            start_d = date.today() - timedelta(days=args.days)
            today_d = date.today()
            charge_attempts: list[tuple[str, date]] = [
                ("GMT+00:00", today_d),
                ("GMT+12:00", today_d),
            ]
            if args.test_nzdt_bug:
                charge_attempts.append(("GMT+13:00", today_d))

            for tz_try, end_try in charge_attempts:
                try:
                    page = client.get_charging_daily_detail(
                        v.vin,
                        start_time=start_d,
                        end_time=end_try,
                        timezone=tz_try,
                        page_size=20,
                    )
                    print(f"  Charges    : OK ({len(page.records)} record(s), tz={tz_try}, end={end_try})")
                    for rec in page.records[:5]:
                        s_dt = datetime.fromtimestamp(rec.start_ts / 1000, tz=timezone.utc) if rec.start_ts else None
                        print(f"    - {_format_nz(s_dt)} | {rec.charge_type} | {rec.energy_kwh} kWh")
                    break
                except LeapmotorApiError as exc:
                    print(f"  Charges    : FAILED with tz={tz_try}, end={end_try} ({exc})")

            # Mileage / energy history (Trips & consumption)
            try:
                end_dt = datetime.now(timezone.utc)
                start_dt = end_dt - timedelta(days=args.days)
                hist = client.get_mileage_energy_history(v, start=start_dt, end=end_dt)
                print(
                    f"  Trips/kWh  : OK ({hist.window_mileage_km} km in {args.days}d, "
                    f"lifetime={hist.total_mileage_km} km / {hist.total_energy_kwh} kWh, "
                    f"{len(hist.days)} day(s))"
                )
            except LeapmotorApiError as exc:
                print(f"  Trips/kWh  : FAILED ({exc})")

            # Software / FOTA version info
            try:
                sw = client.get_software_info(v)
                cur = getattr(sw.current_version, "version", None) or sw.current_version
                nxt = getattr(sw.new_version, "version", None) or sw.new_version
                print(f"  Software   : current={cur}" + (f" | update={nxt}" if nxt else ""))
            except LeapmotorApiError as exc:
                print(f"  Software   : FAILED ({exc})")

        if args.watch:
            print(f"\nWatching {len(vehicles)} vehicle(s) every {args.interval}s (Ctrl+C to stop)...")
            last_frames: dict[str, datetime | None] = {}
            for v in vehicles:
                try:
                    st = client.get_vehicle_status(v)
                    last_frames[v.vin] = st.collect_time or st.create_time
                except LeapmotorApiError:
                    last_frames[v.vin] = None
            try:
                while True:
                    time.sleep(args.interval)
                    now_poll = datetime.now(timezone.utc)
                    now_lbl = now_poll.astimezone(NZ_TZ).strftime("%H:%M:%S")
                    for v in vehicles:
                        label = v.vehicle_nickname or v.car_type or "Leapmotor"
                        try:
                            st = client.get_vehicle_status(v)
                            ts = st.collect_time or st.create_time
                            ts_utc = (ts if ts.tzinfo else ts.replace(tzinfo=timezone.utc)) if ts else None
                            age_min = round((now_poll - ts_utc).total_seconds() / 60, 1) if ts_utc else None
                            prev = last_frames.get(v.vin)
                            changed = ts is not None and ts != prev
                            last_frames[v.vin] = ts
                            flag = "  <-- NEW FRAME! T-BOX IS LIVE!" if changed else ""
                            print(
                                f"  [{now_lbl}] {label}: frame={_format_nz(ts)} "
                                f"({age_min}m ago) | soc={st.battery.soc}% | "
                                f"locked={st.doors.driver_door_lock_status}{flag}",
                                flush=True,
                            )
                            if changed or (age_min is not None and age_min <= 10):
                                print("\nVerdict: T-Box checked in! Live cloud telemetry is back online.")
                                return 0
                        except LeapmotorApiError as exc:
                            print(f"  [{now_lbl}] {label}: poll error ({exc})", flush=True)
            except KeyboardInterrupt:
                print("\nStopped watching.")
                return 0

        if any_fresh:
            print(
                "\nVerdict: Cloud & Car T-Box are ONLINE (fresh telemetry <= 60 min). "
                "The official iOS app is the problem — a local bridge + custom iOS app can take over."
            )
            return 0
        print(
            "\nVerdict: Cloud login succeeded, but car telemetry is stale/missing (> 60 min). "
            "Check the car's T-Box/eSIM connectivity or plan for local BLE / WiCAN OBD-II."
        )
        return 1
    finally:
        client.close()


def _parse_mac(mac_str: str) -> tuple[str, bytes]:
    cleaned = re.sub(r"[^0-9a-fA-F]", "", mac_str)
    if len(cleaned) != 12:
        raise SystemExit(f"Invalid MAC address: {mac_str!r} (expected 6 hex bytes, e.g. 00:00:5e:00:53:01)")
    formatted = ":".join(cleaned[i : i + 2].lower() for i in range(0, 12, 2))
    return formatted, bytes.fromhex(cleaned)


def _validate_broadcast_ip(bcast_str: str) -> str:
    try:
        addr = ipaddress.ip_address(bcast_str)
    except ValueError as exc:
        raise SystemExit(f"Invalid broadcast IP address: {bcast_str}") from exc
    if bcast_str != "255.255.255.255" and not (addr.is_private or addr.is_link_local):
        raise SystemExit(f"Refusing non-local broadcast address: {bcast_str}")
    return str(addr)


async def _run_wake(args: argparse.Namespace) -> int:
    mac_fmt, mac_bytes = _parse_mac(args.mac)
    broadcast = _validate_broadcast_ip(args.broadcast)
    target_ip = _validate_local_ip(args.ip, allow_non_local=False) if args.ip else None
    packet = b"\xff" * 6 + mac_bytes * 16

    targets: list[tuple[str, int]] = [(broadcast, 9), (broadcast, 7)]
    if target_ip:
        targets.append((target_ip, 9))

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    try:
        print(f"Sending {args.count} Wake-on-LAN burst(s) for {mac_fmt}...")
        for i in range(1, args.count + 1):
            for host, port in targets:
                sock.sendto(packet, (host, port))
            print(f"  [burst {i}/{args.count}] sent 102-byte magic packet to "
                  + ", ".join(f"{h}:{p}" for h, p in targets))
            if i < args.count:
                await asyncio.sleep(0.3)
    finally:
        sock.close()

    if not target_ip:
        return 0

    came_online = await _wait_for_host(target_ip, args.wait_timeout, poll_interval=2.0)
    if not came_online:
        print(
            f"\nVerdict: {mac_fmt} ({target_ip}) did not wake within {args.wait_timeout}s. "
            "If the radio is disassociated from the AP (not in WoWLAN sleep), L2 magic packets cannot reach it."
        )
        return 1

    probe_args = argparse.Namespace(
        ip=target_ip,
        wait=False,
        wait_timeout=0,
        full=args.full,
        timeout=0.5,
        concurrency=256,
        json=None,
        allow_non_local=False,
    )
    return await _run_probe(probe_args)


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="c10_probe.py",
        description="Read-only Leapmotor C10 Wi-Fi IP probe, WoL wake helper, and cloud health check.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_probe = sub.add_parser("probe", help="Probe a local Wi-Fi IP address for reachable services.")
    p_probe.add_argument("ip", help="Local IPv4 address of the C10 (e.g. 192.168.1.253).")
    p_probe.add_argument("--wait", action="store_true", help="Poll every 3s until the host comes online.")
    p_probe.add_argument("--wait-timeout", type=int, default=300, help="Max seconds for --wait (default: 300).")
    p_probe.add_argument("--full", action="store_true", help="Scan all 65,535 TCP ports instead of common ports.")
    p_probe.add_argument("--timeout", type=float, default=0.5, help="Per-port TCP timeout in seconds (default: 0.5).")
    p_probe.add_argument("--concurrency", type=int, default=256, help="Max concurrent TCP checks (default: 256).")
    p_probe.add_argument("--json", help="Optional path to write a JSON report.")
    p_probe.add_argument(
        "--allow-non-local",
        action="store_true",
        help="Allow probing non-RFC1918/non-loopback IPs (off by default).",
    )

    p_wake = sub.add_parser("wake", help="Send a local Wake-on-LAN magic packet burst to a MAC address.")
    p_wake.add_argument("mac", help="Target MAC address (e.g. 00:00:5e:00:53:01).")
    p_wake.add_argument(
        "--broadcast",
        default="255.255.255.255",
        help="Local IPv4 broadcast address (default: 255.255.255.255).",
    )
    p_wake.add_argument("--count", type=int, default=3, help="Number of magic packet bursts (default: 3).")
    p_wake.add_argument("--ip", help="Optional local IP to wait for and probe after sending WoL.")
    p_wake.add_argument("--wait-timeout", type=int, default=15, help="Max seconds to wait for --ip (default: 15).")
    p_wake.add_argument("--full", action="store_true", help="If --ip wakes, scan all 65,535 TCP ports.")

    p_cloud = sub.add_parser("cloud-check", help="Read-only check via leapmotor-api (mTLS + NZDT fix).")
    p_cloud.add_argument("--username", help="Leapmotor email/username (or LEAPMOTOR_USERNAME env var).")
    p_cloud.add_argument("--password", help="Leapmotor password (or LEAPMOTOR_PASSWORD env var; prompted if omitted).")
    p_cloud.add_argument(
        "--cert",
        default=os.environ.get("LEAPMOTOR_CERT_PATH", "./certs/app_cert.pem"),
        help="Path to app_cert.pem (default: ./certs/app_cert.pem).",
    )
    p_cloud.add_argument(
        "--key",
        default=os.environ.get("LEAPMOTOR_KEY_PATH", "./certs/app_key.pem"),
        help="Path to app_key.pem (default: ./certs/app_key.pem).",
    )
    p_cloud.add_argument("--base-url", help="Override API gateway URL (default: leapmotor-api international EU/RoW).")
    p_cloud.add_argument("--pin", help="Trusted public key for the gateway, as shown in the error when it isn't known.")
    p_cloud.add_argument("--days", type=int, default=30, help="Days of charge history to fetch (default: 30).")
    p_cloud.add_argument("--show-vin", action="store_true", help="Print full VIN instead of masking middle chars.")
    p_cloud.add_argument(
        "--test-nzdt-bug",
        action="store_true",
        help="Also test raw timezone='GMT+13:00' to check if Leapmotor's server still rejects NZDT.",
    )
    p_cloud.add_argument(
        "--watch",
        action="store_true",
        help="After initial check, poll get_vehicle_status repeatedly until a new T-Box frame arrives.",
    )
    p_cloud.add_argument(
        "--interval",
        type=int,
        default=15,
        help="Polling interval in seconds for --watch (default: 15).",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _build_parser().parse_args(argv)
    if args.command == "probe":
        return asyncio.run(_run_probe(args))
    if args.command == "wake":
        return asyncio.run(_run_wake(args))
    if args.command == "cloud-check":
        return _run_cloud_check(args)
    raise SystemExit(f"Unknown command: {args.command}")


if __name__ == "__main__":
    raise SystemExit(main())
