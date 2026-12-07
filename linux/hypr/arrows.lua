-- Emacs-style Ctrl+N / Ctrl+P as Down / Up arrows in GUI apps, like macOS text fields.
-- Installed to ~/.config/hypr/arrows.lua by scripts/setup-linux-desktop.sh and
-- loaded from bindings.lua with: require("hypr.arrows")
--
-- Terminals get Ctrl+N / Ctrl+P unchanged: readline, fzf, vim and herdr already
-- treat them as next / previous. Cmd+N / Cmd+P (macos.lua) still reach apps as
-- Ctrl+N / Ctrl+P because Hyprland forwards them straight to the window.

local function is_terminal()
  local window = hl.get_active_window()
  if not window then
    return false
  end

  for _, tag in ipairs(window.tags or {}) do
    if tag:gsub("%*$", "") == "terminal" then
      return true
    end
  end

  return false
end

-- Down/up split with a timer: same workaround macos.lua uses, Hyprland
-- send_shortcut sometimes leaves synthetic key state stuck.
local function tap(mods, key)
  hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = "down" }))
  hl.timer(function()
    hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = "up" }))
  end, { timeout = 10, type = "oneshot" })
end

for key, arrow in pairs({ N = "Down", P = "Up" }) do
  hl.bind("CTRL + " .. key, function()
    if is_terminal() then
      tap("CTRL", key)
    else
      tap("", arrow)
    end
  end, { repeating = true })
end
