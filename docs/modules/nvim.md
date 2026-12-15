# Neovim module

Requires Neovim 0.12+ because the config uses `vim.pack`. Nightly is recommended until 0.12 is widely available, using `bob` or another Neovim nightly installer.

## Install

Chezmoi apply:

```bash
bb setup nvim
```

## First Launch

After applying the module, start Neovim and install the language server binaries you want:

```vim
:Mason
```

Then verify the runtime state:

```vim
:checkhealth
```

## Basics

- Leader is `Space`
- Typing `jj` in insert mode acts like Escape
- macOS clipboard sharing is enabled through `clipboard=unnamedplus`, so yank/paste works with the system clipboard
- Press `Space` and pause to see available mappings through which-key
- Press `Space Space` for the searchable command palette

## Navigation

- `<leader>b` toggles the file sidebar
- `<leader>ff` opens fuzzy file search in the current project
- `<leader>fr` opens recent files
- `<leader>fb` switches open buffers
- `Shift+h` and `Shift+l` move to the previous and next buffer
- `<leader><Tab>` jumps to the last active buffer (mirrors tmux `Leader+Tab` / herdr `prefix+Tab` for last session/workspace)
- Buffer tabs are clickable with the mouse at the top of the window
- `:Oil` is still available when you want a directory editor for renaming or moving files

## Search

- `<leader>fg` live-greps inside the current project
- In visual mode, select text and press `/` to search for that exact selection
- Press `Esc` in normal mode to clear search highlighting

## Code

- `gd` jumps to definition
- `gr` shows references
- `K` opens hover docs
- `<leader>rn` renames the current symbol
- `<leader>ca` opens code actions
- `<leader>lf` formats the current buffer

## Agent (herdr + omp / opencode) — IDE-style file mentions

Designed for `herdr` workspaces where `omp` and `opencode` run as herdr-managed
agents in sibling panes. Neovim talks to the best agent in the same workspace/tab
via `herdr agent prompt <pane_id> <text>`. `@file` mentions are expanded by both
`omp` (`@` prefix in messages) and `opencode`.

- `<leader>aa` — ask agent (input prompt → `herdr agent prompt`)
- `<leader>af` — send current file as `@relative/path` to agent
- `<leader>aF` — send current file with line as `@path:line`
- `<leader>as` — send visual selection + file context to agent (normal+visual)
- `<leader>am` / `<leader>@` — pick file with `mini.pick` and insert `@path` at cursor (IDE `@`)
- `<leader>aM` — pick file and send `@path` to agent (with optional prompt)
- `<C-;>` in insert mode — same file picker for `@` mentions
- `<leader>ag` — show herdr agent status (`herdr agent list` filtered)
- `:Agent <text>` — send raw text (supports `@file` mentions)
- `:AgentFile`, `:AgentSelection`, `:AgentMention` — command variants

Outside herdr (`HERDR_ENV != 1`) the same keys open a split `terminal` with
`omp` (preferred) or `opencode` as fallback.

## Buffers

- `<leader>bd` closes the current buffer
- Use the sidebar plus buffer tabs for a more app-like workflow when you are moving between files

## Verification

```bash
bb setup nvim
nvim
```

- Press `Space` to confirm which-key shows shortcut hints
- Press `Space Space` to confirm the command palette opens
- Press `<leader>b` to confirm the sidebar toggles
- Open two files and click the buffer tabs to switch between them
- Yank some text and paste it into another macOS app to confirm clipboard sharing
- Run `:Mason`
- Run `:checkhealth`
- Inside herdr: `<leader>am` → pick file → `@path` inserted; `<leader>af` → sent to herdr agent; `<leader>ag` shows `herdr agent list`

## v1 Non-Goals

- DAP
- snippets
- Typst
- merge-mode support
- Windows support
