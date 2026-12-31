import { describe, it, expect } from 'vitest';
import * as fs from 'fs';
import * as path from 'path';

describe('Windows Package Manifest (packages.json)', () => {
  const manifestPath = path.resolve(__dirname, '../windows/packages.json');

  it('should exist', () => {
    expect(fs.existsSync(manifestPath)).toBe(true);
  });

  it('should contain only the base shell tools in the core manifest', () => {
    const content = JSON.parse(fs.readFileSync(manifestPath, 'utf-8'));
    expect([...content.packages].sort()).toEqual([
      'BurntSushi.ripgrep.MSVC',
      'Git.Git',
      'GitHub.cli',
      'Microsoft.PowerShell',
      'Schniz.fnm',
      'Starship.Starship',
      'ajeetdsouza.zoxide',
      'eza-community.eza',
      'gerardog.gsudo',
      'junegunn.fzf',
      'sharkdp.bat',
    ]);
  });

  it('should leave terminals, editors, and apps to the interactive picker', () => {
    const content = JSON.parse(fs.readFileSync(manifestPath, 'utf-8'));
    for (const id of [
      'Anysphere.Cursor',
      'jtroo.kanata_gui',
      'Warp.Warp',
      'Microsoft.WindowsTerminal',
      'marlocarlo.psmux',
      'Neovim.Neovim',
      'Rustlang.Rustup',
      'MoonlightGameStreamingProject.Moonlight',
    ]) {
      expect(content.packages).not.toContain(id);
    }
  });
});
