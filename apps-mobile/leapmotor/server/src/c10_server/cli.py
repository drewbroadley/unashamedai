"""CLI entrypoint for the Leapmotor C10 local API bridge."""

from __future__ import annotations

import argparse
import sys

import uvicorn

from .app import create_app
from .config import ServerConfig

LOOPBACK_HOSTS = {"127.0.0.1", "localhost", "::1"}


def validate_bind_safety(config: ServerConfig) -> None:
    """Refuse to run without a key where anyone else could reach the car or its data."""
    # Needed on this computer too: any website open in a browser here can send requests to localhost.
    if not config.demo_mode and len(config.api_token or "") < 20:
        raise SystemExit(
            "Set C10_API_TOKEN in .env to at least 20 characters. Make one with:\n"
            "  python3 -c 'import secrets; print(secrets.token_urlsafe(32))'"
        )
    if config.host not in LOOPBACK_HOSTS and not config.api_token and not config.allow_insecure_lan:
        raise SystemExit(
            f"Refusing to bind to non-loopback host '{config.host}' without C10_API_TOKEN set.\n"
            "Set C10_API_TOKEN in your environment/.env (recommended for phone/Tailscale access), "
            "bind to 127.0.0.1, or pass --allow-insecure-lan if you understand the risk."
        )


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="c10-server",
        description="Self-hosted FastAPI bridge and SQLite telemetry logger for Leapmotor C10.",
    )
    p.add_argument("--host", default=None, help="Bind address (default: C10_HOST or 127.0.0.1)")
    p.add_argument("--port", type=int, default=None, help="Listen port (default: C10_PORT or 8787)")
    p.add_argument("--demo", action="store_true", help="Run stateful Wellington C10 simulator (no cloud calls)")
    p.add_argument("--db", default=None, help="SQLite DB file path (default: C10_DB_PATH or c10_telemetry.db)")
    p.add_argument("--no-poll", action="store_true", help="Disable background telemetry poller loop")
    p.add_argument(
        "--allow-insecure-lan",
        action="store_true",
        help="Demo mode only: allow a non-loopback bind without C10_API_TOKEN",
    )
    return p


def main(argv: list[str] | None = None) -> None:
    args = build_parser().parse_args(argv)
    config = ServerConfig.from_env(
        demo_override=True if args.demo else None,
        host_override=args.host,
        port_override=args.port,
        db_override=args.db,
        allow_insecure_lan=args.allow_insecure_lan,
    )
    validate_bind_safety(config)
    mode = "DEMO (Wellington simulator)" if config.demo_mode else "LIVE (leapmotor-api cloud)"
    print(f"Starting Leapmotor C10 bridge [{mode}] on http://{config.host}:{config.port}", file=sys.stderr)
    print(f"SQLite store: {config.db_path} | Auth: {'Bearer token' if config.api_token else 'off (demo data only)'}", file=sys.stderr)
    app = create_app(config, enable_poller=not args.no_poll)
    uvicorn.run(app, host=config.host, port=config.port, log_level="info")


if __name__ == "__main__":
    main()
