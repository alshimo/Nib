#!/usr/bin/env bash
# Installs the latest Nib release:
#   curl -fsSL https://raw.githubusercontent.com/alshimo/Nib/main/install.sh | bash
set -euo pipefail

URL="https://github.com/alshimo/Nib/releases/latest/download/Nib.zip"

if [[ "$(uname)" != Darwin ]]; then
  echo "Nib runs on macOS only." >&2; exit 1
fi
major="$(sw_vers -productVersion | cut -d. -f1)"
if (( major < 14 )); then
  echo "Nib needs macOS 14 (Sonoma) or later." >&2; exit 1
fi

# /Applications if we can write there, otherwise ~/Applications.
DEST=/Applications
if [[ ! -w "$DEST" ]]; then
  DEST="$HOME/Applications"
  mkdir -p "$DEST"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading Nib…"
curl -fL --progress-bar "$URL" -o "$TMP/Nib.zip"
ditto -x -k "$TMP/Nib.zip" "$TMP"
[[ -d "$TMP/Nib.app" ]] || { echo "The download didn't contain Nib.app." >&2; exit 1; }

pkill -x Nib 2>/dev/null && sleep 0.5 || true
rm -rf "$DEST/Nib.app"
ditto "$TMP/Nib.app" "$DEST/Nib.app"
# Nib is ad hoc signed, not notarized; make sure no quarantine flag blocks it.
xattr -dr com.apple.quarantine "$DEST/Nib.app" 2>/dev/null || true

echo "Installed $DEST/Nib.app"
open "$DEST/Nib.app"
echo "Nib is in your menu bar. Allow Accessibility when asked, then add an API key in Settings."
