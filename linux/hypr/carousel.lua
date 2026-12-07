-- Carousel layout: one app at a time, neighbors peeking at the edges, with a
-- toggle into side-by-side. Built on Hyprland's scrolling layout.
-- Installed to ~/.config/hypr/carousel.lua by scripts/setup-linux-desktop.sh and
-- loaded from bindings.lua with: require("hypr.carousel")
--
--   carousel   every window is its own column, 85% of the screen wide and
--              centered, so the previous and next apps show as slivers.
--              Focus moves the strip. A lone window is already 85% (looknfeel.lua).
--   split      every column on the workspace shares the screen equally
--              (two apps = half each). Toggle again to return to the carousel.
--   zoom       full screen / maximize, unchanged (Cmd+Ctrl+F, jk z).
--
-- Toggle: Cmd+Opt+L (Omarchy's "Toggle workspace layout" slot) or jk s.
-- Cycle the focused column's width through 1/3, 1/2, 2/3, 85%, full: jk c.
-- jk d: open a terminal beside the focused window, 50% each; other apps stay scrolled off.

local CAROUSEL_WIDTH = 0.85

-- Cards float with 7.5% of the screen height above and below (162px on a 3840x2160
-- monitor), the same margin looknfeel.lua gives a lone window. Left and right stay
-- at the normal gap: column width is a fraction of the area inside them.
local VERTICAL_PADDING = 162

hl.config({
  general = {
    layout = "scrolling",
    gaps_out = { top = VERTICAL_PADDING, right = 10, bottom = VERTICAL_PADDING, left = 10 },
  },
  scrolling = {
    column_width = CAROUSEL_WIDTH,
    -- 0 = center the focused column, which is what leaves a sliver of both neighbors.
    focus_fit_method = 0,
    explicit_column_widths = "0.333, 0.5, 0.667, " .. CAROUSEL_WIDTH .. ", 1.0",
  },
})

-- Workspaces currently in split mode, by id.
local split = {}

local function workspace_id()
  local window = hl.get_active_window()
  return window and window.workspace and window.workspace.id
end

local function fit_split()
  hl.dispatch(hl.dsp.layout("fit all"))
end

local function fit_carousel()
  hl.dispatch(hl.dsp.layout("colresize all " .. CAROUSEL_WIDTH))
  hl.dispatch(hl.dsp.layout("fit_into_view"))
end

local function toggle()
  local id = workspace_id()
  if not id then
    return
  end

  split[id] = not split[id] or nil
  if split[id] then
    fit_split()
  else
    fit_carousel()
  end
end

-- Open a window beside the focused one at half the screen each, leaving every other
-- column at its own width, scrolled off-screen. In split mode all columns already
-- share the screen, so the window just joins it.
local pair_pending = false

-- Games under Wine (MapleStory) ask for activation as soon as another window opens;
-- with focus_on_activate that pulls focus back and re-centers the strip, undoing the
-- pair. Ignore activation requests while the pair is being laid out.
local ACTIVATE_GUARD_MS = 2000

local function open_beside(spawn)
  local id = workspace_id()
  if id and not split[id] then
    pair_pending = true
    hl.config({ misc = { focus_on_activate = false } })
    hl.timer(function()
      hl.config({ misc = { focus_on_activate = true } })
    end, { timeout = ACTIVATE_GUARD_MS, type = "oneshot" })
  end
  spawn()
end

-- The new column is focused, its left neighbor is the window we split from. "fit active"
-- scrolls the strip so that neighbor starts at the left edge (it also widens it to full);
-- scrolling is then frozen so the resizes and the refocus don't re-center anything.
local function fit_pair()
  local function layout(msg)
    hl.dispatch(hl.dsp.layout(msg))
  end
  layout("focus l")
  layout("fit active")
  layout("inhibit_scroll 1")
  layout("colresize 0.5")
  layout("focus r")
  layout("colresize 0.5")
  layout("inhibit_scroll 0")
end

-- A window opened in split mode joins the split instead of pushing the others off-screen.
hl.on("window.open", function(window)
  local id = window.workspace and window.workspace.id
  if pair_pending then
    pair_pending = false
    hl.timer(fit_pair, { timeout = 50, type = "oneshot" })
  elseif id and split[id] then
    hl.timer(fit_split, { timeout = 50, type = "oneshot" })
  end
end)

hl.on("window.close", function()
  hl.timer(function()
    local id = workspace_id()
    if id and split[id] then
      fit_split()
    end
  end, { timeout = 50, type = "oneshot" })
end)

hl.unbind("SUPER + ALT + L")
o.bind("SUPER + ALT + L", "Toggle carousel / side-by-side", toggle)

return { toggle = toggle, open_beside = open_beside }
