# Leapmotor notes

Plain-English how-tos for the Leapmotor C10, written up from what other owners
have worked out. Live at
[unashamedai.broadley.org.nz/leapmotor/](https://unashamedai.broadley.org.nz/leapmotor/).

Unofficial. Not affiliated with, made by, or checked by Leapmotor.

## Pages

| Page | What it covers |
|------|----------------|
| [`index.html`](index.html) | The list of Leapmotor how-tos. |
| [`c10-change-wallpaper/`](c10-change-wallpaper/index.html) | Putting your own picture on the C10's centre-screen wallpaper, in 12 steps. |
| [`c10-soft-reset/`](c10-soft-reset/index.html) | Restarting the centre screen and driver's display from the steering wheel, in 5 steps. |
| [`c10-qdlink-iphone/`](c10-qdlink-iphone/index.html) | Mirroring an iPhone through QDLink, including where the car's Wi-Fi password is hidden, in 7 steps. |
| [`c10-warning-lights-after-12v/`](c10-warning-lights-after-12v/index.html) | Clearing the driver-assist warning lights that appear after the 12V battery has been disconnected, by recalibrating the steering sensor, in 5 steps. |
| [`c10-driver-fuse-box/`](c10-driver-fuse-box/index.html) | Getting to the cabin fuse box at the driver's end of the dashboard by taking off two clipped trim panels and three screws, in 8 steps. |

### Change the wallpaper (C10)

The C10 has no setting for using your own picture as the background. If the
**AutoKit** app (the companion app for Carlinkit CarPlay / Android Auto adapters)
is installed on the car's screen, its *Advanced settings › OEM icon selection ›
+* button opens Android's file browser. From there, a picture on a USB stick can
be opened full screen and sent to Android's own wallpaper setter with
*⋮ › Set as… › Wallpaper*.

Each step has a drawn diagram of the screen with the thing to tap highlighted.
The diagrams are simplified drawings, not screenshots.

### Soft reset the screens (C10)

Holding the voice-command button (top right of the right-hand steering-wheel
spoke) and pushing in the left-hand spoke's scroll wheel for 20 to 30 seconds
restarts the centre screen and the driver's display without turning the car off.
Nothing is erased. Works on the EV and REEV.

The diagrams show a right-hand-drive steering wheel and dashboard, drawn, not
photographed. The page warns up front that it works while driving but turns the
driver-assist safety features and the speedometer off until the restart finishes.

### Get your iPhone onto QDLink (C10)

QDLink is Leapmotor's phone-mirroring app on the C10. An iPhone connects with
Apple's built-in Screen Mirroring over the car's Wi-Fi, and the Wi-Fi name and
password are on the last page of QDLink's help (the **?** in the top-right
corner, then swipe across to the iOS page). The page covers the car side (steps
1–4) and the iPhone side (Settings › Wi-Fi, then Control Center › Screen
Mirroring).

The car screens and iPhone screens are drawn, not screenshots, and network and
device names in them are placeholders.

### Clear the warning lights after a 12V disconnect (C10)

After the 12V battery has been disconnected, the C10 can start with five
driver-assist warning lights on: a red steering wheel with a triangle, an amber
"Error" circle where the speed-limit sign goes, forward collision warning OFF,
lane departure warning OFF, and an amber speed-assist light. The steering sensor
has lost its stored centre point, and the features that rely on it switch off.
On the site author's car, regenerative braking, power-steering assistance and
the self-cancelling indicators stopped working too.

The page walks through checking the 12V clamps, turning the steering wheel full
left, full right and back to centre with the car on and parked, then driving
forward. It opens with a warning to do this before going out on the road:
automatic emergency braking probably isn't working while the lights are on, the
steering may be heavy, and steering that is still heavy afterwards means don't
drive.

The driver's display, warning icons, steering wheel, battery and road are drawn,
not photographed, and the icons are simplified.

### Get to the driver's side fuse box (C10)

The C10's cabin fuse box is at the driver's end of the dashboard, behind two
trim panels that are only visible with the door open. The end cover is held by
four clips and comes off with a plastic trim tool. Behind it, two screws in a
bracket at the lower left of the opening come out. Then, in the footwell under
the dashboard panel, a separate section of trim is held by one screw at its top
right and more clips; the fuse box is behind that.

The page opens with a warning to switch the car off and use a trim tool, since
levering with a screwdriver or pulling by hand risks snapping clips and marking
the interior. It covers refitting, and points to Leapmotor's owner's manual for
which fuse does what.

The dashboard end, panels, trim tool and fuse box are drawn, not photographed.
The drawings show a right-hand-drive car.

## What the pages can touch

They are static HTML files. No build step, no framework, no service worker, no
cookies, no `localStorage`.

- **Network:** one outbound request, to Google Fonts (`fonts.googleapis.com` /
  `fonts.gstatic.com`) for Poppins and Lexend Deca. If it's blocked the pages
  fall back to system fonts and work unchanged. Source videos and the owner's manual are plain links,
  **not embeds**, so nothing loads from YouTube unless you click one.
- **Link previews:** each guide's Open Graph and X tags point at its own
  `img/og-image.png`, a 1200×630 card built from the page's own drawings (the
  "Set as › Wallpaper" panel, the steering wheel with both buttons
  highlighted, QDLink's iOS help page with the Wi-Fi details highlighted, and
  the driver's display with the five warning lights on, and the end of the
  dashboard with a trim tool at the end cover). Only link-preview services (Slack, LinkedIn, Facebook, iMessage
  and so on) fetch them; the pages themselves never load them. To rebuild them
  after changing a drawing or a card's wording, run
  `python3 scripts/leapmotor/render_og.py` (needs Google Chrome). It pastes each
  page's drawings into `scripts/leapmotor/og-card.html` and screenshots it.
- **Data:** none. The pages read nothing from you and send nothing anywhere.

## What they do NOT do

No analytics, no tracking, no remote code, no embeds, no storage.

## Caveats

- **There's no undo for the wallpaper change.** The owner who shared the method
  says getting Leapmotor's original wallpapers back takes "a reset" (as of May
  2026), without saying which kind. The page says this before the first step and
  suggests trying the harmless soft reset before a factory reset. Whether a soft
  reset is enough is not known.
- The wallpaper method comes from a single video filmed on a car set to Spanish. The menu
  names on the page are English translations and may not match an
  English-language screen word for word.
- It depends on AutoKit already being installed. The page doesn't cover
  installing AutoKit, and Leapmotor says the original C10 platform doesn't support
  CarPlay or Android Auto natively.
- A software update could close the wallpaper route or reset the wallpaper.
- The soft reset steps come from a single video by a New Zealand reviewer. The
  "If it doesn't work" tips on that page are general advice, not from the video.
- The QDLink steps come from the site author's own C10 rather than a video. The
  QDLink screens are drawn from description, so the real layout may differ in
  detail; the key facts (the **?** top right, the iOS page being the last help
  page, and it showing the Wi-Fi name and password) are first-hand.

- The warning-light steps come from one occasion on the site author's own C10
  (December 2026, 12V battery off for about ten minutes). Turning the wheel
  lock to lock and then driving forward cleared the lights and brought back
  regenerative braking, power steering and the self-cancelling indicators. How
  far the car had to be driven wasn't recorded. It is the general steering-angle
  relearn used on many cars, not a published Leapmotor procedure.
- What each warning light means was read from the icons, not checked against
  Leapmotor's manual. The 12V battery drawing is generic; the page doesn't say
  where the C10's 12V battery is.
- If the lights have another cause (a blocked or faulty front camera, a real
  power-steering fault), the routine won't clear them. The page says so and
  points to a scan tool or the dealer.

- The fuse box steps come from the site author taking the panels off their own
  right-hand-drive C10 once. The page doesn't say which edge of the end cover to
  start from, because that wasn't recorded. Left-hand-drive cars haven't been
  tried. The footwell section and its screw are drawn from the author's
  description, not a photo, so the drawing shows roughly where to look rather
  than exactly what it looks like.
- The fuse box drawing is generic. It doesn't show the C10's real fuse layout,
  ratings or count, and the clip positions on the back of the end cover are
  approximate. The page says so on both drawings.
- The page doesn't list what each fuse does. It links Leapmotor's manual for
  that. The advice on reading a blown fuse and never fitting a higher rating is
  general, not Leapmotor-specific.
- Pulling trim off can break clips even with the right tool. Anyone not
  comfortable doing that should ask the dealer.

## Credits

Method found by Telegram user Wallas 630 and demonstrated by Juanlu de Toledo in
a YouTube Short (Spanish, 3 May 2026):
<https://www.youtube.com/shorts/PACgZIGd1wI>. The page explains the steps in its
own words; it doesn't reproduce the video's transcript or frames.

Soft reset shown by Jerry Pan (Pan Motoring, Auckland) in a YouTube Short
(27 June 2025): <https://www.youtube.com/shorts/Uau1eR-xmrQ>. Same approach: own
words, drawn diagrams, no transcript or frames.

QDLink iPhone steps worked out by the site author on their own C10.

Warning-light steps worked out on the site author's own C10 by talking the
problem through with Claude. The page links Leapmotor's owner's manual
(<https://www.leapmotor.net/docs/lpmiwebsiteenaulibraries/manuals/leapmotor-c10-hybrid-ev-my25-owners-manual.pdf>),
which says to contact an authorised dealer when a driver-assist fault light
stays on.

Fuse box steps worked out by the site author on their own C10 and drawn from
their photos. The same owner's manual gives the fuse box's location, says the
car should be powered off first, and says where the fuse clip is kept.

Built by Claude, described by a human.
