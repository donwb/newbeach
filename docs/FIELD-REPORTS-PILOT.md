# Field Reports · Private pilot

One observer, one enrolled iPhone. This build adds a private journal and keeps the public forecast rules unchanged. The pilot can collect labels for future backtesting. It does not train a model, change any live verdict or ingest third-party video.

## Try it locally

Use the BeachRamp scheme on an iPhone simulator with the Debug launch argument `--field-demo`. This opens a separate journal with synthetic data and disables real report credentials and transfers. The regular beach board still fetches public conditions. Do not enter real observations in demo mode.

The integration check uses random loopback ports, a temporary schema inside a **test** database and a temporary clip directory. From `api/`, with `DATABASE_URL` pointing at local test Postgres and Xcode selected, run

```sh
FIELD_REPORT_E2E=1 go test -count=1 -run TestPhoneToStudio ./internal/fieldreports
```

This exercises the real Swift journal and HTTP client, Go endpoints, migration, historical comparison, correction, a synthetic file spanning two chunks and erasure. Ordinary Go tests skip this Mac-only check. Also run `swift test` from `apple/BeachRamp/BeachStatus` and `FieldReportUITests` in the iOS scheme.

## Check video narration on the Duo

Use iOS 1.4.1 (60) or later. Try a 30-second clip with a few seconds of surf before speaking and a pause between two sentences. Check that the note includes the last sentence. Verify that Skip and retaking a clip cancel recognition. A video can still be saved with no text.

- With an installed US English model on iOS 26 or later, the phone reads the first audio track, converts it to protected mono audio and collects final phrases through the end of the file. It removes the temporary audio after use. Earlier devices and devices without those models use the on-device speech recognizer when available.
- To recover a saved video, open its journal entry and tap **Transcribe again**. Compare the preview with the existing note. Choose **Use transcript as note** or **Keep current note**. Only Save updates the journal. The immutable original and confirmed labels stay intact.
- Check a silent video and a denied speech permission. Both should allow manual entry. Very short results prompt a review. Never upload a clip to a speech service.

## Enroll the pilot phone

iOS 1.4.1 (61) reached internal TestFlight on 2026-12-23. Reporting and the Studio receiver are already enabled. For this installation, skip the deployment steps below.

1. Install the iOS build from TestFlight. Open `beachinfo://field-reports` in Safari on the phone.
2. The owner-only directory `~/Library/Application Support/BeachFieldReports/` on the Studio holds `report.key` for the API and `archive.key` for video. Enter the contents without the trailing newline. Use a private transfer between your own devices. Never paste keys into chat, terminal output or URLs.
3. Enter the Studio’s Tailscale DNS name followed by `:8443` with no scheme or path. Save settings. You can postpone the archive settings for a voice-only test.
4. Start with a synthetic note. Confirm that the journal shows it as synced. Check the closed Duo screen, try Siri, then test a short video with Tailscale enabled. Delete the synthetic report and verify that pending deletions clear.

## Quick access after enrollment

On the closed Duo, tap **Field reports** below the conditions strip and above the ramp filters. To open this same sheet from Shortcuts, create a shortcut named **Field Reports** with a URL action containing `beachinfo://field-reports` followed by Open URLs. Add it to the Home Screen or assign it to the Action Button. The link carries no credentials and starts no recording. The separate “Siri, log surf with Beach Info” action asks for a description and saves it.

Tap **Finish speaking** before **Save**. Cancel a practice note to keep it out of the journal.

## Video progress (build 55 and later)

During a video transfer, Field Reports shows the bytes acknowledged by the Studio. With Live Activities enabled, a transfer started in the foreground also appears on the Lock Screen and in the Dynamic Island on supported phones. Tap it to return to the journal. The activity contains only the transfer phase and byte counts.

After 35 seconds without an update the activity can show **Check upload**. A failed transfer shows **Upload paused**. Open the app with Tailscale connected to resume from the Studio’s saved offset. iOS can still suspend the transfer when the phone locks. Only a matching checksum earns **Video archived** and 100%.

## Deployment reference

1. Confirm the deployment window with Don. A push to main triggers CI and a production deployment. Migration 016 adds two tables. With no `FIELD_REPORT_KEY` the routes and history recorder stay off. Keep conditions logging and the surf report enabled during the pilot.
2. Generate separate random secrets for the API and archive, for example two independent runs of `openssl rand -hex 32`. Store them in private secret storage. Configure `FIELD_REPORT_KEY` on the API. Never reuse the chat, publisher, admin or camera keys. Do not send secrets in URLs or commit them. The test fixture credentials are for localhost only.
3. Choose a private, backed-up archive directory on a mounted Studio drive. Create it in advance with owner-only permissions. Build the stand-alone receiver with `go build -o ./bin/field-archive ./cmd/field-archive` from `api/`. Run it separately from the restreamer with `FIELD_ARCHIVE_ROOT` set to the absolute directory and `FIELD_ARCHIVE_KEY` to the second secret. It listens on 127.0.0.1 port 8738 by default, overridable with `FIELD_ARCHIVE_PORT`. The installed Studio setup uses a per-user LaunchAgent named `com.donwb.field-archive` and an owner-only `~/Library/Application Support/BeachFieldReports` directory for its binary, archive key and `clips` folder. No Time Machine destination was configured at preflight. Keep the phone copy until an independent backup is verified.
4. Inspect existing Tailscale Serve mappings first. Route private HTTPS requests at the Studio's MagicDNS name to the loopback receiver, preserving `/field-archive/<uuid>`. Restrict access to authorized devices. On this Studio 443 and 9119 are in use. The private mapping on 8443 already exists. If it is missing and 8443 is free, restore it with `tailscale serve --bg --https=8443 8738`. To disable just that mapping use `tailscale serve --https=8443 off`. Avoid overwriting other services. Do not use public Funnel. The archive has no download endpoint.
5. Verify unauthenticated requests to `/api/v2/field-reports/check` and `/field-archive/<uuid>` return 401 with routes on. Check the HTTPS routing with a synthetic clip before natural use. Flight iOS only after Don requests it. Enter `beachinfo://field-reports` on the phone to open enrollment. The link accepts no credentials. The phone verifies the API key, then keeps settings in Keychain. Supply the Studio hostname with its dedicated port (such as `studio.example.ts.net:8443`) and its separate archive key. The host can be added later. Switching an enrolled host requires planning for previous files and pending deletions.
6. Try “Siri, log surf with Beach Info.” Siri asks for the description. The shortcut saves a transcript at Flagler Avenue. It never requests a video or submits to Ask. A journal button appears on the enrolled phone. Tap a report to correct its beach, note and labels. Mark labels checked only after reviewing them.

## Check the installed Studio receiver

The receiver starts in the Studio user’s login session. After a reboot, log in before checking it. Use the MagicDNS name from `tailscale serve status` followed by `:8443` during enrollment. The archive key stays in the owner-only `archive.key` file under the directory above. Keep it out of URLs, screenshots, commits and chat.

Run these checks on the Studio. Expect a running process, the 8443 mapping to loopback port 8738 and HTTP 401 without a key.

```sh
launchctl print "gui/$(id -u)/com.donwb.field-archive" | grep 'state ='
tailscale serve status
curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8738/
```

To pause the receiver, remove only its 8443 mapping, then unload its agent with `launchctl bootout "gui/$(id -u)/com.donwb.field-archive"`. This leaves its plist intact for the next login. To restore it in the current session, use `launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.donwb.field-archive.plist"` and restore the private mapping. Preserve the existing key, deletion markers and clips.

## What persists

- The [Studio video reviewer](SURF-FORECAST.md#automatic-evaluation-of-video-reports) keeps private visual counts, report labels and forecast comparisons under `~/Library/Application Support/BeachSurfReview`. It checks local deletions on every scan. Only completed videos trigger video review. The [Studio scorecard](SURF-SCORECARD.md) has a separate labels-only reader for voice and typed notes. No transcript or media is saved in the review.
- A successful Siri acknowledgment means **saved locally**. Capture uses a local UUID and observation time. The app keeps the original words and an editable note. In-app video narration requests only on-device recognition and supports a typed fallback. Voice notes use the app's existing speech recognizer. Siri and system speech availability depend on the phone's settings. The app stores no separate audio recording for voice-only reports.
- The phone proposes size, surface, shape and rides using conservative word matching. Unmentioned features stay unknown. This lightweight step runs without an LLM or a Studio round trip. Corrections and the checked flag are separate from the original words.
- The API stores observation text, labels, source, beach, revision and times in Postgres. It accepts no video. The regional nowcast history records issuance, a 15-minute comparison window, inputs and model ID once per rebuild. The clock for the weather observation is separate from the fetch time. A note uses the latest call issued strictly before observation and the most recent preceding conditions snapshot within 45 minutes. This regional estimate describes conditions at that time. Flagler-specific predictions and longer lead times need separate evaluation. A missing match stays missing. Preserve the distinction during training.
- A 30-second clip has a 256 MiB upload limit. The phone retains its own copy for playback. The journal directory is excluded from iCloud backup. Keep the phone until pending items have synced. There is no phone restore flow yet.
- The Studio accepts 2 MiB chunks, verifies SHA-256 and publishes the complete movie by atomic rename. One writer runs at a time. Transfers can retry on app activation, manual sync and system-scheduled background processing. iOS decides whether and when to run background work.
- Deleting queues removal on both services and drops local content. Pending deletions need connectivity. The database and receiver retain opaque deletion markers to reject late writes. Existing backups follow their own retention schedules. Keep media and transcripts out of logs and previews.

## Physical test and rollback

Test the fresh install, Keychain enrollment, Siri after first unlock with the screen locked, denied permissions, interruption by a call, voice with the Studio offline, a narrated landscape video, playback, poor reception, backgrounding during upload, and correction/deletion after reconnecting. Check that the public app and live camera playback still work. Use a synthetic report before recording personal media.

Pause new reports and finish pending transfers and erasures before rotating credentials or disabling either service. Unset the field key to stop the API and history capture. Stop the private receiver and remove only its own Serve mapping. The older server can run with the additive tables intact. The down migration destroys pilot data and is only for a disposable database or explicitly authorized removal.
