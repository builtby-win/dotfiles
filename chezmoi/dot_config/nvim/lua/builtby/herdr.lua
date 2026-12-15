-- builtby.win — herdr bridge for omp/opencode inside nvim
-- Talks to the herdr agent in the same workspace/tab via `herdr` CLI.
-- Falls back to a terminal when not inside herdr.
local M = {}

function M.in_herdr()
  return vim.env.HERDR_ENV == "1" or vim.env.HERDR_PANE_ID ~= nil or vim.env.HERDR_WORKSPACE_ID ~= nil
end

function M.current_ids()
  local ids = {
    workspace = vim.env.HERDR_WORKSPACE_ID,
    tab = vim.env.HERDR_TAB_ID,
    pane = vim.env.HERDR_PANE_ID,
  }
  if ids.workspace and ids.pane then return ids end
  -- Fallback: query herdr CLI (costs ~30ms)
  local out = vim.fn.system({ "herdr", "pane", "current", "--current" })
  if vim.v.shell_error ~= 0 then return ids end
  local ok, data = pcall(vim.json.decode, out)
  if not ok or not data or not data.result or not data.result.pane then return ids end
  local p = data.result.pane
  return {
    workspace = p.workspace_id or ids.workspace,
    tab = p.tab_id or ids.tab,
    pane = p.pane_id or ids.pane,
  }
end

function M.list_agents()
  local out = vim.fn.system({ "herdr", "agent", "list" })
  if vim.v.shell_error ~= 0 then return {} end
  local ok, data = pcall(vim.json.decode, out)
  if not ok or not data or not data.result or not data.result.agents then return {} end
  return data.result.agents
end

-- Pick the best agent for the current nvim pane.
-- Preference: same workspace > same tab > idle/done > any > nil
function M.pick_best()
  local agents = M.list_agents()
  if #agents == 0 then return nil end
  local cur = M.current_ids()
  -- No workspace hint: just pick first idle, else first.
  local function score(a)
    local s = 0
    if cur.workspace and a.workspace_id == cur.workspace then s = s + 10 end
    if cur.tab and a.tab_id == cur.tab then s = s + 10 end
    if a.agent_status == "idle" or a.agent_status == "done" then s = s + 5 end
    if a.focused then s = s + 1 end
    return s
  end
  table.sort(agents, function(a, b) return score(a) > score(b) end)
  -- Filter to same workspace if we have one and any match it
  if cur.workspace then
    local same_ws = {}
    for _, a in ipairs(agents) do
      if a.workspace_id == cur.workspace then table.insert(same_ws, a) end
    end
    if #same_ws > 0 then
      -- already sorted, return best in same workspace
      for _, a in ipairs(agents) do
        if a.workspace_id == cur.workspace then return a end
      end
    end
  end
  return agents[1]
end

-- Herdr agent commands accept pane_id as target when names are duplicated (omp).
-- Prefer pane_id, fall back to agent name.
function M.agent_target(agent)
  if not agent then return nil end
  if agent.pane_id and agent.pane_id ~= "" then return agent.pane_id end
  return agent.agent
end

function M.prompt(text, opts)
  opts = opts or {}
  local agent = opts.agent or M.pick_best()
  if not agent then
    vim.notify("herdr: no agent found in this workspace. Start one with prefix+n or herdr agent start", vim.log.levels.WARN)
    return false
  end
  local target = M.agent_target(agent)
  if not target then
    vim.notify("herdr: agent has no target id", vim.log.levels.ERROR)
    return false
  end
  -- herdr agent prompt <TARGET> <TEXT>
  local cmd = { "herdr", "agent", "prompt", target, text }
  -- Use jobstart so nvim doesn't block; report agent state on failure.
  local out = vim.fn.system(cmd)
  if vim.v.shell_error ~= 0 then
    local err = out:gsub("\n", " ")
    if err:match("agent_blocked") then
      vim.notify("herdr: agent is blocked on approval/question — check its pane", vim.log.levels.WARN)
    elseif err:match("agent_not_ready") then
      vim.notify("herdr: agent not ready yet — wait a moment", vim.log.levels.WARN)
    else
      vim.notify("herdr prompt failed: " .. err, vim.log.levels.ERROR)
    end
    return false
  end
  local label = agent.agent or target
  vim.notify("sent to " .. label .. " (" .. target .. ")", vim.log.levels.INFO)
  return true
end

return M
