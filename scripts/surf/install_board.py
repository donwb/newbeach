"""Install the private Studio dashboard and health monitor in the current login session."""
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys

import collect
from protect import ROOT

FILES = ("board.py","board.html","protect.py","evaluate.py","collect.py","windows.py","surface.py")


def plist(mode):
    spec = dict(Label="com.donwb.surf-"+mode, RunAtLoad=True,
                ProgramArguments=[sys.executable,"-B",str(ROOT/"board.py"),mode],
                StandardOutPath="/dev/null",StandardErrorPath="/dev/null")
    if mode=="serve":
        spec.update(KeepAlive=True,ThrottleInterval=10)
    elif mode=="backup":
        spec.update(StartInterval=900,ProgramArguments=[
            sys.executable,"-B",str(ROOT/"protect.py"),"--scheduled"])
    else:
        spec.update(StartInterval=300,ProcessType="Background")
    return plistlib.dumps(spec)


def install():
    who = json.loads(subprocess.check_output(["tailscale","status","--json"]))
    username = who["User"][str(who["Self"]["UserID"])]["LoginName"]
    if not username or who["Self"].get("Tags"):
        raise ValueError("Expected an untagged user-owned device")
    agents = Path.home()/"Library/LaunchAgents"
    paths = {m: agents/f"com.donwb.surf-{m}.plist" for m in ("serve","monitor","backup")}
    if any(path.exists() for path in paths.values()):
        raise FileExistsError("Existing jobs must be updated in place")
    ROOT.mkdir(mode=0o700,parents=True,exist_ok=True)
    collect.save(ROOT/"owner",username.encode())
    for filename in FILES:
        collect.save(ROOT/filename,Path(__file__).with_name(filename).read_bytes())
    for mode,path in paths.items():
        collect.save(path,plist(mode))


if __name__ == "__main__":
    os.umask(0o077)
    install()
