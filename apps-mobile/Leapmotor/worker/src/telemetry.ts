// Turns Leapmotor's raw status into the JSON the iPhone app reads.
import { formatNz, iso, isOn, type Json, maskVin, num, round } from "./util.ts";

// C10/B10 cars report numbered signals; older models use these names directly.
const SIGNALS: Record<string, string> = {
  acInputSlowCharge: "47", healthyChargeEnabled: "48", soc: "1204", preciseSoc: "100003", chargeRemainTime: "1200",
  batteryCurrent: "1178", batteryVoltage: "1177", dcInputFastCharge: "1197", chargeState: "1149", expectedMileage: "3260",
  speed: "1319", totalMileage: "1318", gearStatus: "1010",
  acSwitch: "1938", acSetting: "2183", interiorTemp: "1349",
  driverDoorLockStatus: "1298", lbcmDriverDoorStatus: "1277", rbcmDriverDoorStatus: "1278",
  lbcmLeftRearDoorStatus: "1279", rbcmRightRearDoorStatus: "1280", bbcmBackDoorStatus: "1281",
  leftFrontTirePressure: "2667", rightFrontTirePressure: "2653", leftRearTirePressure: "2646", rightRearTirePressure: "2660",
  leftFrontTirePressureState: "2641", rightFrontTirePressureState: "2648", leftRearTirePressureState: "2655", rightRearTirePressureState: "2662",
  bcmKeyPositionOn3: "1258", sentryMode: "3636",
};

export interface Coordinate { value: number | null; signed: boolean | null }

interface Axis { sign: 1 | -1; last: number; pending?: number; frame?: string | null }
export type GuardState = Record<string, { latitude?: Axis; longitude?: Axis }>;

/**
 * Leapmotor sometimes drops the minus sign, which would put a New Zealand car in
 * the northern hemisphere. Remembers the last trusted sign and restores it, unless
 * the car plausibly crossed over or three reports in a row disagree.
 */
export function guardSign(memory: Axis | undefined, { value, signed }: Coordinate, frame: string | null): { value: number | null; memory?: Axis } {
  if (value === null) return { value, memory };
  if (value < 0) return { value, memory: { sign: -1, last: value } };
  if (!memory) return { value, memory: signed === false ? undefined : { sign: 1, last: value } };
  if (memory.sign > 0 || value === 0) return { value, memory: { sign: memory.sign, last: value } };
  if (signed === false) return { value: -value, memory: { sign: -1, last: -value } };
  if (value - memory.last <= 0.5) return { value, memory: { sign: 1, last: value } };
  const repeat = frame !== null && frame === memory.frame;
  const pending = (memory.pending ?? 0) + (repeat ? 0 : 1);
  if (pending >= 3) return { value, memory: { sign: 1, last: value } };
  return { value: -value, memory: { ...memory, pending, frame } };
}

function coordinate(raw: Json, name: string, signals: string[]): Coordinate {
  if (name in raw) return { value: num(raw[name]), signed: null };
  for (const [i, id] of signals.entries()) if (raw.signal && id in raw.signal) return { value: num(raw.signal[id]), signed: i === 0 };
  return { value: null, signed: null };
}

/** When the car last reported, in milliseconds. Leapmotor's text form is UTC. */
export function collectedAt(raw: Json): number | null {
  if (typeof raw.collectTime === "string") {
    const ms = Date.parse(raw.collectTime.trim().replace(" ", "T") + "Z");
    return Number.isNaN(ms) ? null : ms;
  }
  const sts = raw.signal?.sts;
  if (typeof sts !== "number") return null;
  return sts > 9_999_999_999 ? sts : sts * 1000;
}

export function freshness(collected: number | null, now: number, staleMinutes: number): Json {
  if (collected === null) {
    return { collect_time_utc: null, collect_time_nz: "unknown", age_seconds: null, is_stale: true, warning: "Vehicle telemetry frame timestamp is missing." };
  }
  const age = Math.max(0, Math.floor((now - collected) / 1000)), stale = age > staleMinutes * 60;
  return {
    collect_time_utc: iso(collected), collect_time_nz: formatNz(collected), age_seconds: age, is_stale: stale,
    warning: stale
      ? `Car T-Box telemetry is stale (${round(age / 60, 1)} min old, last frame ${formatNz(collected)}). Check 4G connectivity on the C10 before trusting live actions.`
      : null,
  };
}

const psi = (kpa: number | null) => kpa === null ? null : round(kpa * 0.1450377, 1);

export interface StatusOptions {
  now: number; staleMinutes: number; canWrite: boolean; fallbackLimit: number;
  vehicle: { vin: string; carType: string; nickname: string | null }; guard: GuardState;
}

export function buildStatus(raw: Json, o: StatusOptions): { status: Json; guard: GuardState } {
  const get = (name: string) => num(name in raw ? raw[name] : raw.signal?.[SIGNALS[name]]);
  const rawState = get("chargeState");
  const chargeState = rawState !== null && Number.isInteger(rawState) && rawState >= 0 && rawState <= 6 ? rawState : null;
  const dc = isOn(get("dcInputFastCharge")), ac = isOn(get("acInputSlowCharge"));
  const charger = chargeState === 1 ? (dc ? "dc" : "ac") : ac || dc || chargeState === 2 || chargeState === 6 ? "plugged" : "unplugged";
  const volts = get("batteryVoltage"), amps = get("batteryCurrent");
  const charging = charger === "ac" || charger === "dc";
  const limit = num(raw.chargesocSetting ?? raw.config?.["3"]?.percent) || o.fallbackLimit;
  const kpa = ["leftFront", "rightFront", "leftRear", "rightRear"].map((w) => get(`${w}TirePressure`));
  const tyreStates = ["leftFront", "rightFront", "leftRear", "rightRear"].map((w) => get(`${w}TirePressureState`));
  const healthy = get("healthyChargeEnabled"), sentry = get("sentryMode");

  const collected = collectedAt(raw), frame = collected === null ? null : iso(collected);
  const memory = o.guard[o.vehicle.vin] ?? {};
  const lat = guardSign(memory.latitude, coordinate(raw, "latitude", ["3", "3725", "2190"]), frame);
  const lon = guardSign(memory.longitude, coordinate(raw, "longitude", ["2", "3724", "2191"]), frame);

  const status = {
    mode: "live",
    polled_at_utc: iso(o.now),
    vehicle: { vin_masked: maskVin(o.vehicle.vin), nickname: o.vehicle.nickname || o.vehicle.carType || "Leapmotor C10", car_type: o.vehicle.carType, paint_color: "jadeGreen" },
    battery: {
      soc: get("soc"), precise_soc: get("preciseSoc"), range_km: get("expectedMileage"), charge_limit_percent: Math.trunc(limit),
      charger_state: charger, charge_state_raw: chargeState,
      power_kw: charging && volts !== null && amps !== null ? round(Math.abs(volts * amps) / 1000, 1) : 0,
      remain_minutes: get("chargeRemainTime"), voltage_v: volts, current_a: amps, healthy_charge: healthy === null ? null : healthy === 1,
    },
    security: {
      locked: isOn(get("driverDoorLockStatus")), boot_open: isOn(get("bbcmBackDoorStatus")),
      doors_open: ["lbcmDriverDoorStatus", "rbcmDriverDoorStatus", "lbcmLeftRearDoorStatus", "rbcmRightRearDoorStatus"].some((d) => isOn(get(d))),
      sentry_mode: sentry === null ? null : sentry === 1,
    },
    climate: { active: isOn(get("acSwitch")), interior_temp_c: get("interiorTemp"), outdoor_temp_c: num(raw.outdoorTemp), target_temp_c: get("acSetting") },
    tires: {
      fl_kpa: kpa[0], fr_kpa: kpa[1], rl_kpa: kpa[2], rr_kpa: kpa[3],
      fl_psi: psi(kpa[0]), fr_psi: psi(kpa[1]), rl_psi: psi(kpa[2]), rr_psi: psi(kpa[3]),
      all_ok: tyreStates.every((s) => s === null || s === 0),
    },
    driving: { odometer_km: get("totalMileage"), speed_kmh: get("speed"), ignition_on3: isOn(get("bcmKeyPositionOn3")), gear: get("gearStatus") },
    location: { lat: lat.value, lon: lon.value, hemisphere_guarded: true },
    freshness: freshness(collected, o.now, o.staleMinutes),
    capabilities: { can_write: o.canWrite, reason: o.canWrite ? null : "Set LEAPMOTOR_PIN on the Worker to enable remote commands." },
    ruc: null,
  };
  return { status, guard: { ...o.guard, [o.vehicle.vin]: { latitude: lat.memory, longitude: lon.memory } } };
}
