// Checks this port against results from the original Python code (see make-vectors.py).
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { parseReceipt, rucQuotes, rucSummary } from "../src/ruc.ts";
import { accountCertPassword, deviceIdFromToken, encryptPin, loginHeaders, quote, signedHeaders, signKey } from "../src/signing.ts";
import { buildStatus, collectedAt, guardSign } from "../src/telemetry.ts";
import { dayAt, formatNz, historyTimezones, iso, nzMonthStart, round } from "../src/util.ts";

const v = JSON.parse(readFileSync(new URL("vectors.json", import.meta.url), "utf8"));

test("account certificate password", () => { for (const [id, uid, want] of v.p12) assert.equal(accountCertPassword(id, uid), want); });
test("signing", () => {
  const key = signKey("ikm", "salt", "info");
  assert.equal(Buffer.from(key).toString("hex"), v.sign_key[0][3]);
  for (const [fields, want] of v.signed) assert.equal(signedHeaders(key, "dev", fields, "1234567", "1767000000500").sign, want);
  assert.deepEqual(loginHeaders("dev", "me@example.com", "p&ss", "1234567", "1767000000500"), v.login_headers);
});
test("token, PIN and quoting", async () => {
  for (const [token, fallback, want] of v.device) assert.equal(deviceIdFromToken(token, fallback), want);
  for (const [pin, token, want] of v.pin) assert.equal(await encryptPin(pin, token), want);
  for (const [s, want] of v.quote) assert.equal(quote(s), want);
});
test("rounding", () => { for (const [x, n, want] of v.round) assert.equal(round(x, n) + 0, want + 0, `round(${x}, ${n})`); });
test("NZ time", () => {
  for (const [t, want] of v.nz) assert.equal(formatNz(t * 1000), want);
  assert.equal(iso(nzMonthStart(Date.parse("2026-12-20T00:00:00Z"))), "2026-11-30T11:00:00Z");
  assert.equal(iso(nzMonthStart(Date.parse("2026-07-31T13:00:00Z"))), "2026-07-31T12:00:00Z");
  assert.equal(iso(nzMonthStart(Date.parse("2026-10-20T00:00:00Z"))), "2026-09-30T11:00:00Z");
  assert.deepEqual(historyTimezones(Date.parse("2026-12-20T00:00:00Z")).map((z) => z.label), ["GMT+00:00", "GMT+12:00"]);
  assert.equal(dayAt(Date.parse("2026-12-20T13:00:00Z"), 720), "2026-12-21");
});
test("vehicle status", () => {
  const vehicle = { vin: "LFZTESTVIN0001234", carType: "C10", nickname: null };
  for (const [i, [raw, guard, want]] of v.status.entries()) {
    const { status } = buildStatus(raw, { now: Date.parse("2026-12-20T01:02:03Z"), staleMinutes: 60, canWrite: true, fallbackLimit: 90, vehicle, guard });
    assert.deepEqual(status, want, `case ${i}`);
  }
});
test("signal timestamps are real UTC", () => {
  assert.equal(collectedAt({ signal: { sts: 1796422628000 } }), 1796422628000);
  assert.equal(collectedAt({ signal: { sts: 1796422628 } }), 1796422628000);
});
test("hemisphere only flips after three different reports agree", () => {
  let m: any = { sign: -1, last: -41 };
  const step = (frame: string) => { const r = guardSign(m, { value: 41, signed: true }, frame); m = r.memory; return r.value; };
  assert.deepEqual([step("a"), step("a"), step("b"), step("c")], [-41, -41, -41, 41]);
});
test("road user charges", () => {
  for (const [odo, cfg, daily, want] of v.ruc) assert.deepEqual(rucSummary(odo, cfg, daily), want);
  assert.deepEqual(rucQuotes(76, 12.44), v.quotes);
  for (const [text, want] of v.receipts) {
    const r = parseReceipt(text);
    assert.deepEqual(r && { end_km: r.end, start_km: r.start, licence_number: r.licence, plate: r.plate }, want);
  }
});
