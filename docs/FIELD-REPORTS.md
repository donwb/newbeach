# Field Reports

Working agreement and resume point · 2026-12-17

## First outcome

Walking two dogs at Flagler Avenue, Don can dictate what he sees without
touching the phone. A short narrated video is optional. A report can be
saved while the Studio is busy or disconnected. Later, Don can see what the
app predicted **before** his observation, correct the record and delete it.
This is a private iPhone pilot. Existing public surf calls, ramp predictions,
Apple TV, Ask and the camera restreamer should continue working unchanged.

## How to run the work

The proposed first handoff is a working local pilot with an iPhone demo,
test results, a list of what still needs a physical phone and a release
recommendation. No production changes, Studio service installation or
TestFlight upload are needed to reach that handoff. Don can authorize a
release separately or include it in a future assignment.

Take one outcome through implementation, tests and review. Keep moving through
the steps below without waiting for sign-off between them. Choose reversible
details locally, including names, UI copy, schemas, test tools, retry strategy
and model experiments on synthetic data. Follow the project conventions in
[CLAUDE.md](../CLAUDE.md). Use a local feature branch for work that isn't
ready to deploy. Keep unrelated changes intact.

Interrupt Don for a decision that could cost roughly a day to undo, or would
change who gets access to his reports, where private media goes, recurring
spend, live services or the hands-free promise. Give the evidence, recommended
choice, alternative and cost of changing later. Keep working on independent
items. A progress update doesn't require a reply.

At each working milestone record the evidence and next action below. Include
a tailnet preview or a short demo when there is something to see. Keep any
preview private and use synthetic reports. Identify physical-device checks
separately. For releases, follow the current instructions from Don. Pushing
to main deploys via CI. TestFlight is a separate action.

## Implementation order

1. **Prove capture.** Add a separate report intent alongside [Ask](../apple/BeachRamp/BeachRamp/Intents/AskIntents.swift).
   Have Siri prompt for a description. Save a durable local record before
   acknowledging. Store the original transcript with a client ID, observation
   time and editable spot defaulting to Flagler Avenue. No GPS requirement.
   Exercise cancellation, interrupted saves and missing connectivity. Once
   a build is on a phone, check real Siri invocation with the phone locked,
   including after a reboot and first unlock. Verify that returned text is
   saved even if the server is unavailable. Siri recognition may need a network.
2. **Close the loop on one voice report.** Use authenticated, owner-only
   ingestion on the Go API with a scoped credential. Keep private data out
   of public responses, logs, widgets and Ask. Retry duplicate submissions
   safely. Preserve observation and receipt times separately. Show saved,
   pending and synced states. Support corrections and deletion.
3. **Match the evidence.** Archive versioned calls with issuance, target
   window, spot, input timestamps and availability times. Join each report to
   the last applicable call issued before the observation. Preserve gaps if
   the call or a sensor was unavailable. Distinguish the existing regional
   call from a future Flagler-specific forecast. Retain separate buoy IDs
   and avoid changing the trained ramp model's inputs.
4. **Add optional video.** Capture 20–30 seconds with narration in the app.
   Make a transcript useful even if media upload fails. Start with protected
   on-device storage and authenticated transfer to the Studio over the tailnet.
   Resume interrupted transfers and verify a checksum before local cleanup.
   Test the Studio being asleep, the archive drive being absent and deletion
   while a transfer is pending. Avoid silent fallback to a cloud video store.
5. **Extract observations and review.** Process queued jobs on the Studio
   separately from the restreamer, with bounded concurrency and backoff under
   load. Preserve the raw description and keep generated labels editable.
   Separate size, texture, organization and observed rides. Missing means
   unknown. Keep estimated labels distinct from confirmed observations.
   Show the previous prediction only after capture. A report never directly
   changes the live forecast.

## Pilot acceptance

- A spoken note survives relaunch, a retry creates one record, and the user
  can find, edit and delete it. No false success on failed persistence.
- A narrated clip can finish syncing after the Studio comes back. A voice
  note needs no camera permission and no video.
- An unauthorized client cannot read or write reports. Private data stays
  out of public endpoints and operational logs.
- A delayed report can be compared with a prior prediction without using
  later data. An unavailable source stays visibly unknown.
- Run Go tests with local Postgres, vet and staticcheck, shared Swift tests,
  iOS build and targeted app tests. Document remaining hardware checks,
  rollback, and results before any release.

## After the pilot

Compare Flagler observations against the existing rules on held-out swell
events. Measure overcalls and misses separately, including by lead time.
Watch for fair-weather sampling bias. Keep the Inlet and Ponce separate.
Evaluate new buoy, wind, direction and tide inputs in parallel with current
calls before promotion. Use only footage authorized for that purpose.

## Resume here

Read this section, inspect the current branch, diff and recent history, and
verify the last completed check before continuing. Update this section when
work changes hands. Keep portfolio release status in the existing repo files.

- **Backend** — `47f53de` deployed with migration 016. Private reporting and history enabled.
- **Feasibility** — a temporary copy of the iOS project built for the
  simulator with a separate String-parameter report action. Xcode generated
  both new shortcut phrases and retained Ask. This checked compilation and
  metadata only. The temporary action did not save anything.
- **Local pilot** — branch `feature/field-reports` has the phone journal,
  App Intent, video recorder, private API, migration 016 and separate
  Studio archive receiver. See the [pilot runbook](FIELD-REPORTS-PILOT.md).
  Check in before any TestFlight upload.
- **Verification** — the synthetic Swift-to-Go test exercised both services
  and Postgres including a multi-part file and deletion. The unsigned Release
  build contains the report phrases. The simulator can save a typed report,
  reopen it after relaunch and delete it. No recording or real credentials
  were used. The preview is independent of the production API.
- **Pilot decisions** — use deterministic on-phone label suggestions until
  reviewed examples justify a model. The Studio serializes archival writes.
  Defer compute-heavy inference and training. Keep a local movie for playback
  until explicit deletion. Use an editable location instead of collecting GPS.
- **Preflight** — the Studio already serves two apps on 443 and 9119.
  The client also accepts a dedicated tailnet HTTPS listener on 8443.
  Swift tests, the unsigned Release build, Go race tests, vet and staticcheck
  passed. A temporary loopback receiver resumed a synthetic upload across
  a process restart, verified the digest, deleted it and rejected a replay
  after a second restart. All temporary receivers stopped.
- **Studio** — the per-user LaunchAgent listens on loopback 8738 through
  tailnet-only HTTPS 8443. Verified authorization, resumption, digest,
  owner-only file mode and deletion from the Studio using synthetic bytes.
  Existing proxy mappings were preserved. The 443 proxy returned 502 because
  its target on 8780 was offline. See the [backup and restore checks](SURF-SCORECARD.md#monitor-and-recovery).
- **Duo outer display** — checked native 1398 × 2034 captures. The form now
  keeps Save and Cancel visible when scrolled down. All three UI tests passed
  on the closed Duo and iPhone 17 Pro. The unsigned iPhone Release build passed.
- **2026-12-20**. Build 59 is in internal testing. Real video uploads,
  narration and the earlier forecast have reached the private scorecard.
  The Live Activity can prompt the observer to reopen the app to finish.
- **Forecast evaluation**. [Flagler surface v1](SURF-FORECAST.md) went live
  on 2026-12-19. Score the published call and the regional baseline on the
  same confirmed visits. Exclude practice notes. The Ponce buoy replay
  measures offshore height separately.
- **2026-12-22**. iOS 1.4.1 (60) reached internal TestFlight with full-clip narration
  and a preview before replacing a saved note. See the [Duo checks](FIELD-REPORTS-PILOT.md#check-video-narration-on-the-duo).
- **2026-12-23**. Internal build 61 carries the narration changes. The server now
  uses Shoulder between Chest and Head. Keep the picker value when narration
  describes a range of waves. The [scorecard](SURF-SCORECARD.md#breaking-wave-size)
  reports adjacent sizes separately from exact matches.
- **Next**. Check narration, locked Siri and the upload reminder on build 61.
  Continue collecting observations for the private surface trial.
