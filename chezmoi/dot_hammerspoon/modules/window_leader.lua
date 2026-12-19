-- jk window leader (Hyper+F13 / Hyper+F14) for Rift.
--
-- Karabiner sends Hyper+F13 on jk outside terminals and Hyper+F14 on jk jk
-- inside terminals. One key after the chord runs an action and closes the
-- leader; any unhandled key closes it without reaching the app. shift+r enters
-- a sticky resize mode until escape/return/q.
local M = {}

local RIFT = '/opt/homebrew/bin/rift-cli'
local REX = '/Users/winstonzhao/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex'
local VICINAE = '/Applications/Vicinae.app/Contents/MacOS/vicinae-cli'
local STABLEBAR = '/Applications/StableBar.app/Contents/MacOS/StableBar'
local HYPER = { 'ctrl', 'alt', 'cmd', 'shift' }
local SUPPRESS = '/tmp/rift-focus-suppress-' .. (os.getenv('USER') or '')
local STATE_DIR = (os.getenv('XDG_STATE_HOME') or ((os.getenv('HOME') or '') .. '/.local/state')) .. '/window-leader'
local STATE = STATE_DIR .. '/state.json'
local POPUP_DELAY = 0.25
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

local tap
local resizing = false
local popupTimer
local popupVisible = false

local function quote(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function run(path, args)
  local parts = { quote(path) }
  for _, arg in ipairs(args) do
    parts[#parts + 1] = quote(arg)
  end
  hs.execute(table.concat(parts, ' '), false)
end

local function notifyLeader()
  run(STABLEBAR, { '--trigger', 'leader' })
end

local function writeState(active, mode)
  local tmp = STATE .. '.tmp'
  local file = io.open(tmp, 'w')
  if not file then
    return
  end
  if active then
    file:write(string.format('{"active":true,"mode":"%s","since":%.3f}', mode or 'leader', hs.timer.secondsSinceEpoch()))
  else
    file:write('{"active":false}')
  end
  file:close()
  os.rename(tmp, STATE)
end

local function cancelPopupTimer()
  if popupTimer then
    popupTimer:stop()
    popupTimer = nil
  end
end

local function closePopup()
  cancelPopupTimer()
  if popupVisible then
    popupVisible = false
    run(STABLEBAR, { '--popup', 'leader', '--close' })
  end
end

local function centerPopup()
  if not popupVisible then
    return true
  end
  for _, win in ipairs(hs.window.allWindows()) do
    if win:title() == 'leader popup' then
      local frame = win:frame()
      local screen = win:screen() or hs.screen.mainScreen()
      local screenFrame = screen:frame()
      local centered = hs.geometry.rect(
        screenFrame.x + (screenFrame.w - frame.w) / 2,
        frame.y,
        frame.w,
        frame.h
      )
      win:setFrame(centered, 0)
      return true
    end
  end
  return false
end

local function schedulePopup()
  cancelPopupTimer()
  popupTimer = hs.timer.doAfter(POPUP_DELAY, function()
    popupTimer = nil
    if not tap then
      return
    end
    popupVisible = true
    run(STABLEBAR, { '--popup', 'leader', '--open', '--duration', tostring(POPUP_DURATION) })
    if not centerPopup() then
      local tries = 0
      local function retry()
        if popupVisible and not centerPopup() and tries < 8 then
          tries = tries + 1
          hs.timer.doAfter(0.015, retry)
        end
      end
      retry()
    end
  end)
end

local function rift(...)
  run(RIFT, { 'execute', ... })
end

local function suppressFocusReorder()
  local file = io.open(SUPPRESS, 'w')
  if not file then
    return
  end
  file:write(string.format('%.3f', hs.timer.secondsSinceEpoch() + 0.6))
  file:close()
end

local function stop()
  if tap then
    tap:stop()
    tap = nil
  end
  resizing = false
  closePopup()
  writeState(false)
  notifyLeader()
end

local function enterResize()
  resizing = true
  writeState(true, 'resize')
  notifyLeader()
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

local function isRexFrontmost()
  local app = hs.application.frontmostApplication()
  return app ~= nil and app:bundleID() == 'com.superlogical.rex'
end

local function newTerminal()
  run(REX, { 'window', 'new' })
end

local function newTerminalBelow()
  if isRexFrontmost() then
    run(REX, { 'split', '--split=below' })
  else
    newTerminal()
  end
end

local function handle(key, shift)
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

  if key == 'd' then
    if shift then newTerminalBelow() else newTerminal() end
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
    rift('workspace', 'prev')
  elseif key == 'e' or key == ']' then
    rift('workspace', 'next')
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
  writeState(true, 'leader')
  notifyLeader()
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
end

function M.start()
  hs.execute('mkdir -p ' .. quote(STATE_DIR), false)
  writeState(false)
  notifyLeader()
  hs.hotkey.bind(HYPER, 'f13', enter)
  hs.hotkey.bind(HYPER, 'f14', enter)
end

return M
