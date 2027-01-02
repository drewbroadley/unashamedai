import type { C10Car } from "./car.ts";
import { num } from "./util.ts";

/** Public key of appgateway.leapmotor-international.de (certificate valid to 13 August 2027). */
const GATEWAY_PIN = "gVb+SZ2GBCAhSDc1IA2Ra6jc+O4UrAEZWUmZG6FnQvU=";

type Secrets = "C10_SESSION_KEY" | "LEAPMOTOR_VIN" | "LEAPMOTOR_APP_CERT_PEM" | "LEAPMOTOR_APP_KEY_PEM";
type Settings = "C10_DEMO" | "C10_POLL" | "C10_POLL_ACTIVE_SEC" | "C10_POLL_IDLE_SEC" | "C10_STALE_AFTER_MIN" | "C10_BATTERY_USABLE_KWH"
  | "C10_HOME_AC_NZD_PER_KWH" | "C10_PUBLIC_DC_NZD_PER_KWH" | "LEAPMOTOR_BASE_URL" | "LEAPMOTOR_SERVER_PINS";
export type Env = { CAR: DurableObjectNamespace<C10Car> } & Partial<Record<Secrets | Settings, string>>;

export type Config = ReturnType<typeof readConfig>;
export function readConfig(env: Env) {
  const text = (k: Secrets | Settings) => env[k]?.trim() || null;
  const number = (k: Settings, fallback: number) => num(text(k)) ?? fallback;
  return {
    demo: text("C10_DEMO") === "1",
    poll: text("C10_POLL") !== "0",
    pollActiveSec: Math.max(15, number("C10_POLL_ACTIVE_SEC", 60)),
    pollIdleSec: Math.max(60, number("C10_POLL_IDLE_SEC", 600)),
    staleMinutes: Math.max(5, number("C10_STALE_AFTER_MIN", 60)),
    batteryKwh: number("C10_BATTERY_USABLE_KWH", 69.9),
    rates: { ac: number("C10_HOME_AC_NZD_PER_KWH", 0.15), dc: number("C10_PUBLIC_DC_NZD_PER_KWH", 0.75) },
    vin: text("LEAPMOTOR_VIN")?.toUpperCase() ?? null,
    missing: (["C10_SESSION_KEY", "LEAPMOTOR_VIN", "LEAPMOTOR_APP_CERT_PEM", "LEAPMOTOR_APP_KEY_PEM"] as const).filter((k) => !text(k)),
    sessionKey: text("C10_SESSION_KEY") ?? "",
    connection: {
      appCertPem: text("LEAPMOTOR_APP_CERT_PEM") ?? "", appKeyPem: text("LEAPMOTOR_APP_KEY_PEM") ?? "",
      baseUrl: text("LEAPMOTOR_BASE_URL") ?? "https://appgateway.leapmotor-international.de",
      pins: text("LEAPMOTOR_SERVER_PINS")?.split(",").map((p) => p.trim()) ?? [GATEWAY_PIN],
    },
  };
}
