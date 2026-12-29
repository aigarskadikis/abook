@echo off
rem ---------------------------------------------------------------------------
rem  Checks for the "WSL2 Image Manager" shortcut on the current user's Desktop
rem  and creates it if missing (or repairs it if it points somewhere else).
rem  The shortcut starts wsl.ps1 from the same folder as this .cmd file.
rem ---------------------------------------------------------------------------
setlocal
set "WSLGUI_SCRIPT=%~dp0wsl.ps1"
set "WSLGUI_LNKNAME=WSL2 Image Manager.lnk"
set "WSLGUI_SELF=%~f0"

if not exist "%WSLGUI_SCRIPT%" (
    echo ERROR: "%WSLGUI_SCRIPT%" not found.
    exit /b 1
)
where pwsh.exe >nul 2>&1
if errorlevel 1 (
    echo ERROR: PowerShell 7 - pwsh.exe - not found. Install it with:  winget install Microsoft.PowerShell
    echo        No winget? Download the MSI from https://github.com/PowerShell/PowerShell/releases
    exit /b 1
)

rem Run the PowerShell part at the end of this file (everything after the marker line).
pwsh.exe -NoProfile -ExecutionPolicy Bypass -Command "$s = Get-Content -LiteralPath $env:WSLGUI_SELF -Raw; Invoke-Expression (($s -split '(?m)^#PSSTART\r?$', 2)[1])"
set "RC=%errorlevel%"
endlocal & exit /b %RC%

#PSSTART
$ErrorActionPreference = 'Stop'
# the shortcut starts hidden, so a version error from wsl.ps1 would never be seen - check here
if ($PSVersionTable.PSVersion -lt [version]'7.4') {
    Write-Host "ERROR: PowerShell 7.4 or newer is required, found $($PSVersionTable.PSVersion). Update it with:  winget upgrade Microsoft.PowerShell"
    exit 1
}
$desktop = [Environment]::GetFolderPath('Desktop')            # honours OneDrive / folder redirection
$lnkPath = Join-Path $desktop $env:WSLGUI_LNKNAME
$script  = (Resolve-Path -LiteralPath $env:WSLGUI_SCRIPT).Path
$pwsh    = (Get-Command pwsh.exe).Source
$arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $script
$shell   = New-Object -ComObject WScript.Shell

if (Test-Path -LiteralPath $lnkPath) {
    $existing = $shell.CreateShortcut($lnkPath)
    if ($existing.TargetPath -eq $pwsh -and $existing.Arguments -eq $arguments) {
        Write-Host "OK: shortcut already exists: $lnkPath"
        exit 0
    }
    Write-Host "Shortcut exists but points elsewhere - updating it."
    Write-Host "  was: $($existing.TargetPath) $($existing.Arguments)"
} else {
    Write-Host "Shortcut not found - creating it."
}

$lnk = $shell.CreateShortcut($lnkPath)
$lnk.TargetPath       = $pwsh
$lnk.Arguments        = $arguments
$lnk.WorkingDirectory = Split-Path -Parent $script
$lnk.IconLocation     = "$env:SystemRoot\System32\wsl.exe,0"
$lnk.Description      = 'Manage AlmaLinux / Rocky Linux WSL2 images'
$lnk.Save()
Write-Host "CREATED: $lnkPath"
Write-Host "  -> $pwsh $arguments"
exit 0
