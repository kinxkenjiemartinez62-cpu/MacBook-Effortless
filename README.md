# MacSkin: a toggleable, low-overhead macOS-style skin

Double-click **macOS Skin** to switch it on. Double-click it again to get standard Windows back. No reboot.

> **Not yet run on Windows.** It was written against the Windhawk and Seelen UI source code, but the scripts have not been executed. Do the first run when you have a few minutes, and save your work first.

## Pick a layout

| | **Full** (default) | **Lite** |
|---|---|---|
| Tools | Seelen UI + Windhawk | Windhawk only |
| Look | Menu bar, dock, dark Start and notifications | Taskbar styled as a dock, dark Start and notifications |
| Memory | Higher: Seelen runs on WebView2 in several processes | Much lower: no web processes |
| Taskbar and jump lists | Seelen's dock and its own right-click menu | Native Windows |

For a PC with little memory, start with Lite. The launcher reports measured memory after switching on, and warns above 1 GB. It cannot enforce that limit.

## Setup (once)

1. **Windhawk.** Install it normally (not portable). Add these mods, then paste each file into the mod's **Settings** tab in textual mode and save. The files are YAML because that is what textual mode takes. If you already use one of these mods, copy your current settings somewhere first.

   | Mod | File | Layout |
   |---|---|---|
   | Windows 11 Taskbar Styler | `windhawk/1-taskbar-styler.yaml` | Lite |
   | Windows 11 Start Menu Styler | `windhawk/2-start-menu-styler.yaml` | both |
   | Windows 11 Notification Center Styler | `windhawk/3-notification-center-styler.yaml` | both |

2. **Seelen UI** (Full only, version 2.8.11 or newer). Open it once, change any setting so it saves, turn **off** starting at sign-in, then quit it.
3. **Unblock and extract** the zip (right-click > Properties > Unblock), then run `Setup.cmd` and approve the admin prompt.
   - Lite: `Setup.cmd -Layout Lite`
   - Light or follow-Windows colours: `Setup.cmd -Appearance Light` or `-Appearance Auto`
4. Optional: for the macOS blue, pick it in Settings > Personalization > Colors.

Setup installs the launcher to `C:\Program Files\MacSkin`, adds the theme, adjusts Seelen's settings (the original is kept as `settings.json.before-macskin`), switches the three mods off, and creates the desktop shortcuts **macOS Skin** and **Restore Windows**.

To reload the theme by hand while Seelen is running (PowerShell):

```powershell
slu resource load theme "$env:APPDATA\com.seelen.seelen-ui\themes\lite-mac"
```

## Using it

- Each switch usually shows one admin (UAC) prompt, needed to turn Windhawk mods on or off.
- Nothing from the launcher stays in memory. It runs, switches and exits.
- The three mods above now belong to the launcher: switching off always disables them.
- After a reboot with the skin on, the Windhawk styling stays but Seelen does not start. Double-click once to bring it back, again to switch off.

## Check it works

```powershell
powershell -ExecutionPolicy Bypass -File "C:\Program Files\MacSkin\MacSkin.ps1" -Mode Status
```

This shows the saved state, each mod, Seelen, memory use, and every monitor with its DPI. For a Lite install, the state line reads `Lite` after the first switch.

Then, with the skin on:

- [ ] The Windows key opens Start, and Alt+Tab and Win+Tab look native.
- [ ] An app opened from the dock starts normally and is not "Administrator".
- [ ] A fullscreen video or game covers the dock and menu bar.
- [ ] With two monitors at different scales, nothing is clipped. Unplug and replug one.

After switching off:

- [ ] The taskbar, auto-hide setting and light/dark mode are as they were.
- [ ] Task Manager shows no `seelen-ui.exe` or `slu-service.exe`.

## Manual recovery

Try **Restore Windows** on the desktop first. It attempts every step even if one fails. If it cannot run:

1. In Windhawk, disable the three mods.
2. Quit Seelen from its tray icon, or end `seelen-ui.exe` in Task Manager.
3. In Task Manager, restart **Windows Explorer**.
4. Double-click the `backup-*.reg` files in `%LocalAppData%\MacSkin`, then sign out and in.
5. If the taskbar still hides itself, turn that off under Settings > Personalization > Taskbar.

The log is `%LocalAppData%\MacSkin\macskin.log`.

## What keeps it light

| File | RAM, CPU and GPU | Tweak or undo |
|---|---|---|
| `windhawk/*.yaml` | Solid brushes replace acrylic, no blur, no drop shadow, no added animation | Change the four `Mac...Color` values; disable the mod to undo |
| `seelen-theme/shared/index.scss` | Turns off all backdrop blur and popup shadows; 100 to 160 ms easing | `--mac-press`, `--mac-panel` |
| `seelen-theme/styles/*.scss` | Opaque bars; no width or height animation, magnification or endless pulses | Edit and reload the theme |
| `Setup.ps1` (Seelen settings) | Disables window manager, wallpaper, task switcher, app launcher, workspace viewer and volume popups; minimal performance mode; pauses in Game Mode | Re-enable in Seelen's settings |
| `MacSkin.ps1` | Exits after switching; turns Windows transparency off while on | `-Appearance`, `-RestartExplorer` |

Optional: Settings > Accessibility > Visual effects > **Animation effects** off makes Windows itself feel quicker.

## Monitors and DPI

No file contains a screen resolution or scale factor. Windhawk XAML uses device-independent units, and Seelen's sizes are CSS pixels, so both scale per monitor. The launcher declares Per-Monitor V2 awareness and lists monitors through `EnumDisplayMonitors`, `GetMonitorInfo` and `GetDpiForMonitor`. It creates no window of its own to lay out, so live display changes (including `WM_DPICHANGED`) are left to Explorer and Seelen.

## Apps, games and admin windows

The launcher never replaces the Windows shell, so shortcuts, Win+R and apps open as usual. The styler mods target only Windows' own shell processes. The Windhawk engine itself can still load into other programs, so add anti-cheat games to Windhawk's process exclusion list.

In Full, Win+1 to Win+9 go to the Seelen dock, and Win+K may open Seelen's settings.

## Uninstall

Switch the skin off. Delete the two shortcuts, `C:\Program Files\MacSkin`, `%LocalAppData%\MacSkin` and `%APPDATA%\com.seelen.seelen-ui\themes\lite-mac`. Copy `settings.json.before-macskin` back over `settings.json`. Remove the mods if you no longer want them.
