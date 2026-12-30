# Shell functions
# builtby.win/dotfiles

# Interactive branch checkout with fzf
co() {
  if [[ $# -gt 0 ]]; then
    git checkout "$@"
  else
    git checkout $(git branch -l | sed 's/^ *//' | fzf --preview 'git show heads/{} | diff-so-fancy' 2>/dev/null || git branch -l | sed 's/^ *//' | fzf)
  fi
}

# Checkout recent branches with fzf
cor() {
  co $(git recent $1 | fzf)
}

# Create new branch with prefix
cob() {
  git checkout -b "$(echo $* | tr ' ' -)"
}

# Create or update a pull request for the current branch
# Usage: pr [-a|--all]   (pass --all to also stage untracked files)
pr() {
  local include_all=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -a|--all)
        include_all=1
        ;;
      -h|--help)
        echo "Usage: pr [-a|--all]"
        echo "  Push the current branch and create or print its GitHub PR."
        echo "  By default only tracked changes are auto-committed."
        echo "  Pass --all to also stage untracked files."
        return 0
        ;;
      *)
        echo "pr: unknown option: $1"
        return 1
        ;;
    esac
    shift
  done

  command -v gh >/dev/null 2>&1 || {
    echo "pr: gh is not installed."
    return 1
  }

  command git rev-parse --is-inside-work-tree >/dev/null 2>&1 || {
    echo "pr: not inside a git repo."
    return 1
  }

  local branch pr_url
  branch="$(command git branch --show-current)"
  if [[ -z "$branch" ]]; then
    echo "pr: detached HEAD."
    return 1
  fi

  local untracked
  untracked="$(command git ls-files --others --exclude-standard)"
  if [[ "$include_all" -eq 0 && -n "$untracked" ]]; then
    echo "pr: untracked files detected (not auto-committed):"
    printf '  %s\n' "${(f)untracked}" 2>/dev/null || printf '%s\n' "$untracked" | sed 's/^/  /'
    echo "Stage them manually or rerun with: pr --all"
    return 1
  fi

  if [[ -n "$(command git status --porcelain --untracked-files=all)" ]]; then
    if [[ "$include_all" -eq 1 ]]; then
      command git add -A || return 1
    else
      command git add -u || return 1
    fi
    if ! command git diff --cached --quiet --ignore-submodules --; then
      command git commit -m "wip: $branch" || return 1
    fi
  fi


  command git push -u origin HEAD || return 1

  pr_url="$(command gh pr list --head "$branch" --state open --json url --jq '.[0].url // empty')"
  if [[ -n "$pr_url" ]]; then
    printf '%s\n' "$pr_url"
    return 0
  fi

  local base_ref prompt ai_output title body fallback_suffix
  base_ref="$(command git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || printf '%s\n' origin/main)"
  prompt="$(cat <<EOF
Return strict JSON only with keys "title" and "body".
Write a concise GitHub pull request title and body for the changes below.
Keep the title short. Keep the body short, markdown-friendly, and useful.
No code fences. No extra prose.

Branch: $branch

Commit log:
$(command git log --oneline --no-merges --max-count=20 "$base_ref..HEAD")

Diff stat:
$(command git diff --stat "$base_ref...HEAD")
EOF
)"

  title=""
  body=""
  if command -v pi >/dev/null 2>&1; then
    ai_output="$(command pi --model opencode/gpt-5.4 "$prompt" 2>/dev/null || true)"
    if command -v jq >/dev/null 2>&1; then
      title="$(printf '%s' "$ai_output" | jq -r '.title // empty' 2>/dev/null)"
      body="$(printf '%s' "$ai_output" | jq -r '.body // empty' 2>/dev/null)"
    fi
  fi

  if [[ -z "$title" || -z "$body" ]]; then
    fallback_suffix="$(printf '%04x' "$RANDOM")"
    printf -v title 'wip: %s %s' "$branch" "$fallback_suffix"
    printf -v body 'Automated PR generated without AI.\n\nBranch: %s\nFallback: %s' "$branch" "$fallback_suffix"
  fi

  command gh pr create --title "$title" --body "$body"
}

# Download audio as mp3 (requires yt-dlp)
mp3() {
  if [[ $# -gt 0 ]]; then
    builtin cd ~/Downloads
    yt-dlp -f 'ba' -x --audio-format mp3 "$@"
    builtin cd -
  fi
}

# Download video as mp4 (requires yt-dlp)
mp4() {
  if [[ $# -gt 0 ]]; then
    builtin cd ~/Downloads
    yt-dlp -S res,ext:mp4:m4a --recode mp4 "$@"
    builtin cd -
  fi
}

# Make directory and cd into it
mkcd() {
  mkdir -p "$1" && cd "$1"
}

# Extract any archive
extract() {
  if [[ -f "$1" ]]; then
    case "$1" in
      *.tar.bz2) tar xjf "$1" ;;
      *.tar.gz)  tar xzf "$1" ;;
      *.bz2)     bunzip2 "$1" ;;
      *.rar)     unrar x "$1" ;;
      *.gz)      gunzip "$1" ;;
      *.tar)     tar xf "$1" ;;
      *.tbz2)    tar xjf "$1" ;;
      *.tgz)     tar xzf "$1" ;;
      *.zip)     unzip "$1" ;;
      *.Z)       uncompress "$1" ;;
      *.7z)      7z x "$1" ;;
      *)         echo "'$1' cannot be extracted" ;;
    esac
  else
    echo "'$1' is not a valid file"
  fi
}

# Resolve dotfiles directory
_dotfiles_dir() {
  if [[ -n "$DOTFILES_DIR" ]]; then
    echo "$DOTFILES_DIR"
    return 0
  fi

  if [[ -f "$HOME/.config/dotfiles/path" ]]; then
    cat "$HOME/.config/dotfiles/path"
    return 0
  fi

  if [[ -d "$HOME/dotfiles" ]]; then
    echo "$HOME/dotfiles"
    return 0
  fi

  if [[ -d "$HOME/builtby.win/dotfiles" ]]; then
    echo "$HOME/builtby.win/dotfiles"
    return 0
  fi

  return 1
}


_bb_prune_backups() {
  local backup_dir="$1"
  local prefix="${2:-}"
  local keep="${3:-1}"
  local auto_yes="${4:-1}"

  if [[ ! -d "$backup_dir" ]]; then
    return 0
  fi

  local -a matches=()
  local path name
  while IFS= read -r path; do
    [[ -z "$path" ]] && continue
    name="${path##*/}"
    if [[ -z "$prefix" || "$name" == "$prefix"* ]]; then
      matches+=("$path")
    fi
  done < <(find "$backup_dir" -mindepth 1 -maxdepth 1 2>/dev/null | sort -r)

  if [[ ${#matches[@]} -le "$keep" ]]; then
    return 0
  fi

  local -a stale=()
  local idx=0
  for path in "${matches[@]}"; do
    if [[ "$idx" -ge "$keep" ]]; then
      stale+=("$path")
    fi
    idx=$((idx + 1))
  done

  if [[ ${#stale[@]} -eq 0 ]]; then
    return 0
  fi

  if [[ "$auto_yes" != "1" ]]; then
    echo "Would remove old backups:"
    printf '  - %s\n' "${stale[@]}"
    echo "Run again with --yes to delete them."
    return 0
  fi

  rm -rf -- "${stale[@]}"
  printf 'Removed old backups:\n'
  printf '  - %s\n' "${stale[@]}"
}

_bb_prune_backup_groups() {
  local backup_dir="$1"
  local keep="${2:-1}"
  local auto_yes="${3:-0}"

  if [[ ! -d "$backup_dir" ]]; then
    return 0
  fi

  local -a group_keys=()
  local path name group_key existing seen
  while IFS= read -r path; do
    [[ -z "$path" ]] && continue
    name="${path##*/}"
    group_key="${name%.dotfiles-backup.*}"
    seen=0
    for existing in "${group_keys[@]}"; do
      if [[ "$existing" == "$group_key" ]]; then
        seen=1
        break
      fi
    done
    if [[ "$seen" -eq 0 ]]; then
      group_keys+=("$group_key")
    fi
  done < <(find "$backup_dir" -mindepth 1 -maxdepth 1 -name '*.dotfiles-backup.*' 2>/dev/null | sort -r)

  local key idx
  for key in "${group_keys[@]}"; do
    local -a group_paths=()
    while IFS= read -r path; do
      [[ -z "$path" ]] && continue
      group_paths+=("$path")
    done < <(find "$backup_dir" -mindepth 1 -maxdepth 1 -name "${key}.dotfiles-backup.*" 2>/dev/null | sort -r)

    if [[ ${#group_paths[@]} -le "$keep" ]]; then
      continue
    fi

    local -a stale=()
    idx=0
    for path in "${group_paths[@]}"; do
      if [[ "$idx" -ge "$keep" ]]; then
        stale+=("$path")
      fi
      idx=$((idx + 1))
    done

    if [[ "$auto_yes" != "1" ]]; then
      echo "Would remove old backups for $key:"
      printf '  - %s\n' "${stale[@]}"
      continue
    fi

    rm -rf -- "${stale[@]}"
    printf 'Removed old backups for %s:\n' "$key"
    printf '  - %s\n' "${stale[@]}"
  done

  if [[ "$auto_yes" != "1" ]]; then
    echo "Run again with --yes to delete them."
  fi
}

_bb_tmux_clean() {
  if ! command -v tmux &> /dev/null; then
    echo "tmux is not installed."
    return 1
  fi

  local auto_yes=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -y|--yes)
        auto_yes=1
        ;;
      -h|--help)
        echo "Usage: bb tmux-clean [--yes]"
        echo "  Removes detached tmux sessions with numeric names (legacy clutter)."
        return 0
        ;;
      *)
        echo "Unknown option: $1"
        echo "Run: bb tmux-clean --help"
        return 1
        ;;
    esac
    shift
  done

  local -a candidates
  local session_name session_attached session_path
  while IFS=':::' read -r session_name session_attached session_path; do
    [[ -z "$session_name" ]] && continue

    if [[ "$session_attached" == "0" && "$session_name" =~ ^[0-9]+$ ]]; then
      candidates+=("$session_name:::${session_path:-unknown}")
    fi
  done < <(tmux list-sessions -F '#{session_name}:::#{session_attached}:::#{session_path}' 2>/dev/null)

  if [[ ${#candidates[@]} -eq 0 ]]; then
    echo "No detached numeric tmux sessions to clean."
    return 0
  fi

  echo "Detached numeric tmux sessions:"
  local entry
  for entry in "${candidates[@]}"; do
    session_name="${entry%%:::*}"
    session_path="${entry#*:::}"
    echo "  - $session_name ($session_path)"
  done

  if [[ "$auto_yes" -ne 1 ]]; then
    echo -n "Kill these sessions? (y/N) "
    local response
    read -r response
    if [[ ! "$response" =~ ^([yY][eE][sS]|[yY])$ ]]; then
      echo "Cancelled."
      return 0
    fi
  fi

  local killed=0
  for entry in "${candidates[@]}"; do
    session_name="${entry%%:::*}"
    if tmux kill-session -t "$session_name" 2>/dev/null; then
      killed=$((killed + 1))
    fi
  done

  echo "Killed $killed tmux session(s)."
}

_bb_backups_clean() {
  local auto_yes=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -y|--yes)
        auto_yes=1
        ;;
      -h|--help)
        echo "Usage: bb backups-clean [--yes]"
        echo "  Keeps only the newest dotfiles backup for each target."
        return 0
        ;;
      *)
        echo "Unknown option: $1"
        echo "Run: bb backups-clean --help"
        return 1
        ;;
    esac
    shift
  done

  local base_dir="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/backups"
  if [[ ! -d "$base_dir" ]]; then
    echo "No dotfiles backup directory found."
    return 0
  fi

  _bb_prune_backup_groups "$base_dir" 1 "$auto_yes"
}

_bb_manifest_configs() {
  local manifest_path="$HOME/.config/dotfiles/setup-manifest.json"
  [[ -f "$manifest_path" ]] || return 0
  if command -v jq >/dev/null 2>&1; then
    jq -r '.configs[]?' "$manifest_path" 2>/dev/null
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("\n".join(d.get("configs") or []))' "$manifest_path" 2>/dev/null
  fi
}

_bb_apply_manifest_configs() {
  local current_os cfg
  current_os="$(uname -s)"
  local -a applied=()
  local -a skipped=()
  while IFS= read -r cfg; do
    [[ -z "$cfg" || "$cfg" == "zsh" || "$cfg" == "shell" ]] && continue
    case "$cfg" in
      iterm2|hammerspoon|karabiner|cmux|rift|stablebar)
        if [[ "$current_os" != "Darwin" ]]; then
          skipped+=("$cfg")
          continue
        fi
        ;;
      omarchy)
        if [[ "$current_os" != "Linux" ]]; then
          skipped+=("$cfg")
          continue
        fi
        ;;
    esac
    if bb setup "$cfg"; then
      applied+=("$cfg")
    else
      echo "[warn] Failed to apply manifest config: $cfg"
    fi
  done < <(_bb_manifest_configs)

  if [[ ${#applied[@]} -gt 0 ]]; then
    echo "[ok] Applied manifest configs: ${applied[*]}"
  fi
  if [[ ${#skipped[@]} -gt 0 ]]; then
    echo "[info] Skipped non-${current_os} manifest configs: ${skipped[*]}"
  fi
}

_bb_doctor() {
  local dotfiles_dir="$1"
  local issues=0

  echo "bb doctor"
  echo "========="

  if [[ -n "$dotfiles_dir" && -d "$dotfiles_dir" ]]; then
    echo "[ok]   dotfiles dir: $dotfiles_dir"
  else
    echo "[fail] dotfiles dir not found (set DOTFILES_DIR or run bb setup)"
    issues=$((issues + 1))
  fi

  local tool
  local -a missing_tools=()
  for tool in git chezmoi starship fzf zoxide fnm node pnpm jq; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      missing_tools+=("$tool")
    fi
  done
  if [[ ${#missing_tools[@]} -eq 0 ]]; then
    echo "[ok]   core tools on PATH: git chezmoi starship fzf zoxide fnm node pnpm jq"
  else
    echo "[warn] missing tools: ${missing_tools[*]}"
    issues=$((issues + 1))
  fi

  if [[ -n "$dotfiles_dir" && -d "$dotfiles_dir/chezmoi" ]] && command -v chezmoi >/dev/null 2>&1; then
    local drift_output drift_count
    drift_output="$(DOTFILES_DIR="$dotfiles_dir" chezmoi --source="$dotfiles_dir/chezmoi" status 2>/dev/null || true)"
    if [[ -z "$drift_output" ]]; then
      echo "[ok]   chezmoi drift: clean"
    else
      drift_count="$(printf '%s\n' "$drift_output" | wc -l | tr -d ' ')"
      echo "[warn] chezmoi drift: $drift_count file(s) differ (run: bb apply or bb setup <module>)"
    fi
  fi

  local manifest_path="$HOME/.config/dotfiles/setup-manifest.json"
  if [[ -f "$manifest_path" ]]; then
    local cfg_count=0
    while IFS= read -r _; do
      cfg_count=$((cfg_count + 1))
    done < <(_bb_manifest_configs)
    echo "[ok]   setup manifest: $manifest_path ($cfg_count config(s))"
  else
    echo "[warn] setup manifest missing (run: bb setup)"
  fi

  if [[ -n "$dotfiles_dir" && -d "$dotfiles_dir/.git" ]]; then
    local current_branch
    current_branch="$(git -C "$dotfiles_dir" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
    if [[ "$current_branch" == "gitbutler/workspace" ]]; then
      echo "[ok]   git branch: gitbutler/workspace (use 'but pull' / 'bb update')"
    else
      echo "[ok]   git branch: ${current_branch:-unknown}"
    fi
  fi

  local cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/dotfiles"
  if [[ -d "$cache_dir" ]]; then
    echo "[ok]   startup cache: $cache_dir"
  else
    echo "[warn] startup cache missing: $cache_dir (open a new zsh session)"
  fi

  if [[ "$issues" -gt 0 ]]; then
    echo ""
    echo "Doctor found $issues issue(s) to check."
    return 1
  fi
  echo ""
  echo "All core checks passed."
  return 0
}

_bb_bench() {
  if ! command -v zsh >/dev/null 2>&1; then
    echo "bb bench: zsh is not installed."
    return 1
  fi

  echo "Benchmarking interactive zsh startup (3 runs)..."
  local -a samples=()
  local i ms
  for i in 1 2 3; do
    if command -v python3 >/dev/null 2>&1; then
      ms="$(python3 -c 'import subprocess,time; t=time.perf_counter(); subprocess.run(["zsh","-i","-c","exit"],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,check=False); print(int((time.perf_counter()-t)*1000))')"
    else
      ms="$(zsh -i -c 'zmodload zsh/datetime; t0=$EPOCHREALTIME; exit' 2>/dev/null || echo "")"
    fi
    if [[ "$ms" =~ ^[0-9]+$ ]]; then
      samples+=("$ms")
      echo "  run $i: ${ms}ms"
    else
      /usr/bin/time -p zsh -i -c exit 2>&1 | grep '^real'
    fi
  done

  if [[ ${#samples[@]} -eq 3 ]]; then
    local sorted median
    sorted="$(printf '%s\n' "${samples[@]}" | sort -n)"
    median="$(printf '%s\n' "$sorted" | sed -n '2p')"
    echo "  median: ${median}ms"
    if [[ "$median" -gt 150 ]]; then
      echo "  tip: run 'bb doctor' or inspect ~/.zshrc machine-local blocks if > 150ms"
    fi
  fi
}

# Update dotfiles
bbup() {
  local dotfiles_dir
  dotfiles_dir="$(_dotfiles_dir)"
  
  if [[ -z "$dotfiles_dir" || ! -d "$dotfiles_dir" ]]; then
    echo "Error: Dotfiles directory not found. Set DOTFILES_DIR or run setup first."
    return 1
  fi

  echo "Updating dotfiles..."
  # Use a subshell to avoid changing current directory permanently if we return early
  (
    builtin cd "$dotfiles_dir" || exit 1
    local current_branch update_ok=0
    current_branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)"

    if [[ "$current_branch" == "gitbutler/workspace" ]] && command -v but >/dev/null 2>&1; then
      echo "Detected GitButler workspace (gitbutler/workspace)."
      echo "Checking upstream without running raw git pull --rebase:"
      but pull --check || true
      echo "Tip: run 'but pull' when you want to rebase applied stacks onto main."
      update_ok=1
    elif git pull --rebase --autostash; then
      echo "Dotfiles updated successfully."
      update_ok=1
    fi

    if [[ "$update_ok" -eq 1 ]]; then
      echo "Reapplying base chezmoi state..."
      if [[ -x "$dotfiles_dir/scripts/apply-chezmoi.sh" ]]; then
        bash "$dotfiles_dir/scripts/apply-chezmoi.sh"
      else
        echo "Warning: chezmoi apply helper not found, skipping base apply."
      fi

      _bb_apply_manifest_configs
      
      echo -n "Run interactive setup wizard? (y/N) "
      read -r response
      if [[ "$response" =~ ^([yY][eE][sS]|[yY])$ ]]; then
        pnpm run setup
      fi
    else
      echo "Failed to update dotfiles."
      exit 1
    fi
  )
  
  # Only reload if the update subshell succeeded
  if [[ $? -eq 0 ]]; then
    echo "Reloading shell..."
    exec zsh
  fi
}

# bb - dotfiles helper
bb() {
  local cmd="${1:-help}"
  shift || true

  local dotfiles_dir
  dotfiles_dir="$(_dotfiles_dir)"

  case "$cmd" in
    help|-h|--help)
      echo "bb - dotfiles helper"
      echo ""
      echo "Quick Start:"
      echo "  bb setup                Change your setup selections"
      echo "  bb doctor               Check dotfiles health, drift, and tools"
      echo "  bb bench                Measure interactive zsh startup latency"
      echo "  bb tip                  See a daily tip"
      echo ""
      echo "Setup & Management:"
      echo "  bb setup                Open the recommended guided setup checklist"
      echo "  bb setup revert         Restore files from setup backups"
      echo "  bb setup menu           Open advanced setup actions"
      echo "  bb setup merge          Merge dotfiles into existing configs à la carte"
      echo "  bb setup hammerspoon    Apply the Hammerspoon module"
      echo "  bb setup nvim           Apply the Neovim module"
      echo "  bb setup iterm2         Apply iTerm2 defaults"
      echo "  bb setup workstation    Apply all OS-matching chezmoi configs"
      echo "  Apply one selected module intentionally"
      echo ""
      echo "Updates & Maintenance:"
      echo "  bb update               Pull latest dotfiles and re-run setup"
      echo "  bb apply                Apply base dotfiles and manifest configs"
      echo "  bb apply --base         Apply only the 3 base shell dotfiles"
      echo "  bb apply --all          Apply all OS-matching chezmoi configs"
      echo "  bb backups-clean        Remove old backup files"
      echo "  bb tmux-clean           Remove old tmux sessions"
      echo ""
      echo "macOS Only:"
      echo "  bb sync karabiner       Sync Karabiner key bindings"
      echo "  bb sync macos-apps      Sync Raycast/Rectangle/BetterTouchTool configs"
      echo "  bb restore <target>     Show where app backups are stored"
      echo ""
      echo "Clipboard Sync (Linux/macOS):"
      echo "  bb clipcascade server   Run the sync server (Docker, Tailscale IP only)"
      echo "  bb clipcascade client   Install the desktop client on this machine"
      echo "  bb clipcascade run      Run the Linux client in the foreground (first login)"
      echo ""
      echo "Info:"
      echo "  bb status               Show what was installed"
      echo "  bb help                 Show this help"
      return 0
      ;;
    doctor)
      _bb_doctor "$dotfiles_dir"
      ;;
    bench)
      _bb_bench
      ;;
    apply)
      if [[ -z "$dotfiles_dir" || ! -d "$dotfiles_dir" ]]; then
        echo "Error: Dotfiles directory not found. Set DOTFILES_DIR or run setup first."
        return 1
      fi

      local apply_mode="${1:-manifest}"
      local apply_script="$dotfiles_dir/scripts/apply-chezmoi.sh"
      case "$apply_mode" in
        --all|all)
          echo "bb apply --all: applying all OS-matching chezmoi configs."
          DOTFILES_DIR="$dotfiles_dir" chezmoi --source="$dotfiles_dir/chezmoi" apply --force
          ;;
        --base|base)
          if [[ ! -f "$apply_script" ]]; then
            echo "chezmoi apply helper not found: $apply_script"
            return 1
          fi
          bash "$apply_script"
          ;;
        *)
          if [[ ! -f "$apply_script" ]]; then
            echo "chezmoi apply helper not found: $apply_script"
            return 1
          fi
          bash "$apply_script" || return $?
          _bb_apply_manifest_configs
          ;;
      esac
      ;;
    setup)
      if [[ -z "$dotfiles_dir" || ! -d "$dotfiles_dir" ]]; then
        echo "Error: Dotfiles directory not found. Set DOTFILES_DIR or run setup first."
        return 1
      fi

      local module="${1:-all}"
      if [[ "$module" == "all" || "$module" == --* ]]; then
        (cd "$dotfiles_dir" && pnpm exec tsx setup.ts "$dotfiles_dir" "$@")
        return $?
      fi

      case "$module" in
        menu|revert|merge)
          (cd "$dotfiles_dir" && pnpm exec tsx setup.ts "$module")
          return $?
          ;;
        all|shell|zsh|tmux|nvim|hammerspoon|karabiner|omarchy|omp|ghostty|iterm2)
          if [[ "$module" == "hammerspoon" || "$module" == "karabiner" || "$module" == "iterm2" ]]; then
            if [[ "$(uname)" != "Darwin" ]]; then
              echo "$module is macOS only."
              return 1
            fi
          fi
          if [[ "$module" == "omarchy" && "$(uname)" != "Linux" ]]; then
            echo "omarchy is Linux only."
            return 1
          fi
          if [[ "$module" == "iterm2" ]]; then
            local iterm_script="$dotfiles_dir/scripts/setup-iterm-defaults.sh"
            if [[ ! -f "$iterm_script" ]]; then
              echo "iTerm2 defaults script not found: $iterm_script"
              return 1
            fi
            bash "$iterm_script"
            return $?
          fi
          local apply_script="$dotfiles_dir/scripts/apply-chezmoi.sh"
          if [[ ! -f "$apply_script" ]]; then
            echo "chezmoi apply helper not found: $apply_script"
            return 1
          fi
          if [[ "$module" == "ghostty" ]]; then
            echo "bb setup ghostty: applying Ghostty config."
            if [[ "$(uname)" == "Darwin" ]]; then
              bash "$apply_script" "$HOME/.config/ghostty/config" "$HOME/Library/Application Support/com.mitchellh.ghostty/config"
            else
              bash "$apply_script" "$HOME/.config/ghostty/config"
            fi
            return $?
          fi
          echo "bb setup ${module}: applying chezmoi-managed dotfiles."
          case "$module" in
            shell|zsh)
              bash "$apply_script" || return $?
              ;;
            tmux)
              bash "$apply_script" \
                "$HOME/.config/tmux" \
                "$HOME/.local/bin/b2v-running" \
                "$HOME/.local/bin/b2v-open" \
                "$HOME/.local/bin/b2v-switch-or" \
                "$HOME/.local/bin/sesh" \
                "$HOME/.local/bin/tmux-smart" \
                "$HOME/.local/bin/orchestrate" || return $?
              ;;
            nvim)
              bash "$apply_script" "$HOME/.config/nvim" || return $?
              ;;
            hammerspoon)
              bash "$apply_script" "$HOME/.hammerspoon" || return $?
              ;;
            karabiner)
              bash "$apply_script" \
                "$HOME/.config/karabiner/karabiner.json" \
                "$HOME/.config/neru/config.toml" \
                "$HOME/.local/bin/karabiner-layer" || return $?
              ;;
            omarchy)
              bash "$apply_script" \
                "$HOME/.config/omarchy/shell.json" \
                "$HOME/.config/omarchy/plugins/builtby.leader" || return $?
              ;;
            omp)
              bash "$apply_script" "$HOME/.omp/agent" || return $?
              ;;
            *)
              bb apply || return $?
              ;;
          esac
          if [[ "$module" == "tmux" && -n "$TMUX" ]]; then
            command tmux source-file "$HOME/.tmux.conf"
          fi
          if [[ "$module" == "karabiner" && -x "$dotfiles_dir/scripts/sync-karabiner.sh" ]]; then
            "$dotfiles_dir/scripts/sync-karabiner.sh" push
          fi
          ;;
        cmux|herdr|rex|rift|stablebar|espanso|keychron|alacritty|kitty|wezterm|workstation)
          if [[ "$module" == "cmux" || "$module" == "rift" || "$module" == "stablebar" ]]; then
            if [[ "$(uname)" != "Darwin" ]]; then
              echo "$module is macOS only."
              return 1
            fi
          fi
          local apply_script="$dotfiles_dir/scripts/apply-chezmoi.sh"
          if [[ ! -f "$apply_script" ]]; then
            echo "chezmoi apply helper not found: $apply_script"
            return 1
          fi
          echo "bb setup ${module}: applying chezmoi-managed dotfiles."
          case "$module" in
            cmux)
              bash "$apply_script" "$HOME/.config/cmux" || return $?
              ;;
            herdr)
              bash "$apply_script" \
                "$HOME/.config/herdr" \
                "$HOME/.config/herdr-nvim" \
                "$HOME/.local/share/herdr-popups" \
                "$HOME/.local/bin/herdr-b2v-switch" \
                "$HOME/.local/bin/herdr-balance-panes" \
                "$HOME/.local/bin/herdr-confirm-close-pane" \
                "$HOME/.local/bin/herdr-gesture" \
                "$HOME/.local/bin/herdr-mru-tracker" \
                "$HOME/.local/bin/herdr-new-workspace" \
                "$HOME/.local/bin/herdr-pane-layout-status" \
                "$HOME/.local/bin/herdr-plugin-action" \
                "$HOME/.local/bin/herdr-popup" \
                "$HOME/.local/bin/herdr-scroll" \
                "$HOME/.local/bin/herdr-switch" \
                "$HOME/.local/bin/herdr-tab-step" \
                "$HOME/.local/bin/herdr-worktree" \
                "$HOME/.local/bin/b2v-open" \
                "$HOME/.local/bin/b2v-running" \
                "$HOME/.local/bin/b2v-switch-or" \
                "$HOME/.local/bin/b2v-try-switcher" \
                "$HOME/.local/bin/worktree-archive-merged" \
                "$HOME/.local/bin/worktree-focus" || return $?
              ;;
            rex)
              bash "$apply_script" \
                "$HOME/.config/rex" \
                "$HOME/.local/bin/rex-confirm-close" \
                "$HOME/.local/bin/rex-new-worktree" \
                "$HOME/.local/bin/rex-switch" || return $?
              ;;
            rift)
              bash "$apply_script" \
                "$HOME/.config/rift" \
                "$HOME/.local/bin/rift-focus-hook" || return $?
              ;;
            stablebar)
              bash "$apply_script" \
                "$HOME/.config/stablebar" \
                "$HOME/.local/bin/stablebar-leader-status" || return $?
              ;;
            espanso)
              bash "$apply_script" "$HOME/.config/espanso" || return $?
              ;;
            keychron)
              bash "$apply_script" \
                "$HOME/.config/keychron" \
                "$HOME/.local/bin/keychron-keymap" || return $?
              ;;
            alacritty)
              bash "$apply_script" "$HOME/.config/alacritty" || return $?
              ;;
            kitty)
              bash "$apply_script" "$HOME/.config/kitty" || return $?
              ;;
            wezterm)
              bash "$apply_script" "$HOME/.config/wezterm" || return $?
              ;;
            workstation)
              DOTFILES_DIR="$dotfiles_dir" chezmoi --source="$dotfiles_dir/chezmoi" apply --force || return $?
              ;;
          esac
          ;;
        *)
          echo "Unknown module: $module"
          echo "Run: bb help"
          return 1
          ;;
      esac
      ;;
    sync)
      if [[ -z "$dotfiles_dir" || ! -d "$dotfiles_dir" ]]; then
        echo "Error: Dotfiles directory not found. Set DOTFILES_DIR or run setup first."
        return 1
      fi

      if [[ $# -eq 0 ]]; then
        echo "Usage: bb sync <target> [push|pull]"
        echo "Targets: karabiner, raycast, rectangle-pro, bettertouchtool, macos-apps"
        return 1
      fi

      local target="${1:-}"
      local direction="${2:-pull}"

      case "$target" in
        karabiner)
          if [[ "$(uname)" != "Darwin" ]]; then
            echo "Karabiner Elements is macOS only."
            return 1
          fi
          if [[ ! -x "$dotfiles_dir/scripts/sync-karabiner.sh" ]]; then
            echo "Karabiner sync script not found."
            return 1
          fi
          "$dotfiles_dir/scripts/sync-karabiner.sh" "$direction"
          ;;
        raycast|rectangle|rectangle-pro|bettertouchtool|btt|macos-apps)
          if [[ "$(uname)" != "Darwin" ]]; then
            echo "macOS app export sync is macOS only."
            return 1
          fi
          if [[ ! -x "$dotfiles_dir/scripts/sync-macos-app-backups.sh" ]]; then
            echo "macOS app sync script not found."
            return 1
          fi
          "$dotfiles_dir/scripts/sync-macos-app-backups.sh" "$direction" "$target"
          ;;
        *)
          echo "Unknown sync target: $target"
          echo "Usage: bb sync <target> [push|pull]"
          echo "Targets: karabiner, raycast, rectangle-pro, bettertouchtool, macos-apps"
          return 1
          ;;
      esac

      ;;
    restore)
      if [[ -z "$dotfiles_dir" || ! -d "$dotfiles_dir" ]]; then
        echo "Error: Dotfiles directory not found. Set DOTFILES_DIR or run setup first."
        return 1
      fi

      local target="${1:-macos-apps}"
      local restore_script="$dotfiles_dir/scripts/restore-macos-app-backups.sh"

      if [[ ! -f "$restore_script" ]]; then
        echo "Restore helper not found: $restore_script"
        return 1
      fi

      bash "$restore_script" "$target"
      return $?
      ;;
    clipcascade)
      if [[ -z "$dotfiles_dir" || ! -d "$dotfiles_dir" ]]; then
        echo "Error: Dotfiles directory not found. Set DOTFILES_DIR or run setup first."
        return 1
      fi

      bash "$dotfiles_dir/scripts/setup-clipcascade.sh" "$@"
      return $?
      ;;
    update)
      bbup
      ;;
    backups-clean)
      _bb_backups_clean "$@"
      ;;
    tmux-clean)
      _bb_tmux_clean "$@"
      ;;
    status)
      local manifest_path="$HOME/.config/dotfiles/setup-manifest.json"
      local dotfiles_path_file="$HOME/.config/dotfiles/path"
      if [[ -f "$manifest_path" ]]; then
        echo "Manifest: $manifest_path"
        if command -v jq &> /dev/null; then
          jq '{apps, configs, features}' "$manifest_path"
        else
          cat "$manifest_path"
        fi
      elif [[ -f "$dotfiles_path_file" ]]; then
        echo "Base chezmoi state present via: $dotfiles_path_file"
        echo "No legacy setup manifest found yet. Run: bb setup"
      else
        echo "No setup manifest found. Run: bb setup"
      fi
      ;;
    tip|tips)
      if [[ -n "$dotfiles_dir" && -f "$dotfiles_dir/shell/tips.sh" ]]; then
        DOTFILES_TIPS_AUTO=0 source "$dotfiles_dir/shell/tips.sh"
        dotfiles_tip --force
      else
        echo "Tips are not available. Run: bb setup and enable Tips."
      fi
      ;;
    *)
      echo "Unknown command: $cmd"
      echo "Run: bb help"
      return 1
      ;;
  esac
}
