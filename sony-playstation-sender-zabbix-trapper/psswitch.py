#!/usr/bin/env python3
"""Use four face buttons of any PlayStation 1/2/3/4 controller as two on/off switches for Zabbix trapper items.

All connected controllers work at the same time and drive the same two switches.
Only button presses count. Releases and all other buttons are ignored.

    Cross    -> firstKey  = 0        Circle   -> secondKey = 0
    Square   -> firstKey  = 1        Triangle -> secondKey = 1

    python3 psswitch.py                                   # host psjoy, keys firstKey/secondKey
    python3 psswitch.py -s psjoy --first-key pump --second-key lamp
    python3 psswitch.py -z 192.168.88.18 -p 30051 -s psjoy      # remote server or proxy
    python3 psswitch.py --zabbix-server 192.168.88.18 --port 30051 --host psjoy
    python3 psswitch.py -c ds4 -c psx2                    # only these controllers (see psreader.py --list)
    python3 psswitch.py --dry-run                         # print what would be sent
"""
# Tested on (2026-12-02), all four connected at the same time:
#   psx1/psx2  Sony SCPH-1200 (PS1) and SCPH-10010 (PS2) on a "Twin USB Joystick" adapter (0810:0001)
#   ds3        Sony CECHZC1U DualShock 3 (054c:0268), USB cable
#   ds4        Sony CUH-ZCT2E DualShock 4 (054c:09cc), USB cable
#   OS:        Debian GNU/Linux 13 (trixie), kernel 6.12.117+deb13-amd64, Python 3.13.5

import argparse
import os
import queue
import re
import shutil
import subprocess
import sys
import threading

from psreader import open_controllers, read_events

# button -> (which key, value)
ACTIONS = {
    "CROSS": ("first", 0),
    "SQUARE": ("first", 1),
    "CIRCLE": ("second", 0),
    "TRIANGLE": ("second", 1),
}


def quote(field):
    """Quote a field for zabbix_sender's input file: escape backslashes and double quotes."""
    return '"' + field.replace("\\", "\\\\").replace('"', '\\"') + '"'


def sender_worker(q, args):
    """Send queued values one zabbix_sender call each, so a failure names its key."""
    cmd = [args.sender, "-z", args.server, "-p", str(args.server_port), "-T", "-N", "-i", "-"]
    while True:
        item = q.get()
        if item is None:
            return
        key, ts, value = item
        sec = int(ts)
        ns = int(round((ts - sec) * 1e9)) % 1_000_000_000
        # Input file line format with -T -N: <host> <key> <clock> <ns> <value>
        payload = f"{quote(args.host)} {quote(key)} {sec} {ns} {value}\n"

        if args.dry_run:
            sys.stdout.write(payload)
            sys.stdout.flush()
            continue
        try:
            res = subprocess.run(cmd, input=payload, capture_output=True, text=True, timeout=30)
        except (OSError, subprocess.TimeoutExpired) as e:
            print(f"FAILED host={args.host} key={key} value={value}: {e}", file=sys.stderr, flush=True)
            continue
        # Exit codes: 0 processed, 2 value rejected (e.g. no such item), 1 error.
        out = " ".join((res.stdout + res.stderr).split())
        # zabbix_sender exits 0 even when it could not parse the line ("skipped: 1").
        skipped = re.search(r"\bskipped: [1-9]", out) or re.search(r"\bsent: 0\b", out)
        if res.returncode != 0 or skipped:
            print(f"FAILED host={args.host} key={key} value={value} "
                  f"(zabbix_sender exit {res.returncode}): {out}", file=sys.stderr, flush=True)
        elif args.verbose:
            print(f"ok host={args.host} key={key} value={value}: {out}", file=sys.stderr, flush=True)


def main():
    ap = argparse.ArgumentParser(
        description=__doc__.splitlines()[0],
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="\n".join(__doc__.splitlines()[2:]),
    )
    ap.add_argument("-z", "--zabbix-server", dest="server", default="127.0.0.1", metavar="SERVER",
                    help="Zabbix server or proxy address (default 127.0.0.1)")
    ap.add_argument("-p", "--port", dest="server_port", type=int, default=10051, metavar="PORT",
                    help="Zabbix server or proxy trapper port (default 10051)")
    ap.add_argument("-s", "--host", default="psjoy", help="Zabbix host name (default psjoy)")
    ap.add_argument("--first-key", default="firstKey", help="item key for Cross(0)/Square(1) (default firstKey)")
    ap.add_argument("--second-key", default="secondKey", help="item key for Circle(0)/Triangle(1) (default secondKey)")
    ap.add_argument("-c", "--controller", action="append", metavar="LABEL",
                    help="only read this controller (psx1, psx2, ds3, ds4, ...); repeat for more (default all)")
    ap.add_argument("--sender", default="zabbix_sender", help="path to zabbix_sender")
    ap.add_argument("--dry-run", action="store_true", help="print sender input instead of sending")
    ap.add_argument("-v", "--verbose", action="store_true", help="show zabbix_sender output on success too")
    args = ap.parse_args()

    keys = {"first": args.first_key, "second": args.second_key}
    if not args.dry_run and not shutil.which(args.sender):
        sys.exit(f"{args.sender} not found (install zabbix-sender or pass --sender).")

    fds = open_controllers(args.controller)

    q = queue.Queue()
    worker = threading.Thread(target=sender_worker, args=(q, args), daemon=True)
    worker.start()

    target = "dry run" if args.dry_run else f"{args.server}:{args.server_port}"
    print(f"Sending to {target} as host '{args.host}': "
          f"Cross/Square -> {args.first_key}, Circle/Triangle -> {args.second_key}. Ctrl+C to quit.",
          file=sys.stderr)
    try:
        for label, name, pressed, ts in read_events(fds):
            if not pressed or name not in ACTIONS:
                continue
            which, value = ACTIONS[name]
            key = keys[which]
            print(f"[{label}] {name.capitalize()} -> {key} = {value}", file=sys.stderr, flush=True)
            q.put((key, ts, value))
    except KeyboardInterrupt:
        pass
    finally:
        q.put(None)          # send whatever is queued, then stop
        worker.join(timeout=10)
        for fd in fds:
            os.close(fd)


if __name__ == "__main__":
    main()
