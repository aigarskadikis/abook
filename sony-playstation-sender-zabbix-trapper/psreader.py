#!/usr/bin/env python3
"""Read any number of PlayStation 1/2/3/4 controllers at once.

Prints human-readable press/release events with one shared set of button names.
No dependencies: only Python and the drivers already built into Linux.

    python3 psreader.py                     # listen on every controller found
    python3 psreader.py --list              # show the controllers found and exit
    python3 psreader.py -c ds4 -c psx2      # only these controllers
    python3 psreader.py --raw               # also print events this script does not name

Supported (see SUPPORTED below):
    psx1, psx2  PS1 / PS2 pads on a "Twin USB Joystick" adapter (0810:0001), ports 1 and 2
    ds3         DualShock 3 / Sixaxis (054c:0268), kernel driver hid_sony
    ds4         DualShock 4 (054c:05c4, 054c:09cc), kernel driver hid_playstation
    ds5         DualSense (054c:0ce6, 054c:0df2), kernel driver hid_playstation (untested)
A second controller of the same kind gets a number: ds4, ds4-2, ...

Button names (the same on every controller):
    TRIANGLE CIRCLE CROSS SQUARE L1 R1 L2 R2 SELECT START UP DOWN LEFT RIGHT
    L3 R3 PS   (L3/R3: DualShock pads, PS: DualShock 3/4 only)
On DualShock 4 / DualSense, SHARE / CREATE is SELECT and OPTIONS is START.
"""
import argparse
import fcntl
import os
import select
import struct
import sys

# (vendor, product) -> (short kind, description). Matched on the I: line of
# /proc/bus/input/devices, so USB and Bluetooth both work.
SUPPORTED = {
    (0x0810, 0x0001): ("psx", "PS1/PS2 pad via Twin USB Joystick adapter"),
    (0x054C, 0x0268): ("ds3", "DualShock 3 / Sixaxis"),
    (0x054C, 0x05C4): ("ds4", "DualShock 4 (CUH-ZCT1x)"),
    (0x054C, 0x09CC): ("ds4", "DualShock 4 (CUH-ZCT2x)"),
    (0x054C, 0x0BA0): ("ds4", "DualShock 4 USB wireless adapter"),
    (0x054C, 0x0CE6): ("ds5", "DualSense"),
    (0x054C, 0x0DF2): ("ds5", "DualSense Edge"),
}
# Sony controllers also create these extra input devices; they carry no buttons we want.
SKIP_SUFFIXES = (" Motion Sensors", " Touchpad")

EV_SYN, EV_KEY, EV_ABS = 0x00, 0x01, 0x03
ABS_X, ABS_Y, ABS_Z, ABS_RZ, ABS_HAT0X, ABS_HAT0Y = 0x00, 0x01, 0x02, 0x05, 0x10, 0x11
EVIOCGABS = 0x80184540          # + axis number: read an axis's current value (struct input_absinfo)
TWIN_STICK_AXES = (ABS_X, ABS_Y, ABS_Z, ABS_RZ)
TWIN_DIGITAL = {0, 127, 255}    # the only X/Y values with the ANALOG light off

# Standard Linux gamepad codes, used by hid_sony (DS3) and hid_playstation (DS4/DS5).
STANDARD_BUTTONS = {
    304: "CROSS", 305: "CIRCLE", 307: "TRIANGLE", 308: "SQUARE",   # BTN_SOUTH/EAST/NORTH/WEST
    310: "L1", 311: "R1", 312: "L2", 313: "R2",                    # BTN_TL/TR/TL2/TR2
    314: "SELECT", 315: "START", 316: "PS",                        # BTN_SELECT/START/MODE
    317: "L3", 318: "R3",                                          # BTN_THUMBL/THUMBR
    544: "UP", 545: "DOWN", 546: "LEFT", 547: "RIGHT",             # BTN_DPAD_* (DS3)
}
# The Twin USB Joystick adapter reports generic joystick buttons BTN_TRIGGER..BTN_BASE6.
TWIN_BUTTONS = {
    288: "TRIANGLE", 289: "CIRCLE", 290: "CROSS", 291: "SQUARE",
    292: "L2", 293: "R2", 294: "L1", 295: "R1",
    296: "SELECT", 297: "START", 298: "L3", 299: "R3",
}

EVENT_FMT = "llHHi"
EVENT_SIZE = struct.calcsize(EVENT_FMT)


class Controller:
    """One opened controller: its label, event file and how to decode its events."""

    def __init__(self, label, kind, desc, path):
        self.label, self.kind, self.desc, self.path = label, kind, desc, path
        self.buttons = TWIN_BUTTONS if kind == "psx" else STANDARD_BUTTONS
        # axis -> (name for the low end, name for the high end)
        self.dpad_axes = {ABS_HAT0X: ("LEFT", "RIGHT"), ABS_HAT0Y: ("UP", "DOWN")}
        if kind == "psx":
            self.dpad_axes.update({ABS_X: ("LEFT", "RIGHT"), ABS_Y: ("UP", "DOWN")})
        self.dpad_state = dict.fromkeys(self.dpad_axes)
        self.sticks = dict.fromkeys(TWIN_STICK_AXES, 127)   # psx only: latest X/Y/Z/RZ
        self.fd = None

    def dpad_name(self, axis, value):
        lo, hi = self.dpad_axes[axis]
        if axis in (ABS_HAT0X, ABS_HAT0Y):       # -1 / 0 / 1
            return lo if value < 0 else hi if value > 0 else None
        return lo if value < 64 else hi if value > 191 else None

    def twin_digital(self):
        """True when a Twin adapter port's pad has the ANALOG light off.

        Light off: the D-pad is on X/Y (only 0, 127 or 255) and Z/RZ sit at exactly 127.
        Light on: the D-pad moves to HAT0X/HAT0Y and X/Y/Z/RZ carry the sticks,
        which rest a little off 127. Switching the light off sets all four to 127.
        """
        s = self.sticks
        return (s[ABS_Z] == 127 and s[ABS_RZ] == 127
                and s[ABS_X] in TWIN_DIGITAL and s[ABS_Y] in TWIN_DIGITAL)

    def twin_xy_dpad(self):
        """Yield (name, pressed) for D-pad changes on X/Y after a complete report."""
        digital = self.twin_digital()
        for axis in (ABS_X, ABS_Y):
            old = self.dpad_state[axis]
            new = self.dpad_name(axis, self.sticks[axis]) if digital else None
            if old != new:
                if old:
                    yield old, False
                if new:
                    yield new, True
                self.dpad_state[axis] = new

    def load_sticks(self):
        """psx only: read the current X/Y/Z/RZ so the mode is known before any event."""
        for axis in TWIN_STICK_AXES:
            buf = bytearray(24)
            try:
                fcntl.ioctl(self.fd, EVIOCGABS + axis, buf)
            except OSError:
                continue
            self.sticks[axis] = struct.unpack_from("i", buf)[0]
        # Treat a D-pad already held at start as the resting state: no event for it.
        list(self.twin_xy_dpad())


def find_controllers():
    """Return [Controller, ...] for every supported controller, in a stable order."""
    with open("/proc/bus/input/devices") as f:
        blocks = f.read().strip().split("\n\n")
    found = []
    for block in blocks:
        info = {}
        for line in block.splitlines():
            if len(line) > 3 and line[1] == ":":
                info.setdefault(line[0], line[3:])
        try:
            fields = dict(kv.split("=", 1) for kv in info.get("I", "").split())
            ids = (int(fields["Vendor"], 16), int(fields["Product"], 16))
        except (KeyError, ValueError):
            continue
        name = info.get("N", "")[6:-1]
        if ids not in SUPPORTED or name.endswith(SKIP_SUFFIXES):
            continue
        event = next((h for h in info.get("H", "").split("=", 1)[-1].split() if h.startswith("event")), None)
        if not event:
            continue
        sysfs = info.get("S", "")
        input_no = int(sysfs.rsplit("input", 1)[-1]) if sysfs.rsplit("input", 1)[-1].isdigit() else 0
        found.append((ids, input_no, event))

    # Kinds in SUPPORTED order; within a kind, lower inputN first (the Twin adapter
    # registers port 1 before port 2).
    order = {kind: i for i, kind in enumerate(dict.fromkeys(k for k, _ in SUPPORTED.values()))}
    found.sort(key=lambda x: (order[SUPPORTED[x[0]][0]], x[1]))

    controllers, counts = [], {}
    for ids, _, event in found:
        kind, desc = SUPPORTED[ids]
        counts[kind] = counts.get(kind, 0) + 1
        n = counts[kind]
        if kind == "psx":
            label, desc = f"psx{n}", f"{desc}, port {n}"
        else:
            label = kind if n == 1 else f"{kind}-{n}"
        controllers.append(Controller(label, kind, desc, f"/dev/input/{event}"))
    return controllers


def open_controllers(labels=None, quiet=False):
    """Open the controllers (all, or only those in labels). Returns {fd: Controller}.

    Exits with a message when none is found or an event file cannot be opened.
    """
    controllers = find_controllers()
    if labels:
        unknown = set(labels) - {c.label for c in controllers}
        if unknown:
            found = ", ".join(c.label for c in controllers) or "none"
            sys.exit(f"Controller(s) not found: {', '.join(sorted(unknown))} (found: {found}).")
        controllers = [c for c in controllers if c.label in labels]
    if not controllers:
        sys.exit("No PlayStation controller found. Plug one in and check 'lsusb'.")

    fds = {}
    for c in controllers:
        try:
            c.fd = os.open(c.path, os.O_RDONLY | os.O_NONBLOCK)
        except PermissionError:
            sys.exit(f"Permission denied on {c.path} (add yourself to the 'input' group).")
        fds[c.fd] = c
        if c.kind == "psx":
            c.load_sticks()
        if not quiet:
            print(f"{c.label:<6} {c.path:<19} {c.desc}", file=sys.stderr)
    return fds


def read_events(fds, raw=False):
    """Yield (label, name, pressed, timestamp) forever for the open controllers ({fd: Controller}).

    name is a button name (see the module docstring), pressed is True/False and
    timestamp is the kernel's event time in seconds (float). With raw=True, events
    without a name are also yielded, with name "KEY <code>" or "ABS <code>" and
    pressed set to the raw value.
    """
    while True:
        ready, _, _ = select.select(list(fds), [], [])
        for fd in ready:
            c = fds[fd]
            try:
                data = os.read(fd, EVENT_SIZE * 64)
            except BlockingIOError:
                continue
            except OSError:
                sys.exit(f"{c.label}: device disconnected.")
            if not data:
                sys.exit(f"{c.label}: device closed.")
            for off in range(0, len(data) - EVENT_SIZE + 1, EVENT_SIZE):
                sec, usec, etype, code, value = struct.unpack_from(EVENT_FMT, data, off)
                ts = sec + usec / 1e6
                if etype == EV_KEY and code in c.buttons:
                    if value in (0, 1):                     # 2 = autorepeat
                        yield c.label, c.buttons[code], bool(value), ts
                elif c.kind == "psx" and etype == EV_ABS and code in TWIN_STICK_AXES:
                    # Decided at the end of the report: a mode switch changes all four at once.
                    c.sticks[code] = value
                    if raw:
                        yield c.label, f"ABS {code}", value, ts
                elif c.kind == "psx" and etype == EV_SYN and code == 0:
                    for name, pressed in c.twin_xy_dpad():
                        yield c.label, name, pressed, ts
                elif etype == EV_ABS and code in c.dpad_axes:
                    old, new = c.dpad_state[code], c.dpad_name(code, value)
                    if old == new:
                        continue
                    if old:
                        yield c.label, old, False, ts
                    if new:
                        yield c.label, new, True, ts
                    c.dpad_state[code] = new
                elif raw and etype == EV_KEY:
                    yield c.label, f"KEY {code}", value, ts
                elif raw and etype == EV_ABS:
                    yield c.label, f"ABS {code}", value, ts


def main():
    ap = argparse.ArgumentParser(
        description=__doc__.splitlines()[0],
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="\n".join(__doc__.splitlines()[2:]),
    )
    ap.add_argument("-c", "--controller", action="append", metavar="LABEL",
                    help="only read this controller (e.g. psx1, ds4); repeat for more (default all)")
    ap.add_argument("-l", "--list", action="store_true", help="list the controllers found and exit")
    ap.add_argument("--raw", action="store_true",
                    help="also print key/axis events without a name (sticks, analog triggers, ...)")
    args = ap.parse_args()

    if args.list:
        controllers = find_controllers()
        for c in controllers:
            print(f"{c.label:<6} {c.path:<19} {c.desc}")
        sys.exit(0 if controllers else 1)

    fds = open_controllers(args.controller)
    print("Listening... Ctrl+C to quit.", file=sys.stderr)
    try:
        for label, name, pressed, _ in read_events(fds, raw=args.raw):
            if isinstance(pressed, bool):
                print(f"[{label}] {name:<8} {'pressed' if pressed else 'released'}", flush=True)
            else:
                print(f"[{label}] {name:<8} = {pressed}", flush=True)
    except KeyboardInterrupt:
        pass
    finally:
        for fd in fds:
            os.close(fd)


if __name__ == "__main__":
    main()
