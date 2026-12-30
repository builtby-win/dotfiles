-- jk window leader (Hyper+F13 / Hyper+F14) for Rift.
--
-- Karabiner sends Hyper+F13 on jk outside terminals and Hyper+F14 on jk jk
-- inside terminals. One key after the chord runs an action and closes the
-- leader; any unhandled key closes it without reaching the app. shift+r enters
-- a sticky resize mode until escape/return/q.
local M = {}

local RIFT = '/opt/homebrew/bin/rift-cli'
local REX = (os.getenv('HOME') or '') .. '/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex'
local VICINAE = '/Applications/Vicinae.app/Contents/MacOS/vicinae-cli'
local STABLEBAR = '/Applications/StableBar.app/Contents/MacOS/StableBar'
local STABLEBAR_APP = 'org.stablebar.app'
local HYPER = { 'ctrl', 'alt', 'cmd', 'shift' }
local SUPPRESS = '/tmp/rift-focus-suppress-' .. (os.getenv('USER') or '')
local STATE_DIR = (os.getenv('XDG_STATE_HOME') or ((os.getenv('HOME') or '') .. '/.local/state')) .. '/window-leader'
local STATE = STATE_DIR .. '/state.json'
local POPUP_DELAY = 0.05
local POPUP_DURATION = 60

local DIRECTIONS = {
  h = 'left', j = 'down', k = 'up', l = 'right',
  left = 'left', down = 'down', up = 'up', right = 'right',
}

-- Leader + key app jumps (all shown in the StableBar help panel).
local APPS = {
  a = 'com.google.antigravity',
  b = 'net.imput.helium',
  g = 'com.mitchellh.ghostty',
  m = 'com.apple.mail',
  o = 'com.stablyai.orca',
  p = 'com.apple.Photos',
  r = 'com.superlogical.rex',
}

-- Apps whose accessibility tree is known to stall; skip tab discovery there.
local AX_SKIP = {
  ['com.superlogical.rex'] = true,
}
local AX_MAX_VISITED = 300
local AX_MAX_DEPTH = 12

local tap
local resizing = false
local combining = false
local combine = nil
local popupTimer
local popupVisible = false
local popupPoller

local function quote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function commandLine(path, args)
  local parts = { quote(path) }
  for _, arg in ipairs(args) do
    parts[#parts + 1] = quote(arg)
  end
  return table.concat(parts, ' ')
end

local function run(path, args)
  hs.execute(commandLine(path, args), false)
end

local shellTasks = {}

-- Fire and forget. StableBar's CLI dumps its full resolved config (~380 KB) to
-- stdout on popup exit; an unread hs.task pipe fills and blocks that process
-- forever, so every leader invocation leaked a frozen StableBar. Drop output.
local function spawn(path, args, done)
  local task
  task = hs.task.new('/bin/sh', function(code)
    for index, queued in ipairs(shellTasks) do
      if queued == task then
        table.remove(shellTasks, index)
        break
      end
    end
    if done then
      done(code)
    end
  end, { '-c', 'exec ' .. commandLine(path, args) .. ' </dev/null >/dev/null 2>&1' })
  shellTasks[#shellTasks + 1] = task
  task:start()
end

local function notifyLeader()
  spawn(STABLEBAR, { '--trigger', 'leader' })
end

local function writeState(active, mode, extra)
  local tmp = STATE .. '.tmp'
  local file = io.open(tmp, 'w')
  if not file then
    return
  end
  local state = { active = active and true or false }
  if active then
    state.mode = mode or 'leader'
    state.since = hs.timer.secondsSinceEpoch()
  end
  if extra then
    for key, value in pairs(extra) do
      state[key] = value
    end
  end
  file:write(hs.json.encode(state))
  file:close()
  os.rename(tmp, STATE)
end

local function cancelPopupTimer()
  if popupTimer then
    popupTimer:stop()
    popupTimer = nil
  end
end

local function centerPopupWindow(win)
  local frame = win:frame()
  local screen = win:screen() or hs.screen.mainScreen()
  if not screen then
    return false
  end
  local screenFrame = screen:frame()
  local x = screenFrame.x + (screenFrame.w - frame.w) / 2
  if math.abs(frame.x - x) > 0.5 then
    win:setFrame(hs.geometry.rect(x, frame.y, frame.w, frame.h), 0)
  end
  return true
end

local function stopPopupPoller()
  if popupPoller then
    popupPoller:stop()
    popupPoller = nil
  end
end

local function centerPopup()
  if not popupVisible then
    return 0
  end
  local app = hs.application.get(STABLEBAR_APP)
  if not app then
    return 0
  end
  local found = 0
  for _, win in ipairs(app:allWindows()) do
    local title = win:title()
    if title == 'leader popup' or title == 'leader popup shadow' then
      centerPopupWindow(win)
      found = found + 1
    end
  end
  return found
end

local function closePopup()
  cancelPopupTimer()
  stopPopupPoller()
  if popupVisible then
    popupVisible = false
    spawn(STABLEBAR, { '--popup', 'leader', '--close' })
  end
end

local function schedulePopup()
  cancelPopupTimer()
  stopPopupPoller()
  popupTimer = hs.timer.doAfter(POPUP_DELAY, function()
    popupTimer = nil
    if not tap then
      return
    end
    popupVisible = true
    local function open(attempt)
      if not popupVisible then
        return
      end
      spawn(STABLEBAR, { '--popup', 'leader', '--open', '--duration', tostring(POPUP_DURATION) }, function(code)
        if code == 0 then
          -- Leader closed while the open was in flight; make sure the late
          -- popup does not linger on screen.
          if not popupVisible then
            spawn(STABLEBAR, { '--popup', 'leader', '--close' })
          end
          return
        end
        -- The bar widget can lag behind state.json, and StableBar rejects the
        -- popup with "Widget leader is not on the bar" until it is visible.
        if popupVisible and attempt < 10 then
          hs.timer.doAfter(0.05, function()
            if popupVisible then
              open(attempt + 1)
            end
          end)
        end
      end)
    end
    open(1)
    local started = hs.timer.secondsSinceEpoch()
    local foundAt = nil
    popupPoller = hs.timer.doEvery(0.016, function()
      if not popupVisible then
        stopPopupPoller()
        return
      end
      local now = hs.timer.secondsSinceEpoch()
      if centerPopup() > 0 and not foundAt then
        foundAt = now
      end
      if now - started > 1.5 or (foundAt and now - foundAt > 0.12) then
        stopPopupPoller()
      end
    end)
  end)
end

local function rift(...)
  run(RIFT, { 'execute', ... })
end

local function suppressFocusReorder(seconds)
  local file = io.open(SUPPRESS, 'w')
  if not file then
    return
  end
  file:write(string.format('%.3f', hs.timer.secondsSinceEpoch() + (seconds or 0.6)))
  file:close()
end

local function stop()
  if tap then
    tap:stop()
    tap = nil
  end
  resizing = false
  combining = false
  combine = nil
  closePopup()
  writeState(false)
  notifyLeader()
end

local function enterResize()
  resizing = true
  writeState(true, 'resize')
  notifyLeader()
end

local function collectTabs(container, depth, tabs)
  if depth > 6 then
    return
  end
  for _, child in ipairs(container:attributeValue('AXChildren') or {}) do
    if child:attributeValue('AXRole') == 'AXRadioButton' then
      tabs[#tabs + 1] = child
    else
      collectTabs(child, depth + 1, tabs)
    end
  end
end

-- An AXTabGroup is the generic "this window has tabs" signal (native tabs,
-- Chromium, Electron), so any app exposing one gets tab navigation without a
-- per-app shortcut table.
local function findTabs(front)
  if not front or AX_SKIP[front:bundleID()] then
    return nil
  end
  local ok, tabs = pcall(function()
    local appEl = hs.axuielement.applicationElement(front)
    local root = appEl:attributeValue('AXFocusedWindow') or appEl:attributeValue('AXMainWindow')
    if not root then
      return nil
    end
    local queue = { { el = root, depth = 0 } }
    local seen = {}
    local visited = 0
    local head = 1
    while head <= #queue and visited < AX_MAX_VISITED do
      local item = queue[head]
      head = head + 1
      local el = item.el
      if el and not seen[el] then
        seen[el] = true
        visited = visited + 1
        if el:attributeValue('AXRole') == 'AXTabGroup' then
          local found = {}
          collectTabs(el, 0, found)
          if #found >= 2 then
            return found
          end
        end
        if item.depth < AX_MAX_DEPTH then
          for _, child in ipairs(el:attributeValue('AXChildren') or {}) do
            queue[#queue + 1] = { el = child, depth = item.depth + 1 }
          end
        end
      end
    end
    return nil
  end)
  if ok then
    return tabs
  end
  return nil
end

local function switchTab(front, back)
  local tabs = findTabs(front)
  if not tabs then
    return false
  end
  local selected = nil
  for index, tab in ipairs(tabs) do
    local value = tab:attributeValue('AXValue')
    if tab:attributeValue('AXSelected') == true or value == true or value == 1 then
      selected = index
      break
    end
  end
  if not selected then
    for index, tab in ipairs(tabs) do
      if tab:attributeValue('AXFocused') == true then
        selected = index
        break
      end
    end
  end
  if not selected then
    return false
  end
  local target = ((selected - 1 + (back and -1 or 1)) % #tabs) + 1
  local ok, pressed = pcall(function()
    return tabs[target]:performAction('AXPress')
  end)
  return ok and pressed ~= false
end

local function navigate(back)
  local front = hs.application.frontmostApplication()
  stop()
  if not switchTab(front, back) then
    rift('workspace', back and 'prev' or 'next')
  end
end

local function toggleLayout()
  local out = hs.execute(quote(RIFT) .. ' query workspace-layout', false) or ''
  local mode = 'scrolling'
  local ok, list = pcall(hs.json.decode, out)
  if ok and type(list) == 'table' then
    for _, ws in ipairs(list) do
      if ws.is_active and ws.layout_mode then
        mode = ws.layout_mode
        break
      end
    end
  end
  rift('workspace', 'set-layout', mode == 'scrolling' and 'traditional' or 'scrolling')
end

local function newTerminal()
  run(REX, { 'window', 'new' })
end

local function queryWindows()
  local out = hs.execute(quote(RIFT) .. ' query windows', false) or ''
  local ok, list = pcall(hs.json.decode, out)
  if not ok or type(list) ~= 'table' then
    return {}
  end
  local windows = {}
  for _, raw in ipairs(list) do
    if type(raw) == 'table' and type(raw.id) == 'table' and not raw.externally_managed then
      local position = raw.layout_position
      windows[#windows + 1] = {
        pid = raw.id.pid,
        idx = raw.id.idx,
        app = raw.app_name or '',
        title = raw.title or '',
        floating = raw.is_floating == true,
        focused = raw.is_focused == true,
        column = type(position) == 'table' and position.column or nil,
        row = type(position) == 'table' and position.row or nil,
      }
    end
  end
  return windows
end

local function windowKey(win)
  return tostring(win.pid) .. ':' .. tostring(win.idx)
end

local function sameWindow(a, b)
  return a and b and a.pid == b.pid and a.idx == b.idx
end

local function findWindow(windows, wanted)
  if not wanted then
    return nil
  end
  for _, win in ipairs(windows) do
    if sameWindow(win, wanted) then
      return win
    end
  end
  return nil
end

local function columnCounts(windows)
  local counts = {}
  for _, win in ipairs(windows) do
    if not win.floating and win.column ~= nil then
      counts[win.column] = (counts[win.column] or 0) + 1
    end
  end
  return counts
end

local function buildCombine(sourceHint, selectedKey)
  local windows = queryWindows()
  local source = findWindow(windows, sourceHint)
  if not source then
    for _, win in ipairs(windows) do
      if win.focused then
        source = win
        break
      end
    end
  end
  if not source then
    for _, win in ipairs(windows) do
      if not win.floating then
        source = win
        break
      end
    end
  end
  source = source or windows[1]
  if not source then
    return nil
  end

  local counts = columnCounts(windows)
  local candidates = {}
  for _, win in ipairs(windows) do
    if not sameWindow(win, source) then
      local sameTile = not source.floating and not win.floating
        and source.column ~= nil and source.column == win.column
      candidates[#candidates + 1] = {
        pid = win.pid,
        idx = win.idx,
        app = win.app,
        title = win.title,
        floating = win.floating,
        same_tile = sameTile,
        stacked = (not win.floating and win.column ~= nil and (counts[win.column] or 0) > 1) or false,
      }
    end
  end

  local selected = nil
  for index, win in ipairs(candidates) do
    if selectedKey and windowKey(win) == selectedKey then
      selected = index
      break
    end
  end
  if not selected then
    for index, win in ipairs(candidates) do
      if not win.same_tile and not win.floating then
        selected = index
        break
      end
    end
  end
  if not selected then
    for index, win in ipairs(candidates) do
      if not win.same_tile then
        selected = index
        break
      end
    end
  end
  selected = selected or 1

  local sourceFloating = source.floating
  local sourceStacked = (not source.floating and source.column ~= nil and (counts[source.column] or 0) > 1) or false
  return {
    source = {
      pid = source.pid,
      idx = source.idx,
      app = source.app,
      title = source.title,
      floating = sourceFloating,
      stacked = sourceStacked,
    },
    windows = candidates,
    selected = selected,
  }
end

local function publishCombine()
  if not combine then
    return
  end
  writeState(true, 'combine', {
    source = combine.source,
    windows = combine.windows,
    selected = combine.selected,
  })
  notifyLeader()
end

local function focusWindow(win)
  if not win then
    return
  end
  rift('window', 'focus', '--window-id', hs.json.encode({ pid = win.pid, idx = win.idx }))
end

local function pause()
  hs.timer.usleep(30000)
end

local function focusedState()
  local windows = queryWindows()
  local focused = nil
  for _, win in ipairs(windows) do
    if win.focused then
      focused = win
    end
  end
  return windows, focused
end

local function toggleFloating(win)
  focusWindow(win)
  pause()
  rift('window', 'toggle-float')
  pause()
end

local function splitSideBySide()
  local _, focused = focusedState()
  if focused and focused.floating then
    toggleFloating(focused)
    _, focused = focusedState()
  end
  if not focused then
    return
  end
  for _ = 1, 12 do
    local target = nil
    local counts = {}
    for _, win in ipairs(queryWindows()) do
      if not win.floating and win.column ~= nil then
        counts[win.column] = (counts[win.column] or 0) + 1
        if counts[win.column] > 1 then
          target = win
          break
        end
      end
    end
    if not target then
      break
    end
    focusWindow(target)
    pause()
    rift('layout', 'toggle-stack')
    pause()
  end
  local restore = findWindow(queryWindows(), focused)
  if restore then
    focusWindow(restore)
    pause()
  end
end

local function splitVertical()
  local windows, focused = focusedState()
  if focused and focused.floating then
    toggleFloating(focused)
    windows, focused = focusedState()
  end
  if not focused or focused.floating or focused.column == nil then
    return
  end
  local rows = 0
  for _, win in ipairs(windows) do
    if not win.floating and win.column == focused.column then
      rows = rows + 1
    end
  end
  if rows > 1 then
    return
  end
  rift('layout', 'toggle-stack')
end

local function refreshCombine()
  if not combine then
    return
  end
  local sourceHint = combine.source
  local selectedKey = combine.windows[combine.selected] and windowKey(combine.windows[combine.selected]) or nil
  combine = buildCombine(sourceHint, selectedKey)
  if not combine then
    stop()
    return
  end
  publishCombine()
end

local function combineNow()
  if not combine then
    return false
  end
  local source = combine.source
  local target = combine.windows[combine.selected]
  if not source or not target then
    return false
  end

  suppressFocusReorder(3)
  if source.floating then
    toggleFloating(source)
  end
  if target.floating then
    toggleFloating(target)
  end

  local windows = queryWindows()
  local src = findWindow(windows, source)
  local dst = findWindow(windows, target)
  if not src or not dst or src.floating or dst.floating then
    return false
  end
  if src.column == nil or dst.column == nil then
    return false
  end
  if src.column == dst.column then
    return true
  end

  -- A window inside a stack creates a new column when moved sideways, so
  -- detach it into its own column first; then swapping columns approaches
  -- the target without shifting it.
  local counts = columnCounts(windows)
  if (counts[src.column] or 0) > 1 then
    focusWindow(src)
    pause()
    rift('layout', 'unjoin')
    pause()
    windows = queryWindows()
    src = findWindow(windows, src)
    dst = findWindow(windows, dst)
    if not src or not dst or src.column == nil or dst.column == nil then
      return false
    end
    if src.column == dst.column then
      return true
    end
  end

  for _ = 1, 24 do
    focusWindow(src)
    pause()
    if src.column < dst.column then
      if dst.column - src.column == 1 then
        rift('layout', 'join-window', 'right')
        pause()
        return true
      end
      rift('layout', 'move-node', 'right')
    else
      if src.column - dst.column == 1 then
        rift('layout', 'join-window', 'left')
        pause()
        return true
      end
      rift('layout', 'move-node', 'left')
    end
    pause()
    windows = queryWindows()
    src = findWindow(windows, src)
    dst = findWindow(windows, dst)
    if not src or not dst or src.floating or dst.floating or src.column == nil or dst.column == nil then
      return false
    end
    if src.column == dst.column then
      return true
    end
  end
  return false
end

local function startCombine()
  combining = true
  resizing = false
  combine = buildCombine(nil, nil)
  if not combine then
    stop()
    return
  end
  publishCombine()
end

local function moveCombineSelection(delta)
  if not combine or #combine.windows == 0 then
    return
  end
  local count = #combine.windows
  combine.selected = ((combine.selected - 1 + delta) % count) + 1
  publishCombine()
end

local function selectCombine(index)
  if not combine or index < 1 or index > #combine.windows then
    return
  end
  combine.selected = index
  publishCombine()
end

local function switchCombineSource()
  if not combine then
    return
  end
  local target = combine.windows[combine.selected]
  if not target then
    return
  end
  local oldSource = combine.source
  combine = buildCombine(target, windowKey(oldSource))
  if not combine then
    stop()
    return
  end
  publishCombine()
end

local function unjoinCombineSource()
  if not combine then
    return
  end
  suppressFocusReorder(1)
  focusWindow(combine.source)
  pause()
  rift('layout', 'unjoin')
  pause()
  refreshCombine()
end

local function finishCombine()
  if combineNow() then
    stop()
    return
  end
  stop()
end

local function handleCombine(key)
  if key == 'escape' or key == 'q' then
    stop()
    return true
  end
  if key == 'j' or key == 'down' then
    moveCombineSelection(1)
    return true
  end
  if key == 'k' or key == 'up' then
    moveCombineSelection(-1)
    return true
  end
  if key == 'return' or key == 'space' then
    finishCombine()
    return true
  end
  if key == 'tab' then
    switchCombineSource()
    return true
  end
  if key == 'u' then
    unjoinCombineSource()
    return true
  end
  local number = tonumber(key)
  if number and number >= 1 and number <= 9 then
    selectCombine(number)
    return true
  end
  return true
end

function M.combine_pick(pid, idx)
  if not combining or not combine then
    return false
  end
  for index, win in ipairs(combine.windows) do
    if win.pid == tonumber(pid) and win.idx == tonumber(idx) then
      combine.selected = index
      publishCombine()
      finishCombine()
      return true
    end
  end
  return false
end

local function handle(key, shift)
  if combining then
    return handleCombine(key)
  end

  if resizing then
    if key == 'escape' or key == 'return' or key == 'q' then
      stop()
      return true
    end
    if key == 'h' or key == 'left' then
      rift('window', 'resize-shrink', '--orientation', 'horizontal')
    elseif key == 'l' or key == 'right' then
      rift('window', 'resize-grow', '--orientation', 'horizontal')
    elseif key == 'k' or key == 'up' then
      rift('window', 'resize-grow', '--orientation', 'vertical')
    elseif key == 'j' or key == 'down' then
      rift('window', 'resize-shrink', '--orientation', 'vertical')
    end
    return true
  end

  if key == 'escape' then
    stop()
    return true
  end

  local direction = DIRECTIONS[key]
  if direction then
    if shift then
      rift('layout', 'move-node', direction)
    else
      suppressFocusReorder()
      rift('window', 'focus', direction)
    end
    stop()
    return true
  end

  if key == 'v' and not shift then
    startCombine()
    return true
  elseif key == 'd' then
    if shift then splitVertical() else splitSideBySide() end
  elseif key == 't' or key == 'return' then
    newTerminal()
  elseif key == 'x' or key == 'w' then
    rift('window', 'close')
  elseif key == 'z' then
    rift('window', 'toggle-fullscreen-within-gaps')
  elseif key == 'f' then
    rift('window', 'toggle-float')
  elseif key == 's' then
    toggleLayout()
  elseif key == 'c' then
    rift('layout', 'switch-preset-column-width')
  elseif key == 'space' then
    run(VICINAE, { 'toggle' })
  elseif not shift and APPS[key] then
    hs.application.launchOrFocusByBundleID(APPS[key])
  elseif key == 'q' or key == '[' then
    navigate(true)
    return true
  elseif key == 'e' or key == ']' then
    navigate(false)
    return true
  elseif key == 'tab' then
    rift('workspace', 'last')
  elseif shift and key == 'r' then
    enterResize()
    return true
  else
    local workspace = tonumber(key)
    if workspace and workspace >= 1 and workspace <= 9 then
      local index = tostring(workspace - 1)
      if shift then
        rift('workspace', 'move-window', index)
      else
        rift('workspace', 'switch', index)
      end
    end
  end

  stop()
  return true
end

local function enter()
  if tap then
    stop()
    return
  end
  resizing = false
  combining = false
  combine = nil
  writeState(true, 'leader')
  schedulePopup()
  tap = hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function(event)
    local flags = event:getFlags()
    if flags.cmd or flags.alt or flags.ctrl then
      stop()
      return false
    end
    local key = hs.keycodes.map[event:getKeyCode()]
    if not key then
      stop()
      return true
    end
    return handle(key, flags.shift)
  end)
  tap:start()
  notifyLeader()
end

function M.start()
  hs.execute('mkdir -p ' .. quote(STATE_DIR), false)
  hs.application.get(STABLEBAR_APP)
  writeState(false)
  notifyLeader()
  hs.hotkey.bind(HYPER, 'f13', enter)
  hs.hotkey.bind(HYPER, 'f14', enter)
end

return M
