# NZ charger data and concept notes (Leapmotor C10 app)

Written 20 Dec 2026. Design canvas: https://claude.ai/artifact/WdWJz8a7zppXHa9t3VKkNV

## Where NZ public charger data comes from

### 1. EVRoam open layer (NZTA ArcGIS) — use this first
No sign-up, no key. This is the EVRoam register republished as open data.

- Layer: `https://services.arcgis.com/CXBb7LAjgIIdcsPt/ArcGIS/rest/services/EV_Roam_charging_stations/FeatureServer/0`
- Formats: JSON, GeoJSON, PBF. Max 2000 records per query.
- Catalogue entry: https://catalogue.data.govt.nz/dataset/ev-roam-charging-stations3
- Fields: `name, operator, owner, address, is24Hours, carParkCount, hasCarparkCost,
  maxTimeLimit, hasTouristAttraction, latitude, longitude, currentType,
  dateFirstOperational, numberOfConnectors, connectorsList, hasChargingCost, GlobalID`
- `connectorsList` is free text, one entry per connector group, e.g.
  `DC 150kW Type 2 CCS x3`, `DC 22kW Type 2 Socketed x4`, with `Inoperative` marked on dead units.
  Parse it for: current (AC/DC), kW, connector (Type 2 CCS = CCS2, Type 2 Socketed = BYO cable,
  CHAdeMO), count, operative.

Query that worked (bounding box around Lower Hutt, returned 15 sites):

    .../FeatureServer/0/query?where=latitude>-41.26 AND latitude<-41.17 AND longitude>174.84&outFields=*&f=json

A proper radius query uses `geometry=<lon>,<lat>&geometryType=esriGeometryPoint&inSR=4326&distance=<m>&units=esriSRUnit_Meter`.

What it does NOT have: live bay availability, price per kWh, queue. Only `hasChargingCost` yes/no.
`currentType` is unreliable (22 kW Type 2 sockets came back tagged DC) — trust `connectorsList`.

### 2. EVRoam API (evroam.co.nz) — for near-real-time
- Run by EECA. Free account, username/password, Azure API Management.
- Subscribers get bulk updates every 10 minutes. Current data only, no history. No OCPI yet.
- The site says the current platform is being shut down and replaced "by the end of the year";
  there is a register-interest form for developers. Check which platform is live before building on it.
- Guide PDF is linked from the site (EV-Roam-Guide.pdf on eeca.govt.nz).
- Not yet confirmed: whether the API exposes per-connector occupancy. Find out before designing "X of Y free".

### 3. Open Charge Map — fallback / cross-check
- `https://api.openchargemap.io/v3/poi?countrycode=NZ&latitude=..&longitude=..&distance=..` (API key required).
- Crowd-sourced. Sometimes has usage cost text (e.g. "$0.69/kWh") that EVRoam lacks. Quality varies.

### Suggested server shape
Add to `server/`: a `chargers` module that pulls the ArcGIS layer once a day into SQLite,
parses `connectorsList` into rows, and serves `GET /api/v1/chargers?lat&lon&radius_km&connector=ccs2|type2`.
Sort by distance; compute `usable_kw = min(charger_kw, 85 DC | 11 AC)` and minutes to the active charge limit.

## Sites near Lower Hutt used in the mockups (EVRoam, read 20 Dec 2026)

| Site | Address | CCS2 | Type 2 socket |
|---|---|---|---|
| ChargeNet Lower Hutt | 1 Stevens Grove | 1 x 50 kW (25 kW unit inoperative) | – |
| ChargeNet Lower Hutt | 515 High Street | 3 x 150 kW | – |
| bp charge Melling | 17 Melling Road | 1 x 75 kW | – |
| Z VIC Corner | 545-555 High Street | 1 x 75 kW | – |
| Moera Library & Town Hall (Meridian) | 107 Randwick Crescent | 2 x 24 kW | – |
| Avalon Hub (Meridian) | 2 Fairway Drive | 2 x 75 kW, 4 x 24 kW | 4 x 22 kW |
| ChargeNet Petone | 114-124 Jackson St | 3 x 200 kW | – |
| Z Petone | Cnr Jackson St and Hutt Rd | 4 x 200 kW | – |
| Naenae Pool (Meridian) | 2 Everest Avenue | – | 4 x 22 kW |
| Seaview Marina car park (Meridian) | 100 Port Road | 2 x 24 kW | 8 x 7 kW |

Distances in the mockups are straight-line from the demo car position (-41.2127, 174.9080).
Times to 90% are rough estimates, not measured.

## Car status illustration — data the server does not expose yet

The top-down car drawing needs per-item state. `C10SecurityDTO` currently has only
`locked`, `bootOpen`, `doorsOpen` (one boolean), `sentryMode`. To drive the drawing add:

- `doors: { fl, fr, rl, rr }` booleans
- `windows: { fl, fr, rl, rr }` booleans (or percent open)
- charger kind: map `chargerState` + `powerKw` to `none | trickle (<=2.4 kW) | ac | dc`
- tyres already exist per wheel in `C10TiresDTO` (psi)

Check which of these the Leapmotor cloud frame actually carries (leapmotor-ha maps doors and
tailgate; windows unverified). Charge-port side on the drawing (rear right) is a guess — verify on the car.

## The five concepts on the canvas

1. Lime — dark, one lime accent, charge card with the car drawn in it (after Fernway).
2. Day Line — light; home is today's timeline; Charges and Trips use tick-bar history (after EvoCare).
3. Garage — car-first, round quick actions, plain rows.
4. Atlas — map is home; chargers, trips and car on one surface with a control sheet.
5. Fill — the whole screen is the battery; chargers shown as power the C10 can actually use.

All telemetry, costs and trip figures in the mockups are sample values.

## Chosen direction (20 Dec 2026): "Direction A"

Boards titled "A · …" on the canvas: Home, Find a charger, Charge history, Trip history.

- Home layout from concept 01, charger finder from 01, charge and trip history from 02.
- Palette: greys only. Page #EDEDEB, cards #FFFFFF, ink #161616, secondary text #666663.
- One accent, used only for charge state (fill edge, kW pill, battery cells, plug, live dot, active route).
  Resolution order: colour the user picks in the app -> OS accent colour where the platform exposes one -> red (#D92D20).
  Intended to be customisable the same way the car's ambient light is.
  iOS has no user-set system accent, so on iPhone this is the in-app choice or red; macOS/Catalyst does expose one.
- Home charge card is a battery: the white area is `soc`% of the card height, the grey above is empty,
  the dashed line is the charge limit.
- Car is a top-down illustration, not a photo (see section above for the data it needs).
  Alerts (open door, window down, low tyre) are drawn in black by shape, never in the accent.

## Cabin temperature and fast cool/heat on the car drawing (checked 20 Dec 2026)

Direction A Home: the battery was removed from the car drawing (it is on the card). The roof now shows
cabin temperature and one round button that fast-cools or fast-heats to 21 C. The app picks which:
cabin > 21.5 -> cool, cabin < 20.5 -> heat, otherwise a "at 21" tick with no action.

What exists (leapmotor-api 0.6.0, in server/.venv):
- Read: `climate.interior_temp`, `outdoor_temp`, `ac_switch`, `ac_setting`. Already served as
  `climate.interior_temp_c / outdoor_temp_c / active / target_temp_c` on `GET /api/v1/status`.
  Looks like whole degrees, so the UI shows "19", not "19.5".
- Write: `client.quick_cool(vin, params=...)` and `client.quick_heat(vin, params=...)`.
  Library presets: quick_cool = mode cold, 18 C, fan 7, recirculate; quick_heat = mode hot, 32 C, fan 7, recirculate.
  Both need the QUICK_CLIMATE vehicle right and the operation PIN. `params={"temperature": "21"}` is accepted
  by the method signature; whether the car honours 21 in quick mode is NOT tested.
- Also there: `ac_on(params={"temperature": ...})`, `ac_off`, `windshield_defrost`, `prepare_car(params={"temperature": "24"})`.

What is missing in our server:
- `POST /api/v1/commands/climate` only calls `ac_on` / `ac_off`. `ac_on`'s library preset is mode "wind", fan 3,
  and we override only the temperature, so it is not a fast cool/heat.
- Add e.g. `POST /api/v1/commands/climate/quick  {"mode": "cool"|"heat"|"auto", "target_temp_c": 21}`
  -> `quick_cool` / `quick_heat` with `params={"temperature": "21"}`; "auto" decides from `interior_temp_c`.
  Add `quickClimate(mode:targetTempC:)` to `ios-client/C10APIClient.swift`.
- If the car ignores the 21 override: send the quick preset, then switch to `ac_on` at 21 when `interior_temp_c` is within ~1 C.
- Cabin temperature is only as fresh as the last T-Box frame; when `freshness.is_stale`, show the age and do not auto-pick.

Correction to the section above: the library DOES carry per-door and per-window state
(`doors.lbcm_driver_door_status`, `rbcm_driver_door_status`, `lbcm_left_rear_door_status`, `rbcm_right_rear_door_status`,
`bbcm_back_door_status`; `windows.left_front_window_percent` etc.). Only `C10SecurityDTO` needs extending to pass them through.
Which of the two "driver_door" fields is which front door needs checking on the car.

### Quick climate: implemented 20 Dec 2026
- Server: `POST /api/v1/commands/climate/quick` (`QuickClimateRequest`, `quick_climate()` on live and demo providers).
  `auto` picks cool/heat from the latest snapshot; 409 if cabin temp unknown, stale, or within 0.5 C of target.
  Audit action is `quick_cool:<temp>` / `quick_heat:<temp>`.
- Swift: `C10APIClient.quickClimate(mode:targetTempC:)`, `C10QuickClimateMode` (+ `suggested(cabinTempC:)` for which button to show).
- Tests: two added in `server/tests/test_api.py`; all 9 pass against the demo provider.
- Still unverified on the real car: whether quick mode honours the 21 C override.
- There is no iOS app target yet: `ios-client/` is only the models and API client.

## iOS app (added 20 Dec 2026, not yet compiled)

- `C10.xcodeproj` at the project root; sources in `ios-app/` plus the existing `ios-client/` (both are synchronized folders, so new files are picked up automatically).
- SwiftUI, iOS 17+, bundle id `nz.broadleyspeaking.c10`, automatic signing, no team set.
- Screens: Home (battery card, car drawing, limit, lock, boot, quick climate), Find a charger (EVRoam fetched
  directly from the NZTA layer on the phone, MapKit map, opens Apple Maps for directions), Charge history, Trip history, Settings.
- With no server URL in Settings the app runs on built-in demo data. Token is stored in the Keychain.
- Not yet done in the app: per-door / per-window state (needs the server DTO extended), http LAN servers
  (App Transport Security allows https only as configured), app icon.
- Build blocked on: Xcode showing "Install Required" for its system components (needs the Mac admin password),
  then choosing a signing team in Signing & Capabilities.

### Running the server locally for the phone (decided 20 Dec 2026)
- Mac: `cd server && uv sync && export C10_API_TOKEN=... && uv run c10-server --host 0.0.0.0 --port 8787` (add `--demo` for the simulator).
- App: Settings -> server `http://<Mac LAN IP>:8787` + the same token. `ios-config/Info.plist` allows plain http to
  local-network addresses only (NSAllowsLocalNetworking) and carries the local-network permission text.
- Live mode needs `server/.env` (copy `.env.example`): secondary Leapmotor account, PIN, VIN. Not created yet.

## Charger screen: whole country, checked every minute (2 Jan 2027)

- The app downloads all 640 sites in one request (about 50 KB compressed) instead of a box around the car, then filters on the phone. The layer allows 30 seconds of caching, so the app checks every 60 seconds while the screen is open.
- The layer's `Last-Modified` header is when NZTA last changed the list. On 2 Jan 2027 that was 1 Jan, 10:30 pm NZDT. How often it changes hasn't been measured.
- Connector status is `Operative`, `Inoperative` or `Unknown`. There is no in-use status.
- Live in-use status: EECA says EVRoam can take it, but an undated EECA reply to an information request says no operators supplied it. EVRoam's own API needs an account, and its status values aren't documented publicly. ChargeNet and bp show availability in their own apps; no public API was found. TomTom sells an availability API; NZ coverage not checked.
