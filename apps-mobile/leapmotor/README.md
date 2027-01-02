# Leapmotor C10 — iOS Companion App (5 Interactive Concepts)

A custom iOS companion app design and prototype for the **Leapmotor C10**, built to replace the sluggish official app with instant, one-handed access to the controls that actually matter every day:

1. **Battery % & Charging State First + Quick `90%` / `100%` Capacity Switch** — Front-and-center State of Charge (SoC), WLTP estimated range, active AC/DC charging power (`kW`), and a 1-tap toggle between **`90% Daily`** and **`100% Max`** trip capacity.
2. **Tap Battery % → Charge History Page** — Tapping directly on the battery percentage card opens the **Charge History** screen with monthly kWh/NZD totals, AC vs. DC breakdown, peak kW rates, and session logs.
3. **Lock / Unlock Toggle + Boot Sub-Button** — Shows whether the C10 is **Locked** or **Unlocked** with a primary action button to flip to the opposite state (`Locked → Unlock`, `Unlocked → Lock`), paired with a dedicated sub-button to pop or close the **Power Boot (Tailgate)**.
4. **My Trips Page** — Tracks individual drives with route, distance (`km`), duration, SoC delta, efficiency (`kWh/100km`), and regenerative braking energy recovered (`+kWh`).
5. **Official Leapmotor C10 Studio Renders** — Includes embedded exterior studio renders across all five NZ C10 paint finishes (**Jade Green**, **Canopy Grey**, **Pearl White**, **Tundra Grey**, and **Metallic Black**).

---

## The 5 Structural Layout Concepts (`index.html`)

Open [`index.html`](index.html) in any browser (or click **⊞ Compare All 5 Side-by-Side** at the top of the page) to test five genuinely different screen topologies, ergonomics, and button layouts:

| Layout Concept | Screen Topology & Button Architecture |
| :--- | :--- |
| **01 · The Thumb Dock** *(Bottom Action Deck)* | **Eyes at the top, thumbs at the bottom.** Top 52% is a visual stage with an overhead circular Battery Halo (`78%` — tap for Charge History) framing the C10. All interactive buttons live in an anchored **bottom thumb dock**: a full-width `90% Daily / 100% Trip` rocker stacked above a 70%-wide Lock trigger + 30%-wide corner Boot sub-button. No bottom tab bar; Trips opens from a top-right pill. |
| **02 · Spatial Car Hotspots** *(Direct Manipulation Canvas)* | **The car is the interface.** Pinned edge-to-edge Battery Header at the very top (`78%` on the left + inline `[90% \| 100%]` pill on the right). The center 65% is an interactive C10 canvas where **Lock/Unlock** is a floating callout badge over the cabin roof and **Open Boot** is a spatial pin tethered directly to the rear tailgate. Trips sits in a pull-up bottom peek drawer. |
| **03 · Split Tower & Key Fob** *(2-Column Vertical Split)* | **Replaces horizontal rows with a 2-column vertical split.** Left column (42% width) is a full-height **Vertical Battery Silo** with direct tap-lines on the column for `100% MAX` and `90% DAILY` (tap top `%` for Charge History). Right column (58% width) is a physical **Smart Key-Fob Rocker Stack**: a large upper Lock/Unlock rocker physically joined to a lower recessed `Open Boot` sub-rocker. |
| **04 · Swiss Typographic Ledger** *(Zero-Photo Full-Width Rows)* | **Zero car photos, zero skeuomorphic gauges.** Four edge-to-edge architectural rows divided by `2px` rules: Row 1 pairs a 72pt `78%` headline with stacked square `90% CAP` / `100% CAP` blocks; Row 2 is a full-width split `LOCKED` block + `2B / SUB BOOT` cell; Row 3 prints your **Recent Trips** directly on the lower half of the home screen like a departures ledger. |
| **05 · Bento Control Center** *(One-Screen 2×2 Modular Grid)* | **Everything on one non-scrolling iOS 18 Bento grid.** Top-left square tile is an Apple Watch style Battery Ring (tap ring for Charge History); top-right tile holds vertical `90%` / `100%` capacity pills; middle row is a **unified stadium capsule** housing both the Lock toggle and a recessed Boot sub-button; bottom row pairs a live **Trips mini-bar-chart widget** with a C10 status miniature. |

### Refined Stack / Split Concepts & Diagnostics

- **[`split-tower-concepts.html`](split-tower-concepts.html)** — **5 Stack Layouts × 5 Dribbble Visual Design Treatments (`5 × 5` matrix)** grounded in our live C10 probe and `leapmotor-api` 0.6.0 inspection:
  - **5 Layouts**: Hero + Split Silo (`Stack 01`), Full-Height Left Spine (`Stack 02`), Right-Thumb Tower + Mid Fob (`Stack 03`), Top Charge Strip + Twin Towers (`Stack 04`), and Layered Deck Over Full-Bleed C10 (`Stack 05`).
  - **5 Visual Design Treatments** (bespoke gauges, numerals, hardware switches, lighting, and docks — not colour swaps — modeled from live Dribbble shots):
    - **T1 · Liquid Cryo Glass** *(Purrweb)* — Light cyclorama, 3D frosted glass chamber with animated SVG wave meniscus, glossy black lock capsule, cyan active dock.
    - **T2 · Obsidian Instrument** *(Kris Anfalova)* — OLED pitch black, weight-200 numerals, 26-tick hairline vernier / 28-tick radial dial, pastel lime/coral orbs, pure-white active dock knob.
    - **T3 · Dot-Matrix Hardware** *(Voltway + Jegors)* — Micro-dot anodized chassis, custom SVG 5×7 dot-matrix LED numerals, 20-module LFP cell tray, machined push-switches with slit LEDs, 60-tick reticle.
    - **T4 · Ceramic Volt Capsule** *(SM Rubel + Aevon)* — Warm ceramic white, electric-volt (`#EDF738`) capsule gauge with solid black `90`/`100` limit knob, jet-black key fob & capsule dock.
    - **T5 · Ember Smoked Glass** *(Arounda / Pixavix)* — Warm espresso-terracotta glow, translucent smoked glass panels, glowing copper-amber energy cylinder, ember lock medallion.
  - Defaults to **Compare All 5 Treatments** side-by-side; switching **Stack 01–05** applies all five visual systems to that layout. Includes live C10 charging cable (`unplugged` / `plugged` / `AC 11 kW` / `DC 85 kW`), boot-open arc, climate airflow, honest T-Box stale state (`Dec 5 · 57.2%`), and real `leapmotor-api` commands.
- **[`split-tower.html`](split-tower.html)** — Single-layout interactive prototype of Stack 01.
- **[`server/`](server/README.md)** — Self-hosted Python 3.12 (`uv`) FastAPI bridge, adaptive telemetry poller, SQLite trip/charge logger, NZDT (`UTC+13:00`) timezone clamp, `HemisphereGuard` persistence, and `--demo` simulator.
- **[`worker/`](worker/README.md)** — The same API as `server/`, rewritten as a Cloudflare Worker so nothing has to run at home. You sign in from the app; your password and PIN aren't stored there.
- **[`ios-client/`](ios-client/)** — Zero-dependency native Swift `Codable` models ([`C10Models.swift`](ios-client/C10Models.swift)) and `async/await` client ([`C10APIClient.swift`](ios-client/C10APIClient.swift)) aligned 1:1 with `server/` `/api/v1/*`.
- **[`wifi-probe/`](wifi-probe/README.md)** — Read-only `uv` Python CLI (`probe`, `wake`, `cloud-check --watch`) used to inspect the C10's Wi-Fi IP and T-Box cloud telemetry status.

---

## How Community Projects Connect to the Leapmotor C10

Leapmotor does **not** publish a public developer API. The three community projects below reverse-engineered the official Leapmotor mobile app and cloud infrastructure:

### 1. [`markoceri/leapconnect`](https://github.com/markoceri/leapconnect) & [`leapmotor-api`](https://github.com/markoceri/leapmotor-api)
- **Mutual TLS (`mTLS`) Client Certificates**: Leapmotor's international cloud gateway rejects standard HTTPS calls unless the TLS handshake presents the client certificate (`app_cert.pem`) and private key (`app_key.pem`) extracted from the official mobile app package (documented in `markoceri/leapmotor-certs`).
- **Dynamic Request Signing**: Every HTTP request includes dynamic `nonce` and cryptographic `sign` headers alongside the user's bearer token.
- **Remote Vehicle Commands**: Sensitive commands require passing the user's 4-digit vehicle operation PIN (`operation_password`):
  - `client.set_charge_limit(vin, charge_limit_percent=90 | 100)`
  - `client.lock_vehicle(vin)` / `client.unlock_vehicle(vin)`
  - `client.open_trunk(vin)` / `client.close_trunk(vin)`
  - `client.get_vehicle_status(vin)`

### 2. [`ProtossBlaster/leapmotor-mate`](https://github.com/ProtossBlaster/leapmotor-mate)
- **Self-Hosted Telemetry & Session Logger (TeslaMate for Leapmotor)**: Because Leapmotor's cloud only serves the most recent vehicle frame (and limited rolling daily summaries), `leapmotor-mate` continuously polls vehicle telemetry during drives and charges to build accurate **Trips** (route, distance, `kWh/100km`, elevation, regen) and **Charges** (AC/DC detection, kW curve, SoC span, cost tiers) in a local SQLite/Postgres database.
- **Stale-Frame Detection**: Explicitly tracks the age of the last frame the car sent to the cloud (`Mate → Cloud → Car`) so the UI never pretends cached cloud state is live when the car is parked underground.

### 3. [`kerniger/leapmotor-ha`](https://github.com/kerniger/leapmotor-ha)
- **Home Assistant Integration (EU / International & RoW)**: Maps C10 telemetry signals (including Signal `1258` for `READY/ON3` ignition state, SoC, range, doors, tailgate, tyre pressures, and locks) into native Home Assistant entities.
- **Secondary Shared Account Best Practice**: Logging into the same Leapmotor account from two clients simultaneously invalidates the session token on the official phone app. Creating a second Leapmotor account and sharing vehicle permissions with it from the primary account prevents token collisions.

---

## New Zealand Daylight Saving (`UTC+13` NZDT) API Bug & Built-In Fix

### Why the Official Leapmotor App Fails in NZ During Daylight Saving
- Leapmotor's historical endpoints (`get_charging_daily_detail` for Charge History and `get_mileage_energy_history` for Trips/Energy) require a `timezone` string parameter formatted as `GMT±HH:MM` (e.g., `timezone="GMT+12:00"` during NZ Standard Time).
- When New Zealand enters Daylight Saving Time (**NZDT = `UTC+13:00`**, or Chatham Islands `UTC+13:45`), the official iOS/Android app derives `"GMT+13:00"` directly from the phone's system timezone.
- Leapmotor's cloud backend validates timezone offsets against a strict `[-12:00, +12:00]` range (`GMT-12:00` to `GMT+12:00`). Sending `"GMT+13:00"` causes the server validator to reject the request, so the API fails to respond and past charging/energy history disappears for half the year in New Zealand.

### How Our Custom iOS App Fixes It (`LeapmotorTimezoneNormalizer`)
1. **Outbound Request Clamp (`GMT+13:00 → GMT+12:00` + `+1d` Window)**:
   - Whenever `TimeZone.current.secondsFromGMT() > 43200` (`+12:00`), our API client clamps the outbound `timezone` parameter to `"GMT+12:00"` (or `"GMT+00:00"`) and pads `end_time` by `+1 day` so late-night NZDT charging sessions aren't truncated at the date boundary.
2. **True NZDT Client-Side Rendering (`start_ts` / `end_ts`)**:
   - Because each `ChargeRecord` returned by the API contains UTC epoch timestamps (`start_ts` and `end_ts`), the iOS app ignores the clamped request header on decode and formats every session using `TimeZone(identifier: "Pacific/Auckland")` (`UTC+13:00`).
3. **Local SQLite / SwiftData Persistence (`leapmotor-mate` model)**:
   - Every fetched or live-observed charging session and trip is persisted locally on-device (and optionally synced from `leapmotor-mate`), so your history is instant and never depends on Leapmotor's cloud date-range query succeeding.

---

## Security assessment

Last checked 2 January 2027, by the AI that wrote it. It hasn't had an independent review. Anyone who can send commands can unlock the car, so this matters more than usual.

### How each part is protected

| | iPhone app | [Worker](worker/README.md) | [Python server](server/README.md) |
| :--- | :--- | :--- | :--- |
| **Leapmotor password** | Sent once at sign-in, not saved | Used once, not saved | In `server/.env`, unencrypted |
| **Car PIN** | In the Keychain, sent with each command | Used once, not saved | In `server/.env`, unencrypted |
| **Who gets in** | Face ID or passcode to unlock the car or open the boot | A token per phone; only accounts that have your car | One key, needed for every request |
| **Connection to Leapmotor** | Never connects directly | Server key must match a known one | Server key must match a known one |
| **Connection from the phone** | – | HTTPS only | Plain HTTP unless you add HTTPS |
| **Where the car has been** | Only in memory | In the Worker's database, kept until you delete it | In a SQLite file, unencrypted, kept until you delete it |

The concept pages (`index.html`, `split-tower.html`, `split-tower-concepts.html`) control nothing and make no network requests. `index.html` saves your layout choices in the browser's `localStorage`.

### Fixed in this check

- **Python server, reads were open:** anyone on the network could see the car's location, trips and lock state. Every request now needs the key.
- **Python server, no key on localhost:** any website open in your browser could have sent an unlock to a server running without a key. It now refuses to start without one, except in demo mode.
- **Python server and Wi-Fi probe, unchecked certificate:** `leapmotor-api` accepts any certificate, so someone intercepting the connection could have taken your password and PIN. Both now check the server's key before sending anything.
- **App, unlocked phone:** anyone holding your unlocked phone could open the car. Unlocking and opening the boot now ask for Face ID or the passcode.
- **Automatic audit:** the repo's GitHub check only looked at the top folder, so it never covered these projects. It now audits every lockfile in the repo.
- **Published details:** the car's Wi-Fi hardware address, its home-network address and the last four digits of its VIN were in the docs and are now placeholders.

### Still open

- **The Cloudflare account is the weakest point.** Someone who controls it could change the Worker to capture your password and PIN. Use two-factor sign-in.
- **A stolen Worker token** can show where the car is, but can't send commands without the PIN. Sign out in the app to end it.
- **Plain HTTP to the Python server** exposes its key and the car's location to others on that network, and that key alone is enough to unlock the car. Use the Worker, Tailscale or HTTPS for anything but testing.
- **Leapmotor could change its server key** at any time; the current certificate runs to 13 August 2027. Everything stops, safely, until you update the trusted key.
- **The app certificate is the same for everyone** who uses these projects. It identifies the app, not you, and protects nothing by itself.
- **A known `pillow` vulnerability, with no fix released yet** (CVE-2026-137940), in the Python server and Wi-Fi probe. `leapmotor-api` brings `pillow` in. The flaw is in `ImageMath`, which nothing here uses. The Worker and app don't include it.
- **No limit on wrong PINs** beyond Leapmotor's own. It takes a valid token or key to try one.

---

## The Native iOS App (`C10.xcodeproj`)

A SwiftUI app (iOS 17+, iPhone only) built from the greyscale "Direction A" designs: **Home** (battery card, top-down car drawing with doors, windows, boot, plug, tyre pressures, cabin temperature and a fast cool/heat-to-21° button), **Find a charger**, **Trips**, **Charge history** and **Settings**. Sources are in [`ios-app/`](ios-app/) and [`ios-client/`](ios-client/); [`ios-config/Info.plist`](ios-config/Info.plist) holds the network settings. The app icon is drawn in [`ios-config/icon.svg`](ios-config/icon.svg) and saved as a 1024 px PNG in `ios-app/Assets.xcassets`. No third-party packages.

### Build and install on your own iPhone (not for public distribution)
```bash
xcodebuild -project C10.xcodeproj -scheme C10 -destination 'id=<your iPhone UDID>' \
  -derivedDataPath /tmp/c10-dd -allowProvisioningUpdates DEVELOPMENT_TEAM=<your team ID> build
xcrun devicectl device install app --device <your iPhone UDID> /tmp/c10-dd/Build/Products/Debug-iphoneos/C10.app
```
Find the UDID with `xcrun devicectl list devices`. The first time, trust the developer on the phone: **Settings → General → VPN & Device Management → your Apple Development certificate → Trust**. With a free Personal Team the install stops opening after **7 days**; run the two commands again to renew it.

Then in the app's **Settings → Use the Python server**, enter your [c10 server](server/) address (for example `http://<your Mac's Wi-Fi IP>:8787`) and the `C10_API_TOKEN` from `server/.env`. If you deployed the [Worker](worker/README.md), choose **Sign in with Leapmotor** instead and enter its `https://` address, your Leapmotor login and the car's PIN. With no server set, every screen except Find a charger shows built-in demo data.

### What it touches, stores and sends
- **Permissions requested**: **Face ID**, asked for the first time you unlock the car or open the boot, and **Local Network**, only if you use a server on your Wi-Fi. It does **not** ask for your location, contacts, photos, camera or notifications.
- **Stored on the phone**: the server address and accent colour in app preferences (`UserDefaults`); the sign-in token (or API key) and the car's PIN in the **iOS Keychain** (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, this device only, never backed up to another device).
- **Network requests**:
  1. **Your c10 server**, at the address you enter. Plain `http` is allowed **only** to local-network addresses (`NSAllowsLocalNetworking`); anything on the internet must be `https`.
  2. **EVRoam open data** (NZTA's public ArcGIS layer at `services.arcgis.com`) for CCS2 and Type 2 chargers. The app downloads the whole country's list (about 50 KB) when it opens, then checks it every minute while the charger screen is open. The request doesn't include where you or the car are. No account or key is sent.
  3. **Apple Maps** for the charger map, for what you type when you search for a place, and for directions when you tap a charger. Apple can see which areas you look at and what you search for.
- **What it does NOT do**: no analytics, no crash reporting, no ads, no third-party SDKs, no remote code. Your Leapmotor password is sent once to your Worker when you sign in and isn't saved. The password and PIN are only sent over `https`. The app never holds your VIN or mTLS certificate.

### Honest caveats
- Over plain `http` on Wi-Fi, the API token and car data travel **unencrypted** across your local network. Fine for testing at home; use HTTPS (Tailscale, a Cloudflare Tunnel or a reverse proxy) for anything else.
- Locking, closing the boot, charging and climate don't ask for Face ID; only unlocking and opening the boot do.
- Per-door and per-window state is not wired through yet (the server only reports "a door is open").
- The fast cool/heat button asks the car for 21° in quick mode; whether the car honours 21° rather than its own quick-mode preset is **not yet tested on a real C10**.
- Charger data shows connector, power and what's out of order, but **not whether a charger is in use, and no prices**. NZTA updates the public list on its own schedule, so a charger can break or be fixed before the app shows it. The screen says when the list was last updated.
