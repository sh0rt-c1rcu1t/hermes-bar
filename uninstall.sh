#!/usr/bin/env bash
# Removes Hermes Bar. Hermes itself, and system packages, stay.
set -uo pipefail
HH="${HERMES_HOME:-$HOME/.hermes}"; HERMES="$HH/hermes-agent/.hermes/bin/hermes"; B="$HOME/.config/hypr/bindings.lua"
systemctl --user disable --now hermes-bar-ui hermes-bar hermes-bar-whisper hermes-echo-cancel 2>/dev/null
rm -f "$HOME"/.config/systemd/user/hermes-{bar,bar-ui,bar-whisper,echo-cancel}.service "$HOME/.config/pipewire/hermes-echo-cancel.conf"
rm -f "$HOME/.local/bin/hermes-bar" "$HOME/.config/hermes-bar.json"
rm -rf "$HOME/.local/share/hermes-bar" "$HOME/.local/share/hermes-bar-whisper" "$HH/skills/devops/hermes-bar"
if [ "$("$HERMES" config get stt.provider 2>/dev/null)" = fastlane ]; then "$HERMES" config set stt.provider local; "$HERMES" plugins disable voice-fast-lane; fi
rm -rf "$HH/plugins/voice-fast-lane"
sed -i '/^-- >>> Hermes Bar$/,/^-- <<< Hermes Bar$/d' "$B"
systemctl --user daemon-reload; hyprctl -i 0 reload >/dev/null
read -rp "Also remove hypruse (desktop control for Hermes)? [y/N] " yes
if [[ $yes == [yY]* ]]; then "$HERMES" mcp remove hypruse; uv tool uninstall hypruse; fi
echo "Removed."
