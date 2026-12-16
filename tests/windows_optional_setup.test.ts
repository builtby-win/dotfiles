import { describe, it, expect } from 'vitest';
import * as fs from 'fs';
import * as path from 'path';

describe('Windows optional setup', () => {
  const setupPath = path.resolve(__dirname, '../setup-windows.ts');

  it('keeps recommended defaults selected when a tool is not installed', () => {
    const content = fs.readFileSync(setupPath, 'utf-8');
    expect(content).toContain('checked: choice.checked || isInstalled(choice)');
  });

  it('recommends Claude Code and OpenCode and detects the standalone Claude executable', () => {
    const content = fs.readFileSync(setupPath, 'utf-8');
    expect(content).toContain('value: "claude", command: "claude.exe", checked: true');
    expect(content).toContain('value: "opencode", command: "opencode.cmd", checked: true');
  });

  it('offers Claude Code, Codex, Oh My Pi, and Antigravity as AI CLI picks', () => {
    const content = fs.readFileSync(setupPath, 'utf-8');
    expect(content).toContain('value: "claude", command: "claude.exe"');
    expect(content).toContain('value: "codex", command: "codex.cmd"');
    expect(content).toContain('value: "omp", command: "omp.exe"');
    expect(content).toContain('value: "agy", command: "agy.exe"');
    expect(content).toContain('irm https://antigravity.google/cli/install.ps1 | iex');
  });

  it('preselects Helium as the browser and does not offer Ghostty, which has no Windows build', () => {
    const content = fs.readFileSync(setupPath, 'utf-8');
    expect(content).toContain('value: "helium", wingetId: "ImputNet.Helium", checked: true');
    expect(content).toContain('if (item === "helium") installWingetApp(');
    expect(content.toLowerCase()).not.toContain('ghostty');
    expect(content).not.toContain('winghostty');
  });
});
