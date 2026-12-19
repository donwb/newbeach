"""Private Studio surf scorecard. Only the tailnet owner's proxy identity may read it."""
import argparse
import csv
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import time
from urllib.request import build_opener, Request

import collect
import evaluate
import protect
import surface
import windows

ROOT = protect.ROOT
DATA = collect.ROOT/"data"
PORT = 8745


def read(path, default=None):
    try:
        return json.loads(path.read_bytes())
    except (OSError, ValueError):
        return default


def voice_snapshot(payload, catalog, forecasts, now):
    entries = []
    for item in payload["reports"]:
        comparison = evaluate.assess(item, catalog, forecasts, sources=("note","siri"))
        entries.append(dict(source=item["report"]["source"],comparison=comparison))
    return dict(checked=now, limited=payload["limited"], entries=entries)


def voices(root=ROOT):
    if not (root/"voice.enabled").is_file():
        return
    key = (evaluate.FIELD/"report.key").read_text().strip()
    req = Request(evaluate.ENDPOINT+"labels", headers={"Authorization":"Bearer "+key})
    with build_opener(evaluate.Direct).open(req, timeout=15) as response:
        payload = json.load(response)
    catalog = json.loads((evaluate.ROOT/"catalog.json").read_bytes())
    # Replace the complete projection, including edits and deletions. Never persist the response.
    state = voice_snapshot(payload,catalog,DATA,collect.epoch())
    collect.save(root/"voice.json",collect.encode(state),replace=True)


def public_row(source, comparison):
    # Explicit display fields only. Do not pass through report keys, IDs or free text.
    region, flagler = comparison["regional"], comparison["flagler"]
    local = comparison.get("local")
    show = local and local.get("version")==surface.VERSION
    return dict(source=source, at=comparison["observed"], confirmed=comparison["confirmed"],
                local={k:local[k] for k in ("label","issued","grade","paired","reason")} if show else None,
                appIssued=evaluate.timestamp(region["issued"]) if region.get("state")=="matched" else None,
                labels=comparison["labels"], expected={k:region.get(k) for k in ("size","surface")},
                grades=region.get("grades",{}), slot=flagler["state"],
                lead=flagler.get("lead_seconds"), rip=flagler.get("rip"))


def next_surface(data, issued, now):
    if not issued or not 0 <= now-issued <= 45*60:
        return None
    try:
        report = windows.read_snapshot(data/"windows"/f"snapshot-{issued}.json.gz")["original"]
        if report.get("surface_version") != surface.VERSION or report["issued"] != issued:
            return None
        for day in report["days"]:
            for row in day["rows"]:
                if row["start"] >= now:
                    call = row["surface"]
                    return dict(start=row["start"],issued=issued,label=call["label"],reason=call["reason"])
    except (OSError, ValueError, KeyError, EOFError):
        return None


def scores(path):
    with path.open(newline="") as stream:
        return [dict(at=int(evaluate.timestamp(r["issued_utc"])),h=int(r["horizon_h"]),
                     actual=float(r["actual_ft"]),pred=float(r["predicted_ft"]),
                     last=float(r["last_ft"]),method=r["method"]) for r in csv.DictReader(stream)]


def dashboard(root=ROOT, data=DATA, reviews=evaluate.ROOT, now=None):
    now = now or collect.epoch()
    status = read(data/"status.json",{})
    review = read(reviews/"review.json",{})
    voice = read(root/"voice.json",{}) if (root/"voice.enabled").exists() else None
    backup = read(root/"backup.json",{})
    health = []

    def check(name, stamp, minutes, problem=False, pending=False):
        fresh = stamp and 0 <= now-stamp <= minutes*60
        state = "pending" if pending else "error" if problem else "ok" if fresh else "late"
        health.append(dict(name=name, at=stamp, state=state))
        return state == "ok"

    errors = status.get("errors",{})
    buoy = status.get("ponce",{})
    check("Ponce buoy",buoy.get("issued"),80,"ponce" in errors or buoy.get("method")=="missing")
    windows = status.get("windows",{})
    gaps = {"Alerts unavailable","Weather gap","Missing wind or waves","Rip outlook unavailable"}
    check("Surf windows",windows.get("issued"),45,
          "windows" in errors or bool(gaps.intersection(windows.get("reasons",[]))))
    try:
        rows = scores(data/"prospective.csv")
    except (OSError,ValueError,KeyError,csv.Error):
        rows = None
    check("Buoy grading",status.get("graded_through"),90,rows is None or "grading" in errors)
    records = list(review.get("records",{}).values())
    check("Video review",review.get("checked"),16,any(r["state"].endswith("_error") for r in records))
    reports = [public_row("video",r["comparison"]) for r in records if r["state"]=="ready"]
    if voice is None:
        check("Voice & notes",None,20,pending=True)
    elif check("Voice & notes",voice.get("checked"),20):
        reports.extend(public_row(r["source"],r["comparison"]) for r in voice["entries"])
    check("Encrypted backup",backup.get("completed"),420,backup.get("ok") is False)
    if backup.get("ok") is False:
        local = read(root/"local.json",{})
        check("Local fallback",local.get("completed"),420,local.get("ok") is False)
    check("Health monitor",read(root/"watch.json",{}).get("checked"),20)
    return dict(now=now,health=health,points=rows or [],reports=sorted(reports,key=lambda r:-r["at"]),
                nextSurface=next_surface(data,windows.get("issued"),now),surfaceVersion=surface.VERSION,
                feeds=buoy.get("feeds",{}),
                backupError=backup.get("reason") if backup.get("ok") is False else None,
                pending=review.get("backlog",0)+sum(r["state"]!="ready" for r in records),
                voiceLimited=bool(voice and voice.get("limited")),verified=backup.get("verified"))


def monitor(root=ROOT):
    try:
        voices(root)
    except Exception:
        pass  # The last successful age is checked independently below.
    path = root/"watch.json"
    previous = read(path,{})
    now = collect.epoch()
    issues = [s["name"] for s in dashboard(root)["health"]
              if s["state"] in ("late","error") and s["name"]!="Health monitor"]
    if issues != previous.get("issues",[]) or (issues and now-previous.get("notified",0)>=86400):
        message = "Check "+", ".join(issues) if issues else "Collection has recovered"
        result = subprocess.run(["/usr/bin/osascript","-e",
            'display notification "'+message+'" with title "Beach Info · Surf lab"'],timeout=10)
        if not result.returncode:
            previous["notified"] = now
    collect.save(path,collect.encode(dict(checked=now,issues=issues,
                 notified=previous.get("notified",0))),replace=True)
    return issues


def page(payload):
    template = Path(__file__).with_name("board.html").read_text()
    return template.replace("/*DATA*/null",collect.encode(payload).decode().replace("<",r"\u003c")).encode()


class Handler(BaseHTTPRequestHandler):
    def log_message(self,*args):
        pass

    def do_GET(self):
        users = self.headers.get_all("Tailscale-User-Login",[])
        if len(users)!=1 or not hmac.compare_digest(users[0].encode(),self.server.owner):
            self.send_error(403)
            return
        if self.path.split("?",1)[0] != "/":
            self.send_error(404)
            return
        body = page(dashboard())
        self.send_response(200)
        self.send_header("Content-Type","text/html; charset=utf-8")
        self.send_header("Cache-Control","no-store")
        self.send_header("Content-Security-Policy","default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
        self.send_header("X-Content-Type-Options","nosniff")
        self.send_header("Content-Length",str(len(body)))
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode",choices=["serve","monitor","check"])
    mode = parser.parse_args().mode
    if mode=="serve":
        server = ThreadingHTTPServer(("127.0.0.1",PORT),Handler)
        server.owner = (ROOT/"owner").read_bytes().strip()
        if not server.owner:
            raise ValueError("Missing tailnet owner")
        server.serve_forever()
    elif mode=="monitor":
        raise SystemExit(int(bool(monitor())))
    else:
        print(json.dumps(dashboard()["health"], indent=2))
