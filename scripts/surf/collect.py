"""Studio forecast collection. Only public sources. No credentials or report access."""
import argparse
import csv
from datetime import datetime, timedelta
import fcntl
import gzip
import hashlib
import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import time
import traceback

import windows as w

ROOT = Path.home() / "Library/Application Support/BeachSurf"
OFFSET = 25 * 60


def encode(obj):
    return json.dumps(obj, allow_nan=False, separators=(",", ":")).encode()


def save(path, data, *, replace=False):
    """Publish a complete file, without overwriting historical issues."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=path.parent) as tmp:
        staged = Path(tmp)/"pending"
        with staged.open("xb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        if replace:
            staged.replace(path)
        else:
            os.link(staged, path)


def epoch():
    return int(time.time())


def collect_ponce(folder):
    import forecast as f

    model_bytes = (folder/"model.json").read_bytes()
    frozen = json.loads(model_bytes)
    if frozen["version"] != f.VERSION:
        raise ValueError("Model version differs from installed forecast code")
    models = {int(h): m for h, m in frozen["models"].items()}
    results = {int(h): dict(selected=m) for h, m in frozen["selected"].items()}
    now = datetime.now(w.UTC).replace(microsecond=0)
    with TemporaryDirectory() as tmp:
        work = Path(tmp)
        sources = f.fetch(work, now, start=now-timedelta(hours=48), timeout=20, live=True)
        raw = {k: (work/(k+".json")).read_text() for k in [*f.FIELDS, "nsb", "tide"]}
        raw.update({p.name:p.read_text() for p in work.glob("*.txt")})
    tables = f.live_tables(raw)
    issue = epoch()
    call = f.forecast(tables, json.loads(raw["nsb"]), json.loads(raw["tide"]), issue, results, models)
    call["model_sha256"] = hashlib.sha256(model_bytes).hexdigest()
    call["feeds"] = sources
    call["sha256"] = {k: hashlib.sha256(v.encode()).hexdigest() for k, v in raw.items()}
    save(folder/"inputs"/f"input-{issue}.json.gz", gzip.compress(encode(raw)))
    save(folder/f"issue-{issue}.json", encode(call))
    return dict(issued=issue, method=call["forecasts"][0]["method"], feeds=sources)


def grade_ponce(folder, issue):
    """Refresh recent matches without dropping older scores as the feed rolls forward."""
    import forecast as f

    raw = json.loads(gzip.decompress((folder/"inputs"/f"input-{issue}.json.gz").read_bytes()))
    tables = {"41070": f.station_data(json.loads(raw["41070"]), "41070")}
    paths = [p for p in folder.glob("issue-*.json") if int(p.stem[6:]) >= issue-48*3600]
    rows = f.grade(folder, tables, issue, paths)
    out = folder/"prospective.csv"
    history = {}
    if out.exists():
        with out.open(newline="") as stream:
            reader = csv.reader(stream)
            next(reader)
            history = {(r[0],int(r[1])): r for r in reader}
    history.update({(r[0], r[1]): r for r in rows})
    header = ["issued_utc","horizon_h","method","observed_utc","last_ft","predicted_ft","actual_ft"]
    with TemporaryDirectory(dir=folder) as tmp:
        updated = Path(tmp)/"scores.csv"
        f.write_csv(updated, header, [history[k] for k in sorted(history)])
        updated.replace(out)
    return len(history)


def collect_windows(folder):
    docs = w.fetch()
    last = max(folder.glob("issue-*.json"), default=None)
    call = json.loads(last.read_bytes()) if last else None
    issue = epoch()
    if call and not 0 <= issue-w.stamp(call["issued"]) <= 3600:
        call = None
    report = w.build(docs, issue, call)
    snapshot = dict(issue=issue, docs=docs, call=call, original=report)
    save(folder/"windows"/f"snapshot-{issue}.json.gz", gzip.compress(encode(snapshot)))
    save(folder/"windows"/"window.html", w.render(report).encode(), replace=True)
    return dict(issued=issue, surface_version=report["surface_version"],
                rip=[d["rip"] for d in report["days"]],
                reasons=sorted({r["reason"] for d in report["days"] for r in d["rows"] if r["reason"]}))


def due(now, last, interval):
    # Only the current schedule slot is eligible. Never issue for slept-through slots.
    return last < now - (now-OFFSET) % interval


def collect(folder):
    folder.mkdir(parents=True, exist_ok=True)
    with (folder/"collector.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        path = folder/"status.json"
        status = json.loads(path.read_bytes()) if path.exists() else {}
        status.update(checked=epoch(), errors={})
        for name, interval, capture in [("ponce",3600,collect_ponce), ("windows",1800,collect_windows)]:
            last = status.get(name, {})
            changed = name == "windows" and (last.get("version") != w.VERSION or
                                             last.get("surface_version") != w.surface.VERSION)
            if not changed and not due(epoch(), last.get("issued", 0), interval):
                continue
            try:
                status[name] = capture(folder)
                if name == "windows":
                    status[name]["version"] = w.VERSION
                    status[name]["surface_version"] = w.surface.VERSION
                save(path, encode(status), replace=True)
            except Exception as e:
                status["errors"][name] = str(e)
                traceback.print_exc()
        latest = status.get("ponce", {}).get("issued")
        if latest and status.get("graded_through") != latest:
            try:
                status["matches"] = grade_ponce(folder, latest)
                status["graded_through"] = latest
            except Exception as e:
                status["errors"]["grading"] = str(e)
                traceback.print_exc()
        status["finished"] = epoch()
        save(path, encode(status), replace=True)
        return status


def match(folder, observed):
    """Keep no-picks and gaps. Never cherry-pick an older, more favorable prediction."""
    for path in sorted((folder/"windows").glob("snapshot-*.json.gz"), reverse=True):
        issued = int(path.name.split("-")[1].split(".")[0])
        if issued >= observed:
            continue
        if observed-issued > 24*3600:
            break
        snapshot = w.read_snapshot(path)
        report = snapshot["original"]
        if report["issued"] != issued:
            raise ValueError("Issue time mismatch")
        for day in report["days"]:
            for row in day["rows"]:
                if row["start"] <= observed < row["end"]:
                    return dict(issued=issued, lead_minutes=(observed-issued)//60,
                                version=report["version"], surface_version=report.get("surface_version"),
                                rip=day["rip"], row=row, windows=day["windows"])
            # A newer issue partway through the observed half hour starts at
            # the next boundary. Only it may be skipped for an earlier issue.
            if day["date"] == datetime.fromtimestamp(observed, w.ET).date().isoformat():
                if issued <= observed//w.STEP*w.STEP:
                    return dict(issued=issued, rip=day["rip"], row=None, reason="No daylight coverage")
    return None


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, default=ROOT/"data")
    parser.add_argument("--at", help="Look up a prior forecast using an ISO timestamp with offset")
    parser.add_argument("--status", action="store_true")
    args = parser.parse_args()
    if args.at:
        result = match(args.folder, w.stamp(args.at))
    elif args.status:
        result = json.loads((args.folder/"status.json").read_bytes())
    else:
        result = collect(args.folder)
    print(json.dumps(result, indent=2))
    if result and result.get("errors"):
        raise SystemExit(1)
