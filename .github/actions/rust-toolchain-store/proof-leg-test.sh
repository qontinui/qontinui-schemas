#!/usr/bin/env bash
# Tests for proof-leg.sh, over fixture trees in a temp dir. Hermetic: no
# network, no rustup, no cargo. The account home is a temp directory, passed
# through a seam the workflow never sets, and the toolchain is a stand-in tree
# of shell scripts built by a stand-in installer (store.sh's own seam).
#
# What it covers: the stale sweep's name and age filter, the cleanup's path
# guard, the file digest, the two legs computing one start instant, a leg with
# no peer failing inside its bound, and one whole run of two legs at once
# (rendezvous, store.sh ensure, use) whose two evidence documents
# proof-verdict.py accepts; then the leg's own refusals, and the two control
# legs against a stand-in rustup.
#
# Nothing outside the temp dir is read or written. This file runs INSIDE a CI
# job, so every call has GITHUB_ACTIONS, GITHUB_ENV, GITHUB_PATH and
# GITHUB_OUTPUT removed or pointed into the temp dir, and no output of the
# scripts under test is echoed raw: a `::notice` line from a fixture must never
# become an annotation on the job that runs these tests.
#
# Linux only, like the scripts: it needs flock (util-linux). Where flock is
# missing it SKIPS LOUDLY, and under CI (CI=true) a skip is a failure.
#
# Run: bash .github/actions/rust-toolchain-store/proof-leg-test.sh
# Mutation runs: PROOF_LEG_SUT=<a mutated copy of proof-leg.sh, inside a copy
#   of this whole directory> bash <this file>
#
# check() evals its single-quoted condition later, so the variables it names
# are read there, and cleanup runs from a trap: SC2016, SC2034 and SC2329 do
# not apply.
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="${PROOF_LEG_SUT:-$here/proof-leg.sh}"
sut_dir="$(cd "$(dirname "$SUT")" && pwd)"
STORE="$sut_dir/store.sh"
VERDICT="$sut_dir/proof-verdict.py"

# The number of cases this file defines. A case that silently stops running
# makes the count differ and the run red.
EXPECTED_CASES=90

if ! command -v flock >/dev/null 2>&1; then
  echo "SKIPPED: flock is not on PATH here ($(uname -s)). proof-leg.sh is Linux-only;"
  echo "SKIPPED: NONE of its tests ran. The ubuntu CI job is the real run."
  if [ -n "${CI:-}" ]; then echo "FAIL - flock missing under CI: refusing to pass a test that did not run"; exit 1; fi
  exit 0
fi

fails=0
cases=0
last_out=""
show() { printf '%s\n' "$1" | sed -e 's/::/: :/g' -e 's/^/      | /' | head -n 40; }
pass() { cases=$((cases + 1)); printf 'ok   - %s\n' "$1"; }
fail() { cases=$((cases + 1)); printf 'FAIL - %s\n' "$1"; fails=$((fails + 1)); if [ -n "$last_out" ]; then show "$last_out"; fi; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

T="$(mktemp -d)"
cleanup() {
  chmod -R u+w "$T" 2>/dev/null
  rm -rf "$T"
}
trap cleanup EXIT

AH="$T/account"                       # the stand-in account home
BASE="$AH/.cache/qontinui-toolchain-proof"
TRIPLE=x86_64-unknown-linux-gnu
KEY=1.95.0-x86_64-unknown-linux-gnu-0c6afc67cf3d8c33   # 1.95.0 with clippy, rustfmt
BASEPATH=$PATH
# Seconds from the later leg's arrival to the instant both legs start at. A leg
# that computes the instant after it has passed dies INCONCLUSIVE, so this is
# the stall a loaded machine may put between a leg's arrival and its sleep.
OFFSET=5

# Runs the script as a job outside Actions would, with the account home seam.
# Extra VAR=value words come first.
pl() {
  env -u GITHUB_ACTIONS -u GITHUB_ENV -u GITHUB_PATH -u GITHUB_OUTPUT -u RUNNER_NAME \
    -u RUSTUP_HOME -u RUSTUP_TOOLCHAIN -u CARGO_HOME -u PROOF_LEG -u PROOF_RUN_ID -u PROOF_RUN_ATTEMPT \
    PROOF_LEG_TEST_ACCOUNT_HOME="$AH" "$@"
}
sealed_tree() { mkdir -p "$1/store/entries/k/bin"; echo x > "$1/store/entries/k/bin/cargo"; chmod -R a-w "$1/store"; }

check "the script parses (bash -n)" 'bash -n "$SUT"'

# ── The stale sweep ─────────────────────────────────────────────────────────
# Must fail on: anything removed that is not a <digits>-<digits> directory
# directly under the proof's directory and older than two days, or this run's.
mkdir -p "$BASE" "$T/outside/kept"
for d in 100-1 101-1 notes 12a-1 100-1x 77-1; do mkdir -p "$BASE/$d"; done
sealed_tree "$BASE/100-1"
echo plain > "$BASE/103-1"
ln -s "$T/outside" "$BASE/106-1"
touch -d '3 days ago' "$BASE/100-1" "$BASE/notes" "$BASE/12a-1" "$BASE/100-1x" "$BASE/77-1" "$BASE/103-1"
touch -h -d '3 days ago' "$BASE/106-1"
touch -d '47 hours ago' "$BASE/101-1"
last_out=$(pl PROOF_RUN_ID=77 PROOF_RUN_ATTEMPT=1 bash "$SUT" sweep 2>&1); rc=$?
check "(sweep) the sweep succeeds (rc=$rc)" '[ "$rc" = 0 ]'
check "(sweep) a run directory three days old goes, sealed tree and all" '[ ! -e "$BASE/100-1" ]'
check "(sweep) ...and the log names it" 'printf "%s\n" "$last_out" | grep -Fq "sweep: removed the stale run directory 100-1"'
check "(sweep) a run directory 47 hours old stays" '[ -d "$BASE/101-1" ]'
check "(sweep) this run's own directory stays, however old" '[ -d "$BASE/77-1" ]'
check "(sweep) old directories not named <digits>-<digits> stay" '[ -d "$BASE/notes" ] && [ -d "$BASE/12a-1" ] && [ -d "$BASE/100-1x" ]'
check "(sweep) an old FILE with a run directory's name stays" '[ -f "$BASE/103-1" ]'
check "(sweep) an old symlink with a run directory's name stays, and so does what it points at" '[ -L "$BASE/106-1" ] && [ -d "$T/outside/kept" ]'
last_out=$(pl PROOF_RUN_ID=77 PROOF_RUN_ATTEMPT=1 PROOF_LEG_TEST_ACCOUNT_HOME="$T/no-such-home" bash "$SUT" sweep 2>&1); rc=$?
check "(sweep) with no proof directory at all it does nothing and succeeds (rc=$rc)" '[ "$rc" = 0 ] && [ ! -e "$T/no-such-home" ]'

# ── Cleanup ─────────────────────────────────────────────────────────────────
# Must fail on: anything but exactly this run's directory removed, a run
# directory left behind, or a path built from anything but two numbers.
sealed_tree "$BASE/77-1"
mkdir -p "$BASE/78-1/legs"
last_out=$(pl PROOF_RUN_ID=77 PROOF_RUN_ATTEMPT=1 bash "$SUT" cleanup 2>&1); rc=$?
check "(cleanup) it succeeds on a run directory holding a sealed tree (rc=$rc)" '[ "$rc" = 0 ]'
check "(cleanup) the run directory is gone" '[ ! -e "$BASE/77-1" ]'
check "(cleanup) another run's directory, and everything else beside it, stays" '[ -d "$BASE/78-1/legs" ] && [ -d "$BASE/101-1" ] && [ -d "$BASE/notes" ] && [ -f "$BASE/103-1" ]'
check "(cleanup) it prints the parent's listing, which shows the neighbour and not this run" 'printf "%s\n" "$last_out" | grep -Eq " 78-1$" && ! printf "%s\n" "$last_out" | grep -Eq " 77-1$"'
check "(cleanup) ...and says the directory is gone" 'printf "%s\n" "$last_out" | grep -Fq "cleanup: $BASE/77-1 is gone"'
last_out=$(pl PROOF_RUN_ID=77 PROOF_RUN_ATTEMPT=1 bash "$SUT" cleanup 2>&1); rc=$?
check "(cleanup) a run directory that never existed is not an error (rc=$rc)" '[ "$rc" = 0 ] && printf "%s\n" "$last_out" | grep -Fq "does not exist (no leg of this run created it)"'
for bad in "../78-1" "78-1/.." "7 8" "" "78a"; do
  last_out=$(pl PROOF_RUN_ID="$bad" PROOF_RUN_ATTEMPT=1 bash "$SUT" cleanup 2>&1); rc=$?
  check "(cleanup) the run id '$bad' is refused and nothing is removed (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "is not a run id" && [ -d "$BASE/78-1/legs" ]'
done
last_out=$(pl PROOF_RUN_ID=78 PROOF_RUN_ATTEMPT="1/../../.." bash "$SUT" cleanup 2>&1); rc=$?
check "(cleanup) an attempt that is not a number is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "is not a run attempt" && [ -d "$BASE/78-1/legs" ]'
ln -s "$T/outside" "$BASE/79-1"
last_out=$(pl PROOF_RUN_ID=79 PROOF_RUN_ATTEMPT=1 bash "$SUT" cleanup 2>&1); rc=$?
check "(cleanup) a symlink in the run directory's place is refused, and its target is untouched (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "is a symlink" && [ -d "$T/outside/kept" ] && [ -L "$BASE/79-1" ]'
rm -f "$BASE/79-1"
last_out=$(pl PROOF_RUN_ID=78 PROOF_RUN_ATTEMPT=1 PROOF_LEG_TEST_ACCOUNT_HOME="relative/home" bash "$SUT" cleanup 2>&1); rc=$?
check "(cleanup) an account home that is not an absolute path is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "is not an absolute path"'
last_out=$(pl PROOF_RUN_ID=78 PROOF_RUN_ATTEMPT=1 GITHUB_ACTIONS=true bash "$SUT" cleanup 2>&1); rc=$?
check "(cleanup) a test seam set inside an Actions step is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "test seam PROOF_LEG_TEST_ACCOUNT_HOME is set inside a GitHub Actions step" && [ -d "$BASE/78-1/legs" ]'

# ── The file digest ─────────────────────────────────────────────────────────
# Must fail on: a changed byte, mode, modification time, link target or file
# list that leaves the digest as it was, or a read that changes it.
D="$T/digest/tree"; mkdir -p "$D/bin" "$D/lib"
printf 'aaaa\n' > "$D/bin/cargo"; printf 'bbbb\n' > "$D/lib/std.rlib"; ln -s cargo "$D/bin/link"
touch -d '2026-01-01 00:00:00' "$D/bin/cargo" "$D/lib/std.rlib" "$D/bin" "$D/lib" "$D"
# The link too, so that retargeting it below changes its target and nothing else.
touch -h -d '2026-01-01 00:00:00' "$D/bin/link"
digest() { pl bash "$SUT" digest "$D" 2>&1; }
d0=$(digest); rc=$?
check "(digest) a tree has a sha256 digest (rc=$rc, $d0)" '[ "$rc" = 0 ] && [[ "$d0" =~ ^[0-9a-f]{64}$ ]]'
cat "$D/bin/cargo" "$D/lib/std.rlib" > /dev/null; ls -la "$D/bin" > /dev/null
check "(digest) reading the tree does not change it" '[ "$(digest)" = "$d0" ]'
printf 'aaab\n' > "$D/bin/cargo"; touch -d '2026-01-01 00:00:00' "$D/bin/cargo" "$D/bin"
d1=$(digest)
check "(digest) one changed byte, same size and same times, changes it" '[ "$d1" != "$d0" ] && [[ "$d1" =~ ^[0-9a-f]{64}$ ]]'
chmod a+x "$D/lib/std.rlib"; d2=$(digest)
check "(digest) a changed mode changes it" '[ "$d2" != "$d1" ]'
touch -d '2026-01-02 00:00:00' "$D/lib/std.rlib"; d3=$(digest)
check "(digest) a changed modification time changes it" '[ "$d3" != "$d2" ]'
ln -sfn ../lib/std.rlib "$D/bin/link"; touch -d '2026-01-01 00:00:00' "$D/bin"; touch -h -d '2026-01-01 00:00:00' "$D/bin/link"; d4=$(digest)
check "(digest) a retargeted symlink changes it" '[ "$d4" != "$d3" ]'
: > "$D/lib/planted"; touch -d '2026-01-01 00:00:00' "$D/lib" "$D/lib/planted"; d5=$(digest)
check "(digest) an added empty file changes it" '[ "$d5" != "$d4" ]'
last_out=$(pl bash "$SUT" digest "$T/digest/absent" 2>&1); rc=$?
check "(digest) a directory that does not exist is an error, not a digest (rc=$rc)" '[ "$rc" != 0 ] && ! [[ "$last_out" =~ ^[0-9a-f]{64}$ ]]'
# Must fail on: a digest over a partial listing reported as the tree's. A
# `find` put first on PATH fails the directory listing after printing it;
# every other listing is the real find's.
mkdir -p "$T/badfind"
cat > "$T/badfind/find" <<'FIND'
#!/bin/sh
case "$*" in *"-type d -printf"*) "$REAL_FIND" "$@"; exit 1 ;; esac
exec "$REAL_FIND" "$@"
FIND
chmod +x "$T/badfind/find"
last_out=$(pl PATH="$T/badfind:$PATH" REAL_FIND="$(command -v find)" bash "$SUT" digest "$D" 2>&1); rc=$?
check "(digest) a listing that fails part-way is an error (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "could not be computed: a listing of it failed. No digest was printed."'
check "(digest) ...and no digest of the partial listing is printed" '! printf "%s\n" "$last_out" | grep -Eq "^[0-9a-f]{64}$"'
check "(digest) the real find still gives the tree's digest" '[ "$(digest)" = "$d5" ]'

# ── An account with no passwd entry ─────────────────────────────────────────
# Must fail on: the script ending with no message at the passwd lookup. The
# account-home seam is NOT set here, so the production lookup runs, against a
# `getent` put first on PATH that finds no entry. It refuses before any path
# is built, so nothing of the real account is read or written.
mkdir -p "$T/nopasswd"
printf '#!/bin/sh\nexit 2\n' > "$T/nopasswd/getent"; chmod +x "$T/nopasswd/getent"
last_out=$(env -u GITHUB_ACTIONS -u GITHUB_ENV -u GITHUB_PATH -u GITHUB_OUTPUT -u PROOF_LEG_TEST_ACCOUNT_HOME \
  PATH="$T/nopasswd:$PATH" PROOF_RUN_ID=77 PROOF_RUN_ATTEMPT=1 bash "$SUT" sweep 2>&1); rc=$?
check "(passwd) an account with no passwd entry is refused with a message that names the host (rc=$rc)" '[ "$rc" = 1 ] && printf "%s\n" "$last_out" | grep -Fq "has no passwd entry with a home directory, so the legs have no place to meet. The HOST is at fault, not this change."'

# ── Rendezvous ──────────────────────────────────────────────────────────────
# Must fail on: two legs that compute different instants, a leg that returns
# before the instant, or a leg with no peer that passes.
R="$T/rv"; mkdir -p "$R"
rendezvous() { # leg run-id [extra env...]
  local leg="$1" id="$2"
  shift 2
  mkdir -p "$R/$id/temp.$leg"
  : > "$R/$id/out.$leg"; : > "$R/$id/env.$leg"
  pl PROOF_LEG="$leg" PROOF_RUN_ID="$id" PROOF_RUN_ATTEMPT=1 RUNNER_TEMP="$R/$id/temp.$leg" RUNNER_NAME="fake-runner-$leg" \
    GITHUB_OUTPUT="$R/$id/out.$leg" GITHUB_ENV="$R/$id/env.$leg" PROOF_LEG_TEST_OFFSET_S="$OFFSET" PROOF_LEG_TEST_WAIT_S=20 "$@" \
    bash "$SUT" rendezvous > "$R/$id/log.$leg" 2>&1
  echo "$?" > "$R/$id/rc.$leg"
  local us=${EPOCHREALTIME//[!0-9]/}; echo "${us%???}" > "$R/$id/returned.$leg"
}
out_of() { sed -n "s/^$2=//p" "$1" | head -n 1; }
rendezvous a 200 & pa=$!
sleep 0.7
rendezvous b 200 & pb=$!
wait "$pa" "$pb"
last_out=$(cat "$R/200/log.a" "$R/200/log.b")
ia=$(out_of "$R/200/out.a" start-instant-ms); ib=$(out_of "$R/200/out.b" start-instant-ms)
check "(rendezvous) both legs succeed (rc $(cat "$R/200/rc.a"), $(cat "$R/200/rc.b"))" '[ "$(cat "$R/200/rc.a")" = 0 ] && [ "$(cat "$R/200/rc.b")" = 0 ]'
check "(rendezvous) both computed the same start instant ($ia, $ib)" '[[ "$ia" =~ ^[0-9]{13}$ ]] && [ "$ia" = "$ib" ]'
check "(rendezvous) ...which is the LATER arrival plus the offset" '[ "$ia" = "$(( $(cat "$BASE/200-1/legs/start-b") + OFFSET * 1000 ))" ] && [ "$(cat "$BASE/200-1/legs/start-b")" -gt "$(cat "$BASE/200-1/legs/start-a")" ]'
check "(rendezvous) neither returned before that instant" '[ "$(cat "$R/200/returned.a")" -ge "$ia" ] && [ "$(cat "$R/200/returned.b")" -ge "$ia" ]'
check "(rendezvous) both name the scratch store inside the run directory" '[ "$(out_of "$R/200/out.a" store-root)" = "$BASE/200-1/store" ] && [ "$(out_of "$R/200/out.b" store-root)" = "$BASE/200-1/store" ]'
check "(rendezvous) HOME, TMPDIR and CARGO_HOME move under the job's own temp directory" '[ "$(sort "$R/200/env.a")" = "$(printf "CARGO_HOME=%s\nHOME=%s\nTMPDIR=%s" "$R/200/temp.a/proof-cargo-home" "$R/200/temp.a/home" "$R/200/temp.a/tmp")" ]'
check "(rendezvous) the runner's name is in no path the leg created" '[ -z "$(find "$BASE/200-1" "$R/200/temp.a" -name "*fake-runner*")" ]'
t0=$(date +%s)
rendezvous a 201 PROOF_LEG_TEST_WAIT_S=1
took=$(( $(date +%s) - t0 ))
last_out=$(cat "$R/201/log.a")
check "(rendezvous) a leg with no peer FAILS, at its bound (rc $(cat "$R/201/rc.a"), ${took}s)" '[ "$(cat "$R/201/rc.a")" != 0 ] && [ "$took" -le 10 ]'
check "(rendezvous) ...and says the run is inconclusive, never a pass" 'printf "%s\n" "$last_out" | grep -Fq "leg b did not arrive within 1s" && printf "%s\n" "$last_out" | grep -Fq "INCONCLUSIVE"'
check "(rendezvous) ...and hands the action step no store root" '[ -z "$(out_of "$R/201/out.a" store-root)" ]'
rendezvous c 202
last_out=$(cat "$R/202/log.c")
check "(rendezvous) a leg that is neither a nor b is refused (rc $(cat "$R/202/rc.c"))" '[ "$(cat "$R/202/rc.c")" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "is not a or b"'

# ── One whole run of two legs, with stand-ins ───────────────────────────────
# Must fail on: evidence the verdict does not accept from a run that did race
# one install and use one entry, or evidence that is not one line of JSON.
#
# The stand-in installer, called as store.sh calls it: <staging> <channel>
# <triple> <profile> <components> <targets>. Its cargo, rustc and rustup are
# shell scripts; FAKE_* variables make one misbehave for a refusal case.
mkdir -p "$T/bin"
cat > "$T/bin/fake-install" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
staging="$1" channel="$2" triple="$3"
root="$staging/toolchains/$channel-$triple"
mkdir -p "$root/bin" "$root/lib/rustlib" "$staging/cargo/bin"
put() { # component file...
  local c="$1" f
  shift
  for f in "$@"; do
    mkdir -p "$root/$(dirname "$f")"
    [ -e "$root/$f" ] || printf 'fixture %s\n' "$f" > "$root/$f"
    echo "file:$f" >> "$root/lib/rustlib/manifest-$c"
  done
  echo "$c" >> "$root/lib/rustlib/components"
}
cat > "$root/bin/cargo" <<'CARGO'
#!/bin/sh
case "$1" in
  -V) echo "cargo 1.95.0 (fixture)" ;;
  test) [ -n "${FAKE_TEST_SILENT:-}" ] || echo "test result: ok. 1 passed; 0 failed; 0 ignored" ;;
  clippy) if [ -n "${FAKE_CLIPPY_FAIL:-}" ]; then echo "error: a lint fired"; exit 101; fi ;;
esac
echo "fixture cargo ran: $* (target ${CARGO_TARGET_DIR:-unset})"
exit 0
CARGO
printf '#!/bin/sh\necho "rustc 1.95.0 (fixture)"\necho "release: 1.95.0"\n' > "$root/bin/rustc"
cp "$root/bin/cargo" "$staging/cargo/bin/cargo"
cat > "$staging/cargo/bin/rustup" <<'RUSTUP'
#!/bin/sh
if [ "$1 $2" = "component add" ]; then
  [ -z "${FAKE_WRITE_OK:-}" ] || exit 0
  echo "info: downloading component $3"
  echo "error: component download failed for $3: error opening file for download"
  exit 1
fi
exit 0
RUSTUP
chmod +x "$root/bin/cargo" "$root/bin/rustc" "$staging/cargo/bin/cargo" "$staging/cargo/bin/rustup"
sleep "${FAKE_SLEEP:-0}"
put "rustc-$triple" bin/rustc
put "cargo-$triple" bin/cargo
put "rust-std-$triple" "lib/rustlib/$triple/lib/libstd.rlib"
put "clippy-preview-$triple" bin/cargo-clippy
put "rustfmt-preview-$triple" bin/cargo-fmt
FAKE
chmod +x "$T/bin/fake-install"

W="$T/e2e"; mkdir -p "$W"
# What the Actions runner does between steps: $GITHUB_ENV becomes environment,
# and each $GITHUB_PATH line is prepended, so the last line written is first.
use_step() { # leg run-id [extra env...]
  local leg="$1" id="$2" newpath="$BASEPATH" line
  shift 2
  while IFS= read -r line; do newpath="$line:$newpath"; done < "$W/path.$leg"
  : > "$W/use-out.$leg"
  (
    set -a
    # shellcheck source=/dev/null
    . "$W/env.$leg"
    set +a
    env -u GITHUB_ACTIONS -u GITHUB_ENV -u GITHUB_PATH PATH="$newpath" \
      PROOF_LEG_TEST_ACCOUNT_HOME="$AH" PROOF_LEG_TEST_OFFSET_S="$OFFSET" PROOF_LEG_TEST_WAIT_S=30 \
      PROOF_LEG="$leg" PROOF_RUN_ID="$id" PROOF_RUN_ATTEMPT=1 RUNNER_TEMP="$W/temp.$leg" RUNNER_NAME="${RUNNER_NAMES[$leg]}" \
      GITHUB_OUTPUT="$W/use-out.$leg" \
      PROOF_ENTRY="$(out_of "$W/store-out.$leg" entry)" PROOF_TOOLCHAIN_BIN="$(out_of "$W/store-out.$leg" toolchain-bin)" \
      PROOF_TOOLCHAIN="$(out_of "$W/store-out.$leg" toolchain)" PROOF_KEY="$(out_of "$W/store-out.$leg" key)" \
      PROOF_ROLE="$(out_of "$W/store-out.$leg" role)" PROOF_STAGING="$(out_of "$W/store-out.$leg" staging)" \
      PROOF_LOCK_REQUESTED_MS="$(out_of "$W/store-out.$leg" lock-requested-ms)" PROOF_LOCK_ACQUIRED_MS="$(out_of "$W/store-out.$leg" lock-acquired-ms)" \
      PROOF_INSTALL_STARTED_MS="$(out_of "$W/store-out.$leg" install-started-ms)" PROOF_INSTALL_ENDED_MS="$(out_of "$W/store-out.$leg" install-ended-ms)" \
      "$@" bash "$SUT" use
  ) > "$W/use-log.$leg" 2>&1
  echo "$?" > "$W/use-rc.$leg"
}
declare -A RUNNER_NAMES=([a]="fake-runner-a" [b]=$'fake "b"\\ \xc3\xa9')
one_leg() { # leg
  local leg="$1"
  mkdir -p "$W/temp.$leg"
  : > "$W/rv-out.$leg"; : > "$W/env.$leg"; : > "$W/path.$leg"; : > "$W/store-out.$leg"
  pl PROOF_LEG="$leg" PROOF_RUN_ID=300 PROOF_RUN_ATTEMPT=1 RUNNER_TEMP="$W/temp.$leg" RUNNER_NAME="${RUNNER_NAMES[$leg]}" \
    GITHUB_OUTPUT="$W/rv-out.$leg" GITHUB_ENV="$W/env.$leg" PROOF_LEG_TEST_OFFSET_S="$OFFSET" PROOF_LEG_TEST_WAIT_S=30 \
    bash "$SUT" rendezvous > "$W/rv-log.$leg" 2>&1 || { echo "rendezvous failed" > "$W/use-log.$leg"; echo 90 > "$W/use-rc.$leg"; return; }
  # The action step: the real helper, with the stand-in installer.
  (
    set -a
    # shellcheck source=/dev/null
    . "$W/env.$leg"
    set +a
    env -u GITHUB_ACTIONS -u RUSTUP_HOME -u RUSTUP_TOOLCHAIN RUNNER_NAME="${RUNNER_NAMES[$leg]}" \
      GITHUB_ENV="$W/env.$leg" GITHUB_PATH="$W/path.$leg" GITHUB_OUTPUT="$W/store-out.$leg" \
      RUST_TOOLCHAIN_STORE_TEST_HOST_TRIPLE="$TRIPLE" RUST_TOOLCHAIN_STORE_TEST_INSTALLER="$T/bin/fake-install" FAKE_SLEEP=2 \
      bash "$STORE" ensure --store-root "$(out_of "$W/rv-out.$leg" store-root)" --channel 1.95.0 --components "clippy, rustfmt"
  ) > "$W/store-log.$leg" 2>&1 || { echo "store.sh ensure failed" > "$W/use-log.$leg"; echo 91 > "$W/use-rc.$leg"; return; }
  use_step "$leg" 300
}
one_leg a & pa=$!
one_leg b & pb=$!
wait "$pa" "$pb"
last_out=$(cat "$W"/rv-log.* "$W"/store-log.* "$W"/use-log.* 2>/dev/null)
ev_a=$(out_of "$W/use-out.a" evidence); ev_b=$(out_of "$W/use-out.b" evidence)
roles=$(printf '%s\n' "$(out_of "$W/store-out.a" role)" "$(out_of "$W/store-out.b" role)" | sort | paste -sd, -)
check "(run) both legs are green (rc $(cat "$W/use-rc.a"), $(cat "$W/use-rc.b"))" '[ "$(cat "$W/use-rc.a")" = 0 ] && [ "$(cat "$W/use-rc.b")" = 0 ]'
check "(run) one leg installed and the other reused ($roles)" '[ "$roles" = "installed,reused" ]'
check "(run) both were handed the one entry, inside the run directory's scratch store" '[ "$(out_of "$W/store-out.a" entry)" = "$BASE/300-1/store/entries/$KEY" ] && [ "$(out_of "$W/store-out.b" entry)" = "$BASE/300-1/store/entries/$KEY" ]'
check "(run) each leg emits its evidence exactly once, as one line" '[ "$(grep -c "^evidence=" "$W/use-out.a")" = 1 ] && [ "$(grep -c "^evidence=" "$W/use-out.b")" = 1 ] && [ "$(wc -l < "$W/use-out.a")" = 1 ]'
py_field() { printf '%s' "$1" | python3 -I -B -c 'import json,sys; d=json.load(sys.stdin); v=d
for k in sys.argv[1].split("."): v=v[k]
print(v)' "$2" 2>&1; }
check "(run) the evidence is JSON, and a runner name with a quote, a backslash and a non-ASCII letter survives as text" '[ "$(py_field "$ev_b" runner_name)" = "fake \"b\"\\ ??" ] && [ "$(py_field "$ev_a" runner_name)" = fake-runner-a ]'
check "(run) the evidence carries the store step's instants as numbers" '[[ "$(py_field "$ev_a" lock_requested_ms)" =~ ^[0-9]{13}$ ]] && [[ "$(py_field "$ev_b" lock_acquired_ms)" =~ ^[0-9]{13}$ ]]'
check "(run) the evidence carries one digest before and after, the same in both legs" '[[ "$(py_field "$ev_a" digest_before)" =~ ^[0-9a-f]{64}$ ]] && [ "$(py_field "$ev_a" digest_before)" = "$(py_field "$ev_b" digest_after)" ]'
check "(run) cargo resolved to the entry's real binary" '[ "$(py_field "$ev_a" cargo_path)" = "$BASE/300-1/store/entries/$KEY/toolchains/1.95.0-$TRIPLE/bin/cargo" ]'
check "(run) all eight cargo commands ran, each in a target directory of the job's own" '[ "$(grep -c "^proof-leg: [a-z]*_[a-z]*: exit 0$" "$W/use-log.a")" = 8 ] && grep -Fq "(target $W/temp.a/proof-work/target-path)" "$W/use-log.a" && grep -Fq "(target $W/temp.a/proof-work/target-proxy)" "$W/use-log.a"'
check "(run) the leg logs the RUSTUP_HOME it was handed and the staging directory" 'grep -Fq "RUSTUP_HOME handed to this leg: $BASE/300-1/store/entries/$KEY" "$W/use-log.a" && grep -hq "private staging directory this leg installed into: $BASE/300-1/store/entries/.staging-" "$W/use-log.a" "$W/use-log.b"'
check "(run) nothing was written under the stand-in account home outside the proof directory" '[ "$(find "$AH" -mindepth 1 -maxdepth 2 | sort | paste -sd" " -)" = "$AH/.cache $AH/.cache/qontinui-toolchain-proof" ]'
verdict() { # evidence-a evidence-b [run]
  env -u PROOF_EVIDENCE_A -u PROOF_EVIDENCE_B PROOF_EVIDENCE_A="$1" PROOF_EVIDENCE_B="$2" \
    PROOF_RESULT_A=success PROOF_RESULT_B=success PROOF_RUN="${3:-300-1}" python3 -I -B "$VERDICT" 2>&1
}
last_out=$(verdict "$ev_a" "$ev_b"); rc=$?
check "(run) proof-verdict.py accepts the two evidence documents (rc=$rc)" '[ "$rc" = 0 ] && printf "%s\n" "$last_out" | grep -q "^::notice title=proof-verdict::conclusion=proved "'
check "(run) ...with every one of its rows passing" '[ "$(printf "%s\n" "$last_out" | grep -c "^PASS | ")" = 19 ] && [ "$(printf "%s\n" "$last_out" | grep -c "^FAIL | ")" = 0 ]'
last_out=$(verdict "$ev_a" "$ev_b" 300-2); rc=$?
check "(run) ...and refuses the same documents as another attempt's (rc=$rc)" '[ "$rc" = 1 ] && printf "%s\n" "$last_out" | grep -Fq "FAIL | the evidence is from this run"'

# The leg's own refusals. Leg b's arrival file from the run above is still
# there, so leg a alone meets it and goes straight to the common instant.
use_step a 300 FAKE_WRITE_OK=1
last_out=$(cat "$W/use-log.a"); ev=$(out_of "$W/use-out.a" evidence)
check "(refuse) a write the entry accepts fails the leg (rc $(cat "$W/use-rc.a"))" '[ "$(cat "$W/use-rc.a")" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "the entry accepted a write"'
check "(refuse) ...and the evidence still says so, for the verdict's table" '[ "$(py_field "$ev" write_rc)" = 0 ]'
last_out=$(verdict "$ev" "$ev_b"); rc=$?
check "(refuse) ...which the verdict refuses at its own row (rc=$rc)" '[ "$rc" = 1 ] && printf "%s\n" "$last_out" | grep -Fq "FAIL | the write attempt failed in both legs"'
use_step a 300 FAKE_CLIPPY_FAIL=1
last_out=$(cat "$W/use-log.a"); ev=$(out_of "$W/use-out.a" evidence)
check "(refuse) a cargo command that fails fails the leg (rc $(cat "$W/use-rc.a"))" '[ "$(cat "$W/use-rc.a")" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "2 of the fixture" && [ "$(py_field "$ev" commands.path_clippy)" = 101 ] && [ "$(py_field "$ev" commands.proxy_clippy)" = 101 ]'
use_step a 300 FAKE_TEST_SILENT=1
last_out=$(cat "$W/use-log.a"); ev=$(out_of "$W/use-out.a" evidence)
check "(refuse) a cargo test that exits 0 without running the test fails the leg (rc $(cat "$W/use-rc.a"))" '[ "$(cat "$W/use-rc.a")" != 0 ] && [ "$(py_field "$ev" commands.path_test)" = 97 ] && printf "%s\n" "$last_out" | grep -Fq "did not run"'
mkdir -p "$T/elsewhere/entries/$KEY"
use_step a 300 PROOF_ENTRY="$T/elsewhere/entries/$KEY"
last_out=$(cat "$W/use-log.a")
check "(refuse) an entry outside the run's scratch store is refused before anything runs (rc $(cat "$W/use-rc.a"))" '[ "$(cat "$W/use-rc.a")" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "is not under this run" && [ ! -s "$W/use-out.a" ]'
rm -f "$BASE/300-1/legs/use-b"
use_step a 300 PROOF_LEG_TEST_WAIT_S=1
last_out=$(cat "$W/use-log.a")
check "(refuse) a leg whose peer never reaches the use stage fails, with no evidence (rc $(cat "$W/use-rc.a"))" '[ "$(cat "$W/use-rc.a")" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "use: leg b did not arrive within 1s" && [ ! -s "$W/use-out.a" ]'
last_out=$(pl PROOF_RUN_ID=300 PROOF_RUN_ATTEMPT=1 bash "$SUT" cleanup 2>&1); rc=$?
check "(run) cleanup removes the run directory, sealed entry and all (rc=$rc)" '[ "$rc" = 0 ] && [ ! -e "$BASE/300-1" ]'
last_out=$(pl bash "$SUT" nonsense 2>&1); rc=$?
check "(refuse) an unknown subcommand is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "usage: proof-leg.sh"'

# ── The control legs ────────────────────────────────────────────────────────
# Must fail on: the old recipe not run as written (rustup default, then one
# rustup component add per component, against ONE home in the run directory),
# a fault it left not reported as reproduced, or a clean attempt, an unjudged
# one or a rustup error without the incident's signature reported as one.
#
# The shared home already holds a stand-in rustup, so no installer is fetched,
# and a complete stand-in toolchain, so what the recipe leaves is what the
# store's own check judges. FAKE_CONTROL=break makes `component add` fail and
# remove bin/cargo, which is the state the incident left; the other values
# give one part of that signature each, or none of it (network).
C="$T/control"; mkdir -p "$C/ws" "$C/bin"
printf '%s\n' '[toolchain]' 'channel = "1.95.0"' 'components = ["clippy", "rustfmt"]' > "$C/ws/rust-toolchain.toml"
cat > "$C/bin/rustup" <<'RUSTUP'
#!/bin/sh
echo "$*" >> "$RUSTUP_HOME/calls"
if [ "${FAKE_CONTROL:-}" = network-all ]; then
  echo "error: could not download file from 'https://static.rust-lang.org/x' to 'y': error sending request"
  exit 1
fi
[ "$1" = component ] || exit 0
case "${FAKE_CONTROL:-}" in
  break)
    rm -f "$RUSTUP_HOME"/toolchains/*/bin/cargo
    echo "info: rolling back changes"
    echo "error: could not rename 'component' file from 'a' to 'b'"
    exit 1
    ;;
  rename-only)
    echo "error: could not rename 'component' file from 'a' to 'b'"
    exit 1
    ;;
  network)
    echo "error: could not download file from 'https://static.rust-lang.org/x' to 'y': error sending request"
    exit 1
    ;;
  silent-damage)
    rm -f "$RUSTUP_HOME"/toolchains/*/bin/cargo-clippy
    ;;
  cargo-gone)
    rm -f "$RUSTUP_HOME"/toolchains/*/bin/cargo
    ;;
esac
exit 0
RUSTUP
chmod +x "$C/bin/rustup"
control_legs() { # run-id [extra env...]: both control legs of one run, in the background
  local id="$1" leg
  shift
  mkdir -p "$C/$id/temp.a" "$C/$id/temp.b"
  for leg in a b; do
    (
      pl PROOF_LEG="$leg" PROOF_RUN_ID="$id" PROOF_RUN_ATTEMPT=1 RUNNER_TEMP="$C/$id/temp.$leg" RUNNER_NAME="fake-runner-$leg" \
        GITHUB_WORKSPACE="$C/ws" RUST_TOOLCHAIN_STORE_TEST_HOST_TRIPLE="$TRIPLE" PROOF_LEG_TEST_OFFSET_S="$OFFSET" PROOF_LEG_TEST_WAIT_S=30 "$@" \
        bash "$SUT" control > "$C/$id/log.$leg" 2>&1
      echo "$?" > "$C/$id/rc.$leg"
    ) &
  done
}
control_run() { # run-id rustc-body [extra env...]: with a home that holds the stand-in rustup and a complete toolchain
  local id="$1" body="$2" home="$BASE/$1-1/control/rustup"
  shift 2
  mkdir -p "$home"
  "$T/bin/fake-install" "$home" 1.95.0 "$TRIPLE"
  cp "$C/bin/rustup" "$home/cargo/bin/rustup"
  if [ -n "$body" ]; then printf '#!/bin/sh\n%s\n' "$body" > "$home/toolchains/1.95.0-$TRIPLE/bin/rustc"; fi
  control_legs "$id" "$@"
}
control_empty() { # run-id [extra env...]: with a home that holds the stand-in rustup and NO toolchain, as the real control's does
  local id="$1" home="$BASE/$1-1/control/rustup"
  shift
  mkdir -p "$home/cargo/bin"
  cp "$C/bin/rustup" "$home/cargo/bin/rustup"
  control_legs "$id" "$@"
}
control_notice() { sed -n 's/^::notice title=proof-control:://p' "$C/$1/log.$2"; }
# The runs do not share a directory, so they run at once.
control_run 400 ""
control_run 401 "" FAKE_CONTROL=break
control_run 402 "exit 124"
control_run 403 "" FAKE_CONTROL=network
control_run 404 "" FAKE_CONTROL=rename-only
control_run 405 "" FAKE_CONTROL=silent-damage
wait
last_out=$(cat "$C/400/log.a" "$C/400/log.b")
check "(control) both control legs finish green (rc $(cat "$C/400/rc.a"), $(cat "$C/400/rc.b"))" '[ "$(cat "$C/400/rc.a")" = 0 ] && [ "$(cat "$C/400/rc.b")" = 0 ]'
check "(control) each leg ran the old recipe as written: default, then one component add per component" '[ "$(sort "$BASE/400-1/control/rustup/calls" | uniq -c | sed "s/^ *//")" = "$(printf "2 component add clippy\n2 component add rustfmt\n2 default 1.95.0")" ]'
check "(control) ...against the one home in the run directory" 'grep -Fq "RUSTUP_HOME=$BASE/400-1/control/rustup CARGO_HOME=$BASE/400-1/control/rustup/cargo" "$C/400/log.a" && grep -Fq "RUSTUP_HOME=$BASE/400-1/control/rustup CARGO_HOME=$BASE/400-1/control/rustup/cargo" "$C/400/log.b"'
check "(control) ...and fetched no installer, because the home already held rustup" '[ ! -e "$C/400/temp.a/proof-control" ] && [ ! -e "$C/400/temp.b/proof-control" ]'
check "(control) a clean attempt is reported as not reproduced, never as safe" '[ "$(control_notice 400 a)" = "leg=a runner=fake-runner-a errored=no cargo_bin=present integrity=verified fault_reproduced=not reproduced in this attempt first_error=none" ]'
check "(control) ...once, by each leg" '[ "$(control_notice 400 b)" = "leg=b runner=fake-runner-b errored=no cargo_bin=present integrity=verified fault_reproduced=not reproduced in this attempt first_error=none" ] && [ "$(grep -c "^::notice " "$C/400/log.a")" = 1 ]'
last_out=$(cat "$C/401/log.a")
check "(control) a recipe that errors and removes bin/cargo is reported as the fault reproduced (rc $(cat "$C/401/rc.a"))" '[ "$(cat "$C/401/rc.a")" = 0 ] && [ "$(control_notice 401 a)" = "leg=a runner=fake-runner-a errored=yes cargo_bin=absent integrity=refused fault_reproduced=yes first_error=rustup component add clippy exited 1: error: could not rename '"'"'component'"'"' file from '"'"'a'"'"' to '"'"'b'"'"'" ]'
check "(control) ...and the store's own check names the missing file" 'grep -Fq "file:bin/cargo is listed in its manifest and absent from the toolchain" "$C/401/log.a"'
last_out=$(cat "$C/402/log.a")
check "(control) a home the store's check could not judge is integrity=unknown and not a reproduced fault" '[ "$(control_notice 402 a)" = "leg=a runner=fake-runner-a errored=no cargo_bin=present integrity=unknown fault_reproduced=not reproduced in this attempt first_error=none" ]'
# Must fail on: a rustup error with none of the incident's signature (the
# network was down) annotated as the incident reproduced.
last_out=$(cat "$C/403/log.a")
check "(control) a bare rustup error that left the home sound is errored=yes and fault_reproduced=no" '[ "$(control_notice 403 a)" = "leg=a runner=fake-runner-a errored=yes cargo_bin=present integrity=verified fault_reproduced=no first_error=rustup component add clippy exited 1: error: could not download file from '"'"'https://static.rust-lang.org/x'"'"' to '"'"'y'"'"': error sending request" ]'
last_out=$(cat "$C/404/log.a")
check "(control) rustup's rename error alone, with the home sound, is the fault reproduced" '[ "$(control_notice 404 a | sed "s/ first_error=.*//")" = "leg=a runner=fake-runner-a errored=yes cargo_bin=present integrity=verified fault_reproduced=yes" ]'
last_out=$(cat "$C/405/log.a")
check "(control) a home the store's check refuses, with no rustup error and bin/cargo present, is the fault reproduced" '[ "$(control_notice 405 a)" = "leg=a runner=fake-runner-a errored=no cargo_bin=present integrity=refused fault_reproduced=yes first_error=none" ]'

# Must fail on: a bootstrap that fails ending the leg with no error line. The
# home holds no rustup here, so the leg installs one first.
# (a) The installer cannot be fetched: store.sh's own seam hands it a file
#     whose digest differs, which fetch-init refuses.
printf '#!/bin/sh\nexit 0\n' > "$C/not-the-installer"
control_legs 406 RUST_TOOLCHAIN_STORE_TEST_INIT_FILE="$C/not-the-installer"
# (b) The installer runs and fails. fetch-init never hands over a file that is
#     not the pinned one, so the stand-in is put in its place by a `bash` first
#     on PATH that answers that one call and passes every other one through.
mkdir -p "$C/fakebash"
cat > "$C/fakebash/bash" <<'BASH'
#!/bin/sh
case "$*" in
  *"/store.sh fetch-init --dest "*)
    for dest in "$@"; do :; done
    printf '#!/bin/sh\necho "info: downloading installer"\necho "error: the stand-in rustup-init failed"\nexit 1\n' > "$dest"
    chmod +x "$dest"
    exit 0
    ;;
  *"/store.sh verify "*)
    if [ "${FAKE_VERIFY:-}" = unknown ]; then
      echo "stand-in: could not verify the home"
      exit 3
    fi
    ;;
esac
exec "$REAL_BASH" "$@"
BASH
chmod +x "$C/fakebash/bash"
control_legs 407 PATH="$C/fakebash:$PATH" REAL_BASH="$(command -v bash)"
# Must fail on: an ordinary rustup failure in a home that never got the
# toolchain annotated as the incident. Such a home has no bin/cargo and is
# refused by the store's check, and neither is the fault there.
control_empty 408 FAKE_CONTROL=network-all
# Must fail on: bin/cargo gone from a toolchain the home lists not counted as
# the fault. The store's check always refuses such a home, so its answer is
# replaced by "could not judge" here (the same `bash` stand-in), which leaves
# the bin/cargo clause as the only one that can decide.
control_run 409 "" FAKE_CONTROL=cargo-gone FAKE_VERIFY=unknown PATH="$C/fakebash:$PATH" REAL_BASH="$(command -v bash)"
wait
last_out=$(cat "$C/406/log.a")
check "(control) an installer that cannot be fetched fails the leg with an error line of its own (rc $(cat "$C/406/rc.a"))" '[ "$(cat "$C/406/rc.a")" = 1 ] && grep -q "^::error title=toolchain-store-proof::control: the pinned rustup-init could not be fetched (store.sh fetch-init exited 1)" "$C/406/log.a"'
check "(control) ...and nothing is installed or run" '[ ! -e "$BASE/406-1/control/rustup" ] && ! grep -q "^::notice " "$C/406/log.a"'
last_out=$(cat "$C/407/log.a")
check "(control) an installer that fails fails the leg with an error line of its own (rc $(cat "$C/407/rc.a"))" '[ "$(cat "$C/407/rc.a")" = 1 ] && grep -q "^::error title=toolchain-store-proof::control: rustup-init failed (exit 1) installing rustup into the shared scratch home $BASE/407-1/control/rustup" "$C/407/log.a"'
check "(control) ...after the installer's own output, and the old recipe is not run" 'grep -Fq "error: the stand-in rustup-init failed" "$C/407/log.a" && ! grep -q "^::notice " "$C/407/log.a" && [ ! -e "$BASE/407-1/control/rustup/calls" ]'
last_out=$(cat "$C/408/log.a")
check "(control) a download error in a home with no toolchain is errored=yes and fault_reproduced=no, though bin/cargo is absent and the home refused" '[ "$(control_notice 408 a)" = "leg=a runner=fake-runner-a errored=yes cargo_bin=absent integrity=refused fault_reproduced=no first_error=rustup default 1.95.0 exited 1: error: could not download file from '"'"'https://static.rust-lang.org/x'"'"' to '"'"'y'"'"': error sending request" ]'
last_out=$(cat "$C/409/log.a")
check "(control) bin/cargo gone from a toolchain the home lists is the fault, by that clause alone" '[ "$(control_notice 409 a)" = "leg=a runner=fake-runner-a errored=no cargo_bin=absent integrity=unknown fault_reproduced=yes first_error=none" ]'
for id in 400 401 402 403 404 405 406 407 408 409; do pl PROOF_RUN_ID="$id" PROOF_RUN_ATTEMPT=1 bash "$SUT" cleanup > /dev/null 2>&1; done
check "(control) cleanup removes each control run's directory" '[ -z "$(find "$BASE" -mindepth 1 -maxdepth 1 -name "40[0-9]-1")" ]'
last_out=""

echo
echo "$cases cases, $fails failed"
if [ "$cases" -ne "$EXPECTED_CASES" ]; then
  echo "FAIL - $cases cases ran and this file defines $EXPECTED_CASES: a case stopped running, or EXPECTED_CASES was not updated with a new one"
  exit 1
fi
# An explicit exit: falling off the end would let the EXIT trap's last command
# decide the status, and a red run would exit 0.
if [ "$fails" -eq 0 ]; then exit 0; fi
exit 1
