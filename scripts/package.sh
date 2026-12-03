#!/usr/bin/env bash
# Packages build/Nib.app (from scripts/build.sh) for sharing:
#   build/Nib.zip   for Homebrew and install.sh
#   build/Nib.dmg   a window with Nib and an Applications shortcut to drag it onto
#   build/Nib.pkg   a standard installer that puts Nib in /Applications
#
# The DMG layout is written by dmgbuild (installed into .build/pyenv on first use).
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/Nib.app
[[ -d "$APP" ]] || { echo "Run scripts/build.sh first." >&2; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
WORK=.build/package
rm -rf "$WORK" && mkdir -p "$WORK"

# Zip
rm -f build/Nib.zip
ditto -c -k --keepParent "$APP" build/Nib.zip

# DMG
if [[ ! -x .build/pyenv/bin/dmgbuild ]]; then
  python3 -m venv .build/pyenv
  .build/pyenv/bin/pip install -q dmgbuild
fi
"$APP/Contents/MacOS/Nib" --render-dmg-background "$WORK"
tiffutil -cathidpicheck "$WORK/background.png" "$WORK/background@2x.png" -out "$WORK/background.tiff" 2>/dev/null
rm -f build/Nib.dmg
.build/pyenv/bin/dmgbuild -s packaging/dmg-settings.py \
  -D app="$APP" -D background="$WORK/background.tiff" "Nib" build/Nib.dmg

# PKG
mkdir -p "$WORK/root"
ditto "$APP" "$WORK/root/Nib.app"
cat > "$WORK/component.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><array><dict>
  <key>RootRelativeBundlePath</key><string>Nib.app</string>
  <key>BundleIsRelocatable</key><false/>
  <key>BundleIsVersionChecked</key><false/>
  <key>BundleHasStrictIdentifier</key><true/>
  <key>BundleOverwriteAction</key><string>upgrade</string>
</dict></array></plist>
EOF
pkgbuild --quiet --root "$WORK/root" --component-plist "$WORK/component.plist" \
  --install-location /Applications --scripts packaging/pkg/scripts \
  --identifier com.alshimo.nib.pkg --version "$VERSION" "$WORK/Nib-component.pkg"
sed "s/__VERSION__/$VERSION/" packaging/pkg/distribution.xml > "$WORK/distribution.xml"
rm -f build/Nib.pkg
productbuild --quiet --distribution "$WORK/distribution.xml" --resources packaging/pkg/resources \
  --package-path "$WORK" build/Nib.pkg

echo "Packaged Nib $VERSION: build/Nib.zip, build/Nib.dmg, build/Nib.pkg"
