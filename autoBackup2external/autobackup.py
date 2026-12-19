#!/usr/bin/env python3
"""autobackup.py <FS-UUID>

Syncs every folder mapped to <FS-UUID> in drives.csv onto that drive, then unmounts it.
Normally started by systemd (autobackup@<uuid>.service) from a udev rule when the drive is plugged in.

Env:  AUTOBACKUP_CONF=/path/drives.csv   (default /etc/autobackup/drives.csv)
      AUTOBACKUP_DRYRUN=1                (rsync --dry-run, still mounts/unmounts)
      AUTOBACKUP_NOUNMOUNT=1             (leave the drive mounted afterwards)
      AUTOBACKUP_NOPOWEROFF=1            (unmount only, skip "Safely Remove" power-off)
      AUTOBACKUP_LOGDIR=/tmp             (where per-job rsync output/error files are written)
"""
import csv
import fcntl
import json
import os
import subprocess
import sys
import time
from pathlib import Path

CONF = os.environ.get("AUTOBACKUP_CONF", "/etc/autobackup/drives.csv")
DRYRUN = os.environ.get("AUTOBACKUP_DRYRUN") == "1"
NOUNMOUNT = os.environ.get("AUTOBACKUP_NOUNMOUNT") == "1"
NOPOWEROFF = os.environ.get("AUTOBACKUP_NOPOWEROFF") == "1"
LOGDIR = os.environ.get("AUTOBACKUP_LOGDIR", "/tmp")
MOUNT_WAIT = 30  # seconds to wait for the desktop automounter before mounting ourselves
UNIX_FS = {"ext2", "ext3", "ext4", "xfs", "btrfs", "f2fs", "zfs"}
YES = {"yes", "y", "true", "1"}


def log(uuid, msg):
    print(f"[autobackup {uuid}] {msg}", flush=True)


def read_jobs(uuid):
    jobs = []
    with open(CONF, newline="") as f:
        rows = (line for line in f if line.strip() and not line.lstrip().startswith("#"))
        for row in csv.reader(rows):
            row = [c.strip() for c in row] + [""] * 4
            c_uuid, src, sub, delete = row[:4]
            if c_uuid.lower() == "uuid" or c_uuid.lower() != uuid.lower():
                continue
            jobs.append({"src": src, "sub": sub, "delete": delete.lower() in YES})
    return jobs


def mountpoint_of(dev):
    r = subprocess.run(["findmnt", "-J", "-o", "TARGET,FSTYPE", "--source", dev],
                       capture_output=True, text=True)
    if not r.stdout.strip():
        return None, None
    fs = json.loads(r.stdout)["filesystems"][0]
    return fs["target"], fs["fstype"]


def safely_remove(dev, L):
    """Thunar's "Safely Remove": power off the whole drive via udisks."""
    if NOPOWEROFF:
        L("not powering off (AUTOBACKUP_NOPOWEROFF=1) - safe to unplug")
        return
    parent = subprocess.run(["lsblk", "-no", "PKNAME", dev],
                            capture_output=True, text=True).stdout.split()
    disk = f"/dev/{parent[0]}" if parent else dev  # unpartitioned drive: dev is the disk
    mounts = subprocess.run(["lsblk", "-nr", "-o", "MOUNTPOINT", disk],
                            capture_output=True, text=True).stdout.split()
    if mounts:
        L(f"not powering off {disk}: other partitions still mounted - safe to unplug")
    elif subprocess.run(["udisksctl", "power-off", "-b", disk, "--no-user-interaction"]).returncode == 0:
        L(f"drive {disk} safely removed (powered off) - unplug it")
    else:
        L(f"WARNING: power-off of {disk} failed - drive is unmounted, safe to unplug")


def main():
    if len(sys.argv) != 2:
        sys.exit(f"usage: {sys.argv[0]} <filesystem-uuid>")
    uuid = sys.argv[1]
    L = lambda m: log(uuid, m)

    # one run per drive at a time
    lockdir = "/run/lock" if os.access("/run/lock", os.W_OK) else "/tmp"
    lockf = open(f"{lockdir}/autobackup-{uuid}.lock", "w")
    try:
        fcntl.flock(lockf, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        L("another run is already active, exiting")
        return 0

    try:
        jobs = read_jobs(uuid)
    except OSError as e:
        L(f"config {CONF} not readable: {e}")
        return 1
    if not jobs:
        L(f"no mapping in {CONF}, nothing to do")
        return 0

    # locate device
    link = Path("/dev/disk/by-uuid") / uuid
    for _ in range(20):
        if link.exists():
            break
        time.sleep(0.5)
    else:
        L(f"device with UUID {uuid} not found")
        return 1
    dev = str(link.resolve())

    # wait for automount, else mount via udisks
    mp = fstype = None
    for _ in range(MOUNT_WAIT):
        mp, fstype = mountpoint_of(dev)
        if mp:
            break
        time.sleep(1)
    if not mp:
        L(f"not automounted, mounting {dev} via udisksctl")
        if subprocess.run(["udisksctl", "mount", "-b", dev, "--no-user-interaction"]).returncode:
            L("mount failed")
            return 1
        mp, fstype = mountpoint_of(dev)
    if not mp:
        L("could not determine mount point")
        return 1
    L(f"device {dev} mounted at {mp} ({fstype})")
    if not os.access(mp, os.W_OK):
        L(f"{mp} is not writable")
        return 1

    # rsync options by filesystem
    if fstype in UNIX_FS:
        base = ["-aH"]
    else:  # ntfs / fuseblk / exfat / vfat: no unix owners/permissions, coarse timestamps
        base = ["-rt", "--modify-window=2"]
    base += ["--verbose", "--partial", "--human-readable", "--info=stats1,progress0",
             "--exclude=System Volume Information", "--exclude=$RECYCLE.BIN"]
    if DRYRUN:
        base += ["--dry-run", "--itemize-changes"]

    failed = False
    for job in jobs:
        src = job["src"].rstrip("/") + "/"
        dst = os.path.join(mp, job["sub"].lstrip("/")).rstrip("/") + "/"
        if not os.path.isdir(src):
            L(f"SKIP: source {src} does not exist")
            failed = True
            continue
        try:
            os.makedirs(dst, exist_ok=True)
        except OSError as e:
            L(f"FAIL: cannot create {dst}: {e}")
            failed = True
            continue
        opts = base + (["--delete"] if job["delete"] else [])
        # per-job log files: progress (stdout) and errors / files not synced (stderr)
        name = (job["sub"].strip("/") or os.path.basename(src.rstrip("/"))).replace("/", "_")
        stamp = time.strftime("%Y.%m.%d.%H.%M")
        out_log = os.path.join(LOGDIR, f"output_{name}_{stamp}.txt")
        err_log = os.path.join(LOGDIR, f"error_{name}_{stamp}.txt")
        L(f"rsync {src} -> {dst} (delete={'yes' if job['delete'] else 'no'})")
        L(f"progress: {out_log}  errors: {err_log}")
        start = time.monotonic()
        with open(out_log, "w") as out, open(err_log, "w") as err:
            rc = subprocess.run(["rsync", *opts, src, dst], stdout=out, stderr=err).returncode
        if rc == 0:
            L(f"OK: {src} done in {time.monotonic() - start:.0f}s")
        else:
            L(f"FAIL: rsync exit code {rc} for {src} (see {err_log})")
            failed = True

    # unmount
    os.sync()
    if NOUNMOUNT:
        L(f"leaving {mp} mounted (AUTOBACKUP_NOUNMOUNT=1)")
    else:
        for _ in range(6):
            if not mountpoint_of(dev)[0]:
                break
            if subprocess.run(["udisksctl", "unmount", "-b", dev, "--no-user-interaction"],
                              capture_output=True).returncode and \
               subprocess.run(["umount", dev], capture_output=True).returncode:
                time.sleep(5)
        if mountpoint_of(dev)[0]:
            L(f"WARNING: could not unmount {dev} (busy?)")
            failed = True
        else:
            L(f"unmounted {dev}")
            safely_remove(dev, L)

    L("finished WITH ERRORS" if failed else "finished successfully")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
