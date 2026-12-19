"""Stage a standalone copy of the forecast collector and its per-user launchd job."""
import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import plistlib
import sys

import collect
import forecast as f

LABEL = "com.donwb.surf-collector"
FILES = ("forecast.py","surface.py","windows.py","window.html","collect.py")


def freeze(history):
    # Keep the selected coefficients fixed across prospective issues. Never
    # refit on the short live feed, or fetch years of history for every tick.
    raw = {k: (history/(k+".json")).read_bytes() for k in f.FIELDS}
    tables = {k: f.station_data(json.loads(v), k) for k, v in raw.items()}
    results, models = f.compare(tables)
    selected = {h: s["selected"] for h, s in results.items()}
    digest = {k: hashlib.sha256(v).hexdigest() for k, v in raw.items()}
    return json.dumps(dict(version=f.VERSION, models=models, selected=selected, sha256=digest),
                      default=lambda a: a.tolist(), allow_nan=False).encode()


def agent(root):
    return plistlib.dumps(dict(Label=LABEL, ProgramArguments=[sys.executable, "-B", str(root/"collect.py"),
                                                              "--folder", str(root/"data")],
                              StartCalendarInterval=[dict(Minute=25),dict(Minute=55)],
                              RunAtLoad=True, ProcessType="Background",
                              StandardErrorPath=str(root/"errors.log")))


def install(history, root, plist):
    if root.exists() or plist.exists():
        raise FileExistsError("Already installed. Preserve data and unload the existing agent before updating.")
    model = freeze(history)
    root.mkdir(mode=0o700, parents=True)
    data = root/"data"
    collect.save(data/"model.json", model)
    for path in history.glob("issue-*.json"):
        doc = json.loads(path.read_bytes())
        if doc["station"] == "41070" and doc["version"] == f.VERSION:
            collect.save(data/path.name, path.read_bytes())
    for path in (history/"windows").glob("snapshot-*.json"):
        doc = json.loads(path.read_bytes())
        if doc["original"]["issued"] == doc["issue"]:
            collect.save(data/"windows"/(path.name+".gz"), gzip.compress(path.read_bytes()))
    for filename in FILES:
        collect.save(root/filename, Path(__file__).with_name(filename).read_bytes())
    collect.save(plist, agent(root))


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("history", type=Path)
    parser.add_argument("--stage", type=Path, help="Dry run in an empty staging directory")
    args = parser.parse_args()
    root = args.stage if args.stage else collect.ROOT
    agents = root if args.stage else Path.home()/"Library/LaunchAgents"
    plist = agents/(LABEL+".plist")
    install(args.history, root, plist)
    print(plist)
