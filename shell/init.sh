#!/bin/bash
# builtby.win/dotfiles - Shell initialization
# This file is sourced from ~/.zshrc

# Get the directory where this script lives
DOTFILES_SHELL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
DOTFILES_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles"
mkdir -p "$DOTFILES_CACHE_DIR"

# Local/personal config (early - for PATH/fpath setup)
DOTFILES_LOCAL_SHELL="$HOME/.config/dotfiles/local.sh"
if [[ -f "$DOTFILES_LOCAL_SHELL" ]]; then
  source "$DOTFILES_LOCAL_SHELL"
elif [[ -f "$DOTFILES_SHELL_DIR/local.sh" ]]; then
  # Backward compatibility for legacy in-repo local overrides
  source "$DOTFILES_SHELL_DIR/local.sh"
fi

# Source aliases
[[ -f "$DOTFILES_SHELL_DIR/aliases.sh" ]] && source "$DOTFILES_SHELL_DIR/aliases.sh"

# Source functions
[[ -f "$DOTFILES_SHELL_DIR/functions.sh" ]] && source "$DOTFILES_SHELL_DIR/functions.sh"

# Source agent helper functions
[[ -f "$DOTFILES_SHELL_DIR/agents.sh" ]] && source "$DOTFILES_SHELL_DIR/agents.sh"

# Load optional features based on setup manifest
MANIFEST="$HOME/.config/dotfiles/setup-manifest.json"
if [[ -f "$MANIFEST" ]]; then
  # Daily tips (optional)
  if command -v jq &> /dev/null && jq -e '.features.tips == true' "$MANIFEST" >/dev/null 2>&1; then
    [[ -f "$DOTFILES_SHELL_DIR/tips.sh" ]] && source "$DOTFILES_SHELL_DIR/tips.sh"
  fi
fi

# Homebrew
if [[ "$(uname -s)" == "Linux" ]]; then
  BREW_PATH="/home/linuxbrew/.linuxbrew/bin/brew"
elif [[ "$(uname -m)" == "arm64" ]]; then
  BREW_PATH="/opt/homebrew/bin/brew"
else
  BREW_PATH="/usr/local/bin/brew"
fi

if [[ ! -f "$BREW_PATH" ]] && command -v brew &> /dev/null; then
  BREW_PATH="$(command -v brew)"
fi

if [[ -f "$BREW_PATH" ]]; then
  BREW_CACHE_KEY="${BREW_PATH//\//_}"
  BREW_ENV_CACHE="$DOTFILES_CACHE_DIR/brew-shellenv-${BREW_CACHE_KEY}.zsh"
  # Cache brew shellenv if it doesn't exist or brew executable is newer
  if [[ ! -f "$BREW_ENV_CACHE" ]] || [[ "$BREW_PATH" -nt "$BREW_ENV_CACHE" ]]; then
    "$BREW_PATH" shellenv > "$BREW_ENV_CACHE"
  fi
  source "$BREW_ENV_CACHE"
fi

# Add ~/.local/bin after Homebrew so brew-managed binaries win resolution.
if [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
  export PATH="$PATH:$HOME/.local/bin"
fi


# fnm (Fast Node Manager)
if command -v fnm &> /dev/null; then
  export FNM_LOG_LEVEL=error
  eval "$(fnm env --use-on-cd)"
fi

# zoxide (smart cd) - disable for Claude Code to avoid issues
if [[ "$CLAUDECODE" != "1" ]] && command -v zoxide &> /dev/null; then
  # Detect current shell
  if [[ -n "$ZSH_VERSION" ]]; then
    eval "$(zoxide init zsh --cmd cd)"
  elif [[ -n "$BASH_VERSION" ]]; then
    eval "$(zoxide init bash --cmd cd)"
  else
    # Fallback to general POSIX if available (or just skip)
    eval "$(zoxide init posix --cmd cd)" 2>/dev/null || true
  fi
fi

# Cargo/Rust
[[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"

# Source zinit config (lightweight plugin manager + starship prompt)
# Falls back to oh-my-zsh if zinit.sh doesn't exist (for backwards compatibility)
# Loaded LAST to ensure all fpaths are set before compinit and plugins wrap correctly
if [[ -f "$DOTFILES_SHELL_DIR/zinit.sh" ]]; then
  source "$DOTFILES_SHELL_DIR/zinit.sh"
elif [[ -f "$DOTFILES_SHELL_DIR/oh-my-zsh.sh" ]]; then
  source "$DOTFILES_SHELL_DIR/oh-my-zsh.sh"
fi

# Terminal image protocol (omp): force Kitty graphics everywhere, including
# inside Herdr/tmux. Herdr sets imagesRequireOverride, so omp disables images
# unless forced; Ghostty renders Kitty (never Sixel). Harmless outside muxes
# where omp would auto-detect Kitty anyway.
export PI_FORCE_IMAGE_PROTOCOL="${PI_FORCE_IMAGE_PROTOCOL:-kitty}"

# OSC 7 working-directory reporting so Rex (`com.superlogical.terminal.pwd`) and
# other native terminals reliably track `cd` across tabs, splits, and resume.
if [[ $- == *i* && -t 1 && -z "${INSIDE_EMACS:-}" ]]; then
  _builtby_osc7_pwd() {
    local LC_ALL=C pwd_str="$PWD" encoded="" i c ord hex
    local host="${HOST:-${HOSTNAME:-}}"
    for (( i = 0; i < ${#pwd_str}; i++ )); do
      c="${pwd_str:$i:1}"
      case "$c" in
        [/._~A-Za-z0-9-]) encoded+="$c" ;;
        *)
          printf -v ord '%d' "'$c"
          printf -v hex '%%%02X' "$(( ord & 0xFF ))"
          encoded+="$hex"
          ;;
      esac
    done
    printf '\e]7;file://%s%s\e\\' "$host" "$encoded"
  }

  if [[ -n "${ZSH_VERSION:-}" ]]; then
    autoload -Uz add-zsh-hook
    add-zsh-hook chpwd _builtby_osc7_pwd
    add-zsh-hook precmd _builtby_osc7_pwd
  elif [[ -n "${BASH_VERSION:-}" && "${PROMPT_COMMAND:-}" != *"_builtby_osc7_pwd"* ]]; then
    PROMPT_COMMAND="_builtby_osc7_pwd${PROMPT_COMMAND:+;$PROMPT_COMMAND}"
    _builtby_osc7_pwd
  fi
fi
