# Volusia Beach Info — Project Conventions

## What This Project Is

A multi-platform application showing real-time beach access ramp status, tide data, and water temperature for Volusia County, Florida. See `REQUIREMENTS.md` for the full specification.

## Repository Structure

```
api/          → Go API service + data ingester (the backend)
web/          → Vanilla HTML/JS + Tailwind website (served by the API)
apple/        → Xcode workspace: iOS, watchOS, tvOS targets + shared Swift package
trmnl/        → TRMNL e-ink display Liquid template
```

The site is served at `https://beach.donwb.com` (custom domain declared in `.do/app.yaml`), and everything in this repo points there as of 2026-08-15 — Apple apps, TRMNL templates, CI, and the cam restreamer. The DigitalOcean default hostname `beach-ramp-status-kff7g.ondigitalocean.app` still resolves, but nothing should depend on it. **The TRMNL polling URLs live in the TRMNL plugin settings, not in `trmnl/*.html`** — the URLs in those templates are comments, so changing them here does not change what the devices fetch.

## Go (API + Ingester)

- Go 1.22+
- Use `internal/` for all non-exported packages
- Entry point: `api/cmd/server/main.go`
- HTTP framework: Echo v4
- Use structured logging (slog or zerolog), never fmt.Println in production code
- All configuration via environment variables — never hardcode URLs, credentials, or station IDs
- Error handling: always wrap errors with context (`fmt.Errorf("fetching ramps: %w", err)`)
- Tests: table-driven tests, use `testify` for assertions
- Naming: use standard Go conventions (camelCase unexported, PascalCase exported)
- Database queries: use `pgx` directly or `sqlc` for type-safe queries — no heavy ORMs
- Run `go vet` and `staticcheck` before committing
- API versioning: v1 endpoints (`/rampstatus`, `/tides`, `/ramps`) are legacy (the Tidbyt that required them is retired) — keep them stable unless there's a reason not to. New work goes on `/api/v2/*` endpoints.

## Website (Vanilla + Tailwind)

- No frameworks — plain HTML, CSS, JavaScript
- Tailwind CSS via CDN or built stylesheet
- Single `index.html` served by the Go API at `/`
- JavaScript in `app.js` — vanilla ES modules, no build step required
- Mobile-first responsive design
- Support dark mode via `prefers-color-scheme` + manual toggle
- All API calls go to relative paths (`/api/v2/ramps`, not absolute URLs)

## Swift (iOS / watchOS / tvOS)

- SwiftUI only — no UIKit
- Minimum targets: iOS 18, watchOS 11, tvOS 18 (per-target deployment settings in the Xcode project; `BeachStatus/Package.swift` declares the same floors)
- Swift 5.9+
- Shared Swift package `BeachStatus/` contains: Models, Networking, Utilities
- All three app targets depend on the shared package — no duplicated model or networking code
- MVVM architecture
- Networking: async/await with URLSession, no third-party HTTP libraries
- Local caching: SwiftData
- Use SF Symbols for icons
- Previews: every view should have a working Xcode preview with mock data

## Apple Releases

- **`make flight`** — bumps the build number, archives iOS + tvOS Release, and uploads
  both to TestFlight. `make flight ARGS="--only ios"` (or `tvos`) for one platform;
  `make flight-check` archives without uploading. Implementation: the **shared `flight`
  tool** (`~/dev/flight`, symlinked at `~/bin/flight`) — the one flight process for all
  of Don's Apple apps. This repo contributes only `flight.conf` and
  `apple/scripts/flight-preflight.sh` (the hostname tripwire); change the process in
  the tool, never here.
- **Flighting is deliberately outside the commit/push/test loop** — it is bandwidth-heavy
  and account-bound. Never flight as a side effect of finishing work. An agent flights
  **only when Don asks for it or a dispatch says to** (2026-09-25: headless dispatch;
  `.claude/settings.json` allows the flight commands so the run isn't blocked). Run
  `make flight ARGS="--yes"`, commit the `Version.xcconfig` bump, and report the build number.
- **`apple/BeachRamp/Config/Version.xcconfig` is the single source of truth** for
  `MARKETING_VERSION`, `CURRENT_PROJECT_VERSION`, the display name, and the
  export-compliance key. It is the project-level base configuration, so every target
  inherits it. **Never re-declare those settings on an individual target** — a per-target
  value silently wins and the build bump becomes a no-op for that target.
- **One App Store Connect record, one bundle ID.** The iOS and tvOS app targets both build
  as `com.donwb.BeachRampTV`; that shared identifier is what lets a single ASC record carry
  both platforms. The watch app is `com.donwb.BeachRampTV.watchkitapp`. The "TV" in the
  identifier is historical and deliberate: the surviving ASC record ("Beach Ramp Status",
  Apple ID 6761724123) had already taken a build, which permanently freezes its bundle ID,
  so the project moved to the record rather than gambling the reserved app name on a
  delete-and-recreate. Bundle IDs are never user-visible. The product name is **"Volusia Beach Info"** —
  the ASC listing, the website, the in-app wordmark on every platform, and the docs.
  The one exception is the home-screen icon label
  (`INFOPLIST_KEY_CFBundleDisplayName = Beach Info`), shortened because iOS truncates
  icon labels past ~12 characters. Never reintroduce "Beach Ramp Status" or
  "Beach Ramps" as a user-facing name.
- **The watch app rides inside the iOS archive** (re-embedded 2026-10-02 after being left
  out of 1.0): "Embed Watch Content" on the iOS target copies it to `Watch/`, and the watch
  app in turn embeds `BeachRampWatchWidgetsExtension` (`com.donwb.BeachRampTV.watchkitapp.widgets`).
  There is no separate watchOS flight platform — `flight` ships it with iOS. If the watch
  app is ever missing from a phone, check the archive's `Watch/` directory first.
- **Shared schemes are committed** at `BeachRamp.xcodeproj/xcshareddata/xcschemes/`.
  Without them `xcodebuild -scheme` is not reproducible across machines.
- **Auth: an App Store Connect API key (Admin) plus a local Apple Distribution cert**,
  configured once per machine in `~/.config/appstore/asc.env` — setup runbook in
  `~/dev/flight/README.md`, `flight doctor` checks it. Without it, flight falls back to
  Xcode's signed-in Apple ID session, which expires: the 9/19 flight died at CodeSign
  on exactly that. A non-Admin key without a local distribution cert fails at export
  with "Cloud signing permission error / No signing certificate iOS Distribution found".
  Stale-session symptoms are misleading ("Failed to Use Accounts", keychain "missing
  Xcode-Username"), and **Xcode's Accounts pane lies** — it shows signed-in while dead;
  the fix is remove + re-add the Apple ID with 2FA, **at the Mac**. Recovery is cheap
  either way — the archive survives: `make flight ARGS="--no-bump --yes"`.
- **Hostname tripwire** (`apple/scripts/flight-preflight.sh`): flight refuses (with a
  confirm) if `APIClient.swift` still points at the `ondigitalocean.app` hostname
  instead of `beach.donwb.com`.
- **iOS flights need Xcode 27.1+ (iPhone Duo, 2026-10-23).** A binary linked against an
  older SDK runs on the Duo in compatibility mode (black status strip, not edge-to-edge),
  so iOS ships from the 27.1 release Xcode. On the Studio it sits beside 26.3 as
  `/Applications/Xcode copy.app` with `xcode-select` left on 26.3 — flight calls plain
  `xcodebuild`, so point it there per run:
  `DEVELOPER_DIR="/Applications/Xcode copy.app/Contents/Developer" make flight ARGS="--only ios --yes"`.
  The fold code (`Views/Board/FoldSeam.swift`) is gated on
  `canImport(SwiftUICore, _version: 8.0.85)` so 26.3 still builds (compiled out).
- **Signing from a background shell (2026-12-16).** If an archive fails at
  CodeSign with `errSecInternalComponent`, check whether the login keychain is
  unlocked in that session. On this Studio a background shell could see the
  certificates but could not prompt. Running the same flight from the logged-in
  console's Terminal succeeded. If the build number was already bumped, use
  `--no-bump --yes` with the Xcode override above. Check both upload logs first
  and add `--only` for the remaining platform if one already succeeded.
- **iPhone Duo layout.** Closed (466×678, compact) gets the iPhone board; open as a book
  (951×669 incl. an 84pt system strip, regular) gets the iPad landscape board with both
  splits on the hinge at x=475 (`FoldSeam`: the `.division` reserved region, else the
  screen midline once `onHingeChange` reports open); rotated open (669×951) gets the iPad
  portrait column. The iPad ramp detail panel clamps to the screen. Verify with
  `--layout-probe` (DEBUG; logs size classes, insets, reserved regions, hinge). Poses can
  only be changed in Xcode's Device Hub — `simctl` has no fold control — and screenshots
  need `simctl io <dev> screenshot --display=<uuid>` (`simctl io <dev> enumerate`: the
  outer screen is 1398×2034 px, the inner 2007×2853). Use a dedicated sim
  ("iPhone Duo (Beach)"), not the shared "iPhone Duo" other repos drive. Cross-app
  playbook (toolchain, sim gotchas, measured geometry, audit checklist) lives with the
  release tool: `~/dev/flight/IPHONE-DUO.md`.

## Database

- PostgreSQL 16+ (raised from 15 on 2026-08-18: the page_views exclude_ip filter
  uses `pg_input_is_valid`, which is 16+. Dev docker runs 16, prod RDS runs 17.)
- Migrations in `api/migrations/` as numbered SQL files (e.g., `001_create_ramp_status.up.sql`)
- Always provide both up and down migrations
- Primary table: `ramp_status` — upsert on `access_id`
- History table: `ramp_status_history` — append-only log of status changes
- Settings table: `settings` — key-value store for runtime config (e.g., `video_stream_url`)
- Use `TIMESTAMPTZ` for all timestamps
- Connection via `DATABASE_URL` environment variable

## Tide stations

- **One station, oceanside (2026-12-06, params v10).** The prediction model and every
  tide a user sees both run on `8721120`, Daytona Beach Shores (Sunglow Pier).
  `NOAA_TIDE_STATION` is the model's and `NOAA_DISPLAY_TIDE_STATION` what anyone *sees*;
  they stay separate variables so the model can never drag the displayed tides onto a
  gauge again. **Never show users a river or inlet gauge, and don't train on one.**
- **Why:** until 12/6 prod's model ran on `8721164` "New Smyrna Beach", which sits in the
  Indian River North: highs ~57 min behind the beach and ~1.4 ft lower (ocean ≈ 1.04 ×
  river + 1.39 ft). Ponce Inlet South `8721147` is an inlet gauge, ~25 min behind. A New
  Smyrna reader caught the hour by email on 11/29 (Surfline made the same mistake with
  "Ponce Inlet Inside" for years); step 1 that day moved what users see, step 2 on 12/6
  moved the model. The trigger for step 2: 12/6 warned "could keep it closed until ~11am"
  for a river-clock 6:39am high that had peaked on the beach at 5:51.
- **Learned vs. hand-measured.** Thresholds, leads, lags and the hard cutoffs are learned
  on whatever station is configured and follow it automatically. The timing rules in
  `outlook.go` do not: they were measured by hand on a station's clock and were all
  re-measured on the ocean clock 12/6 (walk-forward May–Dec, `assess_test.go`). Against
  the ocean high the county closes ~1.2–1.6h ahead and reopens ~1.5–2.2h after (on the
  river gauge it looked like 2h ahead, 50 min after). Current values, old river-clock
  values in brackets:
  - `earlyHighCutoff` 100 min [45]: a high more than that before the open no longer holds it
  - `likelyHoldReach` 2h45 [4h]; `eveningReach` 95 min [2.5h]; `eveningReachClockHour` 8pm [9pm]
  - at-open reopen quote: later of high + 3h (or the ramp's lag) and open + 2.5h
    (`openLateMinLag`, `openHoldFloor`), one rule for the pre-open warning and a closure
    posted at the open [high + 2h, or high + 4.5h for a high before the open]
  - midday reopen: high + lag + 30 min, **no longer capped by the falling-limb mirror**
    (on the ocean curve the mirror is early: 38% of quotes >30 min early vs 18%)
  - `lateHighReach` 3.5h: a closure for a high that close to the day's end "may stay
    closed for the day" [fell out of the mirror landing past the close]
  - `surgeReopenLag` 4.5h [3.5h]; training window 6am–7pm [7am–8pm]
  - `hysteresisFt` 0.35 [0.3] (9am false "likely" days 147 → 98); the mid-range zone is
    now a fraction of the way from hard-open to hard-close (`midRangeFrac`), not 2.4 ft
  **Dated bullets under Prediction below quote the river-clock numbers of their day;
  this list and the comments in `outlook.go` are current.**
- **Ocean vs. river, same data, each with its own constants** (27 ramps, May 1–Dec 5):
  peak misses 46 → 39 and grade score 0.910 → 0.915; 9am outlook 0.905 → 0.907, 1pm
  0.926 → 0.932; reopen quote error 1.29 → 1.13h (>90 min late 21% → 16%); pre-open
  warning caught 772 → 778 of 913 held mornings but flagged 1171 → 1256 (precision 0.66
  → 0.62, the extra flags are summer; the "possible" gate below then took it to 0.74). It is a better clock, not a different model:
  **12/6 itself would still have been warned** ("until ~9:30am" instead of "~11am") —
  off-season, a high about an hour before a sunrise open has held most ramps.
- **Params know their station.** The blob records `station`; serving refuses one learned
  on another station (`predict.LoadParams` → the outlook errors rather than serve
  confidently wrong numbers) and the trainer retrains at boot, retrying every 2 min. So
  changing `NOAA_TIDE_STATION` costs a minute of no outlook, then heals. The server logs
  a warning at boot if the model station isn't `8721120`, because the hand-measured
  timing rules would be on the wrong clock.
- Env values set in the live spec beat the repo file (the March 2026 switch to `8721147`
  never reached prod for that reason). Check the live spec, not `.do/app.yaml`.
- `TidePrediction.DisplayTime` / `namedAt` (the 11/29 stopgap that named a river-clock
  high by its beach time) remain as a backstop and are inert while the two stations match.

## Prediction ("Outlook")

- `api/internal/predict` learns per-ramp tide-closure behavior from `ramp_status_history`
  joined to NOAA high-tide peaks: a nightly trainer (03:30 ET, plus boot when stale)
  persists per-ramp threshold/lead/lag/close-rate to the `prediction_params` settings key
  (inspect: `GET /api/v2/admin/prediction/params`).
  `GET /api/v2/admin/prediction/scorecard?date=YYYY-MM-DD` (default yesterday ET) grades a
  past day: each daytime peak replayed through the risk rules vs. actual closures —
  outcomes hit/covered/miss/false_alarm/hedged/quiet, plus window-hit accuracy. Caveat:
  it grades with current params, which already include the graded day's history. `GET /api/v2/outlook` (bulk, 10-min
  TTL cache) and `/api/v2/ramps/:id/outlook` serve risk + **server-built casual copy** —
  clients must render the strings verbatim, never compute their own predictions. Copy
  rules: approximate clock times only — rounded to the half hour and hedged with
  "around"/"by"/"~" ("possible around 1:30pm"), never minute-precise promises; a tide
  closure is always **"possible"** — never "likely" or "will", the county's call is
  genuinely theirs; **every string names the reason** (tide / end of day / overnight) so a
  reader is never told "closure possible" with no cause. The `short` field is the compact
  board-card hint.
- **Stale county data is quarantined from labeling (2026-08-26, params v6).** The county
  sometimes forgets to flip the board (8/26: eight ramps stood in the overnight
  "CLOSED - CLEARED FOR TURTLES" past noon, through a real 2.2 ft peak). `predict/stale.go`:
  a blocking status still standing **2 hours past the posted open** marks that ramp's ET day
  stale — the overnight turtle status that never flipped, and day 2+ of a
  "CLOSED FOR HIGH TIDE" episode spanning past the next open (which also bounds
  `labelPeaks`' otherwise unbounded `during` clause). The 2h grace is deliberate: real
  history has routine ~9:45am late opens that must not be quarantined. Stale days drop out
  of peak labeling everywhere — training pools, the persistence prior (`Known=false`,
  never "stayed open"), and the scorecard, which grades them `stale` (own summary counter,
  outside `graded` and the rates). Note the exact-string tide match means a stuck turtle
  day never created a false *closure* — the quarantine removes false *open* evidence.
  Manual backstop: `prediction_excluded_days` settings key (JSON array of ET dates,
  county-wide) via `POST /api/v2/admin/settings` — for clerical days the heuristic misses.
- **Salty is the site voice** (2026-12-15). The surf read in
  `predict/voice.go` and optional city `aside` in `predict/salty.go` use five lines
  per condition. The Eastern date and daypart (morning before 11, midday before
  4, then evening) rotate them consistently across devices, including weekly
  Saturday visits. Keep the voice dry and local. Save Flagler Ave for NSB.
  Don chose one voice for its dry local humor. There is no personality setting. The weekend headline rotates only for two
  great days. Web-only tide, water and wind asides live in `web/js/views/stat.js`.
  The existing all-open headline and quiet detail still rotate independently.
  Closure facts, times, confidence, stale warnings and NWS risk stay literal.
  The aside is separate from verdict text so clients can omit it when space
  is tight or a status has changed. No extra network or database reads.
  `TestVoicePoolsFitTheirSlots` and `TestSaltyRotation` check the surf (52),
  headline (28) and aside (40) character budgets.
- **This line always looks forward** — it predicts the next thing that will happen and is
  never a place to report what already did (the since line does that). Every hour of the
  clock has an answer: overnight and pre-open → "opens around 8am"; tide risk live → the
  tide copy; otherwise → the day's close.
- **`risk` grades the tide, conditioned by the sea state — nothing else.**
  `none`/`possible`/`likely` are read that way by `backtest_test.go` and the scorecard,
  so no other feature may borrow them.
  `closed_now` (shut right now — tide or overnight, carries a reopen label) and
  `scheduled` (the only closure coming is the day ending) are factual states, not
  gambles. `reason` says which: `high_tide`, `end_of_day`, `overnight`.
- **The wave model (2026-08-18) shifts thresholds, asymmetrically.** The same tide peak
  closes ramps under a wind swell and passes quietly over a flat ocean, so training
  learns a county-wide calm/rough regime split from NDBC buoy WVHT (`trainWaveParams`:
  boundary + threshold shift per side, chosen jointly by a closed-form scan that weights
  a missed closure double a false alarm, mirroring the outcome taxonomy). Serving reads
  the latest `wave_observations` row (ignored past 6h — buoy adrift = tide-only) and
  applies one county-wide shift in `riskForPeak`. Three deliberate asymmetries: the hard
  cutoffs never move (extreme tides close ramps whatever the surf); a swell widens the
  `possible` band downward but **never promotes to `likely`** (only tide evidence
  promises); nil anywhere — no data, unlearned params, kill switch — reproduces the
  tide-only engine exactly. `PREDICT_WAVES_ENABLED=false` is the serve-side kill switch.
  **Period-aware since 2026-08-23:** a dominant period ≥ 10 s (`longPeriodS`, `wave.go`)
  counts as rough whatever the height — 2026-08-22 was the case study (1.3 ft all day,
  period 4 s → 14 s at 10am, four NS ramps closed under a height-only "calm" read).
  Serve path, scorecard, and the weekend marine forecast (`MaxPeriodSBetween`) all use
  `waveShiftFor`; the `surf.regime` echo says `rough` for it. Backtest: +6 closure days
  caught, −20 quiet days, monotonic across 9–12 s. **Fallback plan (Don):** if a week of
  scorecards shows over-hedging, the next variant to try is "long period only
  *disqualifies* calm" (shift 0, measured +3 / −7) — not a rollback to height-only.
  The outlook echoes what it saw in a `surf` block (height, period, regime); the
  scorecard annotates every graded peak with the nearest observation.
- **`wave_observations` is the canonical wave series** (buoy-timestamped, unique per
  station+time, all writers idempotent): the conditions logger dual-writes each 30-min
  observation, and the nightly trainer self-heals from NDBC — the realtime2 window
  (45 days) plus monthly/yearly stdmet archives back to the start of ramp history
  (`conditions.BackfillWaves`, a no-op once populated). Backtest fixture:
  `testdata/waves.json`, regenerated by `cmd/gen-waves-fixture`.
- **www.ndbc.noaa.gov hard-blocks datacenter IPs** — 403 for every user agent from
  DigitalOcean egress (verified 2026-08-18 from the cam-relay droplet; residential IPs
  are fine, which is why local dev never sees it). Every NDBC fetch path therefore
  falls back to NOAA CoastWatch's ERDDAP mirror (`cwwcNDBCMet`, `conditions/erddap.go`)
  — same buoy data, ~30-min lag, full history. CoastWatch in turn tarpits the app's
  own egress IP, so **prod's wave data routes through the cam-relay droplet's Caddy**
  (`NDBC_ERDDAP_URL` → `cams.donwb.com/erddap/*`) — the prediction model depends on
  camera infrastructure. Full pipeline, evidence, and runbook: `docs/WAVE-DATA.md`.
  Don't "simplify" the fallback away, and don't debug missing prod wave data by
  fetching NDBC from a home machine — it will work there and prove nothing.
- **The water-level anomaly ("surge", 2026-09-25, params v7) — the model reads the water
  that arrives, not just the moon's prediction.** `predict/surge.go`: hourly
  observed-minus-predicted residuals at the two CO-OPS gauges bracketing Volusia (Trident
  Pier 8721604, Mayport 8720218 — the county has no observing gauge; 8721164 is
  prediction-only), each read as a trailing-12h deviation from its own learned baseline
  (`Params.Surge.BaselineFt`, the gauge's median; Trident runs ~+0.5 ft on a normal day)
  and averaged. `withSurge` raises every predicted extreme by it: past peaks by the
  anomaly observed then, future ones by today's reading decayed 25%/day (measured
  autocorrelation 0.8 / 0.5 / 0.35 at 1/2/3 days). **Training learns thresholds, hard
  cutoffs, and the wave/persistence pools on these effective heights**, so serving must
  apply the same adjustment everywhere a height is compared — outlook, weekend, scorecard,
  and the prior-day labels. Unlike the waves this is tide evidence, so it may promote to
  `likely` and cross the hard cutoffs; below-normal water counts **half**
  (`surgeDownFactor`) because August showed the county closing anyway on low-water days.
  Payload: NOAA's own predicted numbers stay in `tide`; the anomaly applied echoes as
  `surge {anomaly_ft, observed_at, stations}`; scorecard grades carry `surge_ft`.
  Backtest (`TestBacktestSurgeCounty`, 27 ramps, walk-forward May–Sep; numbers from the river gauge of the day, the ocean station re-measured the same shape, 112 → 26):
  misses 111 → 21, likely precision 0.59 → 0.74, better grade score every month,
  September misses 28 → 4. It also absorbs much of what the persistence prior was
  proxying (high water persists for days). Needs the county-wide pool — on the six-ramp
  summer fixture it soaks up the storm days that teach the rough-water drop.
  `PREDICT_WATER_LEVEL_ENABLED=false` turns it off in training *and* serving (thresholds
  change units), and the trainer retrains at boot when stored params disagree with the
  switch. Gauge outages degrade to normal-water (predicted heights), never an error.
- **Evening highs close ramps before the beach clears (2026-09-25).** The county pulls
  drivers off ahead of a high that peaks *after* the day's close — 3–6pm closures for
  8–9pm highs — so serving (outlook, weekend, scorecard) keeps a peak in play through
  the learned close + `eveningReach` (2.5h on the river clock of the day, 95 min on the ocean clock now; closure-before-close rate by offset:
  +1h 38%, +2h 21%, +2.5h 6%, +3h 0%). Such a peak is capped at `possible`
  (`eveningRisk` — county-posted tide closure vs. just clearing early is a coin-flip),
  its window and quoted time anchor on the close minus the ramp's lead, and its copy says
  "Could close early for the ~8:30pm high tide". **Training deliberately keeps the fixed
  7am–8pm window** (`tidePeaks`; 6am–7pm on the ocean clock): evening labels read "stayed open" when the beach simply
  cleared first, and including them dragged thresholds to the top of the range (NS-106
  3.17 → 3.87). A taper past the reach was tried and over-hedged. Day-level walk-forward:
  9am misses 157 → 38, 2pm 132 → 39. High water stretches the reach 30 min per foot of
  anomaly (`eveningSurgeReachPerFt`; 9/26: 4–5pm closures for a 9:23pm high at +1.0 ft).
- **Highs around the morning open (2026-09-26; river-clock numbers, see Tide stations for today's).** Highs peaking within ~45 min before
  to after the open keep 34–48% of ramps shut at it (the county posts the closure at the
  open); a high 1h+ before the open, 1–7% (`earlyHighCutoff`). Pre-open, the outlook now
  runs the day's risk and, when the riskiest high's closure would already be under way at
  the open (`heldAtOpen`), says "Opens around 8am, but the ~9am high tide could keep it
  closed until ~11am" — risk stays the factual `closed_now/overnight`; the city line hedges
  the open too. Quoted reopen: peak + max(lag, 2h), or peak + 4.5h for a high before the
  open; closures the county posts at the open *after* the peak get peak + 4.5h
  (`postedAtOpenReopen`) instead of the low-tide fallback that ran ~5h off. Walk-forward:
  64% of held-at-open mornings caught (0% before), 42% of flags held.
- **The pre-open "possible" gate (2026-12-06, params v11, `predict/openhold.go`).** A
  "possible" high around the open earned the "could keep it closed" warning 73–79% of the
  time in fall and winter and 6% in summer (17 of 264 flagged ramp-mornings). The reason
  isn't modeled, so nothing is hard-coded by month: the trainer measures the trailing 21
  days — ramp-mornings with a "possible" high in the hold window, and how many stood
  tide-closed 20 min after the open — into `open_hold {possible_rate, n_samples}`, and
  serving drops the warning for "possible" highs while the rate is under 0.25
  (`openHoldMinRate`). Fewer than 20 such mornings = unknown = warn as before (the normal
  state Oct–Dec, when nearly every flagged high is "likely"). "Likely" highs and
  high-water mornings are never gated. Walk-forward May–Dec: warnings 1256 → 1037 for 9
  fewer held mornings caught (778 → 769 of 913), precision 0.62 → 0.74. **It does not
  touch a morning like 12/6** (off-season, "likely", a rule that has been right four
  times in five).
- **High-water reopen floor (2026-09-26).** The reopen estimate (`reopenEstimate`) mirrors the
  closure around the peak; on 1 ft-water mornings the county held closures posted at the 8am
  open ~3–4.5h past the peak while the mirror said ~1h (9/24–26). `highWaterReopen`: anomaly
  ≥ `surgeReopenFt` (0.9) → reopen no earlier than peak + 3.5h (4.5h on the ocean clock). Walk-forward over every
  May–Sep closure: error 1.38 → 1.30h, "said open >30 min too early" 12% → 10% (Sep 24–26:
  50% → 25%); ordinary days untouched. Which ramps stay shut all day is not predictable from
  yesterday — a "stayed closed yesterday" rule produced ~100 false all-day calls and was dropped
  (storm water and far-from-any-high closures do predict it — see the fall review below). Inside a
  tide episode "CLOSED - CLEARED FOR TURTLES" is not a reopen (`closureEvents` skips it: the
  county flips to it and back, or passes through it on the way to OPEN).
- **Fall review (2026-11-12, params v8; timings quoted on the river clock of the day) — King Tide season graded end to end.** Peak calls
  held up (1 miss in ~1,550 graded ramp-peaks, Sep 15–Nov 11); the *served story* was wrong on the days people asked.
  Five changes, each walk-forward measured (numbers in the code comments; regression floors in
  `TestBacktestKingTideFall`): (1) **plain `CLOSED` standing at open + 2h quarantines that
  ramp-day** like the stuck turtle status — whole-beach shutdowns and ramps out of service for
  weeks (DBS-067, DBS-076, DB-051) were ~600 ramp-days labeled "stayed open" through 3 ft
  highs, faking false alarms and inflating thresholds/the open-yesterday prior ("likely"
  precision 0.86 → 0.99 for the fall); (2) **pre-open hold**: a *likely* high up to 4h after
  the open (`likelyHoldReach`), or water ≥ 0.8 ft over normal at dawn (`highWaterHoldFt`),
  warns "could keep it closed" — fall held-at-open mornings caught 288 → 516 of 596 at 0.89
  precision; (3) **"may stay closed for the day"** on storm water (≥ 1.2 ft, or ≥ 0.9 ft with
  ≥ 5 ft seas — essentially one nor'easter, 10/25–28, so the bars sit above 9/25) and for any
  closure posted with no high within 4h (296/324 ran to the close) — reopens promised but never
  delivered 240 → 80; (4) **midday reopen = peak + learned lag + 30 min** (`lagReopen`, never
  later than the falling-limb mirror): the county closes ~2h ahead but reopens ~50 min after,
  so the symmetric mirror ran 1.4h late — error 1.83 → 1.20h; (5) **evening reach floored at
  9pm ET** (`eveningReachClockHour`): off-season the beach clears at a ~5pm sunset and the
  county still closes ahead of 8–8:45pm highs. Copy follow-ups: a pre-open hold on the water alone (the day's high hours off) says "high water could keep it closed" with no reopen time — it had named the ~4pm high at dawn on 10/19–21; the city at-risk clause names the high the ramp rows hang on ("could still shut as the tide drops" past it), never just the next high on the chart ("the ~11pm high" at 10am off-season). Tools: `assess_test.go` (build tag `assess`)
  + `scripts/predict-assess.py`; fixtures now run through 11/11 and the levels generator
  extends rather than rebuilds. **Open, deliberately unfitted:** November "possible" highs
  held 55/57 ramp-mornings (post-storm beach? only 11 days of evidence; a 45–60-day threshold
  window was neutral overall); summer pre-open "possible" flags are ~8% precise.
- **The end-of-day close is learned, not posted.** The county clears the beach before the
  posted time — turtle-season 7pm has been running ~6:30 — so the trainer learns the
  median offset from history into `day_close_offset_min` and `buildSchedule` applies it
  (clamped to ±90 min). Never hard-code a close time; the posted hours live in
  `postedHours` and the offset corrects them. **The season you're in uses its trailing
  two weeks** (`day_close_offset_by_season`, params v9, 2026-11-29): the offset drifts
  even within a season (off-season cleared ~45 min early in March–April, ~15 in
  November), and the pooled median, mostly turtle months, had the November close at
  4:30 when the county cleared at 5. Off-season the close label is
  `~5pm (sunset 5:28)`: the predicted time is half-hour rounded and the real sunset sits
  beside it. Never label the predicted close itself "sunset". The sunset is a fact, not a
  promise, so it's the one clock time that keeps its minutes (the chat guard
  matches it by digits).
- **The copy is time-aware.** Peaks stay in play until their learned lag expires, and a
  predicted close time the clock has passed is never quoted back at a ramp that is still
  open ("possible around 11am" at noon): it becomes "any time now", then softens past the
  peak, then hands off to the day's close. `decayRisk` + the phases in `tideText`.
- **A non-NULL `ramp_metadata.closure_height_ft` overrides the learned threshold** — only
  curate it deliberately.
- `api/internal/predict/backtest_test.go` replays checked-in real history and pins
  recall/calibration floors — engine changes that degrade real-world behavior fail tests.
  Two fixture sets: the original six ramps on 8721147 (`history.json`/`hilo.json`, now
  through 2026-09-24 but read trimmed to the Mar–Aug span their floors were measured on,
  `loadSummerFixtures`), and the county-wide set on the prod station
  (`history_county.json`/`hilo_8721120.json`, `cmd/gen-county-fixture`; pass another station ID to fetch its hilo for a side-by-side with `ASSESS_STATION`). `waves.json`
  (`cmd/gen-waves-fixture`, extends — never rebuilds) and `levels.json`
  (`cmd/gen-levels-fixture`) are shared.
- **Persistence prior (2026-08-21): "did it close yesterday?" is the strongest single
  predictor inside the learnable band.** Five months of history show the county's call
  carries over day to day far beyond what the tide height explains (DBS-075 at a ~3.0 ft
  peak: 11% closes after an open day, 100% after a closed day); two days back adds
  nothing beyond yesterday. `predict/persist.go`: `priorDayFacts` labels each ramp's
  previous ET day with the same `labelPeaks` rule training uses (`Known=false` when
  history doesn't cover it, no daytime peak, or the peak was under hard-open — "stayed
  open" is no evidence then), and the shift rides on top of the wave shift into
  `riskForPeak`. Learned per ramp when both sides have ≥15 pairs, county-wide fallback
  (`Params.Persistence`, v5 blob); asymmetric like the waves — the open-yesterday
  **raise** carries most of the signal and moves both bars, the closed-yesterday drop
  only widens `possible` (never promotes to `likely`). Serve path reads yesterday via
  `GetAllRampStatusEventsSince` (baseline row included so a midnight closure still
  counts), best-effort. The weekend planner carries it forward **height-anchored**
  (`persistDayShift`): the raise applies to a future day only while its peak is no higher
  than the one the ramp already rode out (+0.25 ft), the drop carries one day. Payload
  echo: `yesterday {closed, peak_ft, applied}` per ramp (outlook + scorecard); copy gains
  one clause only when it moved the call ("rode out yesterday's tide" / "closed for
  yesterday's tide too"). `PREDICT_PERSISTENCE_ENABLED=false` serves memoryless;
  `TestBacktestPersistenceOff` pins that path.
- **The shift scans are grade-aware (2026-08-22).** Both the wave and persistence scans
  score a candidate shift by the call `riskForPeak` would actually make under it —
  hit/covered/miss/false_alarm/hedged costs (`gradeScore`, `train.go`) — not a binary
  closed/open cut. The binary scan charged a likely→possible demotion as a miss, so on
  prod's station scale it never learned to quiet the eager NS ramps (five straight false
  "likely" days at 2.5 ft, calm water, after open days, 8/17–8/21) and learned a zero
  calm raise. Grade-aware, prod learns calm raise 0.45 and NS-141/118/110 open-yesterday
  raise 0.4; the backtest beats memoryless recall on most ramps with ~double the quiet days.
- **Weekend outlook (`GET /api/v2/outlook/weekend`, 2026-08-18)** answers "when
  should I go this weekend": the next 6 days, each graded `verdict:
  great|good|mixed|tough|no_call` + `closure_pressure: none|some|high` — a
  **separate vocabulary from `risk` on purpose**; the weekend feature must never
  borrow the fenced risk enum. Inputs: the existing per-ramp tide engine run
  over future peaks, plus NWS gridpoint forecasts (`api/internal/nwsfc`: land
  hourly + marine waves, TTL-cached, serve-stale, retry). Verdict thresholds are
  **experiential and live-tunable**: `weekend_verdict_params` settings key
  (defaults in `DefaultVerdictParams`, from Don's 2026-08-18 calibration —
  storms block hours not days, wind ≥15 sustained degrades / ≥25 gusts caps at
  tough, heat advisory or index ≥105 downgrades + biases windows to morning,
  day high <65°F downgrades). Edit via `/api/v2/admin/settings`, no redeploy.
  Degradation: no NWS coverage → honest tide-only verdicts with `basis` saying
  so; `WEEKEND_OUTLOOK_ENABLED=false` unregisters the route. All copy in
  `weekendtext.go` follows the text.go voice rules.
- **Surf report (2026-08-19): the surf info is an adjective, not a feature.** One
  casual line (`surf_report` block on both outlook endpoints, `predict/surfreport.go`):
  Flagler surface v1 combines NWS wind history, gusts and marine period with
  the existing buoy size bands. The previous regional classifier runs as a
  baseline and fallback. The live line can also use the textured quality.
  Both calls are frozen together for later private grading. **The line
  is surf only — no ramp/tide clause** (removed 2026-09-26: it truncated the tvOS
  surf line, and the boards already carry closure risk). **Rip current
  risk is relayed verbatim from the KMLB Surf Zone Forecast (`weather/srf.go`),
  never computed here**; rip rides the `rip_risk` field for the clients' facts
  row, never the prose (2026-08-25: it doubled the tvOS facts line and squeezed
  the surf line) — except with no buoy read, where an elevated call is the
  whole line.
  No dedicated surf page anywhere — surfers have Surfline. `surf_report` never touches `risk` or `SurfContext`
  (the model echo), and `SURF_REPORT_ENABLED=false` removes the block while
  leaving wave-conditioned predictions alone.
- `api/internal/conditions` snapshots tide/wind/NDBC-buoy waves + ramp counts to
  `beach_conditions` every 30 min. Originally the seed data for the wave-aware model
  (now shipped, fed by `wave_observations`); still valuable as the joint
  tide/wind/wave/closure record for future refinements (e.g. period-aware runup — an
  11s groundswell carries more energy than its height suggests) — don't turn it off
  casually.
- `api/internal/solar` is the Go port of `web/js/solar.js` (itself ported from
  SolarCalculator.swift) — three ports exist; keep reference values in their tests aligned.
- **Ask (2026-09-27): a chat over the engine, never beside it.** `POST /api/v2/chat`
  (`api/internal/chat`) hands a model three deterministic tools — `resolve_ramp`
  (friendly name → access_id, `chat/resolver.go`), `ramp_outlook_at` (one ramp at one
  future instant), `weekend_outlook` — and the model **relays the engine's headline/detail
  verbatim**; every closure sentence a user reads still originates in `text.go`. Scope v1:
  "will X be open at T" (today → +7d) and weekend day verdicts; past/current-status
  questions are declined in a sentence. `predict.Service.OutlookAt` (`predict/at.go`)
  replays the pure `BuildOutlook` with the clock set to the target instant, ramp forced
  OPEN (the backtest convention). **Two traps it handles, don't undo them:** (1) the surge
  reader needs a fresh gauge sample near the clock it is given, so a future clock silently
  drops the anomaly — `BuildRampOutlookAt` adjusts the water with the real clock first
  (today's anomaly decayed per day, as the weekend planner does) and passes `levels=nil`;
  (2) `buildSchedule` rolls to the next day past the close, so an after-close instant is
  replayed from the last minute of *that* driving day and reported `after_close`. Future
  days are tide-only (wave sample too old) and memoryless (no prior). `chat/guard.go` is
  the backstop behind the prompt: "will/definitely … close", "likely" without a `likely`
  source, or a minute-precise time the engine never said gets one corrective round, then
  the engine's own words. `sources` in the response are built server-side from the tool
  results, never from the model, so clients render the fact card from them. Auth: the
  route is locked behind `CHAT_API_KEY` (`X-Chat-Key`), a **separate** key from the admin
  one so the admin secret never lives in an app Keychain; Don is the only user. The route
  exists only when `CHAT_ENABLED != false` AND `ANTHROPIC_API_KEY` is set — clients treat
  404 as feature-off, 401/503 as "enter the key". Model `claude-opus-5` by default
  (`CHAT_MODEL`), thinking left at the model default so the model stays swappable; the
  stable system prompt is a cache breakpoint; ~2–3 calls and a few cents per question,
  `usage` logged per request (`chat.done`). Apple: shared `ChatSession` (`BeachStatus/Chat`)
  + Keychain key store + `AskPresentation` (the board-voice layout: first sentence as
  headline, rest as detail, only the rows with news); iOS `AskSectionView` inline on the
  board after the weekend section (no sheet, no ramp-detail entry); tvOS `TVSurface.chat`
  with the answer left and suggestions + TextField right, opened from the header "Ask ›".
  **It is deliberately not a chat** (Don, 2026-09-28 web redesign): one ask bar, the
  latest answer only, follow-ups keep context server-side. The key is entered once per
  device. QA: `--ask-preview` seeds a canned answer on both apps (screenshots).
  **City questions are the common case (Don, 2026-09-28)** — "can I get on the beach in
  NSB?", "are the Daytona ramps open Saturday?" — so `city_now` (fresh county statuses +
  the live city verdict) and `city_outlook_at` (the replay for every ramp in a city,
  `BuildCityOutlookAt`) exist alongside the per-ramp tool; the client sends the board's
  selected city as `context.city` and suggestions are written for it. Web: `web/js/ask.js`
  (key in `localStorage`, first-run prompt). **Off the web board since 2026-11-23** (Don): the
  module stays in the repo, unmounted and out of the service-worker precache; re-adding it is
  the import + `ask.mount`/`unmount` in `views/board.js` and the `ask-section` element.
  **Spoken questions (2026-09-29):** the common shapes — city now, city at a time, best day —
  are answered by the pattern router (`chat/route.go`, replies in `chat/quick.go`; ramps named outright too, via the roster) from engine copy with **no model call** (`model: "quick"`;
  conservative router, falls through on any doubt, first turns only); `voice: true` runs
  free-form on `CHAT_VOICE_MODEL` (default `claude-sonnet-5`, latency not cost); every
  response carries `spoken` (glyphs → words) for text-to-speech. iOS: Speech-framework mic
  in the Ask bar (`BeachRamp/Voice`) + App Intents with Siri phrases
  (`BeachRamp/Intents/AskIntents.swift`, app name required in every phrase); tvOS: remote
  dictation hint; web: Web Speech mic. **Keys, switch-on, phrases: `docs/ASK-SETUP.md`.**
  **Jev (2026-09-29, spike):** the quick-path router and the copy guard can run as
  calibrated judgments from TypeSafe's System One model instead of regexes —
  `api/internal/jev` (client), `chat/route.go` (plan + modes), `chat/jevroute.go`
  (one call: intent/city/ramp/day/daypart/clock Choices; code assembles the instant with
  `quickWhen`'s rules), `guard.go` (`jevCheckCopy`: the promise rule as a Noul; the
  "likely" word and the minute-precise clock stay regexes on purpose). Ramp questions go
  quick only via Jev (the roster is a Choice). `JEV_MODE=shadow` is the default: the
  patterns answer, Jev is logged beside them (`chat.route.shadow`). Eval + write-up:
  `docs/JEV-SPIKE.md`, `make jev-eval`; `TestRegexRouteFixture` pins the pattern router
  against the labeled fixture. Jev never touches the prediction engine. **Verdict (Don,
  2026-09-29): marginal here, not worth the dependency — the code stays, off; don't set the
  key in prod or propose flipping it on without a new reason.**

## Widgets (iOS)

- **Refresh cadence is planned, not fixed** (`BeachStatus/Utilities/WidgetRefreshPlan.swift`,
  2026-09-30): WidgetKit rations refreshes per day, so the timeline asks back every 15 min
  while the beach is drivable (open − 10 min through learned close + 3h) and once before the
  next open overnight. Never hard-code `.atEnd`/hourly again.
- **Push-triggered reloads (iOS 26 widget push, 2026-09-30):** the widget extension registers
  its APNs token at `POST /api/v2/widgets/push-token` (`BeachRampWidgets/WidgetPush.swift`,
  `aps-environment` entitlement on the extension); the ingester's status-change hook feeds
  `api/internal/widgetpush` (own JWT/HTTP2 APNs client, no dependency), which coalesces flips
  (5 s debounce, 60 s floor) into `{"aps":{"content-changed":true}}` pushes on topic
  `<bundle>.push-type.widgets` and forgets rejected tokens. **Inert until `APNS_KEY_P8` is
  set** — registration still works, nothing is pushed. iOS 18 devices never register and
  keep the timed plan. The bundle picks push-capable widget definitions by availability via
  `WidgetBundleBuilder.buildLimitedAvailability` outside the builder (the builder has no
  `else`); the widget kinds are unchanged so placed widgets survive. Runbook + APNs key
  setup + admin trigger (`POST /api/v2/admin/widgets/push`): `docs/WIDGET-PUSH.md`.

## Widgets (watchOS)

- `BeachRampWatchWidgets/` — one widget kind (`WatchRampWidget`), configured by city: the
  Smart Stack card (`accessoryRectangular`) shows **four ramp circles**, the faces
  (circular/corner/inline) show the city's open count. Smart Stack has no config screen, so
  `recommendations()` offers one ready-made widget per city.
- **Which four:** `WatchRampPicks` (shared package) — ramps pinned in the watch app (tap a
  row; four per city, a fifth drops the oldest) first, then the city's driver order fills
  the rest, displayed in board order. Pins live in the **watch's** App Group; the phone's
  "Pin to widget" favorites do not sync to the watch.
- The watch app writes its own `BoardSnapshot` (`SnapshotLoader.fresh`, the same loader the
  iOS widget uses) — the App Group id matches the phone's but the containers are separate.
  Refresh pacing is `WidgetRefreshPlan`, as on iOS. No widget push on watch yet.

## TRMNL (E-Ink Display)

- Two devices, two templates:
  - `trmnl/template.html` — TRMNL OG (800×480, 1-bit). Polls `/api/v2/ramps` + `/api/v2/tides`. Status strings > 12 chars use abbreviated form (`access_status_short`).
  - `trmnl/template-x.html` — TRMNL X (1872×1404 panel, 16-level grayscale). **Templates render on a 1040×780 CSS pixel canvas** (the `screen--v2` size) and the firmware upscales 1.8× — size all CSS for 1040×780, not the panel resolution. Polls the `/api/v2/trmnl` aggregate endpoint, which pre-formats everything (display names, since-times, SVG tide curve paths) so the Liquid stays near logic-free. Full status strings fit — no abbreviations.
- `trmnl/preview-x.html` — local dev harness: renders the X template with sample data via liquidjs (serve the `trmnl/` dir with any static server)
- No color — design for e-ink (high contrast; grays are fine on the X for secondary text and fills, never for small thin type)
- This is an active platform — expect frequent iteration

## Beach Cam Relay

Full architecture + runbook: `docs/CAM-RELAY.md`. Summary:

- **Why it exists:** In August 2026 YouTube's googlevideo HLS URLs became IP-locked and client-checked — manifests still load from any IP, but media segment fetches 403 for everyone except the resolving host, so the old model (home cron resolves URLs via yt-dlp, viewers play them directly) shows a black player on every platform.
- **Architecture:** the home Mac runs `scripts/cam-restreamer.sh` (launchd job `scripts/com.donwb.cam-restreamer.plist`): per roster camera, yt-dlp (mweb player client — its URLs sustain; the default web client's cut off after the ~40s DVR window) downloads the live stream and pipes to ffmpeg, which remuxes (`-c copy`, no transcode) and publishes over authenticated RTMP to the relay droplet.
- **Relay:** DigitalOcean droplet `beach-cam-relay` (68.183.149.152, nyc3, $6/mo) running MediaMTX — RTMP ingest on :1935 (publisher password), HLS out through Caddy auto-TLS at `https://cams.donwb.com` (sslip.io fallback hostname also configured). Config at `/opt/mediamtx/mediamtx.yml`; systemd services `mediamtx` and `caddy`; HLS variant is classic mpegts for maximum hls.js/AVPlayer compatibility.
- **Stable URLs:** each camera serves at `https://cams.donwb.com/<camera-id>/index.m3u8` — stream URLs no longer rotate, so the roster's `stream_url` values are effectively permanent.
- **Deploying restreamer changes: `make deploy-restreamer` (on the Studio).** launchd runs a
  *copy* at `~/bin/cam-restreamer.sh`, not the repo file — editing `scripts/cam-restreamer.sh`
  alone changes nothing on the running system. The target copies, warns if
  `~/.cam-restreamer.env` sets `API_BASE` (an env value silently overrides the script's
  default), kickstarts the job, and tails the log. `make restreamer-status` shows launchd
  state plus cam endpoint health; `make restreamer-diff` shows whether the deployed copy has
  drifted. The targets refuse to run on any machine where the launchd job isn't loaded.
- **IPv4 only, end to end (2026-11-23):** yt-dlp resolves with `-4` (IPv6 resolves are
  bot-walled) and the googlevideo URLs are locked to that address, but yt-dlp's downloader
  ffmpeg has no IPv4-only switch and will connect over IPv6 if the Studio has a global v6
  address. Some cams then 403 while others stream. IPv6 is off on the Studio's Wi-Fi for
  this reason; don't turn it back on. Diagnosis in `docs/CAM-RELAY.md`.
- **Quiet hours (2026-11-23, widened to 10pm 12-01):** the restreamer pulls no video 10pm–6am local
  (`QUIET_HOURS` in `~/.cam-restreamer.env`, default `22-6`, empty = 24h). Every cam
  reads offline overnight and clients show the `still_url` still. That's by design, not an outage.
- **Watchdog (2026-11-25):** `scripts/cam-watchdog.sh` (launchd `com.donwb.cam-watchdog`,
  every 10 min, `make deploy-watchdog` / `watchdog-status`) acts on outages instead of
  waiting for Don to notice the stills: scripted fixes first (PO-token plugin reinstall,
  `brew upgrade yt-dlp` on the resolve-failure signature), then a headless `claude -p`
  escalation with a `dontAsk` allowlist, then email. The headless run sets `CAM_WATCHDOG=1`
  and `.claude/hooks/status-guard.sh` skips on it — keep that, or the status prompt
  replaces the emailed report. Details in `docs/CAM-RELAY.md` → Watchdog.
- **Retired:** `scripts/update-stream-url.sh` (the URL-push cron). Remove its crontab entry wherever the restreamer gets installed.

## Tidbyt (Retired)

- The Tidbyt device was powered off in August 2026 and its Pixlet script was never checked into this repo
- The v1 endpoints (`/rampstatus`, `/tides`, `/ramps`) remain live but no longer have a hard compatibility constraint — prefer not to change their shape without checking for remaining consumers

## Local Development Credentials

- **Never commit credentials** — all sensitive config lives in `api/.env` (git-ignored)
- Copy `api/.env.example` to `api/.env` and fill in real values
- The Makefile auto-loads `.env` via `include .env` + `export`
- `.env.example` is committed with placeholder values so devs know what to set
- For production (DigitalOcean App Platform), env vars are set in the app spec or platform UI

## Git & CI

- **Commit and push straight to `main` — this repo does not use PRs** (Don, 2026-09-16).
  Don is the only committer; a PR here is ceremony with no reviewer on the other end.
  Branch only when there is a reason to (parking risky work, or something that must not
  auto-deploy yet), and merge it down yourself rather than opening a PR.
- Commit messages: imperative mood, concise (e.g., "Add tide percentage to v2 response")
- Branch naming when you do branch: `feature/description`, `fix/description`
- GitHub Actions for CI: lint, test, build
- Docker build on merge to main
- **The trade-off of pushing to main: it auto-deploys.** CI's vet/staticcheck/tests are
  the only gate (2026-10-08) — they catch what they cover, nothing more — so run the
  tests before pushing anything that touches `api/` or `web/`.

## Deployment

- Hosted on DigitalOcean App Platform — app spec lives at `.do/app.yaml`
- Database migrations run automatically at startup (not in CI)
- Website files served from filesystem via `WEB_DIR` env var (set to `/web` in Docker)
- Migration SQL files are embedded into the Go binary via `go:embed`
- Pushing to `main` triggers auto-deploy — never push broken code to main
- **CI is the only deployer (2026-10-08).** The `deploy` job runs `doctl apps
  create-deployment` after `lint-test-build` passes; App Platform's own
  `deploy_on_push` is **off**, in `.do/app.yaml` and the live spec. Before that, both
  deployed on every push: untested code went live ahead of CI, and a CI deploy that
  App Platform canceled as superseded left `doctl --wait` hanging 30 min into a failed
  run. Don't re-enable it. If GitHub Actions is down, deploy by hand:
  `doctl apps create-deployment <app-id>`. Editing `.do/app.yaml` does not change the
  live app — apply spec changes from `doctl apps spec get` output, never by pushing the
  repo file wholesale, since secrets set in the UI live only in the live spec.
- If you change environment variables, update both `.do/app.yaml` and this doc

## Environment Variables

| Variable | Used By | Purpose |
|----------|---------|---------|
| `FIELD_REPORT_KEY` | API | Optional private pilot secret (32+ characters). Leave unset to disable the routes and history writer. |
| `FIELD_ARCHIVE_ROOT`, `FIELD_ARCHIVE_KEY`, `FIELD_ARCHIVE_PORT` | Studio only | Private movie directory, separate receiver secret and optional loopback port (default 8738). See [pilot rollout](docs/FIELD-REPORTS-PILOT.md). |
| `DATABASE_URL` | API, Ingester | PostgreSQL connection string |
| `GIS_HOST` | Ingester | Volusia County GIS server (default: maps5.vcgov.org) |
| `POLL_INTERVAL` | Ingester | Seconds between GIS polls (default: 60) |
| `LOG_LEVEL` | API, Ingester | Logging verbosity (default: info) |
| `PORT` | API | HTTP listen port (default: 8080) |
| `WEBCAM_URL` | API | Configurable webcam image URL |
| `NOAA_TIDE_STATION` | API, prediction | The prediction model's tide station (default and prod: `8721120`, oceanside). Learned params follow it, but the hand-measured timing rules are on this station's clock — the server warns at boot on any other, and stored params from another station are refused until the boot retrain. See Tide stations |
| `NOAA_DISPLAY_TIDE_STATION` | API | Oceanside station for every tide users see — `/tides`, `/api/v2/tides`, the chart, TRMNL (default `8721120`, Daytona Beach Shores; the same station the model runs on). See Tide stations |
| `NOAA_TEMP_STATIONS` | API | Comma-separated NOAA temp station IDs, averaged. Prod: `8720218` (Mayport) alone since 2026-12-14 — Trident Pier `8721604` has had no temperature data since at least 2026-11-01 and logged an ERROR per fetch. Add it back if NOAA restores the sensor |
| `NDBC_STATION` | Conditions logger, prediction | NDBC wave buoy ID (default: 41113, Cape Canaveral Nearshore) |
| `PREDICT_WAVES_ENABLED` | API | Set `false` to serve tide-only outlooks (wave series keeps accumulating) |
| `PREDICT_PERSISTENCE_ENABLED` | API | Set `false` to serve memoryless outlooks — no "did it close yesterday?" prior (training still learns it) |
| `PREDICT_WATER_LEVEL_ENABLED` | API | Set `false` to drop the water-level anomaly from training and serving (predicted heights only; retrains at boot) |
| `WATER_LEVEL_STATIONS` | Prediction | CO-OPS gauges for the anomaly (default `8721604,8720218`, Trident Pier + Mayport) |
| `WEEKEND_OUTLOOK_ENABLED` | API | Set `false` to remove `/api/v2/outlook/weekend` entirely (clients hide the section) |
| `NWS_BASE_URL` | Weekend outlook | NWS API base override; unset = api.weather.gov. If the app egress ever gets blocked, point at a cams.donwb.com Caddy proxy route (`NDBC_ERDDAP_URL` precedent) |
| `NWS_LAND_GRIDPOINT` | Weekend outlook | NWS land gridpoint `OFFICE/x,y` (default `MLB/42,92`, New Smyrna) |
| `NWS_MARINE_GRIDPOINT` | Weekend outlook | NWS marine gridpoint (default `MLB/46,93`, zone AMZ550) |
| `FLAGLER_SURFACE_ENABLED` | API | Set `false` to use only the original regional surf rules. Defaults on. |
| `SURF_REPORT_ENABLED` | API | Set `false` to drop the `surf_report` block from outlook payloads (independent of `PREDICT_WAVES_ENABLED`) |
| `NWS_SRF_OFFICE` | Surf report | Surf Zone Forecast issuing office (default `KMLB`) |
| `NWS_SRF_ZONE` | Surf report | SRF zone section to parse (default `FLZ141`, Coastal Volusia) |
| `NDBC_ERDDAP_URL` | Conditions logger, prediction | ERDDAP mirror base URL; **prod points at the cam-relay droplet's `/erddap/*` Caddy proxy** because NOAA tarpits the app's egress IP |
| `CONDITIONS_INTERVAL` | Conditions logger | Minutes between beach_conditions snapshots (default: 30) |
| `CONDITIONS_ENABLED` | Conditions logger | Set `false` to disable snapshotting |
| `CAM_HEALTH_INTERVAL` | Cam health poller | Seconds between relay stream probes (default: 60) |
| `CAM_HEALTH_ENABLED` | Cam health poller | Set `false` to disable the reconcile poller |
| `CAM_STILL_URL_TEMPLATE` | API | Source for each camera's `still_url` fallback frame, `{id}` = YouTube video ID (default: YouTube's live thumbnail, `i.ytimg.com/vi/{id}/maxresdefault_live.jpg`); `off` drops `still_url` |
| `CAM_HOOK_KEY` | API | Shared secret for relay hooks (`/api/v2/hooks/*`); matches the key in the droplet's `/opt/mediamtx/health-hook.sh` |
| `WEB_DIR` | API | Path to web static files (auto-detected in dev, `/web` in Docker) |
| `ADMIN_API_KEY` | API | Secret key for admin endpoints (`/api/v2/admin/*`) |
| `CHAT_ENABLED` | API | Set `false` to remove `POST /api/v2/chat` entirely (default on; the route also needs `ANTHROPIC_API_KEY`) |
| `ANTHROPIC_API_KEY` | Chat | Anthropic API key the chat runner reads; unset = chat disabled (logged at boot) |
| `CHAT_API_KEY` | API | Shared secret the iOS/tvOS apps present as `X-Chat-Key`; separate from `ADMIN_API_KEY` on purpose |
| `CHAT_MODEL` | Chat | Model id for the chat runner (default `claude-opus-5`) |
| `CHAT_VOICE_MODEL` | Chat | Model for spoken free-form questions, `voice: true` (default `claude-sonnet-5`) |
| `WIDGET_PUSH_ENABLED` | Widget push | Set `false` to never push; the token route stays (default on, but inert without `APNS_KEY_P8`) |
| `APNS_KEY_P8` | Widget push | APNs auth key (.p8 contents; literal `\n` accepted). **Secret.** Unset = no pushes |
| `APNS_KEY_ID` | Widget push | The APNs key's id. **Secret** |
| `APNS_TEAM_ID` | Widget push | Apple team id (default none; `YR2B55YA56`) |
| `APNS_BUNDLE_ID` | Widget push | App bundle id; topic is `<id>.push-type.widgets` (default `com.donwb.BeachRampTV`) |
| `TYPESAFE_API_KEY` | Chat (Jev) | TypeSafe System One key; unset = Jev off (pattern router and guard as before) |
| `JEV_MODE` | Chat (Jev) | `off` \| `shadow` (default: pattern router answers, Jev logged beside it) \| `on` (Jev answers) |
| `JEV_MODEL` | Chat (Jev) | Model or alias for System One calls (default `jev-latest`; pin `jev-1.13.0` once floors are tuned) |

## Agent Team Notes

When working as part of an agent team on this project:

- **Always read `REQUIREMENTS.md` first** — it's the single source of truth for what to build
- **v1 endpoints are legacy** — the Tidbyt device that required exact JSON compatibility was retired in August 2026; keep v1 stable by default but it is no longer frozen
- **Coordinate on shared types** — if you're defining Go structs or Swift models that others will use, message the team before finalizing the shape
- **Test your work** — write tests as you go, don't leave them for later

## Portfolio Control Tower

This repo is one of the repos in Don's portfolio, managed from a hub at `~/dev/atc`. Two rules:

**1. Portfolio status (schema 2).** `PORTFOLIO-STATUS.md` follows the shape in
`/Users/donwb/dev/atc/STATUS-REQUEST.md`. At the end of any session that changes
status-relevant facts (version/build, review state, dates, blockers, shipped work,
dispatch outcomes), update the header, bump `last_verified`, and append the history to
`STATUS-LOG.md`. A Stop hook (`.claude/hooks/status-guard.sh`) enforces this: if commits
landed on a later day than `last_verified`, it asks once per session. Either update the
file, or say in one line why nothing status-relevant changed. Never edit files in
`~/dev/atc` from this repo.

**2. Work arrives as dispatches.** The hub sends instructions as brief files in
`/Users/donwb/dev/atc/dispatches/` (named `YYYY-MM-DD-<repo>-<topic>.md`); Don points a session
here at one when it's time to execute. Read the whole brief first — it carries cross-repo
context this repo can't see. Verify its claims against this repo before editing
(skip-and-report on mismatch), honor any "do now" vs. "stage until <trigger>" tiers, and
this repo's own rules (tests, freezes, branch discipline) always still govern. When the
work lands, record the outcome in the `dispatches:` list of `PORTFOLIO-STATUS.md` — that
update is how the hub finds out.
