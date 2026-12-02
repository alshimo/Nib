#!/usr/bin/env bash
# Publishes a release: universal build → Nib.zip on GitHub Releases → Homebrew cask.
#
#   scripts/release.sh            release the version in Resources/Info.plist
#   scripts/release.sh 0.2.0      bump the version (and build number), commit, release
#
# Needs a clean, pushed main and an authenticated `gh`.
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
ZIP=build/Nib.zip
rm -f "$ZIP"
ditto -c -k --keepParent build/Nib.app "$ZIP"
SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)

git push -q origin main
git tag "$TAG"
git push -q origin "$TAG"
gh release create "$TAG" "$ZIP" --repo "$REPO" --title "Nib $VERSION" --notes "$(cat <<EOF
Install with Homebrew:

\`\`\`
brew install --cask alshimo/tap/nib
\`\`\`

or with the install script:

\`\`\`
curl -fsSL https://raw.githubusercontent.com/$REPO/main/install.sh | bash
\`\`\`

Nib isn't notarized. Downloading Nib.zip in a browser marks it as quarantined and macOS
won't open it; use one of the commands above instead, or run
\`xattr -dr com.apple.quarantine /Applications/Nib.app\` after unzipping.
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

echo "Released Nib $VERSION: https://github.com/$REPO/releases/tag/$TAG"
