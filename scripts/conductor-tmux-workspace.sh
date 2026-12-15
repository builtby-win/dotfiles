#!/bin/sh
set -eu

PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"
export PATH

state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/conductor-tmux-workspaces"
mkdir -p "$state_dir"

action="${1:-}"
exec 2>>"$state_dir/log"
log() { printf '[%s] %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$action" "$*" >&2; }
trap 'rc=$?; if [ "$rc" = 0 ]; then log "ok"; else log "FAILED rc=$rc"; fi' EXIT
log "start path=${CONDUCTOR_WORKSPACE_PATH:-unset} name=${CONDUCTOR_WORKSPACE_NAME:-unset}"

tmux_bin=$(command -v tmux 2>/dev/null || true)
[ -n "$tmux_bin" ] || { log "tmux not found"; exit 1; }

resolve_repo_name() {
  basename "$(dirname "${CONDUCTOR_WORKSPACE_PATH:?}")"
}

workspace_label() {
  printf '%s-%s\n' "$(resolve_repo_name)" "$CONDUCTOR_WORKSPACE_NAME"
}

session_name() {
  label=$(workspace_label)
  printf '%s' "$label" | tr -c 'A-Za-z0-9_-' '_'
}

setup() {
  name=$(session_name)
  created=0

  if ! "$tmux_bin" has-session -t "=$name" 2>/dev/null; then
    "$tmux_bin" new-session -d -e NO_AUTO_HERDR=1 -s "$name" -c "$CONDUCTOR_WORKSPACE_PATH"
    created=1
  fi

  if [ "$created" = 1 ] && [ -n "${CONDUCTOR_WORKSPACE_COMMAND:-}" ]; then
    pane_id=$("$tmux_bin" list-panes -t "=$name" -F '#{pane_id}' | python3 -c 'import sys; print(next(sys.stdin, "").strip())')
    [ -n "$pane_id" ] || { log "session has no pane"; return 1; }
    "$tmux_bin" send-keys -t "$pane_id" -l "$CONDUCTOR_WORKSPACE_COMMAND"
    "$tmux_bin" send-keys -t "$pane_id" Enter
  fi

  log "opening Ghostty session=$name"
  open -na Ghostty.app --args -e "$tmux_bin" attach-session -t "=$name" >/dev/null 2>&1
}

archive() {
  name=$(session_name)
  "$tmux_bin" kill-session -t "=$name" >/dev/null 2>&1 || true
}

case "$action" in
  setup) setup ;;
  archive) archive ;;
  *) printf 'usage: %s setup|archive\n' "$0" >&2; exit 2 ;;
esac
