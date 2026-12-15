-- builtby.win — agent bridge: herdr-aware @-mentions + sends for omp/opencode
-- Leader group <leader>a (agent). Works inside herdr (herdr agent prompt)
-- and falls back to a nvim terminal when outside herdr.

local herdr = require("builtby.herdr")

local function relpath(path)
  local cwd = vim.fn.getcwd()
  if path:sub(1, #cwd) == cwd then
    local rel = path:sub(#cwd + 2)
    return rel ~= "" and rel or path
  end
  -- Also handle already-relative paths
  if not path:match("^/") then return path end
  return vim.fn.fnamemodify(path, ":~:.")
end

local function file_ref(path, with_pos)
  local rel = relpath(path)
  if with_pos then
    local pos = vim.api.nvim_win_get_cursor(0)
    rel = string.format("%s:%d", rel, pos[1])
  end
  return "@" .. rel
end

local function insert_at_cursor(text)
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local line = vim.api.nvim_get_current_line()
  local before = line:sub(1, col)
  local after = line:sub(col + 1)
  local new_line = before .. text .. after
  vim.api.nvim_set_current_line(new_line)
  vim.api.nvim_win_set_cursor(0, { row, col + #text })
end

local function get_visual_selection()
  local s = vim.fn.getpos("v")
  local e = vim.fn.getpos(".")
  local srow, scol = s[2], s[3]
  local erow, ecol = e[2], e[3]
  if srow > erow or (srow == erow and scol > ecol) then
    srow, erow, scol, ecol = erow, srow, ecol, scol
  end
  local lines = vim.api.nvim_buf_get_lines(0, srow - 1, erow, false)
  if #lines == 0 then return "" end
  if #lines == 1 then
    lines[1] = lines[1]:sub(scol, ecol)
  else
    lines[1] = lines[1]:sub(scol)
    lines[#lines] = lines[#lines]:sub(1, ecol)
  end
  -- nvim_buf_get_lines with inclusive col is byte-indexed; this is best-effort
  return table.concat(lines, "\n")
end

local function collect_files()
  -- Prefer fd / rg, fall back to git ls-files, then glob
  local files = vim.fn.systemlist("fd --type f --hidden --exclude .git 2>/dev/null | head -n 5000")
  if vim.v.shell_error == 0 and #files > 0 then return files end
  files = vim.fn.systemlist("git ls-files 2>/dev/null | head -n 5000")
  if vim.v.shell_error == 0 and #files > 0 then return files end
  files = vim.fn.glob("**/*", false, true)
  -- Filter to files only
  local out = {}
  for _, f in ipairs(files) do
    if vim.fn.isdirectory(f) == 0 then table.insert(out, f) end
    if #out >= 5000 then break end
  end
  return out
end

local function pick_file(opts)
  opts = opts or {}
  local MiniPick = rawget(_G, "MiniPick")
  if MiniPick and MiniPick.start then
    local files = collect_files()
    MiniPick.start({
      source = {
        name = opts.title or "File @-mention",
        items = files,
        choose = function(item)
          if not item then return end
          local val = opts.prefix and (opts.prefix .. relpath(item)) or ("@" .. relpath(item))
          if opts.on_choose then
            opts.on_choose(val, item)
          else
            vim.schedule(function() insert_at_cursor(val .. " ") end)
          end
        end,
      },
    })
    return
  end
  -- Fallback to vim.ui.select
  local files = collect_files()
  vim.ui.select(files, { prompt = opts.title or "File @-mention:" }, function(item)
    if not item then return end
    local val = opts.prefix and (opts.prefix .. relpath(item)) or ("@" .. relpath(item))
    if opts.on_choose then opts.on_choose(val, item) else insert_at_cursor(val .. " ") end
  end)
end

local function send_to_agent(text, extra)
  if text == nil or text == "" then
    vim.notify("nothing to send", vim.log.levels.WARN)
    return
  end
  if extra and extra ~= "" then text = text .. "\n\n" .. extra end
  if herdr.in_herdr() then
    herdr.prompt(text)
  else
    -- Outside herdr: open/ reuse a terminal with omp or opencode
    local cmd = vim.fn.executable("omp") == 1 and "omp" or (vim.fn.executable("opencode") == 1 and "opencode" or nil)
    if not cmd then
      vim.notify("no herdr agent and neither omp nor opencode in PATH", vim.log.levels.ERROR)
      return
    end
    -- Send via terminal: open split and type
    vim.cmd("split | terminal " .. cmd)
    vim.defer_fn(function()
      -- paste via bracketed paste if possible; simple fallback is to set reg and paste
      vim.fn.setreg("+", text)
      vim.notify("opened " .. cmd .. " in terminal — paste with Cmd+v / Ctrl+Shift+v", vim.log.levels.INFO)
    end, 200)
  end
end

-- Keymaps
local function setup_keymaps()
  local map = vim.keymap.set

  -- Group is auto-discovered by which-key via desc prefix "<leader>a"
  map("n", "<leader>aa", function()
    vim.ui.input({ prompt = "Agent prompt: " }, function(input)
      if not input or input == "" then return end
      send_to_agent(input)
    end)
  end, { desc = "Agent: ask (prompt)" })

  map("n", "<leader>af", function()
    local ref = file_ref(vim.api.nvim_buf_get_name(0), false)
    if ref == "@" or ref == "@." then
      vim.notify("no file", vim.log.levels.WARN)
      return
    end
    send_to_agent(ref)
  end, { desc = "Agent: send current file (@-mention)" })

  map("n", "<leader>aF", function()
    local ref = file_ref(vim.api.nvim_buf_get_name(0), true)
    send_to_agent(ref)
  end, { desc = "Agent: send file with line" })

  map({ "n", "v" }, "<leader>as", function()
    local sel = get_visual_selection()
    -- If no visual selection (normal mode), use empty and just send context
    if sel == "" then
      -- Try visual marks if we were in visual mode just before
      sel = get_visual_selection()
    end
    local path = vim.api.nvim_buf_get_name(0)
    local ctx = ""
    if path and path ~= "" then
      local rel = relpath(path)
      if sel ~= "" then
        -- Include file + selection
        ctx = string.format("File %s:\n```\n%s\n```", rel, sel)
      else
        ctx = "File " .. rel
      end
    elseif sel ~= "" then
      ctx = "```\n" .. sel .. "\n```"
    end
    if ctx == "" then
      vim.notify("no selection or file", vim.log.levels.WARN)
      return
    end
    vim.ui.input({ prompt = "Agent prompt (selection attached): " }, function(input)
      local msg = input and input ~= "" and (input .. "\n\n" .. ctx) or ctx
      send_to_agent(msg)
    end)
  end, { desc = "Agent: send selection to agent" })

  -- IDE-style @ mention picker: insert at cursor
  map("n", "<leader>am", function()
    pick_file({
      title = "Insert @ file at cursor",
      on_choose = function(val) insert_at_cursor(val .. " ") end,
    })
  end, { desc = "Agent: insert @ file at cursor" })
  -- Alias <leader>@ for muscle memory
  map("n", "<leader>@", function()
    pick_file({
      title = "Insert @ file at cursor",
      on_choose = function(val) insert_at_cursor(val .. " ") end,
    })
  end, { desc = "Agent: insert @ file at cursor" })
  -- In insert mode, C-; triggers same picker (non-intrusive vs hijacking @)
  map("i", "<C-;>", function()
    pick_file({
      title = "Insert @ file",
      on_choose = function(val) insert_at_cursor(val .. " ") end,
    })
  end, { desc = "Agent: insert @ file" })

  -- Pick file and send directly to agent
  map("n", "<leader>aM", function()
    pick_file({
      title = "Send @ file to agent",
      on_choose = function(val)
        vim.ui.input({ prompt = "Agent prompt for " .. val .. ": " }, function(input)
          local msg = val
          if input and input ~= "" then msg = input .. " " .. val end
          send_to_agent(msg)
        end)
      end,
    })
  end, { desc = "Agent: send @ file to agent" })

  map("n", "<leader>ag", function()
    if not herdr.in_herdr() then
      vim.notify("not in herdr (HERDR_ENV != 1)", vim.log.levels.WARN)
      return
    end
    local agents = herdr.list_agents()
    if #agents == 0 then
      vim.notify("herdr: no agents found", vim.log.levels.WARN)
      return
    end
    local lines = {}
    for _, a in ipairs(agents) do
      table.insert(lines, string.format("%s  %s  %s  %s", a.agent or "?", a.pane_id or "?", a.agent_status or "?", a.workspace_id or "?"))
    end
    vim.notify(table.concat(lines, "\n"), vim.log.levels.INFO)
  end, { desc = "Agent: herdr status" })
end

setup_keymaps()

-- User commands
vim.api.nvim_create_user_command("Agent", function(opts)
  send_to_agent(opts.args)
end, { nargs = "+", desc = "Send prompt to herdr agent (supports @file mentions)", complete = "file" })

vim.api.nvim_create_user_command("AgentFile", function()
  local ref = file_ref(vim.api.nvim_buf_get_name(0), false)
  send_to_agent(ref)
end, { desc = "Send current file as @-mention to agent" })

vim.api.nvim_create_user_command("AgentSelection", function()
  local sel = get_visual_selection()
  if sel == "" then
    vim.notify("no visual selection", vim.log.levels.WARN)
    return
  end
  local path = vim.api.nvim_buf_get_name(0)
  local rel = path ~= "" and relpath(path) or "selection"
  send_to_agent(string.format("File %s:\n```\n%s\n```", rel, sel))
end, { range = true, desc = "Send visual selection to agent" })

vim.api.nvim_create_user_command("AgentMention", function()
  pick_file({
    title = "Insert @ file at cursor",
    on_choose = function(val) insert_at_cursor(val .. " ") end,
  })
end, { desc = "Pick file to insert @-mention" })
