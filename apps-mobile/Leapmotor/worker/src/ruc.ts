// New Zealand Road User Charges: balance, alerts, quotes and receipt reading.
import { type Json, round, withCommas } from "./util.ts";

export const DEFAULT_RATE = 76.0; // NZD per 1,000 km for a light EV, GST included
export const DEFAULT_FEE = 12.44; // NZTA online fee per purchase
const BUY_URL = "https://transact.nzta.govt.nz/transactions/RoadUserCharges/entry";

export function rucQuotes(rate: number, fee: number): Json[] {
  return [1, 2, 5, 10].map((units) => {
    const cost = round(units * rate, 2), total = round(cost + round(fee, 2), 2);
    return { units_1000km: units, distance_km: units * 1000, ruc_cost_nzd: cost, admin_fee_nzd: round(fee, 2), total_nzd: total, effective_per_1000km_nzd: round(total / units, 2) };
  });
}

export function rucSummary(odometer: number | null, cfg: Json, daily: number | null): Json {
  const warn = cfg.warn_km ?? 500, critical = cfg.critical_km ?? 150, limit: number | null = cfg.licensed_to_km ?? null;
  const base = { plate: cfg.plate ? String(cfg.plate).toUpperCase() : null, daily_avg_km: daily, warn_km: warn, critical_km: critical, nzta_buy_url: BUY_URL };
  if (limit === null) {
    return {
      ...base, odometer_km: odometer, licensed_to_km: null, block_start_km: null, remaining_km: null, progress_percent: null, estimated_days_left: null,
      alert_level: "unconfigured", should_notify: false, alert_title: "Set RUC Limit", alert_message: "Enter your NZTA RUC licensed-to km to enable low-balance alerts.",
    };
  }
  const start = cfg.block_start_km ?? Math.max(0, limit - 1000), limitText = withCommas(limit);
  let remaining: number | null = null, progress: number | null = null, daysLeft: number | null = null;
  let level = "ok", title = "RUC Set", text = `Licensed to ${limitText} km — waiting for a live odometer reading.`;
  if (odometer !== null) {
    remaining = round(limit - odometer, 1);
    progress = limit > start ? round(Math.max(0, Math.min(100, ((odometer - start) / (limit - start)) * 100)), 1) : remaining <= 0 ? 100 : 0;
    if (daily !== null && daily > 0) daysLeft = round(Math.max(0, remaining) / daily, 1);
    const hint = daysLeft === null ? "" : ` (~${round(daysLeft)}d left)`, left = withCommas(remaining);
    if (remaining <= 0) [level, title, text] = ["overdue", "RUC Overdue", `Over limit by ${withCommas(-remaining)} km (odometer ${withCommas(odometer)} vs ${limitText} km). Buy RUC now.`];
    else if (remaining <= critical) [level, title, text] = ["critical", "RUC Urgent", `Only ${left} km left before ${limitText} km limit${hint}.`];
    else if (remaining <= warn) [level, title, text] = ["warning", "RUC Low", `${left} km remaining before ${limitText} km limit${hint}.`];
    else [title, text] = ["RUC Covered", `${left} km remaining until ${limitText} km.`];
  }
  return {
    ...base, odometer_km: odometer === null ? null : round(odometer, 1), licensed_to_km: limit, block_start_km: start, remaining_km: remaining,
    progress_percent: progress, estimated_days_left: daysLeft, alert_level: level, should_notify: level !== "ok", alert_title: title, alert_message: text,
  };
}

const END = [
  /(?:end\s+distance|distance\s+licence\s+end|licensed\s+to|licence\s+end|valid\s+to|ruc\s+end)\s*[:\-]?\s*([\d,]+)\s*(?:km)?/i,
  /\bto\s*[:\-]\s*([\d,]+)\s*km\b/i,
];
const START = [
  /(?:start\s+distance|distance\s+licence\s+start|licence\s+start|valid\s+from)\s*[:\-]?\s*([\d,]+)\s*(?:km)?/i,
  /\bfrom\s*[:\-]\s*([\d,]+)\s*km\b/i,
];
const LICENCE = /(?:licence|label)\s*(?:number|no\.?|#)\s*[:\-]?\s*([A-Z0-9\-]{5,20})/i;
const PLATE = /(?:plate|registration|rego)\s*(?:number|no\.?)?\s*[:\-]?\s*([A-Z0-9]{2,6})\b/i;

function firstKm(text: string, patterns: RegExp[], below = Infinity): number | null {
  for (const p of patterns) {
    const km = Number(p.exec(text)?.[1].replaceAll(",", "") || NaN);
    if (km >= 100 && km <= 2_000_000 && km < below) return km;
  }
  return null;
}

/** Reads a pasted NZTA confirmation, or returns null when it has no end distance. */
export function parseReceipt(text: string): { end: number; start: number | null; licence: string | null; plate: string | null } | null {
  const end = firstKm(text, END);
  if (end === null) return null;
  return { end, start: firstKm(text, START, end), licence: LICENCE.exec(text)?.[1].toUpperCase() ?? null, plate: PLATE.exec(text)?.[1].toUpperCase() ?? null };
}
