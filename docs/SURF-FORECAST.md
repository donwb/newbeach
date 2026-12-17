# Ponce wave forecast experiment

**Local only · December 17, 2026.** Can we anticipate changes in significant wave height at Ponce before we have enough observations from Flagler Avenue? The answer so far is a modest yes. No app reads these predictions. The regional surf rules, Salty text, official rip risk and ramp model are unchanged.

## What we measured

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

Open `build/surf/surf.html`. The self-contained page uses only public data. There is no server, background schedule, private database access or production dependency.

- The fetch command downloads the three archives and local forecasts. Run it manually for research, since it downloads the full history each time. It writes a new time-stamped `issue-*.json` using exclusive creation, with source hashes, input timestamps, forecast values and fallback status. Keep these files for future grading. A failed download aborts issuance. A missing measurement within a successful download uses the fallback above.
- Running without `--fetch` replays local inputs. This generates a cached snapshot without recording a new forecast. `backtest.csv` contains the matched retrospective set. `score.json` records errors, coverage and delay sensitivity. `prospective.csv` scores older saved forecasts only after their entire verification window closes and a measurement exists. Revisions can affect later scores. Retain raw inputs separately when freezing a benchmark.
- Use the timestamped issued forecasts for comparison with future observations. For any given beach report, only consider calls issued before the walk, matched by target window and spot. Treat walk observations and offshore targets as different outcomes. The beach journal continues to show the earlier regional estimate.
- Next experiment: use wind forecasts archived **as issued** to anticipate building seas. Compare against a simpler local-wind baseline. Avoid observed future wind, post-processed reanalysis or the latest forecast substituted for a historical issuance. Evaluate surface, shape, size and rides separately against reviewed beach reports. Tide effects on a particular sandbar remain uncalibrated.

## Sources

[NOAA CoastWatch](https://coastwatch.pfeg.noaa.gov/erddap/info/cwwcNDBCMet/index.html) supplies the [Ponce wave buoy 41070](https://www.ndbc.noaa.gov/station_realtime.php?station=41070), [Ponce wind buoy 41069](https://www.ndbc.noaa.gov/station_page.php?station=41069) and [Cape Canaveral Nearshore 41113](https://www.ndbc.noaa.gov/station_page.php?station=41113). We retain distinct station IDs. The [NSB wind forecast](https://api.weather.gov/gridpoints/MLB/42,92/forecast/hourly) and [Sunglow Pier tide predictions](https://tidesandcurrents.noaa.gov/noaatidepredictions.html?id=8721120) accompany the snapshot as local context. They do not enter the regression.
