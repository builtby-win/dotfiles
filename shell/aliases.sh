# Shell aliases
# builtby.win/dotfiles
#
# Note: Directory navigation is handled in zinit.sh:
#   - AUTO_CD: type `..` to cd up (no `cd` needed)
#   - rationalise-dot: `...` → `../..`, `....` → `../../..`, etc as you type

# Directory navigation
alias ..='cd ..'
alias ...='cd ../..'
alias ....='cd ../../..'
alias .....='cd ../../../..'
alias ......='cd ../../../../../'

# Global aliases (zsh only — allow usage like `ls .../foo`)
if [[ -n "${ZSH_VERSION:-}" ]]; then
  alias -g ...='../..'
  alias -g ....='../../..'
  alias -g .....='../../../..'
  alias -g ......='../../../../..'
fi

# Quick shortcuts
alias -- -='cd -'  # Go to previous directory
# Copy current working directory to clipboard (macOS / Wayland / X11 / WSL)
cwd() {
  local dir
  dir="$(pwd | tr -d '\n')"
  if command -v pbcopy >/dev/null 2>&1; then
    printf '%s' "$dir" | pbcopy
  elif command -v wl-copy >/dev/null 2>&1; then
    printf '%s' "$dir" | wl-copy
  elif command -v xclip >/dev/null 2>&1; then
    printf '%s' "$dir" | xclip -selection clipboard
  elif command -v xsel >/dev/null 2>&1; then
    printf '%s' "$dir" | xsel --clipboard --input
  elif command -v clip.exe >/dev/null 2>&1; then
    printf '%s' "$dir" | clip.exe
  else
    echo "cwd: no clipboard tool found (install pbcopy, wl-copy, xclip, or xsel)" >&2
    return 1
  fi
}
alias bw=bwbio

# Reload shell config
if [[ -n "$ZSH_VERSION" ]]; then
  alias rc="source ~/.zshrc"
elif [[ -n "$BASH_VERSION" ]]; then
  alias rc="source ~/.bashrc"
fi

# Common shortcuts
if [[ -n "${ZSH_VERSION:-}" ]]; then
  redo() { eval "sudo $(fc -ln -1)"; }
else
  alias redo="sudo !!"
fi

# Zed - default to opening current directory
zed() { command zed "${@:-.}"; }

# Pi model aliases with fallback support
#
# flash:  Try opencode/deepseek-v4-flash-free first, fall back to opencode-go/deepseek-v4-flash
# pro:    Try opencode/deepseek-v4-pro first, fall back to opencode-go/deepseek-v4-pro
# pi-*:   Direct model shortcuts without fallback

# Run pi with a primary model; if startup fails (non-zero, not user-cancelled),
# retry with a fallback model.
pi-with-fallback() {
  local primary="$1"
  local fallback="$2"
  shift 2

  pi --model "$primary" "$@"
  local ret=$?
  # Don't fall back on normal exit (0) or user interrupt (130=SIGINT, 143=SIGTERM)
  if [ $ret -ne 0 ] && [ $ret -ne 130 ] && [ $ret -ne 143 ]; then
    echo >&2 "⚠️  Primary model '$primary' failed (exit $ret). Falling back to '$fallback'..."
    pi --model "$fallback" "$@"
  fi
  return $?
}

# Named model shortcuts with automatic fallback
flash()  { pi-with-fallback "opencode/deepseek-v4-flash-free" "opencode-go/deepseek-v4-flash" "$@"; }
pro()    { pi-with-fallback "opencode/deepseek-v4-pro"      "opencode-go/deepseek-v4-pro"      "$@"; }

# Direct model shortcuts (no fallback)
alias pi-flash="pi --model opencode/deepseek-v4-flash-free"
alias pi-flash-go="pi --model opencode-go/deepseek-v4-flash"
alias pi-pro="pi --model opencode/deepseek-v4-pro"
alias pi-pro-go="pi --model opencode-go/deepseek-v4-pro"
alias pi-zen="pi --provider opencode"
alias pi-go="pi --provider opencode-go"
alias pi-sonnet="pi --model claude-sonnet-4"
alias pi-opus="pi --model claude-opus-4-7"

# CLI tool shortcuts — yolo mode (skip permission prompts) is on by default.
# Opt out per shell/session: export AGENT_YOLO=0  (or call `command <tool>` directly)
_yolo() {
  local flag="$1" tool="$2"; shift 2
  if [ "${AGENT_YOLO:-1}" = "0" ]; then
    command "$tool" "$@"
  else
    command "$tool" "$flag" "$@"
  fi
}

claude() { _yolo --dangerously-skip-permissions claude "$@"; }

c() {
  claude "$@"
}

alias o="opencode"
gemini() { _yolo --yolo gemini "$@"; }
agy() { _yolo --dangerously-skip-permissions agy "$@"; }
omp() { _yolo --auto-approve omp "$@"; }
opencode() { _yolo --auto opencode "$@"; }

g() {
  gemini "$@"
}

alias a="B2V_BYPASS_AGENT_WIZARD=1 b2v amp"
function kiro() {
  command kiro-cli "$@"
}
alias spark="command codex -m gpt-5.3-codex-spark"
codex() {
  B2V_BYPASS_AGENT_WIZARD=1 _yolo --dangerously-bypass-approvals-and-sandbox codex "$@"
}

alias co-="git checkout -"
alias gc-="git checkout -"
alias p="git add -p"
alias stash="git stash save -u"
alias rename="git branch -m"
alias amend="git commit --amend --no-verify"
alias bname='git rev-parse --abbrev-ref HEAD'

# Work in progress
alias ggwip="git add . && git commit -m 'wip' --no-verify"
alias unwip="git reset --soft HEAD~1"

# Back2Vibing
alias vibe="back2vibing"
alias vb="back2vibing"

# Ship it!
alias shipit='echo "       _~\n    _~ )_)_~\n    )_))_))_)\n    _!__!__!_\n    \______t/\n  ~~~~~~~~~~~~~" && git push origin $(git rev-parse --abbrev-ref HEAD 2> /dev/null)'
alias SHIPIT='echo "       _~\n    _~ )_)_~\n    )_))_))_)\n    _!__!__!_\n    \______t/\n  ~~~~~~~~~~~~~" && git push --force-with-lease origin $(git rev-parse --abbrev-ref HEAD 2> /dev/null)'

# Git shorthand (g* prefix convention)
alias gs='git status'
alias gd='git diff'
alias gdc='git diff --cached'
alias gl='git log --oneline --graph'
alias gll='git log --oneline --graph --all'
alias gco='git checkout'
alias gcob='git checkout -b'
alias gp='git push'
alias gpf='git push --force-with-lease'
alias gpl='git pull'
alias ga='git add'
alias gaa='git add -A'
alias gci='git commit'
alias gcia='git commit --amend --no-verify'
alias grb='git rebase'
alias grbc='git rebase --continue'
alias grba='git rebase --abort'
alias grbi='git rebase -i'
alias gcp='git cherry-pick'
alias grs='git reset'
alias grh='git reset --hard'
alias gst='git stash'
alias gsta='git stash apply'
alias gstp='git stash pop'
alias gmg='git merge'
alias gbl='git blame'
alias grv='git revert'
alias gplom='git pull origin main'
alias gpom='git pull origin main'

# Directory jumping (zoxide)
alias d="z"

# Package managers
alias pp="pnpm"
alias po="pnpm run"
alias ppr="pnpm run"

# Modern CLI replacements (if installed)
if command -v eza &> /dev/null; then
  alias ls="eza"
  alias ll="eza -la"
  alias la="eza -a"
  alias lt="eza --tree"
fi

if command -v bat &> /dev/null; then
  alias cat="bat"
elif command -v batcat &> /dev/null; then
  # Debian/Ubuntu ship bat as batcat
  alias cat="batcat"
fi

# Smart tmux launcher:
# - no args: reuse existing session by canonical root path, else create/connect via sesh
# - args: pass through to tmux as-is
tmux() {
  command tmux-smart "$@"
}
# Open omp with Muse Spark 1.3 and run /sync-main (extra args forwarded)
# Named sync-main so it does not shadow the POSIX `sync` command.
sync-main() {
  command -v omp >/dev/null 2>&1 || {
    echo "sync-main: omp is not installed."
    return 1
  }

  command omp --model opencode-go/muse-spark-1.3-contributor "/sync-main${1:+ $*}"
}
