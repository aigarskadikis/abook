#Requires -Version 7.4
<#
.SYNOPSIS
    WSL2 Image Manager - a PowerShell 7 WinForms GUI for AlmaLinux / Rocky Linux / Ubuntu / Fedora / Debian WSL images.

.DESCRIPTION
    Online registry tab
        - Scans the vendors' official sources for *.wsl images:
            AlmaLinux    GitHub releases of AlmaLinux/wsl-images (api.github.com)
            Rocky Linux  dl.rockylinux.org/pub/rocky/<major>/images/<arch>/
            Ubuntu       releases.ubuntu.com/<version>/ (amd64), cdimages.ubuntu.com/releases/<version>/release/ (arm64)
            Fedora       fedoraproject.org/releases.json (downloads are served by Fedora's mirror network)
            Debian       Microsoft's WSL catalog (DistributionInfo.json) lists the salsa.debian.org build artifact + SHA256
        - Shows the exact download URL and checksum source of every image; logs every request.
        - Results are cached (%APPDATA%\WSL2ImageManager\registry-cache.json) and loaded at startup; the first start
          without a cache scans automatically. Version buttons filter the list by release (26.04, 10.3, 9.9, ...).
        - A single click on a URL downloads that image for offline use (SHA256 verified when the vendor publishes one).
    Offline images tab
        - Images live in %USERPROFILE%\WSL-Images\<Distro>\
        - Create a new WSL2 distribution from an offline image. You are prompted for a project
          name; the distribution is named <project>-<yyyyMMddHH> and installed in C:\wsl\<name>.
    WSL distributions tab
        - Shows "wsl --list --verbose", unregisters a distribution, launches a shell.

.PARAMETER ImageRoot
    Where offline images are stored. Default: %USERPROFILE%\WSL-Images

.PARAMETER InstallRoot
    Where created distributions are hosted. Default: C:\wsl, or the folder last chosen in the GUI
    (Offline images tab -> Projects folder -> Change...), saved in %APPDATA%\WSL2ImageManager\settings.json.
    Passing this parameter overrides the saved folder for that run.

.NOTES
    Runs on Windows 10 (21H2 / build 19044 or newer) and Windows 11 with PowerShell 7.4+ and the Microsoft Store
    version of WSL ("wsl --update"). Windows Terminal is used when installed, otherwise the classic console window.

.EXAMPLE
    pwsh -File .\wsl.ps1
#>
[CmdletBinding()]
param(
    [string]$ImageRoot   = (Join-Path $env:USERPROFILE 'WSL-Images'),
    [string]$InstallRoot = 'C:\wsl'
)

# Persisted settings (currently: the Projects folder). An explicit -InstallRoot wins over the saved value.
$DefaultInstallRoot = 'C:\wsl'
$SettingsPath = Join-Path $env:APPDATA 'WSL2ImageManager\settings.json'
# Results of the last registry scan, loaded at startup so scanning is only needed about once a month.
$RegistryCachePath = Join-Path $env:APPDATA 'WSL2ImageManager\registry-cache.json'
$CacheMaxAgeDays   = 30
$Settings = @{}
if (Test-Path -LiteralPath $SettingsPath) {
    try { $Settings = Get-Content -LiteralPath $SettingsPath -Raw | ConvertFrom-Json -AsHashtable } catch { $Settings = @{} }
    if ($Settings -isnot [hashtable]) { $Settings = @{} }
}
if (-not $PSBoundParameters.ContainsKey('InstallRoot') -and $Settings['InstallRoot']) { $InstallRoot = $Settings['InstallRoot'] }

Add-Type -AssemblyName System.Windows.Forms, System.Drawing

# Crisp rendering on scaled displays (125%, 150%, ...): pwsh.exe is not DPI-aware by default, so Windows
# would bitmap-stretch the window (blurry). Must run before the first window (the splash) is created.
[void][Windows.Forms.Application]::SetHighDpiMode([Windows.Forms.HighDpiMode]::PerMonitorV2)
[Windows.Forms.Application]::EnableVisualStyles()

# Fonts (in points) scale automatically; fixed pixel sizes below are designed at 96 DPI and scaled with these.
$Scale = & { $g = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero); try { $g.DpiX / 96 } finally { $g.Dispose() } }
function Px([double]$n) { [int][Math]::Round($n * $Scale) }
function Sz([double]$w, [double]$h) { [Drawing.Size]::new((Px $w), (Px $h)) }
function Pt([double]$x, [double]$y) { [Drawing.Point]::new((Px $x), (Px $y)) }
function Pad([double]$l, [double]$t, [double]$r, [double]$b) { [Windows.Forms.Padding]::new((Px $l), (Px $t), (Px $r), (Px $b)) }

# --- splash: immediate proof that the shortcut was clicked; closed when the main window is ready ---
$Splash = [Windows.Forms.Form]@{
    FormBorderStyle = 'None'; StartPosition = 'CenterScreen'; TopMost = $true; ShowInTaskbar = $false
    Size = (Sz 380 96); BackColor = [Drawing.Color]::SteelBlue; Padding = (Pad 1 1 1 1); AutoScaleMode = 'None'
}
$splashPanel  = [Windows.Forms.Panel]@{ Dock = 'Fill'; BackColor = [Drawing.Color]::White; Padding = (Pad 16 12 16 12) }
$SplashStatus = [Windows.Forms.Label]@{ Dock = 'Top'; Height = (Px 28); Text = 'Starting...'; ForeColor = [Drawing.Color]::DimGray
                                        Font = [Drawing.Font]::new('Segoe UI', 9) }
$splashTitle  = [Windows.Forms.Label]@{ Dock = 'Top'; Height = (Px 36); Text = 'WSL2 Image Manager'
                                        Font = [Drawing.Font]::new('Segoe UI', 13, [Drawing.FontStyle]::Bold) }
$splashPanel.Controls.AddRange(@($SplashStatus, $splashTitle))       # docked Top: last added ends up on top
$Splash.Controls.Add($splashPanel)
$Splash.Show(); $Splash.Refresh()
function Set-SplashStatus([string]$Text) { if (-not $Splash.IsDisposed) { $SplashStatus.Text = $Text; $Splash.Refresh() } }

# --- C# helpers, compiled once and cached as a DLL (compiling costs ~0.8 s, loading the DLL a few ms) ---
#   WslGuiNative.GetAllocatedSize - real space a file occupies on disk (smaller for sparse / compressed files)
#   WslGuiNative.NaturalKey       - "9.9" -> "00000009.00000009", so text sorting orders numbers naturally
#   WslGuiListSorter              - ListView column sorter: SubItem.Tag when set (bytes, dates), else Explorer order
$HelperSource = @'
using System;
using System.Collections;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Windows.Forms;

public static class WslGuiNative
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetCompressedFileSizeW(string path, out uint high);

    public static long GetAllocatedSize(string path)
    {
        uint high;
        uint low = GetCompressedFileSizeW(path, out high);
        if (low == 0xFFFFFFFF && Marshal.GetLastWin32Error() != 0) return -1;
        return ((long)high << 32) | low;
    }

    private static readonly Regex Digits = new Regex(@"\d+", RegexOptions.Compiled);
    public static string NaturalKey(string text)
    {
        return text == null ? "" : Digits.Replace(text, m => m.Value.PadLeft(8, '0'));
    }
}

public class WslGuiListSorter : IComparer
{
    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)]
    private static extern int StrCmpLogicalW(string a, string b);

    public int Column = -1;
    public bool Descending;

    public int Compare(object x, object y)
    {
        var a = (ListViewItem)x; var b = (ListViewItem)y;
        int r = CompareCell(a, b, Column);
        if (r == 0 && Column != 0) r = CompareCell(a, b, 0);   // stable tie-break on first column
        return Descending ? -r : r;
    }

    private static int CompareCell(ListViewItem a, ListViewItem b, int col)
    {
        var sa = col < a.SubItems.Count ? a.SubItems[col] : null;
        var sb = col < b.SubItems.Count ? b.SubItems[col] : null;
        object ka = sa == null ? null : sa.Tag, kb = sb == null ? null : sb.Tag;
        if (ka is IComparable && kb != null && ka.GetType() == kb.GetType()) return ((IComparable)ka).CompareTo(kb);
        if (ka != null && kb == null) return 1;    // cells without a key (unknown) sort first
        if (ka == null && kb != null) return -1;
        return StrCmpLogicalW(sa == null ? "" : sa.Text, sb == null ? "" : sb.Text);
    }
}
'@
if (-not ('WslGuiListSorter' -as [type])) {
    # the file name carries a hash of the source and runtime, so any change compiles a fresh copy
    $helperHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
                      [Text.Encoding]::UTF8.GetBytes($HelperSource + [Environment]::Version))).Substring(0, 16)
    $helperDir  = Join-Path $env:LOCALAPPDATA 'WSL2ImageManager'
    $helperDll  = Join-Path $helperDir "WslGuiHelpers-$helperHash.dll"
    if (-not (Test-Path -LiteralPath $helperDll)) {
        Set-SplashStatus 'Preparing components (first start only)...'
        New-Item -ItemType Directory -Force -Path $helperDir | Out-Null
        Get-ChildItem -LiteralPath $helperDir -Filter 'WslGuiHelpers-*.dll' | Remove-Item -Force -ErrorAction SilentlyContinue
        Add-Type -TypeDefinition $HelperSource -OutputAssembly $helperDll -ReferencedAssemblies System.Windows.Forms,
            System.Windows.Forms.Primitives, System.ComponentModel.Primitives, System.Collections.NonGeneric, System.Text.RegularExpressions
    }
    Add-Type -Path $helperDll
}
Set-SplashStatus 'Building the window...'

# Make wsl.exe print UTF-8 instead of UTF-16 (inherited by background runspaces and child processes).
$env:WSL_UTF8 = '1'

#region ---------- Shared state ----------------------------------------------------------------
$Shared   = [hashtable]::Synchronized(@{ Percent = -1; Status = ''; Cancel = $false })
$LogQueue = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
$script:Task          = $null     # currently running background operation
$script:OnlineItems   = @()       # results of registry scans (from the cache or a fresh scan)
$script:CacheDate     = $null     # when the shown registry data was scanned
$script:VersionFilter = ''        # '' = all versions, '(other)' = images without a major.minor version
$script:ActionButtons = [System.Collections.Generic.List[object]]::new()
#endregion

#region ---------- Background scripts (run in a separate runspace; keep them self-contained) ----

# ---- Registry sources ----------------------------------------------------------------------------
# Two kinds of sources:
#   index sources     - the vendor publishes a machine-readable list (AlmaLinux: GitHub API, Fedora: releases.json)
#   directory sources - plain web folders that are listed and filtered (Rocky Linux, Ubuntu); defined in the table
#                       below, so adding another such vendor means adding one row
# Scanners only report what they find (file name, URL, size, checksum source); version/build/arch are
# derived from the file name by ConvertFrom-ImageFileName. Every request is written to the log.

#   VersionDir   regex for the version folders listed under Root (e.g. "9/", "24.04/")
#   SubPaths     folders below Root holding the images; {0} = the version folder
#   Exclude      regex of file names to skip (aliases, pre-releases)
#   ChecksumFile checksum file in the same folder as the image; {file} = image file name
$DirectorySources = @(
    @{ Distro = 'RockyLinux'; Label = 'Rocky Linux';    Root = 'https://dl.rockylinux.org/pub/rocky/'
       VersionDir = '^\d+/$';       SubPaths = @('{0}images/x86_64/', '{0}images/aarch64/')
       FilePattern = '\.wsl$';           Exclude = '\.latest\.'; ChecksumFile = '{file}.CHECKSUM' }
    @{ Distro = 'Ubuntu';     Label = 'Ubuntu (amd64)'; Root = 'https://releases.ubuntu.com/'
       VersionDir = '^\d+\.\d+/$';  SubPaths = @('{0}')
       FilePattern = '-wsl-amd64\.wsl$'; Exclude = '-(alpha|beta|rc)\d*-'; ChecksumFile = 'SHA256SUMS' }
    @{ Distro = 'Ubuntu';     Label = 'Ubuntu (arm64)'; Root = 'https://cdimages.ubuntu.com/releases/'
       VersionDir = '^\d+\.\d+/$';  SubPaths = @('{0}release/')
       FilePattern = '-wsl-arm64\.wsl$'; Exclude = '-(alpha|beta|rc)\d*-'; ChecksumFile = 'SHA256SUMS' }
)

$ScanAlmaScript = {
    param($Shared, $Log)
    $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'

    $headers = @{ 'User-Agent' = 'wsl-image-manager'; 'Accept' = 'application/vnd.github+json' }
    if ($env:GITHUB_TOKEN) { $headers.Authorization = "Bearer $env:GITHUB_TOKEN" }

    $Log.Enqueue('AlmaLinux: reading the release list of https://github.com/AlmaLinux/wsl-images')
    $releases = @(); $page = 1
    do {
        $Shared.Status = "Scanning AlmaLinux registry (page $page)..."
        $apiUrl = "https://api.github.com/repos/AlmaLinux/wsl-images/releases?per_page=100&page=$page"
        $Log.Enqueue("  GET  $apiUrl")
        # assign first: Invoke-RestMethod emits a JSON array as ONE object, @(...) around the call would not unroll it
        $resp  = Invoke-RestMethod -Uri $apiUrl -Headers $headers
        $batch = @($resp)
        $releases += $batch
        $page++
    } while ($batch.Count -eq 100 -and $page -le 5)

    foreach ($rel in $releases) {
        if ($rel.draft) { continue }
        foreach ($a in $rel.assets) {
            if ($a.name -notlike '*.wsl') { continue }
            $sha = ''
            if ("$($a.digest)" -match '^sha256:([0-9a-fA-F]{64})$') { $sha = $Matches[1] }
            [pscustomobject]@{
                Distro = 'AlmaLinux'; FileName = $a.name; Size = [long]$a.size; Url = $a.browser_download_url
                Sha256 = $sha; ChecksumUrl = ''; ChecksumSource = 'SHA256 from GitHub release metadata (api.github.com)'
            }
        }
    }
}

$ScanFedoraScript = {
    param($Shared, $Log)
    $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'

    # Fedora's own release index (fedoraproject.org, not a mirror): link, size and SHA256 of every image.
    # The download link points to download.fedoraproject.org, which redirects to a mirror; the SHA256
    # from this index is what makes the mirror's copy trustworthy.
    $index = 'https://fedoraproject.org/releases.json'
    $Shared.Status = 'Scanning Fedora registry...'
    $Log.Enqueue('Fedora: reading the official release index')
    $Log.Enqueue("  GET  $index")
    $resp = Invoke-RestMethod -Uri $index
    foreach ($e in @($resp)) {
        if ("$($e.link)" -notlike '*.wsl') { continue }
        if ($e.link -match '/test/' -or "$($e.version)" -match '[A-Za-z]') { continue }   # skip Beta / RC builds
        [pscustomobject]@{
            Distro = 'Fedora'; FileName = [IO.Path]::GetFileName(([uri]$e.link).AbsolutePath); Size = [long]$e.size; Url = $e.link
            Sha256 = "$($e.sha256)"; ChecksumUrl = ''; ChecksumSource = "SHA256 from $index"
        }
    }
}

$ScanDebianScript = {
    param($Shared, $Log)
    $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'

    # Debian publishes its WSL image only as a build (CI job) artifact on salsa.debian.org - there is no folder
    # to list. Microsoft's WSL catalog (the list "wsl --install" itself uses) records the current artifact URL
    # and its SHA256. So: list + checksum come from Microsoft, the file itself comes from Debian.
    $catalog = 'https://raw.githubusercontent.com/microsoft/WSL/master/distributions/DistributionInfo.json'
    $Shared.Status = 'Scanning Debian (Microsoft WSL catalog)...'
    $Log.Enqueue('Debian: reading the Microsoft WSL catalog (list and checksum from Microsoft, file from Debian)')
    $Log.Enqueue("  GET  $catalog")
    $cat = Invoke-RestMethod -Uri $catalog
    $entries = @($cat.ModernDistributions.PSObject.Properties | Where-Object Name -like 'Debian*' | ForEach-Object { $_.Value })
    foreach ($e in $entries) {
        foreach ($u in @($e.Amd64Url, $e.Arm64Url)) {
            if (-not $u -or -not $u.Url) { continue }
            $host_ = ([uri]$u.Url).Host
            if ($host_ -notmatch '(^|\.)debian\.org$') { $Log.Enqueue("  WARNING: catalog points to a non-Debian host: $host_") }
            $size = 0L
            try {
                $Log.Enqueue("  HEAD $($u.Url)   (size only, no download)")
                $head = Invoke-WebRequest -Uri $u.Url -Method Head
                $size = [long]($head.Headers['Content-Length'] | Select-Object -First 1)
            } catch { }
            [pscustomobject]@{
                Distro = 'Debian'; FileName = [IO.Path]::GetFileName(([uri]$u.Url).AbsolutePath); Size = $size; Url = $u.Url
                Sha256 = ("$($u.Sha256)" -replace '^0x', ''); ChecksumUrl = ''
                ChecksumSource = "SHA256 from Microsoft WSL catalog ($catalog)"
            }
        }
    }
}

$ScanDirectoryScript = {
    param($Shared, $Log, [hashtable]$Source)
    $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'

    $Log.Enqueue("$($Source.Label): reading the directory listings of $($Source.Root)")
    $Log.Enqueue("  GET  $($Source.Root)")
    $root = Invoke-WebRequest -Uri $Source.Root
    $versionDirs = @($root.Links.href | Where-Object { $_ -match $Source.VersionDir } | Sort-Object -Unique)

    foreach ($vd in $versionDirs) {
        foreach ($sub in $Source.SubPaths) {
            $dir = $Source.Root + ($sub -f $vd)
            $Shared.Status = "Scanning $($Source.Label): $dir"
            $Log.Enqueue("  GET  $dir")
            try { $listing = Invoke-WebRequest -Uri $dir }
            catch { $Log.Enqueue('    folder not found'); continue }

            $files = @($listing.Links.href | Where-Object {
                $_ -match $Source.FilePattern -and (-not $Source.Exclude -or $_ -notmatch $Source.Exclude) } | Sort-Object -Unique)
            if (-not $files) { $Log.Enqueue('    no .wsl images'); continue }

            foreach ($href in $files) {
                $url  = [uri]::new([uri]$dir, $href).AbsoluteUri
                $name = [IO.Path]::GetFileName([uri]::UnescapeDataString(([uri]$url).AbsolutePath))
                $size = 0L
                try {
                    $Log.Enqueue("  HEAD $url   (size only, no download)")
                    $head = Invoke-WebRequest -Uri $url -Method Head
                    $size = [long]($head.Headers['Content-Length'] | Select-Object -First 1)
                } catch { }
                [pscustomobject]@{
                    Distro = $Source.Distro; FileName = $name; Size = $size; Url = $url; Sha256 = ''
                    ChecksumUrl = [uri]::new([uri]$dir, $Source.ChecksumFile.Replace('{file}', $name)).AbsoluteUri; ChecksumSource = ''
                }
            }
        }
    }
}

# All registries in one background job; a failure in one source does not stop the others.
$ScanAllScript = [scriptblock]::Create(@"
param(`$Shared, `$Log, `$DirSources)
try   { & { $ScanAlmaScript } `$Shared `$Log }
catch { `$Log.Enqueue("ERROR scanning AlmaLinux: `$(`$_.Exception.GetBaseException().Message)") }
foreach (`$src in `$DirSources) {
    try   { & { $ScanDirectoryScript } `$Shared `$Log `$src }
    catch { `$Log.Enqueue("ERROR scanning `$(`$src.Label): `$(`$_.Exception.GetBaseException().Message)") }
}
try   { & { $ScanFedoraScript } `$Shared `$Log }
catch { `$Log.Enqueue("ERROR scanning Fedora: `$(`$_.Exception.GetBaseException().Message)") }
try   { & { $ScanDebianScript } `$Shared `$Log }
catch { `$Log.Enqueue("ERROR scanning Debian: `$(`$_.Exception.GetBaseException().Message)") }
"@)

$DownloadScript = {
    param($Shared, $Log, [object[]]$Items, [string]$ImageRoot)
    $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'

    $client = [System.Net.Http.HttpClient]::new()
    $client.Timeout = [TimeSpan]::FromHours(4)
    [void]$client.DefaultRequestHeaders.UserAgent.TryParseAdd('wsl-image-manager/1.0')
    $downloaded = 0; $i = 0
    try {
        foreach ($it in $Items) {
            $i++
            if ($Shared.Cancel) { break }
            $dir    = Join-Path $ImageRoot $it.Distro
            $target = Join-Path $dir $it.FileName
            $part   = "$target.part"
            New-Item -ItemType Directory -Force -Path $dir | Out-Null

            if ((Test-Path -LiteralPath $target) -and ($it.Size -le 0 -or (Get-Item -LiteralPath $target).Length -eq $it.Size)) {
                $Log.Enqueue("[$i/$($Items.Count)] already offline, skipped: $($it.FileName)")
                continue
            }

            try {
                $Log.Enqueue("[$i/$($Items.Count)] GET  $($it.Url)")
                $Shared.Percent = 0
                $resp = $client.GetAsync($it.Url, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
                try {
                    [void]$resp.EnsureSuccessStatusCode()
                    # be explicit when the server redirected us (GitHub serves release files from its download CDN)
                    $final = $resp.RequestMessage.RequestUri.AbsoluteUri
                    if ($final -ne $it.Url) { $Log.Enqueue("  redirected by server to: $final") }
                    $total = $resp.Content.Headers.ContentLength
                    if (-not $total) { $total = $it.Size }
                    $in  = $resp.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
                    $out = [IO.File]::Create($part)
                    try {
                        $buf = [byte[]]::new(1MB); $read = 0L
                        while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
                            if ($Shared.Cancel) { throw 'Download cancelled by user.' }
                            $out.Write($buf, 0, $n); $read += $n
                            if ($total -gt 0) {
                                $Shared.Percent = [int](100 * $read / $total)
                                $Shared.Status  = '[{0}/{1}] {2}: {3:N1} / {4:N1} MB' -f $i, $Items.Count, $it.FileName, ($read / 1MB), ($total / 1MB)
                            } else {
                                $Shared.Status  = '[{0}/{1}] {2}: {3:N1} MB' -f $i, $Items.Count, $it.FileName, ($read / 1MB)
                            }
                        }
                    } finally { $out.Dispose(); $in.Dispose() }
                } finally { $resp.Dispose() }

                # --- checksum verification ---
                $expected = $it.Sha256
                if (-not $expected -and $it.ChecksumUrl) {
                    try {
                        $Log.Enqueue("  GET  $($it.ChecksumUrl)")
                        $txt = $client.GetStringAsync($it.ChecksumUrl).GetAwaiter().GetResult()
                        $esc = [regex]::Escape($it.FileName)
                        if ($txt -match ('SHA256 \(' + $esc + '\) = ([0-9a-fA-F]{64})')) { $expected = $Matches[1] }            # Rocky/Fedora style
                        elseif ($txt -match ('(?m)^([0-9a-fA-F]{64}) [ *]?' + $esc + '\s*$')) { $expected = $Matches[1] }      # sha256sum style (Ubuntu)
                    } catch { $Log.Enqueue("  checksum file not available: $($_.Exception.GetBaseException().Message)") }
                }
                if ($expected) {
                    $Shared.Percent = -1; $Shared.Status = "Verifying SHA256 of $($it.FileName)..."
                    $actual = (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash
                    if ($actual -ne $expected) { throw "SHA256 mismatch for $($it.FileName) (expected $expected, got $actual)." }
                    $Log.Enqueue("  SHA256 verified: $($actual.ToLowerInvariant())")
                } else {
                    $Log.Enqueue('  no checksum published - file not verified.')
                }

                Move-Item -LiteralPath $part -Destination $target -Force
                $Log.Enqueue("  saved: $target")
                $downloaded++
            }
            catch {
                Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
                if ($Shared.Cancel) { $Log.Enqueue('Download cancelled.'); break }
                $Log.Enqueue("  ERROR: $($_.Exception.GetBaseException().Message)")
            }
        }
    } finally { $client.Dispose() }
    $downloaded
}

$ImportScript = {
    param($Shared, $Log, [string]$Name, [string]$Location, [string]$ImagePath, [string]$HostName)
    $ErrorActionPreference = 'Stop'
    New-Item -ItemType Directory -Force -Path $Location | Out-Null
    $Log.Enqueue("wsl --import $Name `"$Location`" - --version 2   (image streamed via stdin: $ImagePath)")

    # wsl.exe prints no percentage when its output is redirected, so the image is fed through
    # stdin ("-" = read from stdin) and progress is the share of the image WSL has consumed.
    $psi = [Diagnostics.ProcessStartInfo]::new('wsl.exe', [string[]]@('--import', $Name, $Location, '-', '--version', '2'))
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $proc   = [Diagnostics.Process]::Start($psi)
    $stdout = $proc.StandardOutput.ReadToEndAsync()
    $stderr = $proc.StandardError.ReadToEndAsync()
    $file   = [IO.File]::OpenRead($ImagePath)
    try {
        $stdin = $proc.StandardInput.BaseStream
        $buf = [byte[]]::new(1MB); $sent = 0L; $total = $file.Length
        $Shared.Percent = 0
        while (($n = $file.Read($buf, 0, $buf.Length)) -gt 0) {
            try { $stdin.Write($buf, 0, $n) } catch { break }   # wsl exited early -> exit code tells why
            $sent += $n
            $Shared.Percent = [int](100 * $sent / $total)
            $Shared.Status  = 'Importing {0}: {1}%  ({2:N0} / {3:N0} MB)' -f $Name, $Shared.Percent, ($sent / 1MB), ($total / 1MB)
        }
    } finally {
        $file.Dispose()
        try { $proc.StandardInput.Close() } catch { }
    }
    $Shared.Status = "Importing ${Name}: finalizing..."
    $proc.WaitForExit()
    $code = $proc.ExitCode
    $text = "$($stdout.Result)`n$($stderr.Result)".Trim()
    if ($text) { $Log.Enqueue($text) }
    if ($code -ne 0) {
        # WSL usually removes the folder itself on failure; remove it only if it is still there and empty
        if ((Test-Path -LiteralPath $Location) -and -not (Get-ChildItem -LiteralPath $Location -Force | Select-Object -First 1)) {
            Remove-Item -LiteralPath $Location -Force
        }
        throw "wsl --import failed (exit code $code)."
    }
    $Log.Enqueue("Created distribution '$Name' in $Location")

    # --- hostname: [network] hostname in /etc/wsl.conf (merged - images ship [boot] systemd=true) ---
    if ($HostName) {
        $Shared.Percent = -1; $Shared.Status = "Setting hostname '$HostName'..."
        # --exec: arguments go straight to the program, no extra shell parsing by wsl.exe
        $conf = (& wsl.exe -d $Name -u root --exec cat /etc/wsl.conf 2>$null) -join "`n"

        $lines = [System.Collections.Generic.List[string]]::new()
        if ($conf.Trim()) { $lines.AddRange([string[]]($conf -split "\r?\n")) }
        while ($lines.Count -and -not $lines[$lines.Count - 1].Trim()) { $lines.RemoveAt($lines.Count - 1) }
        $sec = -1
        for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^\s*\[network\]\s*$') { $sec = $i; break } }
        if ($sec -lt 0) {
            if ($lines.Count) { $lines.Add('') }
            $lines.Add('[network]'); $lines.Add("hostname = $HostName")
        } else {
            $end = $sec + 1
            while ($end -lt $lines.Count -and $lines[$end] -notmatch '^\s*\[') { $end++ }
            $found = $false
            for ($j = $sec + 1; $j -lt $end; $j++) { if ($lines[$j] -match '^\s*hostname\s*=') { $lines[$j] = "hostname = $HostName"; $found = $true } }
            if (-not $found) { $lines.Insert($sec + 1, "hostname = $HostName") }
        }
        $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($lines -join "`n") + "`n"))
        # /etc/hostname too, so systemd agrees with WSL on the name
        $out = & wsl.exe -d $Name -u root --exec sh -c "echo $b64 | base64 -d > /etc/wsl.conf && echo $HostName > /etc/hostname" 2>&1
        if ($LASTEXITCODE -ne 0) {
            $Log.Enqueue("WARNING: could not set hostname: $(($out -join ' ').Trim())")
        } else {
            # the hostname is applied at boot: restart the distribution once and verify
            & wsl.exe --terminate $Name 2>&1 | Out-Null
            $actual = ((& wsl.exe -d $Name --exec cat /proc/sys/kernel/hostname 2>$null) -join '').Trim()
            & wsl.exe --terminate $Name 2>&1 | Out-Null
            if ($actual -eq $HostName) { $Log.Enqueue("Hostname set: $actual") }
            else { $Log.Enqueue("WARNING: hostname is '$actual', expected '$HostName'") }
        }
    }
}

$UnregisterScript = {
    param($Shared, $Log, [string]$Name, [string]$Location, [string]$InstallRoot)
    $Log.Enqueue("wsl --unregister $Name")
    $out  = & wsl.exe --unregister $Name 2>&1
    $code = $LASTEXITCODE
    $text = ($out -join "`n").Trim()
    if ($text) { $Log.Enqueue($text) }
    if ($code -ne 0) { throw "wsl --unregister failed (exit code $code)." }

    # tidy up the (now empty) host folder: only inside the current Projects folder, or a folder named exactly
    # like the distribution (a project created under a previously configured Projects folder)
    if ($Location -and (Test-Path -LiteralPath $Location)) {
        $full = [IO.Path]::GetFullPath($Location)
        $root = [IO.Path]::GetFullPath($InstallRoot).TrimEnd('\') + '\'
        if ($full.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) -or (Split-Path -Leaf $full) -eq $Name) {
            if (-not (Get-ChildItem -LiteralPath $full -Force | Select-Object -First 1)) {
                Remove-Item -LiteralPath $full -Force
                $Log.Enqueue("Removed empty folder $full")
            } else {
                $Log.Enqueue("Folder $full is not empty - left in place.")
            }
        }
    }
}
#endregion

#region ---------- Helpers ---------------------------------------------------------------------
function Format-Size([double]$Bytes) {
    if ($Bytes -le 0) { return '?' }
    if ($Bytes -ge 1GB) { return '{0:N2} GB' -f ($Bytes / 1GB) }
    '{0:N1} MB' -f ($Bytes / 1MB)
}

function Write-Log([string]$Message) {
    $txtLog.AppendText(('[{0:HH:mm:ss}] {1}' -f (Get-Date), ($Message -replace '\r?\n', "`r`n")) + "`r`n")
}

function Receive-LogQueue {
    $line = $null
    while ($LogQueue.TryDequeue([ref]$line)) { Write-Log $line }
}

function Show-Message([string]$Text, [string]$Icon = 'Information') {
    [void][Windows.Forms.MessageBox]::Show($form, $Text, 'WSL2 Image Manager', 'OK', $Icon)
}

function Test-ProjectName([string]$Name, [string[]]$ExistingDistros) {
    <# The project name is used as-is (no conversion) for:
         hostname      <name>                    -> must be a valid RFC 1123 host label
         distribution  <name>-<yyyyMMddHH>
         folder        <InstallRoot>\<name>-<yyyyMMddHH>
       Returns every rule with its pass/fail state, plus a detailed message for the first bad character. #>
    $full     = '{0}-{1}' -f $Name, (Get-Date -Format 'yyyyMMddHH')
    $location = Join-Path $InstallRoot $full

    $detail = ''
    for ($i = 0; $i -lt $Name.Length; $i++) {
        $ch = [string]$Name[$i]
        if ($ch -cnotmatch '^[a-z0-9-]$') {
            $why = if ($ch -cmatch '^[A-Z]$') { 'uppercase is not allowed, type it in lowercase' }
                   elseif ($ch -eq ' ')       { 'spaces are not allowed, use a hyphen (-)' }
                   elseif ($ch -in '_', '.')  { "'$ch' is not allowed in a hostname, use a hyphen (-)" }
                   else                       { 'this character is not allowed' }
            $detail = "Character '$ch' at position $($i + 1): $why."
            break
        }
    }

    $hasName = $Name.Length -gt 0
    $taken   = $hasName -and (($ExistingDistros -contains $full) -or (Test-Path -LiteralPath $location))
    $rules = @(
        [pscustomobject]@{ Ok = $hasName -and $Name.Length -le 63;   Text = "1 to 63 characters long  (currently $($Name.Length))" }
        [pscustomobject]@{ Ok = $hasName -and -not $detail;          Text = 'Only lowercase letters a-z, digits 0-9 and hyphen (-)' }
        [pscustomobject]@{ Ok = $Name -cmatch '^[a-z0-9]';           Text = 'Starts with a letter or digit (not a hyphen)' }
        [pscustomobject]@{ Ok = $Name -cmatch '[a-z0-9]$';           Text = 'Ends with a letter or digit (not a hyphen)' }
        [pscustomobject]@{ Ok = $hasName -and -not $taken;           Text = ($hasName ? "Distribution '$full' and its folder do not exist yet" : 'Distribution <name>-yyyyMMddHH and its folder do not exist yet') }
    )
    [pscustomobject]@{
        Valid    = -not ($rules | Where-Object { -not $_.Ok })
        Rules    = $rules
        Detail   = $detail
        FullName = $full
        Location = $location
    }
}

function Get-WslProblem {
    # Returns a message when this PC cannot create distributions from .wsl images, or nothing when all is well.
    # Windows 11 normally passes; Windows 10 may have no WSL, or only the old version built into Windows, which
    # does not know "--version" and has no systemd support.
    $build = [Environment]::OSVersion.Version.Build
    if ($build -lt 19044) {
        return "Windows build $build is too old. Windows 10 21H2 (build 19044) or newer is required - run Windows Update."
    }
    if (-not (Get-Command wsl.exe -CommandType Application -ErrorAction SilentlyContinue)) {
        return "WSL is not installed. Run this in a terminal opened as administrator, then restart Windows:`n`n    wsl --install --no-distribution`n`n" +
               "If the wsl command does not exist, install WSL from https://github.com/microsoft/WSL/releases"
    }
    $null = & wsl.exe --version 2>&1
    if ($LASTEXITCODE -ne 0) {
        return "The Microsoft Store version of WSL is required, but this PC has no WSL or only the old version built into Windows.`n`n" +
               "Install all Windows updates, then run this in a terminal opened as administrator:`n`n    wsl --update`n`n" +
               "If that does not help, install WSL from https://github.com/microsoft/WSL/releases"
    }
}

function Get-WslDistributions {
    if (-not (Get-Command wsl.exe -CommandType Application -ErrorAction SilentlyContinue)) {
        return [pscustomobject]@{ Raw = 'wsl.exe not found - WSL is not installed.'; ExitCode = -1; Items = @() }
    }
    # the old WSL built into Windows 10 ignores WSL_UTF8 and prints UTF-16: drop the NUL characters that leaves behind
    $raw  = ((& wsl.exe --list --verbose 2>&1) -join "`n").Replace("`0", '').Trim()
    $code = $LASTEXITCODE

    # install locations come from the registry; "last used" = last write time of the distro's virtual disk,
    # which WSL updates whenever the distribution runs
    $locations = @{}; $lastUsed = @{}; $diskUsed = @{}
    Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' -ErrorAction SilentlyContinue | ForEach-Object {
        $p = Get-ItemProperty -LiteralPath $_.PSPath
        if ($p.DistributionName -and $p.BasePath) {
            $base = $p.BasePath -replace '^\\\\\?\\', ''
            $locations[$p.DistributionName] = $base
            $vhd = Get-Item -LiteralPath (Join-Path $base ($p.VhdFileName ?? 'ext4.vhdx')) -Force -ErrorAction SilentlyContinue
            if ($vhd) {
                $lastUsed[$p.DistributionName] = $vhd.LastWriteTime
                # disk used = space the virtual disk really occupies on the Windows drive
                $alloc = [WslGuiNative]::GetAllocatedSize($vhd.FullName)
                $diskUsed[$p.DistributionName] = ($alloc -ge 0) ? $alloc : $vhd.Length
            }
        }
    }

    $items = foreach ($line in ($raw -split "\r?\n")) {
        if ($line -match '^\s*(?<def>\*)?\s*(?<name>\S+)\s+(?<state>\S+)\s+(?<ver>\d+)\s*$') {
            [pscustomobject]@{
                Default  = [bool]$Matches.def
                Name     = $Matches.name
                State    = $Matches.state
                Version  = $Matches.ver
                Location = $locations[$Matches.name]
                LastUsed = $lastUsed[$Matches.name]      # [datetime] or $null
                DiskUsed = $diskUsed[$Matches.name]      # [long] bytes or $null
            }
        }
    }
    [pscustomobject]@{ Raw = $raw; ExitCode = $code; Items = @($items) }
}

function Open-DistroTerminal([string]$Name) {
    # Starts the distribution (if stopped) and opens a shell in its home directory, in a new window:
    # Windows Terminal when installed (optional on Windows 10), otherwise the classic console.
    if (Get-Command wt.exe -CommandType Application -ErrorAction SilentlyContinue) {
        Start-Process wt.exe -ArgumentList "-w new new-tab --title `"$Name`" wsl.exe -d $Name --cd ~"
    } else {
        Start-Process wsl.exe -ArgumentList "-d $Name --cd ~"
    }
    Write-Log "Opened terminal for '$Name'"
    # refresh the list shortly after, so the State column shows it running
    $refreshTimer = [Windows.Forms.Timer]@{ Interval = 3000 }
    $refreshTimer.Add_Tick({ $this.Stop(); $this.Dispose(); Update-WslList })
    $refreshTimer.Start()
}

function Get-SelectedTag([Windows.Forms.ListView]$ListView) {
    if ($ListView.SelectedItems.Count -gt 0) { $ListView.SelectedItems[0].Tag }
}

function Get-OfflineImages {
    if (-not (Test-Path -LiteralPath $ImageRoot)) { return @() }
    Get-ChildItem -LiteralPath $ImageRoot -Recurse -File -Filter '*.wsl' | Sort-Object { $_.Directory.Name }, Name | ForEach-Object {
        $info = ConvertFrom-ImageFileName $_.Name
        [pscustomobject]@{
            Distro = $_.Directory.Name; Version = $info.Version; Build = $info.Build; Arch = $info.Arch
            FileName = $_.Name; Size = $_.Length; Modified = $_.LastWriteTime; Path = $_.FullName
        }
    }
}

function ConvertFrom-ImageFileName([string]$FileName) {
    # Version / build / architecture from the vendors' file names (the one place that knows them):
    #   AlmaLinux-10.3_x64_20261116.0.wsl            Rocky-9-WSL-Base-9.9-20261112.0.x86_64.wsl
    #   ubuntu-24.04.5-wsl-amd64.wsl                 Fedora-WSL-Base-45-1.4.x86_64.wsl
    #   Debian_WSL_AMD64_v1.26.0.0.wsl   (Debian: only the WSL packaging version is in the name, no release number)
    $patterns = @(
        '^Debian_WSL_(?<arch>AMD64|ARM64)_v(?<build>[\d.]+)\.wsl$'
        '^AlmaLinux-(?<ver>.+?)_(?<arch>x64_v2|x64|ARM64)_(?<build>[\d.]+)\.wsl$'
        '^Rocky-\d+-WSL-\w+-(?<ver>[\d.]+)-(?<build>[\d.]+)\.(?<arch>[^.]+)\.wsl$'
        '^ubuntu-(?<ver>\d+\.\d+(?:\.\d+)?)-wsl-(?<arch>amd64|arm64)\.wsl$'
        '^Fedora-WSL-Base-(?<ver>\d+)-(?<build>[\d.]+)\.(?<arch>x86_64|aarch64)\.wsl$'
    )
    foreach ($pat in $patterns) {
        if ($FileName -match $pat) {
            $arch = switch ($Matches.arch) {      # normalise vendor spellings (switch is case-insensitive)
                'x64'    { 'x86_64' }    'amd64' { 'x86_64' }    'x64_v2' { 'x86_64_v2' }
                'arm64'  { 'aarch64' }   default { $Matches.arch }
            }
            # Debian has no version in the name: the catalog always carries current stable
            return [pscustomobject]@{ Version = $Matches['ver'] ?? 'stable'; Build = "$($Matches['build'])"; Arch = $arch }
        }
    }
    [pscustomobject]@{ Version = ''; Build = ''; Arch = 'unknown' }
}

# Release version ("major.minor") from an image URL, used for the version buttons:
#   26.10 26.04 24.04 20.04 (Ubuntu), 10.3 9.9 8.10 (AlmaLinux, Rocky Linux).
# It is the first "N.N" directly after a hyphen and followed by "_", "-" or a ".N-" point release, so build stamps
# (20261112.0), Fedora's package number (1.4) and Debian's "v1.26" are not taken. Fedora, Debian and AlmaLinux
# Kitten have no such version; they are listed under "Other".
$MajorVersionPattern = '(?<=-)(?<major>\d{1,2}\.\d{1,2})(?=[_-]|\.\d+-)'
function Get-MajorVersion([string]$Url) { if ($Url -match $MajorVersionPattern) { $Matches.major } }

function Get-NaturalSortKey([string]$Text) {
    # "9.9" -> "00000009.00000009" so that text sorting orders numbers naturally (9.9 < 10.3); done in C# for speed
    [WslGuiNative]::NaturalKey($Text)
}
#endregion

#region ---------- CPU compatibility -----------------------------------------------------------
function Get-CpuLevel {
    <# Returns the CPU family and x86-64 micro-architecture level (1..3) using .NET hardware intrinsics.
       v2 = SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT    v3 = v2 + AVX, AVX2, BMI1, BMI2, FMA, LZCNT #>
    $os = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture   # real OS arch, even if pwsh runs emulated
    if ($os -eq 'Arm64') { return [pscustomobject]@{ Family = 'aarch64'; Level = 0; Text = 'ARM64 (aarch64)' } }
    $v2 = [Runtime.Intrinsics.X86.Sse3]::IsSupported -and [Runtime.Intrinsics.X86.Ssse3]::IsSupported -and
          [Runtime.Intrinsics.X86.Sse41]::IsSupported -and [Runtime.Intrinsics.X86.Sse42]::IsSupported -and
          [Runtime.Intrinsics.X86.Popcnt]::IsSupported
    $v3 = $v2 -and [Runtime.Intrinsics.X86.Avx]::IsSupported -and [Runtime.Intrinsics.X86.Avx2]::IsSupported -and
          [Runtime.Intrinsics.X86.Bmi1]::IsSupported -and [Runtime.Intrinsics.X86.Bmi2]::IsSupported -and
          [Runtime.Intrinsics.X86.Fma]::IsSupported -and [Runtime.Intrinsics.X86.Lzcnt]::IsSupported
    $level = $v3 ? 3 : ($v2 ? 2 : 1)
    [pscustomobject]@{ Family = 'x86_64'; Level = $level; Text = "x86-64-v$level" }
}

function Get-ImageRequirement([string]$Distro, [string]$Arch, [string]$Version) {
    # Enterprise Linux (AlmaLinux, Rocky Linux): EL10 plain x86_64 builds need x86-64-v3, EL9 needs v2, EL8 baseline.
    #   AlmaLinux "x86_64_v2" builds exist for CPUs without AVX2.
    # Ubuntu and Fedora x86_64 images target the baseline (any 64-bit x86 CPU).
    $major = ($Version -match '(\d+)') ? [int]$Matches[1] : 0
    switch ($Arch) {
        'aarch64'   { return [pscustomobject]@{ Family = 'aarch64'; Level = 0 } }
        'x86_64_v2' { return [pscustomobject]@{ Family = 'x86_64'; Level = 2 } }
        'x86_64' {
            $level = if ($Distro -in 'AlmaLinux', 'RockyLinux') { ($major -ge 10) ? 3 : (($major -eq 9) ? 2 : 1) } else { 1 }
            return [pscustomobject]@{ Family = 'x86_64'; Level = $level }
        }
    }
    [pscustomobject]@{ Family = 'unknown'; Level = 0 }
}

function Add-CpuFit([object[]]$Items) {
    # Adds CpuFit = Recommended | Compatible | Needs x86-64-vN | Other CPU architecture.
    # "Recommended" = the most optimised build this CPU can run, per distro/version/build.
    foreach ($it in $Items) {
        $req = Get-ImageRequirement $it.Distro $it.Arch $it.Version
        $fit = if ($req.Family -ne $Cpu.Family) { 'Other CPU architecture' }
               elseif ($Cpu.Level -ge $req.Level) { 'Compatible' }
               else { "Needs x86-64-v$($req.Level)" }
        if ($it.PSObject.Properties['CpuFit']) { $it.CpuFit = $fit; $it.ReqLevel = $req.Level }      # fast path
        else {
            $it | Add-Member -NotePropertyName CpuFit   -NotePropertyValue $fit       -Force
            $it | Add-Member -NotePropertyName ReqLevel -NotePropertyValue $req.Level -Force
        }
    }
    foreach ($g in @($Items | Where-Object CpuFit -eq 'Compatible') | Group-Object Distro, Version, Build) {
        ($g.Group | Sort-Object ReqLevel -Descending | Select-Object -First 1).CpuFit = 'Recommended'
    }
}

function Set-FitStyle([Windows.Forms.ListViewItem]$Item, [string]$Fit) {
    if ($Fit -eq 'Recommended') { $Item.Font = $BoldFont }
    elseif ($Fit -ne 'Compatible') { $Item.ForeColor = [Drawing.Color]::Gray }
}

$Cpu = Get-CpuLevel
#endregion

#region ---------- Background task runner ------------------------------------------------------
function Start-Background {
    param(
        [string]$Title,
        [scriptblock]$Script,
        [hashtable]$Params = @{},
        [scriptblock]$OnComplete,
        $Context,
        [switch]$Cancellable,     # Cancel button enabled
        [switch]$StopOnCancel     # Cancel stops the pipeline (otherwise the script polls $Shared.Cancel)
    )
    if ($script:Task) { Show-Message 'Another operation is still running.' 'Warning'; return }

    $Shared.Percent = -1; $Shared.Status = $Title; $Shared.Cancel = $false
    Write-Log $Title

    $ps = [powershell]::Create()
    [void]$ps.AddScript($Script.ToString())
    [void]$ps.AddParameter('Shared', $Shared)
    [void]$ps.AddParameter('Log', $LogQueue)
    foreach ($k in $Params.Keys) { [void]$ps.AddParameter($k, $Params[$k]) }

    $script:Task = [pscustomobject]@{
        PS = $ps; Handle = $ps.BeginInvoke(); OnComplete = $OnComplete; Context = $Context; Cancellable = [bool]$Cancellable; StopOnCancel = [bool]$StopOnCancel
    }
    Set-Busy $true
}

function Complete-Background {
    $t = $script:Task; $script:Task = $null
    $result = $null; $failed = $false
    try { $result = $t.PS.EndInvoke($t.Handle) }
    catch { $failed = $true; Write-Log "ERROR: $($_.Exception.GetBaseException().Message)" }
    if (-not $failed) { foreach ($e in $t.PS.Streams.Error) { Write-Log "ERROR: $e" } }
    $t.PS.Dispose()
    Receive-LogQueue
    Set-Busy $false
    if ($t.OnComplete) {
        try { & $t.OnComplete $result $t.Context $failed } catch { Write-Log "ERROR: $_" }
    }
}

function Set-Busy([bool]$Busy) {
    foreach ($b in $script:ActionButtons) { $b.Enabled = -not $Busy }
    $btnCancel.Enabled = $Busy -and $script:Task -and $script:Task.Cancellable
    if (-not $Busy) {
        $progress.Style = 'Continuous'; $progress.Value = 0; $statusLabel.Text = 'Ready'
    }
}
#endregion

#region ---------- List refreshers ---------------------------------------------------------------
#region ---------- Registry cache and version buttons ----------------------------------------------
function Set-OnlineItems([object[]]$Items) {
    # Builds full records from raw scanner/cache records (parsed fields and sort keys computed once),
    # sorts them, and refreshes buttons and list.
    $records = foreach ($it in $Items) {
        $info = ConvertFrom-ImageFileName $it.FileName
        [pscustomobject]@{
            Distro = $it.Distro; FileName = $it.FileName; Url = $it.Url; Size = [long]$it.Size
            Sha256 = $it.Sha256; ChecksumUrl = $it.ChecksumUrl; ChecksumSource = $it.ChecksumSource
            Version = $info.Version; Build = $info.Build; Arch = $info.Arch; MajorVersion = Get-MajorVersion $it.Url
            VersionKey = [WslGuiNative]::NaturalKey($info.Version); BuildKey = [WslGuiNative]::NaturalKey($info.Build)
            CpuFit = $null; ReqLevel = 0                                       # filled by Add-CpuFit
        }
    }
    # default order: distro, newest version first, newest build first
    $script:OnlineItems = @($records | Sort-Object Distro, @{ Expression = 'VersionKey'; Descending = $true },
                                                         @{ Expression = 'BuildKey'; Descending = $true }, Arch)
    Update-VersionButtons
    Update-OnlineList
}

function Save-RegistryCache([object[]]$Items) {
    # only the scanner's own fields are stored; everything else is derived again when loading
    $data = [ordered]@{
        ScannedAt = (Get-Date).ToString('o')
        Items     = @($Items | Select-Object Distro, FileName, Url, Size, Sha256, ChecksumUrl, ChecksumSource)
    }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $RegistryCachePath) | Out-Null
    $data | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $RegistryCachePath -Encoding utf8
    $script:CacheDate = Get-Date
    Write-Log "Registry cache saved: $RegistryCachePath ($($Items.Count) URLs)"
}

function Import-RegistryCache {
    # Returns $true when cached URLs were loaded.
    if (-not (Test-Path -LiteralPath $RegistryCachePath)) { Write-Log "No registry cache yet ($RegistryCachePath)."; return $false }
    try { $data = Get-Content -LiteralPath $RegistryCachePath -Raw | ConvertFrom-Json }
    catch { Write-Log "Registry cache unreadable, ignored: $($_.Exception.Message)"; return $false }
    $script:CacheDate = [datetime]$data.ScannedAt
    Set-OnlineItems @($data.Items)
    Write-Log "Loaded $(@($data.Items).Count) image URLs from the registry cache (scanned $(Format-LastUsed $script:CacheDate))."
    $true
}

function Update-CacheLabel {
    if (-not $script:CacheDate) {
        $lblCache.Text = 'Registry cache: empty - scanning...'; $lblCache.ForeColor = [Drawing.Color]::Firebrick; return
    }
    $old = ((Get-Date) - $script:CacheDate).TotalDays -ge $CacheMaxAgeDays
    $lblCache.Text = "Registry data from $(Format-LastUsed $script:CacheDate)" + ($old ? " - older than $CacheMaxAgeDays days, please scan" : '')
    $lblCache.ForeColor = $old ? [Drawing.Color]::DarkOrange : [Drawing.SystemColors]::ControlText
}

function Update-VersionButtons {
    # One button per release version found in the URLs (AlmaLinux and Rocky share e.g. 9.9), plus All and Other.
    $tbVersions.SuspendLayout()
    foreach ($c in @($tbVersions.Controls)) { $c.Dispose() }
    $tbVersions.Controls.Add((New-ToolbarLabel 'Versions:'))
    $groups = @($script:OnlineItems | Where-Object MajorVersion | Group-Object MajorVersion |
                Sort-Object { [WslGuiNative]::NaturalKey($_.Name) } -Descending)
    $other  = @($script:OnlineItems | Where-Object { -not $_.MajorVersion }).Count
    $defs   = @(@{ Key = ''; Text = "All ($(@($script:OnlineItems).Count))" }) +
              @($groups | ForEach-Object { @{ Key = $_.Name; Text = "$($_.Name) ($($_.Count))" } })
    if ($other) { $defs += @{ Key = '(other)'; Text = "Other ($other)" } }
    if ($script:VersionFilter -notin $defs.Key) { $script:VersionFilter = '' }
    foreach ($d in $defs) {
        $b = [Windows.Forms.Button]@{ Text = $d.Text; Tag = $d.Key; AutoSize = $true; Margin = (Pad 2 3 2 3) }
        $b.Add_Click({
            # click selects a version; clicking the selected one again shows all
            $script:VersionFilter = ($script:VersionFilter -eq $this.Tag) ? '' : $this.Tag
            Set-VersionButtonStyle
            Update-OnlineList
        })
        $tbVersions.Controls.Add($b)
    }
    Set-VersionButtonStyle
    $tbVersions.ResumeLayout()
}

function Set-VersionButtonStyle {
    foreach ($b in $tbVersions.Controls) {
        if ($b -isnot [Windows.Forms.Button]) { continue }
        $active = $b.Tag -eq $script:VersionFilter
        $b.UseVisualStyleBackColor = -not $active
        $b.BackColor = $active ? [Drawing.Color]::SteelBlue : [Drawing.SystemColors]::Control
        $b.ForeColor = $active ? [Drawing.Color]::White     : [Drawing.SystemColors]::ControlText
    }
}
#endregion

function Update-OnlineList {
    # keep the user's selection across refreshes / filter keystrokes
    $selectedUrls = @($lvOnline.SelectedItems | ForEach-Object { $_.Tag.Url })
    $lvOnline.BeginUpdate()
    $lvOnline.Items.Clear()
    Add-CpuFit $script:OnlineItems           # computed on the full list, so "Recommended" does not depend on the filter
    # which images are already offline: one folder read instead of a file check per row
    $offlineFiles = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    if (Test-Path -LiteralPath $ImageRoot) {
        foreach ($f in Get-ChildItem -LiteralPath $ImageRoot -Recurse -File -Filter '*.wsl') { [void]$offlineFiles.Add("$($f.Directory.Name)\$($f.Name)") }
    }
    $shown = 0
    foreach ($it in $script:OnlineItems) {
        # version button: one release version, or "Other" = images without a major.minor version
        if ($script:VersionFilter -eq '(other)') { if ($it.MajorVersion) { continue } }
        elseif ($script:VersionFilter -and $it.MajorVersion -ne $script:VersionFilter) { continue }
        $shown++
        $offline = $offlineFiles.Contains("$($it.Distro)\$($it.FileName)")
        # first column = the exact URL that a click downloads (shown raw, 1:1)
        $checksum = if ($it.ChecksumUrl) { $it.ChecksumUrl }
                    elseif ($it.Sha256)  { $it.ChecksumSource }
                    else                 { 'none published - file will not be verified' }
        $li = [Windows.Forms.ListViewItem]::new([string[]]@(
            $it.Url, $checksum, $it.Distro, $it.Version, $it.Build, $it.Arch, $it.CpuFit, (Format-Size $it.Size), ($offline ? 'Yes' : 'No')))
        $li.Tag = $it
        $li.ToolTipText = ($offline ? "Already offline.`n`n" : "Click the URL to download:`n") + "$($it.Url)`n`nChecksum:`n$checksum"
        $li.SubItems[7].Tag = [long]$it.Size
        if ($offline) { $li.ForeColor = [Drawing.Color]::ForestGreen }
        Set-FitStyle $li $it.CpuFit
        # row style on every cell, then the URL cell styled as a link (underlined; blue unless the row is green/grey)
        $rowColor = $li.ForeColor; $rowBold = $li.Font.Bold
        $li.UseItemStyleForSubItems = $false
        foreach ($cell in $li.SubItems) { $cell.ForeColor = $rowColor; $cell.Font = $rowBold ? $BoldFont : $lvOnline.Font }
        $li.SubItems[0].Font = $rowBold ? $BoldLinkFont : $LinkFont
        if ($rowColor -eq $lvOnline.ForeColor) { $li.SubItems[0].ForeColor = [Drawing.Color]::FromArgb(0, 102, 204) }
        if ($selectedUrls -contains $it.Url) { $li.Selected = $true }
        [void]$lvOnline.Items.Add($li)
    }
    Complete-ListUpdate $lvOnline
    $total = @($script:OnlineItems).Count
    $lblCount.Text = if (-not $total) { '' } elseif ($script:VersionFilter) { "showing $shown of $total" } else { "$total images" }
}

function Start-RegistryScan {
    Start-Background -Title 'Scanning AlmaLinux, Rocky Linux, Ubuntu, Fedora and Debian registries...' -Script $ScanAllScript `
        -Params @{ DirSources = $DirectorySources } -Cancellable -StopOnCancel -OnComplete {
        param($result, $ctx, $failed)
        if ($failed) { return }
        $found = @($result | Where-Object { $_ })
        if (-not $found) { Write-Log 'Scan returned no images (offline?) - registry cache left unchanged.'; return }
        foreach ($g in $found | Group-Object Distro) { Write-Log "$($g.Name): found $($g.Count) .wsl image(s)." }
        # a vendor that failed this time keeps its previously cached URLs instead of disappearing
        $kept = @($script:OnlineItems | Where-Object { $_.Distro -notin $found.Distro })
        foreach ($g in $kept | Group-Object Distro) { Write-Log "$($g.Name): no results this scan - keeping $($g.Count) cached URL(s)." }
        $all = @($found) + $kept
        Set-OnlineItems $all
        Save-RegistryCache $all
        Update-CacheLabel
    }
}

function Start-ImageDownload([object]$Item) {
    # Triggered by a single click on a URL.
    if ($Item.CpuFit -notin 'Recommended', 'Compatible') {
        $q = "$($Item.FileName)`n`nThis build will not run on this PC ($($Item.CpuFit)). Download it anyway?"
        if ([Windows.Forms.MessageBox]::Show($form, $q, 'WSL2 Image Manager', 'YesNo', 'Question') -ne 'Yes') { return }
    }
    Start-Background -Title "Downloading $($Item.FileName) to $ImageRoot ..." -Script $DownloadScript `
        -Params @{ Items = @($Item); ImageRoot = $ImageRoot } -Cancellable -OnComplete {
            param($result, $ctx, $failed)
            if (-not $failed) { Write-Log "Download finished: $(@($result)[-1]) new file(s)." }
            Update-OnlineList; Update-OfflineList
        }
}

function Complete-ListUpdate([Windows.Forms.ListView]$ListView) {
    if ($ListView.ListViewItemSorter) { $ListView.Sort() }   # keep the user's chosen sort after a refresh
    $ListView.EndUpdate()
}

function Format-LastUsed($When) {
    if (-not $When) { return 'unknown' }
    $days = ((Get-Date).Date - $When.Date).Days
    $ago  = switch ($days) { 0 { 'today' } 1 { 'yesterday' } { $_ -ge 2 } { "$days days ago" } default { '' } }
    '{0:yyyy-MM-dd HH:mm}  ({1})' -f $When, $ago
}

function Update-OfflineList {
    $lvOffline.BeginUpdate()
    $lvOffline.Items.Clear()
    $images = @(Get-OfflineImages)
    Add-CpuFit $images
    foreach ($img in $images) {
        $li = [Windows.Forms.ListViewItem]::new([string[]]@(
            $img.Distro, $img.FileName, $img.Arch, $img.CpuFit, (Format-Size $img.Size), $img.Modified.ToString('yyyy-MM-dd HH:mm'), $img.Path))
        $li.Tag = $img
        $li.SubItems[4].Tag = [long]$img.Size
        $li.SubItems[5].Tag = $img.Modified
        Set-FitStyle $li $img.CpuFit
        [void]$lvOffline.Items.Add($li)
    }
    Complete-ListUpdate $lvOffline
}

function Update-WslList {
    $r = Get-WslDistributions
    Write-Log ("wsl --list --verbose`n" + $r.Raw)
    $lvWsl.BeginUpdate()
    $lvWsl.Items.Clear()
    foreach ($d in $r.Items) {
        $li = [Windows.Forms.ListViewItem]::new([string[]]@(
            ($d.Default ? '*' : ''), $d.Name, $d.State, $d.Version,
            (($d.State -eq 'Running') ? 'running now' : (Format-LastUsed $d.LastUsed)),
            (($null -ne $d.DiskUsed) ? (Format-Size $d.DiskUsed) : 'unknown'), "$($d.Location)"))
        $li.Tag = $d
        if ($d.State -eq 'Running') { $li.SubItems[4].Tag = [datetime]::MaxValue }
        elseif ($d.LastUsed)        { $li.SubItems[4].Tag = $d.LastUsed }
        if ($null -ne $d.DiskUsed)  { $li.SubItems[5].Tag = [long]$d.DiskUsed }
        if ($d.State -eq 'Running') { $li.ForeColor = [Drawing.Color]::ForestGreen }
        [void]$lvWsl.Items.Add($li)
    }
    Complete-ListUpdate $lvWsl
    $sum = ($r.Items | Where-Object { $null -ne $_.DiskUsed } | Measure-Object DiskUsed -Sum).Sum
    $lblWslTotal.Text = "$(@($r.Items).Count) distributions, $(Format-Size $sum) on disk in total"
}
#endregion

#region ---------- Project-name dialog ---------------------------------------------------------
function Show-ProjectDialog([object]$Image) {
    $dlg = [Windows.Forms.Form]@{
        Text = 'Create WSL2 distribution'; AutoScaleMode = 'None'; FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; MinimizeBox = $false
        StartPosition = 'CenterParent'; ClientSize = (Sz 520 356); Font = $form.Font; ShowInTaskbar = $false
    }
    $existing = @((Get-WslDistributions).Items.Name)       # read once; checked on every keystroke

    $lblImg    = [Windows.Forms.Label]@{ Text = "Base image:  $($Image.Distro) \ $($Image.FileName)"; Location = (Pt 12 12); Size = (Sz 496 20); AutoEllipsis = $true }
    $lblName   = [Windows.Forms.Label]@{ Text = 'Project name  (used as-is as the Linux hostname):'; Location = (Pt 12 40); AutoSize = $true }
    $txtName   = [Windows.Forms.TextBox]@{ Location = (Pt 12 60); Width = (Px 496); MaxLength = 63 }
    $lblDetail = [Windows.Forms.Label]@{ Location = (Pt 12 88); Size = (Sz 496 20); ForeColor = [Drawing.Color]::Firebrick }
    $lblRules  = [Windows.Forms.Label]@{ Text = 'Naming rules (RFC 1123 hostname):'; Location = (Pt 12 112); AutoSize = $true; Font = $BoldFont }
    $ruleLabels = for ($i = 0; $i -lt 5; $i++) {
        [Windows.Forms.Label]@{ Location = (Pt 20 (134 + 22 * $i)); Size = (Sz 488 20) }
    }
    $lblPrev   = [Windows.Forms.Label]@{ Location = (Pt 12 252); Size = (Sz 496 60); ForeColor = [Drawing.Color]::DimGray }
    $btnOk     = [Windows.Forms.Button]@{ Text = 'Create'; Location = (Pt 344 320); Width = (Px 80); DialogResult = 'OK' }
    $btnNo     = [Windows.Forms.Button]@{ Text = 'Cancel'; Location = (Pt 428 320); Width = (Px 80); DialogResult = 'Cancel' }
    $dlg.Controls.AddRange(@($lblImg, $lblName, $txtName, $lblDetail, $lblRules) + @($ruleLabels) + @($lblPrev, $btnOk, $btnNo))
    $dlg.AcceptButton = $btnOk; $dlg.CancelButton = $btnNo

    $okMark = [char]0x2713; $badMark = [char]0x2717; $idleMark = [char]0x2022   # check / cross / bullet
    $validate = {
        $name  = $txtName.Text
        $check = Test-ProjectName $name $existing
        for ($i = 0; $i -lt $check.Rules.Count; $i++) {
            $rule = $check.Rules[$i]
            if (-not $name)  { $ruleLabels[$i].Text = "$idleMark  $($rule.Text)"; $ruleLabels[$i].ForeColor = [Drawing.Color]::DimGray }
            elseif ($rule.Ok) { $ruleLabels[$i].Text = "$okMark  $($rule.Text)";   $ruleLabels[$i].ForeColor = [Drawing.Color]::ForestGreen }
            else              { $ruleLabels[$i].Text = "$badMark  $($rule.Text)";  $ruleLabels[$i].ForeColor = [Drawing.Color]::Firebrick }
        }
        $lblDetail.Text    = $check.Detail
        $txtName.BackColor = ($name -and -not $check.Valid) ? [Drawing.Color]::MistyRose : [Drawing.SystemColors]::Window
        $lblPrev.Text      = $check.Valid ? "Hostname:       $name`nDistribution:  $($check.FullName)`nLocation:       $($check.Location)" : ''
        $btnOk.Enabled     = $check.Valid
    }
    $txtName.Add_TextChanged($validate)
    & $validate

    $result = $null
    if ($dlg.ShowDialog($form) -eq [Windows.Forms.DialogResult]::OK) { $result = $txtName.Text }
    $dlg.Dispose()
    $result
}
#endregion

#region ---------- UI construction -------------------------------------------------------------
function New-Button([string]$Text, [scriptblock]$OnClick, [switch]$NotAction) {
    $b = [Windows.Forms.Button]@{ Text = $Text; AutoSize = $true; Padding = (Pad 6 2 6 2) }
    $b.Add_Click($OnClick)
    if (-not $NotAction) { $script:ActionButtons.Add($b) }
    $b
}
function New-Toolbar { [Windows.Forms.FlowLayoutPanel]@{ Dock = 'Top'; AutoSize = $true; WrapContents = $true; Padding = (Pad 4 4 4 4) } }
function New-ToolbarLabel([string]$Text) { [Windows.Forms.Label]@{ Text = $Text; AutoSize = $true; Margin = (Pad 12 9 3 0) } }
function New-ListView([string[]]$Columns, [int[]]$Widths) {
    $lv = [Windows.Forms.ListView]@{ View = 'Details'; FullRowSelect = $true; GridLines = $true; Dock = 'Fill'; HideSelection = $false }
    for ($i = 0; $i -lt $Columns.Count; $i++) {
        $col = $lv.Columns.Add($Columns[$i], (Px $Widths[$i]))
        $col.Tag = $Columns[$i]                        # plain title, without the sort arrow
    }
    # click a column header to sort; click again to reverse
    $lv.Add_ColumnClick({
        param($lvSender, $e)
        $sorter = $lvSender.ListViewItemSorter
        if (-not $sorter) { $sorter = [WslGuiListSorter]::new() }
        if ($sorter.Column -eq $e.Column) { $sorter.Descending = -not $sorter.Descending }
        else { $sorter.Column = $e.Column; $sorter.Descending = $false }
        foreach ($c in $lvSender.Columns) { $c.Text = $c.Tag }
        $arrow = $sorter.Descending ? [char]0x25BC : [char]0x25B2   # down / up triangle
        $lvSender.Columns[$e.Column].Text = "$($lvSender.Columns[$e.Column].Tag) $arrow"
        $lvSender.ListViewItemSorter = $sorter
        $lvSender.Sort()
    })
    $lv
}

$form = [Windows.Forms.Form]@{
    Text = 'WSL2 Image Manager'; AutoScaleMode = 'None'; Size = (Sz 1150 800); MinimumSize = (Sz 900 600)
    StartPosition = 'CenterScreen'; WindowState = 'Maximized'; Font = [Drawing.Font]::new('Segoe UI', 9)
}

# --- status strip ---
$statusStrip = [Windows.Forms.StatusStrip]::new()
$statusLabel = [Windows.Forms.ToolStripStatusLabel]@{ Text = 'Ready'; Spring = $true; TextAlign = 'MiddleLeft' }
$progress    = [Windows.Forms.ToolStripProgressBar]@{ Size = (Sz 260 16); MarqueeAnimationSpeed = 30 }
$statusStrip.Items.AddRange([Windows.Forms.ToolStripItem[]]@($statusLabel, $progress))

# --- main split: tabs on top, log below ---
$split = [Windows.Forms.SplitContainer]@{ Dock = 'Fill'; Orientation = 'Horizontal' }
$tabs  = [Windows.Forms.TabControl]@{ Dock = 'Fill' }
$txtLog = [Windows.Forms.TextBox]@{
    Dock = 'Fill'; Multiline = $true; ReadOnly = $true; ScrollBars = 'Vertical'; WordWrap = $false
    Font = [Drawing.Font]::new('Consolas', 9); BackColor = [Drawing.Color]::White
}
$split.Panel1.Controls.Add($tabs)
$split.Panel2.Controls.Add($txtLog)

# --- tab 1: online registry ---
$tabOnline = [Windows.Forms.TabPage]@{ Text = 'Online registry' }
$lvOnline  = New-ListView 'Download URL (click to download - fetched exactly as shown)','Checksum source', 'Distro', 'Version', 'Build', 'Arch', 'CPU fit', 'Size', 'Offline' `
                          780, 560, 90, 80, 100, 80, 160, 80, 60
$lvOnline.ShowItemToolTips = $true
$lvOnline.MultiSelect = $false
$BoldFont     = [Drawing.Font]::new($form.Font, [Drawing.FontStyle]::Bold)
$LinkFont     = [Drawing.Font]::new($form.Font, [Drawing.FontStyle]::Underline)
$BoldLinkFont = [Drawing.Font]::new($form.Font, [Drawing.FontStyle]::Bold -bor [Drawing.FontStyle]::Underline)
# Pop-ups shown by our own code on MouseEnter: the standard Windows hover timer adds ~0.5 s even with
# InitialDelay = 0, so the tip is shown/hidden explicitly for a truly immediate reaction.
$ToolTip     = [Windows.Forms.ToolTip]::new()
$InstantTips = @{}
function Set-InstantTip([Windows.Forms.Control]$Control, [string]$Text) {
    $InstantTips[$Control] = $Text
    $Control.Add_MouseEnter({ $ToolTip.Show($InstantTips[$this], $this, 0, $this.Height + (Px 2), 120000) })
    $Control.Add_MouseLeave({ $ToolTip.Hide($this) })
    $Control.Add_MouseDown({ $ToolTip.Hide($this) })
}

# single click on the URL cell downloads that image; the cursor turns into a hand over URLs
function Test-OnUrlCell($Hit) { $Hit.Item -and $Hit.SubItem -and $Hit.Item.SubItems.IndexOf($Hit.SubItem) -eq 0 }
$lvOnline.Add_MouseClick({
    param($s, $e)
    if ($e.Button -ne 'Left') { return }
    $hit = $lvOnline.HitTest($e.Location)
    if (Test-OnUrlCell $hit) { Start-ImageDownload $hit.Item.Tag }
})
$lvOnline.Add_MouseMove({
    param($s, $e)
    $lvOnline.Cursor = (Test-OnUrlCell ($lvOnline.HitTest($e.Location))) ? [Windows.Forms.Cursors]::Hand : [Windows.Forms.Cursors]::Default
})

# copy URLs: right-click menu or Ctrl+C
function Copy-SelectedUrls([switch]$Checksum) {
    $urls = @($lvOnline.SelectedItems | ForEach-Object { $Checksum ? $_.SubItems[1].Text : $_.Tag.Url })
    if ($urls) { [Windows.Forms.Clipboard]::SetText($urls -join "`r`n"); Write-Log "Copied $($urls.Count) URL(s) to the clipboard." }
}
$menuOnline = [Windows.Forms.ContextMenuStrip]::new()
[void]$menuOnline.Items.Add('Copy download URL', $null, { Copy-SelectedUrls })
[void]$menuOnline.Items.Add('Copy checksum source', $null, { Copy-SelectedUrls -Checksum })
$lvOnline.ContextMenuStrip = $menuOnline
$lvOnline.Add_KeyDown({ param($s, $e) if ($e.Control -and $e.KeyCode -eq 'C') { Copy-SelectedUrls; $e.Handled = $true } })

$btnScan = New-Button 'Scan' { Start-RegistryScan }
# registries read by a scan (folder sources come from the $DirectorySources table, so this list stays in sync)
$registryLines = @(
    'AlmaLinux:   https://api.github.com/repos/AlmaLinux/wsl-images/releases   (GitHub API)'
    $DirectorySources | ForEach-Object { "$($_.Label):   $($_.Root)   (folder listings)" }
    'Fedora:   https://fedoraproject.org/releases.json   (files come from Fedora mirrors)'
    'Debian:   https://raw.githubusercontent.com/microsoft/WSL/master/distributions/DistributionInfo.json'
    '              (Microsoft WSL catalog: list + checksum; files come from salsa.debian.org)'
) | ForEach-Object { "  $_" }
Set-InstantTip $btnScan @"
Scan: refresh the list of available WSL images.

Registries scanned:
$($registryLines -join "`n")

About fifty small web requests - listings and size checks only, every one is
written to the log. No image is downloaded.

The found URLs replace the list below and are saved to
  $RegistryCachePath
so they load instantly next time. A scan is needed about once a month
(the date turns orange after $CacheMaxAgeDays days). Takes 20-60 seconds; Cancel stops it.
"@
$lblCount = New-ToolbarLabel ''
$btnCancel = New-Button 'Cancel' {
    if (-not $script:Task) { return }
    $Shared.Cancel = $true
    Write-Log 'Cancellation requested...'
    if ($script:Task.StopOnCancel) { [void]$script:Task.PS.BeginStop($null, $null) }
} -NotAction
$btnCancel.Enabled = $false

$tbOnline = New-Toolbar
$lblCache = New-ToolbarLabel ''
$tbOnline.Controls.AddRange(@($btnScan, $btnCancel, $lblCache, $lblCount,
    (New-ToolbarLabel "This CPU: $($Cpu.Text)  -  bold = recommended build  -  click a URL to download it")))
$tbOnline.SetFlowBreak($tbOnline.Controls[$tbOnline.Controls.Count - 1], $true)
$lblCacheFile = New-ToolbarLabel "Cache file:  $RegistryCachePath"
Set-InstantTip $lblCacheFile 'Image URLs from the last scan, loaded at startup. Delete the file to force a new scan at the next start.'
$tbOnline.Controls.Add($lblCacheFile)
$tbOnline.SetFlowBreak($lblCacheFile, $true)
# version buttons (filled by Update-VersionButtons), docked below the main toolbar
$tbVersions = New-Toolbar
$tabOnline.Controls.Add($lvOnline); $tabOnline.Controls.Add($tbVersions); $tabOnline.Controls.Add($tbOnline); $lvOnline.BringToFront()

# --- tab 2: offline images ---
$tabOffline = [Windows.Forms.TabPage]@{ Text = 'Offline images' }
$lvOffline  = New-ListView 'Distro', 'File', 'Arch', 'CPU fit', 'Size', 'Downloaded', 'Path' 100, 330, 80, 140, 80, 120, 380
$lvOffline.MultiSelect = $false

$btnCreate = New-Button 'Create OS from selected image...' {
    $img = Get-SelectedTag $lvOffline
    if (-not $img) { Show-Message 'Select an offline image first.'; return }
    $problem = Get-WslProblem            # checked on every click, so WSL can be updated while the window is open
    if ($problem) { Show-Message $problem 'Warning'; return }

    $project = Show-ProjectDialog $img
    if (-not $project) { return }

    # final re-check (the hour may have rolled over, or another distro appeared, while the dialog was open)
    $check = Test-ProjectName $project @((Get-WslDistributions).Items.Name)
    if (-not $check.Valid) {
        $failedRules = ($check.Rules | Where-Object { -not $_.Ok } | ForEach-Object { " - $($_.Text)" }) -join "`n"
        Show-Message "The name '$project' can no longer be used:`n$failedRules" 'Warning'; return
    }
    $name = $check.FullName; $location = $check.Location
    Start-Background -Title "Creating '$name' from $($img.FileName) ..." -Script $ImportScript `
        -Params @{ Name = $name; Location = $location; ImagePath = $img.Path; HostName = $project } -Context $name -OnComplete {
            param($result, $ctx, $failed)
            Update-WslList
            $tabs.SelectedTab = $tabWsl
            if (-not $failed) { Open-DistroTerminal $ctx }
        }
}
$btnDeleteImg = New-Button 'Delete image file' {
    $img = Get-SelectedTag $lvOffline
    if (-not $img) { Show-Message 'Select an offline image first.'; return }
    $ans = [Windows.Forms.MessageBox]::Show($form, "Delete offline image file?`n`n$($img.Path)", 'Confirm', 'YesNo', 'Question')
    if ($ans -ne 'Yes') { return }
    Remove-Item -LiteralPath $img.Path -Force
    Write-Log "Deleted $($img.Path)"
    Update-OfflineList; Update-OnlineList
}
$btnRefreshOffline = New-Button 'Refresh' { Update-OfflineList }
$btnOpenImages = New-Button 'Open folder' {
    New-Item -ItemType Directory -Force -Path $ImageRoot | Out-Null
    Start-Process explorer.exe $ImageRoot
}

# --- Projects folder (where new distributions are created), changeable and remembered ---
function Set-InstallRoot([string]$Path) {
    # Validates and applies a new Projects folder; returns $true on success.
    try { $full = [IO.Path]::GetFullPath($Path).TrimEnd('\') } catch { Show-Message "Invalid path: $Path" 'Warning'; return $false }
    if ($full -notmatch '^[A-Za-z]:\\.+') {
        Show-Message "Choose a folder on a local drive (for example D:\wsl), not a drive root or network path.`n`n$full" 'Warning'; return $false
    }
    $drive = [IO.DriveInfo]::new($full.Substring(0, 3))
    if (-not $drive.IsReady -or $drive.DriveType -ne 'Fixed' -or $drive.DriveFormat -ne 'NTFS') {
        Show-Message ("WSL2 virtual disks must be stored on a fixed NTFS drive.`n`n$($drive.Name) is " +
                      "$($drive.IsReady ? "$($drive.DriveType), $($drive.DriveFormat)" : 'not ready').") 'Warning'
        return $false
    }
    if (Test-Path -LiteralPath $full) {
        $attr = (Get-Item -LiteralPath $full -Force).Attributes
        if ($attr -band ([IO.FileAttributes]::Compressed -bor [IO.FileAttributes]::Encrypted)) {
            Show-Message "WSL2 cannot use a compressed or encrypted folder:`n`n$full" 'Warning'; return $false
        }
    }
    $script:InstallRoot = $full
    $Settings['InstallRoot'] = $full
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $SettingsPath) | Out-Null
    $Settings | ConvertTo-Json | Set-Content -LiteralPath $SettingsPath -Encoding utf8
    $txtProjects.Text    = $full
    $btnOpenInstall.Text = "Open $full"
    Write-Log "Projects folder set to $full  (saved in $SettingsPath)"
    $true
}

$txtProjects = [Windows.Forms.TextBox]@{ Text = $InstallRoot; ReadOnly = $true; Width = (Px 420); Margin = (Pad 3 5 3 3) }
$btnChangeProjects = New-Button 'Change...' {
    $fbd = [Windows.Forms.FolderBrowserDialog]@{
        Description = 'Choose the folder where new WSL distributions (projects) will be created'
        UseDescriptionForTitle = $true; ShowNewFolderButton = $true
    }
    if (Test-Path -LiteralPath $InstallRoot) { $fbd.SelectedPath = $InstallRoot }
    if ($fbd.ShowDialog($form) -eq [Windows.Forms.DialogResult]::OK) {
        if (Set-InstallRoot $fbd.SelectedPath) {
            Show-Message ("New projects will be created in:`n$InstallRoot`n`n" +
                          'Existing distributions stay where they are; their location is shown on the WSL distributions tab.')
        }
    }
    $fbd.Dispose()
}
$btnResetProjects = New-Button "Reset to $DefaultInstallRoot" {
    if ($InstallRoot -ne $DefaultInstallRoot) { [void](Set-InstallRoot $DefaultInstallRoot) }
}
$btnOpenProjects = New-Button 'Open' {
    New-Item -ItemType Directory -Force -Path $InstallRoot | Out-Null
    Start-Process explorer.exe $InstallRoot
}

$tbOffline = New-Toolbar
$tbOffline.Controls.AddRange(@($btnRefreshOffline, $btnCreate, $btnDeleteImg, $btnOpenImages, (New-ToolbarLabel "Images: $ImageRoot")))
$tbOffline.SetFlowBreak($tbOffline.Controls[$tbOffline.Controls.Count - 1], $true)
$tbOffline.Controls.AddRange(@((New-ToolbarLabel 'Projects folder (new distributions):'), $txtProjects, $btnChangeProjects, $btnResetProjects, $btnOpenProjects))
$tabOffline.Controls.Add($lvOffline); $tabOffline.Controls.Add($tbOffline); $lvOffline.BringToFront()
$lvOffline.Add_DoubleClick({ $btnCreate.PerformClick() })

# --- tab 3: registered WSL distributions ---
$tabWsl = [Windows.Forms.TabPage]@{ Text = 'WSL distributions' }
$lvWsl  = New-ListView 'Default', 'Name', 'State', 'Version', 'Last used', 'Disk used', 'Location' 60, 240, 90, 70, 220, 100, 480
$lvWsl.MultiSelect = $false

$btnRefreshWsl = New-Button 'Refresh (wsl --list --verbose)' { Update-WslList }
$btnUnregister = New-Button 'Unregister selected' {
    $d = Get-SelectedTag $lvWsl
    if (-not $d) { Show-Message 'Select a distribution first.'; return }
    $msg = "Unregister '$($d.Name)'?`n`nThis runs:  wsl --unregister $($d.Name)`n`nIts virtual disk and ALL data inside it are permanently deleted."
    if ([Windows.Forms.MessageBox]::Show($form, $msg, 'Confirm unregister', 'YesNo', 'Warning') -ne 'Yes') { return }
    Start-Background -Title "Unregistering '$($d.Name)' ..." -Script $UnregisterScript `
        -Params @{ Name = $d.Name; Location = "$($d.Location)"; InstallRoot = $InstallRoot } -OnComplete { Update-WslList }
}
$btnLaunch = New-Button 'Open shell' {
    $d = Get-SelectedTag $lvWsl
    if (-not $d) { Show-Message 'Select a distribution first.'; return }
    Open-DistroTerminal $d.Name
}
$btnOpenInstall = New-Button "Open $InstallRoot" {     # caption updated by Set-InstallRoot
    New-Item -ItemType Directory -Force -Path $InstallRoot | Out-Null
    Start-Process explorer.exe $InstallRoot
}

$tbWsl = New-Toolbar
$lblWslTotal = New-ToolbarLabel ''
$tbWsl.Controls.AddRange(@($btnRefreshWsl, $btnUnregister, $btnLaunch, $btnOpenInstall, $lblWslTotal))
$tabWsl.Controls.Add($lvWsl); $tabWsl.Controls.Add($tbWsl); $lvWsl.BringToFront()
$lvWsl.Add_DoubleClick({ $btnLaunch.PerformClick() })

$tabs.TabPages.AddRange(@($tabOnline, $tabOffline, $tabWsl))
$form.Controls.Add($split); $form.Controls.Add($statusStrip); $split.BringToFront()

# --- timer: pumps log lines/progress from background work ---
$timer = [Windows.Forms.Timer]@{ Interval = 200 }
$timer.Add_Tick({
    Receive-LogQueue
    if ($script:Task) {
        if ($Shared.Percent -ge 0) { $progress.Style = 'Continuous'; $progress.Value = [Math]::Min(100, [int]$Shared.Percent) }
        else { $progress.Style = 'Marquee' }
        $statusLabel.Text = $Shared.Status
        if ($script:Task.Handle.IsCompleted) { Complete-Background }
    }
})

$form.Add_Shown({
    $split.SplitterDistance = [Math]::Max((Px 200), $split.Height - (Px 220))
    Write-Log "Offline images: $ImageRoot"
    Write-Log "Projects host:  $InstallRoot"
    Write-Log "CPU level:      $($Cpu.Text)"
    Set-SplashStatus 'Reading offline images and WSL distributions...'
    Update-OfflineList
    Update-WslList
    # offer the last scan's URLs right away; without a cache, start scanning immediately
    Set-SplashStatus 'Loading the registry cache...'
    $haveCache = Import-RegistryCache
    Update-CacheLabel
    $Splash.Close(); $Splash.Dispose()       # main window is ready
    $form.Activate()
    $timer.Start()
    if (-not $haveCache) { Start-RegistryScan }
    $problem = Get-WslProblem
    if ($problem) { Write-Log "WARNING: $problem"; Show-Message $problem 'Warning' }
})
$form.Add_FormClosing({
    param($s, $e)
    if ($script:Task) {
        $ans = [Windows.Forms.MessageBox]::Show($form, 'An operation is still running. Quit anyway?', 'WSL2 Image Manager', 'YesNo', 'Warning')
        if ($ans -ne 'Yes') { $e.Cancel = $true; return }
        $Shared.Cancel = $true
        try { $script:Task.PS.Stop() } catch { }
    }
    $timer.Stop()
})
#endregion

Set-SplashStatus 'Opening the window...'
# Application.Run instead of ShowDialog: ShowDialog would make the (active) splash the owner of the main window,
# and closing the splash would then close the main window too.
[Windows.Forms.Application]::Run($form)
$form.Dispose()
