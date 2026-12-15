-- ponytail: Agentastic.dev has no native prefix/leader chords -- Settings >
-- Keybindings accepts a single key combination per command -- so the tmux/herdr
-- `Ctrl+b` layer lives here and just replays Agentastic's own shortcuts.
-- Upgrade path: delete this module if Agentastic ships key sequences.
local M = {}

local BUNDLE_ID = 'dev.agentastic.Agentastic'
local TIMEOUT_SECONDS = 2

local modal = hs.hotkey.modal.new()
local prefix = hs.hotkey.new({ 'ctrl' }, 'b', function() M.enter() end)
local timeout
local indicator

local function exitLayer()
  if timeout then
    timeout:stop()
    timeout = nil
  end
  if indicator then
    hs.alert.closeSpecific(indicator)
    indicator = nil
  end
  modal:exit()
end

local function press(mods, key)
  return function()
    exitLayer()
    hs.eventtap.keyStroke(mods, key)
  end
end

local cmd = { 'cmd' }
local cmdShift = { 'cmd', 'shift' }
local cmdAlt = { 'cmd', 'alt' }

-- prefix+<key> mirrors ~/.config/herdr/config.toml onto Agentastic commands.
modal:bind({}, 't', press(cmd, 't'))                    -- new terminal tab
modal:bind({}, 'q', press(cmdShift, '['))               -- previous tab
modal:bind({}, 'e', press(cmdShift, ']'))               -- next tab
modal:bind({}, 'w', press(cmd, 'w'))                    -- close tab
modal:bind({}, 'x', press(cmd, 'w'))                    -- close tab
modal:bind({}, 'n', press(cmdShift, 't'))               -- new worktree
modal:bind({}, 'g', press({ 'ctrl' }, 'tab'))           -- worktree switcher
modal:bind({}, 'space', press({ 'ctrl' }, 'tab'))       -- worktree switcher
modal:bind({}, 'j', press(cmdAlt, 'down'))              -- next agent
modal:bind({}, 'k', press(cmdAlt, 'up'))                -- previous agent
modal:bind({}, 'f', press(cmd, 'p'))                    -- quick open
modal:bind({}, 'p', press(cmdShift, 'p'))               -- command palette
modal:bind({}, 's', press(cmd, ','))                    -- settings
modal:bind({}, 'z', press(cmdShift, 'h'))               -- hide interface (zoom)
modal:bind({}, 'v', press(cmdShift, 'd'))               -- show diff
modal:bind({ 'shift' }, 'b', press(cmd, '0'))           -- toggle navigator
modal:bind({}, 'escape', exitLayer)
modal:bind({ 'ctrl' }, 'c', exitLayer)
modal:bind({ 'ctrl' }, 'b', press({ 'ctrl' }, 'b'))     -- send a literal Ctrl+b

function M.enter()
  indicator = hs.alert.show('LEADER', TIMEOUT_SECONDS)
  timeout = hs.timer.doAfter(TIMEOUT_SECONDS, exitLayer)
  modal:enter()
end

local function sync(app)
  if app and app:bundleID() == BUNDLE_ID then
    prefix:enable()
  else
    exitLayer()
    prefix:disable()
  end
end

local watcher = hs.application.watcher.new(function(_, event, app)
  if event == hs.application.watcher.activated then
    sync(app)
  end
end)

function M.start()
  sync(hs.application.frontmostApplication())
  watcher:start()
end

return M
