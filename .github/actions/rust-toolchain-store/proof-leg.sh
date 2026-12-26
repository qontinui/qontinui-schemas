#!/usr/bin/env bash
# proof-leg.sh -- one leg of the toolchain store's two-runner proof. The
# workflow `.github/workflows/rust-toolchain-store-proof.yml` runs it; README.md
# beside this file ("The proof") says what the run shows.
#
# WHY. The store's claim is that two jobs at once, as one Unix account on one
# host, cannot corrupt each other's toolchain. A claim like that is shown by
# making it happen: two jobs on two runners of one host race a real first
# install into a scratch store, then use the one sealed entry at the same
# moment. proof-verdict.py refuses any run that did not actually do that.
#
# USAGE (bash, Linux only). Every input is an environment variable.
#   proof-leg.sh rendezvous   sweep stale run directories, meet the other leg,
#                             sleep to the start instant both legs computed.
#                             The action step that follows races the install.
#   proof-leg.sh use          meet the other leg again, then at a second common
#                             instant build, test, format-check and lint the
#                             fixture crate by PATH and through the entry's
#                             proxy, try a write against the entry, and emit
#                             the evidence document.
#   proof-leg.sh control      the OLD recipe (`rustup default`, `rustup
#                             component add`) at one instant against one
#                             scratch rustup home both control legs share.
#   proof-leg.sh cleanup      remove exactly this run's directory and list its
#                             parent.
#   proof-leg.sh sweep        the stale sweep alone.
#   proof-leg.sh digest DIR   print DIR's file digest.
#
#   PROOF_LEG          a | b        (rendezvous, use, control)
#   PROOF_RUN_ID       the workflow run's id        } digits only: they are the
#   PROOF_RUN_ATTEMPT  the workflow run's attempt   } run directory's name
#   RUNNER_TEMP        the job's own temp directory (rendezvous, use, control)
#   PROOF_ENTRY, PROOF_TOOLCHAIN_BIN, PROOF_TOOLCHAIN, PROOF_KEY, PROOF_ROLE,
#   PROOF_LOCK_REQUESTED_MS, PROOF_LOCK_ACQUIRED_MS, PROOF_INSTALL_STARTED_MS,
#   PROOF_INSTALL_ENDED_MS, PROOF_STAGING     the action step's outputs (use)
#
# LAYOUT. Everything a run writes outside $RUNNER_TEMP is under
#   <account home>/.cache/qontinui-toolchain-proof/<run id>-<attempt>/
#     legs/          the files the legs meet through
#     store/         the scratch store root the two legs race for
#     control/       the control legs' one shared rustup home
# The account home comes from the passwd entry, never $HOME, and the runner's
# name is evidence only: it is never part of a path.
#
# TEST SEAMS. proof-leg-test.sh and a rehearsal by hand set these; the workflow
# never does, and this file refuses to start when one is set while
# GITHUB_ACTIONS=true.
#   PROOF_LEG_TEST_ACCOUNT_HOME=<dir>  the account home, instead of the passwd entry
#   PROOF_LEG_TEST_OFFSET_S=<n>        seconds from the later leg's arrival to
#                                      the common instant, instead of 20 and 15
#   PROOF_LEG_TEST_WAIT_S=<n>          seconds to wait for the other leg,
#                                      instead of 600 and 300
set -euo pipefail

readonly PROOF_SUBPATH=".cache/qontinui-toolchain-proof"
# A cancelled run leaves its directory behind; the next run's legs remove it
# once it is this old. Two days: far longer than a 20-minute job, short enough
# that an abandoned 630 MiB scratch store does not linger.
readonly STALE_AGE_MIN=2880
readonly START_WAIT_S=600
readonly USE_WAIT_S=300
readonly START_OFFSET_S=20
readonly USE_OFFSET_S=15
readonly COMMAND_TIMEOUT_S=300
readonly WRITE_TIMEOUT_S=120
# Three minutes per command of the old recipe. A command of it can hang, so
# each is bounded. A command stopped at this bound is one of the recipe's
# outcomes and is reported as one.
readonly CONTROL_COMMAND_TIMEOUT_S=180
# The control's one-time install of rustup itself: the wait for the lock the
# other control leg may hold while it installs, and the installer's own run.
readonly CONTROL_LOCK_WAIT_S=300
readonly CONTROL_BOOTSTRAP_TIMEOUT_S=300
readonly SEAMS="PROOF_LEG_TEST_ACCOUNT_HOME PROOF_LEG_TEST_OFFSET_S PROOF_LEG_TEST_WAIT_S"
readonly COMMAND_NAMES="path_build path_test path_fmt path_clippy proxy_build proxy_test proxy_fmt proxy_clippy"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly HERE

# ── output ──────────────────────────────────────────────────────────────────

# No value this script prints may start a workflow command of its own.
clean() { # text
  local s="$1"
  s=${s//$'\r'/ }
  s=${s//$'\n'/ }
  s=${s//::/: :}
  printf '%s' "$s"
}
log() { printf 'proof-leg: %s\n' "$(clean "$*")"; }
die() {
  printf '::error title=toolchain-store-proof::%s\n' "$(clean "$*")" >&2
  exit 1
}
group() { if [ "${GITHUB_ACTIONS:-}" = true ]; then printf '::group::%s\n' "$(clean "$*")"; else log "--- $*"; fi; }
endgroup() { if [ "${GITHUB_ACTIONS:-}" = true ]; then echo "::endgroup::"; fi; }
# As in store.sh, which says why this is not `date +%s%3N`.
now_ms() { local us=${EPOCHREALTIME//[!0-9]/}; printf '%s\n' "${us%???}"; }

# ── where this run lives ────────────────────────────────────────────────────

ACCOUNT="" ACCOUNT_HOME="" RUN="" BASE="" RUN_DIR="" STORE_ROOT="" LEGS_DIR=""
LEG="" PEER="" INSTANT_MS=""

account() {
  ACCOUNT=$(id -un)
  if [ -n "${PROOF_LEG_TEST_ACCOUNT_HOME:-}" ]; then
    ACCOUNT_HOME=$PROOF_LEG_TEST_ACCOUNT_HOME
  else
    # From the passwd entry, never $HOME: the legs replace $HOME with a
    # job-local directory, and both must agree on one place.
    # `|| ACCOUNT_HOME=""`: getent exits non-zero for an account with no
    # entry, and without it the pipeline would end the script with no message.
    ACCOUNT_HOME=$(getent passwd "$(id -u)" | cut -d: -f6) || ACCOUNT_HOME=""
    [ -n "$ACCOUNT_HOME" ] || die "the account (uid $(id -u)) has no passwd entry with a home directory, so the legs have no place to meet. The HOST is at fault, not this change."
  fi
  [[ "$ACCOUNT_HOME" =~ ^/[A-Za-z0-9._/@+-]+$ ]] || die "the account home '$ACCOUNT_HOME' is not an absolute path of [A-Za-z0-9._/@+-] characters."
  case "$ACCOUNT_HOME/" in
    */../*|*/./*|*//*) die "the account home '$ACCOUNT_HOME' has an empty, . or .. component." ;;
  esac
  ACCOUNT_HOME=${ACCOUNT_HOME%/}
}

# The run directory's name is two numbers and nothing else, so no input can
# make a path that is not directly under the proof's own directory.
run_paths() {
  [[ "${PROOF_RUN_ID:-}" =~ ^[0-9]{1,20}$ ]] || die "PROOF_RUN_ID '${PROOF_RUN_ID:-}' is not a run id (digits only)."
  [[ "${PROOF_RUN_ATTEMPT:-}" =~ ^[0-9]{1,6}$ ]] || die "PROOF_RUN_ATTEMPT '${PROOF_RUN_ATTEMPT:-}' is not a run attempt (digits only)."
  account
  RUN="$PROOF_RUN_ID-$PROOF_RUN_ATTEMPT"
  BASE="$ACCOUNT_HOME/$PROOF_SUBPATH"
  RUN_DIR="$BASE/$RUN"
  STORE_ROOT="$RUN_DIR/store"
  LEGS_DIR="$RUN_DIR/legs"
}

which_leg() {
  case "${PROOF_LEG:-}" in
    a) LEG=a PEER=b ;;
    b) LEG=b PEER=a ;;
    *) die "PROOF_LEG '${PROOF_LEG:-}' is not a or b." ;;
  esac
}

# A HOME, TMPDIR and CARGO_HOME of the job's own, under $RUNNER_TEMP, which the
# runner empties per job: nothing a leg starts writes a dotfile, a registry or
# a tool into the account's home.
job_local_env() { # persist(0|1)
  if [ -z "${RUNNER_TEMP:-}" ] || [ ! -d "$RUNNER_TEMP" ]; then die "RUNNER_TEMP is not set to a directory."; fi
  mkdir -p -- "$RUNNER_TEMP/home" "$RUNNER_TEMP/tmp" "$RUNNER_TEMP/proof-cargo-home"
  export HOME="$RUNNER_TEMP/home" TMPDIR="$RUNNER_TEMP/tmp" CARGO_HOME="$RUNNER_TEMP/proof-cargo-home"
  if [ "$1" -eq 1 ] && [ -n "${GITHUB_ENV:-}" ]; then
    {
      echo "HOME=$HOME"
      echo "TMPDIR=$TMPDIR"
      echo "CARGO_HOME=$CARGO_HOME"
    } >> "$GITHUB_ENV"
  fi
}

# ── the stale sweep ─────────────────────────────────────────────────────────

# Removes run directories a cancelled run left behind: directories DIRECTLY
# under the proof's own directory, named <digits>-<digits>, older than two
# days, and never this run's. Nothing else is ever touched.
sweep_stale() {
  local d name
  [ -d "$BASE" ] || return 0
  while IFS= read -r -d '' d; do
    name=${d##*/}
    [[ "$name" =~ ^[0-9]+-[0-9]+$ ]] || continue
    [ "$name" != "$RUN" ] || continue
    [ "$d" = "$BASE/$name" ] || continue
    # A sealed entry inside it has no write bit. Another leg may be removing
    # the same directory at this moment, so neither step may fail this one.
    chmod -R u+w -- "$d" 2>/dev/null || true
    rm -rf -- "$d" 2>/dev/null || true
    if [ -e "$d" ]; then log "sweep: could not remove the stale run directory $name"; else log "sweep: removed the stale run directory $name (older than two days)"; fi
  done < <(find "$BASE" -mindepth 1 -maxdepth 1 -type d -mmin "+$STALE_AGE_MIN" -print0 2>/dev/null)
}

# ── meeting the other leg ───────────────────────────────────────────────────

atomic_write() { # file content
  local tmp
  tmp=$(mktemp "${1%/*}/.tmp-XXXXXXXX")
  printf '%s\n' "$2" > "$tmp"
  mv -T -- "$tmp" "$1"
}

# Returns at or after the instant, never before it: `sleep` counts on a
# different clock from the one `date` reads and may return slightly early, so
# the loop reads the clock again and sleeps the remainder until none is left.
sleep_until() { # epoch-ms
  local left
  while :; do
    left=$(($1 - $(now_ms)))
    [ "$left" -gt 0 ] || break
    sleep "$((left / 1000)).$(printf '%03d' $((left % 1000)))"
  done
}

# Both legs write the instant they arrived, wait for the other's, and take the
# LATER of the two plus a fixed offset as the common instant: each computes the
# same number from the same two files, without a clock of their own in it. No
# peer inside the bound is a failure, never a pass.
meet() { # stage wait-seconds offset-seconds
  local stage="$1" wait_s="${PROOF_LEG_TEST_WAIT_S:-$2}" offset_s="${PROOF_LEG_TEST_OFFSET_S:-$3}"
  local mine="$LEGS_DIR/$stage-$LEG" theirs="$LEGS_DIR/$stage-$PEER" deadline a b
  if ! [[ "$wait_s" =~ ^[0-9]{1,5}$ && "$offset_s" =~ ^[0-9]{1,4}$ ]]; then die "the wait '$wait_s' or the offset '$offset_s' is not a number of seconds."; fi
  mkdir -p -- "$LEGS_DIR"
  atomic_write "$mine" "$(now_ms)"
  log "$stage: leg $LEG is here; waiting up to ${wait_s}s for leg $PEER"
  deadline=$(($(date +%s) + wait_s))
  while [ ! -f "$theirs" ]; do
    if [ "$(date +%s)" -ge "$deadline" ]; then
      die "$stage: leg $PEER did not arrive within ${wait_s}s. Two legs must be on the host at once for the run to show anything; this run is INCONCLUSIVE, which is a failure and never a pass."
    fi
    sleep 0.2
  done
  a=$(head -n 1 -- "$mine")
  b=$(head -n 1 -- "$theirs")
  if ! [[ "$a" =~ ^[0-9]{13}$ && "$b" =~ ^[0-9]{13}$ ]]; then die "$stage: an arrival file does not hold an epoch-millisecond instant ('$a', '$b')."; fi
  if [ "$a" -ge "$b" ]; then INSTANT_MS=$((a + offset_s * 1000)); else INSTANT_MS=$((b + offset_s * 1000)); fi
  [ "$(now_ms)" -lt "$INSTANT_MS" ] || die "$stage: the common instant $INSTANT_MS had already passed when leg $LEG computed it, so the legs would not start together. INCONCLUSIVE."
  log "$stage: both legs are here (leg $LEG arrived at $a, leg $PEER at $b); common instant $INSTANT_MS"
  sleep_until "$INSTANT_MS"
}

# ── the entry's file digest ─────────────────────────────────────────────────

# One sha256 over every directory, file and symlink under DIR: type, mode and
# modification time of each, the size and the content sha256 of every regular
# file, and the target of every symlink. The content of ALL files is hashed,
# not only the ones the toolchain's manifests list, so any byte that changes
# anywhere in the entry changes the digest. Access times are not read: using a
# toolchain moves them.
#
# The five listings are chained with `&&`: a brace group returns its LAST
# command's status, so without the chain a listing that failed part-way would
# still be hashed and a digest over a partial listing reported as the entry's.
# Nothing is printed unless every listing succeeded.
entry_digest() { # dir
  local digest
  digest=$(
    set -o pipefail
    cd -- "$1" || exit 1
    {
      find . -type d -printf 'd %m %T@ %p\n' &&
        find . -type l -printf 'l %m %T@ %p -> %l\n' &&
        find . -type f -printf 'f %m %T@ %s %p\n' &&
        find . ! -type d ! -type l ! -type f -printf 'other %y %p\n' &&
        find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum --
    } | LC_ALL=C sort | sha256sum | cut -d' ' -f1
  ) || return 1
  printf '%s\n' "$digest"
}

# ── evidence ────────────────────────────────────────────────────────────────

# A JSON string of printable ASCII: anything else becomes '?', so the document
# always parses and no value can carry a control character.
json_str() { # text
  local s
  s=$(printf '%s' "$1" | LC_ALL=C tr -c '\040-\176' '?')
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  printf '"%s"' "$s"
}
# A non-negative integer, or null when the value is not one.
json_num() { if [[ "$1" =~ ^[0-9]{1,18}$ ]]; then printf '%s' "$((10#$1))"; else printf 'null'; fi; }

# The first line of a command's output that starts with `error`, else its first
# line. awk reads all of its input, so no writer is ever cut off mid-pipe.
first_error_line() { # text
  local line
  line=$(printf '%s\n' "$1" | awk '/^error/ && !seen { print; seen = 1 }')
  if [ -z "$line" ]; then line=$(printf '%s\n' "$1" | awk 'NR == 1'); fi
  printf '%s' "$line"
}

# ── rendezvous ──────────────────────────────────────────────────────────────

cmd_rendezvous() {
  run_paths
  which_leg
  job_local_env 1
  log "leg $LEG of run $RUN on runner '${RUNNER_NAME:-unknown}', host $(uname -n), account $ACCOUNT (home $ACCOUNT_HOME)"
  log "run directory $RUN_DIR; scratch store $STORE_ROOT"
  sweep_stale
  mkdir -p -- "$RUN_DIR"
  meet start "$START_WAIT_S" "$START_OFFSET_S"
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    {
      echo "store-root=$STORE_ROOT"
      echo "run-dir=$RUN_DIR"
      echo "start-instant-ms=$INSTANT_MS"
    } >> "$GITHUB_OUTPUT"
  fi
  log "start: leg $LEG calls the store action now, $(($(now_ms) - INSTANT_MS)) ms after the common instant"
}

# ── use ─────────────────────────────────────────────────────────────────────

declare -A CMD_RC=()
WORK=""

run_cmd() { # name target-dir PATH command...
  local name="$1" target="$2" path="$3" rc=0 out
  shift 3
  out="$WORK/logs/$name.log"
  group "$name: $*"
  (
    cd -- "$WORK/fixture"
    env PATH="$path" CARGO_TARGET_DIR="$target" CARGO_INCREMENTAL=0 CARGO_TERM_COLOR=never CARGO_BUILD_JOBS=2 \
      timeout -k 10 "$COMMAND_TIMEOUT_S" "$@"
  ) > "$out" 2>&1 || rc=$?
  sed -e 's/::/: :/g' -- "$out" | tail -n 30
  endgroup
  case "$name" in
    *_test)
      # A green `cargo test` must show it ran the fixture's one test.
      if [ "$rc" -eq 0 ] && ! grep -Eq '^test result: ok\. 1 passed' -- "$out"; then
        log "$name: exit 0 without 'test result: ok. 1 passed': the fixture's test did not run"
        rc=97
      fi
      ;;
  esac
  CMD_RC[$name]=$rc
  log "$name: exit $rc"
}

cmd_use() {
  local entry bin toolchain proxy_path p name failed=0
  local digest_before digest_after use_started use_ended cargo_path rustc_path
  local write_rc=0 write_out="" entry_inode boot_id json digest_ms
  local -a parts=()
  run_paths
  which_leg
  job_local_env 0
  entry=${PROOF_ENTRY:-} bin=${PROOF_TOOLCHAIN_BIN:-} toolchain=${PROOF_TOOLCHAIN:-}
  [ -d "$entry" ] || die "PROOF_ENTRY '$entry' is not a directory: the store action handed this leg no entry."
  # The entry must be the scratch store's. A leg never touches, measures or
  # writes at the account's real store.
  case "$entry" in
    "$STORE_ROOT/entries/"?*) ;;
    *) die "the entry '$entry' is not under this run's scratch store $STORE_ROOT/entries. Refusing to use it." ;;
  esac
  [ -x "$bin/cargo" ] || die "PROOF_TOOLCHAIN_BIN '$bin' holds no cargo."
  [ -n "$toolchain" ] || die "PROOF_TOOLCHAIN is empty."
  log "leg $LEG on runner '${RUNNER_NAME:-unknown}': role ${PROOF_ROLE:-unknown}, key ${PROOF_KEY:-unknown}"
  log "RUSTUP_HOME handed to this leg: ${RUSTUP_HOME:-unset} (the same sealed entry in both legs, by design); RUSTUP_TOOLCHAIN=${RUSTUP_TOOLCHAIN:-unset}"
  log "private staging directory this leg installed into: ${PROOF_STAGING:-none, it reused what the other leg installed}"
  log "instants: lock_requested_ms=${PROOF_LOCK_REQUESTED_MS:-none} lock_acquired_ms=${PROOF_LOCK_ACQUIRED_MS:-none} install_started_ms=${PROOF_INSTALL_STARTED_MS:-none} install_ended_ms=${PROOF_INSTALL_ENDED_MS:-none}"

  WORK="$RUNNER_TEMP/proof-work"
  rm -rf -- "$WORK"
  mkdir -p -- "$WORK/logs"
  # A copy of the fixture and target directories of this leg's own: never the
  # checkout's, and never anything under the account's home.
  cp -R -- "$HERE/proof-fixture" "$WORK/fixture"

  digest_ms=$(now_ms)
  digest_before=$(entry_digest "$entry") || die "the entry's file digest could not be computed before use."
  digest_ms=$(($(now_ms) - digest_ms))
  [[ "$digest_before" =~ ^[0-9a-f]{64}$ ]] || die "the entry's file digest is not a sha256: '$digest_before'."
  entry_inode=$(stat -c '%d:%i' -- "$entry")
  log "entry $entry [$entry_inode]; file digest before use $digest_before (every file's content hashed, in $digest_ms ms)"

  meet use "$USE_WAIT_S" "$USE_OFFSET_S"

  use_started=$(now_ms)
  cargo_path=$(command -v cargo || true)
  rustc_path=$(command -v rustc || true)
  log "use: started at $use_started; cargo resolves to ${cargo_path:-nothing}, rustc to ${rustc_path:-nothing}"
  # By PATH, as the action left it: the entry's real binaries come first.
  run_cmd path_build "$WORK/target-path" "$PATH" cargo build --offline
  run_cmd path_test "$WORK/target-path" "$PATH" cargo test --offline
  run_cmd path_fmt "$WORK/target-path" "$PATH" cargo fmt --check
  run_cmd path_clippy "$WORK/target-path" "$PATH" cargo clippy --offline --all-targets -- -D warnings
  # Through the entry's own proxy, with RUSTUP_HOME and RUSTUP_TOOLCHAIN as
  # the action exported them. The real binaries are taken OFF this PATH, so
  # the proxy is what resolves the compiler, and a target directory of its
  # own means it compiles the crate instead of finding it built.
  IFS=':' read -ra parts <<<"$PATH"
  proxy_path="$entry/cargo/bin"
  for p in "${parts[@]}"; do
    if [ -n "$p" ] && [ "$p" != "$bin" ] && [ "$p" != "$entry/cargo/bin" ]; then proxy_path+=":$p"; fi
  done
  run_cmd proxy_build "$WORK/target-proxy" "$proxy_path" "$entry/cargo/bin/cargo" build --offline
  run_cmd proxy_test "$WORK/target-proxy" "$proxy_path" "$entry/cargo/bin/cargo" test --offline
  run_cmd proxy_fmt "$WORK/target-proxy" "$proxy_path" "$entry/cargo/bin/cargo" fmt --check
  run_cmd proxy_clippy "$WORK/target-proxy" "$proxy_path" "$entry/cargo/bin/cargo" clippy --offline --all-targets -- -D warnings
  use_ended=$(now_ms)
  log "use: ended at $use_ended ($((use_ended - use_started)) ms)"

  # A write against the entry must fail and change nothing. Its exit code and
  # the first of its output go into the evidence, so the table can show why.
  group "write attempt: rustup component add rust-src against the entry"
  write_out=$(env RUSTUP_HOME="$entry" RUSTUP_TOOLCHAIN="$toolchain" \
    timeout -k 5 "$WRITE_TIMEOUT_S" "$entry/cargo/bin/rustup" component add rust-src 2>&1) || write_rc=$?
  printf '%s\n' "$write_out" | sed -e 's/::/: :/g' | awk 'NR <= 20'
  endgroup
  write_out=$(first_error_line "$write_out")
  log "write attempt: exit $write_rc (${write_out:0:200})"

  digest_after=$(entry_digest "$entry") || die "the entry's file digest could not be computed after use."
  log "file digest after use $digest_after ($( [ "$digest_before" = "$digest_after" ] && echo unchanged || echo CHANGED))"
  boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || true)

  json="{\"schema\":1"
  json+=",\"leg\":$(json_str "$LEG")"
  json+=",\"run\":$(json_str "$RUN")"
  json+=",\"runner_name\":$(json_str "${RUNNER_NAME:-}")"
  json+=",\"hostname\":$(json_str "$(uname -n)")"
  json+=",\"boot_id\":$(json_str "$boot_id")"
  json+=",\"account\":$(json_str "$ACCOUNT")"
  json+=",\"account_home\":$(json_str "$ACCOUNT_HOME")"
  json+=",\"run_dir\":$(json_str "$RUN_DIR")"
  json+=",\"store_root\":$(json_str "$STORE_ROOT")"
  json+=",\"key\":$(json_str "${PROOF_KEY:-}")"
  json+=",\"toolchain\":$(json_str "$toolchain")"
  json+=",\"entry\":$(json_str "$entry")"
  json+=",\"entry_inode\":$(json_str "$entry_inode")"
  json+=",\"toolchain_bin\":$(json_str "$bin")"
  json+=",\"rustup_home\":$(json_str "${RUSTUP_HOME:-}")"
  json+=",\"role\":$(json_str "${PROOF_ROLE:-}")"
  json+=",\"lock_requested_ms\":$(json_num "${PROOF_LOCK_REQUESTED_MS:-}")"
  json+=",\"lock_acquired_ms\":$(json_num "${PROOF_LOCK_ACQUIRED_MS:-}")"
  json+=",\"install_started_ms\":$(json_num "${PROOF_INSTALL_STARTED_MS:-}")"
  json+=",\"install_ended_ms\":$(json_num "${PROOF_INSTALL_ENDED_MS:-}")"
  json+=",\"staging\":$(json_str "${PROOF_STAGING:-}")"
  json+=",\"use_instant_ms\":$(json_num "$INSTANT_MS")"
  json+=",\"use_started_ms\":$(json_num "$use_started")"
  json+=",\"use_ended_ms\":$(json_num "$use_ended")"
  json+=",\"digest_before\":$(json_str "$digest_before")"
  json+=",\"digest_after\":$(json_str "$digest_after")"
  json+=",\"cargo_path\":$(json_str "$cargo_path")"
  json+=",\"rustc_path\":$(json_str "$rustc_path")"
  json+=",\"commands\":{"
  for name in $COMMAND_NAMES; do
    json+="$(json_str "$name"):$(json_num "${CMD_RC[$name]:-}"),"
    if [ "${CMD_RC[$name]:-1}" != 0 ]; then failed=$((failed + 1)); fi
  done
  json="${json%,}}"
  json+=",\"write_rc\":$(json_num "$write_rc")"
  json+=",\"write_output\":$(json_str "${write_out:0:200}")}"
  # The evidence is emitted whatever the outcome, so the verdict's table shows
  # what went wrong; the step's own exit status says whether this leg is green.
  if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "evidence=$json" >> "$GITHUB_OUTPUT"; fi
  log "evidence: $json"

  [ "$failed" -eq 0 ] || die "$failed of the fixture's cargo commands failed on leg $LEG."
  [ "$write_rc" -ne 0 ] || die "rustup component add rust-src SUCCEEDED against the entry on leg $LEG: the entry accepted a write."
  [ "$digest_before" = "$digest_after" ] || die "the entry's file digest changed during leg $LEG's use."
  log "leg $LEG is green: eight cargo commands passed, the write was refused (exit $write_rc) and the entry is unchanged"
}

# ── the control: the old recipe against one shared home ─────────────────────

cmd_control() {
  local home cargo_home rustup init channel="" components="" toolchain="" resolved line item
  local errored=no rename_error=no listed=no first_error="" rc out cargo_bin integrity reproduced lock_fd verify_out
  local -a comps=()
  run_paths
  which_leg
  job_local_env 1
  # ONE rustup home for both control legs, in the run directory and never the
  # account's. Laid out as the store lays out an entry (cargo/ inside it), so
  # the store's own integrity check can judge what the recipe leaves.
  home="$RUN_DIR/control/rustup"
  cargo_home="$home/cargo"
  rustup="$cargo_home/bin/rustup"
  log "control leg $LEG of run $RUN on runner '${RUNNER_NAME:-unknown}', host $(uname -n), account $ACCOUNT"
  log "the shared scratch home: RUSTUP_HOME=$home CARGO_HOME=$cargo_home (never the account's)"
  case "$home" in "$BASE/$RUN/"?*) ;; *) die "the control home '$home' is not under this run's directory." ;; esac
  resolved=$(cd -- "${GITHUB_WORKSPACE:-$PWD}" && bash "$HERE/store.sh" resolve)
  while IFS= read -r line; do
    case "$line" in
      channel=*) channel=${line#channel=} ;;
      components=*) components=${line#components=} ;;
      toolchain=*) toolchain=${line#toolchain=} ;;
    esac
  done <<<"$resolved"
  [ -n "$channel" ] && [ -n "$toolchain" ] || die "store.sh resolve named no channel."
  IFS=',' read -ra comps <<<"$components"
  mkdir -p -- "$RUN_DIR/control"

  # A rustup with NO toolchain, as the incident's hosts had before their first
  # job. Installing rustup itself is not the recipe under test, so it happens
  # once, under a lock, before the legs meet.
  exec {lock_fd}>>"$RUN_DIR/control/bootstrap.lock"
  flock -x -w "$CONTROL_LOCK_WAIT_S" "$lock_fd" || die "control: the bootstrap lock was not free within ${CONTROL_LOCK_WAIT_S}s."
  if [ ! -x "$rustup" ]; then
    init="$RUNNER_TEMP/proof-control/rustup-init"
    mkdir -p -- "${init%/*}"
    bash "$HERE/store.sh" fetch-init --dest "$init" || die "control: the pinned rustup-init could not be fetched (store.sh fetch-init exited $?), so the shared scratch home has no rustup and the old recipe was not run."
    group "control: rustup-init with no toolchain into the shared scratch home"
    # `|| rc=$?`: under set -e and pipefail a failing installer would end the
    # leg at this line, with no error line and the group left open.
    rc=0
    env -u RUSTUP_TOOLCHAIN RUSTUP_HOME="$home" CARGO_HOME="$cargo_home" \
      timeout -k 10 "$CONTROL_BOOTSTRAP_TIMEOUT_S" "$init" -y --no-modify-path --profile minimal --default-toolchain none 2>&1 | sed -e 's/::/: :/g' || rc=$?
    endgroup
    [ "$rc" -eq 0 ] || die "control: rustup-init failed (exit $rc) installing rustup into the shared scratch home $home, so the old recipe was not run."
    [ -x "$rustup" ] || die "control: rustup-init left no rustup at $rustup."
  fi
  exec {lock_fd}>&-

  meet control-start "$START_WAIT_S" "$START_OFFSET_S"

  # The old recipe, as coord's `Ensure Rust toolchain` step ran it on
  # 2026-12-12: `rustup default`, then one `rustup component add` per
  # component, with nothing serialising the two legs.
  run_old() { # rustup arguments...
    rc=0
    out=$(env -u RUSTUP_TOOLCHAIN RUSTUP_HOME="$home" CARGO_HOME="$cargo_home" \
      timeout -k 10 "$CONTROL_COMMAND_TIMEOUT_S" "$rustup" "$@" 2>&1) || rc=$?
    group "control: rustup $* (exit $rc)"
    printf '%s\n' "$out" | sed -e 's/::/: :/g' | tail -n 30
    endgroup
    # The incident's own error: rustup could not rename a file another rustup
    # had moved or removed under it.
    case "$out" in *"could not rename"*) rename_error=yes ;; esac
    if [ "$rc" -ne 0 ]; then
      errored=yes
      if [ -z "$first_error" ]; then
        case "$rc" in
          124 | 137) first_error="rustup $* did not return within ${CONTROL_COMMAND_TIMEOUT_S}s and was stopped" ;;
          *) first_error="rustup $* exited $rc: $(first_error_line "$out")" ;;
        esac
      fi
    fi
  }
  run_old default "$channel"
  for item in "${comps[@]}"; do
    [ -n "$item" ] || continue
    run_old component add "$item"
  done

  # Judge only once the other leg has finished writing too.
  atomic_write "$LEGS_DIR/control-done-$LEG" "$(now_ms)"
  rc=0
  for _ in $(seq 1 $((${PROOF_LEG_TEST_WAIT_S:-$START_WAIT_S} * 5))); do
    if [ -f "$LEGS_DIR/control-done-$PEER" ]; then rc=1; break; fi
    sleep 0.2
  done
  [ "$rc" -eq 1 ] || log "control: leg $PEER did not finish in time; judging the home while it may still be written"

  if [ -e "$home/toolchains/$toolchain/bin/cargo" ]; then cargo_bin=present; else cargo_bin=absent; fi
  # store.sh verify exits 1 for a damaged home and 3 when it could not judge
  # one (a probe stopped or not started). Only the first is the fault.
  rc=0
  verify_out=$(bash "$HERE/store.sh" verify --rustup-home "$home" --channel "$channel" --components "$components" 2>&1) || rc=$?
  case "$rc" in
    0) integrity=verified ;;
    3) integrity=unknown ;;
    *) integrity=refused ;;
  esac
  log "control: the store's integrity check says: $verify_out"
  # The fault is reproduced only when this leg saw the incident's own
  # signature. That is rustup's rename error, in any state of the home; or a
  # home that CLAIMS the toolchain (its lib/rustlib/components lists a cargo-
  # component) while bin/cargo is absent or the store's check refuses it.
  # A home that never got the toolchain has no bin/cargo and is refused too,
  # and that is not the incident: so a rustup command that failed for another
  # reason (no network, stopped at its bound) in a home that lists no cargo
  # component, or that left a listed toolchain sound, is errored=yes and
  # fault_reproduced=no.
  if grep -q '^cargo-' -- "$home/toolchains/$toolchain/lib/rustlib/components" 2>/dev/null; then listed=yes; fi
  log "control: the home lists a cargo component for $toolchain: $listed"
  if [ "$rename_error" = yes ] || { [ "$listed" = yes ] && { [ "$cargo_bin" = absent ] || [ "$integrity" = refused ]; }; }; then
    reproduced="yes"
  elif [ "$errored" = yes ]; then
    reproduced="no"
  else
    # One clean attempt shows nothing about the recipe's safety, and neither
    # does a home the check could not judge (integrity=unknown).
    reproduced="not reproduced in this attempt"
  fi
  first_error=${first_error:0:300}
  printf '::notice title=proof-control::%s\n' "$(clean "leg=$LEG runner=${RUNNER_NAME:-unknown} errored=$errored cargo_bin=$cargo_bin integrity=$integrity fault_reproduced=$reproduced first_error=${first_error:-none}")"
  log "control leg $LEG recorded what the old recipe did; it never changes the run's conclusion"
}

# ── cleanup ─────────────────────────────────────────────────────────────────

# Removes exactly <account home>/.cache/qontinui-toolchain-proof/<run id>-<attempt>
# and prints the listing that shows it gone.
cmd_cleanup() {
  run_paths
  # run_paths built RUN_DIR from validated parts; this is the same statement
  # once more, on the final string, before anything is removed.
  [[ "$RUN_DIR" =~ ^/[A-Za-z0-9._/@+-]+/\.cache/qontinui-toolchain-proof/[0-9]+-[0-9]+$ ]] || die "cleanup: '$RUN_DIR' is not a proof run directory. Nothing was removed."
  [ "$RUN_DIR" = "$ACCOUNT_HOME/$PROOF_SUBPATH/$PROOF_RUN_ID-$PROOF_RUN_ATTEMPT" ] || die "cleanup: '$RUN_DIR' is not this run's directory. Nothing was removed."
  if [ -L "$RUN_DIR" ]; then
    die "cleanup: $RUN_DIR is a symlink, which no leg creates. Nothing was removed."
  elif [ -d "$RUN_DIR" ]; then
    log "cleanup: removing $RUN_DIR ($(du -sh -- "$RUN_DIR" 2>/dev/null | cut -f1) on disk)"
    # A sealed entry has no write bit, so rm alone could not remove it.
    chmod -R u+w -- "$RUN_DIR" 2>/dev/null || true
    rm -rf -- "$RUN_DIR"
  else
    log "cleanup: $RUN_DIR does not exist (no leg of this run created it)"
  fi
  log "cleanup: listing of $BASE"
  if [ -d "$BASE" ]; then ls -la -- "$BASE"; else log "cleanup: $BASE does not exist"; fi
  if [ -e "$RUN_DIR" ] || [ -L "$RUN_DIR" ]; then die "cleanup: $RUN_DIR is STILL PRESENT after removal."; fi
  log "cleanup: $RUN_DIR is gone"
}

cmd_sweep() {
  run_paths
  sweep_stale
}

cmd_digest() {
  [ -d "${1:-}" ] || die "digest needs a directory."
  entry_digest "$1" || die "the file digest of '$1' could not be computed: a listing of it failed. No digest was printed."
}

main() {
  local cmd="${1:-}" seam
  [ "$#" -gt 0 ] && shift
  for seam in $SEAMS; do
    if [ -n "${!seam:-}" ] && [ "${GITHUB_ACTIONS:-}" = true ]; then
      die "test seam $seam is set inside a GitHub Actions step. The seams exist for proof-leg-test.sh and a rehearsal by hand; refused."
    fi
  done
  [ "$(uname -s)" = Linux ] || die "the proof is Linux-only and this is $(uname -s)."
  case "$cmd" in
    rendezvous) cmd_rendezvous ;;
    use) cmd_use ;;
    control) cmd_control ;;
    cleanup) cmd_cleanup ;;
    sweep) cmd_sweep ;;
    digest) cmd_digest "$@" ;;
    *) die "usage: proof-leg.sh rendezvous|use|control|cleanup|sweep|digest DIR; see the header of this file." ;;
  esac
}

main "$@"
