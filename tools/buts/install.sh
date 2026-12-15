#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p "$HOME/.local/bin"
go build -o "$HOME/.local/bin/buts" .
