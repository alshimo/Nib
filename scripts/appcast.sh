#!/usr/bin/env bash
# Writes a signed Sparkle feed with one item for an update archive.
#
#   scripts/appcast.sh <Nib.zip> <download-url> <notes-url> <out.xml> [changes]
#
# Version, build number and minimum macOS are read from the app inside the zip.
# `changes` is one change per line (shown in the update window).
# Signs with the EdDSA key in your Keychain (account "nib").
set -euo pipefail
cd "$(dirname "$0")/.."

ZIP=$1 URL=$2 NOTES_URL=$3 OUT=$4
CHANGES=${5:-Improvements and fixes.}
SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin
PB=/usr/libexec/PlistBuddy

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
unzip -q "$ZIP" "Nib.app/Contents/Info.plist" -d "$TMP"
PLIST="$TMP/Nib.app/Contents/Info.plist"
VERSION=$($PB -c "Print :CFBundleShortVersionString" "$PLIST")
BUILD_NUMBER=$($PB -c "Print :CFBundleVersion" "$PLIST")
MIN_OS=$($PB -c "Print :LSMinimumSystemVersion" "$PLIST")

SIGNATURE=$("$SPARKLE_BIN/sign_update" --account nib "$ZIP")
NOTES_HTML=$(printf '%s\n' "$CHANGES" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's|.*|<li>&</li>|')

cat > "$OUT" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Nib</title>
    <link>https://github.com/alshimo/Nib</link>
    <item>
      <title>Nib $VERSION</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$BUILD_NUMBER</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MIN_OS</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>$NOTES_URL</sparkle:fullReleaseNotesLink>
      <description><![CDATA[<h3>What’s new</h3><ul>$NOTES_HTML</ul>]]></description>
      <enclosure url="$URL" type="application/octet-stream" $SIGNATURE/>
    </item>
  </channel>
</rss>
EOF
# Nib requires a signed feed (SURequireSignedFeed).
"$SPARKLE_BIN/sign_update" --account nib --disable-signing-warning "$OUT"
