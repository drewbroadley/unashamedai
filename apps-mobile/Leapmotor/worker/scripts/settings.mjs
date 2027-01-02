// Gathers the Worker's secrets from the files the Python server already uses. Never prints them.
// Your username, password and PIN are deliberately not among them: you enter those in the app.
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseEnv } from "node:util";

const server = fileURLToPath(new URL("../../server/", import.meta.url));

export function loadSecrets() {
  const envFile = resolve(server, ".env");
  if (!existsSync(envFile)) throw new Error("server/.env is missing. Copy server/.env.example and fill it in.");
  const env = parseEnv(readFileSync(envFile, "utf8"));
  const pem = (key, fallback) => readFileSync(resolve(server, env[key]?.trim() || fallback), "utf8");
  const secrets = {
    LEAPMOTOR_VIN: env.LEAPMOTOR_VIN,
    LEAPMOTOR_APP_CERT_PEM: pem("LEAPMOTOR_CERT_PATH", "../wifi-probe/certs/app_cert.pem"),
    LEAPMOTOR_APP_KEY_PEM: pem("LEAPMOTOR_KEY_PATH", "../wifi-probe/certs/app_key.pem"),
  };
  if (!secrets.LEAPMOTOR_VIN?.trim()) throw new Error("Set LEAPMOTOR_VIN in server/.env: only accounts with that car can sign in.");
  return Object.fromEntries(Object.entries(secrets).filter(([, v]) => v?.trim()));
}
