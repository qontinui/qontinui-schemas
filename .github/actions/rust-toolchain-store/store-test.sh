#!/usr/bin/env bash
# Tests for store.sh, over fixture trees in a temp dir. Hermetic: no network,
# no rustup, no cargo. A stand-in installer builds a tree with the shape of a
# real toolchain's records (lib/rustlib/components and manifest-<component>)
# and is passed through a seam that action.yml never sets.
#
# Nothing outside the temp dir is read or written. In particular this file
# runs INSIDE a CI job, so every call of the helper has GITHUB_ENV,
# GITHUB_PATH, GITHUB_OUTPUT and GITHUB_ACTIONS removed, and no helper output
# is echoed raw: a `::notice` line from a fixture must never become an
# annotation on the job that runs these tests.
#
# Linux only, like the helper: it needs flock (util-linux). Where flock is
# missing it SKIPS LOUDLY, and under CI (CI=true) a skip is a failure, so a CI
# run can never pass on a test that did not run.
#
# Run: bash .github/actions/rust-toolchain-store/store-test.sh
# Mutation runs: RUST_TOOLCHAIN_STORE_SUT=<a mutated copy of store.sh> bash <this file>
#
# check() evals its single-quoted condition later, so the variables and the
# functions it names are read there, and cleanup runs from a trap: SC2016,
# SC2034 and SC2329 do not apply.
# shellcheck disable=SC2016,SC2034,SC2329
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="${RUST_TOOLCHAIN_STORE_SUT:-$here/store.sh}"

# The number of cases this file defines. A case that silently stops running
# (an early `continue`, a deleted block) makes the count differ and the run red.
EXPECTED_CASES=186

if ! command -v flock >/dev/null 2>&1; then
  echo "SKIPPED: flock is not on PATH here ($(uname -s)). store.sh is Linux-only;"
  echo "SKIPPED: NONE of its tests ran. The ubuntu CI job is the real run."
  if [ -n "${CI:-}" ]; then echo "FAIL - flock missing under CI: refusing to pass a test that did not run"; exit 1; fi
  exit 0
fi

fails=0
cases=0
last_out=""
# Helper output is printed only on a failure, and never as a workflow command.
show() { printf '%s\n' "$1" | sed -e 's/::/: :/g' -e 's/^/      | /' | head -n 40; }
pass() { cases=$((cases + 1)); printf 'ok   - %s\n' "$1"; }
fail() { cases=$((cases + 1)); printf 'FAIL - %s\n' "$1"; fails=$((fails + 1)); if [ -n "$last_out" ]; then show "$last_out"; fi; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

T="$(mktemp -d)"
holders=()
cleanup() {
  local p
  for p in "${holders[@]}"; do kill "$p" 2>/dev/null; done
  chmod -R u+w "$T" 2>/dev/null
  rm -rf "$T"
}
trap cleanup EXIT

TRIPLE=x86_64-unknown-linux-gnu
# Literal keys: <channel>-<triple>-<first 16 hex of sha256 over the request>.
# Computed once, outside the helper (python hashlib), and pinned here.
K95=1.95.0-x86_64-unknown-linux-gnu-8c4a5fa334303488          # no components
K95_CF=1.95.0-x86_64-unknown-linux-gnu-0c6afc67cf3d8c33       # clippy, rustfmt
K95_CF_WIN=1.95.0-x86_64-unknown-linux-gnu-adcda57a2480deb3   # + x86_64-pc-windows-msvc
K95_WASM=1.95.0-x86_64-unknown-linux-gnu-be2033f100da4b21     # target wasm32-unknown-unknown
K90=1.90.0-x86_64-unknown-linux-gnu-b3f6b6f04fe42ba6
K91=1.91.0-x86_64-unknown-linux-gnu-287acd6b613939b6
K92=1.92.0-x86_64-unknown-linux-gnu-d42ee3896f88fdee
K93=1.93.0-x86_64-unknown-linux-gnu-9dffe2719853e3d2

# ── the stand-in installer ──────────────────────────────────────────────────
# Called as the helper calls it: <staging> <channel> <triple> <profile>
# <components> <targets>. It writes a rustup home whose records have the shape
# read from a real 1.95.0 install: one name per line in lib/rustlib/components
# and `file:<path relative to the toolchain root>` lines in each manifest.
mkdir -p "$T/bin"
cat > "$T/bin/fake-install" <<'FAKE'
#!/usr/bin/env bash
set -euo pipefail
staging="$1" channel="$2" triple="$3" components="$5" targets="$6"
[ -z "${FAKE_COUNT_FILE:-}" ] || echo "install $channel pid $$" >> "$FAKE_COUNT_FILE"
# A line the test supplies, printed on both streams.
[ -z "${FAKE_SAY:-}" ] || { printf '%s\n' "$FAKE_SAY"; printf '%s\n' "$FAKE_SAY" >&2; }
root="$staging/toolchains/$channel-$triple"
mkdir -p "$root/bin" "$root/lib/rustlib/$triple/lib" "$staging/cargo/bin"
put() { # component file...
  local c="$1" f
  shift
  for f in "$@"; do
    mkdir -p "$root/$(dirname "$f")"
    printf 'fixture %s\n' "$f" > "$root/$f"
    echo "file:$f" >> "$root/lib/rustlib/manifest-$c"
  done
  echo "$c" >> "$root/lib/rustlib/.components-being-written"
}
put "rustc-$triple" bin/rustc lib/librustc_driver.so
printf '#!/bin/sh\necho "rustc %s (fixture)"\necho "release: %s"\n' "$channel" "$channel" > "$root/bin/rustc"
# A rustc whose whole body the test supplies: one that answers from the
# staging directory and not from the published name, or never answers.
[ -z "${FAKE_RUSTC_BODY:-}" ] || printf '#!/bin/sh\n%s\n' "$FAKE_RUSTC_BODY" > "$root/bin/rustc"
if [ "${FAKE_MODE:-}" = kill-parent ]; then
  # A job killed inside an install: the helper dies with the tree half written,
  # and this writer lives on for a moment, still holding the inherited lock.
  # Its output is closed first, so a caller reading the helper's output does
  # not wait for this process; the lock fd stays open.
  exec >/dev/null 2>&1
  kill -KILL "$PPID"
  sleep "${FAKE_LINGER:-2}"
  exit 1
fi
sleep "${FAKE_SLEEP:-0}"
put "cargo-$triple" bin/cargo
printf '#!/bin/sh\necho "cargo %s (fixture)"\n' "$channel" > "$root/bin/cargo"
put "rust-std-$triple" "lib/rustlib/$triple/lib/libstd.rlib"
IFS=',' read -ra want <<<"$components" || true
for c in "${want[@]}"; do
  case "$c" in
    clippy) put "clippy-preview-$triple" bin/cargo-clippy bin/clippy-driver ;;
    rustfmt) put "rustfmt-preview-$triple" bin/cargo-fmt bin/rustfmt ;;
    '') ;;
    *) put "$c-$triple" "lib/$c.marker" ;;
  esac
done
IFS=',' read -ra want <<<"$targets" || true
for t in "${want[@]}"; do
  [ -n "$t" ] || continue
  [ -z "${FAKE_SKIP_TARGET_STD:-}" ] || continue
  put "rust-std-$t" "lib/rustlib/$t/lib/libstd.rlib"
done
mv "$root/lib/rustlib/.components-being-written" "$root/lib/rustlib/components"
chmod +x "$root/bin/rustc" "$root/bin/cargo"
printf '#!/bin/sh\necho "rustup (fixture)"\n' > "$staging/cargo/bin/rustup"
chmod +x "$staging/cargo/bin/rustup"
FAKE
chmod +x "$T/bin/fake-install"

# Runs the helper as a job outside Actions would: no GitHub files, no runner
# name, no toolchain variables, and a fixed host triple so the literal keys
# above hold on any architecture. Extra VAR=value words come first.
sut() {
  env -u GITHUB_ACTIONS -u GITHUB_ENV -u GITHUB_PATH -u GITHUB_OUTPUT -u RUNNER_NAME \
    -u RUSTUP_HOME -u RUSTUP_TOOLCHAIN -u CARGO_HOME -u GITHUB_RUN_ID -u GITHUB_JOB \
    RUST_TOOLCHAIN_STORE_TEST_HOST_TRIPLE="$TRIPLE" \
    RUST_TOOLCHAIN_STORE_TEST_INSTALLER="$T/bin/fake-install" \
    "$@"
}
ensure() { # store-root [helper args...]; extra env via the caller's `env`-style prefix in E
  local root="$1"
  shift
  sut "${E[@]}" bash "$SUT" ensure --store-root "$root" "$@" 2>&1
}
E=()
field() { printf '%s\n' "$1" | sed -n 's/^toolchain-store: //p' | tr ' ' '\n' | sed -n "s/^$2=//p"; }
tree_digest() { ( cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -d' ' -f1 ); }
hold() { # lockfile: hold it exclusively from another process, as an installer would
  ( exec 8>>"$1"; flock -x 8; exec sleep 600 ) </dev/null >/dev/null 2>&1 &
  holders+=("$!")
  for _ in $(seq 1 50); do
    if ! flock -n -x "$1" true 2>/dev/null; then return 0; fi
    sleep 0.1
  done
  echo "could not establish a holder on $1" >&2
  return 1
}

check "helper parses (bash -n)" 'bash -n "$SUT"'

# ── Integrity ───────────────────────────────────────────────────────────────
# Must fail on: a tree whose components file lists cargo while bin/cargo is
# absent, which is the state the 2026-12-12 incident left behind.
H="$T/integrity/home"; mkdir -p "$H"
"$T/bin/fake-install" "$H" 1.95.0 "$TRIPLE" minimal clippy,rustfmt ""
last_out=$(sut bash "$SUT" verify --rustup-home "$H" --channel 1.95.0 --components "clippy, rustfmt" 2>&1); rc=$?
check "(integrity) the complete tree passes (rc=$rc)" '[ "$rc" = 0 ]'
check "(integrity) ...and reports the 8 files its manifests list" 'printf "%s\n" "$last_out" | grep -Fq "(8 files; rustc 1.95.0; cargo 1.95.0)"'
check "(integrity) the fixture lists cargo in lib/rustlib/components" 'grep -Fqx "cargo-x86_64-unknown-linux-gnu" "$H/toolchains/1.95.0-$TRIPLE/lib/rustlib/components"'
rm "$H/toolchains/1.95.0-$TRIPLE/bin/cargo"
last_out=$(sut bash "$SUT" verify --rustup-home "$H" --channel 1.95.0 --components "clippy, rustfmt" 2>&1); rc=$?
check "(integrity) the incident state is refused (rc=$rc)" '[ "$rc" != 0 ]'
check "(integrity) ...at file:bin/cargo, by the manifest check" 'printf "%s\n" "$last_out" | grep -Fq "cargo-x86_64-unknown-linux-gnu: file:bin/cargo is listed in its manifest and absent from the toolchain"'
last_out=$(sut bash "$SUT" verify --rustup-home "$H" --channel 1.95.0 --components "clippy, rustfmt, rust-src" 2>&1); rc=$?
check "(integrity) a requested component that is not listed is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "component '"'"'rust-src'"'"' is not listed"'

# ── Concurrency ─────────────────────────────────────────────────────────────
# Must fail on: more than one install for one absent key (the flock line gone).
R="$T/concurrency/store"; mkdir -p "$T/concurrency"
pids=()
for i in 1 2 3 4 5 6 7 8; do
  ( E=(FAKE_COUNT_FILE="$T/concurrency/count" FAKE_SLEEP=1); ensure "$R" --channel 1.95.0 > "$T/concurrency/out.$i"; echo "$?" > "$T/concurrency/rc.$i" ) &
  pids+=("$!")
done
for p in "${pids[@]}"; do wait "$p"; done
last_out=$(cat "$T"/concurrency/out.*)
installs=$(wc -l < "$T/concurrency/count" 2>/dev/null || echo 0)
ok_rcs=$(cat "$T"/concurrency/rc.* | grep -cx 0)
entries=$(sed -n 's/^toolchain-store: .* entry=\([^ ]*\) .*/\1/p' "$T"/concurrency/out.* | sort -u)
n_installed=$(grep -h '^toolchain-store: ' "$T"/concurrency/out.* | grep -c ' role=installed ')
n_reused=$(grep -h '^toolchain-store: ' "$T"/concurrency/out.* | grep -c ' role=reused ')
check "(concurrency) eight concurrent calls ran the installer exactly once (ran $installs)" '[ "$installs" = 1 ]'
check "(concurrency) all eight calls succeeded ($ok_rcs of 8)" '[ "$ok_rcs" = 8 ]'
check "(concurrency) they returned one entry, the key's" '[ "$entries" = "$R/entries/$K95" ]'
check "(concurrency) one call installed and seven reused ($n_installed installed, $n_reused reused)" '[ "$n_installed" = 1 ] && [ "$n_reused" = 7 ]'
check "(concurrency) nothing but the entry is left in entries/" '[ "$(ls -A "$R/entries")" = "$K95" ]'
last_out=""

# ── Atomic publish ──────────────────────────────────────────────────────────
# Must fail on: an entry that exists before its install finished, or a killed
# install's leftovers surviving the next call.
R="$T/atomic/store"; mkdir -p "$T/atomic"
E=(FAKE_MODE=kill-parent FAKE_LINGER=3)
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
E=()
check "(atomic) the helper died inside the install (rc=$rc, 137 = SIGKILL)" '[ "$rc" = 137 ]'
check "(atomic) a killed install leaves no entries/<key>" '[ ! -e "$R/entries/$K95" ]'
left=$(find "$R/entries" -maxdepth 1 -name ".staging-$K95-*" | wc -l)
check "(atomic) ...only its private staging directory ($left found)" '[ "$left" = 1 ]'
if flock -n -x "$R/locks/$K95.lock" true 2>/dev/null; then held=no; else held=yes; fi
check "(atomic) the lock is still held while a writer of the killed install lives" '[ "$held" = yes ]'
E=(FAKE_COUNT_FILE="$T/atomic/count")
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
E=()
check "(atomic) the next call installs cleanly (rc=$rc, role $(field "$last_out" role))" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = installed ]'
check "(atomic) ...after waiting for the lock ($(field "$last_out" lock_wait_ms) ms)" '[ "$(field "$last_out" lock_wait_ms)" -ge 500 ]'
check "(atomic) ...and removes the leftover: entries/ holds the entry alone" '[ "$(ls -A "$R/entries")" = "$K95" ]'
check "(atomic) the published entry is complete" '[ -f "$R/entries/$K95/toolchains/1.95.0-$TRIPLE/bin/cargo" ]'

# ── Self-heal ───────────────────────────────────────────────────────────────
# Must fail on: a damaged entry that is used, edited in place, or not replaced.
R="$T/heal/store"; mkdir -p "$T/heal"
E=(FAKE_COUNT_FILE="$T/heal/count")
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(heal) first call installs (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = installed ]'
bin="$R/entries/$K95/toolchains/1.95.0-$TRIPLE/bin"
chmod u+w "$bin"; rm -f "$bin/cargo"; chmod a-w "$bin"
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
E=()
check "(heal) a call that finds a file removed succeeds (rc=$rc)" '[ "$rc" = 0 ]'
check "(heal) ...by installing again (role $(field "$last_out" role), $(wc -l < "$T/heal/count") installs)" '[ "$(field "$last_out" role)" = installed ] && [ "$(wc -l < "$T/heal/count")" = 2 ]'
broken=$(find "$R/entries" -maxdepth 1 -name ".broken-$K95-*")
check "(heal) the damaged entry was moved aside (found: ${broken##*/})" '[ -n "$broken" ] && [ "$(printf "%s\n" "$broken" | wc -l)" = 1 ]'
check "(heal) ...not edited: it still lacks bin/cargo" '[ -d "$broken/toolchains/1.95.0-$TRIPLE/bin" ] && [ ! -e "$broken/toolchains/1.95.0-$TRIPLE/bin/cargo" ]'
check "(heal) the replacement entry has bin/cargo" '[ -f "$bin/cargo" ]'
check "(heal) the log says why it was moved aside" 'printf "%s\n" "$last_out" | grep -Fq "entry failed verification (cargo-x86_64-unknown-linux-gnu: file:bin/cargo is listed in its manifest and absent from the toolchain): moved aside to"'

# ── Immutability ────────────────────────────────────────────────────────────
# Must fail on: a published entry that accepts a write.
R="$T/sealed/store"; mkdir -p "$T/sealed"
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
ent="$R/entries/$K95"
before=$(tree_digest "$ent")
check "(sealed) the entry is published (rc=$rc)" '[ "$rc" = 0 ] && [ -d "$ent" ]'
check "(sealed) this test does not run as root, where permission bits bind nothing (uid $(id -u))" '[ "$(id -u)" != 0 ]'
w1=ok; ( echo planted > "$ent/toolchains/1.95.0-$TRIPLE/bin/planted" ) 2>/dev/null || w1=refused
w2=ok; ( echo changed >> "$ent/toolchains/1.95.0-$TRIPLE/bin/cargo" ) 2>/dev/null || w2=refused
w3=ok; rm -f "$ent/toolchains/1.95.0-$TRIPLE/bin/cargo" 2>/dev/null || w3=refused
w4=ok; ( echo x > "$ent/settings.toml" ) 2>/dev/null || w4=refused
check "(sealed) creating a file under the entry fails ($w1)" '[ "$w1" = refused ]'
check "(sealed) appending to bin/cargo fails ($w2)" '[ "$w2" = refused ]'
check "(sealed) removing bin/cargo fails ($w3)" '[ "$w3" = refused ]'
check "(sealed) creating a file at the entry's top level fails ($w4)" '[ "$w4" = refused ]'
check "(sealed) no file or directory in the entry is writable by anyone" '[ "$(find "$ent" ! -type l -perm /222 | wc -l)" = 0 ]'
check "(sealed) the entry's file digest is unchanged by the attempts" '[ "$(tree_digest "$ent")" = "$before" ]'

# ── Eviction ────────────────────────────────────────────────────────────────
# Must fail on: an entry used within 30 days going, or one whose lock is held.
R="$T/evict/store"; mkdir -p "$T/evict"
for ch in 1.90.0 1.91.0 1.92.0; do last_out=$(ensure "$R" --channel "$ch"); done
check "(evict) three entries are published" '[ -d "$R/entries/$K90" ] && [ -d "$R/entries/$K91" ] && [ -d "$R/entries/$K92" ]'
touch -d '31 days ago' "$R/used/$K90"
touch -d '29 days ago' "$R/used/$K91"
touch -d '31 days ago' "$R/used/$K92"
old=$(date -d '31 days ago' +%s); recent=$(date -d '29 days ago' +%s)
mkdir -p "$R/entries/.broken-$K91-$old-aaaaaaaa/toolchains" "$R/entries/.staging-$K91-$recent-bbbbbbbb" \
  "$R/entries/.staging-$K91-$old-cccccccc" "$R/entries/not-a-store-name"
chmod -R a-w "$R/entries/.broken-$K91-$old-aaaaaaaa"
hold "$R/locks/$K92.lock"
last_out=$(ensure "$R" --channel 1.93.0); rc=$?
check "(evict) the evicting call succeeds (rc=$rc)" '[ "$rc" = 0 ]'
check "(evict) an entry whose marker is 31 days old goes" '[ ! -e "$R/entries/$K90" ]'
check "(evict) ...with its marker" '[ ! -e "$R/used/$K90" ]'
check "(evict) an entry whose marker is 29 days old stays" '[ -d "$R/entries/$K91" ] && [ -f "$R/used/$K91" ]'
check "(evict) an entry 31 days old whose lock is held stays" '[ -d "$R/entries/$K92" ]'
check "(evict) ...and the log says the lock kept it" 'printf "%s\n" "$last_out" | grep -Fq "evict: kept $K92 (its lock is held)"'
check "(evict) a broken entry moved aside 31 days ago goes, sealed or not" '[ ! -e "$R/entries/.broken-$K91-$old-aaaaaaaa" ]'
check "(evict) a staging directory 31 days old goes" '[ ! -e "$R/entries/.staging-$K91-$old-cccccccc" ]'
check "(evict) a staging directory 29 days old stays" '[ -d "$R/entries/.staging-$K91-$recent-bbbbbbbb" ]'
check "(evict) a directory the store did not name is never touched" '[ -d "$R/entries/not-a-store-name" ]'
check "(evict) the entry this call uses stays" '[ -d "$R/entries/$K93" ]'
check "(evict) no lock file is ever removed" '[ -f "$R/locks/$K90.lock" ] && [ -f "$R/locks/$K91.lock" ] && [ -f "$R/locks/$K92.lock" ] && [ -f "$R/locks/$K93.lock" ]'
kill "${holders[-1]}" 2>/dev/null; wait "${holders[-1]}" 2>/dev/null
last_out=$(ensure "$R" --channel 1.93.0); rc=$?
check "(evict) once its lock is free, the 31-day-old entry goes too" '[ "$rc" = 0 ] && [ ! -e "$R/entries/$K92" ]'

# ── Parser ──────────────────────────────────────────────────────────────────
# Must fail on: any of the eight toolchain files in the fleet (read from each
# repo's origin/main on 2026-12-13) resolving to anything but these literals,
# or a file outside the grammar being accepted.
P="$T/parser"; mkdir -p "$P"
resolve_file() { sut bash "$SUT" resolve --toolchain-file "$1" 2>&1; }
want_resolved() { # channel profile components targets key
  printf 'channel=%s\nprofile=%s\ncomponents=%s\ntargets=%s\nhost=%s\ntoolchain=%s-%s\nkey=%s' "$1" "$2" "$3" "$4" "$TRIPLE" "$1" "$TRIPLE" "$5"
}
printf '%s\n' '[toolchain]' 'channel = "1.95.0"' 'components = ["rustfmt", "clippy"]' > "$P/coord.toml"
printf '%s\n' '# Pinned to the toolchain this workspace'"'"'s consumers build it with:' \
  '# qontinui-runner, qontinui-coord and qontinui-supervisor pin 1.95.0 in their' \
  '# and with every `toolchain: "1.95.0"` line in .github/workflows/.' \
  '[toolchain]' 'channel = "1.95.0"' 'components = ["clippy", "rustfmt"]' > "$P/schemas.toml"
printf '%s\n' '[toolchain]' 'channel = "1.95.0"' > "$P/supervisor.toml"
printf '%s\n' '[toolchain]' 'channel = "1.95.0"' > "$P/runner.toml"
for name in forge cloud template; do
  printf '%s\n' '# The compiler CI pins (qontinui-ci.yml, "Ensure Rust toolchain"); same pin as the framework.' \
    '[toolchain]' 'channel = "1.95.0"' 'components = ["clippy", "rustfmt"]' 'profile = "minimal"' > "$P/$name.toml"
done
printf '%s\n' '# The compiler CI pins (.github/workflows/qontinui-ci.yml, "Ensure Rust toolchain"), the same' \
  '# one qontinui-runner pins.' '[toolchain]' 'channel = "1.95.0"' 'components = ["clippy", "rustfmt"]' 'profile = "minimal"' \
  '# The workspace has `#[cfg(not(unix))]` code only the Windows target compiles; CI runs clippy' \
  '# on the whole workspace for this target.' 'targets = ["x86_64-pc-windows-msvc"]' > "$P/clone-factory.toml"
for name in coord schemas forge cloud template; do
  last_out=$(resolve_file "$P/$name.toml"); rc=$?
  check "(parser) $name's file resolves to 1.95.0, minimal, clippy+rustfmt and the shared key" '[ "$rc" = 0 ] && [ "$last_out" = "$(want_resolved 1.95.0 minimal clippy,rustfmt "" "$K95_CF")" ]'
done
for name in supervisor runner; do
  last_out=$(resolve_file "$P/$name.toml"); rc=$?
  check "(parser) $name's file (channel only) resolves to 1.95.0, minimal, no components" '[ "$rc" = 0 ] && [ "$last_out" = "$(want_resolved 1.95.0 minimal "" "" "$K95")" ]'
done
last_out=$(resolve_file "$P/clone-factory.toml"); rc=$?
check "(parser) clone-factory's file resolves with its Windows target and its own key" '[ "$rc" = 0 ] && [ "$last_out" = "$(want_resolved 1.95.0 minimal clippy,rustfmt x86_64-pc-windows-msvc "$K95_CF_WIN")" ]'
printf '%s\n' '[toolchain]' 'channel = "1.95.0"' 'components = [' '  "clippy",' ']' > "$P/multiline.toml"
last_out=$(resolve_file "$P/multiline.toml"); rc=$?
check "(parser) a multi-line array is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "multiline.toml:3: '"'"'components'"'"' is a multi-line array"'
printf '%s\n' '[toolchain]' 'channel = "1.95.0"' 'path = "/opt/rust"' > "$P/unknown.toml"
last_out=$(resolve_file "$P/unknown.toml"); rc=$?
check "(parser) an unknown key is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "unknown.toml:3: unknown key '"'"'path'"'"'"'
for moving in stable beta nightly 1.95; do
  printf '%s\n' '[toolchain]' "channel = \"$moving\"" > "$P/moving.toml"
  last_out=$(resolve_file "$P/moving.toml"); rc=$?
  check "(parser) the moving channel '$moving' is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "channel '"'"'$moving'"'"' is refused: a moving name cannot identify an immutable entry"'
done
printf '%s\n' '[toolchain]' 'channel = "nightly-2026-12-01"' > "$P/dated.toml"
last_out=$(resolve_file "$P/dated.toml"); rc=$?
check "(parser) a dated nightly is accepted (rc=$rc)" '[ "$rc" = 0 ] && printf "%s\n" "$last_out" | grep -Fqx "channel=nightly-2026-12-01"'
printf '%s\n' 'channel = "1.95.0"' > "$P/noheader.toml"
last_out=$(resolve_file "$P/noheader.toml"); rc=$?
check "(parser) a key before the [toolchain] header is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "comes before the [toolchain] header"'
printf '%s\n' '[toolchain]' 'channel = "1.95.0"' '[other]' > "$P/table.toml"
last_out=$(resolve_file "$P/table.toml"); rc=$?
check "(parser) a second table is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "only the [toolchain] table is read"'
last_out=$(resolve_file "$P/absent.toml"); rc=$?
check "(parser) a missing file is refused, not read as empty (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "does not exist"'
# An explicit channel means the file is not read at all: a caller that pins its
# compiler by input must not have a file a pull request can edit change it.
last_out=$(sut bash "$SUT" resolve --toolchain-file "$P/clone-factory.toml" --channel 1.95.0 --components "rustfmt,clippy" 2>&1); rc=$?
check "(parser) with an explicit channel the file's target is not read" '[ "$rc" = 0 ] && [ "$last_out" = "$(want_resolved 1.95.0 minimal clippy,rustfmt "" "$K95_CF")" ]'
last_out=$(sut bash "$SUT" resolve --toolchain-file "$P/supervisor.toml" --components "clippy, rustfmt" 2>&1); rc=$?
check "(parser) without one, a components input replaces the file's field" '[ "$rc" = 0 ] && [ "$last_out" = "$(want_resolved 1.95.0 minimal clippy,rustfmt "" "$K95_CF")" ]'

# ── Digest ──────────────────────────────────────────────────────────────────
# Must fail on: a rustup-init whose digest differs being run.
R="$T/digest/store"; mkdir -p "$T/digest"
printf '#!/bin/sh\necho ran > "%s"\n' "$T/digest/RAN" > "$T/digest/rustup-init"
chmod +x "$T/digest/rustup-init"
last_out=$(env -u GITHUB_ACTIONS -u GITHUB_ENV -u GITHUB_PATH -u GITHUB_OUTPUT -u RUNNER_NAME \
  RUST_TOOLCHAIN_STORE_TEST_HOST_TRIPLE="$TRIPLE" RUST_TOOLCHAIN_STORE_TEST_INIT_FILE="$T/digest/rustup-init" \
  bash "$SUT" ensure --store-root "$R" --channel 1.95.0 2>&1); rc=$?
check "(digest) a rustup-init whose digest differs is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "does not match its pinned sha256 b1c8cb14e30889e7e2999e6b69e62d9e9b9ffc0f4df8180564d306d9680e6c55. It was not run"'
check "(digest) ...before it runs" '[ ! -e "$T/digest/RAN" ]'
check "(digest) ...and nothing is published or left behind" '[ -z "$(ls -A "$R/entries")" ]'

# ── fetch-init ──────────────────────────────────────────────────────────────
# Must fail on: the installer handed to a caller without the digest check, or
# under a name the binary would not recognise.
F="$T/fetch"; mkdir -p "$F/in" "$F/out"
printf '#!/bin/sh\necho not the pinned installer\n' > "$F/in/rustup-init"
fetch_init() { # destination
  env -u GITHUB_ACTIONS -u GITHUB_ENV -u GITHUB_PATH -u GITHUB_OUTPUT -u RUNNER_NAME \
    RUST_TOOLCHAIN_STORE_TEST_HOST_TRIPLE="$TRIPLE" RUST_TOOLCHAIN_STORE_TEST_INIT_FILE="$F/in/rustup-init" \
    bash "$SUT" fetch-init --dest "$1" 2>&1
}
last_out=$(fetch_init "$F/out/rustup-init"); rc=$?
check "(fetch-init) a rustup-init whose digest differs is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "does not match its pinned sha256 b1c8cb14e30889e7e2999e6b69e62d9e9b9ffc0f4df8180564d306d9680e6c55. It was not run"'
check "(fetch-init) ...and is not left at the destination" '[ ! -e "$F/out/rustup-init" ]'
last_out=$(fetch_init "$F/out/installer"); rc=$?
check "(fetch-init) a destination not named rustup-init is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "must name a file called rustup-init"'
check "(fetch-init) ...before anything is written" '[ -z "$(ls -A "$F/out")" ]'
last_out=$(fetch_init "$F/absent/rustup-init"); rc=$?
check "(fetch-init) a destination whose directory does not exist is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "does not exist"'
last_out=$(sut bash "$SUT" fetch-init 2>&1); rc=$?
check "(fetch-init) no destination is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "fetch-init needs --dest"'

# ── Evidence line ───────────────────────────────────────────────────────────
# Must fail on: a call that prints the line or the annotation zero times or
# twice, or with different fields.
R="$T/evidence/store"; mkdir -p "$T/evidence"
: > "$T/evidence/env"; : > "$T/evidence/path"; : > "$T/evidence/output"
evidence_call() {
  env -u GITHUB_ACTIONS -u RUSTUP_HOME -u RUSTUP_TOOLCHAIN -u CARGO_HOME \
    RUNNER_NAME="test runner/1" HOME="$T/evidence/jobhome" \
    GITHUB_ENV="$T/evidence/env" GITHUB_PATH="$T/evidence/path" GITHUB_OUTPUT="$T/evidence/output" \
    RUST_TOOLCHAIN_STORE_TEST_HOST_TRIPLE="$TRIPLE" RUST_TOOLCHAIN_STORE_TEST_INSTALLER="$T/bin/fake-install" \
    bash "$SUT" ensure --store-root "$R" --channel 1.95.0 2>&1
}
for want_role in installed reused; do
  last_out=$(evidence_call); rc=$?
  n_line=$(printf '%s\n' "$last_out" | grep -c '^toolchain-store: ')
  n_note=$(printf '%s\n' "$last_out" | grep -c '^::notice title=toolchain-store::')
  line=$(printf '%s\n' "$last_out" | grep '^toolchain-store: ' | head -n 1)
  note=$(printf '%s\n' "$last_out" | sed -n 's/^::notice title=toolchain-store:://p' | head -n 1)
  norm=$(printf '%s\n' "$line" | sed 's/ lock_wait_ms=[0-9][0-9]* / lock_wait_ms=N /')
  check "(evidence/$want_role) the call succeeds (rc=$rc)" '[ "$rc" = 0 ]'
  check "(evidence/$want_role) the toolchain-store: line is printed exactly once ($n_line)" '[ "$n_line" = 1 ]'
  check "(evidence/$want_role) the ::notice title=toolchain-store:: annotation is printed exactly once ($n_note)" '[ "$n_note" = 1 ]'
  check "(evidence/$want_role) the annotation carries the same line" '[ -n "$line" ] && [ "$note" = "$line" ]'
  check "(evidence/$want_role) the line has exactly these fields and values" '[ "$norm" = "toolchain-store: key=$K95 entry=$R/entries/$K95 role=$want_role lock_wait_ms=N verified_files=4 rustc=1.95.0 cargo=1.95.0 runner=test_runner_1" ]'
done
check "(evidence) GITHUB_ENV gets RUSTUP_HOME and RUSTUP_TOOLCHAIN, and no CARGO_HOME" '[ "$(sort -u "$T/evidence/env")" = "$(printf "RUSTUP_HOME=%s\nRUSTUP_TOOLCHAIN=1.95.0-%s" "$R/entries/$K95" "$TRIPLE")" ]'
check "(evidence) GITHUB_PATH gets three lines, the entry's real binaries last so they come first" '[ "$(head -n 3 "$T/evidence/path")" = "$(printf "%s\n%s\n%s" "$T/evidence/jobhome/.cargo/bin" "$R/entries/$K95/cargo/bin" "$R/entries/$K95/toolchains/1.95.0-$TRIPLE/bin")" ] && [ "$(wc -l < "$T/evidence/path")" = 6 ]'
for kv in "entry=$R/entries/$K95" "toolchain-bin=$R/entries/$K95/toolchains/1.95.0-$TRIPLE/bin" "role=installed" "role=reused" "key=$K95"; do
  check "(evidence) GITHUB_OUTPUT carries ${kv%%=*}=${kv#*=}" 'grep -Fqx -- "$kv" "$T/evidence/output"'
done
check "(evidence) GITHUB_OUTPUT carries lock-wait-ms and the four instants as numbers" '[ "$(grep -cE "^(lock-wait-ms|lock-requested-ms|lock-acquired-ms)=[0-9]+$" "$T/evidence/output")" = 6 ] && [ "$(grep -cE "^(install-started-ms|install-ended-ms)=[0-9]+$" "$T/evidence/output")" = 2 ]'
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(evidence) outside Actions it prints what it would export" 'printf "%s\n" "$last_out" | grep -Fqx "would export: RUSTUP_HOME=$R/entries/$K95" && printf "%s\n" "$last_out" | grep -Fqx "would export: RUSTUP_TOOLCHAIN=1.95.0-$TRIPLE"'

# ── Targets ─────────────────────────────────────────────────────────────────
# Must fail on: a tree that lacks a requested target's rust-std being published.
R="$T/targets/store"; mkdir -p "$T/targets"
E=(FAKE_SKIP_TARGET_STD=1)
last_out=$(ensure "$R" --channel 1.95.0 --targets wasm32-unknown-unknown); rc=$?
E=()
check "(targets) a tree without the target's rust-std is refused (rc=$rc)" '[ "$rc" != 0 ]'
check "(targets) ...naming the missing component" 'printf "%s\n" "$last_out" | grep -Fq "target '"'"'wasm32-unknown-unknown'"'"' was requested and its component rust-std-wasm32-unknown-unknown is not listed"'
check "(targets) ...and nothing is published or left behind" '[ -z "$(ls -A "$R/entries")" ]'
last_out=$(ensure "$R" --channel 1.95.0 --targets wasm32-unknown-unknown); rc=$?
check "(targets) a tree that has it is published under the target's own key" '[ "$rc" = 0 ] && [ -d "$R/entries/$K95_WASM" ] && [ "$(field "$last_out" verified_files)" = 5 ]'

# ── Refusals and the lock's bound ───────────────────────────────────────────
R="$T/refuse/store"; mkdir -p "$T/refuse"
last_out=$(env -u GITHUB_ENV -u GITHUB_PATH -u GITHUB_OUTPUT GITHUB_ACTIONS=true \
  RUST_TOOLCHAIN_STORE_TEST_INSTALLER="$T/bin/fake-install" bash "$SUT" ensure --store-root "$R" --channel 1.95.0 2>&1); rc=$?
check "(refuse) a test seam set inside an Actions step is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "test seam RUST_TOOLCHAIN_STORE_TEST_INSTALLER is set inside a GitHub Actions step"'
check "(refuse) ...before anything is created" '[ ! -e "$R" ]'
last_out=$(ensure "$T/refuse/.cache/qontinui-schemas-ci/toolchains" --channel 1.95.0); rc=$?
check "(refuse) a store root under .cache/<name>-ci is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "which the host'"'"'s job-started hook cleans"'
last_out=$(ensure "relative/store" --channel 1.95.0); rc=$?
check "(refuse) a relative store root is refused (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "must be an absolute path"'
E=(RUST_TOOLCHAIN_STORE_TEST_FSTYPE=nfs)
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
E=()
check "(refuse) a store root on a network filesystem is refused, naming the host (rc=$rc)" '[ "$rc" != 0 ] && printf "%s\n" "$last_out" | grep -Fq "is on a '"'"'nfs'"'"' filesystem" && printf "%s\n" "$last_out" | grep -Fq "The HOST is at fault, not this change."'
check "(refuse) ...before anything is created" '[ ! -e "$R" ]'
mkdir -p "$R/locks"
printf 'pid=4242 runner=other-runner run=77 job=rust-ci since=2026-12-13T00:00:00Z\n' > "$R/locks/$K95.lock"
hold "$R/locks/$K95.lock"
t0=$(date +%s)
last_out=$(ensure "$R" --channel 1.95.0 --lock-wait 1); rc=$?
took=$(( $(date +%s) - t0 ))
check "(refuse) a lock that stays held fails the call at the bound (rc=$rc, ${took}s)" '[ "$rc" != 0 ] && [ "$took" -le 10 ]'
check "(refuse) ...and prints who holds it" 'printf "%s\n" "$last_out" | grep -Fq "Last installer to hold it: pid=4242 runner=other-runner run=77 job=rust-ci since=2026-12-13T00:00:00Z"'
check "(refuse) ...and nothing is published" '[ ! -e "$R/entries/$K95" ]'
kill "${holders[-1]}" 2>/dev/null; wait "${holders[-1]}" 2>/dev/null

# The clock of both scripts, read out of each file and run at a fixed instant
# whose milliseconds start with zeros, in both spellings of the separator.
for script in store.sh proof-leg.sh; do
  for instant in 1700000001.007123 1700000001,007123; do
    got=$(eval "$(grep '^now_ms()' "$here/$script")"; unset EPOCHREALTIME; EPOCHREALTIME=$instant; now_ms)
    check "(clock) $script keeps the leading zeros of the milliseconds at $instant ($got)" '[ "$got" = 1700000001007 ]'
  done
done

# ── Damaged, or not verified ────────────────────────────────────────────────
# Must fail on: an entry moved aside because a probe was stopped, was killed or
# could not be started (jobs that verified it earlier are still building from
# it), or an entry whose rustc RAN and answered wrongly being kept.
#
# The stand-in rustc exits with the status `timeout` reports for each of those
# outcomes, and four cases die of a real signal. A real wait at the 60-second
# bound is not run here. Exit 126 is reached by its status only: `timeout`
# gives it for a file it may not execute, and the helper's execute-bit check
# turns that file away before any probe.
R="$T/probe/store"; mkdir -p "$T/probe"
E=(FAKE_COUNT_FILE="$T/probe/count")
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
ent="$R/entries/$K95"; bin="$ent/toolchains/1.95.0-$TRIPLE/bin"
inode=$(stat -c %i "$ent")
check "(probe) the entry is installed (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = installed ]'
set_tool() { # name body: replace one of the published entry's binaries, keeping it sealed
  chmod u+w "$bin"; rm -f "$bin/$1"
  printf '#!/bin/sh\n%s\n' "$2" > "$bin/$1"
  chmod 555 "$bin/$1"; chmod a-w "$bin"
}
left_in_place() { [ "$(stat -c %i "$ent")" = "$inode" ] && [ -z "$(find "$R/entries" -maxdepth 1 -name '.broken-*')" ] && [ "$(wc -l < "$T/probe/count")" = 1 ]; }
for spec in "124:rustc -vV was stopped at its 60s bound (exit 124)" "125:rustc -vV could not be started (exit 125)" \
  "126:rustc -vV could not be started (exit 126)" "137:rustc -vV ended with exit 137, which is 128 or above" \
  "129:rustc -vV ended with exit 129, which is 128 or above" "128:rustc -vV ended with exit 128, which is 128 or above"; do
  code=${spec%%:*}; why=${spec#*:}
  set_tool rustc "exit $code"
  last_out=$(ensure "$R" --channel 1.95.0); rc=$?
  check "(probe) a rustc probe that exits $code fails the job with exit 3 (rc=$rc)" '[ "$rc" = 3 ]'
  check "(probe) ...saying it could not verify, and why" 'printf "%s\n" "$last_out" | grep -Fq "could not verify the entry; it was left in place. Key $K95: $why"'
  check "(probe) ...and the entry is left in place: same directory, nothing moved aside, no second install" 'left_in_place'
done
# Real signals, not their statuses: the stand-in signals itself, `timeout`
# passes the death on, and the helper sees 128 plus the signal's number.
for spec in KILL:137 ABRT:134 SEGV:139 TERM:143; do
  sig=${spec%%:*}; code=${spec#*:}
  set_tool rustc "ulimit -c 0; kill -$sig \$\$"
  last_out=$(ensure "$R" --channel 1.95.0); rc=$?
  check "(probe) a rustc probe that dies of SIG$sig leaves the entry in place, exit 3 (rc=$rc)" '[ "$rc" = 3 ] && printf "%s\n" "$last_out" | grep -Fq "it was left in place. Key $K95: rustc -vV ended with exit $code, which is 128 or above: a death by signal, not an answer of its own." && left_in_place'
done
# Exit 127 has two meanings, told apart by `timeout`'s own message. Here the
# binary is there and executable and what it needs to start is not (its
# interpreter; for a real rustc, its loader): `timeout` could not run it.
chmod u+w "$bin"; rm -f "$bin/rustc"
printf '#!%s\n' "$T/probe/no-such-interpreter" > "$bin/rustc"
chmod 555 "$bin/rustc"; chmod a-w "$bin"
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(probe) exit 127 with timeout's own could-not-start message is not verified: exit 3 (rc=$rc)" '[ "$rc" = 3 ] && printf "%s\n" "$last_out" | grep -Fq "it was left in place. Key $K95: rustc -vV could not be started (exit 127): timeout: failed to "'
check "(probe) ...and the entry is left in place" 'left_in_place'
# That message is the host's: GNU coreutils and uutils (Ubuntu 26.04) word it
# differently. Both wordings are given here by a stand-in `timeout`, so each is
# tested whichever one the host has.
mkdir -p "$T/probe/wording"
for spec in "GNU:timeout: failed to run command '/x/rustc': No such file or directory" \
  "uutils:timeout: failed to execute process: No such file or directory (os error 2)"; do
  impl=${spec%%:*}; msg=${spec#*:}
  printf '#!/bin/sh\necho "%s" >&2\nexit 127\n' "$msg" > "$T/probe/wording/timeout"
  chmod 755 "$T/probe/wording/timeout"
  E+=(PATH="$T/probe/wording:$PATH")
  last_out=$(ensure "$R" --channel 1.95.0); rc=$?
  E=(FAKE_COUNT_FILE="$T/probe/count")
  check "(probe) $impl's wording of that message is not verified, and the entry is left in place (rc=$rc)" '[ "$rc" = 3 ] && printf "%s\n" "$last_out" | grep -Fq "rustc -vV could not be started (exit 127): $msg" && left_in_place'
done
# The probe runs under LC_ALL=C whatever the job's locale, so that message is
# the one matched. This rustc answers only when it sees LC_ALL=C.
set_tool rustc '[ "${LC_ALL:-}" = C ] || { echo "error: the probe did not run under LC_ALL=C"; exit 1; }; echo "release: 1.95.0"'
E+=(LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8)
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
E=(FAKE_COUNT_FILE="$T/probe/count")
check "(probe) the probe runs under LC_ALL=C whatever the caller's locale (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = reused ] && left_in_place'
# A machine with no `timeout` at all. Without the helper's own check the shell
# would report "command not found" with exit 127, which reads as damage.
mkdir -p "$T/probe/notimeout"
ln -s /usr/bin/* "$T/probe/notimeout/" 2>/dev/null
ln -s /bin/* "$T/probe/notimeout/" 2>/dev/null
rm -f "$T/probe/notimeout/timeout"
E+=(PATH="$T/probe/notimeout")
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
E=(FAKE_COUNT_FILE="$T/probe/count")
check "(probe) with no timeout on PATH the probe is not run and the entry is left in place (rc=$rc)" '[ "$rc" = 3 ] && printf "%s\n" "$last_out" | grep -Fq "it was left in place. Key $K95: rustc -vV was not run: this machine has no '"'"'timeout'"'"'." && left_in_place'
set_tool rustc 'echo "release: 1.95.0"'
set_tool cargo 'exit 124'
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(probe) a cargo probe that is stopped leaves the entry in place (rc=$rc)" '[ "$rc" = 3 ] && printf "%s\n" "$last_out" | grep -Fq "it was left in place. Key $K95: cargo -V was stopped at its 60s bound (exit 124)." && left_in_place'
last_out=$(sut bash "$SUT" verify --rustup-home "$ent" --channel 1.95.0 2>&1); rc=$?
check "(probe) the verify subcommand exits 3 for it, and does not call the tree damaged (rc=$rc)" '[ "$rc" = 3 ] && printf "%s\n" "$last_out" | grep -Fq "could not verify $ent: cargo -V was stopped" && ! printf "%s\n" "$last_out" | grep -Fq "refused:"'
set_tool cargo 'echo "cargo 1.95.0 (fixture)"'
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(probe) once the probes answer again the same entry is reused (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = reused ] && left_in_place'
# The capture holds stderr too. A warning or a loader line printed before the
# answer is not a version, and a sound entry must not be moved aside for it.
set_tool cargo 'echo "warning: both config and config.toml exist" >&2; echo "cargo 1.95.0 (fixture)"'
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(probe) a cargo that warns on stderr before its version line verifies: the entry is reused (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = reused ] && [ "$(field "$last_out" cargo)" = 1.95.0 ] && left_in_place'
set_tool rustc 'echo "ERROR: ld.so: object could not be preloaded: ignored." >&2; echo "rustc 1.95.0 (fixture)"; echo "release: 1.95.0"'
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(probe) a rustc that prints a loader line on stderr first verifies too (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = reused ] && [ "$(field "$last_out" rustc)" = 1.95.0 ] && left_in_place'
set_tool rustc 'echo "release: 1.95.0"'
set_tool cargo 'echo "cargo 1.95.0 (fixture)"'
# Evidence of damage still moves the entry aside.
set_tool rustc 'echo "release: 1.94.0"'
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(probe) a rustc that RAN and reports another version is damage: the job installs again (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = installed ] && [ "$(wc -l < "$T/probe/count")" = 2 ]'
check "(probe) ...and the entry was moved aside, with the reason logged" '[ "$(find "$R/entries" -maxdepth 1 -name ".broken-$K95-*" | wc -l)" = 1 ] && printf "%s\n" "$last_out" | grep -Fq "entry failed verification (rustc reports release '"'"'1.94.0'"'"', not channel 1.95.0): moved aside to"'
set_tool rustc 'echo "error: this compiler is broken"; exit 1'
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(probe) a rustc that RAN and failed in the ordinary way is damage too (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = installed ] && [ "$(find "$R/entries" -maxdepth 1 -name ".broken-$K95-*" | wc -l)" = 2 ] && printf "%s\n" "$last_out" | grep -Fq "entry failed verification (rustc -vV ran and failed (exit 1): error: this compiler is broken): moved aside to"'
# Exit 127 WITHOUT timeout's message: the binary was started and could not load
# or run, which is what the dynamic loader exits with for a missing shared
# object. That is damage on disk no manifest check can see, and it heals.
set_tool rustc 'echo "rustc: error while loading shared libraries: librustc_driver.so: cannot open shared object file" >&2; exit 127'
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(probe) exit 127 from a rustc that was started is damage: the job installs again (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = installed ] && [ "$(find "$R/entries" -maxdepth 1 -name ".broken-$K95-*" | wc -l)" = 3 ]'
check "(probe) ...and the log says it was started and could not load" 'printf "%s\n" "$last_out" | grep -Fq "entry failed verification (rustc -vV was started and could not load or run (exit 127): rustc: error while loading shared libraries"'
# A rustc that only PRINTS timeout's words, mid-line, and exits 127 is still a
# rustc that was started.
broken=3
for words in "failed to run command " "failed to execute process: "; do
  set_tool rustc "echo 'note: timeout: ${words}is what a wrapper said'; exit 127"
  last_out=$(ensure "$R" --channel 1.95.0); rc=$?; broken=$((broken + 1))
  check "(probe) ...and '$words' in the middle of a line does not make it 'not started' (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = installed ] && [ "$(find "$R/entries" -maxdepth 1 -name ".broken-$K95-*" | wc -l)" = "$broken" ]'
done
chmod u+w "$bin"; chmod a-x "$bin/rustc"; chmod a-w "$bin"
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(probe) a rustc with no execute bit is damage, read from the file and not from a probe (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = installed ] && printf "%s\n" "$last_out" | grep -Fq "entry failed verification (bin/rustc is not an executable file): moved aside to"'
# A binary that exits 0 and prints only a warning gave no version: damage.
set_tool cargo 'echo "warning: only a warning" >&2'
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(probe) a cargo that exits 0 with a warning and no version line is damage (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = installed ] && printf "%s\n" "$last_out" | grep -Fq "entry failed verification (cargo reports version '"'"''"'"', not channel 1.95.0): moved aside to"'
set_tool rustc 'echo "warning: only a warning" >&2'
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(probe) a rustc that exits 0 with a warning and no release line is damage (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = installed ] && printf "%s\n" "$last_out" | grep -Fq "entry failed verification (rustc reports release '"'"''"'"', not channel 1.95.0): moved aside to"'
E=()

# A fresh install that could not be verified is not published.
R="$T/probe-fresh/store"; mkdir -p "$T/probe-fresh"
E=(FAKE_RUSTC_BODY='exit 124')
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
E=()
check "(probe) a fresh install whose probe is stopped fails with exit 3 (rc=$rc)" '[ "$rc" = 3 ] && printf "%s\n" "$last_out" | grep -Fq "could not verify the fresh install of $K95: rustc -vV was stopped at its 60s bound (exit 124). Nothing was published"'
check "(probe) ...and nothing is published or left behind" '[ -z "$(ls -A "$R/entries")" ]'

# ── What the installer prints ───────────────────────────────────────────────
# Must fail on: a line of the installer's output, on either stream, reaching
# the job log in a form that starts a workflow command.
R="$T/say/store"
E=(FAKE_SAY='::error::planted by the installer')
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
E=()
check "(say) an installer that prints a workflow command still installs (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = installed ]'
check "(say) ...and neither stream's copy of the line can start a command" '! printf "%s\n" "$last_out" | grep -q "^::error::planted" && [ "$(printf "%s\n" "$last_out" | grep -Fxc ": :error: :planted by the installer")" = 2 ]'

# ── A name in the entry's place that is not a directory ─────────────────────
# Must fail on: the log giving an empty or a stale reason for moving it aside.
# Nothing verified it, so the reason is what was seen: it is not a directory.
for kind in file dangling-link; do
  R="$T/notdir-$kind/store"; mkdir -p "$R/entries"
  if [ "$kind" = file ]; then echo stray > "$R/entries/$K95"; else ln -s "$T/notdir-$kind/nowhere" "$R/entries/$K95"; fi
  last_out=$(ensure "$R" --channel 1.95.0); rc=$?
  check "(notdir) a $kind in the entry's place is moved aside and the job installs (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = installed ] && [ -d "$R/entries/$K95" ] && [ ! -L "$R/entries/$K95" ]'
  check "(notdir) ...and the log gives the reason that was seen" 'printf "%s\n" "$last_out" | grep -Fq "entry failed verification (entries/$K95 is not a directory): moved aside to .broken-$K95-"'
done

# ── The post-publish verify ─────────────────────────────────────────────────
# Must fail on: a job handed an entry that verified as a staging directory and
# not under its published name. The stand-in rustc answers from the staging
# path only.
R="$T/postpublish/store"; mkdir -p "$T/postpublish"
E=(FAKE_RUSTC_BODY='case "$0" in */.staging-*) echo "release: 1.95.0"; exit 0 ;; esac; echo "release: 0.0.0"')
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
E=()
check "(post-publish) an entry that stops verifying once published fails the job (rc=$rc)" '[ "$rc" = 1 ] && printf "%s\n" "$last_out" | grep -Fq "the entry just published for $K95 does not verify: rustc reports release '"'"'0.0.0'"'"', not channel 1.95.0."'
check "(post-publish) ...and the job is handed nothing" '! printf "%s\n" "$last_out" | grep -q "^toolchain-store: "'
R="$T/postpublish-stopped/store"; mkdir -p "$T/postpublish-stopped"
E=(FAKE_RUSTC_BODY='case "$0" in */.staging-*) echo "release: 1.95.0"; exit 0 ;; esac; exit 124')
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
E=()
check "(post-publish) a probe stopped after publication fails the job with exit 3 (rc=$rc)" '[ "$rc" = 3 ] && printf "%s\n" "$last_out" | grep -Fq "could not verify the entry; it was left in place. Key $K95: rustc -vV was stopped at its 60s bound (exit 124)."'
check "(post-publish) ...and the entry stays where it was published, with nothing moved aside" '[ -d "$R/entries/$K95" ] && [ "$(ls -A "$R/entries")" = "$K95" ] && ! printf "%s\n" "$last_out" | grep -q "^toolchain-store: "'

# ── The manifest's paths ────────────────────────────────────────────────────
# Must fail on: a manifest line that names a path outside the toolchain being
# followed there. The file it names EXISTS, so only the path check refuses it.
H="$T/unsafe/home"; mkdir -p "$H"
"$T/bin/fake-install" "$H" 1.95.0 "$TRIPLE" minimal "" ""
echo outside > "$H/toolchains/escaped"
echo "file:../escaped" >> "$H/toolchains/1.95.0-$TRIPLE/lib/rustlib/manifest-cargo-$TRIPLE"
last_out=$(sut bash "$SUT" verify --rustup-home "$H" --channel 1.95.0 2>&1); rc=$?
check "(manifest) a manifest line that climbs out of the toolchain is refused (rc=$rc)" '[ "$rc" = 1 ] && printf "%s\n" "$last_out" | grep -Fq "manifest-cargo-$TRIPLE holds an unsafe path"'
check "(manifest) ...although the file it names exists" '[ -f "$H/toolchains/1.95.0-$TRIPLE/../escaped" ]'

# ── The lock file ───────────────────────────────────────────────────────────
# Must fail on: a lock taken through a symlink, which would lock (and write
# the installer's line into) a file outside the store.
R="$T/locklink/store"; mkdir -p "$R/locks" "$T/locklink/outside"
ln -s "$T/locklink/outside/target" "$R/locks/$K95.lock"
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
check "(lock) a symlink in the lock file's place does not stop the call (rc=$rc)" '[ "$rc" = 0 ] && [ "$(field "$last_out" role)" = installed ]'
check "(lock) ...the symlink is replaced by a file of the store's own" '[ -f "$R/locks/$K95.lock" ] && [ ! -L "$R/locks/$K95.lock" ]'
check "(lock) ...and nothing is created or written where it pointed" '[ -z "$(ls -A "$T/locklink/outside")" ]'
# Must fail on: a lock that was taken on a file no longer at the lock's path.
# Two jobs would then each hold "the" lock, on two different files. The call
# below waits on a held lock; the file is replaced under it; the holder lets go.
R="$T/lockswap/store"; mkdir -p "$R/locks"
L="$R/locks/$K95.lock"; : > "$L"
hold "$L"
( ensure "$R" --channel 1.95.0 --lock-wait 60 > "$T/lockswap/out"; echo "$?" > "$T/lockswap/rc" ) &
waiter=$!
# Until the call has the file open (a process other than the holder has a
# descriptor on it), which it does before it asks for the lock. From then on
# the lock it gets is on the file that is about to be moved away.
opened_by_another() { # file holder-pid
  local fd
  for fd in /proc/[0-9]*/fd/*; do
    case "$fd" in "/proc/$2/"*) continue ;; esac
    if [ "$fd" -ef "$1" ]; then return 0; fi
  done 2>/dev/null
  return 1
}
seen=no
for _ in $(seq 1 100); do
  if opened_by_another "$L" "${holders[-1]}"; then seen=yes; break; fi
  sleep 0.1
done
check "(lock) the call was waiting with the lock file open before it was replaced ($seen)" '[ "$seen" = yes ]'
mv "$L" "$L.replaced"; : > "$L"
kill "${holders[-1]}" 2>/dev/null; wait "${holders[-1]}" 2>/dev/null
wait "$waiter"
last_out=$(cat "$T/lockswap/out"); rc=$(cat "$T/lockswap/rc")
check "(lock) a lock file replaced while the call waited for it fails the call (rc=$rc)" '[ "$rc" = 1 ] && printf "%s\n" "$last_out" | grep -Fq "the lock file $L was replaced while it was being taken."'
check "(lock) ...and nothing is installed under a lock nobody else can see" '[ -z "$(ls -A "$R/entries")" ]'

# ── Lists that span lines ───────────────────────────────────────────────────
# Must fail on: a components or targets value written one name per line being
# cut to its first line, which resolves to a narrower toolchain under another
# key instead of a refusal.
R="$T/lines/store"; mkdir -p "$T/lines"
last_out=$(sut bash "$SUT" resolve --channel 1.95.0 --components $'clippy\nrustfmt' 2>&1); rc=$?
check "(lines) --components holding a newline is refused (rc=$rc)" '[ "$rc" = 1 ] && printf "%s\n" "$last_out" | grep -Fq "the components value holds a line break. Write the components on one line, separated by commas; refused, because only its first line would be read."'
check "(lines) ...and no key is printed for its first line" '! printf "%s\n" "$last_out" | grep -q "^key="'
last_out=$(sut bash "$SUT" resolve --channel 1.95.0 --targets $'wasm32-unknown-unknown\r\nx86_64-pc-windows-msvc' 2>&1); rc=$?
check "(lines) --targets holding a carriage return and a newline is refused (rc=$rc)" '[ "$rc" = 1 ] && printf "%s\n" "$last_out" | grep -Fq "the targets value holds a line break. Write the targets on one line, separated by commas; refused, because only its first line would be read."'
last_out=$(sut bash "$SUT" resolve --channel 1.95.0 --components $'clippy\rrustfmt' 2>&1); rc=$?
check "(lines) a lone carriage return is refused too (rc=$rc)" '[ "$rc" = 1 ] && printf "%s\n" "$last_out" | grep -Fq "the components value holds a line break."'
last_out=$(sut bash "$SUT" resolve --toolchain-file "$P/supervisor.toml" --targets $'wasm32-unknown-unknown\n' 2>&1); rc=$?
check "(lines) an input that replaces the file's field is refused the same way (rc=$rc)" '[ "$rc" = 1 ] && printf "%s\n" "$last_out" | grep -Fq "the targets value holds a line break."'
# The action's inputs reach the helper as these same two options of `ensure`.
last_out=$(ensure "$R" --channel 1.95.0 --components $'clippy\nrustfmt'); rc=$?
check "(lines) the action's own call is refused before anything is created (rc=$rc)" '[ "$rc" = 1 ] && printf "%s\n" "$last_out" | grep -Fq "the components value holds a line break." && [ ! -e "$R" ]'

# ── An account with no passwd entry ─────────────────────────────────────────
# Must fail on: the host being named by nothing but "unexpected failure at
# line N". A `getent` that finds no entry is put first on PATH; the helper's
# own lookup is what runs.
R="$T/nopasswd/store"; mkdir -p "$T/nopasswd/bin"
printf '#!/bin/sh\nexit 2\n' > "$T/nopasswd/bin/getent"; chmod +x "$T/nopasswd/bin/getent"
E=(PATH="$T/nopasswd/bin:$PATH")
last_out=$(ensure "$R" --channel 1.95.0); rc=$?
E=()
check "(passwd) an account with no passwd entry is refused, naming the host (rc=$rc)" '[ "$rc" = 1 ] && printf "%s\n" "$last_out" | grep -Fq "has no passwd entry with a home directory. The HOST is at fault, not this change."'
check "(passwd) ...by that message and not by the unexpected-failure trap, before anything is created" '! printf "%s\n" "$last_out" | grep -Fq "unexpected failure" && [ ! -e "$R" ]'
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
