#!/usr/bin/env bash
# ci-refresh-source-mtimes.sh -- make every tracked file of this checkout newer
# than anything already built in the shared, persistent cargo target.
#
# WHY. The self-hosted rust-ci job builds in a target that outlives the job and
# is shared by every runner registration on the host (ci-cache-slot.sh). Cargo
# decides whether a workspace crate is up to date from file mtimes alone, and
# its fingerprint does not include the checkout's path or the file contents. A
# registration's checkout persists too, and `actions/checkout` does not touch a
# file that did not change, so its files are usually OLDER than the last build
# in the slot, whoever made it. Cargo then calls that build Fresh and runs test
# binaries compiled from ANOTHER checkout, possibly of another commit:
#   - green can be a verdict on another pull request's code;
#   - paths compiled in with env!() name the other checkout. On 2026-12-26 runs
#     51933621426 (#405) and 51933785896 (#403) compiled nothing and failed at
#     import_golden.rs:467 with "not found" when spawning
#     CARGO_BIN_EXE_qontinui-ci. The logs do not print the path; most likely it
#     named the checkout that last built that slot (run 51930748541).
#
# So each job marks its own sources as new, and cargo rebuilds the workspace's
# crates once per job. Registry dependencies, most of a cold build, are not
# judged by mtime and stay warm.
#
# Run it once, while holding the slot's lock and before the first cargo
# command. Usage: bash ci-refresh-source-mtimes.sh [<checkout dir>]
set -euo pipefail

cd "${1:-.}"
count=$(git ls-files | wc -l)
[ "$count" -gt 0 ] || { echo "::error title=ci-refresh-source-mtimes::no tracked files in $PWD"; exit 1; }
# -c: never create a file that is tracked but absent.
git ls-files -z | xargs -0 touch -c --
echo "refreshed the mtime of $count tracked files, so cargo builds this checkout's crates"
