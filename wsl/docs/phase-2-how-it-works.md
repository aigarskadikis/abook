# Phase 2: How it works

> **Phase 2 of 3.** You know *what* the tool does ([Phase 1](../README.md)). This page explains *how* each feature
> works and why it behaves the way it does. Code-level details are in [Phase 3](phase-3-internals.md).

---

## 1. Where the images come from

Each vendor publishes its WSL images differently, so the tool uses the most official source available for each.

```mermaid
flowchart TB
    subgraph IDX["Index sources (vendor publishes a list)"]
        ALMA["AlmaLinux<br/>api.github.com/repos/AlmaLinux/wsl-images/releases"]
        FED["Fedora<br/>fedoraproject.org/releases.json"]
        DEB["Debian<br/>Microsoft WSL catalog (DistributionInfo.json)"]
    end
    subgraph DIR["Directory sources (plain web folders)"]
        ROCKY["Rocky Linux<br/>dl.rockylinux.org/pub/rocky/#lt;ver#gt;/images/#lt;arch#gt;/"]
        UBA["Ubuntu amd64<br/>releases.ubuntu.com/#lt;ver#gt;/"]
        UBR["Ubuntu arm64<br/>cdimages.ubuntu.com/releases/#lt;ver#gt;/release/"]
    end
    IDX --> LIST["One combined list<br/>on the Online registry tab"]
    DIR --> LIST
```

| Distro | Image list from | File downloaded from | SHA256 checksum from |
|---|---|---|---|
| AlmaLinux | GitHub API (release list) | `github.com`, redirected to GitHub's download servers | GitHub release metadata |
| Rocky Linux | folder listing | `dl.rockylinux.org` | `<file>.CHECKSUM` next to the image |
| Ubuntu | folder listing | `releases.ubuntu.com` / `cdimages.ubuntu.com` | `SHA256SUMS` in the same folder |
| Fedora | `releases.json` | `download.fedoraproject.org`, redirected to a mirror | `releases.json` (not the mirror) |
| Debian | Microsoft's WSL catalog | `salsa.debian.org` (Debian's build server) | Microsoft's WSL catalog |

Things worth knowing:

- **Pre-releases are skipped**: Ubuntu alpha/beta/RC files, Fedora Beta builds, and Rocky's `.latest.` aliases.
- **Fedora mirrors.** Fedora's own server blocks scripts with an anti-bot page, so the list comes from Fedora's
  official `releases.json`. Downloads go through Fedora's mirror network. Because the checksum comes from Fedora
  and not from the mirror, a bad mirror would fail verification.
- **Debian involves two parties.** Debian only publishes its image as a build output with a changing address.
  Microsoft's catalog (the same one `wsl --install` uses) records the current address and checksum. The list shows
  Version **stable**; the real release (currently Debian 13) is only visible after import.
- **Old AlmaLinux images** (before mid-2025) have no checksum. GitHub only started recording one then. They are
  marked *"none published - file will not be verified"*.

## 2. The Online registry tab

1. **Scan** reads all sources in one background job. Hovering over the button lists every registry URL it reads and
   explains what will happen. If one vendor is
   unreachable, the others still finish, the error appears in the log, and that vendor's previously known URLs are kept.
   The results are saved to the **cache file** shown on screen (`%APPDATA%\WSL2ImageManager\registry-cache.json`) and
   **loaded automatically at the next start**, so a scan is only needed about once a month. The toolbar shows when the
   data was scanned, in orange once it is older than 30 days. **On the very first start (no cache file) the scan starts
   by itself.**
2. The list shows, for every image:
   - **Download URL**: the exact address that will be requested, styled as a link.
   - **Checksum source**: where the SHA256 comes from.
   - **Distro, Version, Build, Arch**, and **Size**.
   - **CPU fit** (see section 4).
   - **Offline**: whether you already have the file.
3. **Version buttons** (`26.10`, `26.04`, ... `10.3`, `9.9`, `8.10`, each with its number of images) show only that
   release. AlmaLinux and Rocky share a button when both publish the same version (e.g. `9.9`). **Other** collects
   images whose name has no `major.minor` version (Fedora, Debian, AlmaLinux Kitten); **All** or a second click on the
   active button shows everything.
4. **A single click on a URL** downloads that image: to `<file>.part` first, then the SHA256 is verified and the file
   renamed. Clicks on other columns only select the row. Already-downloaded files (green rows) are skipped; for a build
   that will not run on this PC (grey rows) you are asked first. **Cancel** stops cleanly and deletes the partial file.
   One job runs at a time.
5. Right-click (or **Ctrl+C**) copies URLs. Click any column header to sort; click again to reverse.

The log shows every request: `GET` for listings and downloads, `HEAD` for size checks (no download), and
`redirected by server to: ...` whenever a server forwards the request elsewhere.

## 3. Creating a project (Offline images tab)

```mermaid
sequenceDiagram
    actor You
    participant GUI as WSL2 Image Manager
    participant WSL as wsl.exe
    participant Linux as New distro

    You->>GUI: Select image, click "Create OS..."
    GUI->>You: Name dialog (rules checked on every keystroke)
    You->>GUI: "web-shop"
    GUI->>WSL: wsl --import web-shop-2026120114 C:\wsl\... (image streamed, 0-100%)
    WSL-->>GUI: imported
    GUI->>Linux: add "hostname = web-shop" to /etc/wsl.conf
    GUI->>WSL: restart distro, read hostname back
    GUI->>You: Terminal window opens inside the new distro
```

### Naming rules

The name you type is used **exactly as typed** for three things:

| Used as | Example |
|---|---|
| Linux hostname | `web-shop` |
| WSL distribution name | `web-shop-2026120114` (date and hour appended, `yyyyMMddHH`) |
| Folder | `C:\wsl\web-shop-2026120114` |

Because it becomes a hostname, it must follow the hostname rules (RFC 1123):

- 1 to 63 characters long
- only lowercase letters `a-z`, digits `0-9` and the hyphen `-`
- must not start or end with a hyphen
- the distribution and its folder must not already exist

The dialog shows each rule with a green ✓ or red ✗ as you type, names the first bad character
(e.g. *"Character 'M' at position 1: uppercase is not allowed"*), and keeps **Create** disabled until all rules pass.

### What happens during creation

- **Import with real progress.** `wsl --import` prints no percentage when run by another program. So the tool feeds
  the image to WSL itself and counts the bytes; the progress bar is the share WSL has consumed.
- **Hostname.** Every supported image already ships `/etc/wsl.conf` with `[boot] systemd=true`. The tool *adds*
  `[network] hostname = <name>` without removing anything, writes `/etc/hostname`, restarts the distro once and
  checks the result.
- **Terminal.** A new Windows Terminal window opens inside the distro (a classic console window if Windows Terminal
  is not installed, as is common on Windows 10).

> **Note:** imported distros log in as **root**. WSL's first-start user setup only runs for `wsl --install`, not for
> `wsl --import`. Create a normal user yourself if you need one.

### Projects folder

The Offline images tab has a **Projects folder** row: **Change...**, **Reset to C:\wsl**, **Open**. The choice is
saved in `%APPDATA%\WSL2ImageManager\settings.json`. The folder must be on a fixed NTFS drive and must not be
compressed or encrypted, because WSL2 virtual disks cannot live anywhere else. Existing distributions stay where they are.

## 4. CPU fit: which build is right for this PC

Some newer Linux builds use newer processor instructions. The tool reads the CPU's capabilities and labels each image:

| Label | Meaning | Shown as |
|---|---|---|
| **Recommended** | the most optimised build this CPU can run | **bold** |
| Compatible | runs fine, but a better build exists | normal |
| Needs x86-64-vN | this CPU is too old for it | grey |
| Other CPU architecture | ARM image on an Intel/AMD PC, or the other way round | grey |

The rules: AlmaLinux and Rocky **10** need **x86-64-v3** (roughly 2013+ CPUs with AVX2). Version **9** needs **v2**.
AlmaLinux's `x86_64_v2` builds exist for older CPUs. Ubuntu, Fedora and Debian run on any 64-bit x86 CPU.

## 5. The WSL distributions tab

| Column | Where the value comes from |
|---|---|
| Name, State, Version | `wsl --list --verbose` |
| Location | Windows registry (where WSL records each distro) |
| Last used | last change time of the distro's virtual disk (`ext4.vhdx`); WSL writes to it whenever the distro runs |
| Disk used | space the virtual disk really occupies on the Windows drive; the toolbar shows the total |

- **Unregister** asks for confirmation, runs `wsl --unregister <name>`, which permanently deletes the distro's data,
  then removes its folder if it is empty.
- **Open shell** (or double-click) opens a terminal inside the distro.

> A virtual disk grows but never shrinks on its own. Deleting files inside Linux does not give space back to
> Windows. Unregistering does.

## 6. Small things that matter

- **Window**: opens maximized and draws sharply on scaled displays (125%, 150%...).
- **Long operations** (scan, download, import, unregister) run in the background, so the window stays responsive.
  Only one runs at a time; the status bar shows progress.
- **The log** at the bottom is the full record of what the tool did, including every web request.
- **`create-shortcut.cmd`** checks for the desktop shortcut and creates or repairs it. It finds the Desktop even
  when it is redirected to OneDrive.

**Next:** [Phase 3: Internals](phase-3-internals.md)
