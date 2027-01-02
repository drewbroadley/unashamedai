# Leapmotor C10 Worker (`worker/`)

The C10 backend as a Cloudflare Worker, so the iPhone app works without a computer left running at home. It has the same API as the Python server in [`../server/`](../server/README.md), and is built to fit Cloudflare's free plan.

- **Signing in:** you enter your Leapmotor email and password in the app. The Worker uses them once, checks the account has your car, and gives the app a token. It never saves the password.
- **The PIN** stays on your phone and is sent with each command.
- **The front door** (`src/index.ts`) turns away any request without a token.
- **The car** (`src/car.ts`) is one [Durable Object](https://developers.cloudflare.com/durable-objects/). It keeps the history in its own SQLite database, checks the car every 10 minutes (every minute while driving or charging) and sends commands.
- **The connection** (`src/tls13.ts`) is a small TLS 1.3 client. Workers' normal `fetch` can't accept Leapmotor's private certificates or present the client certificate that comes back from login.

## Try it without a car

```bash
cd apps-mobile/Leapmotor/worker
pnpm install
pnpm demo
```

It runs at `http://localhost:8788`, accepts any email and password, and makes no requests to Leapmotor.

## Run it locally against the real car

This reads `LEAPMOTOR_VIN` from `../server/.env`, and the app certificate from the paths set there. You sign in with `POST /api/v1/login`, and each run starts signed out.

```bash
pnpm live
```

Set `C10_POLL=0` to turn off background checks.

## Deploy

The Worker is set up for `leapmotor.api.broadley.nz` in `wrangler.jsonc`. To use your own, change the `routes` pattern. Your Cloudflare account ID goes in `.env`, which isn't committed: copy `.env.example` to `.env` and fill it in. Deploying stops if that file is missing, so it can't land in another account by accident. The domain has to be active in that Cloudflare account; Cloudflare makes the DNS record and certificate.

```bash
pnpm run deploy
```

```bash
pnpm upload-secrets
```

The second step uploads the VIN, the app certificate and key, and a random key that encrypts the saved session. It doesn't upload your username, password or PIN. Until it finishes, nobody can sign in.

Then, in the app, go to **Settings → Sign in with Leapmotor** and enter `https://leapmotor.api.broadley.nz`, your Leapmotor login and the car's PIN.

## API

The same `/api/v1/*` endpoints as the [Python server](../server/README.md#api-endpoints-apiv1), with these differences. `POST /login` takes `username`, `password` and `device`, and returns `token`. `POST /logout` ends that token. Commands take the PIN as `pin` in the JSON body.

| | Python server | Worker |
| :--- | :--- | :--- |
| Access | One key you set, needed only to change things | A token per phone from signing in, needed for everything |
| Username, password and PIN | In its `.env` file | Never stored |
| Quick cool / quick heat | Sends only the temperature, so the car isn't told which | Sends the full cool or heat setting |
| Climate on | Sends only the temperature | Sends the library's full climate-on setting (`wind` mode) with your temperature |
| Time of the car's last report | 12 or 13 hours late when run in New Zealand | Correct |
| "Stale" warning | Fixed when the report was saved | Worked out each time you look |
| Command works, next read fails | Reported as a failure | Reported as done, with a warning |
| Wrong PIN | Tried twice | Tried once |
| Leapmotor's server | Any certificate accepted | Must match a known public key |
| Validation errors | A list | One sentence in `detail` |
| `/docs` page, browser (CORS) access | Yes | No |

## What it touches, stores and sends

- **Talks to:** only `appgateway.leapmotor-international.de`. No analytics.
- **Passed through, never stored or logged:** your Leapmotor email, password and PIN.
- **Stored in Cloudflare secrets:** the VIN, the app certificate and key, and the session key.
- **Tokens:** only a hash of each, with the device type and when it was last used. A token ends when you sign out or after 90 days unused. The 10 most recently used are kept.
- **Stored in the database:** status history including **where the car has been**, trips, charges, daily mileage, road user charges and an action log. Nothing is deleted automatically.
- **Saved Leapmotor session:** kept, encrypted with the session key, so it can check the car while the app is closed. It's deleted when the last phone signs out.
- **Logs:** error messages only, never passwords, PINs, tokens or full VINs. Per-request logging is turned off.

## Honest caveats

- **Your password and PIN still pass through Cloudflare.** Someone with control of that Cloudflare account could change the code to capture them, or use the saved session to see where the car is. Turn on two-factor sign-in there. A stolen token alone can read the car's location but can't send commands without the PIN.
- **You'll sometimes need to sign in again.** The Worker renews its Leapmotor session, but can't start a new one without your password. Background checks stop working until you do. How long a session lasts hasn't been measured.
- **The sign-in page is public.** It only accepts accounts that have your car, and blocks an address for 15 minutes after 5 failures. 30 failures in an hour blocks everyone, including you, but phones already signed in keep working.
- **The TLS client is home-made.** It uses the platform's cryptography and is tested, but hasn't been independently reviewed. It sends nothing private until the server proves it holds a known key.
- **It will stop if Leapmotor changes its server key.** The current certificate runs to 13 August 2027. The error message shows the new key; check it's genuine, then set it as `LEAPMOTOR_SERVER_PINS` (comma-separated for more than one).
- **The free plan isn't guaranteed to be enough.** Cloudflare's documents are unclear about processing time for Durable Objects on the free plan. In a deployed test, sign-in work took 40–90 ms and was allowed.
- **Commands are untested on a real car.** They've only been run against the fake server in `test/`.
- **Charging history from Leapmotor is refused** (`信息校验失败`), as it is for the Python server. Charges the Worker sees itself are recorded.
- **Sharing a login with the official app can sign one of them out**, and then you have to sign in here again. A second account with the car shared to it avoids that.

## Settings

Optional, as `vars` in `wrangler.jsonc`: `C10_POLL_ACTIVE_SEC` (60), `C10_POLL_IDLE_SEC` (600), `C10_STALE_AFTER_MIN` (60), `C10_BATTERY_USABLE_KWH` (69.9), `C10_HOME_AC_NZD_PER_KWH` (0.15), `C10_PUBLIC_DC_NZD_PER_KWH` (0.75), `C10_POLL` (`0` turns checks off), `C10_DEMO` (`1` for the simulator).

## Checks

```bash
pnpm check
```

```bash
pnpm test
```

`pnpm test` compares the port with results from the Python code (`test/vectors.json`), then runs the real Worker against a fake Leapmotor server. If `../server` is set up, it also puts both servers through the same drive and charge and compares their answers. Needs Node 24 or later and `openssl`.
