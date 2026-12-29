# 1. Install Ubuntu

[Start](README.md) · next: [2. Install Docker](2-install-docker.md)

## Install

Open **PowerShell as Administrator** (right-click *Start* → *Terminal (Admin)* or *PowerShell (Admin)*):

```powershell
wsl --install -d Ubuntu-26.04
```

Restart Windows if it asks you to. Then open **Ubuntu 26.04** from the Start menu.

If Windows says that virtualization is not enabled, turn it on in the BIOS/UEFI of the PC. It is called *Intel VT-x*,
*AMD-V* or *SVM*.

## First start

Ubuntu asks for a new user name and password. They belong to Linux only and have nothing to do with your Windows account.

* The user name must be lower case, without spaces
* **While you type the password, nothing appears on the screen.** That is normal in Linux
* Remember the password. You need it for commands that start with `sudo`, the Linux version of *Run as administrator*.
  You can [switch that off](#optional-sudo-without-a-password) below

You now see a line that ends with `$`. That is the prompt, like `PS C:\>` in PowerShell.

## Check

In **PowerShell**, the line of Ubuntu must show `2` under *VERSION*:

```powershell
wsl --list --verbose
```

In **Ubuntu**. Docker needs *systemd*, the Linux counterpart of Windows Services:

```bash
[ "$(cat /proc/1/comm)" = systemd ] &&
echo "OK: systemd is running" ||
echo "FAILED: systemd is not running, see Troubleshooting" >&2
```

## Optional: `sudo` without a password

If you created your own user at the first start (for example `user`), Linux asks for its password again and again. On a lab
PC it is convenient to switch that off. This block adds a rule for the user you are logged in as. It asks for the password
one last time, and checks the rule before it is installed, because a broken one would lock you out of `sudo`:

```bash
RULE=$(mktemp) &&
echo "$(id --user --name) ALL=(ALL:ALL) NOPASSWD: ALL" > "$RULE" &&
sudo visudo -c -f "$RULE" &&
sudo cp "$RULE" /etc/sudoers.d/90-lab-nopasswd &&
sudo chown root:root /etc/sudoers.d/90-lab-nopasswd &&
sudo chmod 0440 /etc/sudoers.d/90-lab-nopasswd &&
rm "$RULE" &&
sudo -k && sudo -n true &&
echo "OK: sudo no longer asks for a password" ||
echo "FAILED: stopped at the error above" >&2
```

From now on, every program you start can become administrator of this Linux without asking. That is fine for a lab, but don't
do it on a server. To undo it:

```bash
sudo rm /etc/sudoers.d/90-lab-nopasswd
```

## Three things to know

* **Keep an Ubuntu window open while you use the lab.** You may minimize it. When the last one is closed, Windows can
  shut Linux down, and the lab with it.
* Your Linux files are visible in File Explorer, under *Linux* in the left pane.
* Linux sees your `C:` drive as `/mnt/c`. It is fine for copying files, but too slow for databases. That is why this
  guide copies everything into Linux first.

Next: [2. Install Docker](2-install-docker.md)
