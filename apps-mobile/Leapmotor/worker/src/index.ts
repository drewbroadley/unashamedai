// The front door: turns away anything without a sign-in, then hands over to the car.
import type { Env } from "./config.ts";

export { C10Car } from "./car.ts";

const fail = (status: number, detail: string) => Response.json({ detail }, { status });

export default {
  async fetch(request, env): Promise<Response> {
    const { pathname } = new URL(request.url);
    if (!pathname.startsWith("/api/v1/")) return fail(404, "Not Found");
    // The car checks the token properly; this only keeps obvious junk from waking it.
    const signingIn = pathname === "/api/v1/login" && request.method === "POST";
    if (!signingIn && !/^Bearer\s+c10_[\w-]{43}$/i.test(request.headers.get("Authorization") ?? "")) return fail(401, "Sign in again.");
    // Western Europe sits beside Leapmotor's server, which each command talks to several times.
    return env.CAR.get(env.CAR.idFromName("car"), { locationHint: "weur" }).fetch(request);
  },
} satisfies ExportedHandler<Env>;
