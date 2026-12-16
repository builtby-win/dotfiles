import { describe, it, expect } from 'vitest';
import * as fs from 'fs';
import * as path from 'path';

describe('Windows Configuration Linking (install.ps1)', () => {
  const scriptPath = path.resolve(__dirname, '../windows/install.ps1');

  it('should contain logic to copy starship configuration', () => {
    const content = fs.readFileSync(scriptPath, 'utf-8');
    expect(content).toContain('starship.toml');
    expect(content).toContain('.config');
  });

  it('should initialize fnm and pnpm during install', () => {
    const content = fs.readFileSync(scriptPath, 'utf-8');
    expect(content).toContain('Initialize-NodeSession');
    expect(content).toContain('fnm env --use-on-cd');
    expect(content).toContain('npm install -g pnpm');
  });

  it('should expose standalone user CLIs such as Claude Code', () => {
    const content = fs.readFileSync(scriptPath, 'utf-8');
    expect(content).toContain('Add-UserPath (Join-Path $HOME ".local/bin")');
  });

  it('should contain logic to sync tmux config for psmux', () => {
    const content = fs.readFileSync(scriptPath, 'utf-8');
    expect(content).toContain('chezmoi/dot_config/tmux');
    expect(content).toContain('.tmux.conf');
    expect(content).toContain('bootstrap.basic.conf');
  });

  it('should not copy AI tool templates during core setup', () => {
    const content = fs.readFileSync(scriptPath, 'utf-8');
    expect(content).not.toContain('ai/tool-settings');
  });

  it('should copy AI tool templates only for the selected CLIs', () => {
    const sync = fs.readFileSync(path.resolve(__dirname, '../windows/sync-ai-templates.ps1'), 'utf-8');
    const setup = fs.readFileSync(path.resolve(__dirname, '../setup-windows.ts'), 'utf-8');
    expect(sync).toContain('ai/tool-settings/$(');
    expect(sync).not.toContain('cursor');
    expect(setup).toContain('sync-ai-templates.ps1');
  });
});
