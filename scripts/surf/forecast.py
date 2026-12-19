"""Offline Ponce wave forecasts. Never reads or writes the production database."""
import argparse
import csv
from datetime import datetime, timedelta, timezone
import hashlib
from http.client import HTTPException
import json
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen

import numpy as np

UTC = timezone.utc
HOUR = 3600
START = datetime(2025, 1, 1, tzinfo=UTC)
VALIDATE = datetime(2026, 1, 1, tzinfo=UTC)
TEST = datetime(2026, 7, 1, tzinfo=UTC)
END = datetime(2026, 12, 17, 17, tzinfo=UTC)
FIELDS = {"41070": "WVHT,DPD,MWD", "41069": "WSPD,WD", "41113": "WVHT,DPD,MWD"}
MODELS = ("persistence", "ponce", "wind", "both")
VERSION = "ponce-ridge-v1"


def iso(t):
    return datetime.fromtimestamp(t, UTC).isoformat().replace("+00:00", "Z")


def ts(text):
    return datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp()


def download(url, timeout):
    req = Request(url, headers={"User-Agent": "Beach Info (https://beach.donwb.com)"})
    with urlopen(req, timeout=timeout) as response:
        return response.read()


def direct_station(raw, station, start, now):
    """Convert NDBC realtime2 into the same SI column schema used by the frozen model."""
    lines = raw.decode("ascii").splitlines()
    names, units = (line.split() for line in lines[:2])
    if names[:5] != ["#YY", "MM", "DD", "hh", "mm"] or len(names) != len(units):
        raise ValueError("Unexpected NDBC header")
    fields = FIELDS[station].split(",")
    indexes = [names.index("WDIR" if key == "WD" else key) for key in fields]
    if [units[i] for i in indexes] != (["m/s","degT"] if station == "41069" else ["m","sec","degT"]):
        raise ValueError("Unexpected NDBC units")
    records = {}
    for line in lines[2:]:
        parts = line.split()
        if not parts:
            continue
        instant = datetime(*map(int, parts[:5]), tzinfo=UTC)
        if not start <= instant <= now:
            continue
        if len(parts) != len(names):
            raise ValueError("Incomplete NDBC observation")
        values = [None if parts[i] == "MM" else float(parts[i]) for i in indexes]
        if values[-1] == 360:
            values[-1] = 0.0  # The relay represents due north as zero.
        if instant in records and records[instant] != values:
            raise ValueError("Conflicting NDBC observations")
        records[instant] = values
    rows = [[station,iso(t.timestamp()),*records[t]] for t in sorted(records)]
    return dict(table=dict(columnNames=["station","time",*fields],columnUnits=column_units(station),rows=rows))


def column_units(station):
    return [None,"UTC"] + (["m s-1","degrees_true"] if station == "41069" else ["m","s","degrees_true"])


def live_station(station, relay, start, now, timeout):
    """Each station fails over independently. Never substitute a short feed for training history."""
    for source, url in [("ERDDAP", relay), ("NDBC", f"https://www.ndbc.noaa.gov/data/realtime2/{station}.txt")]:
        try:
            raw = download(url, timeout)
            doc = json.loads(raw) if source == "ERDDAP" else direct_station(raw, station, start, now)
            a = station_data(doc, station)
            age = now.timestamp() - a[:,0]
            if (age < 0).any() or not ((age >= 2700) & (age <= 6300)).any():
                raise ValueError("Missing eligible station observation")
            if (not np.isfinite(a[:,1]).all() or (a[:,1] < 0).any()
                    or np.isinf(a).any() or (a[:,-1] < 0).any() or (a[:,-1] > 360).any()):
                raise ValueError("Invalid station measurement")
            data = raw if source == "ERDDAP" else json.dumps(doc,allow_nan=False).encode()
            return data, source, raw
        except (OSError, HTTPException, ValueError, TypeError, KeyError, IndexError) as exc:
            if source == "NDBC":
                if station != "41070":
                    # Lost auxiliary features can still produce an honest hold-steady call.
                    return json.dumps({"unavailable":station}).encode(), "missing", None
                raise ValueError(f"{station} unavailable on relay and NDBC") from exc


def fetch(folder, now, start=START, timeout=90, *, live=False):
    """Keep the source responses for exact replay. Reject incomplete downloads."""
    urls = {}
    for station, fields in FIELDS.items():
        urls[station] = ("https://coastwatch.pfeg.noaa.gov/erddap/tabledap/cwwcNDBCMet.json?"
                         f"station,time,{fields}&station=%22{station}%22&time%3E={iso(start.timestamp())}"
                         f"&time%3C={iso(now.timestamp())}")
    urls["nsb"] = "https://api.weather.gov/gridpoints/MLB/42,92/forecast/hourly"
    urls["tide"] = "https://api.tidesandcurrents.noaa.gov/api/prod/datagetter?" + urlencode(dict(
        product="predictions", application="beachinfo", station="8721120", time_zone="gmt",
        units="english", datum="MLLW", interval="hilo", format="json",
        begin_date=(now-timedelta(days=1)).strftime("%Y%m%d"),
        end_date=(now+timedelta(days=2)).strftime("%Y%m%d")))
    sources = {}
    for name, url in urls.items():
        if live and name in FIELDS:
            data, sources[name], raw = live_station(name, url, start, now, timeout)
            if sources[name] == "NDBC":
                (folder / (name + ".txt")).write_bytes(raw)
        elif live:
            # These are display context only. A tide or weather outage must
            # not prevent an independent buoy forecast or grading cycle.
            try:
                data = download(url,timeout)
                doc = json.loads(data)
                local_context(doc if name=="nsb" else {},doc if name=="tide" else {},
                              now.timestamp(),now.timestamp())
                if not (doc.get("predictions") if name=="tide" else doc["properties"]["periods"]):
                    raise ValueError("Empty context")
            except (OSError, HTTPException, ValueError, TypeError, KeyError, AttributeError):
                data = b'{}'
        else:
            data = download(url, timeout)
            doc = json.loads(data)
            if name in FIELDS:
                station_data(doc, name)
            elif not (doc.get("predictions") or doc.get("properties", {}).get("periods")):
                raise ValueError(f"Missing forecast from {name}")
        (folder / (name + ".json")).write_bytes(data)
    return sources


def live_tables(raw):
    """Replay archived inputs, including optional sensors explicitly marked unavailable."""
    tables = {}
    for station, fields in FIELDS.items():
        doc = json.loads(raw[station])
        if station != "41070" and doc == {"unavailable":station}:
            tables[station] = np.empty((0,1+len(fields.split(","))))
        else:
            tables[station] = station_data(doc, station)
    return tables


def station_data(doc, station):
    table = doc["table"]
    names = ["station", "time"] + FIELDS[station].split(",")
    units = column_units(station)
    if table["columnNames"] != names or table["columnUnits"] != units:
        raise ValueError(f"Unexpected schema for {station}")
    rows = []
    for sid, stamp, *values in table["rows"]:
        if sid != station:
            raise ValueError(f"Unexpected station {sid}")
        if values[0] is None:
            continue
        rows.append([ts(stamp), *values])
    a = np.asarray(rows, dtype=float)
    if not rows or not np.all(np.diff(a[:, 0]) > 0):
        raise ValueError(f"Empty, duplicate or unordered observations at {station}")
    if station != "41069":
        a[:, 1] /= 0.3048  # significant wave height in ft
    return a


def sample(a, when, before, after):
    """Most recent row in [when-before, when+after]. No future inputs."""
    if not len(a):
        return np.full((len(when), a.shape[1]), np.nan)
    idx = np.searchsorted(a[:, 0], when + after, side="right") - 1
    out = a[idx].copy()
    out[(idx < 0) | (out[:, 0] < when - before) | ~np.isfinite(when)] = np.nan
    return out


def design(stations, issue, lag):
    # Use a conservative assumed release delay. Archived data has observation
    # times only. An input can be at most one hourly reporting cycle older.
    def recent(code):
        return sample(stations[code], issue - lag, HOUR, 0).T

    def earlier(code, t, hours):
        return sample(stations[code], t - hours * HOUR, 1800, 1799).T

    pt, h, period, direction = recent("41070")
    angle = np.radians(direction)
    p = [h, period, np.sin(angle), np.cos(angle), h * np.sin(angle),
         h * np.cos(angle), h / np.maximum(period, 1), (issue - pt) / HOUR]
    for hours in (1, 3, 6):
        _, old, old_period, _ = earlier("41070", pt, hours)
        p.extend([h - old, period - old_period])
    wt, speed, wind = recent("41069")
    _, old_speed, old_wind = earlier("41069", wt, 3)
    wa = np.radians(wind)
    alignment = np.cos(wa - angle)
    w = [speed, speed**2, speed*np.cos(wa), speed*np.sin(wa),
         speed*alignment, speed**2*alignment, speed-old_speed,
         old_speed*np.cos(np.radians(old_wind)), old_speed*np.sin(np.radians(old_wind))]
    ct, cape, cp, cd = recent("41113")
    _, old_cape, _, _ = earlier("41113", ct, 3)
    c = [cape, cp, np.sin(np.radians(cd)), np.cos(np.radians(cd)), cape-old_cape, h-cape]
    return ({"persistence": h[:, None], "ponce": np.column_stack(p),
             "wind": np.column_stack(p+w), "both": np.column_stack(p+w+c)},
            {"41070": pt, "41069": wt, "41113": ct})


def target(waves, issue, hours):
    # One observation in the hour centered on the target. Never fill gaps.
    center = issue + hours * HOUR
    idx = np.searchsorted(waves[:, 0], center)
    left, right = waves[np.maximum(idx - 1, 0)], waves[np.minimum(idx, len(waves)-1)]
    row = np.where((abs(left[:, 0]-center) <= abs(right[:, 0]-center))[:, None], left, right)
    row[abs(row[:, 0]-center) > 1800] = np.nan
    return row[:, :2].T


def fit(x, y):
    """Direct ridge regression of height change relative to latest Ponce height."""
    mean, scale = x.mean(axis=0), x.std(axis=0)
    scale[scale < 1e-8] = 1
    z = (x - mean) / scale
    delta = y - x[:, 0]
    weights = np.linalg.solve(z.T @ z + 10*np.eye(z.shape[1]), z.T @ (delta-delta.mean()))
    return dict(mean=mean, scale=scale, weights=weights, bias=delta.mean())


def predict(x, model):
    return np.maximum(0, x[:, 0] + model["bias"] + ((x-model["mean"])/model["scale"]) @ model["weights"])


def score(forecast, truth):
    error = forecast - truth
    return dict(mae=float(abs(error).mean()), bias=float(error.mean()),
                p90=float(np.quantile(abs(error), .9)), rmse=float(np.sqrt((error**2).mean())))


def split(issue, observed, horizon):
    # Discard any forecast whose target window crosses the split.
    ends = issue + horizon*HOUR + 1800
    def block(start, end):
        return ((issue >= start.timestamp()) & (ends < end.timestamp())
                & (observed < end.timestamp()) & (observed >= start.timestamp()))
    return block(START, VALIDATE), block(VALIDATE, TEST), block(TEST, END)


def compare(stations, lag_minutes=45):
    # Half past every UTC hour. Run all models against exactly the same targets.
    issue = np.arange(START.timestamp()+1800, END.timestamp(), HOUR)
    x, _ = design(stations, issue, lag_minutes*60)
    complete = np.isfinite(x["both"]).all(axis=1)
    results, models = {}, {}
    for horizon in (1, 3, 6):
        at, y = target(stations["41070"], issue, horizon)
        blocks_by_time = split(issue, at, horizon)
        train, val, test = [s & complete for s in blocks_by_time]
        if min(train.sum(), val.sum(), test.sum()) < 500:
            raise ValueError("Insufficient complete data for an independent test")
        fits = {k: fit(x[k][train], y[train]) for k in MODELS[1:]}
        estimates = {"persistence": x["persistence"][:, 0]}
        estimates.update({k: predict(x[k], f) for k, f in fits.items()})
        validation = {k: score(v[val], y[val]) for k, v in estimates.items()}
        winner = min(MODELS, key=lambda name: validation[name]["mae"])
        band = float(np.quantile(abs(estimates[winner][val]-y[val]), .80))
        models[horizon] = fits.get(winner)
        chosen = estimates[winner][test]
        base, truth = estimates["persistence"][test], y[test]
        scores = {k: score(v[test], truth) for k, v in estimates.items()}
        # Also score the whole policy on every hour with a target and a recent
        # Ponce reading. Outages must not make a richer model look better.
        usable = blocks_by_time[2] & np.isfinite(estimates["persistence"])
        forecastable = usable & np.isfinite(estimates[winner])
        combined = np.where(forecastable, estimates[winner], estimates["persistence"])
        policy = dict(count=int(usable.sum()), carried=int((usable & ~forecastable).sum()),
                      mae=score(combined[usable], y[usable])["mae"],
                      baseline=score(estimates["persistence"][usable], y[usable])["mae"])
        weeks = ((issue[test]-TEST.timestamp()) // (7*86400)).astype(int)
        # Adjacent hours are correlated. Resample whole weeks instead of individual readings.
        gain = abs(base-truth) - abs(chosen-truth)
        blocks = np.unique(weeks)
        draws = np.random.default_rng(41).choice(blocks, size=(3000, len(blocks)))
        means = np.bincount(weeks, weights=gain)[draws].sum(axis=1) / np.bincount(weeks)[draws].sum(axis=1)
        interval = np.quantile(means, [.025, .975])
        results[horizon] = dict(
            n_train=int(train.sum()), n_validation=int(val.sum()), n_test=int(test.sum()),
            scheduled=int(((issue >= TEST.timestamp()) & (issue+(horizon+.5)*HOUR < END.timestamp())).sum()),
            selected=winner, validation=validation, test=scores, policy=policy, radius=band,
            coverage=float((abs(chosen-truth) <= band).mean()),
            over1=int(((chosen-truth) >= 1).sum()), under1=int(((truth-chosen) >= 1).sum()),
            weekly_gain_interval=interval.tolist(), weeks=len(blocks),
            replay=[(iso(t), iso(obs), float(b), float(p), float(actual))
                    for t, obs, b, p, actual in zip(issue[test], at[test], base, chosen, truth)])
    return results, models


def local_context(weather, tides, issue, target_time):
    """Display forecasts available at issue. Never treat either as a beach observation."""
    props = weather.get("properties")
    result = {}
    if props and 0 <= issue - ts(props["updateTime"]) <= 12*HOUR:
        for p in props["periods"]:
            if ts(p["startTime"]) <= target_time < ts(p["endTime"]):
                result["wind"] = f"{p['windDirection']} {p['windSpeed']}"
                result["weather_updated"] = props["updateTime"]
                break
    events = [(datetime.strptime(e["t"], "%Y-%m-%d %H:%M").replace(tzinfo=UTC).timestamp(), e["type"])
              for e in tides.get("predictions",[])]
    for (t0, kind0), (t1, kind1) in zip(events, events[1:]):
        if t0 <= target_time < t1 and kind0 != kind1 and t1 - t0 < 10*HOUR:
            result["tide"] = "Rising" if kind1 == "H" else "Falling"
            result["turn"] = iso(t1)
            break
    return result


def forecast(stations, weather, tides, issue, results, models):
    x, dates = design(stations, np.array([issue]), 45*60)
    current = {k: iso(v[0]) if np.isfinite(v[0]) else None for k, v in dates.items()}
    outputs = []
    for h, stats in results.items():
        name = stats["selected"]
        row = x[name]
        baseline = float(row[0, 0])
        target_time = issue + h*HOUR
        entry = dict(hours=h, target=iso(target_time), **local_context(weather, tides, issue, target_time))
        if not np.isfinite(baseline):
            entry.update(method="missing", height_ft=None)
        elif name == "persistence" or not np.isfinite(row).all():
            entry.update(method="persistence", height_ft=baseline)
        else:
            entry.update(method=name, height_ft=float(predict(row, models[h])[0]))
        outputs.append(entry)
    last = x["persistence"][0, 0]
    return dict(version=VERSION, issued=iso(issue), station="41070", inputs=current,
                last_ft=float(last) if np.isfinite(last) else None, forecasts=outputs)


def grade(folder, stations, cutoff, paths=None):
    """Only grade previously issued local forecasts after the full target window closes."""
    rows = []
    for path in sorted(folder.glob("issue-*.json") if paths is None else paths):
        rec = json.loads(path.read_text())
        if rec["version"] != VERSION or rec["station"] != "41070":
            continue
        stamp = ts(rec["issued"])
        for point in rec["forecasts"]:
            h = point["hours"]
            if ts(point["target"]) + 1800 > cutoff or point["height_ft"] is None:
                continue
            times, truth = target(stations["41070"], np.array([stamp]), h)
            if np.isfinite(truth[0]):
                rows.append([rec["issued"], h, point["method"], iso(times[0]),
                             rec["last_ft"], point["height_ft"], truth[0]])
    return rows


def write_csv(path, header, rows):
    with path.open("w", newline="") as out:
        writer = csv.writer(out)
        writer.writerow(header)
        writer.writerows(rows)


def run(folder, download=False):
    folder.mkdir(parents=True, exist_ok=True)
    if download:
        fetch(folder, datetime.now(UTC).replace(microsecond=0))
    raw = {k: (folder / (k+".json")).read_bytes() for k in [*FIELDS, "nsb", "tide"]}
    tables = {k: station_data(json.loads(raw[k]), k) for k in FIELDS}
    stats, models = compare(tables)
    slow, _ = compare(tables, 90)
    issue = int(datetime.now(UTC).timestamp())
    call = forecast(tables, json.loads(raw["nsb"]), json.loads(raw["tide"]), issue, stats, models)
    call["sha256"] = {k: hashlib.sha256(v).hexdigest() for k, v in raw.items()}
    header = ["issued_utc", "horizon_h", "method", "observed_utc", "last_ft", "predicted_ft", "actual_ft"]
    write_csv(folder/"prospective.csv", header, grade(folder, tables, issue))
    if download:
        # Cached replays must never manufacture an issued forecast.
        with (folder / f"issue-{issue}.json").open("x") as f:
            json.dump(call, f, indent=2, allow_nan=False)
    rows = []
    for h, s in stats.items():
        rows.extend((t, h, s["selected"], *values) for t, *values in s.pop("replay"))
        s["slow_mae"] = {name: m["mae"] for name, m in slow[h]["test"].items()}
        print(f"+{h}h  {s['n_test']}/{s['scheduled']}  {s['selected']}  "
              f"{s['test']['persistence']['mae']:.3f} -> {s['test'][s['selected']]['mae']:.3f} ft")
    write_csv(folder / "backtest.csv", header, rows)
    report = dict(results=stats, call=call, fresh_download=download)
    (folder/"score.json").write_text(json.dumps(report, indent=2, allow_nan=False))
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--fetch", action="store_true", help="download public data and freeze a new issue")
    args = parser.parse_args()
    run(args.folder, args.fetch)
