#Requires -Version 7
<#
.SYNOPSIS
    GUI front-end for batch-converting PowerPoint presentations to PDF.

.DESCRIPTION
    Converts every PowerPoint file in a folder to PDF, from a small
    Windows Forms window:
      - pick a source and a destination folder (Browse... buttons),
      - choose whether to search sub-folders,
      - press "Convert" and watch progress + log,
      - "Open destination" opens the output folder in Explorer.

    Folder choices are remembered in %APPDATA%\pptx2pdf\settings.json

    High-DPI: runs on PowerShell 7 (.NET 8+), whose WinForms supports
    per-monitor DPI scaling. No control has a hard-coded pixel position -
    everything sits in a TableLayoutPanel and sizes itself, so the window
    stays crisp and correctly laid out at any Windows scaling (125%, 150%...)
    and when dragged between monitors with different scaling.

.NOTES
    Requires Microsoft PowerPoint. Launch with:
      pwsh.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File pptx2pdf-gui.ps1
#>

Add-Type -AssemblyName System.Windows.Forms, System.Drawing

# Must run before ANY window is created: tell Windows we scale ourselves,
# so it doesn't bitmap-stretch (blur) the window.
[System.Windows.Forms.Application]::SetHighDpiMode('PerMonitorV2') | Out-Null
[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------------------------------------------------------------------------
# Settings (defaults + persisted values)
# ---------------------------------------------------------------------------
$settingsFile = Join-Path $env:APPDATA 'pptx2pdf\settings.json'

$settings = (Test-Path $settingsFile) ? (Get-Content $settingsFile -Raw | ConvertFrom-Json) : [pscustomobject]@{
    Source      = Join-Path ([Environment]::GetFolderPath('Desktop')) 'PPTXs'
    Destination = Join-Path ([Environment]::GetFolderPath('Desktop')) 'PDFs'
    Recurse     = $true
}

function Save-Settings {
    New-Item -ItemType Directory -Path (Split-Path $settingsFile) -Force | Out-Null
    @{ Source = $txtSrc.Text; Destination = $txtDest.Text; Recurse = $chkRecurse.Checked } |
        ConvertTo-Json | Set-Content -Path $settingsFile
}

# PowerPoint constants
$ppSaveAsPDF = 32
$msoTrue     = -1
$msoFalse    = 0

# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

# Create a control and apply a hashtable of properties in one go.
function New-Control([string]$type, [hashtable]$props = @{}) {
    $c = New-Object "System.Windows.Forms.$type"
    foreach ($k in $props.Keys) { $c.$k = $props[$k] }
    $c
}

# Append a coloured line to the log and let the UI repaint.
function Write-Log([string]$text, [string]$color = 'Black') {
    $txtLog.SelectionStart = $txtLog.TextLength
    $txtLog.SelectionColor = [System.Drawing.Color]::$color
    $txtLog.AppendText("$text`r`n")
    $txtLog.ScrollToCaret()
    [System.Windows.Forms.Application]::DoEvents()
}

# Show a folder picker; write the choice into the given textbox.
function Select-Folder([System.Windows.Forms.TextBox]$target, [string]$description) {
    $dlg = New-Control FolderBrowserDialog @{ Description = $description; UseDescriptionForTitle = $true }
    if (Test-Path $target.Text) { $dlg.SelectedPath = $target.Text }
    if ($dlg.ShowDialog() -eq 'OK') { $target.Text = $dlg.SelectedPath }
}

# ---------------------------------------------------------------------------
# Build the window
# ---------------------------------------------------------------------------
$form = New-Control Form @{
    Text          = 'PowerPoint -> PDF converter'
    Font          = [System.Drawing.Font]::new('Segoe UI', 9)
    StartPosition = 'CenterScreen'
    Padding       = [System.Windows.Forms.Padding]::new(8)
}
$form.AutoScaleMode = 'Dpi'

# Window size is given for 100% scaling; LogicalToDeviceUnits converts it to
# the monitor's real DPI (e.g. x1.5 at 150%). Done on Load, when DPI is known.
$form.Add_Load({
    $form.MinimumSize = $form.LogicalToDeviceUnits([System.Drawing.Size]::new(560, 360))
    $form.ClientSize  = $form.LogicalToDeviceUnits([System.Drawing.Size]::new(720, 480))
})

# Grid: [label | textbox (stretches) | button]
$grid = New-Control TableLayoutPanel @{ Dock = 'Fill'; ColumnCount = 3 }
[void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new('AutoSize'))
[void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new('Percent', 100))
[void]$grid.ColumnStyles.Add([System.Windows.Forms.ColumnStyle]::new('AutoSize'))

$fill  = 'Left, Right'          # anchor: stretch horizontally
$label = @{ AutoSize = $true; Anchor = 'Left' }
$btn   = @{ AutoSize = $true; Anchor = 'Right' }

# --- Controls ---
$txtSrc     = New-Control TextBox  @{ Anchor = $fill; Text = $settings.Source }
$txtDest    = New-Control TextBox  @{ Anchor = $fill; Text = $settings.Destination }
$btnSrc     = New-Control Button   ($btn + @{ Text = 'Browse...' })
$btnDest    = New-Control Button   ($btn + @{ Text = 'Browse...' })
$chkRecurse = New-Control CheckBox @{ AutoSize = $true; Anchor = 'Left'; Text = 'Include sub-folders'; Checked = [bool]$settings.Recurse }
$btnOpen    = New-Control Button   @{ AutoSize = $true; Text = 'Open destination' }
$btnConvert = New-Control Button   @{ AutoSize = $true; Text = 'Convert'; Font = [System.Drawing.Font]::new('Segoe UI', 9, [System.Drawing.FontStyle]::Bold) }
$progress   = New-Control ProgressBar @{ Dock = 'Fill' }
$lblStatus  = New-Control Label    @{ AutoSize = $true; Text = 'Ready.' }
$txtLog     = New-Control RichTextBox @{
    Dock = 'Fill'; ReadOnly = $true; BackColor = 'White'
    Font = [System.Drawing.Font]::new('Consolas', 9)
}

# Right-aligned button strip for the options row
$buttons = New-Control FlowLayoutPanel @{ AutoSize = $true; Anchor = 'Right'; WrapContents = $false }
$buttons.Controls.AddRange(@($btnOpen, $btnConvert))

# --- Place controls in the grid: Add(control, column, row) ---
$grid.Controls.Add((New-Control Label ($label + @{ Text = 'Source folder:' })),      0, 0)
$grid.Controls.Add($txtSrc,  1, 0); $grid.Controls.Add($btnSrc,  2, 0)
$grid.Controls.Add((New-Control Label ($label + @{ Text = 'Destination folder:' })), 0, 1)
$grid.Controls.Add($txtDest, 1, 1); $grid.Controls.Add($btnDest, 2, 1)
$grid.Controls.Add($chkRecurse, 1, 2)
$grid.Controls.Add($buttons,   0, 3); $grid.SetColumnSpan($buttons,   3)
$grid.Controls.Add($progress,  0, 4); $grid.SetColumnSpan($progress,  3)
$grid.Controls.Add($lblStatus, 0, 5); $grid.SetColumnSpan($lblStatus, 3)
$grid.Controls.Add($txtLog,    0, 6); $grid.SetColumnSpan($txtLog,    3)

# Rows 0-5 size to content, the log (row 6) takes the remaining space
$grid.RowCount = 7
foreach ($r in 0..5) { [void]$grid.RowStyles.Add([System.Windows.Forms.RowStyle]::new('AutoSize')) }
[void]$grid.RowStyles.Add([System.Windows.Forms.RowStyle]::new('Percent', 100))

$form.Controls.Add($grid)
$form.AcceptButton = $btnConvert   # Enter = Convert

# Controls disabled while a conversion is running
$lockable = @($btnConvert, $btnSrc, $btnDest, $txtSrc, $txtDest, $chkRecurse)

# ---------------------------------------------------------------------------
# Events
# ---------------------------------------------------------------------------
$btnSrc.Add_Click({  Select-Folder $txtSrc  'Select the folder containing PowerPoint files' })
$btnDest.Add_Click({ Select-Folder $txtDest 'Select the folder where PDFs will be saved' })

$btnOpen.Add_Click({
    if (Test-Path $txtDest.Text) { Start-Process explorer.exe $txtDest.Text }
    else { [System.Windows.Forms.MessageBox]::Show('Destination folder does not exist yet.', 'Info') }
})

$form.Add_FormClosing({ Save-Settings })

# ---------------------------------------------------------------------------
# Conversion: hidden PowerPoint via COM -> SaveAs PDF -> move to destination
# ---------------------------------------------------------------------------
$btnConvert.Add_Click({
    $src  = $txtSrc.Text.Trim()
    $dest = $txtDest.Text.Trim()

    # --- Validate input ---
    if (-not (Test-Path $src)) {
        [System.Windows.Forms.MessageBox]::Show("Source folder not found:`n$src", 'Error', 'OK', 'Error')
        return
    }
    if (-not $dest) {
        [System.Windows.Forms.MessageBox]::Show('Please choose a destination folder.', 'Error', 'OK', 'Error')
        return
    }
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    Save-Settings

    # --- Collect files (skip PowerPoint lock files like "~$deck.pptx") ---
    $files = @(
        Get-ChildItem -Path $src -File -Recurse:$chkRecurse.Checked |
            Where-Object { $_.Extension -in '.ppt', '.pptx', '.pptm' -and $_.Name -notlike '~$*' }
    )
    if (-not $files) {
        Write-Log "No PowerPoint files found in $src" 'DarkOrange'
        $lblStatus.Text = 'Nothing to convert.'
        return
    }

    # --- Lock UI ---
    $lockable | ForEach-Object { $_.Enabled = $false }
    $form.UseWaitCursor = $true
    $progress.Maximum   = $files.Count
    $progress.Value     = 0
    Write-Log "Found $($files.Count) presentation(s). Starting PowerPoint..."

    $ok = 0; $failed = 0
    $ppt_app = $null
    try {
        $ppt_app = New-Object -ComObject PowerPoint.Application

        foreach ($file in $files) {
            $n = $progress.Value + 1
            $lblStatus.Text = "[$n/$($files.Count)] $($file.Name)"
            Write-Log "[$n/$($files.Count)] $($file.FullName)"

            try {
                # Open read-only, without a visible window
                $document = $ppt_app.Presentations.Open($file.FullName, $msoTrue, $msoFalse, $msoFalse)

                # Export next to the source, then move to destination
                $temp_pdf = Join-Path $file.DirectoryName "$($file.BaseName).pdf"
                $document.SaveAs($temp_pdf, $ppSaveAsPDF)
                $document.Close()

                $final_pdf = Join-Path $dest "$($file.BaseName).pdf"
                Move-Item -Path $temp_pdf -Destination $final_pdf -Force

                Write-Log "    -> $final_pdf" 'DarkGreen'
                $ok++
            }
            catch {
                Write-Log "    FAILED: $($_.Exception.Message)" 'Red'
                $failed++
            }
            $progress.Value = $n
        }
    }
    catch {
        Write-Log "Could not start PowerPoint: $($_.Exception.Message)" 'Red'
    }
    finally {
        # Always release PowerPoint and unlock the UI
        if ($ppt_app) {
            $ppt_app.Quit()
            [System.Runtime.InteropServices.Marshal]::ReleaseComObject($ppt_app) | Out-Null
        }
        $lockable | ForEach-Object { $_.Enabled = $true }
        $form.UseWaitCursor = $false
    }

    $lblStatus.Text = "Done. Converted: $ok   Failed: $failed"
    Write-Log $lblStatus.Text 'Blue'
})

[void]$form.ShowDialog()
