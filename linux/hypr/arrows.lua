-- Emacs-style Ctrl+N / Ctrl+P as Down / Up arrows everywhere, like macOS text fields.
-- Installed to ~/.config/hypr/arrows.lua by scripts/setup-linux-desktop.sh and
-- loaded from bindings.lua with: require("hypr.arrows")
--
-- Terminals get the arrows too: TUIs like the Antigravity CLI (agy) ignore Ctrl+N / Ctrl+P,
-- while readline and fzf treat Down / Up the same. Tradeoff: vim insert-mode completion
-- (Ctrl+N / Ctrl+P) is lost. Cmd+N / Cmd+P (macos.lua) still reach apps as
-- Ctrl+N / Ctrl+P because Hyprland forwards them straight to the window.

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
    tap("", arrow)
  end, { repeating = true })
end
