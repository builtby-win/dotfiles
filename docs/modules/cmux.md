# cmux module

cmux gets a `Ctrl+b` leader chord layer that mirrors the repository's tmux and
Herdr muscle memory.

## Install

```bash
bb setup cmux
```

The config is managed at `~/.config/cmux/cmux.json`. Reload cmux with
`Cmd+Shift+,` after changing it manually.

## Key layout

- `Cmd+1..9`: select Herdr workspaces (cmux leaves this unbound)
- `Option+1..9`: select Herdr agents
- `Ctrl+b`, then `1..9`: select Herdr/cmux tabs
- `Ctrl+b`, then `h/j/k/l`: focus panes
- `Ctrl+b`, then `d` or `Shift+d`: split right or down
- `Ctrl+b`, then `t`, `q`, or `e`: new, previous, or next tab
- `Ctrl+b`, then `z`: zoom the focused pane
- `Ctrl+b`, then `v`: copy mode

Karabiner's `j+k` chord emits `Ctrl+b` when cmux is frontmost, so the same
leader works there as it does in tmux and Herdr.
