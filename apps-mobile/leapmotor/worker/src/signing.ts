// Leapmotor's request signing and key derivation, ported from leapmotor-api.
// MD5, SM4 and the fixed keys are what their protocol requires, not a choice.
import { createHash, createHmac, hkdfSync } from "node:crypto";
import { cat, fromB64, toB64, utf8 } from "./util.ts";

const FIXED = { acceptLanguage: "en-GB", channel: "1", deviceType: "1", source: "leapmotor", version: "1.12.3" };
export const POLICY_ID = "20260204";

const md5 = (s: string) => createHash("md5").update(s).digest("hex");
/** Percent-encode everything Python's quote(safe="") does. */
export const quote = (s: string) =>
  encodeURIComponent(s).replace(/[!'()*]/g, (c) => "%" + c.charCodeAt(0).toString(16).toUpperCase());
export const form = (fields: Record<string, string>) => Object.entries(fields).map(([k, v]) => `${k}=${quote(v)}`).join("&");

const newNonce = () => String(100000 + crypto.getRandomValues(new Uint32Array(1))[0] % 9900000);

function headers(deviceId: string, nonce: string, timestamp: string, sign: string): Record<string, string> {
  return { ...FIXED, nonce, deviceId, timestamp, sign, "X-P12_ENC_ALG": "1", "Content-Type": "application/x-www-form-urlencoded" };
}

export function loginHeaders(deviceId: string, username: string, password: string, nonce = newNonce(), timestamp = String(Date.now())) {
  const input = [FIXED.acceptLanguage, FIXED.deviceType, deviceId, "1", username, "0", "1", nonce, password, POLICY_ID, FIXED.source, timestamp, FIXED.version];
  return headers(deviceId, nonce, timestamp, createHash("sha256").update(input.join("")).digest("hex"));
}

/** HMAC over every signed field's value, ordered by field name. */
export function signedHeaders(key: Uint8Array, deviceId: string, fields: Record<string, string> = {}, nonce = newNonce(), timestamp = String(Date.now())) {
  const all: Record<string, string> = { ...FIXED, deviceId, nonce, timestamp, ...fields };
  const input = Object.keys(all).sort().map((k) => all[k]).join("");
  return headers(deviceId, nonce, timestamp, createHmac("sha256", key).update(input).digest("hex"));
}

export const signKey = (ikm: string, salt: string, info: string) => new Uint8Array(hkdfSync("sha256", ikm, salt, info, 32));

export function deviceIdFromToken(token: string, fallback: string): string {
  try {
    const payload = JSON.parse(new TextDecoder().decode(fromB64(token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/"))));
    const parts = String(payload.user_name ?? "").split(",");
    if (parts.length >= 4 && parts[2]) return parts[2];
  } catch { /* not a JWT we understand */ }
  return fallback;
}

/** Encrypts the vehicle PIN with a key and IV derived from the session token. */
export async function encryptPin(pin: string, token: string): Promise<string> {
  const derive = (s: string) => utf8(md5(s).slice(8, 24));
  const [key, iv] = token.length >= 64
    ? [derive(token.slice(0, 32)), derive(token.slice(32, 64))]
    : [utf8("f1cf0c025baec0e2"), utf8("6b6a1fe94e133fd7")];
  const aes = await crypto.subtle.importKey("raw", key, "AES-CBC", false, ["encrypt"]);
  return toB64(new Uint8Array(await crypto.subtle.encrypt({ name: "AES-CBC", iv }, aes, utf8(pin))));
}

/** Password for the account certificate that comes back from login. */
export function accountCertPassword(accountId: string, uid: string): string {
  const everyOther = (s: string, from: number) => [...s].filter((_, i) => i % 2 === from).join("");
  const cn = md5(accountId);
  const digest = createHash("sha256").update(cn + everyOther(cn, 0) + everyOther(uid, 1)).digest();
  // 32-byte digest plus a full PKCS#7 padding block, but only the first 12 bytes are used.
  return toB64(sm4(new Uint8Array(digest).slice(0, 16)).slice(0, 12)).slice(0, 15);
}

const hexBytes = (s: string) => Uint8Array.from(s.match(/../g)!, (h) => parseInt(h, 16));
const SBOX = hexBytes(
  "d690e9fecce13db716b614c228fb2c052b679a762abe04c3aa441326498606999c4250f491ef987a33540b43edcfac62" +
  "e4b31ca9c908e89580df94fa758f3fa64707a7fcf37317ba83593c19e6854fa8686b81b27164da8bf8eb0f4b70569d35" +
  "1e240e5e6358d1a225227c3b01217887d40046579fd327524c3602e7a0c4c89eeabf8ad240c738b5a3f7f2cef96115a1" +
  "e0ae5da49b341a55ad933230f58cb1e31df6e22e8266ca60c02923ab0d534e6fd5db3745defd8e2f03ff6a726d6c5b51" +
  "8d1baf92bbddbc7f11d95c411f105ad80ac13188a5cd7bbd2d74d012b8e5b4b08969974a0c96777e65b9f109c56ec684" +
  "18f07dec3adc4d2079ee5f3ed7cb3948");
const ROUND_KEYS = [
  0x818fa553, 0xeba3318d, 0x5fc3c93a, 0xbd1dadd9, 0xbb61cab9, 0x000fd7ea, 0xdc6e0166, 0xda937279,
  0x607ee786, 0xb548754c, 0x107330e4, 0xea17c186, 0x0f56f74b, 0xb21e443c, 0xe1210fe2, 0x009995c8,
  0xe7529a48, 0x6ef474f6, 0x2ab06df6, 0x43b11be8, 0x359d4a14, 0xc29e2cde, 0x30cf6a3e, 0x79d1c806,
  0x7c502387, 0xaaab9bc6, 0xf0fe744b, 0x1cafc872, 0x95a9d075, 0x88070d58, 0x22800475, 0x8391938b,
];

function sm4(block: Uint8Array): Uint8Array {
  const view = new DataView(block.buffer, block.byteOffset, 16);
  const rotate = (x: number, n: number) => (x << n) | (x >>> (32 - n));
  let x = [0, 4, 8, 12].map((i) => view.getUint32(i));
  for (const key of ROUND_KEYS) {
    const t = x[1] ^ x[2] ^ x[3] ^ key;
    const b = (SBOX[t >>> 24] << 24) | (SBOX[(t >>> 16) & 255] << 16) | (SBOX[(t >>> 8) & 255] << 8) | SBOX[t & 255];
    x = [x[1], x[2], x[3], (x[0] ^ b ^ rotate(b, 2) ^ rotate(b, 10) ^ rotate(b, 18) ^ rotate(b, 24)) >>> 0];
  }
  return cat(...x.reverse().map((v) => Uint8Array.of(v >>> 24, (v >>> 16) & 255, (v >>> 8) & 255, v & 255)));
}
