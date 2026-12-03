#!/usr/bin/env bash
# End-to-end update test, all local: builds the current version and a fake
# 99.0.0, serves a signed feed for 99.0.0 on localhost, runs the current build
# from a temporary folder and waits for Sparkle to download, verify and install
# 99.0.0 over it. Your installed Nib isn't touched.
set -euo pipefail
cd "$(dirname "$0")/.."

PLIST=Resources/Info.plist
PB=/usr/libexec/PlistBuddy
T=$(mktemp -d)
PORT=$((20000 + RANDOM % 20000))
cp "$PLIST" "$T/Info.plist.orig"

cleanup() {
  cp "$T/Info.plist.orig" "$PLIST"
  pkill -f "$T/old/Nib.app" 2>/dev/null || true
  [[ -n "${SERVER:-}" ]] && kill "$SERVER" 2>/dev/null || true
  # The test turned on silent installs; put the default back.
  defaults delete com.alshimo.nib SUAutomaticallyUpdate 2>/dev/null || true
  rm -rf "$T"
}
trap cleanup EXIT

echo "→ Building the update (99.0.0)"
$PB -c "Set :CFBundleShortVersionString 99.0.0" -c "Set :CFBundleVersion 9999" "$PLIST"
scripts/build.sh >/dev/null
mkdir -p "$T/feed"
ditto -c -k --keepParent build/Nib.app "$T/feed/Nib.zip"
scripts/appcast.sh "$T/feed/Nib.zip" "http://127.0.0.1:$PORT/Nib.zip" \
  "http://127.0.0.1:$PORT/" "$T/feed/appcast.xml" "Test update"

echo "→ Building the current version"
cp "$T/Info.plist.orig" "$PLIST"
scripts/build.sh >/dev/null
mkdir -p "$T/old"
ditto build/Nib.app "$T/old/Nib.app"
OLD=$($PB -c "Print :CFBundleShortVersionString" "$T/old/Nib.app/Contents/Info.plist")

python3 -m http.server "$PORT" --bind 127.0.0.1 --directory "$T/feed" >/dev/null 2>&1 &
SERVER=$!
sleep 1

echo "→ Running $OLD and waiting for the update"
NIB_FEED_URL="http://127.0.0.1:$PORT/appcast.xml" NIB_UPDATE_TEST=1 \
  "$T/old/Nib.app/Contents/MacOS/Nib" >"$T/log.txt" 2>&1 &

for _ in $(seq 1 90); do
  NOW=$($PB -c "Print :CFBundleShortVersionString" "$T/old/Nib.app/Contents/Info.plist" 2>/dev/null || true)
  if [[ "$NOW" == 99.0.0 ]]; then
    codesign --verify --deep --strict "$T/old/Nib.app"
    echo "✓ Updated $OLD → $NOW in place; signature intact"
    grep '^update-test' "$T/log.txt" || true
    exit 0
  fi
  sleep 1
done
echo "✗ No update after 90s. Log:" >&2
cat "$T/log.txt" >&2
exit 1
