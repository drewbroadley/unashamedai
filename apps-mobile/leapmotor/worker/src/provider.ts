// Where car data comes from: the real Leapmotor cloud, or a built-in simulator.
import type { Config } from "./config.ts";
import { LeapmotorClient, LeapmotorError, type Session, type Vehicle } from "./leapmotor.ts";
import type { Store } from "./store.ts";
import { buildStatus, freshness, type GuardState } from "./telemetry.ts";
import { dayAt, fromB64, historyTimezones, iso, type Json, num, round, toB64, utf8 } from "./util.ts";

export type Command =
  | { do: "lock" } | { do: "unlock" }
  | { do: "boot"; action: "open" | "close" }
  | { do: "charge-limit"; percent: number }
  | { do: "charge"; action: "start" | "stop" | "unlock_plug" }
  | { do: "climate"; active: boolean; temp: number }
  | { do: "quick-climate"; mode: "cool" | "heat"; temp: number };

export class HttpError extends Error {
  status: number;
  constructor(status: number, message: string) { super(message); this.status = status; }
}

export interface Provider {
  mode: "live" | "demo";
  status(): Promise<Json>;
  syncHistory(): Promise<void>;
  run(command: Command, pin: string | null): Promise<void>;
  signIn(username: string, password: string): Promise<void>;
  signOut(): void;
}

const DAY = 86_400_000;

const climate = (circle: "in" | "out", mode: "cold" | "hot" | "wind", temp: number, fan: number): Json =>
  ({ circle, mode, operate: "manual", position: "all", temperature: String(temp), windlevel: String(fan), wshld: "0" });

/** What each command looks like to the car. Anything not listed can't be sent. */
function remoteCommand(c: Exclude<Command, { do: "charge-limit" }>): [id: string, content: Json] {
  switch (c.do) {
    case "lock": return ["110", { value: "lock" }];
    case "unlock": return ["110", { value: "unlock" }];
    case "boot": return ["130", { value: c.action === "open" ? "true" : "false" }];
    case "charge": return c.action === "unlock_plug" ? ["192", { operation: "unlock" }] : ["193", { value: c.action }];
    case "climate": return ["170", c.active ? climate("out", "wind", c.temp, 3) : { operate: "off" }];
    case "quick-climate": return ["170", climate("in", c.mode === "cool" ? "cold" : "hot", c.temp, 7)];
  }
}

export class LiveProvider implements Provider {
  mode = "live" as const;
  private config: Config;
  private store: Store;
  private client: LeapmotorClient | null = null;
  private vehicle: Vehicle | null = null;

  constructor(config: Config, store: Store) { this.config = config; this.store = store; }

  // The saved sign-in includes a private key, so it's encrypted with a key that lives
  // only in the Worker's secrets. The password and PIN are never saved at all.
  private async sealingKey(): Promise<CryptoKey> {
    const base = await crypto.subtle.importKey("raw", utf8(this.config.sessionKey), "HKDF", false, ["deriveKey"]);
    return crypto.subtle.deriveKey({ name: "HKDF", hash: "SHA-256", salt: new Uint8Array(), info: utf8("c10 saved sign-in") },
      base, { name: "AES-GCM", length: 256 }, false, ["encrypt", "decrypt"]);
  }
  private async loadSession(): Promise<Session | null> {
    const saved = this.store.get<{ iv: string; data: string }>("leapmotor_session");
    if (!saved) return null;
    try {
      const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: fromB64(saved.iv) }, await this.sealingKey(), fromB64(saved.data));
      return JSON.parse(new TextDecoder().decode(plain));
    } catch { return null; } // C10_SESSION_KEY changed
  }
  private saveSession = async (session: Session | null): Promise<void> => {
    const iv = crypto.getRandomValues(new Uint8Array(12));
    const data = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await this.sealingKey(), utf8(JSON.stringify(session)));
    this.store.set("leapmotor_session", { iv: toB64(iv), data: toB64(new Uint8Array(data)) });
  };

  private checkSettings(): void {
    if (this.config.missing.length) throw new HttpError(503, `The Worker is missing: ${this.config.missing.join(", ")}.`);
    if (this.config.sessionKey.length < 32) throw new HttpError(503, "C10_SESSION_KEY must be at least 32 characters.");
  }

  private async findCar(client: LeapmotorClient): Promise<Vehicle> {
    const found = (await client.vehicles()).find((v) => v.vin.toUpperCase() === this.config.vin);
    if (!found) throw new HttpError(403, "That Leapmotor account doesn't have this car.");
    return found;
  }

  /** Only an account that has this Worker's car gets in, and nothing is saved until that's known. */
  async signIn(username: string, password: string): Promise<void> {
    this.checkSettings();
    const deviceId = this.store.get<string>("device_id") ?? crypto.randomUUID().replaceAll("-", "");
    const attempt = new LeapmotorClient(this.config.connection, null, async () => {});
    await attempt.login(username, password, deviceId);
    const vehicle = await this.findCar(attempt);
    await this.saveSession(attempt.session);
    this.store.set("device_id", deviceId);
    this.client = new LeapmotorClient(this.config.connection, attempt.session, this.saveSession);
    this.vehicle = vehicle;
  }

  signOut(): void {
    this.store.delete("leapmotor_session");
    this.client = this.vehicle = null;
  }

  private async connect(): Promise<{ client: LeapmotorClient; vehicle: Vehicle }> {
    this.checkSettings();
    if (!this.client) {
      const session = await this.loadSession();
      if (!session) throw new LeapmotorError("session", "Not signed in to Leapmotor. Sign in again.");
      this.client = new LeapmotorClient(this.config.connection, session, this.saveSession);
    }
    this.vehicle ??= await this.findCar(this.client);
    return { client: this.client, vehicle: this.vehicle };
  }

  async status(): Promise<Json> {
    const { client, vehicle } = await this.connect();
    const raw = await client.status(vehicle);
    const { status, guard } = buildStatus(raw, {
      now: Date.now(), staleMinutes: this.config.staleMinutes, canWrite: true, vehicle,
      fallbackLimit: this.store.get<number>("charge_limit_percent", 90)!, guard: this.store.get<GuardState>("hemisphere_guard", {})!,
    });
    this.store.set("hemisphere_guard", guard);
    this.store.set("charge_limit_percent", status.battery.charge_limit_percent);
    return status;
  }

  async syncHistory(): Promise<void> {
    const { client, vehicle } = await this.connect();
    const now = Date.now();
    try {
      for (const d of await client.dailyMileage(vehicle, now - 30 * DAY, now)) {
        if (d.day) this.store.saveDay(String(d.day), num(d.currentMileage), num(d.accumulatedMileage) ?? 0, num(d.accumulatedEnergyConsume) ?? 0);
      }
    } catch (e) { console.warn("Daily mileage sync failed:", (e as Error).message); }

    const errors: string[] = [];
    for (const zone of historyTimezones(now)) {
      try {
        const records = await client.chargeHistory(vehicle, dayAt(now - 30 * DAY, zone.offset), dayAt(now, zone.offset), zone.label);
        for (const r of records) this.saveCharge(r);
        this.store.set("cloud_charge_sync_status", `ok (tz=${zone.label}, ${records.length} records)`);
        return;
      } catch (e) { errors.push(`${zone.label}: ${(e as Error).message}`); }
    }
    this.store.set("cloud_charge_sync_status", `failed (${errors.join("; ")})`);
  }

  private saveCharge(r: Json): void {
    const start = num(r.chargeGunStartTs), end = num(r.chargeGunEndTs);
    if (!start) return;
    const type = String(r.chargeType) === "2" ? "DC" : "AC", kwh = num(r.chargeInEnergy) ?? 0;
    this.store.saveCloudCharge({
      external_key: `cloud:${iso(start)}:${type}:${kwh.toFixed(2)}`, started_at_utc: iso(start), ended_at_utc: end ? iso(end) : null, charge_type: type,
      energy_kwh: kwh, cost_nzd: round(kwh * (type === "DC" ? this.config.rates.dc : this.config.rates.ac), 2), location_label: `Cloud ${type} Session`,
    });
  }

  async run(command: Command, pin: string | null): Promise<void> {
    if (!pin) throw new HttpError(400, "Add your car's PIN in the app's Settings to send commands.");
    const { client, vehicle } = await this.connect();
    if (command.do === "charge-limit") {
      await client.setChargeLimit(vehicle.vin, command.percent, pin);
      this.store.set("charge_limit_percent", command.percent);
    } else {
      await client.command(vehicle.vin, ...remoteCommand(command), pin);
    }
  }
}

export const toHttpError = (e: unknown): HttpError => {
  if (e instanceof HttpError) return e;
  if (e instanceof LeapmotorError) return new HttpError(e.kind === "session" ? 401 : e.kind === "login" ? 403 : 502, e.message);
  console.error("Unexpected error:", e);
  return new HttpError(500, "Something went wrong in the Worker. Its logs have the details.");
};

/** A pretend C10 in Wellington, for trying the app and testing. Makes no network requests. */
export class DemoProvider implements Provider {
  mode = "demo" as const;
  private config: Config;
  private store: Store;

  constructor(config: Config, store: Store) {
    this.config = config; this.store = store;
    if (!store.get("demo_state")) this.seed();
  }

  private seed(): void {
    const now = Date.now(), ago = (hours: number) => iso(now - hours * 3_600_000), { store } = this;
    store.set("demo_state", {
      precise_soc: 78.4, range_km: 329, limit: 90, charger: "ac", power_kw: 11, remain: 65, locked: true, boot: false,
      climate: false, target: 21, cabin: 19.5, outdoor: 16, odometer: 4812,
    });
    const trip = { status: "closed", source: "local_poller" }, charge = { ...trip, charge_limit_percent: 90 };
    store.insert("trips", { ...trip, started_at_utc: ago(3.4), ended_at_utc: ago(3), start_odometer_km: 4793.6, end_odometer_km: 4812, distance_km: 18.4, start_soc: 83, end_soc: 78.4, energy_used_kwh: 3.22, efficiency_kwh_per_100km: 17.5, start_lat: -41.2127, start_lon: 174.908, end_lat: -41.2865, end_lon: 174.7762, label: "Lower Hutt → Wellington CBD" });
    store.insert("trips", { ...trip, started_at_utc: ago(26), ended_at_utc: iso(now - 25 * 3_600_000 - 41 * 60_000), start_odometer_km: 4779.4, end_odometer_km: 4793.6, distance_km: 14.2, start_soc: 86.5, end_soc: 83, energy_used_kwh: 2.45, efficiency_kwh_per_100km: 17.3, start_lat: -41.2865, start_lon: 174.7762, end_lat: -41.2244, end_lon: 174.8819, label: "Wellington CBD → Petone" });
    store.insert("charges", { ...charge, external_key: "demo:home-ac-1", started_at_utc: ago(10), ended_at_utc: ago(6), charge_type: "AC", start_soc: 24, end_soc: 90, energy_kwh: 46.13, peak_kw: 11, cost_nzd: round(46.13 * this.config.rates.ac, 2), location_label: "Home Wallbox · 11 kW AC" });
    store.insert("charges", { ...charge, external_key: "demo:chargenet-dc-1", started_at_utc: ago(72), ended_at_utc: iso(now - 72 * 3_600_000 + 34 * 60_000), charge_type: "DC", start_soc: 18, end_soc: 85, energy_kwh: 46.83, peak_kw: 84.5, cost_nzd: round(46.83 * this.config.rates.dc, 2), location_label: "ChargeNet Kaiwharawhara DC" });
    for (const [days, km, kwh] of [[1, 32.6, 5.1], [2, 64.8, 11.4], [3, 27.5, 3.8]]) store.saveDay(dayAt(now - days * DAY, 720), 4812 - days * 30, km, kwh);
    store.set("cloud_charge_sync_status", "demo_mode (seeded Wellington sessions)");
    store.set("ruc_config", { plate: "C10EV", licensed_to_km: 5200, block_start_km: 200, warn_km: 500, critical_km: 150, rate_per_1000km_nzd: 76, admin_fee_nzd: 12.44 });
    store.addRuc({ units_1000km: 5, start_km: 200, end_km: 5200, cost_nzd: 380, admin_fee_nzd: 12.44, licence_number: "NZTA-DEMO-5K", source: "demo", notes: "Initial 5,000 km demo EV RUC licence", purchased_at_utc: ago(45 * 24) });
  }

  async status(): Promise<Json> {
    const s = this.store.get<Json>("demo_state")!, now = Date.now();
    return {
      mode: "demo", polled_at_utc: iso(now), vehicle: { vin_masked: "LFZB****DEMO", nickname: "C10 Demo (Wellington)", car_type: "C10", paint_color: "jadeGreen" },
      battery: {
        soc: round(s.precise_soc), precise_soc: s.precise_soc, range_km: s.range_km, charge_limit_percent: s.limit, charger_state: s.charger,
        charge_state_raw: s.charger === "ac" ? 1 : s.charger === "plugged" ? 6 : 0, power_kw: s.power_kw, remain_minutes: s.remain,
        voltage_v: 392.4, current_a: s.charger === "ac" ? 28 : 0, healthy_charge: s.limit <= 90,
      },
      security: { locked: s.locked, boot_open: s.boot, doors_open: false, sentry_mode: false },
      climate: { active: s.climate, interior_temp_c: s.climate ? s.target : s.cabin, outdoor_temp_c: s.outdoor, target_temp_c: s.target },
      tires: { fl_kpa: 250, fr_kpa: 250, rl_kpa: 250, rr_kpa: 250, fl_psi: 36.3, fr_psi: 36.3, rl_psi: 36.3, rr_psi: 36.3, all_ok: true },
      driving: { odometer_km: s.odometer, speed_kmh: 0, ignition_on3: false, gear: 0 },
      location: { lat: -41.2127, lon: 174.908, hemisphere_guarded: true },
      freshness: freshness(now, now, this.config.staleMinutes), capabilities: { can_write: true, reason: null }, ruc: null,
    };
  }

  async syncHistory(): Promise<void> {}
  async signIn(): Promise<void> {}
  signOut(): void {}

  async run(c: Command): Promise<void> {
    const s = this.store.get<Json>("demo_state")!;
    if (c.do === "lock" || c.do === "unlock") s.locked = c.do === "lock";
    if (c.do === "boot") s.boot = c.action === "open";
    if (c.do === "charge-limit") { s.limit = c.percent; this.store.set("charge_limit_percent", c.percent); }
    if (c.do === "charge") {
      s.charger = c.action === "start" ? "ac" : c.action === "unlock_plug" || s.charger === "unplugged" ? "unplugged" : "plugged";
      s.power_kw = c.action === "start" ? 11 : 0;
      s.remain = c.action === "start" ? 65 : null;
    }
    if (c.do === "climate") { s.climate = c.active; s.target = c.temp; }
    if (c.do === "quick-climate") { s.climate = true; s.target = c.temp; }
    this.store.set("demo_state", s);
  }
}
