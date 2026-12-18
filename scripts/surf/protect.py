"""Incremental encrypted backup of the Studio surf datasets to a pinned local volume."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import secrets
import subprocess
import time

from collect import save, encode

BASE = Path.home()/"Library/Application Support"
ROOT = BASE/"BeachSurfBoard"
KEY = ROOT/"recovery.key"
RESTIC = "/opt/homebrew/bin/restic"
VOLUME = Path("/Volumes/Elements")
VOLUME_ID = "DA753CF1-C0D5-49BD-BA1A-F2345055339D"
REPO = VOLUME/"BeachSurfBackup"
STAMP = ROOT/"backup.json"
INTERVAL = 6*3600


def target():
    if not VOLUME.is_mount() or REPO.is_symlink():
        raise ValueError("drive_missing")
    info = plistlib.loads(subprocess.check_output(
        ["/usr/sbin/diskutil","info","-plist",str(VOLUME)],timeout=10))
    if info.get("VolumeUUID") != VOLUME_ID or info.get("MountPoint") != str(VOLUME):
        raise ValueError("wrong_drive")


def restic(*args):
    target()
    return subprocess.check_output([RESTIC,"-r",str(REPO),"--password-file",str(KEY),
                                    "--no-cache",*args],timeout=3600)


def initialize():
    target()
    ROOT.mkdir(mode=0o700,parents=True,exist_ok=True)
    if REPO.exists() or (ROOT/"repo.id").exists():
        raise FileExistsError("Refusing to initialize over an existing repository")
    if not KEY.exists():
        save(KEY,(secrets.token_urlsafe(48)+"\n").encode())
    restic("init")
    save(ROOT/"repo.id",json.loads(restic("cat","config"))["id"].encode())


def sources():
    paths = [BASE/"BeachSurf/data",BASE/"BeachSurfReview/catalog.json",
             BASE/"BeachSurfReview/review.json",BASE/"BeachFieldReports/clips"]
    if (ROOT/"voice.json").is_file():
        paths.append(ROOT/"voice.json")
    return paths


def backup(force=False):
    prev = json.loads(STAMP.read_bytes()) if STAMP.exists() else {}
    try:
        target()
        if not force and prev.get("ok") and 0 <= time.time()-prev["completed"] < INTERVAL:
            return prev
        if json.loads(restic("cat","config"))["id"] != (ROOT/"repo.id").read_text():
            raise ValueError("wrong_repository")
        result = restic("backup","--json","--tag","beachsurf","--exclude","*.part",
                        "--exclude","*.lock","--exclude","*.key","--exclude","*/tmp*/pending",
                        *map(str,sources()))
        last = json.loads(result.splitlines()[-1])
        if last["message_type"]!="summary" or not last.get("snapshot_id"):
            raise ValueError("no_snapshot")
        verified = prev.get("verified",0)
        if time.time()-verified > 7*86400:
            restic("check","--read-data")
            verified = int(time.time())
        state = dict(ok=True, completed=int(time.time()), verified=verified,
                     files=last["total_files_processed"], snapshot=last["snapshot_id"])
    except Exception as error:
        state = dict(prev,ok=False,failed=int(time.time()),
                     reason="drive" if isinstance(error,ValueError) else "backup")
        save(STAMP,encode(state),replace=True)
        raise
    save(STAMP,encode(state),replace=True)
    return state


if __name__=="__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--init",action="store_true")
    args = parser.parse_args()
    if args.init:
        initialize()
    print(json.dumps(backup(force=True)))
