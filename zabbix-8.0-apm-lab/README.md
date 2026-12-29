# Zabbix lab on your Windows PC

Run a complete Zabbix 8.0 monitoring server on Windows, inside WSL2. No virtual machine to build, no second PC, and
no Linux experience needed. Everything can be switched off, or removed without a trace.

At the end you open `https://localhost/` in your Windows browser and log in to your own Zabbix. It already watches
itself: every web request, and slow database queries, show up in its *APM* menu.

## What the words mean

| Word | In Windows terms |
|---|---|
| **WSL2** | A Windows feature that runs a real Linux in a small, hidden virtual machine |
| **Ubuntu** | The Linux you install into it. You use it through a terminal window, like PowerShell |
| **Docker** | Runs programs in *containers*: packaged apps with everything they need, isolated from the rest |
| **Docker Compose** | Starts all containers of the lab together, from one text file |
| **Zabbix** | The monitoring system you are about to run |

## What you need

* Windows 11, or Windows 10 version 2004 (build 19041) or newer. Run `winver` to check
* 16 GB of RAM. WSL2 takes up to half of it while the lab runs
* About 15 GB of free disk space, and an internet connection
* Administrator rights on the PC

## The steps

Do them in this order. Each page is short.

| Step | Result |
|---|---|
| [1. Install Ubuntu](1-install-ubuntu.md) | A Linux terminal on your PC |
| [2. Install Docker](2-install-docker.md) | Containers can run |
| [3. Prepare the lab](3-prepare-the-lab.md) | Files, passwords and a certificate are in place |
| [4. Create the databases](4-create-the-databases.md) | Zabbix has a place to store its data |
| [5. Start Zabbix](5-start-zabbix.md) | You log in and look around |
| [6. Daily use](6-daily-use.md) | Switch it on and off, update it, remove it |

New to Linux? Skim [Linux for Windows users](linux-for-windows-users.md) first. Stuck? See
[Troubleshooting](troubleshooting.md).

## How to copy the commands

The text above each command says where it belongs: **PowerShell** (Windows) or **Ubuntu** (Linux).

1. Copy **one whole block**, paste it with `Ctrl+V` or a right-click, and press `Enter`. If the terminal warns about
   several lines, choose *Paste anyway*.
2. Wait for the last line:
   * `OK: …` means it worked. Continue.
   * `FAILED: …` means it stopped at the error shown above that line. Nothing after the error was run. Fix the cause and
     paste the same block again: that is safe.
3. Blocks without an `OK` line only show something, or are a single command.

## Later, if you like

| Page | For |
|---|---|
| [How it works](extras/how-it-works.md) | The containers, ports and data flow |
| [Exploring APM](extras/apm.md) | What traces, metrics and logs can tell you, with a ready-made example |
| [Tuning](extras/tuning.md) | What the database settings do, and how to change them |
| [Your own certificate](extras/own-certificate.md) | Get rid of the browser warning |
| [Open it to your home network](extras/home-network.md) | Use the lab from a phone or another PC |
| [Install without internet](extras/offline-install.md) | Carry everything on a USB stick |
