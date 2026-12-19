"""Rank contiguous daylight sessions for Flagler Avenue from a single NWS issuance snapshot."""
import argparse
import gzip
from datetime import datetime, timedelta, timezone
import json
import math
from pathlib import Path
import re
from urllib.parse import urlencode
from urllib.request import Request, urlopen
from zoneinfo import ZoneInfo
import surface

ET = ZoneInfo("America/New_York")
UTC = timezone.utc
STEP = 1800
DURATIONS = (60, 90, 120)
VERSION = "flagler-window-v2"
NWS = "https://api.weather.gov/"
UNITS = {"windSpeed": "wmoUnit:km_h-1", "windDirection": "wmoUnit:degree_(angle)",
         "windGust": "wmoUnit:km_h-1", "waveHeight": "wmoUnit:m", "wavePeriod": "nwsUnit:s",
         "wavePeriod2": "nwsUnit:s"}


def stamp(text):
    dt = datetime.fromisoformat(text.replace("Z", "+00:00"))
    if dt.tzinfo is None:
        raise ValueError("Forecast timestamps must have an offset")
    return int(dt.timestamp())


def span(text):
    start, length = text.split("/")
    match = re.fullmatch(r"P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?", length)
    if not match:
        raise ValueError("Unknown grid duration")
    days, hours, minutes, seconds = (int(n or 0) for n in match.groups())
    begin = stamp(start)
    return begin, begin + days*86400 + hours*3600 + minutes*60 + seconds


def grid(doc, issue, fields):
    props = doc["properties"]
    if not 0 <= issue - stamp(props["updateTime"]) <= 12*3600:
        return {}
    result = {}
    for field in fields:
        series = props.get(field, {})
        if field in UNITS and series.get("uom") != UNITS[field]:
            continue
        result[field] = [(*span(row["validTime"]), row["value"]) for row in series.get("values", [])]
    return result


def at(grid, field, start):
    # Each value must span the entire half hour. Never extend across a gap.
    return next((v for a, b, v in grid.get(field, []) if a <= start and start+STEP <= b), None)


def beach_days(product, issue):
    """Never roll the first day's hazard over to tomorrow."""
    issued = stamp(product["issuanceTime"])
    if not 0 <= issue-issued <= 86400 or product.get("issuingOffice") != "KMLB":
        return {}
    day0 = datetime.fromtimestamp(issued, ET).date()
    zone = next((s for s in product["productText"].split("$$")
                 if re.search(r"(?m)^FLZ141-", s)), "")
    parts = re.split(r"(?m)^\.([A-Z ]+)\.\.\.", zone.split("&&")[0])
    days = {}
    for title, body in zip(parts[1::2], parts[2::2]):
        if title in ("TODAY", "REST OF TODAY"):
            date = day0
        elif title in ("MONDAY","TUESDAY","WEDNESDAY","THURSDAY","FRIDAY","SATURDAY","SUNDAY"):
            date = next(day0+timedelta(days=d) for d in range(7)
                        if (day0+timedelta(days=d)).strftime("%A").upper() == title)
        else:
            continue
        fields = {k: v.strip().rstrip(".") for k, v in re.findall(
            r"(?m)^([A-Za-z ]+?)\*{0,2}\.{2,}[ \t]*(.+)$", body)}
        data = dict(rip=fields.get("Rip Current Risk", "Unknown"), surf=fields.get("Surf Height"))
        for label in ("Sunrise", "Sunset"):
            if label in fields:
                local = datetime.strptime(fields[label], "%I:%M %p").time()
                data[label.lower()] = int(datetime.combine(date, local, tzinfo=ET).timestamp())
        days[date] = data
    return days


def tides(doc):
    events = []
    for e in doc.get("predictions", []):
        if e.get("type") in ("H","L"):
            events.append((int(datetime.strptime(e["t"], "%Y-%m-%d %H:%M").replace(tzinfo=UTC).timestamp()),
                           e["type"]))
    return sorted(events)


def tide_phase(events, start, end):
    for (t, kind), (nxt, other) in zip(events, events[1:]):
        if t <= start < nxt and kind != other and nxt-t < 10*3600:
            if end > nxt:
                return "High turn" if other == "H" else "Low turn"
            return "Rising" if other == "H" else "Falling"
    return None


def alerts_during(alerts, start):
    if alerts.get("type") != "FeatureCollection" or not isinstance(alerts.get("features"), list):
        yield "Alerts unavailable"
        return
    for item in alerts["features"]:
        p = item["properties"]
        if not p.get("status"):
            yield "Alerts unavailable"
            continue
        if p["status"] != "Actual" or p.get("messageType") == "Cancel":
            continue
        name = p.get("event", "")
        if p.get("severity") not in ("Severe","Extreme") and not re.search(
                "surf|rip current|thunderstorm|tornado|tropical|hurricane|tsunami|beach hazard|lightning|coastal flood", name, re.I):
            continue
        when = p.get("onset") or p.get("effective")
        end = p.get("ends") or p.get("expires")
        if not when or not end:
            yield "Alerts unavailable"
            continue
        if stamp(when) < start+STEP and stamp(end) > start:
            yield name or "Severe weather alert"


def quality(height, period, speed, direction, gust):
    """Uncalibrated relative preference, never a probability or a safety rating."""
    # Wind FROM, with the same east-facing approximation as the regional report.
    angle = math.radians(direction-90)
    on = speed * math.cos(angle)
    cross = abs(speed * math.sin(angle))
    if height < 1.5:
        return None, "Little wave energy"
    if period < 6:
        return None, "Very short period"
    if speed >= 20 or gust >= 25 or on >= 12:
        return None, "Too much wind"
    # Cap the benefit of size. Bigger seas are not automatically a better session.
    support = 60 + min(12, (height-1.5)*8) + min(16, (period-6)*3)
    penalty = 3.4*max(0,on) + 1.8*cross + 1.4*max(0,-on-8) + .8*max(0,gust-12)
    score = support-penalty
    if score < 46:
        return None, "Weak mix of waves and wind"
    return score, None


def half_hour(start, land, sea, alerts, risk):
    row = dict(start=start, end=start+STEP, score=None)
    speed, direction, gust = (at(land, k, start) for k in ("windSpeed","windDirection","windGust"))
    height, period = (at(sea, k, start) for k in ("waveHeight","wavePeriod"))
    def valid(value, low, high):
        return isinstance(value, (int,float)) and math.isfinite(value) and low <= value <= high
    if valid(speed, 0, 400) and valid(direction, 0, 360) and valid(gust, 0, 500):
        row.update(speed=speed/1.609344, direction=direction, gust=gust/1.609344)
    if valid(height, 0, 40) and valid(period, 0, 40):
        row.update(height=height/.3048, period=period)
    # A separate Rip Current Statement can accompany the daily outlook.
    # Preserve it without obscuring concurrent storm or surf alerts.
    reason = None
    for event in alerts_during(alerts, start):
        if event.casefold() == "rip current statement":
            row["rip_statement"] = True
        else:
            reason = reason or event
    if risk not in ("Low", "Moderate", "High"):
        reason = reason or "Rip outlook unavailable"
    for source in (land, sea):
        thunder = at(source, "probabilityOfThunder", start)
        weather = at(source, "weather", start)
        if not valid(thunder, 0, 100) or not isinstance(weather, list):
            reason = reason or "Weather gap"
        elif thunder >= 15 or any("thunder" in str(w.get("weather", "")).lower() for w in weather):
            reason = reason or "Thunder in forecast"
    if reason is None and ("height" not in row or "speed" not in row):
        reason = "Missing wind or waves"
    if reason is None:
        row["score"], reason = quality(row["height"], period, row["speed"], direction, row["gust"])
    row["reason"] = reason
    return row


def rank(rows, minutes, events):
    count = minutes//30
    candidates = []
    for i in range(len(rows)-count+1):
        group = rows[i:i+count]
        if any(r["score"] is None or r["start"] != group[0]["start"] + j*STEP
               for j, r in enumerate(group)):
            continue
        scores = [r["score"] for r in group]
        # An ugly last half-hour shouldn't disappear inside a good average.
        value = .6 * sum(scores)/count + .4 * min(scores)
        start, end = group[0]["start"], group[-1]["end"]
        candidates.append(dict(start=start, end=end, value=value,
                               tide=tide_phase(events, start, end)))
    candidates.sort(key=lambda w: (-w["value"], w["start"]))
    if not candidates:
        return dict(best=None, alternative=None)
    best = candidates[0]
    alternative = next((w for w in candidates[1:] if w["end"] <= best["start"]
                        or w["start"] >= best["end"]), None)
    return dict(best=best, alternative=alternative)


def check_ponce(row, call, issue):
    """Optional corroboration only. No interpolation beyond a measured model lead."""
    if not call or call.get("station") != "41070" or call.get("version") != "ponce-ridge-v1":
        return
    if not 0 <= issue - stamp(call["issued"]) <= 3600:
        return
    midpoint = row["start"] + STEP//2
    forecasts = [f for f in call["forecasts"] if f["method"] in ("both","ponce","wind")
                 and f["height_ft"] is not None and abs(stamp(f["target"])-midpoint) <= STEP]
    if not forecasts or "height" not in row:
        return
    point = min(forecasts, key=lambda f: abs(stamp(f["target"])-midpoint))
    row["ponce"] = point["height_ft"]
    row["ponce_target"] = stamp(point["target"])
    # Different locations. Flag substantial disagreement, never translate to face height.
    row["divergent"] = abs(row["ponce"] - row["height"]) >= 1.5


def surface_forecast(row, land, sea):
    # Earlier slots in this exact grid, including overnight and pre-sunrise.
    # Never splice in actual conditions retrieved after issuance.
    history = []
    for i in range(1,7):
        t = row["start"] - i*STEP
        speed, direction = at(land,"windSpeed",t), at(land,"windDirection",t)
        if (isinstance(speed,(float,int)) and 0 <= speed <= 400
                and isinstance(direction,(float,int)) and 0 <= direction <= 360):
            history.append((speed/1.609344,direction))
        else:
            history.append(None)
    secondary = at(sea,"wavePeriod2",row["start"])
    return surface.predict(row,history,secondary if isinstance(secondary,(int,float)) else None)


def build(docs, issue, call=None):
    zones = beach_days(docs["srf"], issue)
    land = grid(docs["land"], issue, ["windSpeed","windDirection","windGust","probabilityOfThunder","weather"])
    sea = grid(docs["marine"], issue, ["waveHeight","wavePeriod","wavePeriod2","probabilityOfThunder","weather"])
    events = tides(docs.get("tide", {}))
    alerts = docs.get("alerts", {})
    if not alerts.get("updated") or not 0 <= issue-stamp(alerts["updated"]) <= STEP:
        alerts = {}
    days = []
    for offset in (0, 1):
        date = datetime.fromtimestamp(issue, ET).date()+timedelta(days=offset)
        zone = zones.get(date, dict(rip="Unknown", surf=None))
        rows = []
        if "sunrise" in zone and "sunset" in zone:
            first = (max(zone["sunrise"], issue) + STEP - 1)//STEP*STEP
            for t in range(first, zone["sunset"]-STEP+1, STEP):
                row = half_hour(t, land, sea, alerts, zone["rip"])
                row["surface"] = surface_forecast(row, land, sea)
                row["tide"] = tide_phase(events, t, t+STEP)
                check_ponce(row, call, issue)
                rows.append(row)
        turns = [(t, k) for t,k in events if datetime.fromtimestamp(t, ET).date() == date]
        days.append(dict(date=date.isoformat(), **zone, rows=rows, turns=turns,
                         windows={str(m):rank(rows, m, events) for m in DURATIONS}))
    return dict(version=VERSION, surface_version=surface.VERSION, issued=issue, days=days,
                sources=dict(surf_id=docs["srf"].get("id"), surf=stamp(docs["srf"]["issuanceTime"]),
                             land=stamp(docs["land"]["properties"]["updateTime"]),
                             sea=stamp(docs["marine"]["properties"]["updateTime"]),
                             ponce=stamp(call["issued"]) if call else None))


def get(url):
    req = Request(url, headers={"User-Agent":"Beach Info (https://beach.donwb.com)"})
    with urlopen(req, timeout=20) as response:
        return json.load(response)


def fetch():
    base = datetime.now(UTC)
    products = get(NWS+"products/types/SRF/locations/MLB")["@graph"]
    latest = max((p for p in products if p.get("issuingOffice") == "KMLB"
                  and stamp(p["issuanceTime"]) <= base.timestamp()), key=lambda p: stamp(p["issuanceTime"]))
    query = urlencode(dict(product="predictions", application="beachinfo", station="8721120",
                           time_zone="gmt", units="english", datum="MLLW", interval="hilo",
                           begin_date=(base-timedelta(days=1)).strftime("%Y%m%d"),
                           end_date=(base+timedelta(days=3)).strftime("%Y%m%d"), format="json"))
    docs = dict(land=get(NWS+"gridpoints/MLB/42,92"), marine=get(NWS+"gridpoints/MLB/46,93"),
                srf=get(NWS+"products/"+latest["id"]))
    # Missing tide removes context. Missing alerts suppress all picks.
    for key, url in [("tide", "https://api.tidesandcurrents.noaa.gov/api/prod/datagetter?"+query),
                     ("alerts", NWS+"alerts/active?zone=FLZ141")]:
        try:
            docs[key] = get(url)
        except (OSError, ValueError):
            docs[key] = {}
    return docs


def render(report):
    page = Path(__file__).with_name("window.html").read_text()
    payload = json.dumps(report, separators=(",",":"), allow_nan=False).replace("<", r"\u003c")
    return page.replace("/*WINDOW*/null", payload)


def read_snapshot(path):
    if path.suffix == ".gz":
        return json.loads(gzip.decompress(path.read_bytes()))
    return json.loads(path.read_text())


def run(folder, replay=None):
    output = folder/"windows"
    output.mkdir(parents=True, exist_ok=True)
    if replay:
        snapshot = read_snapshot(replay)
        # Render exactly what was issued, even if the ranker changes later.
        report = snapshot["original"]
    else:
        docs = fetch()
        issue = int(datetime.now(UTC).timestamp())
        calls = sorted(folder.glob("issue-*.json"), reverse=True)
        call = json.loads(calls[0].read_text()) if calls else None
        snapshot = dict(docs=docs, issue=issue, call=call)
        report = build(docs, issue, call)
        with (output / f"snapshot-{report['issued']}.json").open("x") as f:
            json.dump(dict(**snapshot, original=report), f, allow_nan=False)
    (output/"window.html").write_text(render(report))
    for day in report["days"]:
        print(day["date"],day["rip"],"rip risk")
        for minutes, options in day["windows"].items():
            pick = options["best"]
            label = "no pick"
            if pick:
                label = "–".join(datetime.fromtimestamp(pick[k],ET).strftime("%H:%M") for k in ("start","end"))
            print(minutes, label)
    return report


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("folder", type=Path)
    action = cli.add_mutually_exclusive_group(required=True)
    action.add_argument("--fetch", action="store_true")
    action.add_argument("--replay", type=Path, help="render from a saved source snapshot without issuing again")
    args = cli.parse_args()
    run(args.folder, args.replay)
