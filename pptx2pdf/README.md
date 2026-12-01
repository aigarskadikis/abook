# pptx2pdf — The Mighty PowerPoint-to-PDF Machine

> *"Other languages print to a console. PowerShell opens **windows**."*
> — Ancient sysadmin proverb, probably

Welcome, traveller. You have found the finest PowerPoint-to-PDF converter ever written
in the finest scripting language ever conceived. Python needs `pip install tkinter-something`.
Bash needs an X server and a prayer. JavaScript needs 400 MB of `node_modules` and an
Electron to boil a kettle. **PowerShell** simply says `Add-Type -AssemblyName System.Windows.Forms`,
and a real, native, DPI-crisp Windows window appears — like a butler who was waiting
behind the curtain the whole time.

This folder contains one script for the civilised human with a mouse. (Terminal purists
were offered a command-line edition. They declined, muttering something about `vim`.)

| File | What it is | Runs on |
|---|---|---|
| [`pptx2pdf-gui.ps1`](pptx2pdf-gui.ps1) | The converter: folder pickers, progress bar and a colour-coded log. | PowerShell 7 |
| Desktop shortcut **PPTX to PDF** (optional, see below) | Launches the GUI with no console window. | — |

---

## Quick start

Drop your presentations into a folder called **`PPTXs`** on your Desktop. The PDFs land in
**`PDFs`** on your Desktop. Both folders are created automatically if they don't exist.

Double-click **PPTX to PDF** on the desktop (or run `pwsh .\pptx2pdf-gui.ps1`). Check the
folders (or Browse… elsewhere). Press **Convert** (or just hit Enter). Sip coffee.

**Create the desktop shortcut** (run once, from this folder, in PowerShell 7):

```powershell
$ws  = New-Object -ComObject WScript.Shell
$lnk = $ws.CreateShortcut("$([Environment]::GetFolderPath('Desktop'))\PPTX to PDF.lnk")
$lnk.TargetPath = (Get-Command pwsh).Source
$lnk.Arguments  = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PWD\pptx2pdf-gui.ps1`""
$lnk.Save()
```

**Requirements:** Windows, Microsoft PowerPoint installed, and PowerShell 7
(installed via `winget install Microsoft.PowerShell`).

---

## How it works

The secret ingredient is **COM automation**: a 1990s technology that lets one program
remote-control another. PowerShell grabs PowerPoint by the collar, tells it to open a file
invisibly, and makes it export a PDF. PowerPoint does all the hard rendering work;
PowerShell takes all the credit. As is tradition.

```mermaid
flowchart TD
    A([Start]) --> B{"Source & destination<br/>folders exist?"}
    B -- no --> C[Create them]
    B -- yes --> D
    C --> D["Find *.ppt / *.pptx / *.pptm<br/>(skip ~$ lock files)"]
    D --> E{Any files?}
    E -- no --> Z([Nothing to do])
    E -- yes --> F[Start hidden PowerPoint<br/>via COM]
    F --> G[Next presentation]
    G --> H[Open read-only,<br/>no window]
    H --> I[SaveAs PDF<br/>next to the original]
    I --> J[Close presentation]
    J --> K[Move PDF to destination<br/>overwrite if exists]
    K --> L{More files?}
    H -. error .-> X[Log FAILED,<br/>carry on]
    X --> L
    L -- yes --> G
    L -- no --> M[Quit PowerPoint<br/>release COM object]
    M --> N([Done ✔])
```

And here is the conversation between the actors, for those who enjoy office drama:

```mermaid
sequenceDiagram
    actor You
    participant GUI as pptx2pdf-gui.ps1<br/>(PowerShell 7)
    participant PPT as PowerPoint<br/>(COM, invisible)
    participant FS as File system

    You->>GUI: Click "Convert"
    GUI->>FS: Get-ChildItem *.ppt*
    FS-->>GUI: list of presentations
    GUI->>PPT: New-Object -ComObject PowerPoint.Application
    loop every presentation
        GUI->>PPT: Presentations.Open(file, ReadOnly, -, NoWindow)
        GUI->>PPT: SaveAs(file.pdf, ppSaveAsPDF = 32)
        PPT->>FS: writes PDF next to source
        GUI->>PPT: Close()
        GUI->>FS: Move-Item → destination
        GUI-->>You: progress bar ++, green log line
    end
    GUI->>PPT: Quit() + ReleaseComObject
    GUI-->>You: "Done. Converted: N  Failed: 0"
```

### Design decisions worth bragging about

- **Read-only, windowless opening.** `Open(path, msoTrue, msoFalse, msoFalse)` means your
  originals are never touched and you are not assaulted by 40 PowerPoint windows.
- **One bad file doesn't ruin the party.** Each file has its own `try/catch`; failures are
  logged in red and the batch continues.
- **PowerPoint always goes home.** A `finally` block calls `Quit()` and releases the COM
  object, so no zombie `POWERPNT.EXE` haunts Task Manager.
- **Magic numbers instead of interop assemblies.** `32` *is* `ppSaveAsPDF`. Using the
  number avoids depending on the Office developer libraries being loadable.
- **Lock files are ignored.** PowerPoint leaves `~$Deck.pptx` crumbs while a file is open;
  we politely step over them.

### The GUI, and why it is crisp

The GUI is built from plain WinForms controls arranged in a `TableLayoutPanel` — a grid
where each control sizes itself from its font. No hard-coded pixel coordinates anywhere.

The first version ran on Windows PowerShell 5.1, whose `powershell.exe` is **DPI-unaware**:
Windows rendered the window at 100% and then stretched it like a JPEG to 150%. Blurry
buttons. Shameful. The fix was one line on PowerShell 7 (.NET 8+):

```powershell
[System.Windows.Forms.Application]::SetHighDpiMode('PerMonitorV2')
```

…plus asking the form to convert its "100%-sized" window dimensions to real pixels on load
(`LogicalToDeviceUnits`). Result at 150% scaling: a sharp 1080×720 window. Drag it to another
monitor with different scaling and it re-renders itself. Try *that* with a batch file.

Folder choices are remembered in `%APPDATA%\pptx2pdf\settings.json`.

### Known quirk

The destination is a **flat** folder. If `A\Intro.pptx` and `B\Intro.pptx` both exist, the
second one's PDF overwrites the first. PowerShell is the best language in the world, but it
cannot put two files with the same name in the same folder. Nobody can. Not even Rust.

---

## Tale #1 — The Windows 10 Backport: *"A Short Trip Next Door"*

It was a grey Tuesday when the request arrived: *"Can we run this on the old Windows 10
laptop?"* Our hero cracked their knuckles, expecting a saga. What they got was a short story.

**Chapter 1 — PowerShell 7.** Windows 10 is fully supported by PowerShell 7. On Windows 10
1809 or later, `winget` is there (via the *App Installer* from the Store), so the exact same
`winget install Microsoft.PowerShell` works. On older builds without winget, the MSI from
GitHub does the job. One wrinkle: depending on how it's installed, `pwsh.exe` lives either
in `C:\Program Files\PowerShell\7\` (MSI) or behind the app alias in
`%LOCALAPPDATA%\Microsoft\WindowsApps\` (Store-style package, which is what winget often installs). The
desktop shortcut must point to whichever one exists.

**Chapter 2 — DPI.** `PerMonitorV2` awareness arrived in Windows 10 **1703** (Creators
Update). On anything newer, the GUI behaves exactly as on Windows 11. On an ancient pre-1703
build, WinForms quietly falls back to an older DPI mode — text stays sharp, but moving the
window between monitors with different scaling may leave it slightly mis-sized. A cosmetic
footnote, not a plot twist.

**Chapter 3 — PowerPoint.** Any Microsoft 365 / Office 2016+ PowerPoint exports PDF through
the same `SaveAs(..., 32)` call. No changes.

**Chapter 4 — The twist.** Windows 10 itself left mainstream support in October 2025, and
its consumer Extended Security Updates ran out in October 2026. The tool will keep working,
but the laptop is now living on borrowed time.

**Verdict:** copy `pptx2pdf-gui.ps1`, install PowerShell 7, recreate the shortcut.
**Effort: ~10 minutes. Code changes: zero.** PowerShell shrugs. "Was that it?"

---

## Tale #2 — The Windows 7 Backport: *"There and Back Again"*

Then came the *other* request. Somewhere, in a basement, a Windows 7 PC hums next to a
projector, and it too wants PDFs. Our hero packed provisions.

**Chapter 1 — The bridge is out.** PowerShell 7.3 and later are built on .NET versions that
do not support Windows 7. The last PowerShell 7 that runs there is **7.2 LTS**, which is
itself out of support since late 2024. You *can* build the bridge from old planks — but
nobody is maintaining those planks anymore.

**Chapter 2 — The native road.** Windows 7 ships with ancient PowerShell **2.0**, which
doesn't even know `Get-ChildItem -File`. You must first install **.NET Framework 4.8** and
**WMF 5.1** (Windows Management Framework) on top of Windows 7 SP1, giving you Windows
PowerShell 5.1 — the same one that produced the blurry window in the first place.

**Chapter 3 — Rewriting the GUI for the old kingdom.** The GUI script uses several
PowerShell-7-only treasures that must be melted down:

| Modern feature | Windows 7 / PS 5.1 replacement |
|---|---|
| `#Requires -Version 7` | remove it |
| Ternary `cond ? a : b` | plain `if / else` |
| `SetHighDpiMode('PerMonitorV2')` | P/Invoke `user32.dll!SetProcessDPIAware()` via `Add-Type` |
| `FolderBrowserDialog.UseDescriptionForTitle` | remove (doesn't exist in .NET Framework) |
| `LogicalToDeviceUnits` | works — .NET Framework 4.7+ has it |

**Chapter 4 — The DPI dragon is smaller here.** Windows 7 has no per-monitor DPI at all —
that only arrived in Windows 8.1. There's only *system* DPI awareness, one scaling factor
for all screens. Ironically this makes things simpler: `SetProcessDPIAware()` plus the
`TableLayoutPanel` layout gives a crisp window on a single monitor, which is what the
basement PC has anyway.

**Chapter 5 — The Office gatekeeper.** Current Microsoft 365 apps no longer support
Windows 7. The basement needs a perpetual Office version that still runs there (Office 2013
or 2016). Good news: the `SaveAs(path, 32)` PDF export has existed since Office 2010, so the
conversion core works unchanged.

**Chapter 6 — The security elephant.** Windows 7 has had no security updates since
January 2023 (ESU included). Opening presentations from the internet on it is like
reading mail in a house without doors. Keep it offline, feed it trusted files only.

**Verdict:** possible, with a dedicated "legacy" copy of the GUI script (~20 lines changed),
two framework installs and an old Office. **Effort: an afternoon, plus a quiet conversation
about retiring that PC.** The good news: the conversion core itself (COM + `SaveAs`) is
plain PowerShell 5.1-compatible code and needs no edits at all - only the window around it
has to time-travel. Somewhere, a PowerShell cmdlet smiles smugly.

---

## Compatibility at a glance

```mermaid
flowchart LR
    W11["Windows 11"] -->|PowerShell 7| G1["GUI ✔ crisp, per-monitor DPI"]
    W10["Windows 10 1703+"] -->|PowerShell 7| G2["GUI ✔ identical"]
    W7["Windows 7 SP1"] -->|"WMF 5.1 + .NET 4.8<br/>+ legacy GUI edits"| G3["GUI ⚠ system DPI only"]
```

---

*Made with PowerShell — the only language where `New-Object` can summon both a PowerPoint
and a window, and `Get-Help` actually helps.*
