// Sends the car's VIN, the app certificate and a session key to the deployed Worker as encrypted
// Cloudflare secrets. Your username, password and PIN are never uploaded.
import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { loadSecrets } from "./settings.mjs";

const wrangler = (args, options) => spawnSync("pnpm", ["exec", "wrangler", ...args], options);
const secrets = loadSecrets();
const list = wrangler(["secret", "list"], { encoding: "utf8" });
if (list.status !== 0) throw new Error(`Couldn't list the Worker's secrets. Deploy it first.\n${list.stderr}`);
// Made once and never shown. Replacing it signs everyone out.
if (!list.stdout.includes('"C10_SESSION_KEY"')) secrets.C10_SESSION_KEY = randomBytes(32).toString("hex");
console.log(`Uploading: ${Object.keys(secrets).join(", ")}`);
// Piped in, so the values never appear in a file or in the process list.
const { status } = wrangler(["secret", "bulk"], { input: JSON.stringify(secrets), stdio: ["pipe", "inherit", "inherit"] });
process.exit(status ?? 1);
