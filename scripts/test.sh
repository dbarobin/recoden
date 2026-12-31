#!/usr/bin/env bash
# Runs all tests. The live ones make small films and convert them with the installed FFmpeg.
#   scripts/test.sh          everything
#   scripts/test.sh --unit   without FFmpeg
# The live tests are independent, so each runs in a process of its own at the same time.
set -euo pipefail
cd "$(dirname "$0")/.."
package=Packages/RecodenKit
export NO_COLOR=1
swift build --build-tests --package-path "$package" 2>&1 | { grep -E "error:" || true; }

logs="$(mktemp -d)"
trap 'rm -rf "$logs"' EXIT
pids=() names=()
run() { swift test --package-path "$package" --skip-build --ignore-lock "${@:2}" > "$logs/$1" 2>&1 & pids+=($!); names+=("$1"); }
run unit --skip "LiveTests/"
if [[ "${1:-}" != --unit ]]; then
  while read -r name; do run "$name" --filter "LiveTests/$name\\("; done < <(swift test list --package-path "$package" --skip-build 2>/dev/null | sed -n 's|.*LiveTests/\([A-Za-z0-9]*\)(.*|\1|p' | sort -u)
  [[ ${#names[@]} -gt 5 ]] || { echo "the live tests were not found" >&2; exit 1; }
fi

failed=0
for index in "${!pids[@]}"; do
  log="$logs/${names[$index]}"
  if wait "${pids[$index]}" && grep -qE 'with [1-9][0-9]* tests? .*passed' "$log"; then echo "passed  $(sed -nE 's/.*with ([0-9]+) tests? .*passed.*/\1/p' "$log" | awk '{ n += $1 } END { print n }')  ${names[$index]}"
  else failed=1; echo "FAILED  ${names[$index]}"; grep -E '✘|error:' "$log" || tail -20 "$log"; fi
done
exit $failed
