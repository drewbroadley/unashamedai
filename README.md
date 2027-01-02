# unashamedly AI-generated code

<!-- ░░░ THE BADGE WALL — real ones first, then we stopped pretending ░░░ -->

<!-- the ones that actually mean something -->
[![Security Audit](https://github.com/drewbroadley/unashamble-ai-generated-code/actions/workflows/security-audit.yml/badge.svg)](https://github.com/drewbroadley/unashamble-ai-generated-code/actions/workflows/security-audit.yml)
[![License](https://img.shields.io/github/license/drewbroadley/unashamble-ai-generated-code?color=brightgreen)](LICENSE)
[![Last Commit](https://img.shields.io/github/last-commit/drewbroadley/unashamble-ai-generated-code)](https://github.com/drewbroadley/unashamble-ai-generated-code/commits)
[![Manifest V3](https://img.shields.io/badge/Chrome-Manifest%20V3-4285F4?logo=googlechrome&logoColor=white)](https://developer.chrome.com/docs/extensions/mv3/intro/)
![pnpm](https://img.shields.io/badge/deps-pnpm-F69220?logo=pnpm&logoColor=white)
![uv](https://img.shields.io/badge/python-uv-DE5FE9?logo=python&logoColor=white)
![Built with AI](https://img.shields.io/badge/built%20by-an%20AI-7C3AED?logo=anthropic&logoColor=white)
![Vibes](https://img.shields.io/badge/network%20requests-zero-success)

<!-- the ones that mean nothing, proudly -->
![Vibes Passing](https://img.shields.io/badge/vibes-passing-ff69b4)
![Humans Involved](https://img.shields.io/badge/humans%20who%20typed%20the%20code-0-lightgrey)
![Asterisks](https://img.shields.io/badge/disclaimers-0%20asterisks-blueviolet)
![Shame](https://img.shields.io/badge/shame-not%20found-critical)
![Hand-reviewed every line](https://img.shields.io/badge/%22I%20reviewed%20every%20line%22-citation%20needed-yellow)
![Works on my machine](https://img.shields.io/badge/works%20on-my%20machine-success?logo=apple)
![Powered by](https://img.shields.io/badge/powered%20by-described%20it%20and%20hit%20enter-orange)
![Coffee](https://img.shields.io/badge/coffee%20to%20ship%20this-%E2%88%9E-6F4E37?logo=buymeacoffee&logoColor=white)
![Made with](https://img.shields.io/badge/made%20with-%E2%9D%A4%EF%B8%8F%20and%20a%20prompt-red)
![It's](https://img.shields.io/badge/honestly-kind%20of%20awesome-brightgreen)
![Buzzword](https://img.shields.io/badge/buzzword%20compliance-100%25-blue)
![TODO](https://img.shields.io/badge/TODO%20comments-the%20AI%20actually%20did%20them-9cf)
![Regret](https://img.shields.io/badge/regret-0%25-success)
![Stack Overflow](https://img.shields.io/badge/copied%20from%20Stack%20Overflow-allegedly%20not-orange?logo=stackoverflow)
![Sentient](https://img.shields.io/badge/sentient-not%20yet%20(probably)-black)
![Y2K](https://img.shields.io/badge/Y2K%20compliant-since%201999-9cf)
![Blockchain](https://img.shields.io/badge/blockchain-tastefully%20absent-2ea44f)
![Powered by Electricity](https://img.shields.io/badge/powered%20by-electricity-yellow)

<!-- ░░░ end of badge wall, the actual README begins ░░░ -->

Yep. The code in this repo was written by AI. On purpose. Out loud. No
apologies, no asterisks, no "but I reviewed every line by hand" disclaimer.

I had ideas, I described them, and an AI built them. The result is software that
actually works and that I actually use. That's the whole point — and honestly,
it's awesome.

So this is the place where I stop pretending otherwise. The name is the
disclaimer. If "an AI wrote this" is a dealbreaker for you, this repo is not
going to win you over. If you think that's the most exciting thing about it —
welcome, you're going to like it here.

## What's in here

### Chrome extensions

Two extensions that do the same stubborn thing — give you back a feed made of
**only** the people you actually chose to see — on two platforms that really,
really don't want you to:

- **[Facebook Feed: Only Friends & Follows](chrome-extensions/facebook-remove-anything-i-dont-follow/)**
  — strips your Facebook home feed down to friends, Pages/people you follow, and
  groups you're in. Kills Sponsored ads, "Suggested for you", "People you may
  know", and Reels. Facebook fights this hard with randomized class names and
  scrambled, decoy-laden "Sponsored" labels, so the extension reconstructs the
  real visible text from element geometry instead of trusting the DOM.

- **[LinkedIn Feed: Only 1st Connections & Follows](chrome-extensions/linkedin-remove-anything-i-dont-follow/)**
  — strips your LinkedIn home feed down to posts from your 1st-degree
  connections and accounts you actually follow. Everything else — promoted ads,
  "Suggested" posts, strangers, and posts that only showed up because someone
  liked or reposted them — gets hidden.

And one that watches a feed instead of pruning it:

- **[Facebook Group: Player Wanted Alerts](chrome-extensions/facebook-group-player-wanted-alerts/)**
  — watches a Facebook group's chronological feed for *new* "our team needs
  fill-in players tonight" posts and fires a sticky desktop notification with
  the kick-off time and how many players they're short. Only new posts, never a
  backlog: a seen-set, a first-run baseline, and an age gate that understands
  this group holds posts for admin approval. Refreshes itself in the background,
  with or without a tab open.

And one that does a chore YouTube makes you do one click at a time:

- **[YouTube: Clear Watch Later](chrome-extensions/youtube-clear-watch-later/)**
  — empties your Watch Later playlist in about a minute. YouTube's own
  "Remove from Watch later" request takes a *list* of removals but the page only
  ever sends one; the extension sends 500 per request, oldest first, and keeps a
  downloadable list of everything it removed. Honest about the trade-off: to
  sign those requests the way YouTube's page does, it reads your YouTube sign-in
  cookie inside the YouTube tab (never stored, never sent anywhere else).

### Web pages

Static pages, published from [`docs/`](docs/) to
[unashamedai.broadley.org.nz](https://unashamedai.broadley.org.nz):

- **[Anthropic vs. Local Model Training (2026 Timeline)](docs/claude-local-ai-timeline/)** —
  a 2026 timeline separating Anthropic’s confirmed capability caps, silent
  weakening disclosure, and upcoming LLM pretraining blocks from independent
  tests, CLI prompt notices, and developer sabotage claims, with 19 clickable
  primary sources and a `1200x630` link-preview card. One static HTML file, no
  JS, no build step, one outbound request (Google Fonts).
- **[Electorate vs Party (2026 Election)](docs/nz-2026-electorate-guide/)** —
  interactive MMP split-vote and candidate guide across all 71 New Zealand
  electorates (481 candidates and 7 major parties). Fill in one sentence (*“I am
  from `<city/town>` and I want to vote for `<candidate>` and the `<party>`
  party”*) to compare local candidates, party delivery records from *Promised vs
  Performed*, and 8-issue policy coverage side by side. One HTML file, zero
  outbound network requests.
- **[Lighthouses of New Zealand](docs/nz-lighthouses/)** — an animated night
  chart of 86 coastal lights, each sweeping or flashing to its published
  characteristic on one shared clock. No land is drawn: beams are ray-traced
  against the real coastline, so the country appears only where light strikes
  it. One HTML file, no build step, one outbound request (Google Fonts).
- **[Te Awa Kairangi Roadworks](docs/te-awa-kairangi-roadworks/)** — the
  weekly SH2 Melling / Te Wai Takamori o Te Awa Kairangi roadworks email for
  Lower Hutt, redrawn as an interactive map: every affected street coloured by
  what is happening and when, a week selector, and a "changes this week" view
  that diffs one email against the last. One HTML file, no build step, one
  outbound request (Google Fonts).
- **[Belmont & Kelson Roadworks](docs/sh2-belmont-kelson-roadworks/)** — the
  same idea for NZTA's Friday "Wellington region state highway roadworks"
  email, cut down to SH2 Western Hutt Road between Kelson and the Dowse
  interchange: each night's lane or full closure past Belmont Domain, Kennedy
  Good Bridge and Melling drawn on the actual carriageway, with a night-by-night
  strip per job and the Upper Hutt and regional notes listed alongside. One HTML
  file, no build step, one outbound request (Google Fonts).
- **[Average Speed Cameras NZ](docs/nz-average-speed-cameras/)** — all 19 NZTA
  average speed safety camera sites on one map, from Matakana Road to SH6
  Kingston. Each section is drawn along the real road with the 1st and 2nd
  camera tagged in your direction of travel (reversible) and the distance
  between them: NZTA's surveyed figure where it has one, the routed road
  distance where NZTA still says TBC. One HTML file, one outbound request
  (Google Fonts); the embedded map data is rebuilt by
  [`scripts/nz-average-speed-cameras/build_map.py`](scripts/nz-average-speed-cameras/build_map.py).
- **[Kiwi Businesses Going Under](docs/nz-insolvency-since-gfc/)** — New
  Zealand company liquidations from 2005 to August 2026, by year, sector and
  business size, counted in Isotype pictograms (one shopfront = 100 companies)
  and told like an in-flight magazine feature: who went under, how small they
  were, who sent them to court, and how it compares with 2009. One HTML file,
  no build step, one outbound request (Google Fonts).

Every Chrome extension also has a page on the site, at
`unashamedai.broadley.org.nz/<extension-folder>/`, restating its README in the
house style (generated by [`scripts/build-extension-pages.py`](scripts/build-extension-pages.py)).

### Mobile apps

- **[Weighting For Life](apps-mobile/weighting-for-life/)** — an iOS daily intake concept inspired by MacroFactor, stripped down to five numbers (**Carbs**, **Protein**, **Fat**, **Sugar**, **Salt**) with plain-English lookup against the [New Zealand Food Composition Database](https://www.foodcomposition.co.nz/), 1-tap routines, a heavy-exercise toggle, and an *"I ate too much"* button that gently rebalances tomorrow.

Each project has its own README with the full how-it-works writeup.

## Why say it this way

Because the interesting story isn't "a human or an AI wrote this." It's that
describing what you want and getting working software back is real now, and
pretending otherwise is just noise. These projects scratch real itches. They
run. They're built in the open with AI front and center. That's the experiment,
and it's a good one.

## License

See [LICENSE](LICENSE).
