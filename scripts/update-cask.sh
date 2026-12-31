#!/usr/bin/env bash
# Points Casks/recoden.rb at a published release.
#   scripts/update-cask.sh 0.1.0                       download SHA256SUMS.txt from GitHub
#   scripts/update-cask.sh 0.1.0 path/SHA256SUMS.txt   use a local file
set -euo pipefail

version="${1:?usage: update-cask.sh <version> [SHA256SUMS.txt]}"
version="${version#v}"
cask="$(cd "$(dirname "$0")/.." && pwd)/Casks/recoden.rb"

if [[ -n "${2:-}" ]]; then
  sums="$(cat "$2")"
else
  sums="$(curl -fsSL "https://github.com/dbarobin/recoden/releases/download/v${version}/SHA256SUMS.txt")"
fi
sum="$(awk -v f="Recoden-${version}.dmg" '$2 == f || $2 == "*" f { print $1 }' <<<"$sums")"
[[ "$sum" =~ ^[0-9a-f]{64}$ ]] || { echo "no checksum for Recoden-${version}.dmg" >&2; exit 1; }

V="$version" S="$sum" perl -pi -e 's/^(  version ")[^"]*/$1$ENV{V}/; s/^(  sha256 ")[0-9a-f]{64}/$1$ENV{S}/' "$cask"
grep -q "\"$version\"" "$cask" && grep -q "$sum" "$cask" || { echo "Casks/recoden.rb was not updated" >&2; exit 1; }
echo "Casks/recoden.rb now points at ${version}"
