# Windows Setup Guide

This guide covers Windows setup for these dotfiles, tuned to feel like macOS and Linux (Omarchy / Hyprland).

## Quick install

Open PowerShell as Administrator and run:

```powershell
irm https://raw.githubusercontent.com/builtby-win/dotfiles/main/bootstrap.ps1 | iex
```

This clones or updates `~/dotfiles`, installs the Windows core toolchain, links configs, installs Node/pnpm, and launches the interactive Windows setup.

## After install

Re-run the interactive setup any time:

```powershell
cd $HOME\dotfiles
pnpm run setup:windows
```

Reapply/update the full Windows environment any time:

```powershell
bb update
```

## What gets configured

- **macOS + Linux keyboard parity (`windows/macos-keys.ahk`, AutoHotkey v2)**:
  - `Left Alt` / `Right Alt` (next to Space) = **Cmd**
  - `Left Win` (outer key) = **Option (Alt)**
  - `Caps Lock` = **Escape** on tap, **Left Control** on hold
  - `Menu` key = hold **Hyper**, tap **oneshot Hyper** (1.5s)
  - `j + k` chord = **Window leader** (native snapping & Hammerspoon-style workspaces), or `Ctrl+B` in `psmux`/`tmux` (double `jk` opens Window leader)
  - Terminal-safe `Cmd` vs `Ctrl`: `Ctrl+C/V/R/B/N/P` stay pure Unix `Ctrl` in terminals while `Cmd+C/V/T/W/N/K` copy/paste/manage tabs; GUI apps get `Cmd+C/V/X/Z/L/T/W/Q/Tab/Space/Arrows`, `Opt+Arrows/Backspace`, and `Ctrl+N/P/A/E/K`
- **Window Snapping & Workspaces (built into `windows/macos-keys.ahk`, no tiling WM fights)**:
  - Native Windows drag/resize stays untouched
  - `jk` leader: `h/l/k/j` snap halves, `c` 85% centered card, `z` maximize, `d` split terminal side-by-side, `Shift+h/l` move across monitors, `Shift+r` resize, `1..9` / `Shift+1..9` instant workspaces, `q/e` prev/next workspace, `Tab` recent workspace, `t` terminal, `x`/`w` close, `Space` Vicinae
- **Launcher (`Cmd+Space`)**: Vicinae (same launcher as macOS/Linux)
- **File preview (`Space` in Explorer)**: QuickLook
- **Windows OS & Terminal polish (`windows/polish.ps1`)**:
  - Classic Windows 11 right-click menu, show file extensions & hidden files, disable Bing Start search, dark mode, fast key repeat, Clipboard History, Developer Mode & Long Paths
  - Windows Terminal defaults to PowerShell 7 with Unix `Ctrl+C`/`Ctrl+V` preserved
- **Shell & CLI**: Starship prompt, PowerShell profile (`zoxide`, `fnm`, `fzf`), `psmux`, Unix aliases (`ls`, `cat`, `grep`, `sudo`), AI CLI yolo aliases (`agy`, `claude`, `codex`, `gemini`, `omp`, `opencode`)

## Helper commands (`bb`)

```powershell
bb doctor             # check dotfiles health, tools, and startup cache
bb bench              # measure PowerShell startup latency
bb status             # show installed tools and desktop stack status
bb update             # pull dotfiles and reapply Windows setup
bb setup              # rerun interactive setup
bb desktop start      # start AutoHotkey v2 macOS keys, Vicinae, QuickLook
bb desktop stop       # stop the desktop stack
bb desktop restart    # restart the desktop stack
bb desktop status     # check running status and login autostart task
bb desktop install    # register login autostart task ("BuiltBy Desktop")
bb desktop uninstall  # remove login autostart task
bb polish             # reapply Windows OS and Windows Terminal tweaks
```

## Safety & escape hatches

- **Pause / Resume macOS keys**: `Hyper+P`, `Ctrl+Alt+Shift+P`, or click the AutoHotkey tray icon
- **Reload macOS keys**: `Hyper+R` or tray menu
- **Panic exit**: `Left Ctrl + Space + Escape` immediately exits `macos-keys.ahk`
- **Auto-passthrough**: `Moonlight`, `mstsc` (RDP), and `Parsec` bypass remapping automatically

## Troubleshooting

Symlink errors:
Run PowerShell as Administrator or run `bb polish` once elevated (enables Developer Mode).

Execution policy errors:
Run `Set-ExecutionPolicy RemoteSigned -Scope CurrentUser` in PowerShell.

`bb` is not recognized:

```powershell
& "$HOME\dotfiles\windows\install.ps1"
$env:Path = [System.Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [System.Environment]::GetEnvironmentVariable("Path", "User")
bb status
```
