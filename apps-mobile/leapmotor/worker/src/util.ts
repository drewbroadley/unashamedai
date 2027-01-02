// Number, time and byte helpers shared by the rest of the Worker.

export type Json = Record<string, any>;

/** Round like Python: correct for the exact binary value, ties to even. */
export function round(x: number, digits = 0): number {
  const s = x.toFixed(digits);
  const tail = Math.abs(x).toFixed(Math.min(100, digits + 60)).split(".")[1]?.slice(digits) ?? "";
  if (/^50*$/.test(tail)) {
    const step = 10 ** -digits;
    const last = Number(s.replace(/[-.]/g, "").slice(-1));
    if (last % 2 === 1) return Number((Number(s) - Math.sign(x) * step).toFixed(digits));
  }
  return Number(s);
}

/** A finite number from an API value (number, numeric string or boolean), else null. */
export function num(v: unknown): number | null {
  if (v === null || v === undefined || v === "") return null;
  const n = Number(v);
  return Number.isFinite(n) ? n : null;
}

export const isOn = (v: unknown): boolean => num(v) === 1;

export const iso = (ms: number): string => new Date(ms).toISOString().replace(".000Z", "Z");

const nzFormat = new Intl.DateTimeFormat("en-CA", {
  timeZone: "Pacific/Auckland", hourCycle: "h23",
  year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", second: "2-digit",
});

function nzParts(ms: number): Record<string, string> {
  return Object.fromEntries(nzFormat.formatToParts(ms).map((p) => [p.type, p.value]));
}

/** NZ offset from UTC in minutes: 780 in daylight time, 720 otherwise. */
export function nzOffsetMinutes(ms: number): number {
  const p = nzParts(ms);
  const local = Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute, +p.second);
  return Math.round((local - Math.floor(ms / 1000) * 1000) / 60000);
}

export function formatNz(ms: number | null): string {
  if (ms === null || Number.isNaN(ms)) return "unknown";
  const p = nzParts(ms);
  const zone = nzOffsetMinutes(ms) === 780 ? "NZDT" : "NZST";
  return `${p.year}-${p.month}-${p.day} ${p.hour}:${p.minute}:${p.second} ${zone}`;
}

export function nzMonthStart(ms: number): number {
  const p = nzParts(ms);
  const local = Date.UTC(+p.year, +p.month - 1, 1);
  const guess = local - 720 * 60000;
  return local - nzOffsetMinutes(guess) * 60000;
}

/** Calendar day (YYYY-MM-DD) at a fixed offset from UTC. */
export const dayAt = (ms: number, offsetMinutes: number): string =>
  new Date(ms + offsetMinutes * 60000).toISOString().slice(0, 10);

/**
 * Time zones to try for Leapmotor's charging history, best first. Its server
 * rejects GMT+13:00, which is where NZ sits in daylight time.
 */
export function historyTimezones(ms: number): { label: string; offset: number }[] {
  const utc = { label: "GMT+00:00", offset: 0 };
  const twelve = { label: "GMT+12:00", offset: 720 };
  return nzOffsetMinutes(ms) > 720 ? [utc, twelve] : [twelve, utc];
}

/** JSON.parse, but whole numbers too long for JavaScript (Leapmotor's ids) stay exact, as text. */
export function parseJson(text: string): any {
  const keepLong = (_: string, value: unknown, context?: { source?: string }) =>
    typeof value === "number" && Number.isInteger(value) && !Number.isSafeInteger(value) ? context?.source ?? value : value;
  return JSON.parse(text, keepLong as (key: string, value: unknown) => unknown);
}

export const maskVin = (vin: string): string =>
  vin.length <= 8 ? vin : vin.slice(0, 4) + "*".repeat(vin.length - 8) + vin.slice(-4);

export const withCommas = (x: number): string => round(x).toLocaleString("en-US");

export function cat(...parts: Uint8Array[]): Uint8Array<ArrayBuffer> {
  const out = new Uint8Array(parts.reduce((n, x) => n + x.length, 0));
  let at = 0;
  for (const part of parts) { out.set(part, at); at += part.length; }
  return out;
}

export const utf8 = (s: string): Uint8Array<ArrayBuffer> => new TextEncoder().encode(s) as Uint8Array<ArrayBuffer>;
export const toB64 = (b: Uint8Array): string => btoa(Array.from(b, (c) => String.fromCharCode(c)).join(""));
export const fromB64 = (s: string): Uint8Array<ArrayBuffer> => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
