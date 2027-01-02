// A stand-in for Leapmotor's server: same certificates, signing and replies, no real car.
import { execFileSync } from "node:child_process";
import { createDecipheriv, createHash, createHmac, createPublicKey, hkdfSync, X509Certificate } from "node:crypto";
import { mkdtempSync, readFileSync } from "node:fs";
import { createServer } from "node:https";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { TLSSocket } from "node:tls";

export const VIN = "LFZTESTVIN0001234", PIN = "4821", EMAIL = "test@example.com", PASSWORD = "made-up & odd+pass";

const COMMAND_ID = "1998877665544332211";

export async function startFake() {
  const dir = mkdtempSync(join(tmpdir(), "c10-fake-")), file = (n: string) => join(dir, n), read = (n: string) => readFileSync(file(n), "utf8");
  const openssl = (...args: string[]) => execFileSync("openssl", args, { cwd: dir, stdio: "pipe" });
  const [accountId, uid, p12Password] = JSON.parse(readFileSync(new URL("vectors.json", import.meta.url), "utf8")).p12[0];
  for (const name of ["server", "other", "app", "account"]) {
    openssl("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", `${name}.key`, "-out", `${name}.pem`, "-days", "2", "-subj", `/CN=${name}`);
  }
  openssl("pkcs12", "-export", "-inkey", "account.key", "-in", "account.pem", "-out", "account.p12", "-passout", `pass:${p12Password}`);

  const state = {
    requests: [] as { path: string; cert: string; body: string; fields: Record<string, string> }[], problems: [] as string[],
    token: "", logins: 0, expireNext: false, refuseRefresh: false, wrongPassword: false, rejectCert: 0, confirms: true, failStatus: false,
    signal: { "1204": 64, "100003": 64.3, "3260": 270, "1177": 388.4, "1178": -1.2, "1149": 0, "47": 0, "1197": 0, "1319": 0, "1318": 5210, "1010": 0, "1938": 0, "2183": 21, "1349": 24.5, "1298": 1, "1281": 0, "2667": 250, "2653": 247, "2646": 255, "2660": 252, "1258": 0, "2": 174.77, "3": -41.28 } as Record<string, number>,
    collected: () => new Date(Date.now() - 60_000).toISOString().slice(0, 19).replace("T", " "),
  };
  const newToken = () => state.token = `head${state.logins}.${Buffer.from(JSON.stringify({ user_name: "a,b,device77,d" })).toString("base64url")}.${"s".repeat(40)}${state.requests.length}`;
  const signed = Buffer.from(hkdfSync("sha256", "IKM", "SALT", "INFO", 32));
  const day = new Date().toISOString().slice(0, 10), schedule = JSON.stringify({ chargeEnable: 1, starttime: "23:30", chargesoc: 90 });

  const server = createServer({ key: read("server.key"), cert: read("server.pem"), requestCert: true, rejectUnauthorized: false, minVersion: "TLSv1.3" }, async (req, res) => {
    let body = "";
    for await (const chunk of req) body += chunk;
    const path = req.url!.replace("/carownerservice/", ""), h = req.headers as Record<string, string>;
    const json = h["content-type"] === "application/json";
    const fields: Record<string, string> = json ? Object.fromEntries(Object.entries(JSON.parse(body)).map(([k, v]) => [k, String(v)])) : Object.fromEntries(body ? body.split("&").map((p) => p.split("=").map(decodeURIComponent)) : []);
    const cert = String((req.socket as TLSSocket).getPeerCertificate().subject?.CN);
    state.requests.push({ path, cert, body, fields });
    const reply = (data: unknown, code = 0, message = "ok", status = 200) => {
      // Long ids go out as bare numbers, as the real server sends them.
      const text = JSON.stringify({ code, message, data }).replace(/"LONG(\d+)"/g, "$1");
      res.writeHead(status, { "Content-Type": "application/json" });
      // Two writes and no length, so the client has to cope with chunked replies.
      res.write(text.slice(0, 20));
      res.end(text.slice(20));
    };
    const problem = (text: string) => { state.problems.push(`${path}: ${text}`); reply(null, 1, text); };

    if (cert !== (/login$|cert\/sync$/.test(path) ? "app" : "account")) return problem(`wrong certificate ${cert}`);
    if (path.endsWith("/login")) {
      if (state.wrongPassword || fields.password !== PASSWORD || fields.email !== EMAIL) return reply(null, 5, "wrong password");
      state.logins++;
      return reply({ id: `LONG${accountId}`, uid, token: newToken(), refreshToken: "REFRESH", signIkm: "IKM", signSalt: "SALT", signInfo: "INFO", base64Cert: readFileSync(file("account.p12")).toString("base64") });
    }
    if (state.rejectCert > 0) { state.rejectCert--; return req.socket.destroy(); }
    const all: Record<string, string> = { acceptLanguage: h.acceptlanguage, channel: h.channel, deviceId: h.deviceid, deviceType: h.devicetype, nonce: h.nonce, source: h.source, timestamp: h.timestamp, version: h.version, ...fields };
    if (createHmac("sha256", signed).update(Object.keys(all).sort().map((k) => all[k]).join("")).digest("hex") !== h.sign) return problem("bad signature");
    if (h.deviceid !== "device77" || h.userid !== accountId) return problem("wrong device or user");
    if (path.endsWith("token/refresh")) return state.refuseRefresh ? reply(null, 9, "refresh expired") : reply({ token: newToken(), refreshToken: "REFRESH2" });
    if (state.expireNext) { state.expireNext = false; state.token = "gone"; }
    if (h.token !== state.token) return reply(null, 7, "token invalid");
    if (fields.operatePassword) {
      const derive = (s: string) => createHash("md5").update(s).digest("hex").slice(8, 24);
      const aes = createDecipheriv("aes-128-cbc", derive(h.token.slice(0, 32)), derive(h.token.slice(32, 64)));
      if (aes.update(fields.operatePassword, "base64", "utf8") + aes.final("utf8") !== PIN) return reply(null, 8, "wrong PIN");
    }
    if (path.endsWith("vehicle/v1/list")) return reply({ bindcars: [{ vin: "OTHERCAR000000001", carType: "T03" }], sharedcars: [{ vin: VIN, carType: "C10", vinNickname: "Test C10" }] });
    if (path.endsWith("status/get/c10")) return state.failStatus ? reply(null, 3, "busy") : reply({ signal: state.signal, config: { "3": { percent: 85 } }, collectTime: state.collected() });
    if (path.endsWith("mileage/energy/detail")) return reply({ detail: [{ day, currentMileage: "5210", accumulatedMileage: "31.5", accumulatedEnergyConsume: 5 }] });
    if (path.endsWith("daily/detail/page")) return fields.timeZone === "GMT+13:00" ? problem("bad time zone") : reply({ list: [{ chargeGunStartTs: 1796000000000, chargeGunEndTs: 1796003600000, chargeType: 2, chargeInEnergy: "40.5" }] });
    if (path.endsWith("cert/sync") || path.endsWith("operPwd/verify")) return reply(null);
    if (path.endsWith("getAppointment")) return reply(schedule);
    if (path.endsWith("remote/ctl")) return reply({ remoteCtlId: `LONG${COMMAND_ID}`, queryRemoteCtlResultTimeout: 1500, queryInterval: 300 });
    if (path.endsWith("result/query")) return fields.remoteCtlId !== COMMAND_ID ? problem("wrong command id") : reply(state.confirms && state.requests.filter((r) => r.path.endsWith("result/query")).length % 2 === 0 ? 1 : 0);
    return problem("unknown path");
  });
  await new Promise<void>((done) => server.listen(0, "localhost", done));
  const pin = (name: string) => createHash("sha256").update(createPublicKey(new X509Certificate(read(`${name}.pem`)).publicKey.export({ type: "spki", format: "pem" })).export({ type: "spki", format: "der" })).digest("base64");
  return {
    state, file, pin: pin("server"), otherPin: pin("other"), appCert: read("app.pem"), appKey: read("app.key"),
    url: `https://localhost:${(server.address() as AddressInfo).port}`, stop: () => { server.closeAllConnections(); server.close(); },
  };
}
