#!/usr/bin/env bash
# Builds the release installers in build/out:
#   Recoden-<version>.dmg, Recoden-<version>.zip and SHA256SUMS.txt
#
# Signs ad hoc unless APPLE_SIGNING_IDENTITY names a Developer ID certificate in the keychain.
# With APPLE_ID, APPLE_PASSWORD and APPLE_TEAM_ID set too, it also notarizes.
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(scripts/version.sh)"
identity="${APPLE_SIGNING_IDENTITY:--}"
out=build/out
app=build/release/Build/Products/Release/Recoden.app
rm -rf "$out"
mkdir -p "$out"

xcodegen generate --quiet
xcodebuild -project Recoden.xcodeproj -scheme Recoden -configuration Release -derivedDataPath build/release \
  -destination "generic/platform=macOS" CODE_SIGNING_ALLOWED=NO -quiet build

helper="$app/Contents/Helpers/recoden"
for program in "$app/Contents/MacOS/Recoden" "$helper"; do
  archs=" $(lipo -archs "$program") "
  [[ "$archs" == *" arm64 "* && "$archs" == *" x86_64 "* ]] || { echo "$program is not universal: $archs" >&2; exit 1; }
done

options=(--force --options runtime --sign "$identity")
[[ "$identity" == - ]] || options+=(--timestamp)
codesign "${options[@]}" --identifier io.github.dbarobin.recoden.cli "$helper"
codesign "${options[@]}" --entitlements App/Recoden.entitlements "$app"
codesign --verify --deep --strict "$app"

notarize() {
  xcrun notarytool submit "$1" --apple-id "$APPLE_ID" --password "$APPLE_PASSWORD" --team-id "$APPLE_TEAM_ID" --wait
}
notarizing=false
[[ "$identity" == - || -z "${APPLE_ID:-}" ]] || notarizing=true

if $notarizing; then
  ditto -c -k --keepParent "$app" build/notarize.zip
  notarize build/notarize.zip
  xcrun stapler staple "$app"
fi
ditto -c -k --keepParent "$app" "$out/Recoden-$version.zip"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/Recoden.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "Recoden $version" -srcfolder "$stage" -fs HFS+ -format UDZO -ov -quiet "$out/Recoden-$version.dmg"
if $notarizing; then
  codesign --sign "$identity" --timestamp "$out/Recoden-$version.dmg"
  notarize "$out/Recoden-$version.dmg"
  xcrun stapler staple "$out/Recoden-$version.dmg"
fi

(cd "$out" && shasum -a 256 Recoden-* > SHA256SUMS.txt && cat SHA256SUMS.txt)
