# How Linux reads a PlayStation 1 controller (no special software needed)

This folder has a small script, `psreader.py`, that prints what you press on an
original PlayStation 1 controller (and on PS2, PS3 and PS4 controllers too):

```
[psx2] CROSS    pressed
[psx2] CROSS    released
[psx2] UP       pressed
```

It doesn't need any drivers, libraries or programs to be installed. It only uses
Python and features that are already built into Linux. This guide explains how
that works, step by step, for people who have never looked at this before.

---

## The short version

1. The USB adapter tells the computer *"I'm a joystick."*
2. Linux already has a built-in driver for joysticks, so it just works.
3. Linux turns every button press into a tiny message and drops it into a
   special file in `/dev/input/`.
4. Our script opens that file and reads the messages, like reading a text file
   that keeps growing.

That's it. The rest of this page explains each step.

---

## Step 1: The adapter translates the old plug into USB

A PS1 controller is from 1994 and uses Sony's own plug, not USB. A computer can't
talk to it directly.

The **adapter** (ours shows up as `Twin USB Joystick`, USB ID `0810:0001`) sits in
between. It has two PlayStation ports on one side and a USB plug on the other.
It talks to the controller in the PlayStation's language and to the computer in
USB's language.

You can see it with:

```
lsusb
```

```
Bus 003 Device 079: ID 0810:0001 Personal Communication Systems, Inc. Dual PSX Adaptor
```

## Step 2: The adapter says "I'm a standard input device" (HID)

USB has a standard called **HID** (Human Interface Device). Keyboards, mice and
most gamepads use it. A HID device introduces itself to the computer with a short
description that is basically:

> "I have 12 buttons and a few axes. Here is how my data is laid out."

Because this description is standard, **one generic driver works for thousands
of different devices**. Linux has this driver (`usbhid`) built into the kernel,
so there's nothing to install. Plug it in and it's recognized.

> **Kernel** = the core of the operating system. It talks to the hardware so
> regular programs don't have to.

## Step 3: Linux gives the controller a file in `/dev/input/`

In Linux, **many devices look like files**. That's one of its oldest and most
useful ideas. Once the controller is recognized, the kernel creates files for it:

```
ls -l /dev/input/by-id/
```

```
usb-0810_Twin_USB_Joystick-event-joystick -> ../event5
usb-0810_Twin_USB_Joystick-joystick       -> ../js1
```

There are two kinds of file:

| File | What it is |
|---|---|
| `/dev/input/eventN` | The modern, detailed interface (called **evdev**). Our script uses this one. |
| `/dev/input/jsN` | An older, simpler joystick interface, kept for old programs. |

The adapter has **two** controller ports, so Linux creates **two** devices for it,
one per port, even if only one controller is plugged in. You can list every
input device and its files with:

```
cat /proc/bus/input/devices
```

> ⚠️ The number in `eventN` can change after a reboot or replug. That's why the
> script looks for the device by **name** instead of a fixed number.

## Step 4: Every button press becomes a small message (an "event")

When you press a button, the adapter sends the new state over USB. The kernel
turns it into one or more **events** and puts them in the `eventN` file.

Each event is always exactly **24 bytes** (on a 64-bit computer), with 5 parts:

| Part | Size | Meaning | Example |
|---|---|---|---|
| seconds | 8 bytes | when it happened | `1764330000` |
| microseconds | 8 bytes | the fraction of a second | `889998` |
| **type** | 2 bytes | what *kind* of event | `1` = a button (key) |
| **code** | 2 bytes | *which* button or axis | `290` = Cross ✕ |
| **value** | 4 bytes | *what happened* | `1` = pressed, `0` = released |

So pressing and releasing ✕ produces, in plain words:

```
type=1 (button)  code=290 (Cross)  value=1 (pressed)
type=0 (sync)    "that's everything for this moment"
type=1 (button)  code=290 (Cross)  value=0 (released)
type=0 (sync)
```

The event types you'll see from this controller:

| Type | Name | Meaning |
|---|---|---|
| 0 | `EV_SYN` | "End of this batch." Safe to ignore. |
| 1 | `EV_KEY` | A button went down (1) or up (0). |
| 3 | `EV_ABS` | An axis moved to a new position. |
| 4 | `EV_MSC` | Extra raw info from the hardware. Safe to ignore. |

## Step 5: Which code is which button

We found these by pressing each button in a known order and watching the codes.

**Buttons** (type 1, `EV_KEY`):

| PS1 button | Code |
|---|---|
| △ Triangle | 288 |
| ○ Circle | 289 |
| ✕ Cross | 290 |
| □ Square | 291 |
| L2 | 292 |
| R2 | 293 |
| L1 | 294 |
| R1 | 295 |
| Select | 296 |
| Start | 297 |

**D-pad** (type 3, `EV_ABS`). The D-pad isn't reported as four buttons. It's
reported as two **axes**, like a joystick that can only be all the way to one side
or centered:

| Direction | Axis code | Value |
|---|---|---|
| Up | 1 (Y axis) | 0 |
| Down | 1 (Y axis) | 255 |
| Left | 0 (X axis) | 0 |
| Right | 0 (X axis) | 255 |
| *released* | either | 127 (the middle) |

## Step 6: The script just reads the file

Because the controller is "just a file", reading it is simple. Here's what
`psreader.py` does for a PS1 pad, in plain words:

1. **Find the controller.** Read `/proc/bus/input/devices`, look for the
   adapter's USB ID `0810:0001` (the `Twin USB Joystick`), and note its
   `eventN` file. The first one found is port 1 (`psx1`) and the second is
   port 2 (`psx2`).
2. **Open the file** for reading, like any other file.
3. **Wait** until there's something to read. The `select` function sleeps
   without using CPU until a button is pressed.
4. **Read 24 bytes at a time** and split them into the 5 parts using Python's
   built-in `struct` module.
5. **Look up the code** in the tables above and print a friendly name.
6. For the D-pad, **remember the last position** of each axis, so going from
   127 to 0 prints "UP pressed" and going back to 127 prints "UP released".

The heart of it is only a few lines:

```python
import os, struct

fd = os.open("/dev/input/event16", os.O_RDONLY)
while True:
    data = os.read(fd, 24)                      # one event
    sec, usec, etype, code, value = struct.unpack("llHHi", data)
    if etype == 1:                              # a button
        print("button", code, "pressed" if value else "released")
```

`"llHHi"` is a format string that tells Python how to split the bytes: two
long numbers (the time), two short unsigned numbers (type and code), and one
signed integer (value).

---

## Try it yourself

Run the script (Ctrl+C to quit):

```
python3 psreader.py                     # every controller
python3 psreader.py --list              # which controllers were found
python3 psreader.py -c psx2             # just adapter port 2
```

`psx1` and `psx2` are the two controller sockets on the USB adapter. They have
nothing to do with network ports.

Want to see the raw bytes with no Python at all? This prints garbage-looking
characters every time you press a button, which proves the data is really
flowing through a plain file (replace `16` with your number):

```
cat /dev/input/event16 | xxd
```

## "Permission denied"?

The device files belong to the `input` group:

```
ls -l /dev/input/event16
crw-rw----+ 1 root input 13, 80 ... /dev/input/event16
```

On most desktop Linux systems, the person sitting at the computer gets access
automatically (that's what the `+` at the end of the permissions means: an extra
access rule). If you still get "Permission denied", add yourself to the group,
then log out and back in:

```
sudo usermod -aG input $USER
```

---

## Summary

```
 PS1 controller
      │  Sony's own protocol
      ▼
 USB adapter (0810:0001)
      │  USB HID: "I'm a joystick with 12 buttons"
      ▼
 Linux kernel (built-in usbhid driver)
      │  turns presses into 24-byte events
      ▼
 /dev/input/event16   ← just a file
      │  os.read()
      ▼
 psreader.py   →  "CROSS pressed"
```

No special software is needed because every layer uses a **standard**: USB HID
for the hardware and evdev for the files. Linux already knows both.
