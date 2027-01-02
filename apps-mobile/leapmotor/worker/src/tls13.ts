// A small TLS 1.3 client, because Workers' fetch() can neither accept Leapmotor's
// private certificate authority nor present a client certificate chosen at run time.
//
// Deliberately narrow: X25519, AES-128-GCM-SHA256 and RSA-PSS only. All cryptography
// is WebCrypto. The server must prove it holds the private key for a pinned public
// key, so a stranger's certificate is refused before anything is sent.
import { connect } from "cloudflare:sockets";
import { X509Certificate } from "node:crypto";
import { cat, toB64, utf8 } from "./util.ts";

const subtle = crypto.subtle;
type Bytes = Uint8Array<ArrayBuffer>;

export interface ClientCert { chain: Bytes[]; key: CryptoKey }

export class TlsError extends Error {
  /** The peer hung up or refused us, which is how a bad client certificate shows up. */
  rejected: boolean;
  constructor(message: string, rejected = false) { super(message); this.rejected = rejected; }
}

const u8 = (...b: number[]): Bytes => new Uint8Array(b);
const u16 = (n: number) => u8(n >> 8, n & 255);
const u24 = (n: number) => u8(n >> 16, (n >> 8) & 255, n & 255);
const v8 = (b: Uint8Array) => cat(u8(b.length), b);
const v16 = (b: Uint8Array) => cat(u16(b.length), b);
const v24 = (b: Uint8Array) => cat(u24(b.length), b);
const sha256 = async (b: Bytes): Promise<Bytes> => new Uint8Array(await subtle.digest("SHA-256", b));
const ext = (type: number, body: Uint8Array) => cat(u16(type), v16(body));
const message = (type: number, body: Uint8Array) => cat(u8(type), v24(body));
const read16 = (b: Uint8Array, at: number) => (b[at] << 8) | b[at + 1];
const read24 = (b: Uint8Array, at: number) => (b[at] << 16) | (b[at + 1] << 8) | b[at + 2];

async function hmac(key: Bytes, data: Bytes): Promise<Bytes> {
  const k = await subtle.importKey("raw", key, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return new Uint8Array(await subtle.sign("HMAC", k, data));
}

// HKDF-Expand-Label. One HMAC block is enough: nothing here needs more than 32 bytes.
const expand = async (secret: Bytes, label: string, context: Bytes, length: number): Promise<Bytes> =>
  (await hmac(secret, cat(u16(length), v8(utf8("tls13 " + label)), v8(context), u8(1)))).slice(0, length);

const toSign = (who: "server" | "client", transcriptHash: Bytes) =>
  cat(new Uint8Array(64).fill(32), utf8(`TLS 1.3, ${who} CertificateVerify`), u8(0), transcriptHash);

class Keys {
  secret: Bytes; key: CryptoKey; iv: Bytes; count = 0;
  private constructor(secret: Bytes, key: CryptoKey, iv: Bytes) { this.secret = secret; this.key = key; this.iv = iv; }
  static async of(secret: Bytes): Promise<Keys> {
    const key = await subtle.importKey("raw", await expand(secret, "key", u8(), 16), "AES-GCM", false, ["encrypt", "decrypt"]);
    return new Keys(secret, key, await expand(secret, "iv", u8(), 12));
  }
  private nonce(): Bytes {
    const iv = this.iv.slice(), view = new DataView(iv.buffer);
    view.setUint32(8, view.getUint32(8) ^ this.count++);
    return iv;
  }
  async seal(type: number, data: Uint8Array): Promise<Bytes> {
    const header = cat(u8(23, 3, 3), u16(data.length + 17));
    const params = { name: "AES-GCM", iv: this.nonce(), additionalData: header };
    return cat(header, new Uint8Array(await subtle.encrypt(params, this.key, cat(data, u8(type)))));
  }
  async open(header: Bytes, body: Bytes): Promise<{ type: number; data: Bytes }> {
    const params = { name: "AES-GCM", iv: this.nonce(), additionalData: header };
    const plain = new Uint8Array(await subtle.decrypt(params, this.key, body));
    let end = plain.length - 1;
    while (end >= 0 && plain[end] === 0) end--;
    if (end < 0) throw new TlsError("empty TLS record");
    return { type: plain[end], data: plain.slice(0, end) };
  }
}

export interface TlsRequest {
  host: string; port: number; request: Uint8Array; client: ClientCert;
  /** Base64 SHA-256 hashes of acceptable server public keys. */
  pins: string[];
  timeoutMs?: number;
}

/** Opens one connection, sends one HTTP/1.1 request and returns the response. */
export async function tlsRequest(opts: TlsRequest): Promise<{ status: number; body: string }> {
  const socket = connect({ hostname: opts.host, port: opts.port }, { secureTransport: "off", allowHalfOpen: false });
  // A failed connection rejects these too; the error we care about surfaces in exchange().
  socket.opened.catch(() => {});
  socket.closed.catch(() => {});
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<never>((_, reject) => {
    timer = setTimeout(() => reject(new TlsError("timed out")), opts.timeoutMs ?? 30_000);
  });
  const work = exchange(socket, opts);
  work.catch(() => {});
  try {
    return await Promise.race([work, timeout]);
  } finally {
    clearTimeout(timer);
    socket.close().catch(() => {});
  }
}

async function exchange(socket: Socket, { host, request, client, pins }: TlsRequest) {
  const writer = socket.writable.getWriter();
  const reader = (socket.readable as ReadableStream<Bytes>).getReader();
  let buffered: Bytes = u8();
  const fill = async (n: number) => {
    while (buffered.length < n) {
      const { value, done } = await reader.read();
      if (done || !value) return false;
      buffered = cat(buffered, value);
    }
    return true;
  };
  const nextRecord = async () => {
    if (!await fill(5)) return null;
    const header = buffered.slice(0, 5), length = read16(header, 3);
    if (length > 16640) throw new TlsError("oversized TLS record");
    if (!await fill(5 + length)) return null;
    const body = buffered.slice(5, 5 + length);
    buffered = buffered.slice(5 + length);
    return { header, type: header[0], body };
  };

  // ClientHello
  const pair = await subtle.generateKey({ name: "X25519" }, true, ["deriveBits"]) as CryptoKeyPair;
  const share = new Uint8Array(await subtle.exportKey("raw", pair.publicKey) as ArrayBuffer);
  const hello = message(1, cat(
    u8(3, 3), crypto.getRandomValues(new Uint8Array(32)), v8(crypto.getRandomValues(new Uint8Array(32))),
    v16(u8(0x13, 0x01)), v8(u8(0)),
    v16(cat(
      ext(0, v16(cat(u8(0), v16(utf8(host))))),          // server name
      ext(43, v8(u8(3, 4))),                             // TLS 1.3 only
      ext(10, v16(u8(0, 0x1d))),                         // X25519
      ext(13, v16(u8(8, 4, 4, 1))),                      // RSA-PSS for the handshake, PKCS#1 inside certificates
      ext(51, v16(cat(u8(0, 0x1d), v16(share)))),
    )),
  ));
  await writer.write(cat(u8(22, 3, 1), v16(hello)));

  // ServerHello
  const first = await nextRecord();
  if (!first) throw new TlsError("server closed the connection", true);
  if (first.type === 21) throw new TlsError(`server refused the connection (alert ${first.body[1]})`, true);
  const sh = first.body;
  if (first.type !== 22 || sh[0] !== 2 || sh.length !== 4 + read24(sh, 1)) throw new TlsError("unexpected server reply");
  let at = 39 + sh[38];
  if (read16(sh, at) !== 0x1301) throw new TlsError("server chose an unsupported cipher");
  at += 3;
  const extEnd = at + 2 + read16(sh, at);
  at += 2;
  let peer: Bytes | undefined, version = 0;
  while (at < extEnd) {
    const type = read16(sh, at), length = read16(sh, at + 2);
    if (type === 43) version = read16(sh, at + 4);
    if (type === 51 && read16(sh, at + 4) === 0x1d) peer = sh.slice(at + 8, at + 4 + length);
    at += 4 + length;
  }
  if (version !== 0x0304 || peer?.length !== 32) throw new TlsError("server didn't agree to TLS 1.3 with X25519");

  // Handshake keys
  const peerKey = await subtle.importKey("raw", peer, { name: "X25519" }, false, []);
  const shared = new Uint8Array(await subtle.deriveBits({ name: "X25519", public: peerKey } as any, pair.privateKey, 256));
  const zero = new Uint8Array(32), nothing = await sha256(u8());
  let transcript = cat(hello, sh);
  const handshake = await hmac(await expand(await hmac(zero, zero), "derived", nothing, 32), shared);
  const helloHash = await sha256(transcript);
  const serverKeys = await Keys.of(await expand(handshake, "s hs traffic", helloHash, 32));
  const clientKeys = await Keys.of(await expand(handshake, "c hs traffic", helloHash, 32));

  // Server's encrypted flight, in the order TLS 1.3 requires
  let pending: Bytes = u8(), serverKey: CryptoKey | undefined, certContext: Bytes | null = null, proved = false, done = false;
  while (!done) {
    const record = await nextRecord();
    if (!record) throw new TlsError("server closed during the handshake", true);
    if (record.type === 20) continue;
    if (record.type !== 23) throw new TlsError("unexpected record in the handshake", record.type === 21);
    const plain = await serverKeys.open(record.header, record.body);
    if (plain.type === 21) throw new TlsError(`server refused the handshake (alert ${plain.data[1]})`, true);
    if (plain.type !== 22) throw new TlsError("unexpected data in the handshake");
    pending = cat(pending, plain.data);
    while (!done && pending.length >= 4) {
      const length = read24(pending, 1);
      if (pending.length < 4 + length) break;
      const whole = pending.slice(0, 4 + length), body = whole.slice(4);
      pending = pending.slice(4 + length);
      if (whole[0] === 13) {
        certContext = body.slice(1, 1 + body[0]);
      } else if (whole[0] === 11) {
        if (serverKey) throw new TlsError("server sent two certificates");
        const start = 1 + body[0] + 3;
        const leaf = new X509Certificate(body.slice(start + 3, start + 3 + read24(body, start)));
        const spki = new Uint8Array(leaf.publicKey.export({ type: "spki", format: "der" }));
        const pin = toB64(await sha256(spki));
        if (!pins.includes(pin)) throw new TlsError(`server certificate isn't one we trust (public key ${pin})`);
        serverKey = await subtle.importKey("spki", spki, { name: "RSA-PSS", hash: "SHA-256" }, false, ["verify"]);
      } else if (whole[0] === 15) {
        if (!serverKey || read16(body, 0) !== 0x0804) throw new TlsError("unsupported server signature");
        const signature = body.slice(4, 4 + read16(body, 2));
        proved = await subtle.verify({ name: "RSA-PSS", saltLength: 32 }, serverKey, signature, toSign("server", await sha256(transcript)));
        if (!proved) throw new TlsError("server couldn't prove it owns its certificate");
      } else if (whole[0] === 20) {
        if (!proved) throw new TlsError("server never proved it owns its certificate");
        const key = await subtle.importKey("raw", await expand(serverKeys.secret, "finished", u8(), 32), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
        if (!await subtle.verify("HMAC", key, body, await sha256(transcript))) throw new TlsError("handshake was tampered with");
        done = true;
      }
      transcript = cat(transcript, whole);
    }
  }

  // Our certificate, proof and Finished
  const master = await hmac(await expand(handshake, "derived", nothing, 32), zero);
  const finishedHash = await sha256(transcript);
  const flight: Bytes[] = [];
  const send = async (m: Bytes) => { transcript = cat(transcript, m); flight.push(await clientKeys.seal(22, m)); };
  if (certContext) {
    await send(message(11, cat(v8(certContext), v24(cat(...client.chain.map((der) => cat(v24(der), u8(0, 0))))))));
    const proof = await subtle.sign({ name: "RSA-PSS", saltLength: 32 }, client.key, toSign("client", await sha256(transcript)));
    await send(message(15, cat(u8(8, 4), v16(new Uint8Array(proof)))));
  }
  await send(message(20, await hmac(await expand(clientKeys.secret, "finished", u8(), 32), await sha256(transcript))));
  const fromServer = await Keys.of(await expand(master, "s ap traffic", finishedHash, 32));
  const toServer = await Keys.of(await expand(master, "c ap traffic", finishedHash, 32));
  for (let i = 0; i < request.length; i += 16384) flight.push(await toServer.seal(23, request.slice(i, i + 16384)));
  await writer.write(cat(...flight));

  // Response
  const response = new HttpResponse();
  while (!response.complete) {
    const record = await nextRecord();
    if (!record) { response.end(); break; }
    const plain = await fromServer.open(record.header, record.body);
    if (plain.type === 21) {
      if (plain.data[1] !== 0) throw new TlsError(`server refused our certificate (alert ${plain.data[1]})`, true);
      response.end();
      break;
    }
    if (plain.type === 23) response.push(plain.data);
    else if (plain.type === 22 && plain.data[0] !== 4) throw new TlsError("unsupported TLS message");
  }
  return response.result();
}

/** Parses one HTTP/1.1 response, refusing a body that was cut short. */
class HttpResponse {
  complete = false;
  private data: Bytes = u8();
  private bodyAt = -1;
  private status = 0;
  private length: number | null = null;
  private chunked = false;
  private body: Bytes = u8();

  push(more: Bytes): void {
    this.data = cat(this.data, more);
    if (this.data.length > 4_000_000) throw new TlsError("response too large");
    if (this.bodyAt < 0) this.readHead();
    if (this.bodyAt < 0) return;
    if (this.chunked) this.readChunks();
    else if (this.length !== null && this.data.length - this.bodyAt >= this.length) {
      this.body = this.data.slice(this.bodyAt, this.bodyAt + this.length);
      this.complete = true;
    }
  }

  private find(from: number, double: boolean): number {
    const d = this.data;
    for (let i = from; i + (double ? 3 : 1) < d.length; i++) {
      if (d[i] === 13 && d[i + 1] === 10 && (!double || (d[i + 2] === 13 && d[i + 3] === 10))) return i;
    }
    return -1;
  }

  private readHead(): void {
    const end = this.find(0, true);
    if (end < 0) return;
    const [line, ...headers] = new TextDecoder().decode(this.data.slice(0, end)).split("\r\n");
    this.status = Number(/^HTTP\/1\.[01] (\d{3})/.exec(line)?.[1]);
    if (!this.status) throw new TlsError("not an HTTP response");
    for (const header of headers) {
      const colon = header.indexOf(":"), name = header.slice(0, colon).toLowerCase(), value = header.slice(colon + 1).trim();
      if (name === "content-length") this.length = Number(value);
      if (name === "transfer-encoding") this.chunked = /chunked/i.test(value);
    }
    this.bodyAt = end + 4;
  }

  private readChunks(): void {
    let at = this.bodyAt;
    const parts: Bytes[] = [];
    while (true) {
      const end = this.find(at, false);
      if (end < 0) return;
      const size = parseInt(new TextDecoder().decode(this.data.slice(at, end)), 16);
      if (!(size >= 0)) throw new TlsError("bad chunked response");
      if (size === 0) { this.body = cat(...parts); this.complete = true; return; }
      if (this.data.length < end + 2 + size + 2) return;
      parts.push(this.data.slice(end + 2, end + 2 + size));
      at = end + 2 + size + 2;
    }
  }

  end(): void {
    if (this.complete) return;
    if (this.bodyAt < 0) throw new TlsError("server closed without replying", true);
    if (this.chunked || this.length !== null) throw new TlsError("response was cut short");
    this.body = this.data.slice(this.bodyAt);
    this.complete = true;
  }

  result() { return { status: this.status, body: new TextDecoder().decode(this.body) }; }
}
