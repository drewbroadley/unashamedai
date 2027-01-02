// Runs the Worker on this computer against the real car. You sign in from the app.
import { randomBytes } from "node:crypto";
import { spawn } from "node:child_process";
import { loadSecrets } from "./settings.mjs";

const child = spawn("pnpm", ["exec", "wrangler", "dev", "--ip", "127.0.0.1"], {
  stdio: "inherit",
  // Only these reach the Worker, not the rest of your shell's environment.
  env: {
    PATH: process.env.PATH, HOME: process.env.HOME, CLOUDFLARE_INCLUDE_PROCESS_ENV: "true", WRANGLER_HIDE_BANNER: "true",
    ...(process.env.C10_POLL ? { C10_POLL: process.env.C10_POLL } : {}), ...loadSecrets(),
    // A new key each run, so saved sign-ins end when it stops.
    C10_SESSION_KEY: randomBytes(32).toString("hex"),
  },
});
child.on("exit", (code) => process.exit(code ?? 0));
for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, () => child.kill(signal));
