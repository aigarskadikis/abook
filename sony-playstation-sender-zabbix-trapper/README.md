> **⚠️ Warning: a machine wrote this.**
>
> Every word below was produced by AI: a glorified autocomplete that has never
> held a PlayStation controller, never blown dust out of a cartridge, and never
> felt the shame of a memory card error. It doesn't *understand* Zabbix. It just
> guessed which words usually come next, very confidently, burning a small lake
> of cooling water in the process.
>
> Is it correct? Maybe. It *sounds* correct, which is the whole problem. Test
> everything yourself. Trust nothing. And if it breaks your monitoring, don't
> blame the human who pasted this in. Blame the robot. It can't feel bad about
> it anyway.

# Simulation: two switches on any PlayStation controller

Remember the grey PlayStation controller from 1994? And the three generations
that came after it? They've all got a new job. `psswitch.py` turns four of
their buttons into **two on/off switches** in Zabbix. Press a button and a
number (0 or 1) lands in a Zabbix **trapper item**. Now you can "flip" things
in your monitoring from the couch: fake an alarm, pretend a pump stopped, or
switch an imaginary light on and off.

PS1, PS2, PS3 and PS4 controllers all work, **all at the same time**. Whichever
controller you grab, the same button does the same thing.

## Meet the hardware

![Four PlayStation controllers on a wooden table: a red translucent DualShock 4 (CUH-ZCT2E), a black DualShock 3 (CECHZC1U), a black DualShock 2 (SCPH-10010) and a grey PS1 Analog Controller (SCPH-1200), with the blue Twin USB adapter and a USB hub](scph-1200_scph-10010_cechzc1u_cuh-zct2e.jpg)

| Controller | Model tested | How it connects | Label in the output |
|---|---|---|---|
| PlayStation 1 Analog Controller (DualShock) | SCPH-1200 | Twin USB adapter | `psx1` / `psx2` |
| PlayStation 2 DualShock 2 | SCPH-10010 | Twin USB adapter | `psx1` / `psx2` |
| PlayStation 3 DualShock 3 | CECHZC1U | USB cable | `ds3` |
| PlayStation 4 DualShock 4 | CUH-ZCT2E | USB cable | `ds4` |
| PlayStation 3 Blu-ray remote | CECHZR1E | Bluetooth | `bdremote` |

The PS1 and PS2 controllers have Sony's own plug, not USB. They go into a USB
adapter that Linux knows as **"Twin USB Joystick"** (USB ID `0810:0001`). It
has two controller sockets, so its pads show up as `psx1` (socket 1) and `psx2`
(socket 2). The adapter can't tell a PS1 pad from a PS2 pad, so neither can the
script, and it doesn't need to.

The PS3 and PS4 controllers plug straight into USB with their charging cable.
Linux has drivers for them built in.

The PS3 Blu-ray remote (not in the photo, it was on the sofa) is Bluetooth only
and needs a one-time setup: see
[The PS3 Blu-ray remote](#the-ps3-blu-ray-remote).

A DualSense (PS5) controller should also work and shows up as `ds5`, but
nobody has tried it yet.

## The idea in one picture

```
            firstKey                         secondKey
   ┌──────────────────────┐         ┌──────────────────────┐
   │  ✕ Cross   →  0      │         │  ○ Circle   →  0     │
   │  □ Square  →  1      │         │  △ Triangle →  1     │
   └──────────────────────┘         └──────────────────────┘
```

| Button you press | Item key | Value sent |
|---|---|---|
| ✕ Cross | `firstKey` | **0** |
| □ Square | `firstKey` | **1** |
| ○ Circle | `secondKey` | **0** |
| △ Triangle | `secondKey` | **1** |

House rules:

- **Only pressing counts.** Letting go of a button does nothing, so no need to
  hold your breath.
- **All other buttons are on holiday.** L1, L2, R1, R2, L3, R3, Start, Select,
  the PS button, the D-pad and the sticks are ignored.
- **Every controller drives the same two switches.** Square on the PS1 turns
  `firstKey` on, Cross on the PS4 turns it off again.
- **Pressing the same button twice sends the same value twice.** That's fine.
  Zabbix doesn't mind hearing it again.

---

## Before you start

Pack your bag:

1. At least one controller plugged in. Check that Linux sees it:

   ```
   ./psreader.py --list
   ```

   ```
   psx1   /dev/input/event15  PS1/PS2 pad via Twin USB Joystick adapter, port 1
   psx2   /dev/input/event16  PS1/PS2 pad via Twin USB Joystick adapter, port 2
   ds3    /dev/input/event21  DualShock 3 / Sixaxis
   ds4    /dev/input/event17  DualShock 4 (CUH-ZCT2x)
   ```

   The Twin adapter always shows both sockets, even when one is empty.

2. `zabbix_sender` installed. `zabbix_sender -V` should print a version.
3. In Zabbix, a host called **`psjoy`** with two items:

   | Setting | Item 1 | Item 2 |
   |---|---|---|
   | Name | First switch | Second switch |
   | Type | Zabbix trapper | Zabbix trapper |
   | Key | `firstKey` | `secondKey` |
   | Type of information | Numeric (unsigned) | Numeric (unsigned) |

4. Both scripts in the same folder: `psreader.py` and `psswitch.py`. They
   work as a team: the switch script borrows the controller reader from
   `psreader.py`.

---

## Running the simulation

Open a terminal in this folder and run:

```
./psswitch.py -s psjoy --first-key firstKey --second-key secondKey
```

What each part means:

| Part | Meaning |
|---|---|
| `./psswitch.py` | Run the script from this folder |
| `-s psjoy` | The Zabbix **host name** the items belong to |
| `--first-key firstKey` | The item that ✕ Cross and □ Square control |
| `--second-key secondKey` | The item that ○ Circle and △ Triangle control |

When it starts, it lists the controllers it found and says hello:

```
psx1   /dev/input/event15  PS1/PS2 pad via Twin USB Joystick adapter, port 1
psx2   /dev/input/event16  PS1/PS2 pad via Twin USB Joystick adapter, port 2
ds3    /dev/input/event21  DualShock 3 / Sixaxis
ds4    /dev/input/event17  DualShock 4 (CUH-ZCT2x)
Sending to 127.0.0.1:10051 as host 'psjoy': Cross/Square -> firstKey, Circle/Triangle -> secondKey. Ctrl+C to quit.
```

The `eventN` numbers may be different on your computer. Linux hands them out
like cloakroom tickets, so that's normal.

With no server given, the script sends to `127.0.0.1` (this computer) on port
`10051`. Zabbix living somewhere else? Add `-z <address>` and `-p <port>`, see
[All options](#all-options).

## Example session

Pass the switches around: ✕ on the PS1, □ on the PS2, ○ on the PS3, △ on the
PS4. Each press prints one line, starting with the controller it came from:

```
[psx2] Cross -> firstKey = 0
[psx1] Square -> firstKey = 1
[ds3] Circle -> secondKey = 0
[ds4] Triangle -> secondKey = 1
```

What Zabbix now holds:

| Step | You press | `firstKey` | `secondKey` |
|---|---|---|---|
| start | | (no data) | (no data) |
| 1 | ✕ Cross (PS1) | **0** | (no data) |
| 2 | □ Square (PS2) | **1** | (no data) |
| 3 | ○ Circle (PS3) | 1 | **0** |
| 4 | △ Triangle (PS4) | 1 | **1** |

See it with your own eyes in Zabbix under **Monitoring → Latest data**, filtered
by host `psjoy`.

Press **Ctrl+C** when you're done playing. Anything still on its way gets sent
before the script exits, so no presses get lost.

Want to flip real items, with keys like
`net.tcp.service[http,"{$NGINX.STUB_STATUS.HOST}","{$NGINX.STUB_STATUS.PORT}"]`
or `icmpping`? See [real-life-example.md](real-life-example.md).

---

## All options

Every option has a short and a long form, and they do exactly the same thing.
Pick whichever your fingers prefer. The Zabbix ones use the same letters and
names as `zabbix_sender`, so there's nothing new to learn.

| Short | Long | Default | Meaning |
|---|---|---|---|
| `-z` | `--zabbix-server` | `127.0.0.1` | Address (name or IP) of the Zabbix **server or proxy** |
| `-p` | `--port` | `10051` | Trapper port of that server or proxy |
| `-s` | `--host` | `psjoy` | Zabbix **host name** the items belong to |
| | `--first-key` | `firstKey` | Item that ✕ Cross (0) and □ Square (1) control |
| | `--second-key` | `secondKey` | Item that ○ Circle (0) and △ Triangle (1) control |
| `-c` | `--controller` | all | Only listen to this controller (`psx1`, `psx2`, `ds3`, `ds4`, `bdremote`, ...). Repeat for more |
| | `--sender` | `zabbix_sender` | Path to the `zabbix_sender` program |
| | `--dry-run` | off | Print what would be sent, send nothing |
| `-v` | `--verbose` | off | Also show Zabbix's reply for successful sends |
| `-h` | `--help` | | Show all options and exit |

Only want the PS4 and the PS1 in socket 2 to count? Leave the others plugged
in and pick the two you want:

```
./psswitch.py -s psjoy -c ds4 -c psx2
```

---

## The PS3 Blu-ray remote

The CECHZR1E is a TV-style remote with ✕ □ ○ △ on it, so it flips the same two
switches. It has no cable and no infrared, only Bluetooth.

Tested on Debian 13 with BlueZ 5.82 (BlueZ is Linux's Bluetooth software).

### Read this first: the security trade-off

The remote refused normal Bluetooth pairing in our test, and BlueZ only accepts
input from paired devices. To use the remote, you have to switch that rule off:

- It applies to **every** classic Bluetooth input device, not just this remote.
- Someone within radio range could pretend to be a device you trust and send
  key presses to your computer.
- The link to the remote isn't encrypted.

So turn it on to play and off when you're done. Not on a computer that matters.

### Setup

1. Allow unpaired input devices and restart Bluetooth. This briefly drops all
   Bluetooth devices, headphones included:

   ```
   sudo sed -i -E 's/^#?ClassicBondedOnly=true$/ClassicBondedOnly=false/' /etc/bluetooth/input.conf
   sudo systemctl restart bluetooth
   ```

2. Unplug any PS3 the remote belongs to. Run `bluetoothctl` and type `scan on`.
3. Hold **START + ENTER** on the remote for at least 5 seconds, until
   `BD Remote Control` appears with its address.
4. Use that address, and skip `pair`:

   ```
   trust XX:XX:XX:XX:XX:XX
   connect XX:XX:XX:XX:XX:XX
   scan off
   ```

5. Let go of START + ENTER and press any other button. Even if `connect`
   reported an error, the remote can connect by itself now. Check with
   `./psreader.py --list`:

   ```
   bdremote /dev/input/event15  PS3 Blu-ray remote (CECHZR1x)
   ```

Then run it, alone or with all the other controllers (leave out `-c`):

```
./psswitch.py -s psjoy -c bdremote
```

### When you're done

Turn the rule back on:

```
sudo sed -i 's/^ClassicBondedOnly=false$/ClassicBondedOnly=true/' /etc/bluetooth/input.conf
sudo systemctl restart bluetooth
```

The remote stops working until you repeat step 1. `trust` is remembered, so you
shouldn't need the other steps again: just press a button.

### Its little habits

- **It naps.** It disconnects to save power. The script waits and picks it up
  again when you press a button. That wake-up press may get lost, so press again
  if no line appears.
- **It can sleep through the start.** With `-c bdremote` the script waits for it.
  Without `-c`, at least one controller must be awake when the script starts.
- **It's monogamous.** While a script runs, the desktop doesn't see the remote's
  buttons, and neither does a second copy of the script.

---

## Good to know: the ANALOG light on PS1/PS2 pads

The PS1 and PS2 DualShock pads have an **ANALOG** button with a red light.
The Twin adapter changes how it reports the D-pad depending on that light. Off:
the D-pad comes through on the same channel a stick would use. On: the D-pad
gets its own channel and the left stick takes over the old one.

`psreader.py` works out which mode each pad is in, so the D-pad works either
way and wiggling a stick never counts as a D-pad press. For `psswitch.py` it
doesn't matter at all: the four face buttons work the same with the light on
or off.

---

## When something goes wrong

Don't panic. A failed send always names the item key, so you know exactly who
to blame.

**The item doesn't exist** (typo in the key, wrong host, or the item isn't a
trapper):

```
FAILED host=psjoy key=firstKey value=0 (zabbix_sender exit 2): Response from "127.0.0.1:10051": "processed: 0; failed: 1; total: 1; ..."
```

The server heard you, it just doesn't know that item. Check that:

- the host is exactly `psjoy`
- the key is exactly `firstKey` (capital K)
- the item type is **Zabbix trapper**

Just created the item? Give the server a minute to notice it.

**The server can't be reached** (wrong address or port, or the server is
asleep):

```
FAILED host=psjoy key=firstKey value=0 (zabbix_sender exit 1): Sending failed. Use option -vv for more detailed output.
```

Your presses are knocking on the wrong door. Check the `-z` /
`--zabbix-server` address and the `-p` / `--port` number. The `Sending to …`
line the script prints at start shows what it's using. A firewall must also let
TCP traffic through to that port (`10051` by default).

**Other messages:**

| Message | What to do |
|---|---|
| `No PlayStation controller found.` | Plug one in and check `lsusb`. For the Blu-ray remote, press a button to wake it or use `-c bdremote` |
| `Controller(s) not found: ds3 (found: psx1, psx2, ds4).` | A `-c` name isn't connected. Run `./psreader.py --list` |
| `Permission denied on /dev/input/eventN` | See "Permission denied?" in `how-it-works.md` |
| `zabbix_sender not found` | Install the Zabbix sender package |
| `bdremote: disconnected, press a button on it to wake it.` | Do what it says. The script keeps running |
| `bdremote: no exclusive use (...)` | Another copy of `psreader.py` or `psswitch.py` has the remote. Stop it |
| `psx1: device disconnected.` | See below |

**`psx1: device disconnected.` right after plugging in a pad?** That's the
Twin adapter being dramatic. Plugging a PS1/PS2 pad into one of its sockets
makes the whole adapter disconnect from USB for a moment, and the script stops.
Just start it again. Same thing if someone tripped over a cable.

**One PS1/PS2 pad does nothing, in any socket?** Try another pad in the same
socket. If that one works, the first pad is worn out. It happens to the best
of them after 25 years.

**Nothing happens when you press a button?** Make sure it's one of the four
face buttons (✕ □ ○ △). Every other button is ignored on purpose, no matter
how hard you press it.

---

## All the files

| File | What it does |
|---|---|
| `psswitch.py` | **The star:** four face buttons on any controller → two Zabbix switches |
| `psreader.py` | Reads all PS1/PS2/PS3/PS4 controllers and the PS3 Blu-ray remote at once and prints every button. Used by `psswitch.py` |
| `how-it-works.md` | How Linux turns a 1994 controller into readable events, step by step |
| `real-life-example.md` | Flipping real Zabbix items, including keys with macros |
