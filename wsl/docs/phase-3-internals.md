# Phase 3: Internals

> **Phase 3 of 3.** For maintainers and anyone extending the tool. It assumes you know the features
> ([Phase 1](../README.md)) and the workflows ([Phase 2](phase-2-how-it-works.md)). Function and variable names
> refer to `wsl.ps1`.

---

## 1. Shape of the code

Everything lives in one PowerShell 7 script, `wsl.ps1` (about 1,190 lines), plus `create-shortcut.cmd`. The script is
organised into `#region` blocks, top to bottom:

| Region / block | Responsibility |
|---|---|
| Header + `param()` | Comment-based help; `-ImageRoot`, `-InstallRoot` |
| Startup | `#Requires -Version 7.4`, settings load, WinForms, DPI mode, splash, cached C# helper DLL, `WSL_UTF8` |
| Shared state | `$Shared` (synchronized hashtable), `$LogQueue` (concurrent queue), `$script:Task`, `$script:OnlineItems`, `$script:ActionButtons` |
| Background scripts | `$DirectorySources` table, `$ScanAlmaScript`, `$ScanFedoraScript`, `$ScanDebianScript`, `$ScanDirectoryScript`, `$ScanAllScript`, `$DownloadScript`, `$ImportScript`, `$UnregisterScript` |
| Helpers | formatting, logging, `Test-ProjectName`, `Get-WslProblem`, `Get-WslDistributions`, `Open-DistroTerminal`, `Get-OfflineImages`, `ConvertFrom-ImageFileName`, `Get-NaturalSortKey` |
| CPU compatibility | `Get-CpuLevel`, `Get-ImageRequirement`, `Add-CpuFit`, `Set-FitStyle` |
| Background task runner | `Start-Background`, `Complete-Background`, `Set-Busy` |
| List refreshers | `Update-OnlineList`, `Update-OfflineList`, `Update-WslList`, `Complete-ListUpdate`, `Format-LastUsed` |
| Project-name dialog | `Show-ProjectDialog` |
| UI construction | control factories, the form, three tabs, the timer, `Shown` / `FormClosing` handlers |

```mermaid
flowchart TB
    subgraph UI["UI thread (STA)"]
        FORM["WinForms form<br/>3 tabs + log + status strip"]
        TIMER["Timer, every 200 ms"]
        RUNNER["Start-Background /<br/>Complete-Background"]
        LISTS["Update-*List<br/>Add-CpuFit, sorter"]
    end
    subgraph BG["Background runspace (one at a time)"]
        SCAN["$ScanAllScript"]
        DL["$DownloadScript"]
        IMP["$ImportScript"]
        UNREG["$UnregisterScript"]
    end
    SHARED[("$Shared<br/>Percent / Status / Cancel")]
    QUEUE[("$LogQueue<br/>ConcurrentQueue")]

    FORM -->|button click| RUNNER
    RUNNER -->|"BeginInvoke()"| BG
    BG -->|write| SHARED
    BG -->|Enqueue| QUEUE
    TIMER -->|read| SHARED
    TIMER -->|TryDequeue| QUEUE
    TIMER -->|"IsCompleted -> EndInvoke"| RUNNER
    RUNNER -->|OnComplete callback| LISTS
    LISTS --> FORM
    BG -->|"HTTP / wsl.exe"| EXT["Vendor sites,<br/>wsl.exe, file system"]
```

## 2. Startup sequence

```mermaid
sequenceDiagram
    participant User
    participant S as wsl.ps1
    participant OS as Windows

    User->>S: pwsh -File wsl.ps1 (shortcut adds -WindowStyle Hidden)
    S->>S: #Requires -Version 7.4 (refuses older PowerShell)
    S->>S: read %APPDATA%\WSL2ImageManager\settings.json<br/>(InstallRoot unless -InstallRoot was passed)
    S->>S: Add-Type WinForms
    S->>OS: SetHighDpiMode(PerMonitorV2), $Scale = DpiX / 96
    S->>User: splash window "WSL2 Image Manager - starting..."
    S->>S: load WslGuiHelpers-<hash>.dll from %LOCALAPPDATA%<br/>(compiled once if missing)
    S->>S: $env:WSL_UTF8 = '1', build state, scripts, $Cpu = Get-CpuLevel
    S->>S: build form (maximized), tabs, timer
    S->>User: Application.Run(form)
    Note over S: Shown event: splitter, log header, Update-OfflineList,<br/>Update-WslList, registry cache, close splash, timer.Start()
```

Details that matter:

- **Supported systems.** Windows 10 build 19044+ and Windows 11, PowerShell 7.4+ (the `ProcessStartInfo` constructor
  with an argument list needs .NET 8), Store version of WSL. `Get-WslProblem` checks the Windows build, that `wsl.exe`
  exists, and that `wsl --version` succeeds (the WSL built into Windows 10 does not know that option). It runs after
  startup (warning only) and before every **Create OS** (blocks). There is no Windows PowerShell 5.1 support, no STA
  relaunch (pwsh runs STA by default; starting it with `-MTA` is unsupported) and no `-UseBasicParsing`.
- **Settings precedence.** Explicit `-InstallRoot` beats `settings.json`, which beats the default `C:\wsl`. The settings
  file is read with `ConvertFrom-Json -AsHashtable`. An empty or corrupt file falls back to `@{}`.
- **Splash.** A small borderless window appears about 0.2 s after PowerShell has loaded (about 1 s after the
  double-click), as proof that the shortcut was clicked. `Set-SplashStatus` updates its text at each stage; the
  `Shown` handler closes it once the main window is filled. The main window is started with
  `[Windows.Forms.Application]::Run($form)`, not `ShowDialog()`: `ShowDialog` makes the active window (the splash)
  the owner, and closing the splash would then close the main window as well.
- **Cached C# helpers.** `WslGuiNative` (allocated file size, `NaturalKey`) and `WslGuiListSorter` live in one
  source (`$HelperSource`). It is compiled once with `Add-Type -OutputAssembly` to
  `%LOCALAPPDATA%\WSL2ImageManager\WslGuiHelpers-<hash>.dll` and afterwards only loaded with `Add-Type -Path`
  (~5 ms instead of ~0.8 s). The hash covers the source and the .NET version, so any change compiles a fresh copy and
  old copies are deleted. Loading is skipped if the types already exist in the session.
- **Helper references.** In .NET (Core), `ListViewItem` and the non-generic `IComparer` live in several assemblies:
  `-ReferencedAssemblies System.Windows.Forms, System.Windows.Forms.Primitives, System.ComponentModel.Primitives,
  System.Collections.NonGeneric, System.Text.RegularExpressions` is the set that compiles.
- **Startup time** (typical, cached DLL): PowerShell itself ~0.8 s, splash at ~1.0 s, main window ready at ~2.1 s.
- **Instant tooltips.** The standard Windows tooltip adds ~0.5 s hover time even with `InitialDelay = 0`, so
  `Set-InstantTip` shows the tip itself on `MouseEnter` (`ToolTip.Show`) and hides it on `MouseLeave` / `MouseDown`.
- **`WSL_UTF8=1`.** Without it `wsl.exe` writes UTF-16LE, which shows up as text with NUL characters. The variable
  is process-wide, so background runspaces and child processes inherit it. With it set, `wsl.exe` output is plain
  UTF-8 and also writes its error messages to standard output, so native calls never raise PowerShell errors even
  under `$ErrorActionPreference = 'Stop'` (`$PSNativeCommandUseErrorActionPreference` is `$false` by default).

## 3. DPI handling

`pwsh.exe` has no DPI-aware manifest, so without intervention Windows bitmap-stretches the window (blurry at 150%).
`[Windows.Forms.Application]::SetHighDpiMode('PerMonitorV2')` must run **before the first window handle exists**.

Fonts are specified in points and scale by themselves. Fixed pixel geometry does not: window size, column widths,
dialog layout, paddings. All literal sizes are written at a 96-DPI design scale and pass through helpers:

```powershell
$Scale = DpiX / 96          # 1.5 at 150 %
Px 80        -> [int](80 * $Scale)
Sz 520 356   -> [Drawing.Size]
Pt 12 60     -> [Drawing.Point]
Pad 6 2 6 2  -> [Windows.Forms.Padding]
```

Forms set `AutoScaleMode = 'None'` so WinForms does not scale a second time. In tests, WinForms' own `Dpi` auto-scale
resized the form but not its children, which is why manual scaling was chosen. Limitation: when a window moves to a
monitor with a different DPI, fonts re-scale but the fixed sizes keep the start-up monitor's scale.

## 4. Threading model and the background runner

All slow work (network, `wsl.exe`, hashing) runs in a separate runspace so the UI thread never blocks.

| Piece | Type | Written by | Read by |
|---|---|---|---|
| `$Shared` | `[hashtable]::Synchronized` with `Percent`, `Status`, `Cancel` | background (Percent, Status), UI (Cancel) | UI timer (Percent, Status), background (Cancel) |
| `$LogQueue` | `ConcurrentQueue[string]` | background `Enqueue` | UI timer `TryDequeue`, then `Write-Log` |
| `$script:Task` | object with `PS`, `Handle`, `OnComplete`, `Context`, `Cancellable`, `StopOnCancel` | `Start-Background` / `Complete-Background` | timer, Cancel button, `FormClosing` |

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Running: Start-Background<br/>(rejected if a task exists)
    Running --> Running: timer tick: pump log,<br/>update progress/status
    Running --> Cancelling: Cancel clicked<br/>(Shared.Cancel = true)
    Cancelling --> Completed: script sees Cancel and stops,<br/>or BeginStop() if StopOnCancel
    Running --> Completed: Handle.IsCompleted
    Completed --> Idle: Complete-Background:<br/>EndInvoke, dispose, OnComplete(result, context, failed)
```

### `Start-Background`

```powershell
Start-Background -Title '...' -Script $SomeScript -Params @{ ... } `
                 -OnComplete { param($result, $ctx, $failed) ... } -Context $x -Cancellable -StopOnCancel
```

1. Refuses if `$script:Task` is set (one operation at a time).
2. Resets `$Shared`, logs the title.
3. `[powershell]::Create()` with `AddScript($Script.ToString())`. The script text is re-parsed in the new runspace, so
   **background scripts must be self-contained**. They cannot call UI-side functions or read UI variables. Everything
   they need arrives as parameters: always `Shared` and `Log`, plus the `-Params` entries.
4. `BeginInvoke()`; store the handle; `Set-Busy $true` disables every button registered in `$script:ActionButtons`.

### The timer (200 ms)

Drains the log queue, maps `Shared.Percent` (`-1` gives a marquee bar, `0-100` a continuous bar), copies
`Shared.Status` into the status label, and calls `Complete-Background` once `Handle.IsCompleted`.

### `Complete-Background`

`EndInvoke` in a `try`. A terminating error sets `$failed` and logs `GetBaseException().Message`. Non-terminating
errors from `Streams.Error` are logged when not failed. It then disposes, drains the log again (lines written just
before exit), re-enables the UI, and calls `OnComplete $result $context $failed`.

**Why `-Context` exists:** an `OnComplete` block runs later, outside its defining scope. `.GetNewClosure()` would bind
it to a dynamic module, where `$script:` refers to the wrong scope, so per-call data is passed explicitly instead.

### Cancellation semantics

| Operation | Cancellable | Mechanism |
|---|---|---|
| Scan | yes | `StopOnCancel`: `PS.BeginStop()` aborts the pipeline; `EndInvoke` throws "pipeline stopped", which is logged |
| Download | yes | cooperative: the read loop checks `$Shared.Cancel`, throws, deletes the `.part` file, breaks |
| Import, Unregister | no | a half-finished `wsl --import`/`--unregister` would leave WSL inconsistent |

`FormClosing` asks for confirmation if a task is running, sets `Cancel`, and calls `PS.Stop()`.

## 5. Registry scanning

### Item contract

Scanners emit plain objects with **only what they observed**:

| Property | Meaning |
|---|---|
| `Distro` | folder name under `ImageRoot`: `AlmaLinux`, `RockyLinux`, `Ubuntu`, `Fedora`, `Debian` |
| `FileName` | file name from the URL |
| `Url` | exact URL to request (shown 1:1 in the UI) |
| `Size` | bytes (0 if unknown) |
| `Sha256` | expected hash if the index provides it |
| `ChecksumUrl` | checksum file URL if the hash must be fetched at download time |
| `ChecksumSource` | human-readable origin of `Sha256` |

The UI then adds `Version`, `Build`, `Arch` (from `ConvertFrom-ImageFileName`) and `CpuFit`, `ReqLevel`
(from `Add-CpuFit`) with `Add-Member -Force`. Parsing lives on the UI side so there is **exactly one** file-name
parser, shared with the offline list.

### Directory sources (table-driven)

```powershell
$DirectorySources = @(
  @{ Distro='RockyLinux'; Label='Rocky Linux'; Root='https://dl.rockylinux.org/pub/rocky/'
     VersionDir='^\d+/$'; SubPaths=@('{0}images/x86_64/','{0}images/aarch64/')
     FilePattern='\.wsl$'; Exclude='\.latest\.'; ChecksumFile='{file}.CHECKSUM' }
  ...Ubuntu amd64 (releases.ubuntu.com), Ubuntu arm64 (cdimages.ubuntu.com)...
)
```

`$ScanDirectoryScript` algorithm:

```mermaid
flowchart TD
    A["GET Root"] --> B["hrefs matching VersionDir<br/>e.g. 9/, 10/, 24.04/"]
    B --> C{"for each version folder<br/>x each SubPath"}
    C --> D["GET Root + SubPath -f versionFolder"]
    D -->|404 / error| C
    D --> E["hrefs matching FilePattern<br/>and not Exclude"]
    E -->|none| C
    E --> F["for each file: HEAD for Content-Length<br/>(logged as 'size only, no download')"]
    F --> G["emit item; ChecksumUrl =<br/>folder + ChecksumFile.Replace('{file}', name)"]
    G --> C
```

Notes:

- `{0}` is the matched href **including** its trailing slash, so SubPaths are written `'{0}images/x86_64/'`.
  `ChecksumFile` uses a literal `{file}` token with `.Replace()`, not `-f`, because `-f` would treat it as a format
  item.
- Hrefs are resolved with `[uri]::new([uri]$dir, $href)`, so relative and absolute links both work.
- Ubuntu publishes the same files under codename and point-release folders (`noble/`, `24.04.5/`). Matching only
  `^\d+\.\d+/$` scans each release once.

### Index sources

| Script | Request | Selection | Checksum |
|---|---|---|---|
| `$ScanAlmaScript` | `GET api.github.com/repos/AlmaLinux/wsl-images/releases?per_page=100&page=N` (up to 5 pages; optional `GITHUB_TOKEN` header) | non-draft releases, assets `*.wsl` | asset `digest` (`sha256:<hex>`), absent on assets uploaded before about mid-2025 |
| `$ScanFedoraScript` | `GET fedoraproject.org/releases.json` | `link` ends `.wsl`; skip `/test/` links and versions containing letters (Beta/RC) | `sha256` field |
| `$ScanDebianScript` | `GET raw.githubusercontent.com/microsoft/WSL/master/distributions/DistributionInfo.json` | `ModernDistributions.Debian*` entries, `Amd64Url` / `Arm64Url`; `HEAD` for size | `Sha256` field (`0x` prefix stripped); logs a **WARNING** if the URL host is not `*.debian.org` |

**PowerShell gotcha:** `Invoke-RestMethod` returning a JSON array emits it as **one** object. `@(Invoke-RestMethod ...)`
gives a one-element array containing the whole array, and then `$rel.draft` is an array of booleans, which is truthy.
Assigning to a variable first (`$resp = ...; @($resp)`) unrolls correctly. This bug once made the AlmaLinux scan return 0 items.

### Composition: `$ScanAllScript`

Built with `[scriptblock]::Create()` from a here-string that **inlines the text** of the other scan scripts. Each
source runs in its own `try/catch`, so one unreachable vendor logs `ERROR scanning <label>` and the rest continue.
`$DirectorySources` is passed in as the `DirSources` parameter, because the runspace cannot see UI variables.

On completion (UI side): log a count per distro; add back the cached items of any distro that returned nothing
(a failed vendor keeps its last known URLs); then `Set-OnlineItems` and `Save-RegistryCache`. A scan that returns no
items at all (offline) leaves the cache untouched.

### Registry cache

| Item | Detail |
|---|---|
| File | `%APPDATA%\WSL2ImageManager\registry-cache.json` = `{ ScannedAt: <ISO 8601>, Items: [ item contract ] }` |
| Stored fields | only the scanner's own: `Distro, FileName, Url, Size, Sha256, ChecksumUrl, ChecksumSource` |
| Load | `Import-RegistryCache` in the `Shown` handler, so URLs are offered immediately; returns `$false` when the file is missing or unreadable, and then `Start-RegistryScan` runs at once |
| On screen | the full path is shown in the toolbar (`$lblCacheFile`) and in the **Scan** button's tooltip |
| Age | `Update-CacheLabel` shows "Registry data from ..."; at `$CacheMaxAgeDays` (30) or more it turns orange and asks for a scan |

`Set-OnlineItems` is the single entry point for both a fresh scan and the cache: it adds `Version`, `Build`, `Arch`
(file-name parser) and `MajorVersion`, sorts by `Distro`, `Get-NaturalSortKey Version` descending,
`Get-NaturalSortKey Build` descending, `Arch`, then rebuilds the version buttons and the list.

### Version buttons

`MajorVersion` comes from the **URL** via `$MajorVersionPattern`:

```text
(?<=-)(?<major>\d{1,2}\.\d{1,2})(?=[_-]|\.\d+-)
```

The first `N.N` directly after a hyphen, followed by `_`, `-` or a `.N-` point release:

| URL ends with | MajorVersion |
|---|---|
| `AlmaLinux-8.10_x64_20260311.0.wsl` | `8.10` |
| `Rocky-9-WSL-Base-9.9-20261112.0.x86_64.wsl` | `9.9` (the build `20261112.0` has 8 digits, so it is not taken) |
| `ubuntu-24.04.5-wsl-amd64.wsl` | `24.04` |
| `ubuntu-26.10-wsl-amd64.wsl` | `26.10` |
| `Fedora-WSL-Base-45-1.4.x86_64.wsl` | none (`1.4` is followed by `.x86_64`) |
| `Debian_WSL_AMD64_v1.26.0.0.wsl`, `AlmaLinux-Kitten-10_x64_...` | none |

`Update-VersionButtons` fills the `$tbVersions` toolbar: **All (n)**, one button per `MajorVersion` sorted naturally
descending with its count, and **Other (n)** for items without one. `$script:VersionFilter` holds the active key
(`''` = all, `'(other)'`); clicking the active button again resets it. `Set-VersionButtonStyle` paints the active
button SteelBlue. `Update-OnlineList` applies the version filter. The buttons are not action buttons, so they stay
usable while a job runs.

### Click-to-download

The URL column is drawn as a link: `UseItemStyleForSubItems = $false`, every cell gets the row's colour and weight,
then cell 0 gets `$LinkFont` / `$BoldLinkFont` (underlined) and link blue, unless the row is green (offline) or grey
(incompatible). `MouseMove` switches the cursor to a hand over cell 0. `MouseClick` (left button only) runs
`HitTest`; only a hit on cell 0 (`Test-OnUrlCell`) calls `Start-ImageDownload`, which asks for confirmation when
`CpuFit` is neither Recommended nor Compatible and then starts `$DownloadScript` for that single item.
`MultiSelect` is off.

## 6. File-name parser

`ConvertFrom-ImageFileName` tries these patterns in order (named groups `ver`, `build`, `arch`):

| Vendor | Pattern | Example |
|---|---|---|
| Debian | `^Debian_WSL_(?<arch>AMD64\|ARM64)_v(?<build>[\d.]+)\.wsl$` | `Debian_WSL_AMD64_v1.26.0.0.wsl` |
| AlmaLinux | `^AlmaLinux-(?<ver>.+?)_(?<arch>x64_v2\|x64\|ARM64)_(?<build>[\d.]+)\.wsl$` | `AlmaLinux-10.3_x64_20261116.0.wsl` |
| Rocky | `^Rocky-\d+-WSL-\w+-(?<ver>[\d.]+)-(?<build>[\d.]+)\.(?<arch>[^.]+)\.wsl$` | `Rocky-9-WSL-Base-9.9-20261112.0.x86_64.wsl` |
| Ubuntu | `^ubuntu-(?<ver>\d+\.\d+(?:\.\d+)?)-wsl-(?<arch>amd64\|arm64)\.wsl$` | `ubuntu-24.04.5-wsl-amd64.wsl` |
| Fedora | `^Fedora-WSL-Base-(?<ver>\d+)-(?<build>[\d.]+)\.(?<arch>x86_64\|aarch64)\.wsl$` | `Fedora-WSL-Base-45-1.4.x86_64.wsl` |

Architecture is normalised with a case-insensitive `switch`: `x64` and `amd64` become `x86_64`, `x64_v2` becomes
`x86_64_v2`, and `arm64` becomes `aarch64`. A missing `ver` (Debian) becomes `stable`. Unknown names return
`Arch = 'unknown'`, which the CPU logic treats as an unknown family.

`Get-NaturalSortKey` zero-pads every digit run to 8 characters (`9.9` becomes `00000009.00000009`), so ordinary
string sorting matches numeric order.

## 7. CPU compatibility

```mermaid
flowchart TD
    A["image: Distro, Arch, Version"] --> B{"Arch"}
    B -->|aarch64| C["family aarch64, level 0"]
    B -->|x86_64_v2| D["family x86_64, level 2"]
    B -->|x86_64| E{"Distro is AlmaLinux<br/>or RockyLinux?"}
    E -->|yes| F{"major version"}
    F -->|">= 10"| G["level 3"]
    F -->|"= 9"| H["level 2"]
    F -->|other| I["level 1"]
    E -->|no: Ubuntu, Fedora, Debian| I
    B -->|unknown| J["family unknown"]
    C & D & G & H & I & J --> K{"family = CPU family?"}
    K -->|no| L["Other CPU architecture"]
    K -->|yes| M{"CPU level >= required?"}
    M -->|no| N["Needs x86-64-vN"]
    M -->|yes| O["Compatible"]
    O --> P["per Distro+Version+Build group:<br/>highest required level becomes Recommended"]
```

`Get-CpuLevel`:

- Uses `RuntimeInformation.OSArchitecture`, so an emulated x64 pwsh on ARM still reports ARM64.
- Uses .NET hardware-intrinsic flags:
  - **v2** = SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT
  - **v3** = v2 + AVX, AVX2, BMI1, BMI2, FMA, LZCNT
- These flags also reflect OS support for the AVX register state. MOVBE, F16C and XSAVE are not exposed and are
  assumed present with AVX2, which is a reasonable approximation.

`Add-CpuFit` always runs on the **full** online list, so the filter never changes which build is recommended.
`Set-FitStyle` makes Recommended rows bold and incompatible ones grey; the green "already offline" colour is applied
first and greyed over if incompatible.

## 8. Download pipeline (`$DownloadScript`)

For each selected item:

1. Target `ImageRoot\<Distro>\<FileName>`. Skip if it exists and the size matches (or the size is unknown).
2. `HttpClient.GetAsync(url, ResponseHeadersRead)` streams the body. One `HttpClient` serves the whole batch, with a
   4-hour timeout and user agent `wsl-image-manager/1.0`.
3. `resp.RequestMessage.RequestUri` is the **final** URI after redirects. If it differs, log
   `redirected by server to: <full URL>` (GitHub release assets, Fedora mirrors).
4. Copy to `<file>.part` in 1 MB chunks, updating `Percent` and `Status`. Check `Shared.Cancel` on every chunk.
5. Expected hash: `Sha256` from the item, or fetch `ChecksumUrl` and match either format:
   - `SHA256 (<file>) = <hex>` (Rocky, Fedora `CHECKSUM` files)
   - `<hex> *<file>` or `<hex>  <file>` (sha256sum style, Ubuntu `SHA256SUMS`)
6. `Get-FileHash -Algorithm SHA256`; mismatch means throw, which deletes the `.part`. No checksum available means
   the file is kept but logged *"not verified"*.
7. `Move-Item .part -> final`. The script returns the number of new files.

Errors are per item: one failed file does not stop the batch.

## 9. Import pipeline (`$ImportScript`)

```mermaid
sequenceDiagram
    participant R as Runspace ($ImportScript)
    participant W as wsl.exe
    participant D as Distro (Linux)

    R->>W: start "wsl --import name location - --version 2" (stdin/stdout/stderr redirected)
    R->>R: ReadToEndAsync on stdout + stderr (avoids pipe deadlock)
    loop 1 MB chunks
        R->>W: write to stdin
        R->>R: Percent = sent / file length
    end
    R->>W: close stdin ("finalizing...")
    W-->>R: exit code
    alt exit code != 0
        R->>R: remove empty install folder, throw
    end
    R->>D: wsl -d name -u root --exec cat /etc/wsl.conf
    R->>R: merge [network] hostname = <name>
    R->>D: write merged wsl.conf (base64 via sh -c) and /etc/hostname
    R->>W: wsl --terminate name
    R->>D: --exec cat /proc/sys/kernel/hostname (boots it again)
    R->>W: wsl --terminate name
    R->>R: log "Hostname set" or WARNING
```

Why it is built this way:

- **Progress.** `wsl --import` shows no percentage when its output is redirected. Its file argument accepts `-` for
  stdin, so the script streams the file itself. WSL consumes input as it unpacks, so bytes sent closely tracks real
  progress (about 0.7 s of finalizing after 100% in tests). Compressed `.wsl` files work over stdin.
- **The install folder** is created before the import. `wsl --import` fails with "distribution not found" style
  errors if the location does not exist.
- **`--exec`** passes arguments straight to the Linux program. With plain `--`, `wsl.exe` joins the arguments into
  one command line for the default shell, which re-parses `$( )`, pipes and quotes.
- **Base64** carries the new `wsl.conf` content into `sh -c` without any quoting problems. `base64` is in coreutils
  on every supported image.
- **Merge, never overwrite.** All five images ship `[boot] systemd=true`; dropping it would disable systemd. The merge:
  trim trailing blank lines, find `[network]`, replace an existing `hostname =` line within that section or insert
  one, or append a new section. Comments and other sections are preserved.
- **`/etc/hostname`** is written too, so systemd does not set a different name after WSL sets it at boot.
- **Verification** reads `/proc/sys/kernel/hostname`; Rocky has no `hostname` binary.

**`$UnregisterScript`:** `wsl --unregister`, then remove the old install folder only if it is **empty** and either
inside the current Projects folder or named exactly like the distribution (projects created under a previous Projects
folder).

## 10. Project-name validation

`Test-ProjectName $Name $ExistingDistros` returns `{ Valid, Rules[5], Detail, FullName, Location }`:

| # | Rule | Check |
|---|---|---|
| 1 | 1 to 63 characters | length |
| 2 | only `a-z 0-9 -` | per-character `-cnotmatch '^[a-z0-9-]$'` (case-sensitive) |
| 3 | starts with letter/digit | `-cmatch '^[a-z0-9]'` |
| 4 | ends with letter/digit | `-cmatch '[a-z0-9]$'` |
| 5 | not taken | `<name>-<yyyyMMddHH>` not in `wsl -l` and `<InstallRoot>\<that>` does not exist |

`Detail` explains the first offending character (uppercase, space, `_`/`.`, other). `Show-ProjectDialog` reads the
existing distro names **once**, then re-runs `Test-ProjectName` on every `TextChanged`. It updates the ✓ / ✗ labels,
the text box colour (`MistyRose` when invalid), and the preview, and enables **Create** only when valid. `MaxLength = 63`.
No conversion happens anywhere: the typed text is the hostname. The Create handler re-validates after the dialog
closes, because the hour may have rolled over.

## 11. WSL inventory (`Get-WslDistributions`)

1. `wsl --list --verbose`, parsed per line with
   `^\s*(?<def>\*)?\s*(?<name>\S+)\s+(?<state>\S+)\s+(?<ver>\d+)\s*$`. The header line never matches because
   `VERSION` is not a digit.
2. `HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss\{GUID}` gives `DistributionName`, `BasePath` (strip `\\?\`),
   and `VhdFileName` (missing for Store installs, default `ext4.vhdx`).
3. **Last used** is the virtual disk's `LastWriteTime`.
4. **Disk used** comes from `[WslGuiNative]::GetAllocatedSize()`, a P/Invoke of `GetCompressedFileSizeW`. It returns
   allocated bytes, which is smaller than `Length` for sparse or NTFS-compressed files. It falls back to `Length` on error.

`Update-WslList` puts `DateTime` / `long` sort keys into `SubItem.Tag`. A running distro gets
`[datetime]::MaxValue`, so it sorts as the most recent. It also writes the total into `$lblWslTotal`.

## 12. Lists and sorting

- `New-ListView` stores each column's plain title in `ColumnHeader.Tag` and wires `ColumnClick`. Clicking the same
  column toggles direction, and the title gets ▲ / ▼.
- **`WslGuiListSorter` (C#):** if both cells have a `Tag` of the same `IComparable` type, compare the tags (bytes,
  dates). A cell with a tag sorts after one without. Otherwise compare the text with `StrCmpLogicalW` (Explorer-style
  natural order). Ties fall back to column 0.
- `Complete-ListUpdate` re-applies an existing sorter after a refresh, then `EndUpdate()`.
- `Update-OnlineList` remembers the selected URL, applies the version filter, re-selects the remembered row if it is
  still visible, and updates the "N images" / "showing X of Y" label (`$lblCount`).

## 13. Terminal launch

`Open-DistroTerminal` runs `wt.exe -w new new-tab --title "<name>" wsl.exe -d <name> --cd ~`. Windows Terminal is
optional on Windows 10; without `wt.exe` it starts `wsl.exe -d <name> --cd ~` in a classic console window. A one-shot 3 s `Timer` then refreshes the WSL list so State shows
*Running*. **Caution:** `wt` treats `;` as its own command separator, so never put `;` into the command passed through it.

## 14. Settings and the Projects folder

`Set-InstallRoot` validation, in order:

1. `GetFullPath` succeeds.
2. Matches `^[A-Za-z]:\\.+` (rejects drive roots and UNC paths).
3. `DriveInfo`: ready, `Fixed`, `NTFS`.
4. The folder, if it exists, is not `Compressed` or `Encrypted`.

On success it updates `$script:InstallRoot`, writes `settings.json`, updates the read-only text box and the
"Open ..." button caption, and logs the change.

## 15. `create-shortcut.cmd`

A cmd/PowerShell hybrid:

1. The cmd part checks that `wsl.ps1` exists next to it and that `pwsh.exe` is on `PATH`; the PowerShell part
   then requires version 7.4+, because the hidden shortcut would not show that error.
2. It runs PowerShell 7 on the text after the `#PSSTART` marker line of the same file, split with
   `(?m)^#PSSTART\r?$`. The marker is anchored to the start of a line so that a mention of it in a comment cannot
   match.
3. The PowerShell part resolves the Desktop with `GetFolderPath('Desktop')` (works with OneDrive redirection).
4. It compares the existing shortcut's `TargetPath` and `Arguments` and reports `OK`, creates the shortcut, or
   repairs it.
5. The target is `pwsh.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "<folder>\wsl.ps1"`, with
   the icon `wsl.exe,0`.

## 16. Extending

| Goal | Where | Steps |
|---|---|---|
| New vendor with plain web folders | `$DirectorySources` | add a row (Root, VersionDir, SubPaths, FilePattern, Exclude, ChecksumFile); add a parser pattern; its line in the **Scan** tooltip (`$registryLines`) is generated from the table |
| New vendor with a JSON index | new `$Scan<Vendor>Script` | emit the item contract (section 5); add a `try/catch` line to `$ScanAllScript`; add a parser pattern; add its URL to `$registryLines` (Scan tooltip) |
| New checksum format | `$DownloadScript` step 5 | add another `-match` branch |
| Different CPU requirement | `Get-ImageRequirement` | add a rule for the distro/version |
| New column | `New-ListView` call + matching `Update-*List` | keep the `SubItems[n].Tag` indices in sync for typed sorting |

Rules of thumb:

- Background scripts must stay self-contained.
- Never `Write-Host` from a runspace; use `$Log.Enqueue`.
- Every network request should be logged as `GET` / `HEAD` with its URL. That transparency is a design goal.

## 17. Testing approach used during development

- **Parse check:** `[System.Management.Automation.Language.Parser]::ParseFile()` must return 0 errors.
- **Unit-style:** extract a function or scriptblock from the AST (`$ast.Find(...)`) and run it in isolation, e.g. a
  scan script in a fresh `[powershell]` with a fake `$Shared` and `$Log`.
- **GUI harness:** copy the script to a temp folder, replacing `[Windows.Forms.Application]::Run($form)` with `Opacity = 0`, a timer
  that clicks buttons (`PerformClick`), types into text boxes, captures `DrawToBitmap` screenshots, and writes results
  to a file. `Show-Message` can be redefined to log instead of opening a modal box.
- **Isolation:** point `$env:APPDATA` at a temp folder for settings tests; import throwaway distros into a temp folder
  and `wsl --unregister` them afterwards.

## 18. Known pitfalls

| Pitfall | Symptom | Handling |
|---|---|---|
| VS Code's PowerShell extension analysing as Windows PowerShell 5.1 | red "Unexpected token '?'" on ternaries | false alarm; switch the extension session to PowerShell 7 |
| `wsl.exe` UTF-16 output | text with NUL characters | `WSL_UTF8=1`, set once at startup; `Get-WslDistributions` also strips NULs, because the WSL built into Windows 10 ignores the variable |
| Editing with tools that strip a word plus the line break after it | two statements merged on one line | after bulk edits, parse-check and run a scan |
| `$Matches` overwritten | wrong values after a nested `-match` | read groups immediately after the match |
| Imported distros log in as root | no user prompt | by design of `wsl --import`; create users manually |
| VHDX never shrinks | Disk used stays high after deleting files | unregister, or `wsl --manage <name> --set-sparse true` |
| GitHub API rate limit (60/h unauthenticated) | AlmaLinux scan error | set `GITHUB_TOKEN` |
| Fedora main server anti-bot page | listings return a challenge page | use `releases.json` (already done) |

**Back to:** [Phase 1](../README.md) · [Phase 2](phase-2-how-it-works.md)
