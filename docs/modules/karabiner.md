# Karabiner Elements module (macOS)

Karabiner Elements provides the macOS keyboard layer, app-aware chords, and Neru mode integration.

## Prerequisites

- macOS
- Karabiner Elements installed (brew cask: `karabiner-elements`)

## Install

Chezmoi apply:

```bash
bb setup karabiner
```

This applies the Karabiner config, Neru integration, and `karabiner-layer` helper, then restarts Karabiner Elements.

Manual sync and restart:

```bash
./scripts/sync-karabiner.sh push
```

Pull the current machine config back into dotfiles:

```bash
bb sync karabiner pull
# or
./scripts/sync-karabiner.sh pull
```

## Key mappings

- `f+j` opens the Neru pointer grid; `d+f` opens Neru hints
- `Right Option (Hyper)+Space` enters Scroll mode: `j/k` scroll, `f` opens hints, and `s` starts scrolling from Hints (reserved, not a hint label). `r` opens Recursive Grid for cursor positioning; `s` returns from Recursive Grid to Scroll; Escape exits
- `j+k` sends the herdr/tmux prefix (`Ctrl+B`) in terminals and arms Command for the next key elsewhere
- Holding `j`, then pressing Space repeatedly, sends Backspace outside GUI Vim editors
- Holding Right Option sends Hyper; tapping it sends Right Option normally
- Right Command taps Backspace and holds Command on every keyboard (no sticky); the Keychron B11 Pro does the same in its board keymap
- Modifier taps no longer arm sticky modifiers; held modifiers work normally
- `Caps Lock` remains Escape when tapped and Control when held; double-tap within 300ms also enters Scroll (the first tap still sends Escape)
- `Fn` exposes raw function keys and taps as Control
- Forward Delete becomes Escape
- Double semicolon (`;;`) opens AltTab
- `F1`–`F12` send as standard function keys while MapleStory Classic World is frontmost (media-key presses are remapped to `F7`–`F12`, and the Sculpt's `F2`-as-`⌥Tab` to `F2`, except Hyper+Tab, which passes through so Hyper shortcuts still work); globally only `F3`–`F5` bypass `Fn`

Neru calls `karabiner-layer` to switch between grid, scroll, nudge, and normal modes through Karabiner variables. App-specific behavior uses Karabiner's native foreground-application conditions; no polling agent is required.

Microsoft Sculpt keyboards are detected by vendor/product ID:

- Left Alt becomes Command
- Left Windows becomes Option
- Right Alt becomes Command
- Menu sends Hyper when held and Escape when tapped
