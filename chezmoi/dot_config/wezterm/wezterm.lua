local wezterm = require 'wezterm'
local act = wezterm.action
local config = wezterm.config_builder()

-- Appearance matching BuiltBy Ghostty / Catppuccin Frappe defaults
config.color_scheme = 'Catppuccin Frappe'
config.font = wezterm.font('JetBrains Mono')
config.font_size = 14.0
config.window_decorations = "RESIZE"
config.macos_window_background_blur = 20
config.window_background_opacity = 0.95
config.window_padding = {
  left = 8,
  right = 8,
  top = 8,
  bottom = 8,
}

-- Leader key: Ctrl+b (matching cmux and tmux leader workflow)
config.leader = { key = 'b', mods = 'CTRL', timeout_milliseconds = 1000 }

config.keys = {
  -- Direct Split Shortcuts (Ghostty / cmux identical)
  { key = 'd', mods = 'CMD', action = act.SplitPane { direction = 'Right' } },
  { key = 'd', mods = 'CMD|SHIFT', action = act.SplitPane { direction = 'Down' } },
  { key = 'Return', mods = 'CMD|SHIFT', action = act.TogglePaneZoomState },
  { key = '=', mods = 'CMD|CTRL', action = act.ResetFontAndWindowSize },
  { key = 'w', mods = 'CMD', action = act.CloseCurrentPane { confirm = false } },
  { key = 't', mods = 'CMD', action = act.SpawnTab 'CurrentPaneDomain' },

  -- Pane and Tab Navigation (Direct Shortcuts)
  { key = '[', mods = 'CMD', action = act.ActivatePaneDirection 'Prev' },
  { key = ']', mods = 'CMD', action = act.ActivatePaneDirection 'Next' },
  { key = '{', mods = 'CMD|SHIFT', action = act.ActivateTabRelative(-1) },
  { key = '}', mods = 'CMD|SHIFT', action = act.ActivateTabRelative(1) },
  { key = 'Tab', mods = 'CTRL', action = act.ActivateTabRelative(1) },
  { key = 'Tab', mods = 'CTRL|SHIFT', action = act.ActivateTabRelative(-1) },
  { key = 'LeftArrow', mods = 'CMD|ALT', action = act.ActivatePaneDirection 'Left' },
  { key = 'RightArrow', mods = 'CMD|ALT', action = act.ActivatePaneDirection 'Right' },
  { key = 'UpArrow', mods = 'CMD|ALT', action = act.ActivatePaneDirection 'Up' },
  { key = 'DownArrow', mods = 'CMD|ALT', action = act.ActivatePaneDirection 'Down' },

  -- Leader Mode Chords (Ctrl+b, matching cmux / tmux leader layer)
  { key = 'd', mods = 'LEADER', action = act.SplitPane { direction = 'Right' } },
  { key = 'd', mods = 'LEADER|SHIFT', action = act.SplitPane { direction = 'Down' } },
  { key = 'D', mods = 'LEADER', action = act.SplitPane { direction = 'Down' } },
  { key = 'z', mods = 'LEADER', action = act.TogglePaneZoomState },
  { key = 'b', mods = 'LEADER', action = act.ResetFontAndWindowSize },
  { key = 'x', mods = 'LEADER', action = act.CloseCurrentPane { confirm = false } },
  { key = 't', mods = 'LEADER', action = act.SpawnTab 'CurrentPaneDomain' },
  { key = 'q', mods = 'LEADER', action = act.ActivateTabRelative(-1) },
  { key = 'e', mods = 'LEADER', action = act.ActivateTabRelative(1) },
  { key = 'h', mods = 'LEADER', action = act.ActivatePaneDirection 'Left' },
  { key = 'j', mods = 'LEADER', action = act.ActivatePaneDirection 'Down' },
  { key = 'k', mods = 'LEADER', action = act.ActivatePaneDirection 'Up' },
  { key = 'l', mods = 'LEADER', action = act.ActivatePaneDirection 'Right' },
  { key = '1', mods = 'LEADER', action = act.ActivateTab(0) },
  { key = '2', mods = 'LEADER', action = act.ActivateTab(1) },
  { key = '3', mods = 'LEADER', action = act.ActivateTab(2) },
  { key = '4', mods = 'LEADER', action = act.ActivateTab(3) },
  { key = '5', mods = 'LEADER', action = act.ActivateTab(4) },
  { key = '6', mods = 'LEADER', action = act.ActivateTab(5) },
  { key = '7', mods = 'LEADER', action = act.ActivateTab(6) },
  { key = '8', mods = 'LEADER', action = act.ActivateTab(7) },
  { key = '9', mods = 'LEADER', action = act.ActivateTab(8) },

  -- Leader Ctrl+b passes through literal Ctrl+b
  { key = 'b', mods = 'LEADER|CTRL', action = act.SendKey { key = 'b', mods = 'CTRL' } },
}

return config
