import { describe, it, expect } from "vitest";
import { readFileSync } from "fs";
import { join } from "path";
import { spawnSync } from "child_process";

describe("rex native session & cwd colocation config", () => {
  const initLuaPath = join(process.cwd(), "chezmoi", "dot_config", "rex", "init.lua");
  const content = readFileSync(initLuaPath, "utf-8");

  it("avoids forbidden Lua os.execute / io.popen calls", () => {
    expect(content).not.toMatch(/\bos\.execute\b/);
    expect(content).not.toMatch(/\bio\.popen\b/);
  });

  it("uses native rex.ui.pick and rex.ui.input for sessions, worktrees, and busy-pane close", () => {
    expect(content).toContain('name = "session_open"');
    expect(content).toContain('name = "worktree_new"');
    expect(content).toContain('name = "pane_close_confirm"');
    expect(content).toContain("rex.ui.pick{");
    expect(content).toContain("rex.ui.input{");
    expect(content).not.toContain("rex-confirm-close");
    expect(content).not.toContain("rex-new-worktree");
  });

  it("binds new sessions, tabs, and splits to colocated CWD-aware actions", () => {
    expect(content).toContain('rex.bind("leader/shift+n", "session_open")');
    expect(content).toContain('rex.bind("cmd+t", "tab_new")');
    expect(content).toContain('rex.bind("leader/t", "tab_new")');
    expect(content).toContain('rex.bind("leader/shift+t", "tab_new", { follow = true })');
    expect(content).toContain('rex.bind("cmd+d", "pane_split", { direction = "right" })');
    expect(content).toContain('rex.bind("cmd+shift+d", "pane_split", { direction = "down" })');
    expect(content).toContain('rex.bind("leader/f", "pane.go_to")');
  });

  it("resolves CWD via OSC 7 terminal.pwd, ancestor shell cwd, and persisted session roots", () => {
    expect(content).toContain('rex.block.call(TERMINAL, "pwd"');
    expect(content).toContain("proc.ancestors");
    expect(content).toContain("session-roots.json");
    expect(content).not.toMatch(/\/Users\/[A-Za-z0-9._-]+\//);
  });

  it("passes `rex config check` when the rex CLI is installed", () => {
    const probe = spawnSync("rex", ["version"], { encoding: "utf-8" });
    if (probe.status !== 0) return;

    const check = spawnSync("rex", ["config", "check", initLuaPath], { encoding: "utf-8" });
    expect(check.status, check.stderr || check.stdout).toBe(0);
    expect(check.stdout).toContain("actions: 15");
  });
});
