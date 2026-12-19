"""Install an independent, per-user video review job. Load the job with launchctl."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

import collect
import evaluate

LABEL = "com.donwb.surf-review"
FILES = ("evaluate.py","visual.py","collect.py","windows.py","surface.py")


def agent(root, ffmpeg):
    return plistlib.dumps(dict(Label=LABEL,
        ProgramArguments=[sys.executable, "-B", str(root/"evaluate.py"), "--sync"],
        EnvironmentVariables={"PATH":str(ffmpeg.parent)+":/usr/bin:/bin"},
        RunAtLoad=True, StartInterval=300, ProcessType="Background",
        StandardOutPath="/dev/null", StandardErrorPath="/dev/null"))


def install(root, plist):
    if root.exists() or plist.exists():
        raise FileExistsError("Review job already installed")
    executable = shutil.which("ffmpeg")
    if not executable:
        raise FileNotFoundError("FFmpeg required")
    source = Path(__file__).resolve().parent
    catalog = subprocess.check_output(["go","run","-mod=readonly","./cmd/surf-catalog"],
                                      cwd=source.parents[1]/"api")
    if not json.loads(catalog):
        raise ValueError("Empty surf catalog")
    root.mkdir(parents=True,mode=0o700)
    collect.save(root/"catalog.json",catalog)
    for name in FILES:
        collect.save(root/name,(source/name).read_bytes())
    collect.save(plist,agent(root,Path(executable)))


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stage",type=Path,help="Prepare a standalone copy without installing a LaunchAgent")
    args = parser.parse_args()
    root = args.stage.resolve() if args.stage else evaluate.ROOT
    agents = root if args.stage else Path.home()/"Library/LaunchAgents"
    plist = agents/(LABEL+".plist")
    install(root, plist)
    print(plist)
