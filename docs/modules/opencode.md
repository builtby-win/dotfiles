# OpenCode

OpenCode config is copy-managed from `ai/tool-settings/opencode/` because the tool owns its local files.

## Files

- `ai/tool-settings/opencode/opencode.json`
- `ai/tool-settings/opencode/oh-my-openagent.json`
- `ai/tool-settings/opencode/tui.json`

## Current styling

The repo keeps OpenCode on a cool blue palette so it visually matches the newer `neru` theme direction. Oh My OpenAgent is configured with GPT-6.2 Sol for most reasoning paths and GPT-6 Luna for implementation/fast execution paths.

## Apply

OpenCode is selected by default in the recommended setup. Codex CLI is also available in the same checklist as an optional AI tool.

```bash
# Recommended setup — OpenCode is preselected; check Codex too if wanted
bb setup

# Or pass the AI Agent setup path explicitly for OpenCode-focused configs
bb setup --setup-path ai_agent
```

## Sync workflow

If you tweak OpenCode locally and want those changes versioned here, copy the updated files back into `ai/tool-settings/opencode/` and commit them.

## Default model

`opencode.json` defaults to `opencode/deepseek-v4.1-flash-free` (free, no credits needed). Every agent/category in `oh-my-openagent.json` prefers it, then falls back to `opencode/big-pickle`, `opencode-go/muse-spark-1.3-contributor` (OpenCode Go plan; needs a valid API key), then the previous paid models. Other free models verified working: `beam-free`, `flint-40b-free`, `glm-5.3-flash-free`, `iceman-free`, `inkling-2-small-free`, `longcat-2.5-free`, `mimo-v2.6-flash-free`.

Applying via `bb setup` replaces the live `opencode.json` (after a backup), dropping local-only settings such as custom agents, provider timeouts and the plugin pin. Merge `model`/`small_model` by hand if you have those.
