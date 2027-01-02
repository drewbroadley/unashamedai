"""New Zealand EV Road User Charges (RUC) calculations, alert state machine, and receipt parser."""

from __future__ import annotations

import re
from typing import Any

from .models import RucAlertLevel, RucQuoteDTO, RucSummaryDTO

DEFAULT_EV_RUC_RATE_NZD = 76.00  # Light BEV GST-inclusive rate per 1,000 km
DEFAULT_NZTA_ONLINE_FEE_NZD = 12.44  # NZTA online/app admin fee per transaction
DEFAULT_WARN_KM = 500
DEFAULT_CRITICAL_KM = 150
NZTA_BUY_RUC_URL = "https://transact.nzta.govt.nz/transactions/RoadUserCharges/entry"
QUOTE_BLOCKS: tuple[int, ...] = (1, 2, 5, 10)


def quote_ruc_blocks(
    rate_per_1000km: float = DEFAULT_EV_RUC_RATE_NZD,
    admin_fee: float = DEFAULT_NZTA_ONLINE_FEE_NZD,
) -> list[RucQuoteDTO]:
    """Return NZD cost quotes for common 1,000 km RUC purchase blocks."""
    quotes: list[RucQuoteDTO] = []
    for units in QUOTE_BLOCKS:
        ruc_cost = round(units * rate_per_1000km, 2)
        fee = round(admin_fee, 2)
        total = round(ruc_cost + fee, 2)
        quotes.append(
            RucQuoteDTO(
                units_1000km=units,
                distance_km=units * 1000,
                ruc_cost_nzd=ruc_cost,
                admin_fee_nzd=fee,
                total_nzd=total,
                effective_per_1000km_nzd=round(total / units, 2),
            )
        )
    return quotes


def compute_ruc_status(
    odometer_km: float | None,
    ruc_cfg: dict[str, Any] | None,
    daily_avg_km: float | None = None,
) -> RucSummaryDTO:
    """Compare vehicle odometer km against the purchased NZTA RUC end distance."""
    cfg = ruc_cfg if isinstance(ruc_cfg, dict) else {}
    plate = str(cfg["plate"]).upper() if cfg.get("plate") else None
    warn_km = int(cfg.get("warn_km", DEFAULT_WARN_KM))
    critical_km = int(cfg.get("critical_km", DEFAULT_CRITICAL_KM))
    raw_limit = cfg.get("licensed_to_km")

    if raw_limit is None:
        return RucSummaryDTO(
            plate=plate,
            odometer_km=odometer_km,
            licensed_to_km=None,
            block_start_km=None,
            remaining_km=None,
            progress_percent=None,
            daily_avg_km=daily_avg_km,
            estimated_days_left=None,
            warn_km=warn_km,
            critical_km=critical_km,
            alert_level="unconfigured",
            should_notify=False,
            alert_title="Set RUC Limit",
            alert_message="Enter your NZTA RUC licensed-to km to enable low-balance alerts.",
            nzta_buy_url=NZTA_BUY_RUC_URL,
        )

    licensed_to_km = int(raw_limit)
    block_start_km = int(cfg["block_start_km"]) if cfg.get("block_start_km") is not None else max(0, licensed_to_km - 1000)

    remaining_km: float | None = None
    progress_percent: float | None = None
    estimated_days_left: float | None = None

    if odometer_km is not None:
        remaining_km = round(licensed_to_km - float(odometer_km), 1)
        span = licensed_to_km - block_start_km
        if span > 0:
            raw_pct = ((float(odometer_km) - block_start_km) / span) * 100.0
            progress_percent = round(max(0.0, min(100.0, raw_pct)), 1)
        else:
            progress_percent = 100.0 if remaining_km <= 0 else 0.0
        if daily_avg_km is not None and daily_avg_km > 0:
            estimated_days_left = round(max(0.0, remaining_km) / daily_avg_km, 1)

    level: RucAlertLevel
    should_notify: bool
    title: str
    message: str

    if remaining_km is None:
        level = "ok"
        should_notify = False
        title = "RUC Set"
        message = f"Licensed to {licensed_to_km:,} km — waiting for a live odometer reading."
    elif remaining_km <= 0:
        overdue = abs(remaining_km)
        level = "overdue"
        should_notify = True
        title = "RUC Overdue"
        message = f"Over limit by {overdue:,.0f} km (odometer {odometer_km:,.0f} vs {licensed_to_km:,} km). Buy RUC now."
    elif remaining_km <= critical_km:
        level = "critical"
        should_notify = True
        title = "RUC Urgent"
        days_hint = f" (~{estimated_days_left:.0f}d left)" if estimated_days_left is not None else ""
        message = f"Only {remaining_km:,.0f} km left before {licensed_to_km:,} km limit{days_hint}."
    elif remaining_km <= warn_km:
        level = "warning"
        should_notify = True
        title = "RUC Low"
        days_hint = f" (~{estimated_days_left:.0f}d left)" if estimated_days_left is not None else ""
        message = f"{remaining_km:,.0f} km remaining before {licensed_to_km:,} km limit{days_hint}."
    else:
        level = "ok"
        should_notify = False
        title = "RUC Covered"
        message = f"{remaining_km:,.0f} km remaining until {licensed_to_km:,} km."

    return RucSummaryDTO(
        plate=plate,
        odometer_km=round(float(odometer_km), 1) if odometer_km is not None else None,
        licensed_to_km=licensed_to_km,
        block_start_km=block_start_km,
        remaining_km=remaining_km,
        progress_percent=progress_percent,
        daily_avg_km=daily_avg_km,
        estimated_days_left=estimated_days_left,
        warn_km=warn_km,
        critical_km=critical_km,
        alert_level=level,
        should_notify=should_notify,
        alert_title=title,
        alert_message=message,
        nzta_buy_url=NZTA_BUY_RUC_URL,
    )


_END_KM_PATTERNS: tuple[re.Pattern[str], ...] = (
    re.compile(r"(?:end\s+distance|distance\s+licence\s+end|licensed\s+to|licence\s+end|valid\s+to|ruc\s+end)\s*[:\-]?\s*([\d,]+)\s*(?:km)?", re.I),
    re.compile(r"\bto\s*[:\-]\s*([\d,]+)\s*km\b", re.I),
)
_START_KM_PATTERNS: tuple[re.Pattern[str], ...] = (
    re.compile(r"(?:start\s+distance|distance\s+licence\s+start|licence\s+start|valid\s+from)\s*[:\-]?\s*([\d,]+)\s*(?:km)?", re.I),
    re.compile(r"\bfrom\s*[:\-]\s*([\d,]+)\s*km\b", re.I),
)
_LICENCE_NO_PATTERN = re.compile(r"(?:licence|label)\s*(?:number|no\.?|#)\s*[:\-]?\s*([A-Z0-9\-]{5,20})", re.I)
_PLATE_PATTERN = re.compile(r"(?:plate|registration|rego)\s*(?:number|no\.?)?\s*[:\-]?\s*([A-Z0-9]{2,6})\b", re.I)


def _clean_km(raw: str) -> int | None:
    digits = raw.replace(",", "").strip()
    if not digits.isdigit():
        return None
    val = int(digits)
    if val < 100 or val > 2_000_000:
        return None
    return val


def parse_nzta_ruc_receipt(text: str) -> dict[str, Any]:
    """Parse pasted NZTA RUC confirmation email/receipt text without scraping or login bypass."""
    if not text or not text.strip():
        raise ValueError("Receipt text is empty.")

    end_km: int | None = None
    for pat in _END_KM_PATTERNS:
        m = pat.search(text)
        if m:
            end_km = _clean_km(m.group(1))
            if end_km is not None:
                break

    if end_km is None:
        raise ValueError(
            "Could not find an RUC end distance (e.g. 'End distance: 10,000 km' or 'Licensed to: 10,000 km')."
        )

    start_km: int | None = None
    for pat in _START_KM_PATTERNS:
        m = pat.search(text)
        if m:
            parsed_start = _clean_km(m.group(1))
            if parsed_start is not None and parsed_start < end_km:
                start_km = parsed_start
                break

    licence_number = None
    lm = _LICENCE_NO_PATTERN.search(text)
    if lm:
        licence_number = lm.group(1).upper()

    plate = None
    pm = _PLATE_PATTERN.search(text)
    if pm:
        plate = pm.group(1).upper()

    return {
        "end_km": end_km,
        "start_km": start_km,
        "licence_number": licence_number,
        "plate": plate,
    }
