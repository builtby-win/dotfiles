# Hammerspoon module (macOS)

Hammerspoon runs the `jk` window leader for Rift (focus/swap, workspaces, resize, terminals) and Rex/Helium toggles on the Hyper key. Karabiner sends Hyper+F13 on `jk`; terminals are handled by their own prefix (Rex/tmux), with `jk jk` sending Hyper+F14.

## Prerequisites

- macOS
- Hammerspoon installed (brew cask: `hammerspoon`) with Accessibility permission
- Karabiner Elements with the repo config (sends Hyper)

## Install

Chezmoi apply:

```bash
bb setup hammerspoon
```

This applies `.hammerspoon` into your home directory from `chezmoi/dot_hammerspoon`.

## Included hotkeys

- `Hyper+\` / `Hyper+h`: toggle Rex / Helium (hide if frontmost, else focus or launch)
- `Hyper+r`: reload Hammerspoon config
- `jk` (Hyper+F13; `jk jk` in terminals as Hyper+F14): Rift window leader
  - `h/j/k/l` or arrows: focus window; `Shift+h/j/k/l`: swap window
  - `d` / `Shift+d`: new Rex window / split below in Rex (new window otherwise)
  - `t` or `Return`: new Rex window; `x`/`w`: close window
  - `z`: fullscreen within gaps; `f`: float; `s`: scrolling <-> traditional; `c`: cycle column width
  - `1`-`9`: Rift workspace; `Shift+1`-`Shift+9`: move window there; `q`/`e`, `[`/`]`: previous/next tab if the frontmost window exposes tabs (Helium, Chromium/Electron, native tabbed apps), otherwise previous/next Rift workspace; `Tab`: last
  - `Space`: Vicinae; `Shift+r`: sticky resize mode (`h/j/k/l`, `Esc`/`Return`/`q` exits)

`Hyper` is `Ctrl+Alt+Cmd+Shift`. Rift owns workspaces; the old app-hiding workspace module and its menu bar/HUD are not started.

## Reloading

- Menu bar icon -> `Reload Config`
- Or press `Hyper+r`
