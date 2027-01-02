# Tummy Grumbles (iOS & web)

A food, tummy and poop diary that helps you spot which foods disagree with you. It's a sibling of [Weighting For Life](../weighting-for-life/): same food database and the same two-app layout, but no weight, calories or goals. Your host is Gus, a stomach with opinions.

## What's here

- **`index.html`**: the whole web app in one file. Open it in a browser. It works offline.
- **`ios/`**: the SwiftUI iPhone app (iOS 17+). Open `ios/TummyGrumbles.xcodeproj` in Xcode and press Run.

Both read the same triggers, wording and drawings from `ios/Sources/TummyGrumbles/Resources/tummy_data.json`.

## What it does

- **Today**: three buttons. *I ate* searches 2,904 NZ foods or takes your own words. *My tummy* has four moods, from happy chappy to volcanic, plus symptoms. *I pooped* has the seven Bristol Stool Chart types with sillier names. Tap any entry to fix or delete it.
- **Usuals**: foods you eat all the time, logged in one tap.
- **Line-up**: the suspects, each with a verdict and the numbers behind it. You can put any of them on the **naughty list**, and you'll be warned when you log a food that seems to contain it.
- **Review**: 14 days, 12 weeks or a year, and a plain summary for your GP or dietitian with the jokes taken out.
- **Demo**: a made-up person with a dairy problem. It's held in memory, never saved, and never mixed with your own log.

## How the line-up decides

1. Each food is tagged with likely triggers, guessed from its name (18 of them: gluten, dairy, egg, onion and garlic, caffeine and so on). You can correct the tags before saving.
2. Foods logged within 45 minutes of the first one count as one meal.
3. A meal counts only if there's a tummy or poop check-in inside the time window after it (4, 8 or 24 hours). Silence isn't treated as good news, so log happy tummies too.
4. **Trouble** is a grumpy or volcanic tummy, or poop type 1, 2, 6 or 7.
5. For each trigger it compares how often trouble followed meals **with** it and meals **without** it.

| Verdict | Needs |
| --- | --- |
| Prime suspect | 5+ meals with it, 3+ followed by trouble, a clear gap, and under a 1% chance of a split that lopsided by luck |
| Looking shifty | 2+ followed by trouble, a smaller gap, under an 8% chance |
| Looks innocent | 5+ meals with it and little or no gap |
| No solid proof | Anything in between |
| Need more clues | Fewer than 3 meals with it, or fewer than 3 without |

The chance figure is a one-sided Fisher's exact test. If a suspect nearly always turns up alongside another one (caffeine with dairy, in a flat white), the app says it may just be in bad company.

## Honest caveats

- **It isn't a medical device and can't diagnose anything.** It finds patterns in what you chose to log.
- **It will sometimes accuse the innocent.** It checks up to 18 triggers at once. In simulated four-week logs where food had no effect at all, about 1 in 20 still produced a false prime suspect, and over 4 in 10 produced a "looking shifty".
- **Slow reactions are harder to catch.** With the 24-hour window every meal overlaps the next few, so it takes much longer to find anything.
- **Trigger tags are guesses from names.** They don't know the recipe. With an allergy, trust the packet, not this app.
- **Stress, illness, hormones, sleep and medicine aren't tracked**, and any of them can be the real culprit.
- Swelling, trouble breathing and blood in poop bring up plain safety advice with NZ numbers (111, and Healthline on 0800 611 116). If you're outside New Zealand, those numbers are wrong for you.

## What it touches

- **Zero network requests.** No accounts, analytics, tracking, or third-party code, in either app.
- **Web**: reads and writes `localStorage["tummy-grumbles:v1"]`. If it finds a log it can't read, it copies it to `tummy-grumbles:v1:unreadable` first. It writes to the clipboard only when you tap a copy button. Anyone who can use your browser profile can read the log, and clearing site data deletes it.
- **iPhone**: reads and writes `tummy-grumbles-v1.json` in the app's own Documents folder, which your phone's normal backups include. It asks for no permissions. An unreadable file is renamed and kept, not overwritten. Sharing happens only when you tap a share button.
- The log isn't encrypted beyond what your device does already.

Backups from either app restore in the other.

## Changing things

```bash
# After editing tummy_data.json or the food database, copy them into the web app
python3 tools/build-web.py

# Check the food guessing, line-up, saving, demo and backups (on a Mac)
cd ios && swift run TummyGrumblesVerify
```

The line-up is written twice, in the `core` script of `index.html` and in `ios/Sources/TummyGrumbles/Services/Detective.swift`. Change both. `swift run TummyGrumblesVerify --json` prints the Swift results so they can be compared with the web version.

Food data: [New Zealand Food Composition Database](https://www.foodcomposition.co.nz/), NZ FOODfiles 2024, the same file as Weighting For Life.
