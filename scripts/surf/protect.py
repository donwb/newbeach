"""Incremental encrypted backup of the Studio surf datasets to a pinned local volume."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import plistlib
import secrets
import shutil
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
    return invoke(REPO,*args)


def invoke(repo,*args):
    timeout = {"cat": 45, "backup": 900}.get(args[0], 3600)
    return subprocess.check_output([RESTIC,"-r",str(repo),"--password-file",str(KEY),
                                    "--no-cache",*args],timeout=timeout)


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


def backup(force=False, *, fallback=False):
    # Manual and scheduled runs must never race when updating the last good snapshot.
    with STAMP.with_suffix(".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        try:
            return run_backup(force, STAMP, ROOT/"repo.id", restic, target)
        except Exception:
            if fallback:
                # Keep the external failure visible even after a local success.
                local_backup()
            raise


def local_backup():
    """Independent on-disk snapshots during drive outages. Never initialize on Elements."""
    repo, pin = ROOT/"local-restic", ROOT/"local.id"
    def check_local():
        if repo.is_symlink() or pin.is_symlink() or not KEY.is_file():
            raise ValueError("Invalid fallback location or key")
        if shutil.disk_usage(ROOT).free < 20*1024**3:
            raise OSError("Low space for local backup")
    def local(*args):
        check_local()
        return invoke(repo,*args)
    check_local()
    if not repo.exists() and not pin.exists():
        local("init")
        save(pin,json.loads(local("cat","config"))["id"].encode())
    if not pin.is_file() or not repo.is_dir():
        raise ValueError("Missing fallback repository or identity")
    return run_backup(False, ROOT/"local.json", pin, local, check_local)


def run_backup(force, stamp, pin, cmd, check):
    prev = json.loads(stamp.read_bytes()) if stamp.exists() else {}
    stage = "drive"
    try:
        check()
        if not force and prev.get("scheduled") and prev.get("ok") and 0 <= time.time()-prev["completed"] < INTERVAL:
            return prev
        stage = "repository"
        if json.loads(cmd("cat","config"))["id"] != pin.read_text():
            raise ValueError("wrong_repository")
        stage = "snapshot"
        result = cmd("backup","--json","--tag","beachsurf","--exclude","*.part",
                     "--exclude","*.lock","--exclude","*.key","--exclude","*/tmp*/pending",
                     *map(str,sources()))
        last = json.loads(result.splitlines()[-1])
        if last["message_type"]!="summary" or not last.get("snapshot_id"):
            raise ValueError("no_snapshot")
        verified = prev.get("verified",0)
        if time.time()-verified > 7*86400:
            stage = "verification"
            cmd("check","--read-data")
            verified = int(time.time())
        state = dict(ok=True, scheduled=not force, completed=int(time.time()), verified=verified,
                     files=last["total_files_processed"], snapshot=last["snapshot_id"])
    except Exception as error:
        state = dict(prev,ok=False,failed=int(time.time()),reason=stage,
                     timed_out=isinstance(error,subprocess.TimeoutExpired))
        save(stamp,encode(state),replace=True)
        raise
    save(stamp,encode(state),replace=True)
    return state


if __name__=="__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--init",action="store_true")
    parser.add_argument("--scheduled",action="store_true")
    args = parser.parse_args()
    if args.init:
        initialize()
    print(json.dumps(backup(force=not args.scheduled,fallback=args.scheduled)))
