import { describe, it, expect } from "vitest";
import fs from "fs";
import path from "path";

const REPO_ROOT = path.resolve(__dirname, "..");

function walkFiles(dir: string): string[] {
  if (!fs.existsSync(dir)) return [];
  const results: string[] = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const fullPath = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      results.push(...walkFiles(fullPath));
    } else {
      results.push(fullPath);
    }
  }
  return results;
}

describe("cross-platform hygiene", () => {
  it("contains no hardcoded /Users/<name> paths in shared AI tool settings", () => {
    const aiToolDir = path.join(REPO_ROOT, "ai", "tool-settings");
    const files = walkFiles(aiToolDir);
    expect(files.length).toBeGreaterThan(0);

    for (const file of files) {
      const content = fs.readFileSync(file, "utf-8");
      const rel = path.relative(REPO_ROOT, file);
      expect(content, `${rel} should not contain hardcoded /Users/ paths`).not.toMatch(/\/Users\/[A-Za-z0-9._-]+\//);
    }
  });

  it("does not commit platform-specific compiled binaries", () => {
    expect(fs.existsSync(path.join(REPO_ROOT, "chezmoi/dot_local/bin/executable_b2v"))).toBe(false);
    expect(fs.existsSync(path.join(REPO_ROOT, "chezmoi/dot_local/bin/executable_coolify"))).toBe(false);
    expect(fs.existsSync(path.join(REPO_ROOT, "windows/bin/kanata.exe"))).toBe(false);
  });

  it("gates OS-specific paths in chezmoi/.chezmoiignore", () => {
    const ignore = fs.readFileSync(path.join(REPO_ROOT, "chezmoi/.chezmoiignore"), "utf-8");
    expect(ignore).toContain('.chezmoi.os "linux"');
    expect(ignore).toContain(".config/omarchy");
    expect(ignore).toContain('.chezmoi.os "darwin"');
    expect(ignore).toContain("Library");
    expect(ignore).toContain(".hammerspoon");
    expect(ignore).toContain(".config/karabiner");
    expect(ignore).toContain('.chezmoi.os "windows"');
    expect(ignore).toContain(".zshrc");
  });

  it("keeps shell/functions.sh free of bash-only shopt and mapfile builtins", () => {
    const functionsSh = fs.readFileSync(path.join(REPO_ROOT, "shell/functions.sh"), "utf-8");
    expect(functionsSh).not.toContain("shopt -s");
    expect(functionsSh).not.toContain("mapfile -t");
  });

  it("keeps shell/aliases.sh portable across bash/zsh and macOS/Linux clipboards", () => {
    const aliasesSh = fs.readFileSync(path.join(REPO_ROOT, "shell/aliases.sh"), "utf-8");
    expect(aliasesSh).toContain('if [[ -n "${ZSH_VERSION:-}" ]]; then');
    expect(aliasesSh).toContain("wl-copy");
    expect(aliasesSh).toContain("xclip");
    expect(aliasesSh).toContain("pbcopy");
    expect(aliasesSh).not.toMatch(/^sync\(\)\s*\{/m);
  });

  it("supports macOS, Wayland, X11, and WSL clipboards in tmux basic.conf", () => {
    const tmuxConf = fs.readFileSync(path.join(REPO_ROOT, "chezmoi/dot_config/tmux/builtby/basic.conf"), "utf-8");
    expect(tmuxConf).toContain("pbcopy");
    expect(tmuxConf).toContain("wl-copy");
    expect(tmuxConf).toContain("xclip");
    expect(tmuxConf).toContain("clip.exe");
  });

  it("uses fileURLToPath and XDG config dir for backup manifest in lib/context.ts", () => {
    const contextTs = fs.readFileSync(path.join(REPO_ROOT, "lib/context.ts"), "utf-8");
    expect(contextTs).toContain("fileURLToPath(import.meta.url)");
    expect(contextTs).not.toContain("new URL(import.meta.url).pathname");
    expect(contextTs).toContain('join(DOTFILES_CONFIG_DIR, "backup-manifest.json")');
  });

  it("respects custom DotfilesDir and strips chezmoi executable_ prefixes in windows/install.ps1", () => {
    const winInstall = fs.readFileSync(path.join(REPO_ROOT, "windows/install.ps1"), "utf-8");
    expect(winInstall).toContain("$env:DOTFILES_DIR");
    expect(winInstall).toContain("executable_*");
    const aiSync = fs.readFileSync(path.join(REPO_ROOT, "windows/sync-ai-templates.ps1"), "utf-8");
    expect(aiSync).toContain('Join-Path $HOME ".claude"');
    expect(aiSync).not.toContain('.cursor');
  });
});
