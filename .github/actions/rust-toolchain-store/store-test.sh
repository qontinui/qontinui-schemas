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
EXPECTED_CASES=110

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
