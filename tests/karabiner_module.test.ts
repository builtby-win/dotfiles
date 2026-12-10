import { describe, expect, it } from 'vitest';
import { readSetupSource } from './helpers/setup-source';
import * as fs from 'fs';
import * as path from 'path';

const repoRoot = path.resolve(__dirname, '..');

function readRepoFile(relativePath: string): string {
  return fs.readFileSync(path.join(repoRoot, relativePath), 'utf-8');
}

describe('Karabiner module wiring', () => {
  it('keeps a chezmoi-managed Karabiner config in the repo', () => {
    expect(fs.existsSync(path.join(repoRoot, 'chezmoi/dot_config/karabiner/karabiner.json'))).toBe(true);
  });


  it('configures Keychron Right Command tap/hold in the board keymap, not Karabiner', () => {
    const config = JSON.parse(readRepoFile('chezmoi/dot_config/karabiner/karabiner.json'));
    const profile = config.profiles.find((p: { selected?: boolean }) => p.selected);
    expect(profile.complex_modifications.rules.some(
      (rule: { description: string }) => rule.description.includes('Keychron B11 Pro'),
    )).toBe(false);

    const overrides = readRepoFile('chezmoi/dot_config/keychron/b11pro/overrides.toml');
    expect(overrides).toContain('key = "RCMD"\ncode = "RGUI_T(KC_BSPC)"');
  });

  it('supports both push and pull sync directions', () => {
    const script = readRepoFile('scripts/sync-karabiner.sh');
    expect(script).toContain('Usage: ./scripts/sync-karabiner.sh [push|pull]');
    expect(script).toContain('push_config()');
    expect(script).toContain('pull_config()');
    expect(script).toContain('Synced Karabiner -> dotfiles');
    expect(script).toContain('Synced dotfiles -> Karabiner');
  });

  it('exposes bb sync karabiner helper command', () => {
    const functionsSh = readRepoFile('shell/functions.sh');
    expect(functionsSh).toContain('bb sync karabiner');
    expect(functionsSh).toContain('Usage: bb sync <target> [push|pull]');
    expect(functionsSh).toContain('"$dotfiles_dir/scripts/sync-karabiner.sh" "$direction"');
  });

  it('documents how to import the live machine config', () => {
    const readme = readRepoFile('README.md');
    const docs = readRepoFile('docs/modules/karabiner.md');

    expect(readme).toContain('bb sync karabiner pull');
    expect(docs).toContain('./scripts/sync-karabiner.sh push');
    expect(docs).toContain('./scripts/sync-karabiner.sh pull');
    expect(docs).toContain('bb sync karabiner pull');
  });
  it('provides chords, app context, and Sculpt handling in Karabiner', () => {
    const config = JSON.parse(
      readRepoFile('chezmoi/dot_config/karabiner/karabiner.json'),
    );
    const rules = config.profiles[0].complex_modifications.rules;
    const descriptions = rules.map((rule: { description: string }) => rule.description);

    expect(descriptions).toContain('Neru chords: fj terminal grid / app hints, df hints');
    const neruChords = rules.find(
      (rule: { description: string }) =>
        rule.description === 'Neru chords: fj terminal grid / app hints, df hints',
    );
    const chordPairs = neruChords.manipulators.map(
      (manipulator: { from: { simultaneous: Array<{ key_code: string }> } }) =>
        manipulator.from.simultaneous.map((key) => key.key_code).sort().join(''),
    );
    expect(chordPairs).not.toContain('dk');
    expect(chordPairs).not.toContain('jl');
    expect(descriptions).toContain('jk chord: window leader (Hyper+F13, handled by Hammerspoon leader module)');
    expect(descriptions).not.toContain('Hold j then Space for repeating Backspace outside GUI Vim editors');
    expect(descriptions).toContain('Modifier mappings with Microsoft Sculpt layout parity');
    const modifiersRule = rules.find(
      (rule: { description: string }) =>
        rule.description === 'Modifier mappings with Microsoft Sculpt layout parity',
    );
    expect(JSON.stringify(modifiersRule)).not.toContain('"toggle"');
    expect(descriptions).toContain('Right Option taps normally; Sculpt Menu tap is Escape; hold either for Hyper');
    const hyperRule = rules.find(
      (rule: { description: string }) =>
        rule.description === 'Right Option taps normally; Sculpt Menu tap is Escape; hold either for Hyper',
    );
    expect(hyperRule.manipulators[1].to_if_alone).toEqual([{ key_code: 'right_option' }]);
    expect(hyperRule.manipulators[3].to_if_alone).toEqual([{ key_code: 'escape' }]);

    const jkRule = rules.find(
      (rule: { description: string }) => rule.description === 'jk chord: window leader (Hyper+F13, handled by Hammerspoon leader module)',
    );
    expect(
      jkRule.manipulators
        .filter(
          (manipulator: {
            parameters?: { 'basic.simultaneous_threshold_milliseconds': number };
          }) => manipulator.parameters,
        )
        .map(
          (manipulator: {
            parameters: { 'basic.simultaneous_threshold_milliseconds': number };
          }) => manipulator.parameters['basic.simultaneous_threshold_milliseconds'],
        ),
    ).toEqual([120, 120, 120]);

    const repeatFallbacks = jkRule.manipulators.filter(
      (manipulator: {
        from: { key_code?: string };
        to: Array<{ key_code?: string; repeat?: boolean }>;
      }) =>
        ['j', 'k'].includes(manipulator.from.key_code ?? '') &&
        manipulator.to[0]?.key_code === manipulator.from.key_code &&
        manipulator.to[0]?.repeat === true,
    );
    expect(repeatFallbacks.map((manipulator: { from: { key_code: string } }) => manipulator.from.key_code))
      .toEqual(['j', 'k']);

    const serializedRules = JSON.stringify(rules);
    expect(serializedRules).toContain('frontmost_application_if');
    expect(serializedRules).toContain('frontmost_application_unless');
    expect(serializedRules).toContain('device_if');
    expect(serializedRules).toContain('sticky_modifier');
    expect(serializedRules).toContain('neru_mode');

    const builtInKeyboard = config.profiles[0].devices.find(
      (device: { identifiers: { product_id?: number; vendor_id?: number }; ignore?: boolean }) =>
        device.identifiers.vendor_id === 1452 && device.identifiers.product_id === 834,
    );
    expect(builtInKeyboard?.ignore).not.toBe(true);
  });

  it('clears the Neru mode when Enter or Escape dismisses it', () => {
    const config = JSON.parse(
      readRepoFile('chezmoi/dot_config/karabiner/karabiner.json'),
    );
    const rule = config.profiles[0].complex_modifications.rules.find(
      (candidate: { description: string }) =>
        candidate.description === 'Neru external modes (Karabiner variable API)',
    );
    const dismissalKeys = rule.manipulators
      .filter(
        (manipulator: {
          conditions: Array<{ name?: string; value?: number }>;
          to: Array<{ set_variable?: { name: string; value: number } }>;
        }) =>
          manipulator.conditions.some(
            (condition) => condition.name === 'neru_mode' && condition.value === 1,
          ) &&
          manipulator.to.some(
            (event) => event.set_variable?.name === 'neru_mode' && event.set_variable.value === 0,
          ),
      )
      .map((manipulator: { from: { key_code?: string } }) => manipulator.from.key_code)
      .filter(Boolean);

    expect(dismissalKeys).toEqual(expect.arrayContaining(['return_or_enter', 'escape']));
  });

  it('wires Neru mode changes through the Karabiner CLI helper', () => {
    const helper = readRepoFile('chezmoi/dot_local/bin/executable_karabiner-layer');
    const neru = readRepoFile('chezmoi/dot_config/neru/config.toml');
    const setup = readSetupSource();
    const config = JSON.parse(readRepoFile('chezmoi/dot_config/karabiner/karabiner.json'));
    const rules = config.profiles[0].complex_modifications.rules;

    expect(helper).toContain('/Applications/Karabiner-Elements.app/Contents/Helpers/karabiner_cli');
    expect(helper).toContain('--set-variables');
    expect(neru).toContain('"Cmd+Ctrl+Alt+Shift+Space" = ["exec ~/.local/bin/karabiner-layer scroll", "scroll"]');
    expect(neru).toContain('hint_characters = "adfghjkl"');
    const hintsHotkeys = neru.split('[hints.hotkeys]')[1]?.split('\n[')[0] ?? '';
    expect(hintsHotkeys).toContain('"s" = ["exec ~/.local/bin/karabiner-layer scroll", "scroll"]');
    expect(neru).toContain('~/.local/bin/karabiner-layer scroll');
    expect(neru).toContain('~/.local/bin/karabiner-layer nudge');
    expect(neru).toContain('~/.local/bin/karabiner-layer off');
    expect(neru).not.toContain('Cmd+Ctrl+Alt+Shift+;');
    expect(neru).not.toContain("Cmd+Ctrl+Alt+Shift+'");
    const semicolonRule = rules.find(
      (candidate: { description: string }) => candidate.description === 'Double-tap semicolon opens AltTab',
    );
    expect(semicolonRule.manipulators.every((manipulator: { from: { modifiers?: unknown } }) => !manipulator.from.modifiers))
      .toBe(true);
    const resetLines = neru.split('\n').filter((line) => line.includes('action reset'));
    expect(resetLines).toHaveLength(3);
    expect(resetLines.every((line) => line.includes('karabiner-layer off'))).toBe(true);
    expect(setup).toContain('\".local/bin/karabiner-layer\"');
    expect(setup).toContain('\".config/neru/config.toml\"');
  });

  it('sends F1-F12 as standard function keys while MapleStory is frontmost', () => {
    const config = JSON.parse(
      readRepoFile('chezmoi/dot_config/karabiner/karabiner.json'),
    );
    const fnKeys = config.profiles[0].fn_function_keys.map(
      (entry: { from: { key_code: string } }) => entry.from.key_code,
    );
    expect(fnKeys).toEqual(['f3', 'f4', 'f5']);
    const rule = config.profiles[0].complex_modifications.rules.find(
      (candidate: { description: string }) =>
        candidate.description === 'MapleStory Classic World: F1-F12 send as standard function keys',
    );
    expect(rule).toBeDefined();
    expect(rule.manipulators[0].conditions[0].bundle_identifiers).toContain(
      '^com\\.nexon\\.maplestoryna_classic_exe$',
    );
    const sculptF2 = rule.manipulators.find(
      (manipulator: { from: { key_code?: string; modifiers?: { mandatory?: string[] } } }) =>
        manipulator.from.key_code === 'tab' &&
        manipulator.from.modifiers?.mandatory?.length === 1,
    );
    expect(sculptF2?.to).toEqual([{ key_code: 'f2' }]);
    const hyperTab = rule.manipulators.find(
      (manipulator: { from: { key_code?: string; modifiers?: { mandatory?: string[] } } }) =>
        manipulator.from.key_code === 'tab' && manipulator.from.modifiers?.mandatory?.length === 4,
    );
    expect(hyperTab?.to[0].key_code).toBe('tab');
    expect(rule.manipulators.indexOf(hyperTab)).toBeLessThan(rule.manipulators.indexOf(sculptF2));
    for (let n = 1; n <= 12; n += 1) {
      const entry = rule.manipulators.find(
        (manipulator: { from: { key_code?: string } }) => manipulator.from.key_code === `f${n}`,
      );
      expect(entry?.to).toEqual([{ key_code: `f${n}` }]);
    }
    const mediaFallbacks = rule.manipulators.filter(
      (manipulator: { from: { consumer_key_code?: string } }) => manipulator.from.consumer_key_code,
    );
    expect(mediaFallbacks.length).toBeGreaterThan(0);
    for (const manipulator of rule.manipulators) {
      const ids = manipulator.conditions.flatMap(
        (condition: { bundle_identifiers?: string[] }) => condition.bundle_identifiers ?? [],
      );
      expect(ids.some((id: string) => id.includes('nexon'))).toBe(true);
    }
  });

});
