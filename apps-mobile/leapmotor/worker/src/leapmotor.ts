// Leapmotor cloud client: sign-in, reads and remote commands.
import { createPrivateKey } from "node:crypto";
import forge from "node-forge";
import { accountCertPassword, deviceIdFromToken, encryptPin, form, loginHeaders, POLICY_ID, signedHeaders, signKey } from "./signing.ts";
import { type ClientCert, tlsRequest } from "./tls13.ts";
import { fromB64, type Json, parseJson, toB64 } from "./util.ts";

const ACCOUNT = "/carownerservice/oversea/acct/v1";
const VEHICLE = "/carownerservice/oversea/vehicle/v1";

export type ErrorKind =
  | "api"        // Leapmotor answered with an error
  | "session"    // the saved sign-in no longer works; signing in again should fix it
  | "login"      // the username or password was refused
  | "pin"        // the PIN check failed, so nothing was sent to the car
  | "network";

export class LeapmotorError extends Error {
  kind: ErrorKind;
  constructor(kind: ErrorKind, message: string) { super(message); this.kind = kind; }
}

export interface Vehicle { vin: string; carType: string; nickname: string | null }

/** Everything needed to keep using a sign-in after the Worker restarts. */
export interface Session {
  userId: string; token: string; refreshToken: string; deviceId: string;
  ikm: string; salt: string; info: string;
  cert: string; key: string; certSynced: boolean;
}

export interface Connection {
  appCertPem: string; appKeyPem: string; baseUrl: string; pins: string[];
}

interface Call { path: string; label: string; body?: string; fields?: Record<string, string>; json?: Json; useAppCert?: boolean }

const pemBlocks = (pem: string) =>
  [...pem.matchAll(/-----BEGIN CERTIFICATE-----([\s\S]+?)-----END CERTIFICATE-----/g)].map((m) => fromB64(m[1].replace(/\s/g, "")));

const importKey = (pkcs8: Uint8Array<ArrayBuffer>) =>
  crypto.subtle.importKey("pkcs8", pkcs8, { name: "RSA-PSS", hash: "SHA-256" }, false, ["sign"]);

const bytes = (binary: string) => Uint8Array.from(binary, (c) => c.charCodeAt(0));

/** Opens the PKCS#12 certificate that login returns. */
export function openAccountCert(base64: string, password: string): { cert: string; key: string } {
  const p12 = forge.pkcs12.pkcs12FromAsn1(forge.asn1.fromDer(forge.util.decode64(base64)), password);
  const { pkcs8ShroudedKeyBag, keyBag, certBag } = forge.pki.oids;
  const keyEntry = p12.getBags({ bagType: pkcs8ShroudedKeyBag })[pkcs8ShroudedKeyBag]?.[0] ?? p12.getBags({ bagType: keyBag })[keyBag]?.[0];
  const key = keyEntry?.key;
  const certs = (p12.getBags({ bagType: certBag })[certBag] ?? []).flatMap((b) => b.cert ? [b.cert] : []);
  // The bundle may carry its issuers too; ours is the one that matches the key.
  const cert = certs.find((c) => key && (c.publicKey as forge.pki.rsa.PublicKey).n.equals((key as forge.pki.rsa.PrivateKey).n));
  if (!key || !cert) throw new Error("no matching certificate and key inside");
  const der = (a: forge.asn1.Asn1) => toB64(bytes(forge.asn1.toDer(a).getBytes()));
  return { cert: der(forge.pki.certificateToAsn1(cert)), key: der(forge.pki.wrapRsaPrivateKey(forge.pki.privateKeyToAsn1(key))) };
}

export class LeapmotorClient {
  session: Session | null;
  private creds: Connection;
  private save: (s: Session | null) => Promise<void>;

  constructor(creds: Connection, session: Session | null, save: (s: Session | null) => Promise<void>) {
    this.creds = creds; this.session = session; this.save = save;
  }

  // --- Requests ---

  private async send(path: string, headers: Record<string, string>, body: string, cert: ClientCert) {
    const url = new URL(this.creds.baseUrl);
    const payload = new TextEncoder().encode(body);
    const head = Object.entries({
      Host: url.host, "User-Agent": "c10-worker", Accept: "*/*", Connection: "close", ...headers, "Content-Length": String(payload.length),
    }).map(([k, v]) => {
      if (/[\r\n]/.test(v)) throw new LeapmotorError("api", `Unsafe value for the ${k} header.`);
      return `${k}: ${v}\r\n`;
    }).join("");
    const request = new Uint8Array([...new TextEncoder().encode(`POST ${path} HTTP/1.1\r\n${head}\r\n`), ...payload]);
    try {
      return await tlsRequest({ host: url.hostname, port: Number(url.port) || 443, request, client: cert, pins: this.creds.pins });
    } catch (e) {
      const rejected = (e as { rejected?: boolean }).rejected === true;
      throw new LeapmotorError(rejected ? "session" : "network", `Couldn't reach Leapmotor: ${(e as Error).message}`);
    }
  }

  private async appCert(): Promise<ClientCert> {
    const key = createPrivateKey(this.creds.appKeyPem).export({ type: "pkcs8", format: "der" });
    return { chain: pemBlocks(this.creds.appCertPem), key: await importKey(new Uint8Array(key)) };
  }

  private async call({ path, label, body, fields = {}, json, useAppCert }: Call): Promise<any> {
    const s = this.session;
    if (!s) throw new LeapmotorError("session", "Not signed in to Leapmotor.");
    const headers = signedHeaders(signKey(s.ikm, s.salt, s.info), s.deviceId, fields);
    Object.assign(headers, { userId: s.userId, token: s.token });
    if (json) headers["Content-Type"] = "application/json";
    const cert = useAppCert ? await this.appCert() : { chain: [fromB64(s.cert)], key: await importKey(fromB64(s.key)) };
    const reply = await this.send(path, headers, json ? JSON.stringify(json) : body ?? form(fields), cert);
    return this.parse(reply, label);
  }

  private parse(reply: { status: number; body: string }, label: string): any {
    let data: Json;
    try { data = parseJson(reply.body); } catch {
      throw new LeapmotorError("api", `Leapmotor ${label} returned an unreadable reply (HTTP ${reply.status}).`);
    }
    if (reply.status === 200 && (data.code ?? data.result) === 0) return data.data;
    const text = `Leapmotor ${label} failed: ${String(data.message ?? `HTTP ${reply.status}`).slice(0, 200)}`;
    if (label === "login") throw new LeapmotorError("login", text);
    if (reply.status === 401 || /token/i.test(text)) throw new LeapmotorError("session", text);
    if (reply.status >= 500) throw new LeapmotorError("network", text);
    if (reply.status === 404) throw new NotFound("api", text);
    throw new LeapmotorError("api", text);
  }

  // --- Sign-in ---

  /** Uses the password once and doesn't keep it. */
  async login(username: string, password: string, deviceId: string): Promise<void> {
    let data: Json;
    try {
      const body = form({ isRecoverAcct: "0", password, policyId: POLICY_ID, loginMethod: "1", email: username });
      data = this.parse(await this.send(`${ACCOUNT}/login`, loginHeaders(deviceId, username, password), body, await this.appCert()), "login") ?? {};
    } catch (e) {
      // With no session yet, being turned away here isn't something signing in again can fix.
      if (e instanceof LeapmotorError && e.kind === "session") throw new LeapmotorError("network", e.message);
      throw e;
    }
    if (!data.token || !data.base64Cert) throw new LeapmotorError("login", "Leapmotor login reply was missing its token or certificate.");
    let account;
    try {
      account = openAccountCert(String(data.base64Cert), accountCertPassword(String(data.id), String(data.uid)));
    } catch (e) {
      throw new LeapmotorError("login", `Couldn't open the Leapmotor account certificate: ${(e as Error).message}`);
    }
    const token = String(data.token);
    this.session = {
      userId: String(data.id), token, refreshToken: String(data.refreshToken ?? ""), deviceId: deviceIdFromToken(token, deviceId),
      ikm: String(data.signIkm), salt: String(data.signSalt), info: String(data.signInfo), ...account, certSynced: false,
    };
    await this.save(this.session);
  }

  private async refresh(): Promise<void> {
    const s = this.session;
    if (!s?.refreshToken) throw new LeapmotorError("session", "No refresh token.");
    const data = await this.call({ path: `${ACCOUNT}/token/refresh`, label: "token refresh", fields: { refreshToken: s.refreshToken } });
    if (!data?.token) throw new LeapmotorError("session", "Leapmotor didn't return a new token.");
    this.session = { ...s, token: String(data.token), refreshToken: String(data.refreshToken ?? "") };
    await this.save(this.session);
  }

  /** Runs a read, renewing the sign-in once if it has lapsed. Never wrap a command in this: it could run twice. */
  private async read<T>(fn: () => Promise<T>): Promise<T> {
    try { return await fn(); } catch (e) {
      if (!(e instanceof LeapmotorError) || e.kind !== "session") throw e;
      try { await this.refresh(); } catch (e) {
        if (e instanceof LeapmotorError && e.kind === "network") throw e;
        throw new LeapmotorError("session", "Your Leapmotor sign-in has ended. Sign in again.");
      }
      return await fn();
    }
  }

  // --- Reads ---

  vehicles(): Promise<Vehicle[]> {
    return this.read(async () => {
      const data = await this.call({ path: `${VEHICLE}/list`, label: "vehicle list" }) ?? {};
      return [...data.bindcars ?? [], ...data.sharedcars ?? []].filter((v: Json) => v.vin).map((v: Json) => ({
        vin: String(v.vin), carType: String(v.carType ?? ""), nickname: v.vinNickname || null,
      }));
    });
  }

  status(vehicle: Vehicle): Promise<Json> {
    const type = vehicle.carType.trim().toLowerCase() || "c10";
    const path = ["b10", "b11", "b05"].includes(type) ? "c10" : type;
    const get = (segment: string) => this.call({ path: `${VEHICLE}/status/get/${encodeURIComponent(segment)}`, label: "vehicle status", fields: { vin: vehicle.vin } });
    return this.read(async () => {
      try { return await get(path) ?? {}; } catch (e) {
        // Several models share the C10's endpoint and answer 404 on their own.
        if (e instanceof NotFound && path !== "c10") return await get("c10") ?? {};
        throw e;
      }
    });
  }

  dailyMileage(vehicle: Vehicle, start: number, end: number): Promise<Json[]> {
    return this.read(async () => (await this.call({
      path: "/carownerservice/oversea/drivingRecord/v1/mileage/energy/detail", label: "mileage history",
      fields: { endtime: String(end), begintime: String(start), vin: vehicle.vin },
    }))?.detail ?? []);
  }

  chargeHistory(vehicle: Vehicle, startDay: string, endDay: string, timeZone: string): Promise<Json[]> {
    const json = { vin: vehicle.vin, timeZone, startTime: startDay, endTime: endDay, pageNum: 1, pageSize: 50 };
    const fields = Object.fromEntries(Object.entries(json).map(([k, v]) => [k, String(v)]));
    return this.read(async () => (await this.call({
      path: "/carownerservice/charge/daily/detail/page", label: "charging history", fields, json,
    }))?.list ?? []);
  }

  private chargeSchedule(vin: string): Promise<Json> {
    return this.read(async () => {
      try {
        const data = await this.call({ path: `${VEHICLE}/app/remote/ctl/getAppointment`, label: "charge schedule", fields: { vin, cmdId: "190" } });
        return (typeof data === "string" ? JSON.parse(data || "{}") : data) ?? {};
      } catch (e) {
        if (/permission/i.test((e as Error).message)) return {};
        // Anything else must stop here: guessing would overwrite the owner's schedule.
        throw e;
      }
    });
  }

  // --- Commands ---

  /** Changes only the limit, keeping whatever charging schedule is already set. */
  async setChargeLimit(vin: string, percent: number, pin: string): Promise<void> {
    const s = await this.chargeSchedule(vin);
    await this.command(vin, "190", {
      chargeEnable: s.chargeEnable ?? 0, chargesoc: percent, circulation: s.circulation ?? 0,
      cycles: s.cycles || "1,2,3,4,5,6,7", endtime: s.endtime || "08:00", recharge: s.recharge ?? 0, starttime: s.starttime || "00:00",
    }, pin);
  }

  /** Checks the PIN, sends one command and waits for the car to confirm it. */
  async command(vin: string, cmdId: string, content: Json, pin: string): Promise<void> {
    // Also proves the sign-in is current, because nothing below is retried.
    if (!(await this.vehicles()).some((v) => v.vin === vin)) throw new LeapmotorError("api", "That car is no longer on this account.");
    const operatePassword = await encryptPin(pin, this.session!.token);
    if (!this.session!.certSynced) {
      await this.call({ path: `${VEHICLE}/cert/sync`, label: "certificate sync", useAppCert: true });
      this.session!.certSynced = true;
      await this.save(this.session);
    }
    try {
      await this.call({ path: `${VEHICLE}/operPwd/verify`, label: "PIN check", fields: { operatePassword, vin } });
    } catch (e) {
      throw new LeapmotorError("pin", `${(e as Error).message}. Nothing was sent to the car.`);
    }
    const sent = await this.call({
      path: `${VEHICLE}/app/remote/ctl`, label: "command", fields: { cmdContent: JSON.stringify(content), vin, cmdId, operatePassword },
    });
    if (!sent?.remoteCtlId) return;
    const deadline = Date.now() + Math.min(Math.max(Number(sent.queryRemoteCtlResultTimeout) || 30000, 1000), 60000);
    const pause = Math.max(Number(sent.queryInterval) || 2000, 250);
    while (true) {
      const result = await this.call({ path: `${VEHICLE}/app/remote/ctl/result/query`, label: "command result", fields: { remoteCtlId: String(sent.remoteCtlId) } });
      if (result === 1) return;
      if (Date.now() + pause >= deadline) break;
      await new Promise((resolve) => setTimeout(resolve, pause));
    }
    throw new LeapmotorError("api", "The command was sent, but the car didn't confirm it in time. Check the car before trying again.");
  }
}

class NotFound extends LeapmotorError {}
