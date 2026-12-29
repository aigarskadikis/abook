# WSL2 Image Manager

A Windows 10 / 11 desktop tool (PowerShell 7) that **downloads official Linux images**, keeps them **offline**, and turns
them into **ready-to-use WSL2 machines** ("projects") with one click.

Supported: **AlmaLinux, Rocky Linux, Ubuntu, Fedora, Debian**.

> **Phase 1 of 3: the surface.** This page shows *what* the tool does in about two minutes of reading.
> [Phase 2](docs/phase-2-how-it-works.md) explains *how* each feature works.
> [Phase 3](docs/phase-3-internals.md) covers the code internals for maintainers.

---

## The idea in one picture

```mermaid
flowchart LR
    NET["Official vendor sites<br/>(AlmaLinux, Rocky, Ubuntu,<br/>Fedora, Debian)"]
    OFF["Offline images<br/>%USERPROFILE%\WSL-Images"]
    WSL["Running WSL2 projects<br/>C:\wsl\#lt;name#gt;"]

    NET -- "1 - Scan + Download<br/>(checksum verified)" --> OFF
    OFF -- "2 - Create OS<br/>(you name the project)" --> WSL
    WSL -- "3 - Open shell /<br/>Unregister" --> WSL
```

Three steps, three tabs:

| Tab | What you do there |
|---|---|
| **Online registry** | The list of images loads automatically (first start: it scans by itself). Pick a version button, then **click a URL** to download that image. |
| **Offline images** | Pick a downloaded image, click **Create OS...**, type a project name, and a terminal opens in the new Linux system. |
| **WSL distributions** | See every WSL system on the PC, when it was last used and how much disk it takes. Open a shell or unregister (delete) it. |

## Starting it

- Double-click the **WSL2 Image Manager** shortcut on the desktop.
- No shortcut? Run **`create-shortcut.cmd`** in this folder. It creates or repairs the shortcut.
- Or from a terminal: `pwsh -File .\wsl.ps1`

You need:

- **Windows 11**, or **Windows 10 21H2 (build 19044) or newer**, with current updates.
- **PowerShell 7.4 or newer**: `winget install Microsoft.PowerShell`, or the MSI from
  [its releases page](https://github.com/PowerShell/PowerShell/releases). The Windows PowerShell 5.1 that comes with
  Windows cannot run this tool.
- **The Microsoft Store version of WSL.** Windows 10 may still have the older built-in one: run `wsl --update` as
  administrator. `wsl --version` must print version numbers. The tool checks this and tells you if something is missing.
- *Optional:* **Windows Terminal**. Without it, shells open in the classic console window.

## Where things are kept

| What | Where |
|---|---|
| Downloaded images | `%USERPROFILE%\WSL-Images\<Distro>\` |
| Created projects | `C:\wsl\<project>-<yyyyMMddHH>\` (changeable on the Offline images tab) |
| Your settings | `%APPDATA%\WSL2ImageManager\settings.json` |
| Compiled helper (speeds up start, rebuilt automatically) | `%LOCALAPPDATA%\WSL2ImageManager\WslGuiHelpers-<hash>.dll` |
| Last scan results (loaded at startup) | `%APPDATA%\WSL2ImageManager\registry-cache.json` |

## Three promises

1. **Nothing hidden.** Every download URL is shown exactly as it will be fetched, and every web request is written to the log at the bottom of the window.
2. **Verified files.** Downloads are checked against the vendor's published SHA256 checksum before they are kept.
3. **You choose the name.** The project name becomes the Linux hostname. It is checked letter by letter while you type and is never changed behind your back.

## Files in this folder

| File | Purpose |
|---|---|
| `wsl.ps1` | The whole application. |
| `create-shortcut.cmd` | Creates or repairs the desktop shortcut. |
| `README.md` | This page (Phase 1). |
| `docs/` | Phase 2 and Phase 3 documentation. |

**Next:** [Phase 2: How it works](docs/phase-2-how-it-works.md)
