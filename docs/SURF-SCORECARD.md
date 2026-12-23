# Private surf scorecard

Run `tailscale serve status` on the Studio and open the HTTPS address on port 9443 from a device signed in to the owner's Tailscale account. Refresh to read the latest local archive. The scorecard runs independently of the public app.

The installation commands use the Studio checkout of `feature/flagler-surf-forecast`. Keep local addresses, storage identifiers and keys out of the public repository.

## Reading the dashboard

- Select a history length and 1, 3 or 6 hours. Each point uses the original Ponce forecast and its matched buoy measurement. The horizontal axis is the issue time in Eastern time. Tap the chart for a reading or expand the table to review the largest misses or newest 100 calls. A star identifies forecasts that carried the last reading forward.
- The headline is mean absolute error in feet. Holding the last reading steady is the baseline. Both calculations use the same forecasts with known outcomes, including carry-forwards. The error trend uses the latest 24 graded calls up through each plotted issue within the selected range. Overlapping forecasts can share observations. This view alone cannot establish that the model improves on new conditions.
- The beach log compares the saved regional call with user-confirmed size and surface. Unconfirmed labels are visible and excluded from scores. A report inside a top Flagler window describes a single visit. Comparing two windows still requires observations of both. See [the grading conventions](SURF-FORECAST.md#automatic-evaluation-of-video-reports).
- Tailscale Serve proxies only port 9443 to loopback 8745. The service checks the owner using the [Tailscale Serve identity header](https://tailscale.com/docs/features/tailscale-serve) and rejects missing, repeated and unrelated identities. Trust the Studio itself. Local processes can talk directly to the loopback port. Only the dashboard page is served. Never expose the directory or use Funnel.

## Breaking wave size

The **Exact size** total still counts only matches with the confirmed picker value. The next line splits all graded sizes into exact, close and missed. Close means one picker step high or low. Flat requires an exact match. The same rule applies to mixed and organized surf. For example, if the observer chooses Shoulder, a Head call is one high and Chest is one low. Narration adds context and never overwrites the selected size or changes the score. Surface grades are independent.

The 2026-12-22 size comparison scores the app, the raw Ponce buoy category and a [period and direction adjustment](SURF-FORECAST.md#flagler-size-experiment) on the same visits. Only paired visits in the selected dates and source appear in the trial tables. The original trial and the new trial with Shoulder have separate counts. The earlier size total still includes every graded report. Only the new panel requires all three predictions to have been archived before the visit. Historical replays are separate.

## Paired surface forecasts

The Flagler Avenue comparison shows the original rules and Flagler surface v1 on exactly the same visits. Before the December 19 rollout, the app supplied the original regional line and the Studio supplied the Flagler prediction for the half hour, issued up to 90 minutes before the visit. The original line must be recognized and less than 15 minutes old. After rollout the actual published Flagler label and baseline are recorded together under the same 15-minute limit. A fallback issue without a Flagler prediction stays unpaired. A confirmed surface label is required. Clean accepts Clean or Glassy. Other labels require an exact match. The report source and time filters apply to both scores.

Each eligible entry shows issue times and either the Studio’s dominant factor or a live app marker. App-only reports still count toward regional totals. Changing a label or deleting a report updates both scores when the reviewer or voice reader refreshes. The next forecast is the next available daylight interval from a recent issuance and is separate from the scored visits. The comparison includes earlier shadow forecasts with different lead times. It cannot isolate the contribution of a single input.

## Surface v2 and video

The [Studio trial](SURF-FORECAST.md#surface-v2-trial) compares the live v1 app label with the latest strictly earlier v2 forecast on the same confirmed Flagler visits. Live v1 must be under 15 minutes old. The frozen v2 snapshot must be at most 40 minutes old and contain a prediction for the visit’s half hour. A missing call, abstention or version mismatch leaves the visit unpaired. Siri, notes and video all count. The displayed current trial is separate from scored calls.

The wind arrow and moving strokes point downwind, with north up. An east wind moves west. The card uses the most recent archived NSB airport observation for up to 90 minutes, then falls back to the current half hour in a recent land forecast. It labels the source and time in Eastern time. Refresh to replace an expired reading. Calm wind has no arrow. Reduce Motion leaves a fixed arrow. The animation indicates direction only.

The standalone scorecard embeds `web/js/wind.js` and `web/wind.css` during installation. For in-place upgrades, write `board.board_template()` from the source checkout to the installed `board.html` alongside the matching board script. The private server still serves just one page.

The video table compares confirmed Choppy and Textured clips for the selected dates. Each cell is the median of available per-clip measurements. A dash indicates a missing measurement. Expand **Video measurements** in the log to inspect any measured clip. Changing filters, correcting labels or removing a report updates the groupings. Media and narration remain outside the dashboard.

## Voice reports

The protected GET /api/v2/field-reports/labels route returns the latest 1,000 active Siri and note observations. It allows structured labels and forecast evidence including issue time, version, published line, surface and original baseline line. It omits IDs, transcripts, edits to the free text and videos. It uses the existing private report credential and the existing history table. No migration or phone update is required.

The Studio reader is enabled as of December 17, 2026. The commands below are for restoring it on a fresh installation. Without the enable file, the dashboard says Awaiting API. The five-minute monitor replaces its local projection on success, including edits and removals. Failed reads leave the previous projection intact. The dashboard excludes it after 20 minutes. Raw responses and keys never enter the page. The Studio keeps using the existing movie reviewer for video observations, avoiding double counting.

```sh
root="$HOME/Library/Application Support/BeachSurfBoard"
touch "$root/voice.enabled"
launchctl kickstart "gui/$(id -u)/com.donwb.surf-monitor"
python3 -B "$root/board.py" check
```

## Monitor and recovery

The dashboard, monitor and backup jobs use the owner's macOS login. After reboot, log in to resume. The monitor runs every five minutes. It checks the collector, recent grading run, video reviewer, optional voice sync and encrypted backup. Check the scorecard for staleness and look for local macOS notifications when monitored failures appear, persist for a day, or clear. Delivery depends on notification settings. There is no remote watchdog for a sleeping or offline Mac. The scorecard calculates age when loaded, including the monitor's own last check.

```sh
root="$HOME/Library/Application Support/BeachSurfBoard"
for mode in serve monitor backup; do
  launchctl print "gui/$(id -u)/com.donwb.surf-$mode" | grep -E 'state =|runs =|last exit|run interval'
done
python3 -B "$root/board.py" check
```

The separate `com.donwb.surf-backup` agent checks every 15 minutes and uses Restic every six hours on Elements. It cannot delay voice sync. The repository probe times out after 45 seconds. The dashboard reports the last successful backup time and the stage of a failed attempt. Both the physical volume UUID and repository ID are checked before backup. Missing or substituted drives cause an error and a later retry. Once a week it checks the repository and reads the backup data. The installed recovery key is a random owner-only file at `~/Library/Application Support/BeachSurfBoard/recovery.key`. **Store an independent copy in a trusted password manager.** If the Studio disk fails and no other copy exists, the encrypted repository cannot be recovered. Never paste the key into chat, command arguments or logs.

If Elements fails, the scheduled job also maintains an independent encrypted repository under `BeachSurfBoard/local-restic`, using the same key and its own pinned repository ID. It checks the first snapshot and repeats the integrity check weekly. It skips local writes below 20 GiB free. Local copies can recover deleted files but will be lost with the Studio disk. Both histories persist until explicitly retired. The dashboard keeps the external warning active while showing local status separately. The job exits with a failure for a failed external attempt even if local recovery succeeded.

A manual backup can succeed while macOS blocks a background job from opening the external volume. Check the Studio for a removable-volume access request for the scheduled Python job. Verify the result using `launchctl kickstart "gui/$(id -u)/com.donwb.surf-backup"` and look for both `ok` and `scheduled` set to true in `backup.json`. The local fallback uses `local.json`. To check the fallback restore, set `RESTIC_REPOSITORY="$root/local-restic"` in the recovery commands below.

Snapshots include the public forecast data and models, private derived review files, finished video archive and deletion markers. The backup omits partial uploads, enrollment credentials and the recovery key. The server database and original report text need their own recovery plan. A deletion in the journal does not erase historical encrypted snapshots. Review retained data and available space periodically.

To verify a recovery, restore into a new owner-only directory. Do not overwrite the running receiver. Reconcile current phone and server deletions before reintroducing any clip. Leave deletion markers in place.

```sh
umask 077
root="$HOME/Library/Application Support/BeachSurfBoard"
export RESTIC_REPOSITORY="/Volumes/Elements/BeachSurfBackup"
export RESTIC_PASSWORD_FILE="$root/recovery.key"
restic snapshots
restic check --read-data
restore_dir=$(mktemp -d "$root/restore.XXXXXXXX")
restic restore latest --verify --target "$restore_dir"
```

## Fresh installation only

The current Studio has already been initialized. Use Python with NumPy, the existing collector, video reviewer, Tailscale, Restic and an external drive. Configure the actual volume UUID and mount point in protect.py before a new installation. The initializer refuses to reuse an existing repository. The installer copies the current scripts and template to the private application directory. A Git update alone does not change the running job.

```sh
python3 -B scripts/surf/protect.py --init
python3 -B scripts/surf/install_board.py
for mode in serve monitor backup; do
  launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.donwb.surf-$mode.plist"
done
tailscale serve --bg --https=9443 http://127.0.0.1:8745
```

For an update, pause just the affected agent using `launchctl bootout "gui/$(id -u)/com.donwb.surf-serve"` or its monitor equivalent and restore it using bootstrap after updating the files. Preserve the recovery key, owner file and repository ID. To disable only the dashboard proxy use `tailscale serve --https=9443 off`.
