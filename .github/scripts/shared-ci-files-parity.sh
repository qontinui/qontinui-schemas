#!/usr/bin/env bash
# Are the CI files this repo shares with qontinui-supervisor still byte-identical?
#
# ci-cache-slot.sh, ci-target-sources.py and their tests are byte-identical
# copies that nothing compared: a slot test fix that landed in supervisor alone
# left this repo's copy failing an unrelated land six days later (schemas#420,
# fixed by schemas#421).
#
# Usage: shared-ci-files-parity.sh <qontinui-supervisor checkout>
# Exit:  0 every pair equal; 1 a pair differs; 2 UNKNOWN (a file that cannot be
#        read is never equal). 2 wins over 1.
set -uo pipefail

here="$(cd "$(dirname "$0")/../.." && pwd)"
peer="${1:?usage: $0 <qontinui-supervisor checkout>}"

# <path here>:<path in qontinui-supervisor>
roster=(
  .github/scripts/ci-cache-slot.sh:.github/scripts/ci-cache-slot.sh
  .github/scripts/ci-cache-slot-test.sh:.github/scripts/test-ci-cache-slot.sh
  .github/scripts/ci-target-sources.py:.github/scripts/ci-target-sources.py
  .github/scripts/ci-target-sources-test.sh:.github/scripts/ci-target-sources-test.sh
)

differs=0
unknown=0
for pair in "${roster[@]}"; do
  mine="${pair%%:*}" theirs="${pair#*:}"
  if [[ ! -r "$here/$mine" || ! -r "$peer/$theirs" ]]; then
    echo "::error::UNKNOWN: cannot read $mine or qontinui-supervisor/$theirs"
    unknown=1
    continue
  fi
  cmp -s "$here/$mine" "$peer/$theirs"
  case $? in
    0) echo "equal: $mine == qontinui-supervisor/$theirs" ;;
    1)
      echo "::error file=$mine::differs from qontinui-supervisor/$theirs - port the newer change to the other copy"
      differs=1
      ;;
    *)
      echo "::error::UNKNOWN: comparing $mine failed"
      unknown=1
      ;;
  esac
done

((unknown)) && exit 2
exit "$differs"
