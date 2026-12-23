# Ponce wave forecast and Flagler surf windows

**December 23, 2026.** The API runs Flagler surface v1 for the shared surf line. The Studio continues to issue forecasts for daylight sessions and evaluate reports privately. Ponce height projections and session rankings stay on the Studio.

The local replay and installation commands use the Studio checkout of `feature/flagler-surf-forecast`. The live forecast runs from `main`.

## Live surf line

The Go port in `api/internal/predict/surface.go` evaluates the current half hour using the API’s configured NWS land and marine gridpoints. It runs independently of the Mac, including at night. Grid revisions can differ from an earlier Studio prediction. The API keeps the buoy height label, current observation timestamp and official rip text. Existing clean-day quality tiers still require the usual buoy and wind criteria. A Textured result uses its own short rotating lines.

Check `surf_report.model_version` on `/api/v2/outlook` for `flagler-surface-v1` or `surf-rules-v1` when the buoy has a reading. Missing or stale grids, a flat observation, or an abstention keep the original rules. The server caches grid pairs for 20 minutes, limits stale reuse to 45 minutes and rejects updates older than 12 hours. Set `FLAGLER_SURFACE_ENABLED=false` to roll back the classifier alone. The API archives the chosen report, inputs and original baseline together. Confirmed reports are evaluation data. They do not automatically change the coefficients or thresholds.

The current report uses buoy height. Outlook cards use each day's maximum marine forecast. A shoulder-high forecast and a head-high observation can coexist. The wind arrows use the opposite bearing from the meteorological source direction. They do not change forecast inputs.

## Flagler size experiment

On 2026-12-22 the Studio began comparing two Ponce size estimates with the published app call. On 2026-12-23 the shared height labels gained Shoulder for values from 4.5 ft up to, but excluding, 5.5 ft. Head now starts at 5.5 ft and Overhead still starts at 6.5 ft. These are approximate bands on the model input. A buoy reading cannot tell us the height of each breaking wave. This change leaves the wind, period, surface and hazard rules alone.

- Each new hourly Ponce issue saves a `breaker` field with the version, input time, buoy height, dominant period, mean wave direction, unadjusted category and experimental category, or null on abstention. The collection job never reads reports.
- `flagler-size-v2` adds Shoulder to both estimates. The scorecard keeps the earlier v1 calls in a separate table and always uses the original saved labels. Both versions use the latest available 41070 sample at issuance. The reference uses the app's size thresholds directly. The trial uses the same thresholds on `H * sqrt((T / 10) * cos(direction - 65°))` with H in feet and T in seconds. This is a relative index. The 10-second reference and existing 65° shoreline bearing are assumptions. No beach heights were fitted. The index does not resolve sandbars, breaking depth or swell mixtures.
- The [private scorecard](SURF-SCORECARD.md) compares exact matches on the same confirmed Flagler visits, including after sunset. Use the latest strictly earlier issue within 75 minutes. Require a sample no older than two hours at the visit, an eligible app size and a valid incoming direction. Never skip an abstention to substitute an older call.
- Run `python3 -B scripts/surf/breaker.py` for historical diagnostics. This checks the archived 41070 input against its saved digest. Historical estimates never enter the prospective scorecard.
- Keep `breaker.py` with both the collector and the board during upgrades. For height vocabulary changes, update `evaluate.py` in the board and reviewer, sample all bands in `api/cmd/surf-catalog` and refresh the installed reviewer catalog. Verify it still recognizes the original phrases. A changed rule needs a new version. Preserve all prior issues.

## Local surface comparison

Starting December 18 at 10:10 pm ET, new snapshots contain `flagler-surface-v1` alongside the unchanged `flagler-window-v2` rankings. Each half hour has a label, a reason and, when available, a breakdown of the score in `row.surface`. The private [scorecard](SURF-SCORECARD.md) compares eligible calls against confirmed reports. Old snapshots never get retroactive predictions. Changing the classifier requires a new version and a new comparison cohort.

The initial heuristic assumes a 65° onshore wind bearing. It combines the onshore and cross-shore components, gusts, wind shifts, wave height relative to period, and a short secondary period when available. A three-hour history from the same frozen NWS grid supplies a residual chop estimate with a one-hour half-life. These are modeled winds, including earlier intervals in the grid. A missing interval keeps its original age. The classifier needs at least four prior half hours to call it clean. Missing inputs, flat seas or insufficient evidence can leave a half hour unclassified.

The labels are Clean, Textured, Choppy and Blown out. The score is an experimental rule with provisional thresholds, independent of rip outlooks and session ranking. It does not predict whether waves peel or whether the water is safe. The two initial beach observations informed development and stay outside prospective scoring.

## Surface v2 trial

The Studio began issuing `flagler-surface-v2-trial1` at 10:45 pm ET on December 22, 2026. The working distinction is that textured water has small waves in mixed patterns with little form. Choppy water changes faster, with more frequent short disturbances and whitewater both outside and inside the break. Coherent breaking waves can also leave a lot of foam.

- Each half-hour collection stores a separate `surface_trial` in the compressed window snapshot. It covers the current and following two half hours, including darkness. The original v1 rows, hazards and session rankings retain their existing meaning.
- The last 12 [NSB airport observations](https://api.weather.gov/stations/KEVB/observations?limit=12) supply up to four hours of speed and direction. Use the latest reading available by the target time and issuance. Blend its wind vector with the local grid at 70% weight when fresh, decaying linearly to zero over 90 minutes. Reconstruct six prior half hours the same way. Grid winds still work during a station outage. Airport wind can differ from the beach.
- Keep the v1 wind exposure, gust, shift, residual chop and strong wind rules. Add up to three points for the wind-wave fraction of combined squared heights when the marine grid supplies wind waves and swell. Otherwise use the shorter available period, from zero points at eight seconds to three at five seconds. Add one point for distinct periods at least three seconds apart with the shorter at most seven seconds, and one for swell directions separated by roughly 45° or more. The first snapshot lacked separate heights and directions. Periods alone cannot identify the origin of the waves.
- The proposed score starts Textured at 3 and Choppy at 11. Short period alone cannot force Choppy. Only later visits can test it. The collector never reads labels or video, and the [trial score](SURF-SCORECARD.md#surface-v2-and-video) never reconstructs missed forecasts.
- Keep `surface_trial.py` with the collector, board and reviewer when updating their copies of `collect.py`. Keep `sea_state.py` with the video reviewer. Bump the corresponding version before changing a rule or metric. Keep old snapshots intact.

## Buoy feed failover

The hourly collector tries the NOAA ERDDAP relay for each station separately. For transport errors, wrong schema, invalid data or missing eligible observations it tries [NDBC realtime2](https://www.ndbc.noaa.gov/data/realtime2/). Direct wind direction uses WDIR, and north at 360° becomes 0°. The model still uses its original units, a 45-minute delay and a one-hour freshness window after that delay. Inspect `ponce.feeds` in status or `feeds` on an issue. The input archive contains normalized JSON and the original text for direct feeds. Historical training continues to require the full relay history.

If both feeds fail for Cape or offshore wind, a fresh Ponce reading can supply a marked hold-steady forecast. Missing Ponce leaves the previous issue intact for the next retry. Optional tide or local weather outages leave that display context empty. The next successful grade refreshes outstanding matches within 48 hours. No forecasts are fabricated for missed cycles.

## Automatic collection on the Mac Studio

The per-user LaunchAgent `com.donwb.surf-collector` is installed as of December 17, 2026. It starts at login and wakes at minutes 25 and 55. Each wake captures a new Flagler forecast. The hourly Ponce cycle begins at minute 25. A failed source can retry on the next wake without repeating the other successful forecast. A file lock prevents overlapping runs. Launchd can coalesce missed wakes after sleep. Only the current forecast is recorded, using the time the inputs were actually available. Log in after a reboot.

The private working directory is `~/Library/Application Support/BeachSurf`. It contains a copy of the collector, independent of the Git checkout. The collector never accesses report credentials, journals or media. It has no listening port. The temporary tailnet preview links only to `data/windows/window.html`. Reload the page to see new issues. The archive continues if that preview server stops. No copy goes to the production site.

### Check the installation or look up a walk

```sh
root="$HOME/Library/Application Support/BeachSurf"
job="gui/$(id -u)/com.donwb.surf-collector"
launchctl print "$job" | grep -E 'state =|runs =|last exit|Minute'
python3 -B "$root/collect.py" --status
python3 -B "$root/collect.py" --at 2026-12-17T13:35:00-05:00
tail -20 "$root/errors.log"
```

The job normally exits after each collection. Expect exit code 0 between runs. Check the last successful `issued` times in Unix seconds as well as `errors`. An unavailable required source leaves its previous archived forecast intact. A successful download may still produce a missing prediction or no pick. Inspect `method`, `rip` and `reasons`. To retry a failed cycle, run `launchctl kickstart "$job"`.

Use the actual observation timestamp with UTC offset for `--at`, even if a report uploaded later. This reads only saved forecasts. It returns the latest strictly earlier issue covering the observed half hour, up to 24 hours old. It skips a forecast issued partway through that interval because its first row begins in the next half hour. Keep missing values, no-picks and lead time in the analysis. No match returns `null`.

### Preserve and replay

- Back up the entire `data` directory. It holds compressed `windows/snapshot-*.json.gz` files, frozen `model.json`, Ponce `issue-*.json` and matching `inputs/input-*.json.gz` files. The first manual forecasts were imported too. Those earlier Ponce issues have hashes only, with no per-issue input bundle. The collector retains history indefinitely. At the initial compressed sizes allow roughly 0.5 GB a year. The separate [Studio monitor](SURF-SCORECARD.md) backs up the archive to an encrypted repository on Elements.
- Use `windows.py --replay` below with either a manual JSON or a compressed snapshot. Replaying in a scratch folder leaves the installed preview alone. The Ponce collector uses the original frozen coefficients and a rolling 48-hour NOAA download. It writes hashes for the model and each input. No retraining happens on schedule.
- `data/prospective.csv` tracks Ponce forecasts only. It is empty apart from its header until an issued target's full verification interval has elapsed and a matching measurement has arrived. Each successful buoy cycle rechecks issues less than 48 hours old and preserves older scores. A long outage can leave gaps. Field reports require separate review and matching.

### Installation and pause

For a **new** installation only, first populate `build/surf` using the manual archive fetch below. The installer requires Python 3.11+ with NumPy, embeds that interpreter path in the plist and refuses to overwrite an existing installation. Run as the logged-in Studio user.

```sh
python3 -B scripts/surf/install_collector.py build/surf
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.donwb.surf-collector.plist"
```

To pause for this login, run `launchctl bootout "$job"`. The bootstrap command restores the job. For code updates, unload the job, preserve the entire data directory and replace the installed scripts and template together before loading it again. Keep the original model with its version. Changes to the estimator require a separate version and archive.

## Automatic evaluation of video reports

The Studio now runs `com.donwb.surf-review` separately from the public forecast collector. It wakes at login and every five minutes while logged in. The field receiver publishes a completed clip only after checking its digest. The reviewer ignores partial files, symlinks and deletion markers. It looks up each completed movie's UUID through the existing authenticated single-report GET. Only video reports, including narrated clips, are discoverable this way. The [private scorecard](SURF-SCORECARD.md) uses a separate protected labels route for Siri and text notes once the API change is deployed.

The read-only analysis uses two separate inputs. FFmpeg decodes just the video stream locally. Reviewed labels come from the matching report, including corrections made on the phone. The reviewer never sends media to another service, transcribes the clip, or retains the report's prose. Its owner-only `review.json` contains private derived data, including identifiers, timestamps, labels, forecast evidence and aggregate visual counts. Keep that directory out of Git, shared previews and logs. No model weights or production responses change.

### Inspect results on the Studio

```sh
root="$HOME/Library/Application Support/BeachSurfReview"
job="gui/$(id -u)/com.donwb.surf-review"
launchctl print "$job" | grep -E 'state =|runs =|last exit|run interval'
python3 -B "$root/evaluate.py" --summary
python3 -B "$root/evaluate.py" --latest
```

The summary counts each completed report once. Only confirmed, ready reports enter the comparisons. The private latest view includes the most recent ready report by observation time, even if still unconfirmed. Times in seconds are Unix timestamps. On first install wait for the first run to finish. The summary file is published atomically.

- **Regional call.** The API freezes its line and issue time with the observation. Accept only a call strictly before the observation and less than 15 minutes old. The installer runs `api/cmd/surf-catalog` against the actual Go renderer to identify exact lines. Changed or unrecognized wording stays ungraded. This lookup infers the original category from the rendered text. It never uses later measurements to reconstruct a forecast.
- **Grading convention.** Compare the regional height label to confirmed size, including Flat. Blown-out lines leave size unstated. Treat clean_small and good as clean, accepting either Clean or Glassy. Compare choppy and blown directly with Choppy and Blown out. Skip surface for flat and firing and skip any unreported field. These are coarse pilot comparisons. Shape, rides and foam counts have no corresponding prediction.
- **Flagler window.** Use the frozen half hour covering the walk, with its original version, score, weather, hazard and 90-minute ranking. Group confirmed surfaces by best, alternative, outside or no pick. Other spots and missing coverage stay separate. A single choppy observation in the top window cannot establish that another time was better.
- **Corrections and removal.** The reviewer refreshes reports every 30 minutes during the first day, then daily. It reuses visual metrics while the clip and detector version are unchanged. A missing API report clears the comparison and visual data and waits for sync. Network errors exclude stale records from grades and trigger retries. A missing clip or local deletion marker removes the result on the next scan. Recheck after reconnecting the phone. Up to 12 pending lookups run per pass.
- **Troubleshooting.** Check the summary for `awaiting_report`, `api_error`, `comparison_error` or `video_error`. Check enrollment and connectivity, forecast archive availability, FFmpeg and NumPy as applicable. The agent suppresses diagnostic output to protect private paths. Run `launchctl kickstart "$job"` for another scan. Normal refresh intervals still apply.

### Install or pause the reviewer

For a fresh setup, first install the Studio forecast collector and field receiver. Use Python with NumPy, FFmpeg and Go. The installer copies the scripts and public catalog into a new directory and references the existing report key at runtime. It refuses to overwrite a previous installation.

```sh
python3 -B scripts/surf/install_review.py
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.donwb.surf-review.plist"
```

To pause for this login, run `launchctl bootout "$job"`. This leaves the receiver and forecast collector running. Refresh the installed copy deliberately when changing the visual model, grading policy or phrase catalog. Re-evaluate cached results before combining versions.

## Visual check for an individual beach clip

Run `python3 -B scripts/surf/visual.py "$movie"` with the local movie path in `movie`, FFmpeg on PATH and NumPy installed. This manual experiment reads video only. It accesses no report, labels, audio or forecast and writes only aggregate measurements to standard output. Keep the movie and any review frames private. The separate scheduled reviewer runs the same analysis on completed clips.

Since 2026-12-22 `bright-bands-v2` samples five frames per second for up to 30 seconds. It keeps the high-contrast sky check and also looks for changes in brightness in either direction and in the difference between blue and red. A straight edge must have support across at least 10 of 12 strips. Overcast water can be brighter than the sky. Prefer a quiet region above the line and cap each strip’s vote so a few bright breakers cannot dominate. Sample water about 1–10% of image height below the line.

Coverage counts detections. Check the location of the estimated horizon separately. No review frames are retained.

For each of four grayscale thresholds, count frames where at least six strips each show two or more separate bright bands. A row qualifies when over 40% of that strip exceeds the threshold. Short gaps merge and isolated specks drop out. Compare the counts against the number of tracked frames. Missing horizon coverage is unknown. Repeated frames sample the same foam. Brightness, glare, tilt, zoom and distance to shore affect the counts.

Use the fixed-threshold analysis as a check for persistent visible whitewater after visual review. It cannot measure height, period, chop, wave count or rideability. Compare against independently reviewed clips with different conditions and similar framing before considering any use in model scoring.

### Three water zones

`water-zones-v1` uses the same frames and horizon, with a separate 216 × 54 sample spanning 1.5–24% of the shorter image dimension below the line. Within each vertical strip, normalize luminance using distant water and the bright end of the distribution. Require at least five seconds of usable samples and 70% coverage. Estimate the first break from two consecutive rows with repeated bright patches spanning at least a fifth of the width. Split the remaining depth evenly between the breaking zone and inside water. Missing contrast, heavy clipping or an unsupported break can leave the whole clip unmeasured.

- Outside, count isolated bright area, mean horizontal contrast and the fraction of pixels changing by at least 10% of relative contrast in 0.2 seconds.
- At the break, measure how much bright area has neighbors on both sides at similar depth. A long bright crest scores higher than scattered patches.
- Inside, measure bright area, the share of bright pixels also bright one second later, and newly bright area per second. Renewal can exceed 100% if pixels brighten repeatedly. Skip temporal comparisons across missing samples.

These are image coordinates. A pan, zoom, glare, camera shake or sand in the near zone can change the results. A bright pixel after one second can be different foam. Use steady, similarly framed clips to test repeatability. No video classification or webcam ingestion runs in production.

## Flagler Avenue session preview

Run the window experiment from the repository root with Python 3.11+ and the standard library.

```sh
python3 -B scripts/surf/windows.py build/surf --fetch
open build/surf/windows/window.html
# Render the saved decision offline, preserving the issued ranking.
python3 -B scripts/surf/windows.py build/surf --replay build/surf/windows/snapshot-1797529990.json
```

Use an existing snapshot filename on this machine. Each manual fetch saves the original inputs, issue time, version and result together under ignored `build/surf/windows/snapshot-*.json`. Preserve those files for prospective scoring. Only the self-contained HTML is needed to view the result. It is a frozen forecast. A failed required fetch leaves the previous dated page in place.

- Compare 60, 90 (default) and 120 minutes for the remaining daylight today and for tomorrow, in New York time. The [Melbourne surf bulletin](https://forecast.weather.gov/product.php?site=MLB&issuedby=MLB&product=SRF&format=CI&version=1&glossary=0) supplies the FLZ141 daily rip outlook, sunrise, sunset and regional breaking surf. Only full future half hours inside daylight qualify. Longer sessions need uninterrupted coverage.
- Use [local wind and gusts](https://api.weather.gov/gridpoints/MLB/42,92) and [marine wave height and period](https://api.weather.gov/gridpoints/MLB/46,93). Grid updates expire in 12 hours, the bulletin in 24 hours and [active coastal alerts](https://api.weather.gov/alerts/active?zone=FLZ141) in 30 minutes, all measured at issuance. Missing rip outlooks, other relevant alerts, missing inputs, thunder in either grid or thunder probabilities of at least 15% exclude a half hour. These are experimental filters. The page cannot establish water safety or track changes in warnings.
- Starting with `flagler-window-v2`, the daily Low, Moderate or High rip outlook and a standalone Rip Current Statement are hazard information. Neither changes wave scores or timing. The preview emphasizes High outlooks and statements, omits jokes for those cases and retains other overlapping alerts as exclusions. [NWS rip current definitions](https://www.weather.gov/safety/ripcurrent-faqs) apply throughout the forecast. The first collector run after a version change issues a new snapshot without altering earlier records. Version 1 suppressed High days. Treat those old missing scores as exclusions from the earlier model, never as evidence of poor surf.
- The ranker assumes an east-facing beach. It penalizes onshore wind more than cross-shore wind, caps wave benefits and rejects seas below 1.5 ft, periods below 6 seconds, wind at least 20 mph, gusts at least 25 mph or onshore components at least 12 mph. The session score weights the average 60% and weakest interval 40%. Break ties earlier. Show the best non-overlapping alternative, treating a gap below three points as a near tie. These cutoffs and weights are provisional.
- [NOAA station 8721120](https://tidesandcurrents.noaa.gov/noaatidepredictions.html?id=8721120) supplies tide context. A Ponce model issue up to an hour old can provide a separate wave comparison within 30 minutes of a half-hour midpoint. Flag differences of at least 1.5 ft. Neither influences ranking.
- Compare future reviewed Flagler observations only to snapshots issued before the observation. Track whether the predicted conditions matched at the observed time. A single walk cannot establish which of two windows was better. For that, compare paired observations from both windows on the same day and keep near ties separate.

## What we measured at Ponce

The first baseline holds the most recent available Ponce height steady. The live app only issues a regional current estimate, so it has no equivalent three-hour prediction to beat. A buoy reading cannot establish face height, clean lines, rideability or whether someone would paddle out at Flagler.

At each horizon, fit three ridge regressions for the change in feet from the last Ponce reading. Each uses the same training rows. The first uses Ponce height, period, direction and changes over 1, 3 and 6 hours. The next adds colocated offshore wind, including speed, recent change and alignment with wave direction. The third adds Cape wave features. Select the smallest validation mean absolute error separately for each horizon, including the steady baseline. The combined model won all three.

- Train during calendar 2025. Choose on January–June 2026. Test July 1 to December 17, 2026 at 17:00 UTC. Never train on a target that could cross a cutoff. Scaling uses training data alone.
- Replay hourly issues at half past. Only use readings measured at least 45 minutes earlier and no more than another hour old. Test a 90-minute delay separately. Score the nearest measurement within 30 minutes of the target, preferring an earlier reading on a tie. Missing targets stay missing.
- Historical mirrors can revise data and omit actual publication times. These are retrospective simulations. Errors from adjacent hours overlap. The week-level bootstrap is a sensitivity check, with only 21 represented weekly blocks. Future improvements need another untouched test window.

### Mean absolute error in feet on identical complete hours

| Lead | Hours | Hold steady | Ponce | + wind | + wind and Cape | Gain |
|---|---:|---:|---:|---:|---:|---:|
| 1 h | 2,879 | 0.293 | 0.301 | 0.279 | 0.273 | 6.7% |
| 3 h | 2,876 | 0.401 | 0.413 | 0.379 | 0.366 | 8.8% |
| 6 h | 2,872 | 0.521 | 0.546 | 0.506 | 0.487 | 6.6% |

**Coverage matters.** Complete inputs and a target existed for about 71% of scheduled hours. Station 41069 has a large gap from September 9 to October 15. When features are missing, carry forward the fresh Ponce height explicitly. Without a recent Ponce height, make no estimate. Counting these fallback hours, the three-hour comparison covers 4,038 of 4,069 scheduled hours, including 1,162 carry-forwards. Error drops from 0.393 to 0.368 ft (6.4%). The equivalent one- and six-hour gains are 5.0% and 4.7%.

**Limits.** On complete hours, six-hour calls came in at least a foot too low 244 times and at least a foot too high 78 times. Some targets spike for a single reading. Keep them in the score. The nominal 80% error bands calibrated early in 2026 covered only 69–76% on test, so the preview shows observed errors instead of a claimed confidence level. Under a 90-minute delay the three-hour combined model still beat the steady baseline, 0.409 vs 0.447 ft. Treat the gain as preliminary.

## Reproduce

Use Python 3.11+ with NumPy (tested on 2.5.5) and run from the repo root.

```sh
python3 -B -m unittest discover -s scripts/surf
python3 -B scripts/surf/forecast.py build/surf --fetch
python3 -B scripts/surf/render.py build/surf
```

Open `build/surf/surf.html`. This manual backtest and its self-contained page use only public data. The Studio collector runs independently of this command.

- The fetch command downloads the three archives and local forecasts. Run it manually for research, since it downloads the full history each time. It writes a new time-stamped `issue-*.json` using exclusive creation, with source hashes, input timestamps, forecast values and fallback status. Keep these files for future grading. A failed download aborts issuance. A missing measurement within a successful download uses the fallback above.
- Running without `--fetch` replays local inputs. This generates a cached snapshot without recording a new forecast. `backtest.csv` contains the matched retrospective set. `score.json` records errors, coverage and delay sensitivity. `prospective.csv` scores older saved forecasts only after their entire verification window closes and a measurement exists. Revisions can affect later scores. Retain raw inputs separately when freezing a benchmark.
- Use the timestamped issued forecasts for comparison with future observations. For any given beach report, only consider calls issued before the walk, matched by target window and spot. Treat walk observations and offshore targets as different outcomes. The beach journal continues to show the earlier regional estimate.
- Next experiment: use wind forecasts archived **as issued** to anticipate building seas. Compare against a simpler local-wind baseline. Avoid observed future wind, post-processed reanalysis or the latest forecast substituted for a historical issuance. Evaluate surface, shape, size and rides separately against reviewed beach reports. Tide effects on a particular sandbar remain uncalibrated.

## Sources

[NOAA CoastWatch](https://coastwatch.pfeg.noaa.gov/erddap/info/cwwcNDBCMet/index.html) supplies the [Ponce wave buoy 41070](https://www.ndbc.noaa.gov/station_realtime.php?station=41070), [Ponce wind buoy 41069](https://www.ndbc.noaa.gov/station_page.php?station=41069) and [Cape Canaveral Nearshore 41113](https://www.ndbc.noaa.gov/station_page.php?station=41113). We retain distinct station IDs. The [NSB wind forecast](https://api.weather.gov/gridpoints/MLB/42,92/forecast/hourly) and [Sunglow Pier tide predictions](https://tidesandcurrents.noaa.gov/noaatidepredictions.html?id=8721120) accompany the snapshot as local context. They do not enter the regression.
