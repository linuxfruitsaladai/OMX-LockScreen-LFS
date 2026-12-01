#!/bin/bash
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ID="zammy.omx-lockscreen-lfs"
DEST_DIR="$HOME/.config/omarchy/plugins/$PLUGIN_ID"
OLD_PLUGIN_ID="zammy.pixel-lock"
OLD_DEST_DIR="$HOME/.config/omarchy/plugins/$OLD_PLUGIN_ID"

mkdir -p "$DEST_DIR"
find "$DEST_DIR" -mindepth 1 -maxdepth 1 -exec rm -rf {} +

for f in "$SRC_DIR"/*; do
  base="$(basename "$f")"
  [[ "$base" == "install.sh" || "$base" == "assets" ]] && continue
  cp -a "$f" "$DEST_DIR/$base"
done

omarchy plugin validate "$DEST_DIR"

# Disable competing omarchy.lock providers before switching.
for other_id in omarchy.lock io.github.palprateek.omafaze "$OLD_PLUGIN_ID"; do
  if omarchy plugin list --json | jq -e --arg id "$other_id" 'any(.[]; .id == $id and .enabled)' >/dev/null; then
    omarchy plugin disable "$other_id"
  fi
done

if [[ -d "$OLD_DEST_DIR" ]]; then
  rm -rf "$OLD_DEST_DIR"
fi

omarchy-shell shell rescanPlugins >/dev/null
for (( attempt = 0; attempt < 40; attempt++ )); do
  if omarchy plugin list --json | jq -e --arg id "$PLUGIN_ID" 'any(.[]; .id == $id)' >/dev/null; then
    break
  fi
  sleep 0.05
done

# Force clean reload when updating an already-enabled keepLoaded lock service.
if omarchy plugin list --json | jq -e --arg id "$PLUGIN_ID" 'any(.[]; .id == $id and .enabled)' >/dev/null; then
  if [[ "$(omarchy-shell lock isLocked 2>/dev/null || echo false)" != "true" ]]; then
    omarchy plugin disable "$PLUGIN_ID"
  fi
fi

omarchy plugin enable "$PLUGIN_ID"

# Restart omarchy-shell when unlocked so Qt's QML component cache picks up
# edits to keepLoaded lock services (LockView.qml / PixelField.qml).
if [[ "$(omarchy-shell lock isLocked 2>/dev/null || echo false)" != "true" ]]; then
  omarchy restart shell
fi

echo "Installed and enabled $PLUGIN_ID at $DEST_DIR"
