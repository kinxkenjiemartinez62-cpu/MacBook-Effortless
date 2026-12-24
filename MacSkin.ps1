# MacSkin.ps1 - switches a low-overhead macOS-style skin (Windhawk + Seelen UI) on and off.
# Run once: skin ON. Run again: stock Windows. No reboot, and nothing of this script stays resident.
[CmdletBinding()]
param(
    [ValidateSet('Toggle', 'On', 'Off', 'Restore', 'Status')] [string]$Mode = 'Toggle',
    [ValidateSet('Full', 'Lite')] [string]$Layout = 'Full',          # Lite = Windhawk only, no Seelen
    [ValidateSet('Dark', 'Light', 'Auto')] [string]$Appearance = 'Dark',
    [switch]$RestartExplorer,
    [switch]$Quiet,
    # Internal: used only when the script re-launches itself elevated to change Windhawk.
    [string]$ElevatedMods,
    [ValidateSet('Start', 'Stop', 'Leave')] [string]$ElevatedService = 'Leave'
)

$ErrorActionPreference = 'Stop'

$SkinMods = @(
    'windows-11-taskbar-styler',
    'windows-11-start-menu-styler',
    'windows-11-notification-center-styler'
)
$LayoutMods = @{
    Full = @('windows-11-start-menu-styler', 'windows-11-notification-center-styler')  # Seelen replaces the taskbar
    Lite = $SkinMods
}
$ModsKey = 'HKLM:\SOFTWARE\Windhawk\Engine\Mods'

function Test-ModInstalled([string]$Id) { Test-Path "$ModsKey\$Id" }

function Test-ModEnabled([string]$Id) {
    if (-not (Test-ModInstalled $Id)) { return $false }
    $item = Get-ItemProperty -Path "$ModsKey\$Id" -Name Disabled -ErrorAction SilentlyContinue
    return ((-not $item) -or ($item.Disabled -eq 0))
}

# ---------------------------------------------------------------- elevated helper
# Only this block runs as administrator. It accepts nothing but the three mod names and 0/1.
# Seelen is always started from the normal process, so apps opened from the dock are not elevated.
if ($ElevatedMods) {
    try {
        if ($ElevatedService -eq 'Start') { Start-Service -Name Windhawk }
        foreach ($pair in $ElevatedMods.Split(',')) {
            $id, $value = $pair.Split('=')
            if (($SkinMods -notcontains $id) -or ($value -notmatch '^[01]$')) { throw "Unexpected entry $pair" }
            Set-ItemProperty -Path "$ModsKey\$id" -Name Disabled -Value ([int]$value) -Type DWord
        }
        if ($ElevatedService -eq 'Stop') { Stop-Service -Name Windhawk }
        exit 0
    } catch { exit 1 }
}

# ---------------------------------------------------------------- paths and native calls
$DataDir      = Join-Path $env:LOCALAPPDATA 'MacSkin'
$StateFile    = Join-Path $DataDir 'state.json'
$SnapshotFile = Join-Path $DataDir 'snapshot.json'
$LogFile      = Join-Path $DataDir 'macskin.log'
$ThemeDir     = Join-Path $env:APPDATA 'com.seelen.seelen-ui\themes\lite-mac'
$Personalize  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
$Advanced     = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$Managed = @(
    @{ Path = $Personalize; Name = 'AppsUseLightTheme' },
    @{ Path = $Personalize; Name = 'SystemUsesLightTheme' },
    @{ Path = $Personalize; Name = 'EnableTransparency' },
    @{ Path = $Advanced;    Name = 'TaskbarAl' }
)
$script:NeedExplorerRestart = $false
$script:Warnings = @()

New-Item -ItemType Directory -Force -Path $DataDir | Out-Null

# -IgnoreWarnings: interop struct fields filled by Windows would otherwise fail the build.
Add-Type -IgnoreWarnings -WarningAction SilentlyContinue -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class MacSkinNative
{
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] struct APPBARDATA {
        public int cbSize; public IntPtr hWnd; public uint uCallbackMessage; public uint uEdge; public RECT rc; public IntPtr lParam;
    }
    [StructLayout(LayoutKind.Sequential)] struct MONITORINFO { public int cbSize; public RECT Monitor; public RECT Work; public uint Flags; }
    delegate bool MonitorProc(IntPtr monitor, IntPtr hdc, IntPtr rect, IntPtr data);

    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, IntPtr wParam, string lParam, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
    [DllImport("shell32.dll")] static extern UIntPtr SHAppBarMessage(uint message, ref APPBARDATA data);
    [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorProc proc, IntPtr data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetMonitorInfo(IntPtr monitor, ref MONITORINFO info);
    [DllImport("shcore.dll")] static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint x, out uint y);

    // Per-Monitor V2, so dialogs and measurements are correct on mixed-DPI setups.
    public static void DpiAware() { SetProcessDpiAwarenessContext((IntPtr)(-4)); }

    // WM_SETTINGCHANGE to all top-level windows, skipping hung ones.
    public static void Broadcast(string area) {
        IntPtr result;
        SendMessageTimeout((IntPtr)0xFFFF, 0x001A, IntPtr.Zero, area, 0x0002, 3000, out result);
    }

    static APPBARDATA Bar() {
        APPBARDATA d = new APPBARDATA();
        d.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
        d.hWnd = FindWindow("Shell_TrayWnd", null);
        return d;
    }
    public static int GetTaskbarState() { APPBARDATA d = Bar(); return (int)SHAppBarMessage(4, ref d).ToUInt32(); }
    public static void SetTaskbarState(int state) { APPBARDATA d = Bar(); d.lParam = (IntPtr)state; SHAppBarMessage(10, ref d); }

    public static string[] Monitors() {
        List<string> list = new List<string>();
        MonitorProc proc = delegate(IntPtr monitor, IntPtr hdc, IntPtr rect, IntPtr data) {
            MONITORINFO info = new MONITORINFO();
            info.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
            GetMonitorInfo(monitor, ref info);
            uint x, y;
            GetDpiForMonitor(monitor, 0, out x, out y);
            list.Add(string.Format("{0}x{1} at ({2},{3}), work area {4}x{5}, {6} DPI ({7}%){8}",
                info.Monitor.Right - info.Monitor.Left, info.Monitor.Bottom - info.Monitor.Top,
                info.Monitor.Left, info.Monitor.Top,
                info.Work.Right - info.Work.Left, info.Work.Bottom - info.Work.Top,
                x, (int)Math.Round(x * 100 / 96.0), (info.Flags & 1) != 0 ? ", primary" : ""));
            return true;
        };
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, proc, IntPtr.Zero);
        return list.ToArray();
    }
}
'@
[MacSkinNative]::DpiAware()

# ---------------------------------------------------------------- files
function Write-Log([string]$Text) {
    if ((Test-Path $LogFile) -and ((Get-Item $LogFile).Length -gt 200KB)) { Remove-Item $LogFile -Force }
    Add-Content -Path $LogFile -Value ('{0}  {1}' -f (Get-Date).ToString('s'), $Text)
}

function Read-Json([string]$Path) {
    if (-not (Test-Path $Path)) { return $null }
    try { return (Get-Content -Path $Path -Raw -Encoding UTF8 | ConvertFrom-Json) }
    catch { Write-Log "Unreadable file: $Path"; return $null }
}

function Write-Json([string]$Path, $Object) {
    $Object | ConvertTo-Json -Depth 5 | Set-Content -Path "$Path.tmp" -Encoding UTF8
    Move-Item -Path "$Path.tmp" -Destination $Path -Force
}

function Write-State([string]$NewMode) {
    Write-Json $StateFile ([ordered]@{ mode = $NewMode; layout = $Layout; appearance = $Appearance; updated = (Get-Date).ToString('s') })
    Write-Log "state = $NewMode ($Layout, $Appearance)"
}

# ---------------------------------------------------------------- live checks
function Get-Live {
    [pscustomobject]@{
        Mods   = @($SkinMods | Where-Object { Test-ModEnabled $_ })
        Seelen = [bool](Get-Process -Name seelen-ui -ErrorAction SilentlyContinue)
    }
}

function Test-SkinComplete($Live, [string]$LayoutName) {
    foreach ($id in $LayoutMods[$LayoutName]) { if ($Live.Mods -notcontains $id) { return $false } }
    return (($LayoutName -eq 'Lite') -or $Live.Seelen)
}

function Get-SkinMemoryMB {
    # Private working set (Task Manager's "Memory" column) of Windhawk, Seelen and Seelen's WebView2 children.
    $all = Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, Name
    $ids = @{}
    foreach ($p in $all) {
        if (@('seelen-ui.exe', 'slu-service.exe', 'windhawk.exe') -contains $p.Name) { $ids[[int]$p.ProcessId] = $true }
    }
    do {
        $added = $false
        foreach ($p in $all) {
            if (($p.Name -eq 'msedgewebview2.exe') -and $ids.ContainsKey([int]$p.ParentProcessId) -and -not $ids.ContainsKey([int]$p.ProcessId)) {
                $ids[[int]$p.ProcessId] = $true
                $added = $true
            }
        }
    } while ($added)
    $sum = 0
    foreach ($p in (Get-CimInstance Win32_PerfRawData_PerfProc_Process -Property IDProcess, WorkingSetPrivate)) {
        if ($ids.ContainsKey([int]$p.IDProcess)) { $sum += $p.WorkingSetPrivate }
    }
    return [int]($sum / 1MB)
}

# ---------------------------------------------------------------- Windhawk
function Set-SkinMods([string[]]$Enabled, [string]$Service = 'Leave') {
    $pairs = @()
    $changes = $false
    foreach ($id in $SkinMods) {
        if (-not (Test-ModInstalled $id)) { continue }
        $on = $Enabled -contains $id
        if ((Test-ModEnabled $id) -ne $on) { $changes = $true }
        $pairs += ('{0}={1}' -f $id, [int](-not $on))     # registry value "Disabled"
    }
    $svc = Get-Service -Name Windhawk -ErrorAction SilentlyContinue
    if ((-not $svc) -or (($Service -eq 'Start') -and ($svc.Status -eq 'Running')) -or
        (($Service -eq 'Stop') -and ($svc.Status -ne 'Running'))) { $Service = 'Leave' }
    if ((-not $changes -and $Service -eq 'Leave') -or $pairs.Count -eq 0) { return }

    $argLine = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -ElevatedMods "{1}" -ElevatedService {2}' -f `
        $PSCommandPath, ($pairs -join ','), $Service
    # Throws if the UAC prompt is declined.
    Start-Process -FilePath "$PSHOME\powershell.exe" -ArgumentList $argLine -Verb RunAs -Wait

    foreach ($id in $SkinMods) {
        if ((Test-ModInstalled $id) -and ((Test-ModEnabled $id) -ne ($Enabled -contains $id))) {
            throw "Windhawk mod '$id' did not change."
        }
    }
}

# ---------------------------------------------------------------- Windows preferences and shell
function Set-Dword([string]$Path, [string]$Name, [int]$Value) {
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType DWord -Force | Out-Null
}

function Set-SkinPreferences {
    if ($Appearance -ne 'Auto') {
        $light = [int]($Appearance -eq 'Light')
        Set-Dword $Personalize 'AppsUseLightTheme' $light
        Set-Dword $Personalize 'SystemUsesLightTheme' $light
    }
    Set-Dword $Personalize 'EnableTransparency' 0      # no Mica/Acrylic
    Set-Dword $Advanced 'TaskbarAl' 1                  # centred, dock-like
}

function Save-Snapshot {
    $values = @()
    foreach ($m in $Managed) {
        $item = Get-ItemProperty -Path $m.Path -Name $m.Name -ErrorAction SilentlyContinue
        $value = $null
        if ($item) { $value = [int]$item.($m.Name) }
        $values += [ordered]@{ Path = $m.Path; Name = $m.Name; Value = $value }
    }
    Write-Json $SnapshotFile ([ordered]@{
        created            = (Get-Date).ToString('s')
        registry           = $values
        taskbarState       = [MacSkinNative]::GetTaskbarState()
        windhawkWasRunning = ((Get-Service -Name Windhawk).Status -eq 'Running')
    })
    # Plain .reg copies for manual recovery.
    & reg.exe export 'HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' (Join-Path $DataDir 'backup-personalize.reg') /y | Out-Null
    & reg.exe export 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' (Join-Path $DataDir 'backup-explorer-advanced.reg') /y | Out-Null
}

function Restart-Explorer {
    $session = (Get-Process -Id $PID).SessionId
    Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session } | Stop-Process -Force
    for ($i = 0; $i -lt 20; $i++) {
        Start-Sleep -Milliseconds 500
        if (Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $session }) {
            Start-Sleep -Seconds 3      # let the taskbar finish loading
            return
        }
    }
    Start-Process explorer.exe
}

function Update-Shell([bool]$Restart) {
    [MacSkinNative]::Broadcast('ImmersiveColorSet')
    [MacSkinNative]::Broadcast('TraySettings')
    if ($Restart) { Restart-Explorer }
}

function Restore-Windows([bool]$Restart) {
    $snap = Read-Json $SnapshotFile
    if ($snap) {
        foreach ($r in $snap.registry) {
            if ($null -eq $r.Value) { Remove-ItemProperty -Path $r.Path -Name $r.Name -ErrorAction SilentlyContinue }
            else { Set-Dword $r.Path $r.Name ([int]$r.Value) }
        }
    }
    Update-Shell $Restart
    # Last, because a restarted Explorer would otherwise lose it.
    if ($snap) { [MacSkinNative]::SetTaskbarState([int]$snap.taskbarState) }
}

# ---------------------------------------------------------------- Seelen UI
function Find-Seelen {
    $found = @{ Start = $null; Slu = $null }
    $dir = Join-Path $env:ProgramFiles 'Seelen\Seelen UI'
    if (Test-Path "$dir\seelen-ui.exe") {
        $found.Start = "$dir\seelen-ui.exe"
        if (Test-Path "$dir\slu.exe") { $found.Slu = "$dir\slu.exe" }
    } else {
        $pkg = Get-AppxPackage -Name '*Seelen*' | Select-Object -First 1     # Microsoft Store / MSIX install
        if ($pkg) { $found.Start = "shell:AppsFolder\$($pkg.PackageFamilyName)!App" }
    }
    if (-not $found.Slu) {
        $cmd = Get-Command slu.exe -ErrorAction SilentlyContinue
        if ($cmd) { $found.Slu = $cmd.Source }
    }
    if ((-not $found.Start) -and $found.Slu) {
        $exe = Join-Path (Split-Path $found.Slu) 'seelen-ui.exe'
        if (Test-Path $exe) { $found.Start = $exe }
    }
    return $found
}

function Invoke-Slu([string]$Slu, [string[]]$SluArgs) {
    $ErrorActionPreference = 'Continue'     # stderr from a native tool must not abort the script
    $output = & $Slu @SluArgs 2>&1 | Out-String
    $code = $LASTEXITCODE
    Write-Log "slu $($SluArgs -join ' ') -> $code $($output.Trim())"
    return ($code -eq 0)
}

function Wait-Gone([string]$Name, [int]$Seconds) {
    for ($i = 0; $i -lt ($Seconds * 2); $i++) {
        if (-not (Get-Process -Name $Name -ErrorAction SilentlyContinue)) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

function Start-Seelen {
    $s = Find-Seelen
    if (-not (Get-Process -Name seelen-ui -ErrorAction SilentlyContinue)) {
        if ($s.Start -like '*.exe') { Start-Process -FilePath $s.Start -ArgumentList '--silent' }
        else { Start-Process -FilePath $s.Start }
    }
    for ($i = 0; $i -lt 60; $i++) {          # slow PCs need a while
        Start-Sleep -Seconds 1
        if ((Get-Process -Name seelen-ui -ErrorAction SilentlyContinue) -and
            (Invoke-Slu $s.Slu @('resource', 'load', 'theme', $ThemeDir))) { return }
    }
    throw 'Seelen UI did not become ready in time.'
}

function Stop-Seelen {
    if (-not (Get-Process -Name seelen-ui -ErrorAction SilentlyContinue)) { return }
    $s = Find-Seelen
    if ($s.Slu) { Invoke-Slu $s.Slu @('quit') | Out-Null }   # lets Seelen put the taskbar back itself
    if (-not (Wait-Gone 'seelen-ui' 15)) {
        Get-Process -Name seelen-ui -ErrorAction SilentlyContinue | Stop-Process -Force
        $script:NeedExplorerRestart = $true
        if (-not (Wait-Gone 'seelen-ui' 5)) { throw 'Seelen UI is still running.' }
    }
    if (-not (Wait-Gone 'slu-service' 10)) {
        $script:Warnings += 'Seelen''s slu-service.exe is still running. End it in Task Manager or sign out.'
    }
}

# ---------------------------------------------------------------- transitions
function Complete-Off {
    if (Test-Path $SnapshotFile) { Move-Item -Path $SnapshotFile -Destination (Join-Path $DataDir 'snapshot.last.json') -Force }
    Write-State 'off'
}

# Best effort: every step is attempted even if an earlier one fails.
function Invoke-Restore {
    $failed = @()
    $snap = Read-Json $SnapshotFile
    $service = 'Leave'
    if ($snap -and (-not $snap.windhawkWasRunning)) { $service = 'Stop' }
    try { Set-SkinMods @() $service } catch { $failed += "Windhawk: $($_.Exception.Message)" }
    try { Stop-Seelen }              catch { $failed += "Seelen: $($_.Exception.Message)" }
    try { Restore-Windows ($RestartExplorer -or $script:NeedExplorerRestart) } catch { $failed += "Settings: $($_.Exception.Message)" }
    if ($failed.Count -eq 0) { Complete-Off } else { Write-State 'restore-incomplete' }
    return $failed
}

function Enable-Skin {
    # Preflight: nothing is changed until all of this passes.
    if (-not (Get-Service -Name Windhawk -ErrorAction SilentlyContinue)) { throw 'Windhawk (installed, not portable) was not found.' }
    foreach ($id in $LayoutMods[$Layout]) {
        if (-not (Test-ModInstalled $id)) { throw "Install the Windhawk mod '$id' first." }
    }
    if ($Layout -eq 'Full') {
        $s = Find-Seelen
        if ((-not $s.Start) -or (-not $s.Slu)) { throw 'Seelen UI (2.8.11 or newer) or its slu command was not found.' }
        if (-not (Test-Path "$ThemeDir\metadata.yml")) { throw 'The theme is not installed. Run Setup.cmd again.' }
    }

    if (-not (Test-Path $SnapshotFile)) { Save-Snapshot }   # never overwrite the stock-Windows snapshot
    Write-State 'turning-on'
    try {
        Set-SkinMods $LayoutMods[$Layout] 'Start'      # first, so a declined UAC prompt changes nothing else
        Set-SkinPreferences
        Update-Shell $RestartExplorer.IsPresent
        if ($Layout -eq 'Full') { Start-Seelen } else { Stop-Seelen }
        Start-Sleep -Seconds 3
        if (-not (Test-SkinComplete (Get-Live) $Layout)) { throw 'The skin did not stay running.' }
        if ((Get-Service -Name Windhawk).Status -ne 'Running') { throw 'The Windhawk service is not running.' }
        Write-State 'on'
    } catch {
        $why = $_.Exception.Message
        Write-Log "ON failed: $why"
        $failed = @(Invoke-Restore)
        if ($failed.Count) { throw "Could not apply the skin ($why). Rollback was incomplete: $($failed -join '; '). Run 'Restore Windows'." }
        throw "Could not apply the skin ($why). Windows was rolled back to how it was."
    }
}

function Disable-Skin {
    $before = Get-Live
    $snap = Read-Json $SnapshotFile
    $service = 'Leave'
    if ($snap -and (-not $snap.windhawkWasRunning)) { $service = 'Stop' }
    Write-State 'turning-off'
    try {
        Set-SkinMods @() $service                      # first, so a declined UAC prompt changes nothing else
        Stop-Seelen
        Restore-Windows ($RestartExplorer -or $script:NeedExplorerRestart)
        $after = Get-Live
        if ($after.Seelen -or $after.Mods.Count) { throw 'Part of the skin is still active.' }
        Complete-Off
    } catch {
        $why = $_.Exception.Message
        Write-Log "OFF failed: $why"
        try {                                          # roll back to the skin as it was
            if ($before.Mods.Count) { Set-SkinMods $before.Mods 'Start' }
            Set-SkinPreferences
            if ($before.Seelen -and -not (Get-Live).Seelen) { Start-Seelen }
            Update-Shell $false
            Write-State 'on'
        } catch {
            Write-State 'restore-incomplete'
            throw "Could not turn the skin off ($why), nor put it back. Run 'Restore Windows'."
        }
        throw "Could not turn the skin off ($why). The skin was left on."
    }
}

function Show-Result([string]$Text, [bool]$Problem) {
    if ($Quiet) { Write-Output $Text; return }
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    if ($Problem) {
        [void][System.Windows.Forms.MessageBox]::Show($Text, 'macOS skin', 'OK', 'Warning')
        return
    }
    $icon = New-Object System.Windows.Forms.NotifyIcon
    $icon.Icon = [System.Drawing.SystemIcons]::Information
    $icon.Visible = $true
    $icon.ShowBalloonTip(4000, 'macOS skin', $Text, 'Info')
    Start-Sleep -Seconds 4
    $icon.Dispose()
}

# ---------------------------------------------------------------- main
if (-not [Environment]::Is64BitProcess) { Show-Result 'Run this with 64-bit Windows PowerShell.' $true; exit 1 }

if ($Mode -eq 'Status') {
    $state = Read-Json $StateFile
    $live = Get-Live
    'Saved state : ' + $(if ($state) { "$($state.mode) ($($state.layout), $($state.appearance)), $($state.updated)" } else { 'none' })
    'Windhawk    : ' + (Get-Service -Name Windhawk -ErrorAction SilentlyContinue).Status
    foreach ($id in $SkinMods) { '  {0,-40} installed={1} enabled={2}' -f $id, (Test-ModInstalled $id), (Test-ModEnabled $id) }
    'Seelen UI   : ' + $(if ($live.Seelen) { 'running' } else { 'not running' })
    'Skin memory : {0} MB (budget 1024 MB)' -f (Get-SkinMemoryMB)
    'Monitors    :'
    [MacSkinNative]::Monitors() | ForEach-Object { '  ' + $_ }
    exit 0
}

# One transition at a time, even if the shortcut is double-clicked twice.
$mutex = New-Object System.Threading.Mutex($false, 'Local\MacSkinToggle')
try { $owned = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $owned = $true }
if (-not $owned) { exit 0 }

$message = ''
$problem = $false
try {
    $state = Read-Json $StateFile
    $live = Get-Live
    if ($Mode -eq 'Toggle') {
        $active = ($live.Mods.Count -gt 0) -or ($live.Seelen -and $state -and ($state.mode -ne 'off'))
        if (-not $active) { $Mode = 'On' }
        elseif ($state -and ($state.mode -eq 'on') -and -not (Test-SkinComplete $live $state.layout)) {
            $Mode = 'On'          # partly running (after a reboot or crash): repair it
        }
        else { $Mode = 'Off' }
    }

    switch ($Mode) {
        'On' {
            Enable-Skin
            $mb = Get-SkinMemoryMB
            $message = "macOS skin ON ($Layout). Skin processes use about $mb MB right now."
            if ($mb -gt 1024) { $message += ' That is over 1 GB: consider the Lite layout.'; $problem = $true }
        }
        'Off' {
            Disable-Skin
            $message = 'Standard Windows restored.'
        }
        'Restore' {
            $failed = @(Invoke-Restore)
            if ($failed.Count) { $message = 'Restore was incomplete: ' + ($failed -join '; '); $problem = $true }
            else { $message = 'Standard Windows restored.' }
        }
    }
    if ($script:Warnings.Count) { $message += ' ' + ($script:Warnings -join ' '); $problem = $true }
} catch {
    $message = $_.Exception.Message
    $problem = $true
    Write-Log "ERROR: $message"
} finally {
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}

Show-Result $message $problem
if ($problem) { exit 1 }
