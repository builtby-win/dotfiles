#!/bin/bash
# Omarchy (Arch) desktop setup: cross-platform apps, Helium as default browser, Tailscale, and the keyd keyboard layer.
# Run from a terminal; it prompts for your sudo password.

set -euo pipefail

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KEYD_DIR="$DOTFILES_DIR/linux/keyd"

REPO_PACKAGES=(
  ghostty
  helium-browser-bin
  bitwarden
  google-chrome
  visual-studio-code-bin
  discord
  obs-studio
  moonlight-qt
  sunshine
  fnm
  github-cli
  diff-so-fancy
  ttf-jetbrains-mono
  ttf-fira-code
  keyd
)
AUR_PACKAGES=(
  vicinae-bin
  sesh-bin
)

[[ "$(uname -s)" == "Linux" ]] || { echo "Linux only" >&2; exit 1; }
command -v pacman >/dev/null || { echo "pacman not found (Arch/Omarchy only)" >&2; exit 1; }

echo "==> Installing apps"
sudo pacman -S --needed "${REPO_PACKAGES[@]}"
yay -S --needed --answerdiff None --answerclean None "${AUR_PACKAGES[@]}"

echo "==> Setting Helium as the default browser"
# Omarchy's hyprland-mimeapps.list points http(s) at omarchy-browser.desktop, so xdg-settings'
# read-back check fails unless it only sees mimeapps.list (same override as `omarchy default browser`).
env -u BROWSER XDG_CURRENT_DESKTOP= xdg-settings set default-web-browser helium.desktop

echo "==> Validating keyd configs"
for conf in "$KEYD_DIR"/*.conf; do
  keyd check "$conf"
done

echo "==> Installing keyd configs and starting the service"
for conf in "$KEYD_DIR"/*.conf; do
  sudo install -Dm644 "$conf" "/etc/keyd/$(basename "$conf")"
done
sudo systemctl enable --now keyd
sudo keyd reload

echo "==> Installing the Hyprland jk leader"
HYPR_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
install -Dm644 "$DOTFILES_DIR/linux/hypr/leader.lua" "$HYPR_DIR/leader.lua"
grep -qxF 'require("hypr.leader")' "$HYPR_DIR/bindings.lua" || printf '\nrequire("hypr.leader")\n' >> "$HYPR_DIR/bindings.lua"
install -Dm644 "$DOTFILES_DIR/linux/hypr/arrows.lua" "$HYPR_DIR/arrows.lua"
grep -qxF 'require("hypr.arrows")' "$HYPR_DIR/bindings.lua" || printf 'require("hypr.arrows")\n' >> "$HYPR_DIR/bindings.lua"
install -Dm644 "$DOTFILES_DIR/linux/hypr/carousel.lua" "$HYPR_DIR/carousel.lua"
grep -qxF 'require("hypr.carousel")' "$HYPR_DIR/bindings.lua" || printf 'require("hypr.carousel")\n' >> "$HYPR_DIR/bindings.lua"
install -Dm644 "$DOTFILES_DIR/linux/hypr/games.lua" "$HYPR_DIR/games.lua"
grep -qxF 'require("hypr.games")' "$HYPR_DIR/bindings.lua" || printf 'require("hypr.games")\n' >> "$HYPR_DIR/bindings.lua"

echo "==> Installing the jk leader bar indicator"
bash "$DOTFILES_DIR/scripts/apply-chezmoi.sh" "$HOME/.config/omarchy/plugins/builtby.leader"
if omarchy-shell shell ping >/dev/null 2>&1; then
  omarchy-shell shell rescanPlugins
  omarchy plugin enable builtby.leader
  omarchy bar put builtby.leader --section left --after omarchy.workspaces
fi

echo "==> Setting up Tailscale"
if omarchy-installed-service-tailscale; then
  echo "Tailscale already installed and running"
else
  # Omarchy's installer: package, tailscaled, `tailscale up` (prints a login URL),
  # operator access, Taildrop receiver, bar plugin and admin web app.
  omarchy-install-service-tailscale
fi

echo "==> Starting vicinae"
if ! pgrep -x vicinae >/dev/null; then
  setsid -f uwsm-app -- vicinae server >/dev/null 2>&1
fi

hyprctl reload >/dev/null

echo
echo "Done. keyd is live on connected keyboards. Panic exit: Backspace + Escape + Enter."
echo "Vicinae has no built-in kill-process command; install 'Process Manager' from the"
echo "Vicinae store (root search -> Store -> 'Process Manager') for Kill Process:"
echo "  vicinae://extensions/leonkohli/process-manager"
