-- Game windows float, like a normal desktop app, on the gaming workspace.
-- Installed to ~/.config/hypr/games.lua by scripts/setup-linux-desktop.sh and
-- loaded from bindings.lua with: require("hypr.games")
--
-- Proton games (MapleStory, the Nexon launcher, Genshin Impact) use a steam_app_*
-- class: steam_app_default, or steam_app_<id> for games added to Heroic. Omarchy's
-- Steam rule already floats everything matching "steam", so this only centers them
-- and keeps them off the tiled layout and off any special workspace (such as the
-- terminal dropdown) that happens to be showing when the game opens.
--
-- Opening MapleStory switches to GAMING_WORKSPACE, where the Nexon launcher is.
--
-- MapleStory must be set to Windowed in its own settings (registry value
-- HKCU\Software\Wizet\MapleStoryClassic\soScreenMode = 0, in the Heroic prefix). In its
-- fullscreen mode the game scales the mouse by the monitor size, not its window, so in
-- any window smaller than the monitor the cursor drifts and the bottom and right of the
-- game cannot be reached.
--
-- Focus: wine games send activation requests (focus_on_activate) whenever they like.
-- They may not pull focus; the game still gets focus from a click, Cmd+Tab, or a
-- workspace switch.

local GAMING_WORKSPACE = "2"

o.window({ class = "^steam_app_" }, {
  float = true,
  center = true,
  workspace = GAMING_WORKSPACE,
  focus_on_activate = false,
})
