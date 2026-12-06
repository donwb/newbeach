---
schema: 2
app: Volusia Beach Info
repo: /Users/donwb/dev/newbeach
one_liner: Real-time Volusia County beach access ramp status, tides, weather, and live beach cams across web, Apple platforms, and TRMNL e-ink displays.
lifecycle: live+iterating
last_verified: 2026-12-06
summary: All platforms live on 1.4 (iOS 46, tvOS 47); iOS + tvOS 1.4.1 (49) on TestFlight with cam stills and a LIVE/STILL indicator (web live with both); four of five cams live; cam watchdog (scripted self-heal, headless Claude escalation, email alerts) running on the Studio since 2026-11-25; tides shown to users moved from a river gauge to an oceanside station 2026-11-29, and the prediction model followed 2026-12-06 (params v10)
versions:
  ios: 1.4 (46) live since 2026-11-17 (Xcode 27.1, iPhone Duo-ready, tag flight/build-46)
  ipados: 1.4 (46) live since 2026-11-17
  tvos: 1.4 (47) live since 2026-11-17 (Xcode 27.1, carries the 63c8c15 ledger fix)
  testflight: iOS 1.4.1 (49) and tvOS 1.4.1 (50) uploaded 2026-11-23 (Xcode 27.1; cam stills, LIVE/STILL indicator; tvOS 50 adds the one-line "Watching live/stills" strip label)
  watchos: 1.4 (46) live since 2026-11-17, embedded in the iOS build with its Smart Stack widget
  web: live
review: none (1.4 approved and READY_FOR_SALE on both platforms, confirmed 2026-11-17)
next_dates:
  - 2026-12-08: a week of cam viewer logs is in; pull per-cam numbers and decide on on-demand streams
blockers:
  - Ormond-by-the-Sea cam: county feed frozen upstream (black thumbnail, frames freeze within a minute); restreamer now backs off instead of re-resolving every ~90 s [county]
dispatches:
  - 2026-09-26-newbeach-status-schema-2.md: done 2026-09-26
---

## Top open items
0000. **Reply to the New Smyrna user who caught the tide station.** A draft is in the 2026-11-29 session. Oceanside tides went live that day (d8b094d).
000a. **Watch the model on the ocean station (params v10, 2026-12-06).** The model now trains and serves on 8721120, with every hand-measured timing rule re-measured on that clock. Check the pre-open copy on mornings with a high near the sunrise open, and the scorecard for a week. Known and unfixed: a high about an hour before the open still draws "could keep it closed until ~9:30am", and on 12/6 the county opened anyway; that warning has been right about four mornings in five this off-season. Summer pre-open noise is now gated (params v11): a "possible" high only draws the warning while such highs have been holding ramps over the trailing three weeks; the gate is idle until spring because fall and winter warnings are nearly all "likely".
000. **Watch the fall prediction review (params v8, 11/12) in prod.** Check `GET /api/v2/admin/prediction/scorecard` across the next week or two and the pre-open copy on high-tide mornings. The open question is November: highs the model calls "possible" have held 55/57 ramp-mornings since 11/9, maybe because the beach is narrower after the storms. If December keeps doing that, revisit the recency-window threshold (tried 11/12, neutral overall). Re-run the assessment with `scripts/predict-assess.py` (CLAUDE.md, Prediction → fall review).
00. **Check 1.4 (46, now in the store) on a real iPhone Duo.** Built on Xcode 27.1 (the Duo SDK), checked in all three poses on the 27.1 simulator. Open as a book, both board splits should sit on the hinge and the ramp detail panel should fit the screen. Closed, it's the iPhone board beside the system strip. Rotated open, it's one scrolling column. The trailing system strip shows only the clock and status: Beach has no `TabView`, so there's no tab rail to put there (expected). iOS now flights from `/Applications/Xcode copy.app` via `DEVELOPER_DIR` (CLAUDE.md, Apple Releases).
0. **Watch the black-cam auto-switch on the Apple TV (1.4, in the store).** After 10 s of black picture (daytime only) the board should change to the next cam, and strip focus should follow. Built and unit-tested; not yet seen against a real county blackout.
1. **Check the watch app and the cam fix on store 1.4.** The watch app and its Smart Stack widget are back in the iOS archive (confirmed in `Watch/`); confirm it installs from the iPhone Watch app on the App Store build. On the Apple TV, a cam that goes dark should now come back on its own within ~10 s of the feed returning, without switching cams.
2. **1.4 is live (approved by 2026-11-17).** Ask passed review locked behind its key, so no review-only `CHAT_API_KEY` was needed. Next release: nothing queued; What's New history is in `docs/APP-STORE-LISTING.md` (§1.4).
3. **Watch the first real county flip reach the Home Screen.** Widget push verified on device 10/1 via the admin trigger (4 sent, 0 failed); the live trace is `ramp status changed` → `widget push` in `doctl apps logs`. Then the day-to-day question: does Siri stay a coin flip while the widget mic and in-app mic hold up?
4. **Check the cam stills builds on TestFlight (iOS 1.4.1 (49), tvOS 1.4.1 (50)).** iOS: the LIVE/STILL badge on the landscape cam, the iPad cam and the iPhone cam row, and still-only cams selectable in the switcher. tvOS: the one-line strip with "Watching live" (sand) or "Watching stills" (white). After 10pm (restreamer quiet hours) every cam goes to stills; confirm night stills show the lights instead of reading dead. Ship as 1.4.1 when happy.
4b. **Watch the cam watchdog's first real incident.** `scripts/cam-watchdog.sh` (launchd, every 10 min) is live with email alerts (test delivered 2026-11-25; subjects start `[beach cams]`). When it next fires, check that the email reads well and that the headless Claude report (if it escalated) made sense. Runbook: `docs/CAM-RELAY.md` → Watchdog.
4c. **Decide on on-demand cam streams (from 2026-12-08).** To look less like a bot to YouTube, the idea is NSB always on and the other cams pulled only while someone watches. A viewer access log has been collecting on the relay since 2026-12-01 (`/var/log/caddy/cams-access.log`). Ask a session for the per-cam numbers once a week is in. On-demand needs a "start this cam" signal from each client, so iOS and tvOS need a flight; parking unwatched cams needs no client change.
4a. **Watch the cams on the new IP.** Wire3 rotated it to 38.59.35.233 on 2026-11-23 and IPv6 is off on the Studio's Wi-Fi (the cause of the segment 403s; runbook in `docs/CAM-RELAY.md`). If 403s return, check IPv6 first (a macOS update can turn it back on).
5. **tvOS gallery reshot 2026-11-12 (done).** The surf line now fits and `04-ask.png` is new; the reshoot also caught the ledger truncation above. Previously: **tvOS gallery truncation (open since the 9/16 submission).** In the lead Apple TV shot `design/app-store-screenshots/appletv/01-board.png`, the surf headline is cut off right above "Every ramp open". f95b1c7 (9/26) removed that clause from the server's surf line, so the next reshoot (`apple/scripts/screenshots.sh tv`, which now also captures `04-ask.png`) should come out clean. Reshoot before the 1.4 tvOS submission. Authority: `docs/APP-STORE-LISTING.md`.
6. **Physical Siri-remote pass on the Apple TV.** Simulator XCUIRemote tests cover navigation, but a pass with the real remote is still wanted — the Ask surface's text field and dictation hint in particular.
7. **County outreach is on hold.** Sent 2026-08-17; one county-network reader opened it and nobody replied. Don pivoted (8/26) to a portfolio-level messaging campaign run from the hub. The beach-traffic-check skill still flags any new county visitor.
8. **Long-standing backlog:** populate `ramp_metadata` values (optional now that thresholds are learned; a curated `closure_height_ft` overrides the model); the historical analytics dashboard (REQUIREMENTS.md §16.1); TRMNL consumption of the outlook; the Live Activity sender (the APNs client now exists in `api/internal/widgetpush` — what's left is the Live Activity push type, token registration, and the activity UI); stale `slides/screenshots/` (INTAKE §8).

## Blockers & risks
- **Ormond-by-the-Sea cam is dead at the county end** (2026-11-23): black thumbnail, and its video freezes within a minute of connecting. The October flapping was the restreamer re-resolving that frozen feed every ~90 s. Since 2026-11-23 a stream that dies inside 3 minutes backs off (2 → 30 min), so it stays offline quietly and viewers get the dark still. If the county replaces the broadcast, follow the new-video-ID playbook in `docs/CAM-RELAY.md`.
- **YouTube can refuse the home IP.** Media segments 403'd on 38.59.7.224 from 2026-11-20 until Wire3 rotated the address; stills cover viewers when it happens. Mitigations in place: quiet hours (no pulls 10pm–6am), the short-stream backoff, IPv4 only.
- **NSB cam came back 2026-10-01** after being dark upstream since 9/19 (county encoder). Nothing was migrated; the restreamer self-recovered as designed. Keep the Ormond playbook (new ID → migration → deploy) for the day a broadcast goes private or is replaced.
- **Cams depend on the home Mac Studio** (residential IP restreaming to the cams.donwb.com relay), which is a single point of failure. It has had sleep outages. Runbook: `docs/CAM-RELAY.md`.
- **The county rotates YouTube broadcast IDs without notice.** Ormond Beach has rotated twice: fixed by migration 013 and back since 2026-09-16. Expect it to happen again.
- **County GIS is an unstable upstream.** It renumbered every OBJECTID once (ff3a353 + migration 006), and that could recur.
- **Ask spends money per question** (`claude-opus-5` typed, `claude-sonnet-5` spoken; the common shapes cost nothing via the quick path). The only gate is the chat key, which only Don's devices hold. `chat.done` logs usage per request.
- **The bundle ID is permanently frozen at `com.donwb.BeachRampTV`** for every platform. This was accepted deliberately and users never see it.

## Recently shipped
- 2026-12-06 (later): Pre-open warning tightened (params v11, server-side). A "possible" high near the open now warns only while such highs have actually been holding ramps lately (learned trailing 21-day rate). Removes about 220 false summer warnings in the May–Dec replay for 9 fewer held mornings caught. Does not change off-season mornings like 12/6.
- 2026-12-06: The prediction model moved to the oceanside tide station (8721120, params v10, server-side). Prompted by a morning warning that read "could keep it closed until ~11am" for a high the beach had seen at 5:51am. Every hand-set timing rule was re-measured on the ocean clock, and stored params now record their station so a station change retrains instead of serving wrong numbers. Peak calls and reopen quotes grade slightly better than on the river gauge; the pre-open warning is about the same.
- 2026-11-17: **1.4 in the App Store** on iOS/iPadOS (46, with the watch app and its Smart Stack widget) and tvOS (47). Ships the iPhone Duo layout, Ask with voice and Siri shortcuts, widget push and the planned refresh cadence, the tvOS dark-cam switch and recovery, the tide wave captions, the ledger truncation fix, and the reshot Apple TV gallery. Submitted 11/15 through the ASC API; Ask was not challenged.
- 2026-11-12: Fall prediction review (params v8, server-side). King Tide season was graded end to end, including what was actually served, and five fixes went in. Days a ramp never opened no longer count as "stayed open" (fall "likely" precision 0.86 → 0.99). The pre-open warning now covers likely highs up to 4h out and high-water mornings (288 → 516 of 596 held mornings caught). "May stay closed for the day" now shows on storm water and on closures far from any high (reopens promised but never delivered 240 → 80). Midday reopen quotes use the learned lag (error 1.83 → 1.20h). The evening reach runs to 9pm for the winter 5pm close.
- 2026-10-23: iPhone Duo-ready iOS layout (c098e13), flighted as 1.4 (46), iOS only, the first build on Xcode 27.1. On the book pose the board splits on the hinge, the ramp detail panel fits the screen, and a debug `--layout-probe` covers pose walks.
- 2026-10-08: 1.4 (44) on TestFlight for iOS + tvOS. The watch app and its four-ramp Smart Stack widget ship again (inside the iOS build). Cams that go dark now recover on their own on Apple TV and iOS (aac127a, 879b322), and the restreamer no longer hangs a camera when a pipeline breaks.
- 2026-10-01: Widget push (iOS 26) live end to end — ingester flips → coalesced APNs `content-changed` pushes → Home Screen widgets reload in seconds. Verified on device with 1.4 (42): 4 sent, 0 failed.
- 2026-09-30: Widget refresh cadence follows the driving day (`WidgetRefreshPlan`, 945571c); flighted as 1.4 (41).
- 2026-09-29: The website now points people at the apps: Safari Smart App Banner, a "Get the app ›" link in the top bar, and an iPhone/iPad + Apple TV tile section between Ask and the cam (0dc501d). Web only.
- 2026-09-29: Voice for Ask, end to end: server quick path (common questions from engine copy, no model) + spoken replies; iOS mic in the Ask bar; four Siri shortcuts (free-form, city, ramp-by-name, best day) with clarifying exchanges kept inside the shortcut; widget Ask mic button as the reliable one-tap path. Flighted through 1.4 (40). Jev spike punted (code stays off).
- 2026-09-29: **Jev spike (TypeSafe System One) in Ask, behind `JEV_MODE`.** A second quick-path router (one calibrated Choice call for intent/city/ramp/day/clock parts, code assembles the instant) and the copy guard's promise rule as a Noul; ramp questions can go quick for the first time. Off in prod (no key yet); default `shadow` logs Jev beside the pattern router. Evals: tuning set 49/64 quick vs 19/64 for the regexes with no wrong plan; held-out 16/25 vs 2/25; guard Noul 10/10 vs regex 6/10; ~180 ms, $0.0001/question. Write-up `docs/JEV-SPIKE.md`. Server-side only, not switched on.
- 2026-09-29: Web weekend grid fits the seven-day outlook on one row (one column per day sent, b0e85b6). Web only.
- 2026-09-27: **"Ask" — a chat over the prediction engine, on iOS and tvOS.** `POST /api/v2/chat` (`api/internal/chat`) gives a Claude model three deterministic tools (resolve a ramp name, one ramp at one future instant, the weekend outlook) and it relays the engine's copy verbatim; a copy guard backstops the hedging rules; `sources` are server-built facts for the client card. New `predict.Service.OutlookAt` replays the engine at a target instant, keeping the surge anomaly (a future clock silently dropped it) and the target day's schedule. Locked behind a dedicated `CHAT_API_KEY`; route absent without `ANTHROPIC_API_KEY`. Apple: shared `ChatSession` + Keychain store; iOS chat sheet from the board and ramp detail; tvOS `TVSurface.chat` with suggested questions + TextField from a header "Ask ›". Live on the API and website since 9/28; native since build 34.
- 2026-09-26: Prediction handles morning highs. Before the open, a high tide around it now reads "Opens around 8am, but the ~9am high tide could keep it closed until ~11am"; walk-forward catches 64% of held-at-open mornings (0% before). Closures posted at the open after the high quote peak + 4.5h (error 5.05h → 3.29h). Server-side only.
- 2026-09-26: High-water days: reopen estimates floored at peak + 3.5h when water runs ≥ 0.9 ft over normal ("said open too early" on Sep 24–26: 50% → 25%), and the evening window stretches 30 min per foot. Server-side only.
- 2026-09-26: Surf report is surf-only (f95b1c7). The ramp/tide clause that truncated the tvOS Surf Now row is gone. Server-side only.
- 2026-09-26: 1.4 (33) is on TestFlight for iOS + tvOS: the tvOS tide wave captions each high/low with its time and overlays tomorrow's curve as a dashed line. `/api/v2/tides/chart` gains `tomorrow_high_low`.
- 2026-09-26: The outlook now warns ahead of evening high tides, capped at "possible". Walk-forward 9am misses 157 → 38.
- 2026-09-25: The water-level anomaly (params v7) went into prediction. Misses 111 → 21, and "likely" precision 0.59 → 0.74.
- 2026-09-25: 1.4 (31) uploaded to TestFlight. It was the first flight through the shared `~/dev/flight` tool on an ASC API key, which ended the Apple ID re-auth blocker.
- 2026-09-19: tvOS idle no longer flips the cam back to New Smyrna (8127e53). The web board no longer opens on an offline camera (eb23fc4, sw v28).
- 2026-09-17: tvOS 1.3 (30) released on the App Store. Every Apple platform is now public on the parity design.
- 2026-09-16: The repo moved to direct-to-main commits (no PRs), and merged branches were pruned.
- 2026-09-13: The Ormond Beach cam is back (migration 013, new ID p1s7EdZgGvU). Restreamer log rotation deployed (logs had reached 6.7 GB).

## Pointers
- STATUS-LOG.md: all history, including the full schema-1 file moved verbatim by date.
- REQUIREMENTS.md: the full rebuild spec, including the §17–18 phase plan.
- INTAKE-volusia-beach-ramps.md: evidence-audited dossier (2026-08-12).
- CLAUDE.md: platform conventions, prediction rules, env vars, release and deploy notes.
- docs/APP-STORE-LISTING.md: ASC metadata as submitted, plus What's New drafts.
- docs/CAM-RELAY.md, docs/WAVE-DATA.md: cam relay and wave-data pipelines and runbooks.
- docs/ASK-SETUP.md: Ask keys, switch-on, Siri phrases, smoke tests. docs/WIDGET-PUSH.md: APNs key, widget push flow, admin trigger. docs/JEV-SPIKE.md: the Jev evaluation and verdict.
- apple/BeachRamp/Config/Version.xcconfig: the single source of truth for version/build.
- .do/app.yaml: production deployment spec (DigitalOcean App Platform).
