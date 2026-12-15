import { execFileSync } from "node:child_process";
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { afterEach, describe, expect, it } from "vitest";

const tracker = path.resolve(
  __dirname,
  "../chezmoi/dot_local/bin/executable_worktree-focus",
);
const tempDirs: string[] = [];

function run(command: string, args: string[], cwd?: string): string {
  return execFileSync(command, args, { cwd, encoding: "utf8" }).trim();
}

function git(cwd: string, ...args: string[]): string {
  return run("git", args, cwd);
}

function fixture() {
  const root = mkdtempSync(path.join(tmpdir(), "worktree-focus-"));
  tempDirs.push(root);
  const origin = path.join(root, "origin.git");
  const seed = path.join(root, "seed");
  const conductor = path.join(root, "conductor");
  const worktreeRoot = path.join(conductor, "workspaces", "demo");
  const clean = path.join(worktreeRoot, "clean-feature");
  const dirty = path.join(worktreeRoot, "dirty-feature");
  const state = path.join(root, "context.json");

  mkdirSync(worktreeRoot, { recursive: true });
  run("git", ["init", "--bare", origin]);
  run("git", ["init", "-b", "main", seed]);
  git(seed, "config", "user.email", "focus@example.test");
  git(seed, "config", "user.name", "Focus Test");
  writeFileSync(path.join(seed, "base.txt"), "base\n");
  git(seed, "add", "base.txt");
  git(seed, "commit", "-m", "base");
  git(seed, "remote", "add", "origin", origin);
  git(seed, "push", "-u", "origin", "main");

  git(seed, "worktree", "add", "-b", "feature/clean", clean, "main");
  writeFileSync(path.join(clean, "feature.txt"), "feature\n");
  git(clean, "add", "feature.txt");
  git(clean, "commit", "-m", "exciting clean feature");

  git(seed, "worktree", "add", "-b", "feature/dirty", dirty, "main");
  writeFileSync(path.join(dirty, "dirty.txt"), "unsaved\n");

  writeFileSync(path.join(seed, "main.txt"), "main update\n");
  git(seed, "add", "main.txt");
  git(seed, "commit", "-m", "advance main");
  git(seed, "push", "origin", "main");

  const env = {
    ...process.env,
    CONDUCTOR_ROOT: conductor,
    WORKTREE_FOCUS_STATE: state,
  };
  const worktreeFocus = (...args: string[]) =>
    execFileSync(tracker, args, { env, encoding: "utf8" }).trim();
  return { clean, dirty, state, worktreeFocus };
}

afterEach(() => {
  for (const directory of tempDirs.splice(0)) rmSync(directory, { recursive: true, force: true });
});

describe("worktree-focus", () => {
  it("reports recent work and persists excited features", () => {
    const { state, worktreeFocus } = fixture();
    const initial = JSON.parse(worktreeFocus("report", "--json"));

    expect(initial.counts.recent).toBe(2);
    expect(initial.counts.dirty).toBe(1);
    expect(initial.counts.unmerged).toBe(2);

    worktreeFocus("save", "demo/clean-feature", "Feature worth keeping");
    const saved = JSON.parse(worktreeFocus("report", "--json"));
    expect(saved.counts.saved).toBe(1);
    expect(saved.worktrees[0]).toMatchObject({
      id: "demo/clean-feature",
      feature: "Feature worth keeping",
      saved: true,
    });
    expect(Object.values(JSON.parse(readFileSync(state, "utf8")).saved)).toContainEqual(
      expect.objectContaining({ note: "Feature worth keeping" }),
    );
  });

  it("rebases clean worktrees and preserves dirty work", () => {
    const { clean, dirty, worktreeFocus } = fixture();
    const result = JSON.parse(worktreeFocus("sync", "--json"));
    expect(result.updated).toEqual(["demo/clean-feature"]);
    expect(JSON.parse(worktreeFocus("report", "--json")).last_sync_at).toMatch(/Z$/);

    expect(result.skipped).toContainEqual({
      id: "demo/dirty-feature",
      reason: "dirty worktree",
    });
    expect(git(clean, "rev-list", "--left-right", "--count", "HEAD...origin/main")).toBe(
      "1\t0",
    );
    expect(git(dirty, "status", "--porcelain")).toContain("dirty.txt");
  });
});
