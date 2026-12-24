#!/usr/bin/env bash
# Installs Hermes Bar for the current user. Safe to run again: it updates in place.
# Options: --no-whisper  keep your own whisper.cpp server on port 8910 (or set HERMES_BAR_WHISPER)
#          --cpu         small speech model on the processor, even if there is a graphics card
#          --files-only  copy the program files and stop (for testing)
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
WHISPER_COMMIT=c331e9ca30b539cb5104150cabd654b6d6cd011c
MODEL_SHA=317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1
HYPRUSE_VERSION=0.17.0
HH="${HERMES_HOME:-$HOME/.hermes}"
SHARE="$HOME/.local/share"; UNITS="$HOME/.config/systemd/user"; BINDINGS="$HOME/.config/hypr/bindings.lua"
whisper=1 cpu=0 files=0
for a in "$@"; do case $a in --no-whisper) whisper=0;; --cpu) cpu=1;; --files-only) files=1;; *) echo "Unknown option $a"; exit 2;; esac; done
say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
die() { printf '\n\033[31mStopped: %s\033[0m\n' "$*" >&2; exit 1; }

HERMES="$HH/hermes-agent/.hermes/bin/hermes"
if [ $files = 0 ]; then
  say "1/6 Checking this PC"
  [ "$(id -u)" != 0 ] || die "run this as your normal user, not root."
  command -v pacman >/dev/null || die "this installer is for Arch-based Omarchy."
  [ -x "$HERMES" ] || die "Hermes Agent is not installed (looked for $HERMES). Install it, run 'hermes setup', then run this again."
  [ "$(hyprctl -i 0 eval 'local x = 1' 2>/dev/null)" = ok ] || die "this needs a running Hyprland that uses the Lua config (Omarchy 4)."
  grep -q 'o\.bind' "$BINDINGS" 2>/dev/null || die "$BINDINGS was not found, or is not the Omarchy 4 kind."
  sudo pacman -S --needed quickshell grim wtype libpulse pipewire jq uv ffmpeg curl git
fi

say "2/6 Program files"
mkdir -p "$SHARE/hermes-bar" "$HH/plugins/voice-fast-lane" "$HH/skills/devops/hermes-bar" "$UNITS" "$HOME/.config/pipewire" "$HOME/.local/bin"
cp -r bar/. "$SHARE/hermes-bar/"; cp README.md "$SHARE/hermes-bar/README.md"
install -m755 bar/hermes-bar "$HOME/.local/bin/hermes-bar"
cp -r plugin/voice-fast-lane/. "$HH/plugins/voice-fast-lane/"
cp skill/hermes-bar/SKILL.md "$HH/skills/devops/hermes-bar/"
cp units/hermes-bar.service units/hermes-bar-ui.service units/hermes-echo-cancel.service "$UNITS/"
cp units/hermes-echo-cancel.conf "$HOME/.config/pipewire/"
[ $files = 0 ] || { echo "Files copied."; exit 0; }

say "3/6 hypruse, the hands and eyes"
py=$("$HERMES" --print-runtime-command | jq -r '.[0]')
version=$("$py" -c 'import sys; print("%d.%d" % sys.version_info[:2])')   # must match Hermes: the bar loads hypruse itself
uv tool install --force --python "$version" "hypruse==$HYPRUSE_VERSION"
"$HERMES" mcp add hypruse --env HYPRUSE_AUTH_GUARD=strict HYPRUSE_JOURNAL=1 HYPRUSE_LAUNCH_A11Y=1 --command "$HOME/.local/bin/hypruse" < <(printf 'y\ny\ny\n') | tail -2

say "4/6 Speech recognition"
if [ $whisper = 1 ]; then
  W="$SHARE/hermes-bar-whisper"; mkdir -p "$W"
  sudo pacman -S --needed base-devel cmake vulkan-headers vulkan-icd-loader spirv-headers shaderc glslang vulkan-tools
  flags=(-DGGML_VULKAN=ON)
  if [ $cpu = 1 ] || ! vulkaninfo --summary 2>/dev/null | grep -qE 'TYPE_(DISCRETE|INTEGRATED)_GPU'; then cpu=1; flags=(); echo "Using the processor."; fi
  mode="$WHISPER_COMMIT-cpu$cpu"
  if [ "$(cat "$W/built" 2>/dev/null)" != "$mode" ]; then
    src=$(mktemp -d "$W/src.XXXX"); trap 'rm -rf "$src"' EXIT
    git -C "$src" init -q; git -C "$src" fetch -q --depth 1 https://github.com/ggml-org/whisper.cpp "$WHISPER_COMMIT"; git -C "$src" checkout -q FETCH_HEAD
    cmake -S "$src" -B "$src/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF "${flags[@]}" >/dev/null
    cmake --build "$src/build" -j"$(nproc)" --target whisper-server
    install -m755 "$src/build/bin/whisper-server" "$W/whisper-server"
    base=https://huggingface.co/ggerganov/whisper.cpp/resolve/main
    if [ $cpu = 1 ]; then curl -fL --progress-bar -o "$W/model.part" "$base/ggml-base.en.bin"
    else
      curl -fL --progress-bar -o "$W/model.part" "$base/ggml-large-v3-turbo-q8_0.bin"
      echo "$MODEL_SHA  $W/model.part" | sha256sum -c --quiet || die "the speech model did not download correctly. Run this again."
    fi
    mv "$W/model.part" "$W/model.bin"; echo "$mode" > "$W/built"
  fi
  cp units/hermes-bar-whisper.service "$UNITS/"
fi

say "5/6 Shortcuts"
if ! grep -q 'Hermes Bar' "$BINDINGS"; then
  cp "$BINDINGS" "$BINDINGS.before-hermes-bar"
  cat >> "$BINDINGS" <<EOF

-- >>> Hermes Bar
-- Ctrl+Space normally is the tmux prefix; tmux still answers to Ctrl+B.
hl.unbind("CTRL + SPACE")
o.bind("CTRL + SPACE", "Hermes Bar", "$HOME/.local/bin/hermes-bar toggle")
o.bind("SUPER + CTRL + SHIFT + BACKSPACE", "Stop AI desktop control", "$HOME/.local/bin/hypruse stop")
-- <<< Hermes Bar
EOF
  hyprctl -i 0 reload >/dev/null; sleep 1
  errors=$(hyprctl -i 0 configerrors | tr -d '[:space:]')
  [ -z "$errors" ] || { cp "$BINDINGS.before-hermes-bar" "$BINDINGS"; hyprctl -i 0 reload >/dev/null; die "Hyprland did not accept the shortcuts, so they were removed again: $errors"; }
fi

say "6/6 Starting"
systemctl --user daemon-reload
systemctl --user enable --now hermes-echo-cancel.service
[ $whisper = 0 ] || { systemctl --user enable hermes-bar-whisper.service; systemctl --user restart hermes-bar-whisper.service; }
systemctl --user enable hermes-bar.service hermes-bar-ui.service
systemctl --user restart hermes-bar.service hermes-bar-ui.service
read -rp "Also use the instant commands and local speech in Hermes's own voice chat? [y/N] " yes || yes=n
if [[ $yes == [yY]* ]]; then
  "$HERMES" plugins enable voice-fast-lane --no-allow-tool-override
  "$HERMES" config set stt.provider fastlane; "$HERMES" config set voice.barge_in true
  echo "Restart Hermes for that part."
fi
sleep 6
for u in hermes-bar hermes-bar-ui hermes-echo-cancel; do systemctl --user is-active -q $u || die "$u did not start. See: journalctl --user -u $u"; done
say "Done. Press Ctrl+Space and talk."
echo "It uses the model Hermes is set to, which must be able to see images. For speed pick a fast one in the bar's menu."
