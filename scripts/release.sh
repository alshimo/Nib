#!/usr/bin/env bash
# Publishes a release: universal build → Nib.dmg/.pkg/.zip on GitHub Releases →
# Homebrew cask → signed Sparkle feed (appcast.xml) so installed copies update.
#
#   scripts/release.sh            release the version in Resources/Info.plist
#   scripts/release.sh 0.2.0      bump the version (and build number), commit, release
#
# Needs a clean main, an authenticated `gh`, and the Sparkle signing key in your
# Keychain (account "nib", created by generate_keys).
set -euo pipefail
cd "$(dirname "$0")/.."

REPO=alshimo/Nib
TAP=alshimo/homebrew-tap
PLIST=Resources/Info.plist
PB=/usr/libexec/PlistBuddy

[[ -z "$(git status --porcelain)" ]] || { echo "Commit or stash your changes first." >&2; exit 1; }

if [[ $# -ge 1 ]]; then
  build=$($PB -c "Print :CFBundleVersion" "$PLIST")
  $PB -c "Set :CFBundleShortVersionString $1" "$PLIST"
  $PB -c "Set :CFBundleVersion $((build + 1))" "$PLIST"
  git commit -q -m "Release $1" "$PLIST"
fi
VERSION=$($PB -c "Print :CFBundleShortVersionString" "$PLIST")
TAG="v$VERSION"

if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  echo "$TAG is already released. Pass a new version: scripts/release.sh X.Y.Z" >&2; exit 1
fi

scripts/build.sh --universal --test
scripts/package.sh
SHA=$(shasum -a 256 build/Nib.zip | cut -d' ' -f1)

# What's new: commit subjects since the previous release.
PREV=$(git describe --tags --abbrev=0 HEAD^ 2>/dev/null || true)
CHANGES=$(git log --format='%s' ${PREV:+"$PREV"..}HEAD | grep -v -E '^(Release |Update appcast )' || true)
[[ -n "$CHANGES" ]] || CHANGES="Improvements and fixes."

# Signed Sparkle feed for installed copies (published to main after the release).
scripts/appcast.sh build/Nib.zip "https://github.com/$REPO/releases/download/$TAG/Nib.zip" \
  "https://github.com/$REPO/releases/tag/$TAG" appcast.xml "$CHANGES"

git push -q origin main
git tag "$TAG"
git push -q origin "$TAG"
gh release create "$TAG" build/Nib.dmg build/Nib.pkg build/Nib.zip --repo "$REPO" \
  --title "Nib $VERSION" --notes "$(cat <<EOF
## What’s new

$(printf '%s\n' "$CHANGES" | sed 's/^/- /')

Already using Nib 0.2.0 or later? It updates itself (or use **Check for Updates…** in the menu).

## Install

- **Nib.dmg**: open it and drag Nib onto Applications.
- **Nib.pkg**: a standard installer that puts Nib in Applications and opens it.

Nib is free and isn't notarized by Apple, so the first time macOS says it can't verify it.
Click **Done**, open **System Settings → Privacy & Security**, scroll down and click
**Open Anyway** next to the Nib message. You only do this once.

Or skip that step with Homebrew or the install script:

\`\`\`
brew install --cask alshimo/tap/nib
\`\`\`

\`\`\`
curl -fsSL https://raw.githubusercontent.com/$REPO/main/install.sh | bash
\`\`\`
EOF
)"

# Update the cask in the tap.
TAPDIR=.build/homebrew-tap
rm -rf "$TAPDIR"
gh repo clone "$TAP" "$TAPDIR" -- -q
mkdir -p "$TAPDIR/Casks"
sed -e "s/__VERSION__/$VERSION/" -e "s/__SHA256__/$SHA/" packaging/nib.rb > "$TAPDIR/Casks/nib.rb"
git -C "$TAPDIR" add Casks/nib.rb
git -C "$TAPDIR" commit -q -m "nib $VERSION"
git -C "$TAPDIR" push -q

# Publish the update feed last, once the download it points to exists.
git add appcast.xml
git commit -q -m "Update appcast for $VERSION"
git push -q origin main

echo "Released Nib $VERSION: https://github.com/$REPO/releases/tag/$TAG"
