// History and settings, kept in the Durable Object's own SQLite database.
import { dayAt, formatNz, iso, type Json, nzMonthStart, nzOffsetMinutes, round } from "./util.ts";

const SCHEMA = `
CREATE TABLE IF NOT EXISTS snapshots (
  id INTEGER PRIMARY KEY AUTOINCREMENT, collected_at_utc TEXT, polled_at_utc TEXT NOT NULL, status_json TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS trips (
  id INTEGER PRIMARY KEY AUTOINCREMENT, status TEXT NOT NULL, started_at_utc TEXT NOT NULL, ended_at_utc TEXT,
  start_odometer_km REAL, end_odometer_km REAL, distance_km REAL NOT NULL DEFAULT 0, start_soc REAL, end_soc REAL,
  energy_used_kwh REAL NOT NULL DEFAULT 0, efficiency_kwh_per_100km REAL,
  start_lat REAL, start_lon REAL, end_lat REAL, end_lon REAL, label TEXT NOT NULL, source TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS charges (
  id INTEGER PRIMARY KEY AUTOINCREMENT, external_key TEXT UNIQUE, status TEXT NOT NULL, started_at_utc TEXT NOT NULL, ended_at_utc TEXT,
  charge_type TEXT NOT NULL, start_soc REAL, end_soc REAL, energy_kwh REAL NOT NULL DEFAULT 0, peak_kw REAL NOT NULL DEFAULT 0,
  charge_limit_percent INTEGER, cost_nzd REAL NOT NULL DEFAULT 0, location_label TEXT NOT NULL, source TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS daily_mileage (
  day TEXT PRIMARY KEY, odometer_km REAL, mileage_km REAL NOT NULL DEFAULT 0, energy_kwh REAL NOT NULL DEFAULT 0, updated_at_utc TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS audit_log (
  id INTEGER PRIMARY KEY AUTOINCREMENT, created_at_utc TEXT NOT NULL, method TEXT NOT NULL, action TEXT NOT NULL,
  vin_masked TEXT NOT NULL, ok INTEGER NOT NULL, latency_ms INTEGER NOT NULL, detail TEXT);
CREATE TABLE IF NOT EXISTS app_tokens (
  hash TEXT PRIMARY KEY, device TEXT NOT NULL, created_ms INTEGER NOT NULL, last_used_ms INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS kv_store (key TEXT PRIMARY KEY, value_json TEXT NOT NULL, updated_at_utc TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS ruc_purchases (
  id INTEGER PRIMARY KEY AUTOINCREMENT, purchased_at_utc TEXT NOT NULL, units_1000km INTEGER NOT NULL, start_km INTEGER NOT NULL,
  end_km INTEGER NOT NULL, cost_nzd REAL NOT NULL, admin_fee_nzd REAL NOT NULL, licence_number TEXT, source TEXT NOT NULL, notes TEXT);
`;

const DAY = 86_400_000, TOKEN_IDLE = 90 * DAY;
type Table = "snapshots" | "trips" | "charges" | "daily_mileage" | "audit_log" | "ruc_purchases";
const TABLES: Table[] = ["snapshots", "trips", "charges", "daily_mileage", "audit_log", "ruc_purchases"];
const nz = (utc: string | null) => utc ? formatNz(Date.parse(utc)) : null;

export class Store {
  private sql: SqlStorage;
  constructor(sql: SqlStorage) { this.sql = sql; sql.exec(SCHEMA); }

  private rows(query: string, ...params: any[]): Json[] { return this.sql.exec(query, ...params).toArray() as Json[]; }

  // Column names below always come from this code, never from a request.
  insert(table: Table, values: Json): number {
    const keys = Object.keys(values);
    return this.rows(`INSERT INTO ${table}(${keys.join(", ")}) VALUES (${keys.map(() => "?").join(", ")}) RETURNING rowid AS id`, ...keys.map((k) => values[k] ?? null))[0].id;
  }
  update(table: "trips" | "charges", id: number, values: Json): void {
    const keys = Object.keys(values);
    this.sql.exec(`UPDATE ${table} SET ${keys.map((k) => `${k} = ?`).join(", ")} WHERE id = ?`, ...keys.map((k) => values[k] ?? null), id);
  }

  get<T = any>(key: string, fallback: T | null = null): T | null {
    const row = this.rows("SELECT value_json FROM kv_store WHERE key = ?", key)[0];
    return row ? JSON.parse(row.value_json) : fallback;
  }
  set(key: string, value: unknown): void {
    this.sql.exec(`INSERT INTO kv_store VALUES (?, ?, ?) ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json, updated_at_utc = excluded.updated_at_utc`,
      key, JSON.stringify(value), iso(Date.now()));
  }

  delete(key: string): void { this.sql.exec("DELETE FROM kv_store WHERE key = ?", key); }

  // App tokens: only a hash is kept, so the database can't be used to sign in.
  addToken(hash: string, device: string): void {
    const now = Date.now();
    this.sql.exec("INSERT INTO app_tokens VALUES (?, ?, ?, ?)", hash, device, now, now);
    this.sql.exec("DELETE FROM app_tokens WHERE hash NOT IN (SELECT hash FROM app_tokens ORDER BY last_used_ms DESC, rowid DESC LIMIT 10)");
  }
  useToken(hash: string): boolean {
    const now = Date.now(), row = this.rows("SELECT last_used_ms FROM app_tokens WHERE hash = ? AND last_used_ms > ?", hash, now - TOKEN_IDLE)[0];
    if (row && now - row.last_used_ms > 3_600_000) this.sql.exec("UPDATE app_tokens SET last_used_ms = ? WHERE hash = ?", now, hash);
    return !!row;
  }
  deleteToken(hash: string): void { this.sql.exec("DELETE FROM app_tokens WHERE hash = ?", hash); }
  /** Forgets tokens unused for 90 days and says whether any are left. */
  hasTokens(): boolean {
    this.sql.exec("DELETE FROM app_tokens WHERE last_used_ms <= ?", Date.now() - TOKEN_IDLE);
    return this.rows("SELECT COUNT(*) AS n FROM app_tokens")[0].n > 0;
  }

  addSnapshot(s: Json): void {
    this.insert("snapshots", { collected_at_utc: s.freshness.collect_time_utc, polled_at_utc: s.polled_at_utc, status_json: JSON.stringify(s) });
  }
  latestSnapshot(): Json | null {
    const row = this.rows("SELECT status_json FROM snapshots ORDER BY id DESC LIMIT 1")[0];
    return row ? JSON.parse(row.status_json) : null;
  }

  open(table: "trips" | "charges"): Json | null {
    return this.rows(`SELECT * FROM ${table} WHERE status = 'open' ORDER BY id DESC LIMIT 1`)[0] ?? null;
  }
  deleteTrip(id: number): void { this.sql.exec("DELETE FROM trips WHERE id = ?", id); }

  trips(limit: number): Json[] {
    return this.rows("SELECT * FROM trips ORDER BY started_at_utc DESC, id DESC LIMIT ?", limit).map((r) => ({
      ...r, started_at_nz: nz(r.started_at_utc), ended_at_nz: nz(r.ended_at_utc),
      distance_km: round(r.distance_km, 1), energy_used_kwh: round(r.energy_used_kwh, 2),
    }));
  }
  charges(limit: number): Json[] {
    return this.rows("SELECT * FROM charges ORDER BY started_at_utc DESC, id DESC LIMIT ?", limit).map(({ external_key: _, ...r }) => ({
      ...r, started_at_nz: nz(r.started_at_utc), ended_at_nz: nz(r.ended_at_utc),
      energy_kwh: round(r.energy_kwh, 2), peak_kw: round(r.peak_kw, 1), cost_nzd: round(r.cost_nzd, 2),
    }));
  }
  saveCloudCharge(c: { external_key: string; started_at_utc: string; ended_at_utc: string | null; charge_type: string; energy_kwh: number; cost_nzd: number; location_label: string }): void {
    this.sql.exec(`INSERT INTO charges(external_key, status, started_at_utc, ended_at_utc, charge_type, energy_kwh, cost_nzd, location_label, source)
      VALUES (?, 'closed', ?, ?, ?, ?, ?, ?, 'cloud_api') ON CONFLICT(external_key) DO UPDATE SET ended_at_utc = excluded.ended_at_utc,
      charge_type = excluded.charge_type, energy_kwh = excluded.energy_kwh, cost_nzd = excluded.cost_nzd, location_label = excluded.location_label`,
      c.external_key, c.started_at_utc, c.ended_at_utc, c.charge_type, round(c.energy_kwh, 2), c.cost_nzd, c.location_label);
  }

  saveDay(day: string, odometer: number | null, km: number, kwh: number): void {
    this.sql.exec(`INSERT INTO daily_mileage VALUES (?, ?, ?, ?, ?) ON CONFLICT(day) DO UPDATE SET odometer_km = excluded.odometer_km,
      mileage_km = excluded.mileage_km, energy_kwh = excluded.energy_kwh, updated_at_utc = excluded.updated_at_utc`, day, odometer, km, kwh, iso(Date.now()));
  }
  days(limit: number): Json[] {
    return this.rows("SELECT day, odometer_km, mileage_km, energy_kwh FROM daily_mileage ORDER BY day DESC LIMIT ?", limit)
      .map((r) => ({ ...r, mileage_km: round(r.mileage_km, 1), energy_kwh: round(r.energy_kwh, 2) }));
  }

  private tripTotals(days: number): { km: number; kwh: number } {
    return this.rows("SELECT COALESCE(SUM(distance_km), 0) AS km, COALESCE(SUM(energy_used_kwh), 0) AS kwh FROM trips WHERE started_at_utc >= ?",
      iso(Date.now() - days * DAY))[0] as any;
  }
  tripSummary(): Json {
    const week = this.tripTotals(7), km = round(week.km, 1);
    return {
      summary_7d_km: km, summary_7d_avg_eff: km >= 0.5 && week.kwh > 0 ? round((week.kwh / km) * 100, 1) : null,
      summary_30d_km: round(this.tripTotals(30).km, 1),
    };
  }
  monthCharges(): { kwh: number; nzd: number } {
    const r = this.rows("SELECT COALESCE(SUM(energy_kwh), 0) AS kwh, COALESCE(SUM(cost_nzd), 0) AS nzd FROM charges WHERE started_at_utc >= ?", iso(nzMonthStart(Date.now())))[0];
    return { kwh: round(r.kwh, 2), nzd: round(r.nzd, 2) };
  }
  averageDailyKm(days = 14): number | null {
    const since = Date.now() - days * DAY;
    const r = this.rows("SELECT COUNT(*) AS n, COALESCE(SUM(mileage_km), 0) AS km FROM daily_mileage WHERE day >= ? AND mileage_km > 0", dayAt(since, nzOffsetMinutes(since)))[0];
    if (r.n > 0) return round(r.km / r.n, 1);
    const { km } = this.tripTotals(days);
    return km > 0 ? round(km / days, 1) : null;
  }

  audit(action: string, vin: string, ok: boolean, latency: number, detail: string): void {
    this.insert("audit_log", { created_at_utc: iso(Date.now()), method: "POST", action, vin_masked: vin, ok: ok ? 1 : 0, latency_ms: latency, detail });
  }
  audits(limit: number): Json[] {
    return this.rows("SELECT * FROM audit_log ORDER BY id DESC LIMIT ?", limit).map((r) => ({ ...r, created_at_nz: nz(r.created_at_utc), ok: !!r.ok }));
  }

  addRuc(p: { units_1000km: number; start_km: number; end_km: number; cost_nzd: number; admin_fee_nzd: number; licence_number?: string | null; source: string; notes?: string | null; purchased_at_utc?: string }): void {
    this.insert("ruc_purchases", { purchased_at_utc: iso(Date.now()), ...p, cost_nzd: round(p.cost_nzd, 2), admin_fee_nzd: round(p.admin_fee_nzd, 2) });
  }
  rucPurchases(limit: number): Json[] {
    return this.rows("SELECT * FROM ruc_purchases ORDER BY purchased_at_utc DESC, id DESC LIMIT ?", limit)
      .map((r) => ({ ...r, purchased_at_nz: nz(r.purchased_at_utc), total_nzd: round(r.cost_nzd + r.admin_fee_nzd, 2) }));
  }

  counts(): Record<string, number> {
    return Object.fromEntries(TABLES.map((t) => [t, this.rows(`SELECT COUNT(*) AS n FROM ${t}`)[0].n]));
  }
}
