#!/usr/bin/env bash
# shared-ci-files-parity.sh over fixture peers: equal, differing and unreadable.
set -uo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
script="$root/.github/scripts/shared-ci-files-parity.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
failed=0

peer() {
  rm -rf "$T/peer"
  mkdir -p "$T/peer/.github/scripts"
  cp "$root/.github/scripts/ci-cache-slot.sh" "$T/peer/.github/scripts/ci-cache-slot.sh"
  cp "$root/.github/scripts/ci-cache-slot-test.sh" "$T/peer/.github/scripts/test-ci-cache-slot.sh"
  cp "$root/.github/scripts/ci-target-sources.py" "$T/peer/.github/scripts/ci-target-sources.py"
  cp "$root/.github/scripts/ci-target-sources-test.sh" "$T/peer/.github/scripts/ci-target-sources-test.sh"
}

expect() {
  bash "$script" "$T/peer" >"$T/out" 2>&1
  local got=$?
  if [[ "$got" == "$1" ]]; then
    echo "ok: $2"
  else
    echo "FAIL: $2 (exit $got, want $1)"
    cat "$T/out"
    failed=1
  fi
}

peer
expect 0 "identical copies are equal"

echo "# drift" >>"$T/peer/.github/scripts/test-ci-cache-slot.sh"
expect 1 "a changed peer copy differs"

peer
echo "# drift" >>"$T/peer/.github/scripts/ci-target-sources.py"
expect 1 "a changed ci-target-sources.py differs"

echo "# drift" >>"$T/peer/.github/scripts/test-ci-cache-slot.sh"
rm "$T/peer/.github/scripts/ci-cache-slot.sh"
expect 2 "a missing peer file is unknown, even beside a difference"

rm -rf "$T/peer"
expect 2 "an absent peer checkout is unknown"

exit "$failed"
