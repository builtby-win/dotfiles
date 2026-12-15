import { describe, expect, it } from "vitest";
import fs from "fs";
import path from "path";

describe("terminal shortcuts and leader mode parity", () => {
  const weztermPath = path.resolve(__dirname, "../chezmoi/dot_config/wezterm/wezterm.lua");
  const kittyPath = path.resolve(__dirname, "../chezmoi/dot_config/kitty/kitty.conf");
  const alacrittyPath = path.resolve(__dirname, "../chezmoi/dot_config/alacritty/alacritty.toml");
  const ghosttyPath = path.resolve(__dirname, "../chezmoi/dot_config/ghostty/builtby-config");
  const karabinerPath = path.resolve(__dirname, "../chezmoi/dot_config/karabiner/karabiner.json");

  it("configures WezTerm with Cmd+d/Cmd+Shift+d splits and Ctrl+b leader layer", () => {
    const content = fs.readFileSync(weztermPath, "utf-8");
    expect(content).toContain("config.leader = { key = 'b', mods = 'CTRL', timeout_milliseconds = 1000 }");
    expect(content).toContain("key = 'd', mods = 'CMD', action = act.SplitPane { direction = 'Right' }");
    expect(content).toContain("key = 'd', mods = 'CMD|SHIFT', action = act.SplitPane { direction = 'Down' }");
    expect(content).toContain("key = 'Return', mods = 'CMD|SHIFT', action = act.TogglePaneZoomState");
    expect(content).toContain("key = 'd', mods = 'LEADER', action = act.SplitPane { direction = 'Right' }");
    expect(content).toContain("key = 'd', mods = 'LEADER|SHIFT', action = act.SplitPane { direction = 'Down' }");
    expect(content).toContain("key = 'z', mods = 'LEADER', action = act.TogglePaneZoomState");
    expect(content).toContain("key = 'b', mods = 'LEADER', action = act.ResetFontAndWindowSize");
  });

  it("configures Kitty with Cmd+d/Cmd+Shift+d splits and Ctrl+b leader sequences", () => {
    const content = fs.readFileSync(kittyPath, "utf-8");
    expect(content).toContain("map cmd+d launch --location=vsplit --cwd=current");
    expect(content).toContain("map cmd+shift+d launch --location=hsplit --cwd=current");
    expect(content).toContain("map cmd+shift+enter toggle_layout stack");
    expect(content).toContain("map ctrl+b>d launch --location=vsplit --cwd=current");
    expect(content).toContain("map ctrl+b>shift+d launch --location=hsplit --cwd=current");
    expect(content).toContain("map ctrl+b>z toggle_layout stack");
    expect(content).toContain("map ctrl+b>b resize_window reset");
    expect(content).toContain("enabled_layouts splits,stack");
  });

  it("configures Alacritty to forward Cmd+d/Cmd+Shift+d and zoom to tmux leader", () => {
    const content = fs.readFileSync(alacrittyPath, "utf-8");
    expect(content).toContain('{ key = "d", mods = "Command", chars = "\\u0002d" }');
    expect(content).toContain('{ key = "d", mods = "Command|Shift", chars = "\\u0002D" }');
    expect(content).toContain('{ key = "Return", mods = "Command|Shift", chars = "\\u0002z" }');
    expect(content).toContain('{ key = "=", mods = "Command|Control", chars = "\\u0002b" }');
    expect(content).toContain('{ key = "t", mods = "Command", action = "CreateNewTab" }');
  });

  it("configures Ghostty with Cmd+d/Cmd+Shift+d splits and Ctrl+b leader sequences", () => {
    const content = fs.readFileSync(ghosttyPath, "utf-8");
    expect(content).toContain("keybind = command+d=new_split:right");
    expect(content).toContain("keybind = command+shift+d=new_split:down");
    expect(content).toContain("keybind = command+shift+enter=toggle_split_zoom");
    expect(content).toContain("keybind = ctrl+b>d=new_split:right");
    expect(content).toContain("keybind = ctrl+b>shift+d=new_split:down");
    expect(content).toContain("keybind = ctrl+b>z=toggle_split_zoom");
    expect(content).toContain("keybind = ctrl+b>b=equalize_splits");
  });

  it("configures Karabiner jk chord to send Ctrl+b for all terminal emulators", () => {
    const content = fs.readFileSync(karabinerPath, "utf-8");
    expect(content).toContain('"^com\\\\.mitchellh\\\\.ghostty$"');
    expect(content).toContain('"^com\\\\.cmuxterm\\\\.app$"');
    expect(content).toContain('"^com\\\\.github\\\\.wez\\\\.wezterm$"');
    expect(content).toContain('"^net\\\\.kovidgoyal\\\\.kitty$"');
    expect(content).toContain('"^org\\\\.alacritty$"');
    expect(content).toContain('"^io\\\\.alacritty$"');
  });
});
