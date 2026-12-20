# Anthropic vs. Local Model Training (2026 Timeline)

A single-page interactive timeline mapping Anthropic&rsquo;s 2026 disclosures,
capability caps, independent tests, policy debates, and developer reports around
local and open-weight model training. Live at
[unashamedai.broadley.org.nz/claude-local-ai-timeline/](https://unashamedai.broadley.org.nz/claude-local-ai-timeline/).

## What it shows

- Nine chronological milestones (`01`&ndash;`09`) from February to December 20, 2026,
  colour-coded to separate **confirmed Anthropic actions**, **tests, CLI
  findings and policy**, and **community allegations and backlash**.
- An inline summary of the 189-session KernelBench Level 3 Opus 5.5 test
  (`-25%` GPU kernel pass rate, `+40-60%` session turns and time).
- A **What Is Confirmed / Where Evidence Is Mixed** bottom takeaway contrasting
  Anthropic&rsquo;s stated caps against unverified sabotage allegations and
  standard autonomous-agent failure modes.
- 19 clickable primary source links across Anthropic&rsquo;s Dec 18, 2026
  announcement, Reddit discussions (`r/LocalLLaMA`, `r/ClaudeAI`,
  `r/ClaudeCode`, `r/MachineLearning`, `r/artificial`), GitHub, Daring
  Fireball, and the draft U.S. SAFE AI Act PDF.
- Responsive layout: alternating two-column spine on desktop, single-column
  timeline on mobile.

## What it can touch

One static HTML file plus two local PNG assets (`img/icon.png` and
`img/og-image.png`). No JavaScript, no build step, no framework, no service
worker, no cookies, no `localStorage`.

- **Network:** one outbound stylesheet request to Google Fonts
  (`fonts.googleapis.com` / `fonts.gstatic.com`) for `Poppins` and
  `Lexend Deca`. If blocked, the page falls back to system fonts and works
  unchanged.
- **External links:** plain anchor tags (`target="_blank" rel="noopener noreferrer"`)
  opened only when a visitor clicks a source.

## What it does NOT do

No analytics, no tracking, no scripts, no forms, no cookies, and no hotlinked
third-party images.

## Social preview card

The `1200x630` Open Graph / X preview image at `img/og-image.png` is rendered
from [`scripts/claude-local-ai-timeline/og-card.html`](../../scripts/claude-local-ai-timeline/og-card.html)
using headless Chrome.

## Sources and caveats

- Confirmed dates and policy wording come directly from Anthropic&rsquo;s
  December 18, 2026 post, [*Expanding our safeguards on AI research*](https://www.anthropic.com/news/expanding-safeguards-ai-research).
- Community reports (Strata, Tintero, MITNC license, migration threads) reflect
  public Reddit/GitHub posts as of December 20, 2026 and are explicitly labelled
  as allegations or backlash where intent cannot be independently verified.
- The 189-session KernelBench test notes the author&rsquo;s own caveat that
  possible silent model fallback was not logged per turn.
