"""Private, local comparisons for completed field videos. No media or prose in the output."""
import argparse
from collections import Counter
from datetime import datetime
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys
from urllib.error import HTTPError
from urllib.request import build_opener, HTTPRedirectHandler, Request
from uuid import UUID

import collect
import surface
import windows as w

BASE = Path.home()/"Library/Application Support"
ROOT = BASE/"BeachSurfReview"
FIELD = BASE/"BeachFieldReports"
ENDPOINT = "https://beach.donwb.com/api/v2/field-reports/"
LABELS = {
    "size": ("Flat", "Ankle", "Knee", "Waist", "Chest", "Shoulder", "Head", "Overhead"),
    "surface": ("Glassy", "Clean", "Textured", "Choppy", "Blown out"),
    "organization": ("Organized", "Mixed", "Closing out"),
    "rides": ("Rides seen", "No rides seen", "Nobody out"),
}
SIZES = {"knee-high":"Knee", "waist-high":"Waist", "chest-high":"Chest",
         "head-high":"Head", "overhead":"Overhead"}
SURFACES = {"choppy":"Choppy", "blown":"Blown out", "clean_small":"Clean", "good":"Clean"}
BATCH = 12


class Direct(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None  # Never forward the bearer token.


def fetch_report(identifier, field):
    key = (field/"report.key").read_text().strip()
    req = Request(ENDPOINT+str(UUID(identifier)), headers={"Authorization":"Bearer "+key})
    try:
        with build_opener(Direct).open(req, timeout=12) as response:
            return json.load(response)
    except HTTPError as err:
        err.close()
        if err.code in (404, 410):
            return None
        raise


def analyze(movie):
    # Bound decoding time and keep diagnostic output (including paths) private.
    result = subprocess.run([sys.executable, "-B", str(Path(__file__).with_name("visual.py")), str(movie)],
                            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=60, check=True)
    return json.loads(result.stdout)


def timestamp(text):
    instant = datetime.fromisoformat(text.replace("Z","+00:00"))
    if instant.tzinfo is None:
        raise ValueError("Missing time zone")
    return instant.timestamp()


def grade(expected, actual):
    if not expected or not actual:
        return None
    return "match" if actual == expected or (expected == "Clean" and actual == "Glassy") else "miss"


def regional(evidence, catalog, observed, reviewed):
    """Only score the actual saved line, never a reconstruction from later buoy data."""
    issued = evidence.get("issuedAt")
    if not issued or not 0 < observed-timestamp(issued) < 900:
        return dict(state="no_valid_issue")
    line = evidence.get("line")
    call = catalog.get(line)
    if not call:
        return dict(state="unrecognized" if line else "no_wave_call", issued=issued)
    quality = call["quality"]
    size = "Flat" if quality == "flat" else SIZES.get(call["height"])
    surface = SURFACES.get(quality)
    grades = {}
    for key, expected in (("size",size), ("surface",surface)):
        actual = reviewed.get(key)
        if expected and actual:
            grades[key] = grade(expected,actual)
    return dict(state="matched", issued=issued, quality=quality, size=size,
                surface=surface, grades=grades)


def window(folder, observed, spot):
    if spot != "Flagler Avenue":
        return dict(state="other_spot")
    if not (folder/"windows").is_dir():
        raise FileNotFoundError("Missing forecast archive")
    found = collect.match(folder, observed)
    if not found:
        return dict(state="no_prior_issue")
    result = dict(issued=found["issued"], rip=found["rip"])
    if found["row"] is None:
        return dict(**result, state="no_daylight")
    # Relative ranking is not a claim that the beach was clean or rideable.
    slot = found["windows"]["90"]
    group = "outside" if slot["best"] else "no_pick"
    for kind, span in slot.items():
        if span and span["start"] <= observed < span["end"]:
            group = kind
    return dict(**result, state=group, version=found["version"], interval=found["row"],
                surface_version=found["surface_version"],
                windows_90=slot, lead_seconds=round(observed-found["issued"], 3))


def surface_call(flagler, regional_call, observed, reviewed):
    """Only compare contemporaneous predictions frozen before a Flagler visit."""
    version = flagler.get("surface_version")
    if version != surface.VERSION:
        return None
    row = flagler["interval"]
    lead = observed-flagler["issued"]
    if not (0 < lead <= 90*60 and row["start"] <= observed < row["end"]):
        return None
    result = row.get("surface") or {}
    label = result.get("label")
    if label not in surface.LABELS:
        return None
    local = grade(label,reviewed.get("surface"))
    app = regional_call.get("grades",{}).get("surface")
    return dict(label=label,version=version,reason=result["reason"],grade=local,
                issued=flagler["issued"],paired=bool(local and app))


def assess(payload, catalog, forecasts, *, sources=("video",)):
    report = payload["report"]
    if report["source"] not in sources:
        raise ValueError("Source mismatch")
    observed = timestamp(report["observedAt"])
    labels = {k:v for k,v in report["labels"].items() if v in LABELS.get(k, ())}
    confirmed = report["confirmed"] is True
    reviewed = labels if confirmed else {}
    evidence = payload.get("evidence") or {}
    version = evidence.get("modelVersion")
    # Keep the reference series stable across the cutover. For a live Flagler
    # call use its actual published surface and the baseline frozen alongside
    # it, even when the Studio happened to fetch a different grid revision.
    baseline = evidence
    if version and version != "surf-rules-v1":
        baseline = dict(issuedAt=evidence.get("issuedAt"),line=evidence.get("baselineLine"))
    region = regional(baseline, catalog, observed, reviewed)
    flagler = window(forecasts, observed, report["spot"])
    local = None
    if not version:
        local = surface_call(flagler,region,observed,reviewed)
    elif (version == surface.VERSION and report["spot"] == "Flagler Avenue"
          and evidence.get("surface") in surface.LABELS and evidence.get("issuedAt")):
        issued = timestamp(evidence["issuedAt"])
        if 0 < observed-issued < 900:
            label = evidence["surface"]
            result = grade(label,reviewed.get("surface"))
            local = dict(label=label,version=version,reason="Live app call",grade=result,
                         issued=issued,paired=bool(result and region.get("grades",{}).get("surface")))
    return dict(observed=observed, revision=report["revision"], confirmed=confirmed, labels=labels,
                regional=region,flagler=flagler,local=local)


def finished(path):
    if path.is_symlink() or not path.is_file() or path.with_suffix(".deleted").exists():
        return None
    try:
        if str(UUID(path.stem)) != path.stem.lower():
            return None
        stat = path.stat()
    except (ValueError, FileNotFoundError):
        return None
    return [stat.st_ino, stat.st_size, stat.st_mtime_ns]


def review(path, old, signature, now, field, forecasts, catalog):
    base = dict(signature=signature, checked=now)
    try:
        payload = fetch_report(path.stem, field)
    except Exception:
        # A failed request is neither confirmation nor an authoritative deletion.
        return dict(old, **base, state="api_error")
    if payload is None:
        return dict(**base, state="awaiting_report")
    try:
        comparison = assess(payload, catalog, forecasts)
        if comparison["revision"] < old.get("comparison", {}).get("revision", 0):
            raise ValueError("Stale revision")
    except Exception:
        return dict(**base, state="comparison_error")
    try:
        metrics = old.get("visual") or analyze(path)
    except Exception:
        return dict(**base, state="video_error", comparison=comparison)
    return dict(**base, state="ready", comparison=comparison, visual=metrics)


def priority(record, now):
    if not record:
        return 0
    # Refresh corrections regularly without re-reading every old report on each tick.
    if record["state"] == "ready":
        delay = 1800 if now-record["comparison"]["observed"] < 86400 else 86400
    elif record["state"] == "awaiting_report" and now-record["signature"][2]/1e9 > 86400:
        delay = 86400
    else:
        delay = 300
    if now-record["checked"] >= delay:
        return record["checked"]
    return None


def run(root=ROOT, field=FIELD, forecasts=collect.ROOT/"data"):
    clips = field/"clips"
    if not clips.is_dir():
        raise FileNotFoundError("Archive not mounted")
    with (root/"review.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        catalog = json.loads((root/"catalog.json").read_bytes())
        state = root/"review.json"
        previous = json.loads(state.read_bytes())["records"] if state.exists() else {}
        now = collect.epoch()
        records, pending = {}, []
        for path in clips.glob("*.mov"):
            signature = finished(path)
            if not signature:
                continue
            old = previous.get(path.stem, {})
            if old.get("signature") != signature:
                old = {}
            due = priority(old, now)
            if old:
                records[path.stem] = old
            if due is not None:
                pending.append((due,path,signature))
        for _,path,signature in sorted(pending)[:BATCH]:
            records[path.stem] = review(path, records.get(path.stem, {}), signature, now,
                                        field, forecasts, catalog)
        # A tombstone wins even if deletion raced with download or decoding.
        records = {key:r for key,r in records.items()
                   if finished(clips/(key+".mov")) == r["signature"]}
        result = dict(checked=now, backlog=max(0,len(pending)-BATCH), records=records)
        collect.save(state, collect.encode(result), replace=True)
        return result


def summary(result):
    records = list(result["records"].values())
    states = Counter(r["state"] for r in records)
    reviewed = [r["comparison"] for r in records if r["state"] == "ready" and r["comparison"]["confirmed"]]
    grades = {k:Counter(c["regional"].get("grades",{}).get(k,"ungraded") for c in reviewed)
              for k in ("size","surface")}
    groups = {}
    for c in reviewed:
        groups.setdefault(c["flagler"]["state"],Counter())[c["labels"].get("surface","unknown")] += 1
    return dict(checked=datetime.fromtimestamp(result["checked"],w.ET).isoformat(),
                states=states, backlog=result["backlog"], confirmed=len(reviewed),
                regional=grades, flagler_90_surfaces=groups)


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--sync", action="store_true")
    mode.add_argument("--summary", action="store_true")
    mode.add_argument("--latest", action="store_true")
    args = parser.parse_args()
    if args.sync:
        result = run()
        if any(r["state"].endswith("_error") for r in result["records"].values()):
            raise SystemExit(1)
    else:
        result = json.loads((ROOT/"review.json").read_bytes())
        output = summary(result)
        if args.latest:
            output = max((r for r in result["records"].values() if r["state"] == "ready"),
                         key=lambda r:r["comparison"]["observed"],default=None)
            if output:
                output = dict(output["comparison"], visual=output["visual"])
        print(json.dumps(output,indent=2))
