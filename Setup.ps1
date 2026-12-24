# Setup.ps1 - run once (through Setup.cmd). Installs the launcher, the Seelen theme and two shortcuts.
param(
    [ValidateSet('Full', 'Lite')] [string]$Layout = 'Full',
    [ValidateSet('Dark', 'Light', 'Auto')] [string]$Appearance = 'Dark',
    [switch]$ElevatedStep
)
$ErrorActionPreference = 'Stop'
$install = Join-Path $env:ProgramFiles 'MacSkin'
$mods = 'windows-11-taskbar-styler', 'windows-11-start-menu-styler', 'windows-11-notification-center-styler'

# Elevated part: copy the launcher somewhere only administrators can edit (it elevates itself later),
# and switch the three skin mods off so you start from stock Windows.
if ($ElevatedStep) {
    try {
        New-Item -ItemType Directory -Force -Path $install | Out-Null
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'MacSkin.ps1') -Destination $install -Force
        foreach ($id in $mods) {
            $key = "HKLM:\SOFTWARE\Windhawk\Engine\Mods\$id"
            if (Test-Path $key) { Set-ItemProperty -Path $key -Name Disabled -Value 1 -Type DWord }
        }
        exit 0
    } catch { Write-Host $_.Exception.Message; Start-Sleep -Seconds 10; exit 1 }
}

if (-not [Environment]::Is64BitProcess) { throw 'Use 64-bit Windows PowerShell.' }
if (Get-Process -Name seelen-ui -ErrorAction SilentlyContinue) { throw 'Quit Seelen UI first, then run Setup again.' }
foreach ($id in $mods) {
    if (-not (Test-Path "HKLM:\SOFTWARE\Windhawk\Engine\Mods\$id")) { Write-Warning "Windhawk mod not installed yet: $id" }
}

$data = Join-Path $env:APPDATA 'com.seelen.seelen-ui'
$settings = Join-Path $data 'settings.json'
if (($Layout -eq 'Full') -and -not (Test-Path $settings)) {
    throw 'Seelen UI has no settings yet. Open it, change any setting so it is saved, quit it, then run Setup again.'
}

Start-Process -FilePath "$PSHOME\powershell.exe" -Verb RunAs -Wait -ArgumentList `
    ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -ElevatedStep' -f $PSCommandPath)
$installed = Join-Path $install 'MacSkin.ps1'
if ((-not (Test-Path $installed)) -or
    ((Get-FileHash $installed).Hash -ne (Get-FileHash (Join-Path $PSScriptRoot 'MacSkin.ps1')).Hash)) {
    throw 'The launcher was not installed.'
}

function Get-Child($Object, [string]$Name) {
    if ((-not $Object.PSObject.Properties[$Name]) -or ($null -eq $Object.$Name)) {
        $Object | Add-Member -Force -NotePropertyName $Name -NotePropertyValue ([pscustomobject]@{})
    }
    return $Object.$Name
}
function Set-Values($Object, [hashtable]$Values) {
    foreach ($key in $Values.Keys) { $Object | Add-Member -Force -NotePropertyName $key -NotePropertyValue $Values[$key] }
}

if ($Layout -eq 'Full') {
    $theme = Join-Path $data 'themes\lite-mac'
    if (Test-Path $theme) { Remove-Item -LiteralPath $theme -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $theme | Out-Null
    Copy-Item -Path (Join-Path $PSScriptRoot 'seelen-theme\*') -Destination $theme -Recurse -Force

    $backup = "$settings.before-macskin"
    if (-not (Test-Path $backup)) { Copy-Item -LiteralPath $settings -Destination $backup }

    $json = Get-Content -LiteralPath $settings -Raw -Encoding UTF8 | ConvertFrom-Json
    $widgets = Get-Child $json 'byWidget'

    # Sizes are CSS pixels, which Windows scales per monitor.
    Set-Values (Get-Child $widgets '@seelen/fancy-toolbar') @{
        enabled = $true; position = 'Top'; hideMode = 'Never'; itemSize = 16; padding = 4; margin = 0
    }
    Set-Values (Get-Child $widgets '@seelen/weg') @{
        enabled = $true; position = 'Bottom'; mode = 'MinContent'; hideMode = 'OnOverlap'
        size = 40; padding = 6; margin = 6; showWindowTitle = $false
    }
    # Off: saves memory and leaves native Win, Alt+Tab, Win+Tab, volume popup and wallpaper alone.
    foreach ($id in '@seelen/window-manager', '@seelen/wallpaper-manager', '@seelen/task-switcher',
                    '@seelen/apps-menu', '@seelen/workspaces-viewer', '@seelen/flyouts') {
        Set-Values (Get-Child $widgets $id) @{ enabled = $false }
    }
    Set-Values (Get-Child $json 'performanceMode') @{ default = 'Minimal'; onBattery = 'Minimal'; onEnergySaver = 'Extreme' }
    Set-Values $json @{
        activeThemes      = @('@default/theme', '@local/lite-mac')
        suspendOnGameMode = $true
        seasonEvents      = $false
    }
    $text = $json | ConvertTo-Json -Depth 100
    [IO.File]::WriteAllText($settings, $text, (New-Object Text.UTF8Encoding($false)))   # no BOM
}

$shell = New-Object -ComObject WScript.Shell
$desktop = [Environment]::GetFolderPath('Desktop')
function New-SkinShortcut([string]$Name, [string]$Extra) {
    $link = $shell.CreateShortcut((Join-Path $desktop "$Name.lnk"))
    $link.TargetPath = "$PSHOME\powershell.exe"
    $link.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" {1}' -f (Join-Path $install 'MacSkin.ps1'), $Extra
    $link.WindowStyle = 7
    $link.Save()
}
New-SkinShortcut 'macOS Skin' "-Layout $Layout -Appearance $Appearance"
New-SkinShortcut 'Restore Windows' '-Mode Restore -RestartExplorer'

Write-Host "Done. Double-click 'macOS Skin' on the desktop to switch on, and again to switch off."
