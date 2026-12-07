#!/bin/sh
# Status-left label for the session: follows the active pane's cwd (same
# git-aware naming as window-name.sh) and appends the agent when one is running.
# Display only: real session names stay untouched so sesh/resurrect keep working.
# Usage: session-label.sh <pane_current_path> <pane_current_command> <session_name>

path=$1
command=$2
session=$3

namer="$HOME/.config/tmux/window-name.sh"
label=""
if [ -n "$path" ] && [ -x "$namer" ]; then
  label=$("$namer" "$path" "")
fi
[ -n "$label" ] || label=$session

case "${command##*/}" in
  omp|claude|codex|gemini|agy|muse|opencode|aider)
    label="$label · ${command##*/}"
    ;;
esac

printf '%s\n' "$label"
