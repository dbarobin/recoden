#!/usr/bin/env bash
# Runs scripts/click-test.swift on a copy of the app that has its own settings and folders.
# Needs FFmpeg, and Accessibility access for the terminal. It borrows the mouse for about a minute.
#   scripts/click-test.sh [Recoden.app] [--tree]
set -euo pipefail
cd "$(dirname "$0")/.."
source="${1:-build/release/Build/Products/Release/Recoden.app}"
work="$(mktemp -d)"
work="$(cd "$work" && pwd -P)"
app="$work/Recoden Click Test.app"
domain=io.github.dbarobin.recoden.clicktest
register=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
pid=
finish() {
  [[ -z "$pid" ]] || kill "$pid" 2>/dev/null || true
  sleep 3 # It saves its window positions as it quits.
  "$register" -u "$app" 2>/dev/null || true
  defaults delete "$domain" 2>/dev/null || true
  rm -rf "$work"
}
trap finish EXIT

swiftc -O scripts/click-test.swift -o "$work/click" &
ditto "$source" "$app"
plutil -replace CFBundleIdentifier -string "$domain" "$app/Contents/Info.plist"
# The copy must not answer recoden:// links or show up in Finder's services.
plutil -remove CFBundleURLTypes "$app/Contents/Info.plist"
plutil -remove NSServices "$app/Contents/Info.plist" 2>/dev/null || true
codesign --force --sign - --options runtime --entitlements App/Recoden.entitlements "$app" 2>/dev/null
mkdir -p "$work/home" "$work/files"
ffmpeg -v error -f lavfi -i testsrc2=s=640x360:d=1 -frames:v 1 "$work/files/picture.png"
ffmpeg -v error -f lavfi -i testsrc2=s=1920x1080:r=30:d=90 -f lavfi -i sine=d=90 -c:v libx264 -preset ultrafast -c:a aac "$work/files/film.mov"
wait
open -n --env CFFIXED_USER_HOME="$work/home" "$app" --args -AppleLanguages "(en)"
for _ in {1..40}; do pid="$(pgrep -f "$app/Contents/MacOS/Recoden" || true)"; [[ -z "$pid" ]] || break; sleep 0.25; done
sleep 2
"$work/click" "$pid" "$work/files" "$app" "${@:2}"
