// One Durable Object per car: owns the history, polls on a timer and answers the app.
import { DurableObject } from "cloudflare:workers";
import { type Config, type Env, readConfig } from "./config.ts";
import { LeapmotorError } from "./leapmotor.ts";
import { type Command, DemoProvider, HttpError, LiveProvider, type Provider, toHttpError } from "./provider.ts";
import { DEFAULT_FEE, DEFAULT_RATE, parseReceipt, rucQuotes, rucSummary } from "./ruc.ts";
import { recordCharge, recordTrip } from "./sessions.ts";
import { Store } from "./store.ts";
import { freshness } from "./telemetry.ts";
import { type Json, round, toB64, utf8 } from "./util.ts";

const HISTORY_EVERY = 30 * 60_000;
const MINUTE = 60_000;

const sha256 = async (s: string) => toB64(new Uint8Array(await crypto.subtle.digest("SHA-256", utf8(s))));

export class C10Car extends DurableObject<Env> {
  private config: Config;
  private store: Store;
  private provider: Provider;
  private queue: Promise<unknown> = Promise.resolve();
  private lastFetch = 0;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.config = readConfig(env);
    this.store = new Store(ctx.storage.sql);
    this.provider = this.config.demo ? new DemoProvider(this.config, this.store) : new LiveProvider(this.config, this.store);
    ctx.blockConcurrencyWhile(async () => {
      if (this.config.poll && this.store.hasTokens() && await ctx.storage.getAlarm() === null) await ctx.storage.setAlarm(Date.now() + 15_000);
    });
  }

  /** One conversation with Leapmotor at a time, so sign-ins and commands can't overlap. */
  private serial<T>(fn: () => Promise<T>): Promise<T> {
    const run = this.queue.then(fn);
    this.queue = run.catch(() => {});
    return run;
  }

  // --- Polling ---

  async alarm(): Promise<void> {
    if (!this.config.poll) return;
    if (!this.store.hasTokens()) return this.forgetSignIn(); // nobody has used the app for 90 days
    const { pollIdleSec, pollActiveSec } = this.config;
    // Booked first, so polling carries on even if this run is cut off.
    await this.ctx.storage.setAlarm(Date.now() + pollIdleSec * 1000);
    let wait = pollIdleSec;
    try {
      const s = await this.serial(() => this.poll());
      this.store.set("session_failures", 0);
      // An old report may still say "charging", so only a fresh one counts.
      const active = !s.freshness.is_stale && (s.driving.ignition_on3 || (s.driving.speed_kmh ?? 0) > 1 || ["ac", "dc"].includes(s.battery.charger_state));
      if (active) wait = pollActiveSec;
    } catch (e) {
      console.warn("Poll failed:", (e as Error).message);
      if (e instanceof LeapmotorError && e.kind === "session") {
        // Nothing will work until someone signs in again, so ask less and less often, down to every 6 hours.
        const failures = this.store.get<number>("session_failures", 0)! + 1;
        this.store.set("session_failures", failures);
        wait = Math.min(6 * 3600, pollIdleSec * 2 ** Math.min(failures, 10));
      }
    }
    await this.ctx.storage.setAlarm(Date.now() + wait * 1000);
  }

  private async fetchStatus(): Promise<Json> {
    const status = await this.provider.status();
    this.lastFetch = Date.now();
    this.ctx.storage.transactionSync(() => {
      this.store.addSnapshot(status);
      recordTrip(status, this.store, this.config.batteryKwh);
      recordCharge(status, this.store, this.config.batteryKwh, this.config.rates);
    });
    return status;
  }

  /** Call through serial(). Repeat calls within 10 seconds share one answer. */
  private async poll(): Promise<Json> {
    const recent = Date.now() - this.lastFetch < 10_000 ? this.latest() : null;
    if (recent) return recent;
    const status = await this.fetchStatus();
    if (Date.now() - this.store.get<number>("last_history_sync_ms", 0)! >= HISTORY_EVERY) {
      this.store.set("last_history_sync_ms", Date.now());
      try { await this.provider.syncHistory(); } catch (e) { console.warn("History sync skipped:", (e as Error).message); }
    }
    return status;
  }

  /** The newest saved report, with its age worked out now and not when it was saved. */
  private latest(): Json | null {
    const s = this.store.latestSnapshot();
    if (!s) return null;
    const collected = s.freshness.collect_time_utc;
    return { ...s, freshness: freshness(collected ? Date.parse(collected) : null, Date.now(), this.config.staleMinutes) };
  }

  private async latestOrFetch(): Promise<Json> {
    return this.latest() ?? await this.serial(async () => this.latest() ?? await this.fetchStatus());
  }

  // --- Signing in and out ---

  async login(i: Input, ip: string): Promise<Json> {
    const username = i.text("username", 200)?.trim(), password = i.text("password", 200), device = i.text("device", 60) ?? "Unknown device";
    if (!username || !password) throw new HttpError(422, "Enter your Leapmotor email and password.");
    return this.serial(async () => {
      // Limits guessing, and stops strangers using this Worker to lock Leapmotor accounts.
      const recent = this.store.get<{ at: number; ip: string }[]>("failed_sign_ins", [])!.filter((f) => f.at > Date.now() - 60 * MINUTE);
      if (recent.length >= 30 || recent.filter((f) => f.ip === ip && f.at > Date.now() - 15 * MINUTE).length >= 5) {
        throw new HttpError(429, "Too many failed sign-ins. Try again later.");
      }
      try { await this.provider.signIn(username, password); } catch (e) {
        const error = toHttpError(e);
        if (error.status === 403) this.store.set("failed_sign_ins", [...recent, { at: Date.now(), ip }]);
        throw error;
      }
      const token = `c10_${toB64(crypto.getRandomValues(new Uint8Array(32))).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "")}`;
      this.store.addToken(await sha256(token), device);
      this.store.set("session_failures", 0);
      this.store.audit("sign_in", "account", true, 0, device);
      if (this.config.poll) await this.ctx.storage.setAlarm(Date.now() + 15_000);
      return { token };
    });
  }

  async logout(hash: string): Promise<Json> {
    return this.serial(async () => {
      this.store.deleteToken(hash);
      if (!this.store.hasTokens()) await this.forgetSignIn();
      return { ok: true };
    });
  }

  private async forgetSignIn(): Promise<void> {
    this.provider.signOut();
    await this.ctx.storage.deleteAlarm();
  }

  // --- Requests ---

  async fetch(request: Request): Promise<Response> {
    try {
      const url = new URL(request.url), path = url.pathname.slice("/api/v1".length);
      if (path === "/login" && request.method === "POST") {
        return Response.json(await this.login(new Input(await readBody(request)), request.headers.get("CF-Connecting-IP") ?? "local"));
      }
      const hash = await sha256(/^Bearer\s+(\S+)$/i.exec(request.headers.get("Authorization") ?? "")?.[1] ?? "");
      if (!this.store.useToken(hash)) throw new HttpError(401, "Sign in again.");
      if (path === "/logout" && request.method === "POST") return Response.json(await this.logout(hash));
      const route = ROUTES[path];
      if (!route) throw new HttpError(404, "Not Found");
      if (route.method !== request.method) throw new HttpError(405, "Method Not Allowed");
      const input = new Input(route.body ? await readBody(request) : Object.fromEntries(url.searchParams));
      return Response.json(await route.handle(this, input));
    } catch (e) {
      const error = toHttpError(e);
      return Response.json({ detail: error.message }, { status: error.status });
    }
  }

  private ruc(s: Json | null): Json {
    return rucSummary(s?.driving.odometer_km ?? null, this.store.get<Json>("ruc_config", {})!, this.store.averageDailyKm());
  }
  private withRuc = (s: Json): Json => ({ ...s, ruc: this.ruc(s) });

  async health(): Promise<Json> {
    const s = this.latest();
    return {
      status: "ok", mode: this.provider.mode, poller_running: this.config.poll, auth_enabled: true,
      last_polled_utc: s?.polled_at_utc ?? null, last_collect_nz: s?.freshness.collect_time_nz ?? null, is_stale: s?.freshness.is_stale ?? false,
      cloud_charge_sync_status: this.store.get("cloud_charge_sync_status", "not_run"), counts: this.store.counts(),
    };
  }

  status = async (): Promise<Json> => this.withRuc(await this.latestOrFetch());

  async refresh(): Promise<Json> {
    const start = Date.now();
    try {
      const s = this.withRuc(await this.serial(() => this.poll()));
      this.store.audit("refresh", s.vehicle.vin_masked, true, Date.now() - start, "ok");
      return s;
    } catch (e) {
      const error = toHttpError(e);
      this.store.audit("refresh", "unknown", false, Date.now() - start, error.message);
      throw error;
    }
  }

  async command(action: string, command: Command, pin: string | null): Promise<Json> {
    const start = Date.now(), vin = this.latest()?.vehicle.vin_masked ?? "unknown";
    return this.serial(async () => {
      try { await this.provider.run(command, pin); } catch (e) {
        const error = toHttpError(e);
        this.store.audit(action, vin, false, Date.now() - start, error.message);
        throw error;
      }
      // The car has already acted, so a failed read here is a warning and not a failure.
      let status = this.latest(), warning: string | null = null;
      try { status = await this.fetchStatus(); warning = status.freshness.warning; } catch (e) {
        warning = `The command worked, but the latest status couldn't be read: ${toHttpError(e).message}`;
      }
      const latency = Date.now() - start, masked = status?.vehicle.vin_masked ?? vin;
      this.store.audit(action, masked, true, latency, warning ?? "ok");
      return { ok: true, action, vin_masked: masked, latency_ms: latency, warning, status: status && this.withRuc(status) };
    });
  }

  async quickClimate(mode: "cool" | "heat" | "auto", temp: number, pin: string | null): Promise<Json> {
    if (mode === "auto") {
      const s = await this.latestOrFetch(), cabin: number | null = s.climate.interior_temp_c;
      if (cabin === null || s.freshness.is_stale) throw new HttpError(409, "Cabin temperature is unknown or stale; send mode 'cool' or 'heat' explicitly.");
      if (Math.abs(cabin - temp) <= 0.5) throw new HttpError(409, `Cabin is already at ${cabin} C; nothing sent.`);
      mode = cabin > temp ? "cool" : "heat";
    }
    return this.command(`quick_${mode}:${temp}`, { do: "quick-climate", mode, temp }, pin);
  }

  async trips(limit: number): Promise<Json> {
    return { trips: this.store.trips(limit), daily_cloud: this.store.days(30), ...this.store.tripSummary() };
  }

  async charges(limit: number): Promise<Json> {
    const month = this.store.monthCharges();
    return {
      charges: this.store.charges(limit), month_total_kwh: month.kwh, month_total_nzd: month.nzd,
      cloud_sync_status: this.store.get("cloud_charge_sync_status", "not_run"),
      active_limit_percent: this.latest()?.battery.charge_limit_percent ?? this.store.get("charge_limit_percent", 90),
    };
  }

  audits = async (limit: number): Promise<Json[]> => this.store.audits(limit);

  async rucStatus(): Promise<Json> {
    let s = this.latest();
    if (!s) try { s = await this.latestOrFetch(); } catch { /* still useful without an odometer */ }
    const cfg = this.store.get<Json>("ruc_config", {})!, rate = cfg.rate_per_1000km_nzd ?? DEFAULT_RATE, fee = cfg.admin_fee_nzd ?? DEFAULT_FEE;
    return { summary: this.ruc(s), quotes: rucQuotes(rate, fee), purchases: this.store.rucPurchases(50), rate_per_1000km_nzd: rate, admin_fee_nzd: fee };
  }

  private saveRuc(changes: Json, action: string, detail: string): Promise<Json> {
    this.store.set("ruc_config", { warn_km: 500, critical_km: 150, rate_per_1000km_nzd: DEFAULT_RATE, admin_fee_nzd: DEFAULT_FEE, ...this.store.get<Json>("ruc_config", {}), ...changes });
    this.store.audit(`ruc:${action}`, this.latest()?.vehicle.vin_masked ?? "local", true, 1, detail);
    return this.rucStatus();
  }

  async rucConfig(i: Input): Promise<Json> {
    const limit = i.int("licensed_to_km", 1000, 2_000_000), start = i.optionalInt("block_start_km", 0), warn = i.int("warn_km", 50, 5000, 500), plate = i.text("plate", 20);
    return this.saveRuc({
      licensed_to_km: limit, block_start_km: start !== null && start < limit ? start : Math.max(0, limit - 1000),
      warn_km: warn, critical_km: Math.min(i.int("critical_km", 10, 2000, 150), warn), ...(plate ? { plate: plate.trim().toUpperCase() } : {}),
    }, "config", `licensed_to_km=${limit}`);
  }

  async rucPurchase(i: Input): Promise<Json> {
    const units = i.int("units_1000km", 1, 50), km = units * 1000, given = i.optionalInt("end_km", 1000), cfg = this.store.get<Json>("ruc_config", {})!;
    const start = given !== null ? Math.max(0, given - km) : cfg.licensed_to_km ?? round(this.latest()?.driving.odometer_km ?? 0), end = given ?? start + km;
    this.store.addRuc({
      units_1000km: units, start_km: start, end_km: end, cost_nzd: units * (cfg.rate_per_1000km_nzd ?? DEFAULT_RATE), admin_fee_nzd: cfg.admin_fee_nzd ?? DEFAULT_FEE,
      licence_number: i.text("licence_number", 100), source: "manual", notes: i.text("notes", 2000),
    });
    return this.saveRuc({ licensed_to_km: end, block_start_km: start }, "purchase", `+${km}km -> ${end}km`);
  }

  async rucReceipt(i: Input): Promise<Json> {
    const text = i.text("text", 20_000) ?? "";
    if (text.length < 5) throw new HttpError(422, "text must be at least 5 characters.");
    const receipt = parseReceipt(text);
    if (!receipt) throw new HttpError(422, "Could not find an RUC end distance (e.g. 'End distance: 10,000 km' or 'Licensed to: 10,000 km').");
    const { end } = receipt, cfg = this.store.get<Json>("ruc_config", {})!;
    let start = receipt.start ?? cfg.licensed_to_km ?? Math.max(0, end - 1000);
    if (start >= end) start = Math.max(0, end - 1000);
    const units = Math.max(1, round((end - start) / 1000));
    this.store.addRuc({
      units_1000km: units, start_km: start, end_km: end, cost_nzd: units * (cfg.rate_per_1000km_nzd ?? DEFAULT_RATE), admin_fee_nzd: cfg.admin_fee_nzd ?? DEFAULT_FEE,
      licence_number: receipt.licence, source: "nzta_receipt", notes: "Imported from pasted NZTA confirmation text",
    });
    return this.saveRuc({ licensed_to_km: end, block_start_km: start, ...(receipt.plate ? { plate: receipt.plate } : {}) }, "import_receipt", `end_km=${end}`);
  }
}

// --- Input checking ---

async function readBody(request: Request): Promise<Json> {
  const text = await request.text();
  if (text.length > 100_000) throw new HttpError(413, "Request is too large.");
  if (!text) return {};
  let body: unknown;
  try { body = JSON.parse(text); } catch { throw new HttpError(422, "Send a JSON body."); }
  if (typeof body !== "object" || body === null || Array.isArray(body)) throw new HttpError(422, "Send a JSON object.");
  return body as Json;
}

class Input {
  private data: Json;
  constructor(data: Json) { this.data = data; }
  private value(key: string): unknown { return Object.hasOwn(this.data, key) ? this.data[key] : undefined; }

  int(key: string, min: number, max: number, fallback?: number): number {
    const v = this.value(key) ?? fallback;
    if (typeof v !== "number" || !Number.isInteger(v) || v < min || v > max) throw new HttpError(422, `${key} must be a whole number from ${min} to ${max}.`);
    return v;
  }
  optionalInt(key: string, min: number): number | null { return this.value(key) == null ? null : this.int(key, min, 10_000_000); }
  /** The car's PIN travels in the body, which Cloudflare doesn't log. */
  pin(): string | null { return this.text("pin", 20)?.trim() || null; }
  limit(): number {
    const raw = this.value("limit");
    this.data = { limit: raw === undefined ? 50 : Number(raw) };
    return this.int("limit", 1, 500);
  }
  bool(key: string): boolean {
    const v = this.value(key);
    if (typeof v !== "boolean") throw new HttpError(422, `${key} must be true or false.`);
    return v;
  }
  oneOf<T extends string>(key: string, options: readonly T[], fallback?: T): T {
    const v = this.value(key) ?? fallback;
    if (!options.includes(v as T)) throw new HttpError(422, `${key} must be one of: ${options.join(", ")}.`);
    return v as T;
  }
  text(key: string, max: number): string | null {
    const v = this.value(key) ?? null;
    if (v !== null && (typeof v !== "string" || v.length > max)) throw new HttpError(422, `${key} must be text of up to ${max} characters.`);
    return v as string | null;
  }
}

interface Route { method: "GET" | "POST"; body?: boolean; handle(car: C10Car, i: Input): Promise<unknown> }
const get = (handle: Route["handle"]): Route => ({ method: "GET", handle });
const post = (handle: Route["handle"], body = true): Route => ({ method: "POST", body, handle });

const ROUTES: Record<string, Route> = Object.assign(Object.create(null), {
  "/health": get((c) => c.health()),
  "/status": get((c) => c.status()),
  "/trips": get((c, i) => c.trips(i.limit())),
  "/charges": get((c, i) => c.charges(i.limit())),
  "/audit": get((c, i) => c.audits(i.limit())),
  "/ruc": get((c) => c.rucStatus()),
  "/refresh": post((c) => c.refresh(), false),
  "/commands/lock": post((c, i) => c.command("lock_vehicle", { do: "lock" }, i.pin())),
  "/commands/unlock": post((c, i) => c.command("unlock_vehicle", { do: "unlock" }, i.pin())),
  "/commands/boot": post((c, i) => {
    const action = i.oneOf("action", ["open", "close"]);
    return c.command(`${action}_trunk`, { do: "boot", action }, i.pin());
  }),
  "/commands/charge-limit": post((c, i) => {
    const percent = i.int("percent", 50, 100);
    return c.command(`set_charge_limit:${percent}`, { do: "charge-limit", percent }, i.pin());
  }),
  "/commands/charge": post((c, i) => {
    const action = i.oneOf("action", ["start", "stop", "unlock_plug"]);
    return c.command(`charge:${action}`, { do: "charge", action }, i.pin());
  }),
  "/commands/climate": post((c, i) => {
    const active = i.bool("active");
    return c.command(active ? "ac_on" : "ac_off", { do: "climate", active, temp: i.int("target_temp_c", 16, 32, 21) }, i.pin());
  }),
  "/commands/climate/quick": post((c, i) => c.quickClimate(i.oneOf("mode", ["cool", "heat", "auto"], "auto"), i.int("target_temp_c", 16, 32, 21), i.pin())),
  "/ruc/config": post((c, i) => c.rucConfig(i)),
  "/ruc/purchases": post((c, i) => c.rucPurchase(i)),
  "/ruc/import-receipt": post((c, i) => c.rucReceipt(i)),
});
