// Runs the real Worker locally against a fake Leapmotor server, and against the original Python server.
import assert from "node:assert/strict";
import { type ChildProcess, spawn } from "node:child_process";
import { existsSync, mkdtempSync, readdirSync, readFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, test } from "node:test";
import { fileURLToPath } from "node:url";
import { EMAIL, PASSWORD, PIN, startFake, VIN } from "./fake-leapmotor.ts";

const KEY = "test-key-that-is-long-enough", root = fileURLToPath(new URL("..", import.meta.url));
const SESSION_KEY = "made-up-session-key-for-tests-only-0123456789";
const running: ChildProcess[] = [];
type Call = (method: string, path: string, body?: unknown, key?: string | null) => Promise<{ status: number; json: any }>;
interface Running { call: Call; token: string; stop(): Promise<void>; log(): string }

const freePort = () => new Promise<number>((done) => { const s = createServer().listen(0, "127.0.0.1", () => { const { port } = s.address() as any; s.close(() => done(port)); }); });
const tempDir = () => mkdtempSync(join(tmpdir(), "c10-state-"));

async function launch(command: string, args: string[], cwd: string, port: number, env: Record<string, string>): Promise<Running> {
  const child = spawn(command, args, { cwd, env: { PATH: process.env.PATH!, HOME: process.env.HOME!, ...env }, stdio: ["ignore", "pipe", "pipe"], detached: true });
  running.push(child);
  let log = "";
  child.stdout!.on("data", (d) => log += d);
  child.stderr!.on("data", (d) => log += d);
  const run: Running = { token: KEY, log: () => log, stop: () => stop(child), call: async (method, path, body, key = run.token) => {
    // Commands carry the PIN, as they do from the app.
    if (method === "POST" && path.includes("/commands/") && typeof body !== "string") body = { pin: PIN, ...body as object };
    const r = await fetch(`http://127.0.0.1:${port}${path}`, { method, headers: key ? { Authorization: `Bearer ${key}` } : {}, body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body) });
    return { status: r.status, json: await r.json().catch(() => null) };
  } };
  for (let i = 0; i < 150; i++) {
    if (child.exitCode !== null) break;
    try { await run.call("GET", "/nothing"); return run; } catch { await new Promise((r) => setTimeout(r, 200)); }
  }
  throw new Error(`didn't start:\n${log}`);
}
async function stop(child: ChildProcess) {
  if (child.exitCode !== null || child.signalCode !== null) return;
  const gone = new Promise((r) => child.once("exit", r));
  process.kill(-child.pid!, "SIGTERM");
  await gone;
}

const worker = async (vars: Record<string, string>, state = tempDir()) => {
  const port = await freePort(), inspector = await freePort();
  return launch("pnpm", ["exec", "wrangler", "dev", "--port", String(port), "--inspector-port", String(inspector), "--persist-to", state], root, port,
    { CLOUDFLARE_INCLUDE_PROCESS_ENV: "true", WRANGLER_HIDE_BANNER: "true", WRANGLER_SEND_METRICS: "false", CI: "1", C10_POLL: "0", C10_SESSION_KEY: SESSION_KEY, ...vars });
};

type Fake = Awaited<ReturnType<typeof startFake>>;
let fake: Fake, pollFake: Fake, poller: Running, live: Running, demo: Running, liveVars: Record<string, string>;
const liveState = tempDir();
const login = (w: Running, password = PASSWORD) => w.call("POST", "/api/v1/login", { username: EMAIL, password, device: "Test phone" }, null);
async function signIn(w: Running): Promise<Running> {
  const r = await login(w);
  assert.equal(r.status, 200, JSON.stringify(r.json) + w.log());
  w.token = r.json.token;
  return w;
}
const sent = (from: number) => fake.state.requests.slice(from).map((r) => r.path.split("/").slice(-2).join("/"));

before(async () => {
  [fake, pollFake] = await Promise.all([startFake(), startFake()]);
  const varsFor = (fake: Fake) => ({
    LEAPMOTOR_VIN: VIN, LEAPMOTOR_BASE_URL: fake.url,
    LEAPMOTOR_SERVER_PINS: fake.pin, LEAPMOTOR_APP_CERT_PEM: fake.appCert, LEAPMOTOR_APP_KEY_PEM: fake.appKey,
  });
  liveVars = varsFor(fake);
  [live, demo, poller] = await Promise.all([worker(liveVars, liveState), worker({ C10_DEMO: "1" }), worker({ ...varsFor(pollFake), C10_POLL: "1" })]);
  await Promise.all([signIn(demo), signIn(poller)]); // signing in starts the polling
});
after(async () => { await Promise.all(running.map(stop)); fake?.stop(); pollFake?.stop(); });

test("every route needs a sign-in", async () => {
  for (const path of ["health", "status", "trips", "charges", "audit", "ruc"]) assert.equal((await live.call("GET", `/api/v1/${path}`, undefined, null)).status, 401, path);
  const forged = `c10_${"A".repeat(43)}`;
  for (const path of ["health", "status", "audit"]) assert.equal((await live.call("GET", `/api/v1/${path}`, undefined, forged)).status, 401, path);
  assert.equal((await live.call("POST", "/api/v1/commands/unlock", {}, forged)).status, 401);
  for (const path of ["refresh", "commands/lock", "commands/unlock", "commands/boot", "ruc/config"]) assert.equal((await live.call("POST", `/api/v1/${path}`, {}, "wrong-key")).status, 401, path);
  assert.equal(fake.state.requests.length, 0);
});

test("signs in, reads the car and history", async () => {
  await signIn(live);
  assert.match(live.token, /^c10_[\w-]{43}$/);
  const s = await live.call("POST", "/api/v1/refresh");
  assert.equal(s.status, 200, JSON.stringify(s.json) + live.log());
  assert.equal(s.json.vehicle.nickname, "Test C10");
  assert.equal(s.json.vehicle.vin_masked, "LFZT*********1234");
  assert.equal(s.json.battery.charge_limit_percent, 85);
  assert.equal(s.json.location.lat, -41.28);
  const c = await live.call("GET", "/api/v1/charges");
  assert.equal(c.json.charges[0].started_at_utc, new Date(1796000000000).toISOString().replace(".000", ""));
  assert.equal(c.json.charges[0].cost_nzd, 30.38);
  assert.equal((await live.call("GET", "/api/v1/trips")).json.daily_cloud[0].mileage_km, 31.5);
  assert.equal(fake.state.logins, 1);
  assert.deepEqual(fake.state.problems, []);
});

test("commands: right message, PIN checked, confirmed by the car", async () => {
  const expected: [string, unknown, string, string][] = [
    ["lock", undefined, "110", '{"value":"lock"}'], ["unlock", undefined, "110", '{"value":"unlock"}'],
    ["boot", { action: "open" }, "130", '{"value":"true"}'], ["boot", { action: "close" }, "130", '{"value":"false"}'],
    ["charge", { action: "start" }, "193", '{"value":"start"}'], ["charge", { action: "stop" }, "193", '{"value":"stop"}'], ["charge", { action: "unlock_plug" }, "192", '{"operation":"unlock"}'],
    ["climate", { active: false }, "170", '{"operate":"off"}'],
    ["climate/quick", { mode: "cool" }, "170", '{"circle":"in","mode":"cold","operate":"manual","position":"all","temperature":"21","windlevel":"7","wshld":"0"}'],
    ["climate/quick", {}, "170", '{"circle":"in","mode":"cold","operate":"manual","position":"all","temperature":"21","windlevel":"7","wshld":"0"}'],
    ["climate/quick", { target_temp_c: 30 }, "170", '{"circle":"in","mode":"hot","operate":"manual","position":"all","temperature":"30","windlevel":"7","wshld":"0"}'],
    ["charge-limit", { percent: 100 }, "190", '{"chargeEnable":1,"chargesoc":100,"circulation":0,"cycles":"1,2,3,4,5,6,7","endtime":"08:00","recharge":0,"starttime":"23:30"}'],
  ];
  for (const [path, body, id, content] of expected) {
    const from = fake.state.requests.length, r = await live.call("POST", `/api/v1/commands/${path}`, body);
    assert.equal(r.status, 200, `${path} ${JSON.stringify(r.json)}`);
    const ctl = fake.state.requests.slice(from).filter((q) => q.path.endsWith("remote/ctl"));
    assert.equal(ctl.length, 1, `${path} must be sent exactly once`);
    assert.deepEqual([ctl[0].fields.cmdId, ctl[0].fields.cmdContent], [id, content]);
    assert.ok(sent(from).indexOf("operPwd/verify") < sent(from).indexOf("remote/ctl"));
  }
  assert.equal(fake.state.logins, 1);
  assert.deepEqual(fake.state.problems, []);
});

test("an expired sign-in renews itself, and asks for a new one when it can't", async () => {
  const unlock = () => live.call("POST", "/api/v1/commands/unlock");
  fake.state.expireNext = true;
  let from = fake.state.requests.length;
  assert.equal((await unlock()).status, 200);
  assert.ok(sent(from).includes("token/refresh"));
  assert.equal(sent(from).filter((p) => p === "remote/ctl").length, 1);
  fake.state.expireNext = fake.state.refuseRefresh = true;
  from = fake.state.requests.length;
  const ended = await unlock();
  assert.equal(ended.status, 401);
  assert.match(ended.json.detail, /Sign in again/);
  assert.ok(!sent(from).includes("remote/ctl"));
  fake.state.refuseRefresh = false;
  await signIn(live);
  assert.equal((await unlock()).status, 200);
  assert.equal(fake.state.logins, 2);
});

test("the PIN is needed for every command, and is never stored or tried twice", async () => {
  let from = fake.state.requests.length;
  for (const [path, body] of [["lock", {}], ["unlock", {}], ["boot", { action: "open" }], ["charge", { action: "stop" }], ["charge-limit", { percent: 80 }], ["climate", { active: true }], ["climate/quick", { mode: "cool" }]] as const) {
    assert.equal((await live.call("POST", `/api/v1/commands/${path}`, { ...body, pin: null })).status, 400, path);
  }
  assert.equal(fake.state.requests.length, from, "nothing may be sent without a PIN");
  const wrong = await live.call("POST", "/api/v1/commands/unlock", { pin: "9999" });
  assert.equal(wrong.status, 502);
  assert.match(wrong.json.detail, /Nothing was sent to the car/);
  assert.equal(sent(from).filter((p) => p === "operPwd/verify").length, 1);
  assert.ok(!sent(from).includes("remote/ctl"));
});

test("an unconfirmed command is reported and never resent", async () => {
  fake.state.confirms = false;
  const from = fake.state.requests.length, r = await live.call("POST", "/api/v1/commands/lock");
  fake.state.confirms = true;
  assert.equal(r.status, 502);
  assert.match(r.json.detail, /didn't confirm/);
  assert.equal(sent(from).filter((p) => p === "remote/ctl").length, 1);
});

test("a command that worked isn't reported as failed when the next read fails", async () => {
  fake.state.failStatus = true;
  const r = await live.call("POST", "/api/v1/commands/lock");
  fake.state.failStatus = false;
  assert.equal(r.status, 200);
  assert.match(r.json.warning, /command worked/);
});

test("the sign-in survives a restart, and is stored encrypted", async () => {
  await live.stop();
  const files = (readdirSync(liveState, { recursive: true, withFileTypes: true })).filter((f) => f.isFile() && f.parentPath.includes("C10Car") && !f.name.endsWith("-shm")).map((f) => readFileSync(join(f.parentPath, f.name), "latin1")).join("");
  assert.ok(files.includes("leapmotor_session"));
  for (const secret of [fake.state.token, live.token, "REFRESH", "IKM", PASSWORD, EMAIL, `"${PIN}"`, SESSION_KEY, '"key"', VIN + '","carType']) assert.ok(!files.includes(secret), `found ${secret} in storage`);
  const { token } = live;
  live = await worker(liveVars, liveState);
  live.token = token;
  const logins = fake.state.logins;
  assert.equal((await live.call("POST", "/api/v1/commands/lock")).status, 200);
  assert.equal(fake.state.logins, logins);
  assert.ok((await live.call("GET", "/api/v1/audit")).json.length > 10);
});

test("refuses bad logins, other people's cars, strangers' servers and missing settings", async () => {
  const [strict, other, stranger, bare, weak] = await Promise.all([
    worker(liveVars), worker({ ...liveVars, LEAPMOTOR_VIN: "SOMEONEELSESCAR01" }), worker({ ...liveVars, LEAPMOTOR_SERVER_PINS: fake.otherPin }),
    worker({ C10_SESSION_KEY: "" }), worker({ ...liveVars, C10_SESSION_KEY: "short" }),
  ]);
  const from = fake.state.requests.length, refused = await login(strict, "not-it");
  assert.equal(refused.status, 403);
  assert.match(refused.json.detail, /login failed: wrong password/);
  assert.equal(fake.state.requests.length, from + 1, "a wrong password must not be tried twice");
  for (let i = 0; i < 4; i++) await login(strict, "not-it");
  const tries = fake.state.requests.length;
  assert.equal((await login(strict)).status, 429, "guessing is limited");
  assert.equal(fake.state.requests.length, tries);
  const notMine = await login(other);
  assert.equal(notMine.status, 403);
  assert.equal(notMine.json.token, undefined);
  const before = fake.state.requests.length;
  assert.match((await login(stranger)).json.detail, /isn't one we trust/);
  assert.equal(fake.state.requests.length, before, "nothing may be sent to an untrusted server");
  assert.match((await login(bare)).json.detail, /C10_SESSION_KEY/);
  assert.equal((await login(weak)).status, 503);
  assert.equal((await bare.call("POST", "/api/v1/login", { username: EMAIL }, null)).status, 422);
  await Promise.all([strict, other, stranger, bare, weak].map((w) => w.stop()));
});

test("signing out ends that phone only, and the last one forgets Leapmotor", async () => {
  const w = await signIn(await worker(liveVars)), first = w.token;
  await signIn(w);
  assert.equal((await w.call("POST", "/api/v1/logout", undefined, first)).status, 200);
  assert.equal((await w.call("GET", "/api/v1/health", undefined, first)).status, 401);
  assert.equal((await w.call("GET", "/api/v1/status")).status, 200);
  await w.call("POST", "/api/v1/logout");
  assert.equal((await w.call("GET", "/api/v1/status")).status, 401);
  await w.stop();
});

test("polls on its own", async () => {
  const polls = () => pollFake.state.requests.filter((r) => r.path.endsWith("get/c10")).length;
  for (let i = 0; i < 50 && !polls(); i++) await new Promise((r) => setTimeout(r, 500));
  await new Promise((r) => setTimeout(r, 500));
  assert.equal(polls(), 1);
  assert.equal((await poller.call("GET", "/api/v1/health")).json.counts.snapshots, 1);
});

test("demo mode and input checks", async () => {
  const post = (path: string, body?: unknown) => demo.call("POST", `/api/v1/${path}`, body);
  const s = await demo.call("GET", "/api/v1/status");
  assert.equal(s.json.battery.precise_soc, 78.4);
  assert.equal(s.json.ruc.remaining_km, 388);
  assert.equal((await post("commands/climate/quick", {})).json.action, "quick_heat:21");
  assert.equal((await post("commands/climate/quick", {})).status, 409);
  assert.equal((await post("commands/charge", { action: "stop" })).json.status.battery.charger_state, "plugged");
  for (const [path, body] of [["commands/charge-limit", { percent: 10 }], ["commands/charge-limit", { percent: "90" }], ["commands/boot", { action: "explode" }], ["commands/boot", "nope"], ["commands/climate", {}], ["ruc/import-receipt", { text: "no distance" }], ["ruc/purchases", { units_1000km: 0 }]] as const) {
    assert.equal((await post(path, body)).status, 422, path);
  }
  assert.equal((await demo.call("GET", "/api/v1/trips?limit=0")).status, 422);
  assert.equal((await demo.call("GET", "/api/v1/constructor")).status, 404);
  assert.equal((await demo.call("GET", "/api/v1/commands/lock")).status, 405);
  const bought = await post("ruc/purchases", { units_1000km: 5, licence_number: "NZTA-123" });
  assert.equal(bought.json.summary.licensed_to_km, 10200);
  assert.equal(bought.json.purchases[0].total_nzd, 392.44);
  assert.equal((await post("ruc/config", { plate: "newev1", licensed_to_km: 4900 })).json.summary.alert_level, "critical");
  const imported = await post("ruc/import-receipt", { text: "Plate: MYC10\nStart distance: 4,900 km\nEnd distance: 14,900 km\nLicence number: RUC99881" });
  assert.equal(imported.json.summary.plate, "MYC10");
  assert.equal(imported.json.summary.licensed_to_km, 14900);
});

const python = join(root, "../server/.venv/bin/c10-server");
test("matches the Python server through a drive and a charge", { skip: !existsSync(python) && "the Python server isn't set up" }, async () => {
  const port = await freePort(), dir = tempDir();
  const env = { ...liveVars, LEAPMOTOR_USERNAME: EMAIL, LEAPMOTOR_PASSWORD: PASSWORD, LEAPMOTOR_PIN: PIN, C10_API_TOKEN: KEY, LEAPMOTOR_CERT_PATH: fake.file("app.pem"), LEAPMOTOR_KEY_PATH: fake.file("app.key"), C10_DB_PATH: join(dir, "t.db") };
  const [py, ts] = await Promise.all([launch(python, ["--port", String(port), "--no-poll"], dir, port, env), worker(liveVars)]);
  const steps: Record<string, number>[] = [{}, { "1258": 1, "1319": 45 }, { "1318": 5222, "100003": 61.1, "3": -41.3 }, { "1258": 0, "1319": 0, "1318": 5224, "100003": 60.4 },
    { "1149": 1, "47": 1, "1178": -28.4 }, { "100003": 70.2, "1178": -29 }, { "1149": 2, "100003": 80 }, { "1149": 0, "47": 0 }, { "1318": 5231, "100003": 78 }];
  const base = Date.now() - 1_200_000, savedSignal = { ...fake.state.signal }, savedCollected = fake.state.collected;
  // The two sign in with different tokens, so each gets its own token back before its turn.
  await signIn(ts);
  const tokens = new Map<Running, string>([[ts, fake.state.token]]);
  const turn = async (r: Running, path: string, method = "POST") => {
    if (tokens.has(r)) fake.state.token = tokens.get(r)!;
    const reply = await r.call(method, path);
    tokens.set(r, fake.state.token);
    assert.equal(reply.status, 200, `${path} ${JSON.stringify(reply.json)} ${r === py ? py.log() : ts.log()}`);
    return reply.json;
  };
  const ignore = new Set(["polled_at_utc", "age_seconds", "latency_ms", "created_at_utc", "created_at_nz", "purchased_at_utc", "purchased_at_nz"]);
  const clean = (x: any): any => Array.isArray(x) ? x.map(clean) : x && typeof x === "object" ? Object.fromEntries(Object.entries(x).filter(([k]) => !ignore.has(k)).sort(([a], [b]) => a < b ? -1 : 1).map(([k, v]) => [k, clean(v)])) : x;
  for (const [i, step] of steps.entries()) {
    Object.assign(fake.state.signal, step);
    fake.state.collected = () => new Date(base + i * 60_000).toISOString().slice(0, 19).replace("T", " ");
    // A lock command reads the car afterwards and, unlike refresh, is never answered from memory.
    for (const r of [py, ts]) await turn(r, "/api/v1/commands/lock");
    assert.deepEqual(clean(await turn(ts, "/api/v1/status", "GET")), clean(await turn(py, "/api/v1/status", "GET")), `status at step ${i}`);
  }
  for (const path of ["trips", "charges", "ruc", "audit"]) {
    const [a, b] = [clean(await turn(ts, `/api/v1/${path}`, "GET")), clean(await turn(py, `/api/v1/${path}`, "GET"))];
    if (path === "audit") {
      // The Python server has no sign-in, so its numbering starts one lower.
      assert.equal(a.pop().action, "sign_in");
      for (const entry of a) entry.id--;
    }
    assert.deepEqual(a, b, path);
    if (path === "trips") assert.equal(a.trips.length, 2);
    if (path === "charges") assert.equal(a.charges.length, 1);
  }
  Object.assign(fake.state.signal, savedSignal);
  fake.state.collected = savedCollected;
  await Promise.all([py.stop(), ts.stop()]);
});
