#!/usr/bin/env bash
# Builds build/Nib.app: compiles the Swift package, assembles the bundle with
# its icon and prompts, and signs it. With a Developer ID certificate in the
# Keychain it signs with that, so macOS treats every build as the same app as
# the releases: Accessibility approval and Keychain access carry over with no
# password prompt. Without one it signs ad hoc, and macOS asks for the Keychain
# password again on each new build. NIB_SIGN_ID picks a certificate by name;
# NIB_SIGN_ID=- forces ad hoc.
#
#   scripts/build.sh             build
#   scripts/build.sh --test      build, then run offline checks
#   scripts/build.sh --install   build, copy to ~/Applications, relaunch
#   scripts/build.sh --universal build for Apple Silicon and Intel (for releases)
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/Nib.app
ID=com.alshimo.nib

BUILD_ARGS=(-c release --scratch-path .build)
for arg in "$@"; do
  [[ "$arg" == --universal ]] && BUILD_ARGS+=(--arch arm64 --arch x86_64)
done
xcrun swift build "${BUILD_ARGS[@]}"
BIN="$(xcrun swift build "${BUILD_ARGS[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Nib" "$APP/Contents/MacOS/Nib"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/prompts.json "$APP/Contents/Resources/prompts.json"

# App icon: render the SwiftUI artwork at 1024px, then build an .icns.
ICONSET=.build/AppIcon.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
"$BIN/Nib" --render-icon .build/icon-1024.png
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" .build/icon-1024.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" .build/icon-1024.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Sparkle (auto-updates). Nib isn't sandboxed, so its XPC services aren't needed.
FW="$APP/Contents/Frameworks/Sparkle.framework"
mkdir -p "$APP/Contents/Frameworks"
ditto "$BIN/Sparkle.framework" "$FW"
rm -rf "$FW/Versions/B/XPCServices" "$FW/XPCServices"
SIGN_ID="${NIB_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null \
  | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}"
SIGN_ID="${SIGN_ID:--}"
# Release builds (--universal) get the hardened runtime and a timestamp, which notarization needs.
SIGN_ARGS=(--force --sign "$SIGN_ID")
if [[ "$SIGN_ID" != - && " $* " == *" --universal "* ]]; then
  SIGN_ARGS+=(--options runtime --timestamp)
fi
codesign "${SIGN_ARGS[@]}" "$FW/Versions/B/Autoupdate"
codesign "${SIGN_ARGS[@]}" "$FW/Versions/B/Updater.app"
codesign "${SIGN_ARGS[@]}" "$FW"

if [[ "$SIGN_ID" == - ]]; then
  codesign --force --sign - --identifier "$ID" --entitlements packaging/Nib.entitlements \
    --requirements "=designated => identifier \"$ID\"" "$APP"
  echo "Built $PWD/$APP (ad hoc signed)"
else
  codesign "${SIGN_ARGS[@]}" --identifier "$ID" --entitlements packaging/Nib.entitlements "$APP"
  echo "Built $PWD/$APP (signed: $SIGN_ID)"
fi

for arg in "$@"; do
  case "$arg" in
    --test)
      "$APP/Contents/MacOS/Nib" --self-test
      ;;
    --install)
      pkill -x Nib || true
      mkdir -p "$HOME/Applications"
      rm -rf "$HOME/Applications/Nib.app"
      cp -R "$APP" "$HOME/Applications/Nib.app"
      open "$HOME/Applications/Nib.app"
      echo "Installed and launched $HOME/Applications/Nib.app"
      ;;
  esac
done
