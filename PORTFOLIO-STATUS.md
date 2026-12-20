---
schema: 2
app: Volusia Beach Info
repo: /Users/donwb/dev/newbeach
one_liner: Real-time Volusia County beach access ramp status, tides, weather, and live beach cams across web, Apple platforms, and TRMNL e-ink displays.
lifecycle: live+iterating
last_verified: 2026-12-19
summary: Horizon is live on the web and available in internal TestFlight on iPhone and iPad 1.4.1 (58) and Apple TV 1.4.1 (56). All 27 ramps refreshed after deployment. Flagler surface v1 remains live. App Store remains on 1.4.
versions:
  ios: 1.4 (46) live since 2026-11-17 (Xcode 27.1, iPhone Duo-ready, tag flight/build-46)
  ipados: 1.4 (46) live since 2026-11-17
  tvos: 1.4 (47) live since 2026-11-17 (Xcode 27.1, carries the 63c8c15 ledger fix)
  testflight: Horizon verified in internal testing 2026-12-19 on iOS and iPadOS 1.4.1 (58) and tvOS 1.4.1 (56).
  watchos: 1.4 (46) live since 2026-11-17, embedded in the iOS build with its Smart Stack widget
  web: live since 2026-12-19 (d9e2271, Horizon board and ramp detail, full county ramp feed, Flagler surface v1, private Field Reports enabled, service worker v41)
review: none (1.4 approved and READY_FOR_SALE on both platforms, confirmed 2026-11-17)
next_dates: []
blockers: []
dispatches:
  - 2026-09-26-newbeach-status-schema-2.md: done 2026-09-26
---

## Top open items
1. **Check iOS 58 and tvOS 56 before release.** Check Home Screen and Lock Screen widgets on hardware, including a pinned ramp. Verify ramp detail on the Duo outer screen and iPad. Lock the Duo during a video upload and check progress, resumption and verification. Verify stale warnings, Salty and LIVE/STILL camera behavior on hardware, including after 10pm ET. Check Wide on all five cameras, the overnight tide, and the camera strip on Select. See `STATUS-LOG.md` and `docs/CAM-RELAY.md`.
2. **Update both TRMNL plugins.** Install `trmnl/template.html` and `trmnl/template-x.html` in the plugin settings and confirm stale warnings. The web deploy only updates the API.
3. **Reply to the New Smyrna reader who caught the tide station.** See the 2026-11-29 draft and `STATUS-LOG.md`. The display and model now use the oceanside gauge.
4. **Review actual predictions since 2026-12-06.** Compare false alarms, missed morning holds and reopen timing against the scorecard, excluding stale days. See `CLAUDE.md` and `scripts/predict-assess.py`.
5. **Check camera demand and reliability.** Review the relay viewer log, decide whether to stream on demand and watch the watchdog on a busy Studio. See `docs/CAM-RELAY.md` and `STATUS-LOG.md` (2026-12-01 and 2026-12-11).
6. **Verify on hardware.** Test Duo layouts, Watch installation, widget push, Siri and the TV remote, camera recovery and black-frame switching. See `CLAUDE.md` and `docs/WIDGET-PUSH.md`.
7. **Backlog.** Ramp metadata, analytics, TRMNL outlook, Live Activities and screenshot refresh remain open. County outreach is on hold. See `REQUIREMENTS.md` §16.1 and `INTAKE-volusia-beach-ramps.md` §8.

## Blockers & risks
- **YouTube can refuse the home IP.** Media segments 403'd on 38.59.7.224 from 2026-11-20 until Wire3 rotated the address; stills cover viewers when it happens. Mitigations in place: quiet hours (no pulls 10pm–6am), the short-stream backoff, IPv4 only.
- **NSB cam came back 2026-10-01** after being dark upstream since 9/19 (county encoder). Nothing was migrated; the restreamer self-recovered as designed. Keep the Ormond playbook (new ID → migration → deploy) for the day a broadcast goes private or is replaced.
- **Cams depend on the home Mac Studio** (residential IP restreaming to the cams.donwb.com relay), which is a single point of failure. It has had sleep outages. Runbook: `docs/CAM-RELAY.md`.
- **The county rotates YouTube broadcast IDs without notice.** Ormond Beach has rotated twice: fixed by migration 013 and back since 2026-09-16. Expect it to happen again.
- **County GIS is an unstable upstream.** It renumbered every OBJECTID once (ff3a353 + migration 006), and that could recur. It also hangs: on 2026-12-14 queries timed out from 7:02pm ET (from prod and from a home IP alike), freezing ramp statuses.
- **Water temperature comes from one gauge, Mayport (8720218), about 90 miles north.** Trident Pier (8721604) was dropped 2026-12-14 with its sensor dark since at least 2026-11-01. If Mayport goes dark too, the temperature disappears. A local alternative, untested: sea temperature from the Cape Canaveral Nearshore buoy (41113), which needs a code change.
- **Ask spends money per question** (`claude-opus-5` typed, `claude-sonnet-5` spoken; the common shapes cost nothing via the quick path). The only gate is the chat key, which only Don's devices hold. `chat.done` logs usage per request.
- **The bundle ID is permanently frozen at `com.donwb.BeachRampTV`** for every platform. This was accepted deliberately and users never see it.

## Recently shipped
- 2026-12-19. Horizon reached the production web board and ramp detail pages and internal TestFlight on iPhone, iPad and Apple TV. Build 58 includes iPhone and iPad widgets.
- 2026-12-16. The production board now checks the last clean poll and ramp observations. Salty rotates through 145 lines across 29 groups. Apple build 51 uploaded for testing.
- 2026-12-14. The water temperature now uses Mayport alone after Trident Pier stopped reporting.
- 2026-12-11. Ormond-by-the-Sea returned on a new broadcast and the restreamer moved to normal priority.
- 2026-12-06. The prediction model moved to the oceanside gauge. Pre-open warnings for possible highs now use the trailing 21-day hold rate.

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
