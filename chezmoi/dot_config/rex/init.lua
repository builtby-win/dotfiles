-- Local macOS workflow. Rex owns splits; these do not send tmux prefixes.
-- After editing: rex config check && rex config reload
-- App-level shortcuts override this file; inspect Change Shortcut… if needed.

rex.bind("cmd+d", "pane_split", { direction = "right" })
rex.bind("cmd+shift+d", "pane_split", { direction = "down" })
rex.bind("cmd+shift+enter", "pane.zoom")
rex.bind("cmd+ctrl+=", "pane.balance")

for key, direction in pairs({
  left = "left", right = "right", up = "up", down = "down",
  h = "left", l = "right", k = "up", j = "down",
}) do
  rex.bind("cmd+alt+" .. key, "pane.focus", { direction = direction })
end

rex.bind("cmd+t", "tab_new")
rex.bind("cmd+n", "client.window.new")
rex.bind("ctrl+tab", "client.tab.next")
rex.bind("ctrl+shift+tab", "client.tab.previous")
rex.bind("cmd+shift+[", "client.tab.previous")
rex.bind("cmd+shift+]", "client.tab.next")
-- Cmd+1..9 jumps to a session, matching Herdr's switch_workspace.
-- Tabs are Leader+1..9 (see below).
for index = 1, 9 do
  rex.bind("cmd+" .. index, "session_goto", { index = index })
end

rex.bind("cmd+shift+p", "client.palette.toggle")
rex.bind("cmd+f", "client.find.open")
rex.bind("cmd+,", "client.settings")

-- Readline/zsh editing; applications such as Vim may interpret these differently.
rex.bind("cmd+backspace", "pane.send_key", { key = "ctrl+u" })
rex.bind("alt+backspace", "pane.send_key", { key = "ctrl+w" })
rex.bind("alt+left", "pane.send_key", { key = "alt+b" })
rex.bind("alt+right", "pane.send_key", { key = "alt+f" })
rex.bind("cmd+left", "pane.send_key", { key = "ctrl+a" })
rex.bind("cmd+right", "pane.send_key", { key = "ctrl+e" })
-- AI CLI clipboard-image input (the CLI must support Ctrl+V).
rex.bind("cmd+shift+v", "pane.send_key", { key = "ctrl+v" })

-- ---------------------------------------------------------------------------
-- Leader keys mirror chezmoi/dot_config/herdr/config.toml one-for-one.
-- Herdr workspace = Rex session, tab = tab, pane = pane.
-- ---------------------------------------------------------------------------

local HOME = os.getenv("HOME") or ""
local BIN = HOME .. "/.local/bin/"
local EXEC_PATH = "/opt/homebrew/bin:/usr/local/bin:" .. HOME .. "/.local/bin:" .. (os.getenv("PATH") or "/usr/bin:/bin:/usr/sbin:/sbin")
local SHELL_FLAVOR = "com.superlogical.terminal.shell"
local TERMINAL = "com.superlogical.terminal"
local STATE_DIR = HOME .. "/.local/state/rex"
local RECENT = STATE_DIR .. "/recent-sessions.json"
local ROOTS = STATE_DIR .. "/session-roots.json"

local SHELL_NAMES = {
  zsh = true, ["-zsh"] = true,
  bash = true, ["-bash"] = true,
  fish = true, ["-fish"] = true,
  sh = true, ["-sh"] = true,
}

local PLUMBING_SEGMENTS = {
  worktrees = true,
  [".worktrees"] = true,
  workspaces = true,
}

local function check(result, err)
  if err ~= nil then error(err, 0) end
  return result
end

local function exec_cmd(argv, opts)
  opts = opts or {}
  local env = { PATH = EXEC_PATH }
  for k, v in pairs(opts.env or {}) do env[k] = v end
  return rex.exec(argv, {
    cwd = opts.cwd,
    env = env,
    stdin = opts.stdin,
    timeout = opts.timeout or 5,
  })
end

local function trim(s)
  return type(s) == "string" and (s:gsub("^%s+", ""):gsub("%s+$", "")) or ""
end

local function clean_path(path)
  if type(path) ~= "string" or path == "" then return nil end
  if path == "~" then path = HOME
  elseif path:sub(1, 2) == "~/" then path = HOME .. path:sub(2) end
  if HOME:sub(1, 7) == "/Users/" then
    if path == "/tmp" then path = "/private/tmp"
    elseif path:sub(1, 5) == "/tmp/" then path = "/private" .. path end
  end
  if #path > 1 then path = path:gsub("/+$", "") end
  return path
end

local function short_path(path)
  path = clean_path(path)
  if not path then return "" end
  if path == HOME then return "~" end
  if HOME ~= "" and path:sub(1, #HOME + 1) == HOME .. "/" then
    return "~" .. path:sub(#HOME + 1)
  end
  return path
end

local function basename(path)
  path = clean_path(path)
  if not path or path == "/" then return "/" end
  return path:match("([^/]+)$") or path
end

local function sanitize_label(text)
  local s = trim(text):gsub("[%s_/]+", "-"):gsub("[^%w%.%-]", ""):gsub("^[%.%-]+", ""):gsub("[%.%-]+$", "")
  return s ~= "" and s or "session"
end

local function is_ephemeral_dir(path)
  path = clean_path(path)
  if not path then return false end
  return path == "/private/tmp"
    or path:sub(1, 13) == "/private/tmp/"
    or path:sub(1, 13) == "/var/folders/"
    or path:sub(1, 21) == "/private/var/folders/"
end

local function decode_pwd(raw)
  if type(raw) ~= "string" or raw == "" then return nil end
  local path = raw:match("^file://[^/]*(/.*)$") or (raw:sub(1, 1) == "/" and raw or nil)
  if not path then return nil end
  path = path:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end)
  return clean_path(path)
end

local function read_json_table(file_path)
  local f = io.open(file_path, "r")
  if not f then return {} end
  local raw = f:read("*a")
  f:close()
  if not raw or raw == "" then return {} end
  local decoded = rex.json.decode(raw)
  return type(decoded) == "table" and decoded or {}
end

local function write_json_table(file_path, value)
  local encoded = rex.json.encode(value)
  if not encoded then return end
  local f = io.open(file_path, "w")
  if not f then
    exec_cmd({ "mkdir", "-p", STATE_DIR })
    f = io.open(file_path, "w")
  end
  if f then
    f:write(encoded)
    f:close()
  end
end

-- Pure-Lua .git resolver: returns worktree/repo toplevel, main repo root, and branch
-- without spawning git subprocesses.
local function inspect_git(path)
  local cur = clean_path(path)
  while cur and cur ~= "" and cur ~= "/" and cur ~= HOME do
    local head_file = io.open(cur .. "/.git/HEAD", "r")
    if head_file then
      local head = trim(head_file:read("*l") or "")
      head_file:close()
      local branch = head:match("^ref:%s+refs/heads/(.+)$") or ""
      return { toplevel = cur, main_root = cur, branch = branch }
    end

    local dotgit = io.open(cur .. "/.git", "r")
    if dotgit then
      local line = dotgit:read("*l")
      dotgit:close()
      local gitdir = type(line) == "string" and trim(line):match("^gitdir:%s*(.+)$") or nil
      if gitdir then
        if gitdir:sub(1, 1) ~= "/" then gitdir = clean_path(cur .. "/" .. gitdir) end
        local branch = ""
        local wt_head = gitdir and io.open(gitdir .. "/HEAD", "r") or nil
        if wt_head then
          local head = trim(wt_head:read("*l") or "")
          wt_head:close()
          branch = head:match("^ref:%s+refs/heads/(.+)$") or ""
        end
        local main_root = gitdir and (gitdir:match("^(.*)/%.git/worktrees/[^/]+$") or gitdir:match("^(.*)/%.git$")) or cur
        return { toplevel = cur, main_root = clean_path(main_root) or cur, branch = branch, is_worktree = true }
      end
    end

    local parent = cur:match("^(.*)/[^/]+$")
    if not parent or parent == cur then break end
    cur = parent ~= "" and parent or "/"
  end
  return nil
end

-- Resolve a terminal block's true working directory:
-- 1. OSC 7 `terminal.pwd` (emitted by interactive zsh/bash hooks),
-- 2. Interactive shell ancestor in `terminal.process` (on macOS `child` is `login` with nil cwd),
-- 3. Foreground process cwd (skipping transient /private/tmp subshells when a shell cwd exists).
local function block_cwd(session_id, block_id)
  if not block_id then return nil end
  local args = { session_id = session_id, block_id = block_id }
  local pwd_info = rex.block.call(TERMINAL, "pwd", args) or {}
  local osc_cwd = decode_pwd(pwd_info.pwd)

  local proc = rex.block.call(TERMINAL, "process", args) or {}
  local fg = proc.foreground or {}
  local fg_cwd = clean_path(fg.cwd)
  local child_cwd = clean_path((proc.child or {}).cwd)

  local shell_cwd = nil
  for _, anc in ipairs(proc.ancestors or {}) do
    local anc_cwd = clean_path(anc.cwd)
    if anc_cwd and (SHELL_NAMES[anc.name or ""] or SHELL_NAMES[anc.argv0 or ""]) then
      shell_cwd = anc_cwd
      break
    end
    if anc_cwd and not shell_cwd then shell_cwd = anc_cwd end
  end

  local fg_is_shell = SHELL_NAMES[fg.name or ""] or SHELL_NAMES[fg.argv0 or ""]
  if fg_is_shell and osc_cwd then return osc_cwd end
  if fg_cwd and not is_ephemeral_dir(fg_cwd) then return fg_cwd end
  if osc_cwd and not is_ephemeral_dir(osc_cwd) then return osc_cwd end
  if shell_cwd and not is_ephemeral_dir(shell_cwd) then return shell_cwd end
  return osc_cwd or shell_cwd or fg_cwd or child_cwd
end

local function focused_cwd(ctx)
  if not ctx or not ctx.block_id then return nil end
  return block_cwd(ctx.session_id, ctx.block_id)
end

local function load_roots()
  return read_json_table(ROOTS)
end

local function remember_root(session_id, dir, live_map)
  dir = clean_path(dir)
  if not session_id or not dir then return end
  local roots = load_roots()
  if live_map then
    for id in pairs(roots) do
      if not live_map[id] then roots[id] = nil end
    end
  end
  roots[session_id] = dir
  write_json_table(ROOTS, roots)
end

local function first_non_ephemeral_cwd(session_id, view, fallback_block_id)
  local fallback = nil
  for _, w in ipairs((view or {}).windows or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.creator_name == TERMINAL then
          local c = block_cwd(session_id, b.block_id)
          if c and not is_ephemeral_dir(c) and c ~= HOME then return c end
          if c and not fallback then fallback = c end
        end
      end
    end
  end
  if fallback_block_id then
    local c = block_cwd(session_id, fallback_block_id)
    if c and not is_ephemeral_dir(c) and c ~= HOME then return c end
    fallback = fallback or c
  end
  return fallback
end

-- Canonical directory a session is colocated around:
-- pinned root when recorded, else the first non-ephemeral pane's git worktree/repo toplevel.
local function session_root(session_id, fallback_block_id, view)
  if not session_id then return focused_cwd({ block_id = fallback_block_id }) end
  local roots = load_roots()
  local pinned = clean_path(roots[session_id])
  if pinned and pinned ~= HOME and not is_ephemeral_dir(pinned) then return pinned end

  view = view or rex.call("session.view", { session_id = session_id })
  local probe_cwd = first_non_ephemeral_cwd(session_id, view, fallback_block_id)
  if not probe_cwd then return pinned end

  local git_info = inspect_git(probe_cwd)
  local root = (git_info and git_info.toplevel) or probe_cwd
  if root and root ~= HOME and not is_ephemeral_dir(root) then
    remember_root(session_id, root)
    return root
  end
  return pinned or root
end

-- Floating terminal over the current tab. Kept for TUI tools like lazygit/scrollback/rex-switch.
local function float(label, command, opts)
  opts = opts or {}
  return check(rex.session.new_layer{
    bounds = opts.bounds or { 0.08, 0.08, 0.84, 0.84 },
    focus = true,
    layout = { block = {
      flavor = SHELL_FLAVOR,
      label = label,
      options = { command = command, cwd = opts.cwd },
    } },
  })
end

-- Most recently used sessions, newest first. Rex has no "last session"
-- action, so the leader key and session transitions record MRU order.
local function recent_sessions()
  return read_json_table(RECENT)
end

local function remember(session_id)
  if not session_id then return end
  local list = { session_id }
  for _, id in ipairs(recent_sessions()) do
    if id ~= session_id and #list < 50 then list[#list + 1] = id end
  end
  write_json_table(RECENT, list)
end

local function go_to_session(ctx, session_id)
  if ctx and ctx.session_id then remember(ctx.session_id) end
  remember(session_id)
  if ctx and ctx.client_id then
    rex.client.queue("session.select", { session_id = session_id })
  end
end

local function resolve_existing_dir(raw_path, base_dir)
  if type(raw_path) ~= "string" or trim(raw_path) == "" then return nil end
  local candidate = trim(raw_path)
  if candidate == "~" then candidate = HOME
  elseif candidate:sub(1, 2) == "~/" then candidate = HOME .. candidate:sub(2)
  elseif candidate:sub(1, 1) ~= "/" and (candidate:sub(1, 2) == "./" or candidate:sub(1, 3) == "../" or candidate:find("/", 1, true)) then
    candidate = (clean_path(base_dir) or HOME) .. "/" .. candidate
  else
    if candidate:sub(1, 1) ~= "/" then return nil end
  end
  local r = exec_cmd({ "sh", "-c", 'cd -- "$1" 2>/dev/null && pwd -P', "rex-dir", candidate })
  if r and r.ok then
    return clean_path(trim(r.stdout))
  end
  return nil
end

local URGENCY_RANK = { blocked = 1, error = 1, done = 2, working = 3, idle = 4 }

local function inspect_sessions(current_session_id)
  local listed = (check(rex.call("session.list")).sessions or {})
  local live_map = {}
  local used_labels = {}
  for _, s in ipairs(listed) do
    live_map[s.session_id] = true
    if s.label and s.label ~= "" then used_labels[s.label] = s.session_id end
  end

  local mru_rank = {}
  for idx, id in ipairs(recent_sessions()) do
    mru_rank[id] = idx
  end

  local roots = load_roots()
  local dirty_roots = false
  for id in pairs(roots) do
    if not live_map[id] then
      roots[id] = nil
      dirty_roots = true
    end
  end

  local sessions = {}
  local by_root = {}
  for idx, s in ipairs(listed) do
    local view = rex.call("session.view", { session_id = s.session_id }) or {}
    local first_block = nil
    local pane_cwds = {}
    local best_state = nil
    local best_rank = 99

    for _, w in ipairs(view.windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          if b.creator_name == TERMINAL then
            if not first_block then first_block = b.block_id end
            local status = rex.block.call(TERMINAL, "program_status", {
              session_id = s.session_id,
              block_id = b.block_id,
            }) or {}
            for _, rec in ipairs(status.records or {}) do
              local rank = URGENCY_RANK[rec.state or ""] or 50
              if rank < best_rank then
                best_rank = rank
                best_state = rec.state
              end
            end
            if #pane_cwds < 4 then
              local c = block_cwd(s.session_id, b.block_id)
              if c then pane_cwds[#pane_cwds + 1] = c end
            end
          end
        end
      end
    end

    local root = clean_path(roots[s.session_id])
    if not root or root == HOME or is_ephemeral_dir(root) then
      local probe = nil
      for _, c in ipairs(pane_cwds) do
        if not is_ephemeral_dir(c) and c ~= HOME then probe = c; break end
      end
      probe = probe or pane_cwds[1] or (first_block and block_cwd(s.session_id, first_block))
      local git = probe and inspect_git(probe) or nil
      root = (git and git.toplevel) or probe or root
      if root and root ~= HOME and not is_ephemeral_dir(root) and roots[s.session_id] ~= root then
        roots[s.session_id] = root
        dirty_roots = true
      end
    end

    local git = root and inspect_git(root) or nil
    local record = {
      session_id = s.session_id,
      label = s.label or s.session_id,
      root = root,
      git = git,
      branch = git and git.branch or "",
      state = best_state,
      mru = mru_rank[s.session_id] or (1000 + idx),
      order = idx,
      current = s.session_id == current_session_id,
      pane_cwds = pane_cwds,
    }
    sessions[#sessions + 1] = record

    if root then
      local prev = by_root[root]
      if not prev or record.current or (not prev.current and record.mru < prev.mru) then
        by_root[root] = record
      end
    end
  end

  if dirty_roots then write_json_table(ROOTS, roots) end
  return sessions, by_root, used_labels, live_map
end

local function unique_label(preferred, used_labels, dir)
  local base = sanitize_label(preferred)
  if not used_labels[base] then return base end
  local parent = dir and basename(dir:match("^(.*)/[^/]+$") or "") or ""
  if parent ~= "" and parent ~= "/" and not PLUMBING_SEGMENTS[parent] then
    local qualified = sanitize_label(parent .. "-" .. base)
    if not used_labels[qualified] then return qualified end
  end
  local n = 2
  while used_labels[base .. "-" .. n] do n = n + 1 end
  return base .. "-" .. n
end

local function create_and_select_session(ctx, dir, requested_label, used_labels, live_map)
  dir = clean_path(dir) or HOME
  local label = unique_label(requested_label or basename(dir), used_labels or {}, dir)
  local created = check(rex.call("session.create", {
    label = label,
    initial_windows = {
      {
        layout = rex.layout.block{
          flavor = SHELL_FLAVOR,
          options = { cwd = dir },
        },
      },
    },
  }))
  remember_root(created.session_id, dir, live_map)
  go_to_session(ctx, created.session_id)
  return { session_id = created.session_id, label = label, cwd = dir }
end

local function discover_directories(sessions)
  local script = [[
    {
      if command -v zoxide >/dev/null 2>&1; then
        zoxide query -l 2>/dev/null | head -n 160
      fi
      for d in \
        "$HOME/dotfiles" \
        "$HOME"/builtby.win/* \
        "$HOME"/builtby.win/*/* \
        "$HOME"/projects/* \
        "$HOME"/projects/*/* \
        "$HOME"/conductor/workspaces/*/*; do
        [ -d "$d" ] && printf '%s\n' "$d"
      done
    }
  ]]
  local r = exec_cmd({ "sh", "-c", script })
  local zoxide_list = {}
  local seen_raw = {}

  local function push_raw(p)
    p = clean_path(p)
    if p and p ~= "" and p ~= "/" and not seen_raw[p] and not p:find("/%.cache/", 1, true) then
      seen_raw[p] = true
      zoxide_list[#zoxide_list + 1] = p
    end
  end

  for _, s in ipairs(sessions) do
    if s.root then push_raw(s.root) end
    for _, c in ipairs(s.pane_cwds or {}) do push_raw(c) end
  end
  if r and r.stdout then
    for line in r.stdout:gmatch("[^\r\n]+") do push_raw(line) end
  end

  local repo_roots = {}
  local seen_repos = {}
  for _, dir in ipairs(zoxide_list) do
    local git = inspect_git(dir)
    local main_root = git and git.main_root or nil
    if main_root and not seen_repos[main_root] then
      seen_repos[main_root] = true
      local has_plumbing = false
      for seg in main_root:gmatch("[^/]+") do
        if PLUMBING_SEGMENTS[seg] then has_plumbing = true; break end
      end
      repo_roots[#repo_roots + 1] = {
        path = main_root,
        branch = (git.toplevel == main_root and git.branch) or (inspect_git(main_root) or {}).branch or "",
        plumbing = has_plumbing,
      }
    end
  end

  table.sort(repo_roots, function(a, b)
    if a.plumbing ~= b.plumbing then return not a.plumbing end
    return a.path:lower() < b.path:lower()
  end)

  return repo_roots, zoxide_list
end

-- ---------------------------------------------------------------------------
-- Actions
-- ---------------------------------------------------------------------------

rex.action{
  name = "leader_key",
  title = "Leader Key",
  run = function(ctx)
    pcall(remember, ctx.session_id)
    rex.client.queue("client.mode.enter", { name = "leader", once = true })
  end,
}

-- Colocated New Tab: defaults to the session's pinned project root so tabs in
-- a session never drift to ~ or /private/tmp. Pass follow=true (Leader+Shift+T)
-- to open a tab in the focused pane's exact subdirectory instead.
rex.action{
  name = "tab_new",
  title = "New Tab (Session Root)",
  keywords = "tab window new create colocated cwd project root",
  args = { cwd = "string?", follow = "boolean?" },
  run = function(ctx, args)
    local cwd = clean_path(args.cwd)
      or (args.follow and focused_cwd(ctx))
      or session_root(ctx.session_id, ctx.block_id)
      or focused_cwd(ctx)
      or HOME
    return check(rex.session.new_window{
      focus = true,
      layout = rex.layout.block{
        flavor = SHELL_FLAVOR,
        options = { cwd = cwd },
      },
    })
  end,
}

-- Reliable CWD Split: uses OSC 7 + shell ancestor + foreground CWD with
-- fallback to the session root, and falls back to client `pane.split` if
-- no terminal block is focused.
rex.action{
  name = "pane_split",
  title = "Split Pane (Keep Folder)",
  keywords = "pane split right down left up cwd",
  args = { direction = "string", cwd = "string?" },
  run = function(ctx, args)
    local map = {
      right = { direction = "horizontal", side = "after" },
      left  = { direction = "horizontal", side = "before" },
      down  = { direction = "vertical",   side = "after" },
      up    = { direction = "vertical",   side = "before" },
    }
    local spec = map[args.direction]
    if not spec or not ctx.block_id then
      if ctx.client_id then
        rex.client.queue("pane.split", { direction = args.direction })
      end
      return
    end
    local cwd = clean_path(args.cwd)
      or focused_cwd(ctx)
      or session_root(ctx.session_id, ctx.block_id)
      or HOME
    return check(rex.session.new_split{
      anchor_id = ctx.block_id,
      direction = spec.direction,
      side = spec.side,
      focus = true,
      layout = rex.layout.block{
        flavor = SHELL_FLAVOR,
        options = { cwd = cwd },
      },
    })
  end,
}

-- Native Command Palette session picker & creator (replaces blind `session.new`).
-- Switches to an existing session if one already owns the chosen directory, or
-- creates a properly labeled & CWD-rooted session when it doesn't.
rex.action{
  name = "session_open",
  title = "Open or Create Session…",
  keywords = "session new workspace open create directory repo zoxide colocated",
  args = { cwd = "string?", label = "string?", reuse = "boolean?" },
  run = function(ctx, args)
    local sessions, by_root, used_labels, live_map = inspect_sessions(ctx.session_id)
    local active_dir = focused_cwd(ctx) or session_root(ctx.session_id, ctx.block_id) or HOME
    local active_git = inspect_git(active_dir)
    local default_dir = (active_git and active_git.toplevel) or active_dir

    -- Non-interactive / CLI path (`rex do session_open cwd=... label=...`).
    if args.cwd or args.label then
      local target_dir = resolve_existing_dir(args.cwd or default_dir, active_dir) or clean_path(args.cwd) or default_dir
      if args.reuse ~= false and not args.label and by_root[target_dir] then
        go_to_session(ctx, by_root[target_dir].session_id)
        return { session_id = by_root[target_dir].session_id, reused = true, cwd = target_dir }
      end
      return create_and_select_session(ctx, target_dir, args.label, used_labels, live_map)
    end

    local repo_roots, zoxide_dirs = discover_directories(sessions)
    local items = {}
    local added_dirs = {}

    -- 1. Current folder / repo quick action at the top.
    local here_owner = by_root[default_dir]
    if here_owner then
      items[#items + 1] = {
        id = "ses:" .. here_owner.session_id,
        title = here_owner.label,
        subtitle = short_path(default_dir) .. (here_owner.branch ~= "" and ("  ·  " .. here_owner.branch) or ""),
        detail = here_owner.current and "current" or "switch",
        icon = "terminal",
      }
      items[#items + 1] = {
        id = "named:" .. default_dir,
        title = "New named session in " .. basename(default_dir) .. "…",
        subtitle = short_path(default_dir),
        detail = "create",
        icon = "plus",
      }
    else
      items[#items + 1] = {
        id = "dir:" .. default_dir,
        title = "Open session in " .. basename(default_dir),
        subtitle = short_path(default_dir),
        detail = "here",
        icon = "plus",
      }
      added_dirs[default_dir] = true
    end

    -- 2. Open sessions in MRU order.
    local ordered_sessions = {}
    for _, s in ipairs(sessions) do
      if not here_owner or s.session_id ~= here_owner.session_id then
        ordered_sessions[#ordered_sessions + 1] = s
      end
    end
    table.sort(ordered_sessions, function(a, b)
      if a.mru ~= b.mru then return a.mru < b.mru end
      return a.order < b.order
    end)

    for _, s in ipairs(ordered_sessions) do
      local sub = s.root and short_path(s.root) or "session"
      if s.branch ~= "" and s.branch ~= "main" and s.branch ~= "master" then
        sub = sub .. "  ·  " .. s.branch
      end
      items[#items + 1] = {
        id = "ses:" .. s.session_id,
        title = s.label,
        subtitle = sub,
        detail = s.state or "open",
        icon = "terminal",
      }
    end

    -- 3. Unclaimed Git repo roots first (main checkouts before worktrees).
    for _, repo in ipairs(repo_roots) do
      if not by_root[repo.path] and not added_dirs[repo.path] and #items < 1800 then
        added_dirs[repo.path] = true
        local sub = short_path(repo.path)
        if repo.branch ~= "" and repo.branch ~= "main" and repo.branch ~= "master" then
          sub = sub .. "  ·  " .. repo.branch
        end
        items[#items + 1] = {
          id = "dir:" .. repo.path,
          title = basename(repo.path),
          subtitle = sub,
          detail = "repo",
          icon = "code",
        }
      end
    end

    -- 4. Unclaimed zoxide & recent pane folders.
    for _, dir in ipairs(zoxide_dirs) do
      if not by_root[dir] and not added_dirs[dir] and #items < 1950 then
        added_dirs[dir] = true
        items[#items + 1] = {
          id = "dir:" .. dir,
          title = basename(dir),
          subtitle = short_path(dir),
          icon = "folder",
        }
      end
    end

    local choice = rex.ui.pick{
      title = "Open or Create Session",
      placeholder = "Filter repos & sessions, or type a path / new session name…",
      allow_other = true,
      items = items,
    }
    if choice == nil then return end

    if type(choice) == "table" then
      local typed = trim(choice.text)
      if typed == "" then return end
      local as_dir = resolve_existing_dir(typed, active_dir)
      if as_dir then
        if by_root[as_dir] then
          go_to_session(ctx, by_root[as_dir].session_id)
          return { session_id = by_root[as_dir].session_id, reused = true, cwd = as_dir }
        end
        return create_and_select_session(ctx, as_dir, basename(as_dir), used_labels, live_map)
      end
      return create_and_select_session(ctx, default_dir, typed, used_labels, live_map)
    end

    local kind, target = choice:match("^([^:]+):(.+)$")
    if kind == "ses" then
      go_to_session(ctx, target)
      return { session_id = target, reused = true }
    elseif kind == "dir" then
      if by_root[target] then
        go_to_session(ctx, by_root[target].session_id)
        return { session_id = by_root[target].session_id, reused = true, cwd = target }
      end
      return create_and_select_session(ctx, target, basename(target), used_labels, live_map)
    elseif kind == "named" then
      local name = rex.ui.input{
        title = "Name Session in " .. basename(target),
        placeholder = basename(target) .. "-2",
      }
      if not name or trim(name) == "" then return end
      return create_and_select_session(ctx, target, name, used_labels, live_map)
    end
  end,
}

-- Rename generated poetic session labels (or the current session) to match
-- their root folder so the sidebar reflects actual projects.
rex.action{
  name = "session_sync_label",
  title = "Name Session from Project Folder",
  keywords = "session rename folder repo root label tidy",
  run = function(ctx)
    local _, _, used_labels = inspect_sessions(ctx.session_id)
    local root = session_root(ctx.session_id, ctx.block_id)
    if not root then return end
    used_labels[check(rex.session.view{}).label or ""] = nil
    local label = unique_label(basename(root), used_labels, root)
    check(rex.session.set_label{ label = label })
    return { label = label, cwd = root }
  end,
}

rex.action{
  name = "session_last",
  title = "Go to Last Session",
  run = function(ctx)
    local live = {}
    for _, s in ipairs(check(rex.call("session.list")).sessions or {}) do
      live[s.session_id] = true
    end
    for _, id in ipairs(recent_sessions()) do
      if id ~= ctx.session_id and live[id] then return go_to_session(ctx, id) end
    end
  end,
}

rex.action{
  name = "session_goto",
  title = "Go to Session by Number",
  args = { index = "integer" },
  run = function(ctx, args)
    local session = (check(rex.call("session.list")).sessions or {})[args.index]
    if session then go_to_session(ctx, session.session_id) end
  end,
}

-- Native Command Palette confirmation when an agent is actively working or
-- blocked; idle panes close immediately without spawning a floating terminal.
rex.action{
  name = "pane_close_confirm",
  title = "Close Pane (Confirm if Busy)",
  run = function(ctx)
    if not ctx.block_id then error("no focused pane", 0) end
    local status = rex.block.call(TERMINAL, "program_status", { block_id = ctx.block_id }) or {}
    local busy = nil
    for _, record in ipairs(status.records or {}) do
      if record.state == "working" or record.state == "blocked" then
        busy = record
        break
      end
    end
    if busy then
      local app = busy.effective_app or busy.app or "agent"
      local title_info = rex.block.call(TERMINAL, "title", { block_id = ctx.block_id }) or {}
      local pane_title = trim(title_info.title or "")
      local answer = rex.ui.pick{
        title = "Close busy pane? (" .. app .. " is " .. busy.state .. ")",
        items = {
          {
            id = "keep",
            title = "Keep pane open",
            subtitle = pane_title ~= "" and pane_title or nil,
            icon = "terminal",
          },
          {
            id = "close",
            title = "Close pane",
            subtitle = "Terminate " .. app .. " (" .. busy.state .. ")",
          },
        },
      }
      if answer ~= "close" then return end
    end
    check(rex.call("block.close", { session_id = ctx.session_id, block_id = ctx.block_id }))
  end,
}

rex.action{
  name = "tab_close",
  title = "Close Tab",
  run = function()
    check(rex.session.close_window{})
  end,
}

-- Swap the focused pane with the next or previous pane in layout order.
rex.action{
  name = "pane_swap",
  title = "Swap Pane",
  args = { step = "integer" },
  run = function(ctx, args)
    for _, window in ipairs(check(rex.session.view{}).windows or {}) do
      for _, layer in ipairs(window.layers or {}) do
        local blocks = layer.blocks or {}
        for i, block in ipairs(blocks) do
          if block.block_id == ctx.block_id then
            if #blocks < 2 then return end
            local other = blocks[(i - 1 + args.step) % #blocks + 1]
            check(rex.session.swap_blocks{ block_id = ctx.block_id, other_block_id = other.block_id })
            return
          end
        end
      end
    end
  end,
}

rex.action{
  name = "switcher",
  title = "Switch Session or Tab…",
  keywords = "session tab workspace picker fzf",
  run = function(ctx)
    -- Back2Vibing's native switcher if it appears; otherwise (dead, hung) Rex's own.
    local r = exec_cmd({ BIN .. "b2v-try-switcher" })
    if type(r) == "table" and r.code == 0 then return end
    float("switcher", { BIN .. "rex-switch", ctx.client_id })
  end,
}

-- Native Command Palette Git worktree picker/creator:
-- Reuses existing worktrees (wherever checked out) AND switches to an existing
-- Rex session if one already owns that worktree instead of duplicating it.
rex.action{
  name = "worktree_new",
  title = "Open or Create Worktree Session…",
  keywords = "git worktree branch workspace session colocated",
  args = { branch = "string?", cwd = "string?" },
  run = function(ctx, args)
    local base_dir = clean_path(args.cwd)
      or focused_cwd(ctx)
      or session_root(ctx.session_id, ctx.block_id)
      or HOME
    local git = inspect_git(base_dir)
    if not git or not git.main_root then
      error("Not inside a Git repository: " .. short_path(base_dir), 0)
    end
    local repo_root = git.main_root
    local repo = basename(repo_root)

    local _, by_root, used_labels, live_map = inspect_sessions(ctx.session_id)

    -- Map existing worktrees by branch so we reuse any checked-out path.
    local wt_by_branch = {}
    local wt_res = exec_cmd({ "git", "-C", repo_root, "worktree", "list", "--porcelain" })
    if wt_res and wt_res.ok then
      local cur_wt = nil
      for line in (wt_res.stdout .. "\n"):gmatch("([^\r\n]*)\r?\n") do
        local p = line:match("^worktree%s+(.+)$")
        if p then
          cur_wt = clean_path(p)
        else
          local b = line:match("^branch%s+refs/heads/(.+)$")
          if b and cur_wt then wt_by_branch[b] = cur_wt end
          if line == "" then cur_wt = nil end
        end
      end
    end

    local branch = args.branch
    if not branch or trim(branch) == "" then
      local refs = exec_cmd({
        "git", "-C", repo_root, "for-each-ref",
        "--sort=-committerdate", "--format=%(refname:short)", "refs/heads",
      })
      local items = {}
      if refs and refs.ok then
        for b in refs.stdout:gmatch("[^\r\n]+") do
          b = trim(b)
          if b ~= "" and #items < 1900 then
            local wt_path = wt_by_branch[b]
            local owner = wt_path and by_root[wt_path] or nil
            items[#items + 1] = {
              id = b,
              title = b,
              subtitle = wt_path and short_path(wt_path) or nil,
              detail = (owner and ("switch · " .. owner.label)) or (wt_path and "worktree") or nil,
              icon = "branch",
            }
          end
        end
      end

      local picked = rex.ui.pick{
        title = repo .. " — Open or Create Worktree",
        placeholder = "Pick a branch, or type a new branch name…",
        allow_other = true,
        items = items,
      }
      if picked == nil then return end
      branch = type(picked) == "table" and trim(picked.text) or trim(picked)
    end

    if not branch or branch == "" then return end
    local slug = branch:gsub("/", "-")
    local target_path = wt_by_branch[branch] or clean_path(HOME .. "/.herdr/worktrees/" .. repo .. "/" .. slug)

    if by_root[target_path] then
      go_to_session(ctx, by_root[target_path].session_id)
      return { session_id = by_root[target_path].session_id, reused = true, cwd = target_path }
    end

    local exists = exec_cmd({ "test", "-d", target_path })
    if not (exists and exists.ok) then
      exec_cmd({ "mkdir", "-p", target_path:match("^(.*)/[^/]+$") or (HOME .. "/.herdr/worktrees/" .. repo) })
      local has_ref = exec_cmd({ "git", "-C", repo_root, "show-ref", "--verify", "--quiet", "refs/heads/" .. branch })
      local add_cmd = (has_ref and has_ref.ok)
        and { "git", "-C", repo_root, "worktree", "add", target_path, branch }
        or  { "git", "-C", repo_root, "worktree", "add", "-b", branch, target_path, "HEAD" }
      local added = exec_cmd(add_cmd, { timeout = 15 })
      if not added or not added.ok then
        error("git worktree add failed: " .. trim((added and added.stderr) or ""), 0)
      end
    end

    return create_and_select_session(ctx, target_path, slug, used_labels, live_map)
  end,
}

rex.action{
  name = "scrollback_edit",
  title = "Edit Scrollback in $EDITOR",
  run = function(ctx)
    if not ctx.block_id then error("no focused pane", 0) end
    float("scrollback", {
      "sh", "-c",
      'f=$(mktemp -t rex-scrollback) && rex capture -s "$1" -b "$2" > "$f" && "${EDITOR:-nvim}" + "$f"; rm -f "$f"',
      "rex-scrollback", ctx.session_id, ctx.block_id,
    }, { bounds = { 0.02, 0.02, 0.96, 0.96 } })
  end,
}

rex.action{
  name = "lazygit",
  title = "Lazygit",
  run = function(ctx)
    float("lazygit", { "lazygit" }, {
      cwd = focused_cwd(ctx) or session_root(ctx.session_id, ctx.block_id),
      bounds = { 0.02, 0.02, 0.96, 0.96 },
    })
  end,
}

rex.action{
  name = "keys_help",
  title = "Show Key Bindings",
  run = function()
    float("keys", { "sh", "-c", "rex keymap | less" })
  end,
}

-- Resize mode (Herdr prefix+shift+r): hjkl/arrows resize, shift for big steps.
rex.mode("resize", { exclusive = true })
for key, direction in pairs({
  h = "left", j = "down", k = "up", l = "right",
  left = "left", down = "down", up = "up", right = "right",
}) do
  rex.bind("resize/" .. key, "pane.resize", { direction = direction })
  rex.bind("resize/shift+" .. key, "pane.resize", { direction = direction, amount = 15 })
end
rex.bind("resize/=", "pane.balance")
rex.bind("resize/enter", "client.mode.exit")

-- Ctrl+B (or Karabiner j+k), then one command. Escape cancels.
rex.mode("leader", { exclusive = true })
rex.bind("ctrl+b", "leader_key")
rex.bind("leader/ctrl+b", "pane.send_key", { key = "ctrl+b" })

-- Tabs
rex.bind("leader/t", "tab_new")
rex.bind("leader/shift+t", "tab_new", { follow = true })
rex.bind("leader/q", "client.tab.previous")
rex.bind("leader/e", "client.tab.next")
for index = 1, 9 do
  rex.bind("leader/" .. index, "client.tab.goto", { index = index })
end
rex.bind("leader/shift+x", "tab_close")

-- Sessions (Herdr workspaces)
rex.bind("leader/[", "session.previous")
rex.bind("leader/up", "session.previous")
rex.bind("leader/]", "session.next")
rex.bind("leader/down", "session.next")
rex.bind("leader/tab", "session_last")
rex.bind("leader/shift+n", "session_open")
rex.bind("leader/n", "worktree_new")
rex.bind("leader/shift+w", "session.close")
rex.bind("leader/space", "switcher")
rex.bind("leader/g", "switcher")
rex.bind("leader/f", "pane.go_to")

-- Panes
rex.bind("leader/d", "pane_split", { direction = "right" })
rex.bind("leader/shift+d", "pane_split", { direction = "down" })
for key, direction in pairs({
  h = "left", j = "down", k = "up", l = "right", left = "left", right = "right",
}) do
  rex.bind("leader/" .. key, "pane.focus", { direction = direction })
end
for key, direction in pairs({ h = "left", l = "right" }) do
  rex.bind("alt+" .. key, "pane.focus", { direction = direction })
end
-- Option+j/k scroll half a page down/up (matches Herdr's herdr-scroll).
rex.bind("alt+j", "client.scroll.pages", { count = 0.5 })
rex.bind("alt+k", "client.scroll.pages", { count = -0.5 })
rex.bind("leader/w", "pane_close_confirm")
rex.bind("leader/x", "pane_close_confirm")
rex.bind("leader/z", "pane.zoom")
rex.bind("leader/shift+.", "pane_swap", { step = 1 })
rex.bind("leader/shift+,", "pane_swap", { step = -1 })
rex.bind("leader/b", "pane.balance")
rex.bind("leader/shift+r", "client.mode.enter", { name = "resize" })

-- Tools
rex.bind("leader/shift+e", "scrollback_edit")
rex.bind("leader/alt+g", "lazygit")
rex.bind("leader/r", "client.config.reload")
rex.bind("leader/s", "client.settings")
rex.bind("leader/shift+b", "client.sidebar.toggle")
rex.bind("leader/p", "client.palette.toggle")
rex.bind("leader/shift+/", "keys_help")

-- Copy mode (tmux/Herdr Leader+v): vi motions, v/V/Ctrl+V select, y/Enter yank.
rex.bind("leader/v", "pane.copy_mode.enter")
