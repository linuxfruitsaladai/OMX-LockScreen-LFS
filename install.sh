#!/bin/bash
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ID="linuxfruitsaladai.omx-lockscreen-lfs"
DEST_DIR="$HOME/.config/omarchy/plugins/$PLUGIN_ID"

mkdir -p "$DEST_DIR"
find "$DEST_DIR" -mindepth 1 -maxdepth 1 -exec rm -rf {} +

for f in "$SRC_DIR"/*; do
  base="$(basename "$f")"
  [[ "$base" == "install.sh" || "$base" == "assets" || "$base" == "preview.png" ]] && continue
  cp -a "$f" "$DEST_DIR/$base"
done

omarchy plugin validate "$DEST_DIR"

# Disable any other active omarchy.lock provider before switching.
while IFS= read -r other_id; do
  [[ -n "$other_id" && "$other_id" != "$PLUGIN_ID" ]] || continue
  omarchy plugin disable "$other_id"
done < <(omarchy plugin list --json | jq -r '.[] | select(.enabled and (.id == "omarchy.lock" or .clonedFrom == "omarchy.lock")) | .id')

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
