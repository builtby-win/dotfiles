import { describe, expect, it } from "vitest";
import fs from "fs";
import path from "path";
import { MERGEABLE_CONFIGS } from "../lib/merge-mode";

const REPO_ROOT = path.resolve(__dirname, "..");

function read(relPath: string): string {
  return fs.readFileSync(path.join(REPO_ROOT, relPath), "utf-8");
}

describe("fast shell startup", () => {
  it("eliminates per-shell jq and uncached zoxide/fnm startup forks in shell/init.sh", () => {
    const initSh = read("shell/init.sh");
    expect(initSh).not.toContain("jq -e '.features.tips == true'");
    expect(initSh).toContain("ZOXIDE_CACHE=");
    expect(initSh).toContain("_builtby_init_fnm()");
    expect(initSh).toContain("add-zsh-hook chpwd _builtby_fnm_chpwd");
    expect(initSh).toContain('FNM_MULTISHELL_PATH:-}" && -d "$FNM_MULTISHELL_PATH/bin"');
    expect(initSh).toContain('if [[ -n "${ZSH_VERSION:-}" ]]; then');
  });

  it("uses zero-fork compinit checks, turbo plugin loading, opt-in auto-fetch, and precmd hooks in shell/zinit.sh", () => {
    const zinitSh = read("shell/zinit.sh");
    expect(zinitSh).toContain("zmodload zsh/datetime");
    expect(zinitSh).toContain("zstat +mtime");
    expect(zinitSh).toContain('wait"0a" lucid');
    expect(zinitSh).toContain('wait"0b" lucid');
    expect(zinitSh).toContain('wait"0c" lucid');
    expect(zinitSh).toContain("DOTFILES_GIT_AUTO_FETCH");
    expect(zinitSh).toContain('TERM:-}" != "dumb"');
    expect(zinitSh).toContain("add-zsh-hook precmd _builtby_window_title");
    expect(zinitSh).not.toMatch(/^function precmd\(\)/m);
  });
});

describe("safer aliases and bb DX", () => {
  it("removes rm -rf alias and fixes redo for zsh", () => {
    const aliasesSh = read("shell/aliases.sh");
    expect(aliasesSh).not.toContain('alias fuck="rm -rf"');
    expect(aliasesSh).toContain('redo() { eval "sudo $(fc -ln -1)"; }');
  });

  it("exposes bb doctor, bb bench, manifest-aware bb apply, expanded modules, and GitButler-safe bbup", () => {
    const functionsSh = read("shell/functions.sh");
    expect(functionsSh).toContain("doctor)");
    expect(functionsSh).toContain("_bb_doctor");
    expect(functionsSh).toContain("bench)");
    expect(functionsSh).toContain("_bb_bench");
    expect(functionsSh).toContain("--all|all)");
    expect(functionsSh).toContain("--base|base)");
    expect(functionsSh).toContain("_bb_apply_manifest_configs");
    expect(functionsSh).toContain("cmux|herdr|rex|rift|stablebar|espanso|keychron|alacritty|kitty|wezterm|workstation)");
    expect(functionsSh).toContain('"$HOME/.local/bin/orchestrate"');
    expect(functionsSh).toContain('"$current_branch" == "gitbutler/workspace"');
    expect(functionsSh).toContain("but pull --check");
    expect(functionsSh).toContain("pr: untracked files detected");
    expect(functionsSh).toContain("iterm2|hammerspoon|karabiner|cmux|rift|stablebar)");
    expect(functionsSh).toContain('Skipped non-${current_os} manifest configs:');
  });
});

describe("crash-safe setup and instant bootstrap", () => {
  it("exits non-zero on unhandled setup errors", () => {
    expect(read("setup.ts")).toContain("process.exit(1)");
    expect(read("setup-windows.ts")).toContain("process.exit(1)");
  });

  it("adds --quick and single-dispatch setup launcher in bootstrap scripts", () => {
    for (const file of ["bootstrap.sh", "bootstrap-linux.sh"]) {
      const content = read(file);
      expect(content).toContain("--quick)");
      expect(content).toContain('export DOTFILES_PRESET="basic"');
      expect(content).toContain("launch_interactive_setup()");
    }
    expect(read("bootstrap.sh")).not.toContain("apt-get update && sudo apt-get install -y git");
    const linuxBootstrap = read("bootstrap-linux.sh");
    expect(linuxBootstrap).toContain('aliases/default/bin');
    expect(linuxBootstrap).toMatch(/elif command -v fnm >\/dev\/null 2>&1;\s*then\s*\n\s*eval "\$\(fnm env --use-on-cd --shell zsh\)"/);
  });

  it("ensures every MERGEABLE_CONFIGS dotfilesPath exists on disk", () => {
    for (const config of MERGEABLE_CONFIGS) {
      expect(fs.existsSync(config.dotfilesPath), `missing ${config.dotfilesPath}`).toBe(true);
    }
  });
});

describe("repo hygiene and docs consistency", () => {
  it("does not keep the compiled arm64 buts binary or stray root mockup HTML", () => {
    expect(fs.existsSync(path.join(REPO_ROOT, "tools/buts/buts"))).toBe(false);
    expect(fs.existsSync(path.join(REPO_ROOT, "mockup-herdr-picker.html"))).toBe(false);
    expect(read(".gitignore")).toContain("tools/buts/buts");
  });

  it("avoids hardcoded /Users/winstonzhao in cleaned configs", () => {
    expect(read("chezmoi/dot_hammerspoon/modules/window_leader.lua")).not.toContain("/Users/winstonzhao");
    expect(read("chezmoi/dot_config/ghostty/builtby-config")).not.toContain("/Users/winstonzhao");
  });

  it("ensures every docs/modules/*.md link in README.md exists on disk", () => {
    const readme = read("README.md");
    const matches = [...readme.matchAll(/docs\/modules\/[A-Za-z0-9._-]+\.md/g)].map((m) => m[0]);
    expect(matches.length).toBeGreaterThan(0);
    for (const rel of new Set(matches)) {
      expect(fs.existsSync(path.join(REPO_ROOT, rel)), `README references missing doc: ${rel}`).toBe(true);
    }
  });

  it("keeps DESIGN.md free of stale Kanata references", () => {
    expect(read("DESIGN.md")).not.toMatch(/\bkanata\b/i);
  });
});

describe("Windows fast startup and bb parity", () => {
  it("caches starship/zoxide, guards TERM=dumb, lazy-loads fnm, and avoids Get-Module -ListAvailable in init.ps1", () => {
    const initPs1 = read("windows/profile/init.ps1");
    expect(initPs1).toContain("starship-init.ps1");
    expect(initPs1).toContain("zoxide-init.ps1");
    expect(initPs1).toContain("aliases\\default");
    expect(initPs1).toContain("_BuiltbyInitFnm");
    expect(initPs1).toContain("$env:TERM -ne 'dumb'");
    expect(initPs1).not.toContain("Get-Module -ListAvailable");
  });

  it("removes function fuck, delegates bb to windows/bin/bb.ps1 with @Rest, and ships desktop stack helpers", () => {
    const functionsPs1 = read("windows/profile/functions.ps1");
    const bbPs1 = read("windows/bin/bb.ps1");
    expect(functionsPs1).not.toContain("function fuck");
    expect(functionsPs1).toContain('windows/bin/bb.ps1');
    expect(functionsPs1).toContain("@Rest");
    expect(bbPs1).toContain('"doctor"');
    expect(bbPs1).toContain('"bench"');
    expect(bbPs1).toContain('"desktop"');
    expect(bbPs1).toContain('"polish"');
    expect(fs.existsSync(path.join(REPO_ROOT, "windows/desktop-autostart.ps1"))).toBe(true);
    expect(fs.existsSync(path.join(REPO_ROOT, "windows/polish.ps1"))).toBe(true);
    expect(fs.existsSync(path.join(REPO_ROOT, "windows/macos-keys.ahk"))).toBe(true);
  });

  it("defines Invoke-YoloCli with AGENT_YOLO opt-out in Windows AI CLI shortcuts", () => {
    const aliasesPs1 = read("windows/profile/aliases.ps1");
    expect(aliasesPs1).toContain("function Invoke-YoloCli");
    expect(aliasesPs1).toContain("$env:AGENT_YOLO -eq '0'");
    for (const cli of ["claude", "opencode", "gemini", "agy", "omp", "codex"]) {
      expect(aliasesPs1).toContain(`function ${cli}`);
    }
  });
});
