import { describe, expect, it } from "vitest";
import fs from "fs";
import path from "path";

const configPath = path.resolve(__dirname, "../chezmoi/dot_config/cmux/cmux.json");

describe("cmux keybindings", () => {
  it("defines the tmux-style leader and indexed navigation layers", () => {
    const config = JSON.parse(fs.readFileSync(configPath, "utf-8"));
    const bindings = config.shortcuts.bindings;

    expect(bindings.selectWorkspaceByNumber).toBeNull();
    expect(bindings.selectSurfaceByNumber).toEqual(["ctrl+b", "1"]);
    expect(bindings.focusLeft).toEqual(["ctrl+b", "h"]);
    expect(bindings.focusDown).toEqual(["ctrl+b", "j"]);
    expect(bindings.focusUp).toEqual(["ctrl+b", "k"]);
    expect(bindings.focusRight).toEqual(["ctrl+b", "l"]);
  });
});
