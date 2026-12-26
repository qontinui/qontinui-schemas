#!/usr/bin/env bash
# store.sh -- a keyed, immutable Rust toolchain store for CI jobs that share
# one Unix account. README.md beside this file is the contract; this header is
# the short form.
#
# WHY. On 2026-12-12 five jobs on one host ran `rustup` at the same moment
# against the account's one rustup home. Four rolled back while the fifth was
# installing, and the home was left listing `cargo` as installed with
# `bin/cargo` gone. Rust jobs on those runners failed from 13:35Z until the
# toolchain was repaired by hand later that day (plan
# 2026-12-13-nilan-ci-runners-share-one-rustup-home-so-concurrent-jobs-corrupt-the-toolchain).
# Here no job runs rustup against a home another job can reach.
#
# LAYOUT.
#   <store> = <account home>/.cache/qontinui-rust-toolchains/v1
#     locks/<key>.lock           the flock target; never removed
#     entries/<key>/             a published entry: a complete, read-only rustup
#                                home holding one toolchain, with its own rustup
#                                and proxies under cargo/bin
#     entries/.staging-<key>-<epoch>-<random>   an install in progress, or what
#                                               a killed one left
#     entries/.broken-<key>-<epoch>-<random>    an entry that failed
#                                               verification, moved aside
#     used/<key>                 last-use marker (its mtime)
#   <key> = <channel>-<host triple>-<16 hex of sha256 over channel, host triple,
#           profile, sorted components, sorted targets>
#
# USAGE (bash, Linux only; needs flock, curl, sha256sum, getent, GNU stat).
#   store.sh ensure  [request options] [--store-root DIR] [--lock-wait SECS]
#   store.sh resolve [request options]
#   store.sh verify  --rustup-home DIR [request options]   (exit 1 damaged,
#                                                           3 could not verify)
#   store.sh fetch-init --dest DIR/rustup-init
# Request options: --toolchain-file FILE (default rust-toolchain.toml),
#   --channel C, --components "a, b", --targets "t, u", --profile P.
#   With --channel the toolchain file is NOT read: the request is the options
#   alone. Without it the file supplies the request and a non-empty
#   --components, --targets or --profile replaces that one field.
#
# `fetch-init` downloads the pinned rustup-init to a file named rustup-init,
# checks it against the sha256 literal below and makes it executable; a file
# that differs is removed and never run. It is how a caller that needs the
# installer itself (the proof's control legs) takes this file's pin instead of
# carrying a second one.
#
# `ensure` is what action.yml runs. It prints exactly one line
#   toolchain-store: key=… entry=… role=… lock_wait_ms=… verified_files=… rustc=… cargo=… runner=…
# and the same line once more as a `::notice title=toolchain-store::` workflow
# command. Under GitHub Actions it appends to $GITHUB_ENV, $GITHUB_PATH and
# $GITHUB_OUTPUT; anywhere else it prints what it would have exported.
#
# EXIT STATUS. 0 on success. 1 for a refusal, a failed install, or a tree that
# is damaged. 3 when a tree could NOT BE VERIFIED: its files are all there, and
# `rustc -vV` or `cargo -V` gave no answer of its own. That is: `timeout`
# stopped it at its bound (124), `timeout` itself failed (125), the binary
# could not be invoked (126), `timeout` said it failed to run the command
# (127 with that text), it ended with a status of 128 or above (a death by
# signal), or this machine has no `timeout`. That says nothing about the tree, so an entry is
# left where it is and only this job fails. An entry is moved aside on
# evidence of damage alone: a name that is not a directory, a missing record
# or listed file, an unsafe manifest path, a rustc or cargo with no execute
# bit, or one that was STARTED and exited with a status of its own from 1 to
# 123, or with 127 (the loader's status for a binary it could not load), or
# reported another version.
#
# REQUIRES `timeout` from GNU coreutils or uutils: the split of exit 127 above
# matches the text those two print when they cannot run a command (see `probe`).
# A third implementation may word it differently, and a binary it could not
# start would then read as damage.
#
# TEST SEAMS. store-test.sh sets these; action.yml unsets every one before it
# calls this file, and this file refuses to start when one is set while
# GITHUB_ACTIONS=true.
#   RUST_TOOLCHAIN_STORE_TEST_INSTALLER=<exe>   runs `<exe> <staging dir>
#       <channel> <host triple> <profile> <components> <targets>` in place of
#       the download and rustup-init
#   RUST_TOOLCHAIN_STORE_TEST_INIT_FILE=<file>  copied in place of the
#       rustup-init download; the digest check still applies to it
#   RUST_TOOLCHAIN_STORE_TEST_HOST_TRIPLE=<t>   the host triple, instead of uname
#   RUST_TOOLCHAIN_STORE_TEST_FSTYPE=<name>     the store root's filesystem
#       type, instead of `stat -f`
set -Eeuo pipefail

# The pinned installer. To bump: README.md, "Bumping the rustup-init pin".
# 1.29.3 was published on 2026-11-03 (Last-Modified of both archive objects).
# https://static.rust-lang.org/rustup/archive/1.29.3/x86_64-unknown-linux-gnu/rustup-init.sha256
# https://static.rust-lang.org/rustup/archive/1.29.3/aarch64-unknown-linux-gnu/rustup-init.sha256
readonly RUSTUP_INIT_VERSION="1.29.3"
readonly RUSTUP_INIT_SHA256_X86_64="b1c8cb14e30889e7e2999e6b69e62d9e9b9ffc0f4df8180564d306d9680e6c55"
readonly RUSTUP_INIT_SHA256_AARCH64="9f608c142e0e38a78957d0661ba1dfaf0b6fb37184cfaa4b9a0aa57af6184282"

readonly STORE_SUBPATH=".cache/qontinui-rust-toolchains/v1"
# An entry is evicted when unused for this long. It must exceed the longest a
# job may run, or a running job could lose the entry it verified: GitHub ends a
# self-hosted job at 5 days of execution time
# (https://docs.github.com/en/actions/reference/limits, read 2026-12-13), and
# 30 days is six times that.
readonly EVICT_AGE_DAYS=30
readonly DEFAULT_LOCK_WAIT_SECS=900
# The bound on `rustc -vV` and on `cargo -V`, and the exit status of a call
# whose tree could not be verified (see EXIT STATUS above).
readonly PROBE_TIMEOUT_SECS=60
readonly EXIT_UNVERIFIED=3
readonly ENTRY_MANIFEST="toolchain-store.manifest"
readonly SEAMS="RUST_TOOLCHAIN_STORE_TEST_INSTALLER RUST_TOOLCHAIN_STORE_TEST_INIT_FILE RUST_TOOLCHAIN_STORE_TEST_HOST_TRIPLE RUST_TOOLCHAIN_STORE_TEST_FSTYPE"

# ── output ──────────────────────────────────────────────────────────────────

# No value this script prints may start a workflow command of its own.
clean() { # text
  local s="$1"
  s=${s//$'\r'/ }
  s=${s//$'\n'/ }
  s=${s//::/: :}
  printf '%s' "$s"
}
log() { printf 'rust-toolchain-store: %s\n' "$(clean "$*")"; }
die() {
  printf '::error title=rust-toolchain-store::%s\n' "$(clean "$*")" >&2
  exit 1
}
# A refusal whose cause is the machine, not the change under test.
die_host() {
  printf "::error title=rust-toolchain-store host not provisioned::runner '%s': %s The HOST is at fault, not this change.\n" \
    "$(clean "${RUNNER_NAME:-unknown}")" "$(clean "$*")" >&2
  exit 1
}
# A tree whose probe gave no answer of its own. Nothing was moved or removed.
die_unverified() {
  printf '::error title=rust-toolchain-store could not verify::%s\n' "$(clean "$*")" >&2
  exit "$EXIT_UNVERIFIED"
}
trap 'rc=$?; printf "::error title=rust-toolchain-store::unexpected failure (exit %s) at line %s\n" "$rc" "$LINENO" >&2' ERR

# Milliseconds since the epoch, from bash's own clock (bash 5). Not
# `date +%s%3N`: uutils' date (Ubuntu 26.04, read 2026-12-26 at 0.10.0) drops
# the leading zeros of %3N, so 1.007 s reads as 1700. The separator is a comma
# in some locales, so everything but the digits is removed.
now_ms() { local us=${EPOCHREALTIME//[!0-9]/}; printf '%s\n' "${us%???}"; }

# ── the request ─────────────────────────────────────────────────────────────

OPT_FILE="" OPT_CHANNEL="" OPT_COMPONENTS="" OPT_TARGETS="" OPT_PROFILE=""
OPT_STORE_ROOT="" OPT_LOCK_WAIT="" OPT_RUSTUP_HOME="" OPT_DEST=""
CHANNEL="" PROFILE="" COMPONENTS="" TARGETS="" TRIPLE="" TOOLCHAIN="" KEY=""
F_CHANNEL="" F_PROFILE="" F_COMPONENTS="" F_TARGETS=""

# "clippy, rustfmt" -> LIST="clippy,rustfmt": validated, sorted, unique.
normalize_list() { # label raw
  local label="$1" raw="$2" item
  local -a items=() good=()
  LIST=""
  # `read` below takes one line. A value written one name per line would be cut
  # to its first line and resolve to a narrower request under another key.
  case "$raw" in
    *$'\n'*|*$'\r'*) die "the ${label}s value holds a line break. Write the ${label}s on one line, separated by commas; refused, because only its first line would be read." ;;
  esac
  IFS=$' \t,' read -ra items <<<"$raw" || true
  for item in "${items[@]}"; do
    [ -n "$item" ] || continue
    [[ "$item" =~ ^[a-z0-9][a-z0-9_.-]*$ ]] || die "$label '$item' is not a component or target name ([a-z0-9][a-z0-9_.-]*)."
    good+=("$item")
  done
  if [ "${#good[@]}" -gt 0 ]; then
    LIST=$(printf '%s\n' "${good[@]}" | LC_ALL=C sort -u | paste -sd, -)
  fi
}

# A strict grammar that refuses what it does not parse: comments, the
# [toolchain] header, and one `key = value` per line, where a value is a
# double-quoted string or a single-line array of them.
parse_toolchain_file() { # file
  local file="$1" line n=0 seen_header=0 key value inner elem
  local -a elems=()
  local seen=" "
  # Held in variables so the quotes in them are regex text, not shell quoting.
  local re_string='^"([^"\\]*)"[[:space:]]*(#.*)?$'
  local re_element='^[[:space:]]*"([^"\\]*)"[[:space:]]*$'
  local re_open_array='^\[[^]]*$'
  local re_array='^\[([^]]*)\][[:space:]]*(#.*)?$'
  F_CHANNEL="" F_PROFILE="" F_COMPONENTS="" F_TARGETS=""
  [ -f "$file" ] || die "toolchain file '$file' does not exist. Pass the action's channel input, or its toolchain-file input."
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line=${line%$'\r'}
    if [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]]; then continue; fi
    if [[ "$line" =~ ^\[toolchain\][[:space:]]*(#.*)?$ ]]; then
      [ "$seen_header" -eq 0 ] || die "$file:$n: a second [toolchain] header."
      seen_header=1
      continue
    fi
    if [[ "$line" =~ ^[[:space:]]*\[ ]]; then
      die "$file:$n: only the [toolchain] table is read; refused: $line"
    fi
    [[ "$line" =~ ^([a-z]+)[[:space:]]*=[[:space:]]*(.*)$ ]] || die "$file:$n: not a 'key = value' line; refused: $line"
    key=${BASH_REMATCH[1]}
    value=${BASH_REMATCH[2]}
    [ "$seen_header" -eq 1 ] || die "$file:$n: '$key' comes before the [toolchain] header."
    case "$seen" in *" $key "*) die "$file:$n: '$key' is set twice." ;; esac
    seen+="$key "
    case "$key" in
      channel|profile)
        [[ "$value" =~ $re_string ]] || die "$file:$n: '$key' must be one double-quoted string; refused: $line"
        if [ "$key" = channel ]; then F_CHANNEL=${BASH_REMATCH[1]}; else F_PROFILE=${BASH_REMATCH[1]}; fi
        ;;
      components|targets)
        if [[ "$value" =~ $re_open_array ]]; then
          die "$file:$n: '$key' is a multi-line array; this grammar reads single-line arrays only. Put it on one line, or pass the action's $key input."
        fi
        [[ "$value" =~ $re_array ]] || die "$file:$n: '$key' must be a single-line array of double-quoted strings; refused: $line"
        inner=${BASH_REMATCH[1]}
        elems=()
        if [[ "$inner" =~ [^[:space:]] ]]; then
          IFS=',' read -ra elems <<<"$inner" || true
        fi
        value=""
        for elem in "${elems[@]}"; do
          if [[ "$elem" =~ ^[[:space:]]*$ ]]; then
            die "$file:$n: '$key' has an empty array element; refused: $line"
          fi
          [[ "$elem" =~ $re_element ]] || die "$file:$n: '$key' holds something other than a double-quoted string; refused: $line"
          value+="${BASH_REMATCH[1]},"
        done
        if [ "$key" = components ]; then F_COMPONENTS=$value; else F_TARGETS=$value; fi
        ;;
      *)
        die "$file:$n: unknown key '$key'. This grammar reads channel, components, targets and profile."
        ;;
    esac
  done < "$file"
  [ "$seen_header" -eq 1 ] || die "$file: no [toolchain] header."
  [ -n "$F_CHANNEL" ] || die "$file: no channel."
}

host_triple() {
  if [ -n "${RUST_TOOLCHAIN_STORE_TEST_HOST_TRIPLE:-}" ]; then
    TRIPLE=$RUST_TOOLCHAIN_STORE_TEST_HOST_TRIPLE
    return 0
  fi
  local os arch
  os=$(uname -s)
  arch=$(uname -m)
  [ "$os" = Linux ] || die_host "the toolchain store is Linux-only and this is $os."
  case "$arch" in
    x86_64) TRIPLE=x86_64-unknown-linux-gnu ;;
    aarch64|arm64) TRIPLE=aarch64-unknown-linux-gnu ;;
    *) die_host "no rustup-init digest is pinned for architecture '$arch'." ;;
  esac
}

resolve_request() {
  local raw_components raw_targets
  if [ -n "$OPT_CHANNEL" ]; then
    # Explicit channel: the request is the options alone. A caller that pins
    # its compiler this way must not have a file a pull request can edit
    # change the request.
    CHANNEL=$OPT_CHANNEL
    PROFILE=$OPT_PROFILE
    raw_components=$OPT_COMPONENTS
    raw_targets=$OPT_TARGETS
  else
    parse_toolchain_file "${OPT_FILE:-rust-toolchain.toml}"
    CHANNEL=$F_CHANNEL
    PROFILE=${OPT_PROFILE:-$F_PROFILE}
    raw_components=${OPT_COMPONENTS:-$F_COMPONENTS}
    raw_targets=${OPT_TARGETS:-$F_TARGETS}
  fi
  PROFILE=${PROFILE:-minimal}
  # An immutable entry cannot be named by a name that moves. `stable`, `beta`,
  # an undated `nightly` and a two-part `1.95` all move.
  if ! [[ "$CHANNEL" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ || "$CHANNEL" =~ ^(nightly|beta)-[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
    die "channel '$CHANNEL' is refused: a moving name cannot identify an immutable entry. Pin a full version (1.95.0, 1.96.0-beta.2) or a dated channel (nightly-2026-12-01)."
  fi
  case "$PROFILE" in
    minimal|default|complete) ;;
    *) die "profile '$PROFILE' is not one of minimal, default, complete." ;;
  esac
  normalize_list component "$raw_components"
  COMPONENTS=$LIST
  normalize_list target "$raw_targets"
  TARGETS=$LIST
  host_triple
  [[ "$TRIPLE" =~ ^[a-z0-9_]+(-[a-z0-9_]+)+$ ]] || die "host triple '$TRIPLE' is not a triple."
  TOOLCHAIN="$CHANNEL-$TRIPLE"
  local digest
  digest=$(printf 'channel=%s\nhost=%s\nprofile=%s\ncomponents=%s\ntargets=%s\n' \
    "$CHANNEL" "$TRIPLE" "$PROFILE" "$COMPONENTS" "$TARGETS" | sha256sum | cut -c1-16)
  [[ "$digest" =~ ^[0-9a-f]{16}$ ]] || die "sha256sum produced no digest for the key."
  KEY="$TOOLCHAIN-$digest"
}

# ── verification ────────────────────────────────────────────────────────────

VERIFY_WHY="" VERIFIED_FILES=0 RUSTC_VERSION="" CARGO_VERSION=""
LISTED_COMPONENTS=()

# rustup records `clippy` as clippy-preview-<triple>, `rustfmt` as
# rustfmt-preview-<triple> and `rust-src` with no triple (read from a 1.95.0
# install, 2026-12-13), so a requested name matches any of those spellings.
component_listed() { # name
  local name="$1" base c
  base=${name%-preview}
  for c in "${LISTED_COMPONENTS[@]}"; do
    case "$c" in
      "$base"|"$base-$TRIPLE"|"$base-preview"|"$base-preview-$TRIPLE") return 0 ;;
    esac
  done
  return 1
}

# A target is exactly its rust-std component; no other spelling counts. A loop
# and not `printf | grep -q`: under pipefail a grep that matched and left
# early could give the writer SIGPIPE, and a listed target would read as
# missing.
target_listed() { # target
  local c
  for c in "${LISTED_COMPONENTS[@]}"; do
    if [ "$c" = "rust-std-$1" ]; then return 0; fi
  done
  return 1
}

version_matches_channel() { # reported-version
  case "$CHANNEL" in
    nightly-*) [[ "$1" == *-nightly ]] ;;
    beta-*) [[ "$1" == *-beta* ]] ;;
    *) [ "$1" = "$CHANNEL" ] ;;
  esac
}

# Reads the toolchain's own records. lib/rustlib/components names the installed
# components and lib/rustlib/manifest-<component> lists that component's files
# relative to the toolchain root. Every listed file must exist, every requested
# component and target must be listed, and rustc and cargo must run and report
# the channel. Never exits, so it is safe under `if` and `||`. Returns, with
# VERIFY_WHY set:
#   1  the tree is DAMAGED: something a record names is absent, a record is
#      unreadable or unsafe, or rustc or cargo ran and failed or reported
#      another version;
#   2  the tree could NOT BE VERIFIED: every record and file is there, and a
#      probe gave no answer of its own (see probe). The tree may be sound.
verify_home() { # rustup-home published(0|1)
  local home="$1" published="$2" root comps c want line rel manifest version
  local -a wanted=() requested=()
  VERIFY_WHY="" VERIFIED_FILES=0 RUSTC_VERSION="" CARGO_VERSION=""
  LISTED_COMPONENTS=()
  root="$home/toolchains/$TOOLCHAIN"
  if [ ! -d "$root" ]; then VERIFY_WHY="no toolchain directory $root"; return 1; fi
  comps="$root/lib/rustlib/components"
  if [ ! -s "$comps" ]; then VERIFY_WHY="lib/rustlib/components is missing or empty"; return 1; fi
  mapfile -t LISTED_COMPONENTS < "$comps"
  wanted=(rustc cargo rust-std)
  if [ -n "$COMPONENTS" ]; then IFS=',' read -ra requested <<<"$COMPONENTS"; wanted+=("${requested[@]}"); fi
  for want in "${wanted[@]}"; do
    if ! component_listed "$want"; then
      VERIFY_WHY="component '$want' is not listed in lib/rustlib/components"
      return 1
    fi
  done
  if [ -n "$TARGETS" ]; then
    IFS=',' read -ra requested <<<"$TARGETS"
    for want in "${requested[@]}"; do
      if ! target_listed "$want"; then
        VERIFY_WHY="target '$want' was requested and its component rust-std-$want is not listed in lib/rustlib/components"
        return 1
      fi
    done
  fi
  for c in "${LISTED_COMPONENTS[@]}"; do
    [ -n "$c" ] || continue
    if ! [[ "$c" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]]; then VERIFY_WHY="lib/rustlib/components holds an unreadable name"; return 1; fi
    manifest="$root/lib/rustlib/manifest-$c"
    if [ ! -f "$manifest" ]; then VERIFY_WHY="$c is listed in lib/rustlib/components and has no manifest-$c"; return 1; fi
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in
        '') continue ;;
        file:*|dir:*) rel=${line#*:} ;;
        *) VERIFY_WHY="manifest-$c holds a line that is neither file: nor dir:"; return 1 ;;
      esac
      case "/$rel/" in
        *//*|*/../*|*/./*) VERIFY_WHY="manifest-$c holds an unsafe path"; return 1 ;;
      esac
      case "$line" in
        file:*)
          if [ ! -f "$root/$rel" ]; then VERIFY_WHY="$c: $line is listed in its manifest and absent from the toolchain"; return 1; fi
          VERIFIED_FILES=$((VERIFIED_FILES + 1))
          ;;
        dir:*)
          if [ ! -d "$root/$rel" ]; then VERIFY_WHY="$c: $line is listed in its manifest and absent from the toolchain"; return 1; fi
          ;;
      esac
    done < "$manifest"
  done
  if [ "$VERIFIED_FILES" -eq 0 ]; then VERIFY_WHY="the manifests list no file"; return 1; fi
  if [ ! -x "$home/cargo/bin/rustup" ]; then VERIFY_WHY="the entry's own cargo/bin/rustup is missing"; return 1; fi
  if [ "$published" -eq 1 ]; then
    # The record written at publish time must name this key: an entry is only
    # ever the tree that was verified and sealed under its own name.
    if ! grep -Fqx -- "key=$KEY" "$home/$ENTRY_MANIFEST" 2>/dev/null; then
      VERIFY_WHY="$ENTRY_MANIFEST is missing or names another key"
      return 1
    fi
  fi
  # Every check on what is on disk comes before the first probe, so a tree
  # that reaches a probe is one whose files are all present.
  for want in rustc cargo; do
    if [ ! -x "$root/bin/$want" ]; then VERIFY_WHY="bin/$want is not an executable file"; return 1; fi
  done
  probe "rustc -vV" "$root/bin/rustc" -vV || return "$?"
  # A here-string and an awk that reads all of it: no writer to cut off. The
  # release line is searched for, so lines printed before it do not matter.
  version=$(awk '/^release: / && !seen { sub(/^release: /, ""); print; seen = 1 }' <<<"$PROBE_OUT")
  if ! version_matches_channel "$version"; then VERIFY_WHY="rustc reports release '$version', not channel $CHANNEL"; return 1; fi
  RUSTC_VERSION=$version
  probe "cargo -V" "$root/bin/cargo" -V || return "$?"
  # cargo's own line, wherever it is: the capture holds stderr too, and a
  # warning or a loader message printed first is not a version.
  version=$(awk '$1 == "cargo" && !seen { print $2; seen = 1 }' <<<"$PROBE_OUT")
  if ! version_matches_channel "$version"; then VERIFY_WHY="cargo reports version '$version', not channel $CHANNEL"; return 1; fi
  CARGO_VERSION=$version
  return 0
}

# Runs one of the toolchain's binaries under a time bound, its output in
# PROBE_OUT. Returns 0 when it exited 0. Otherwise VERIFY_WHY is set and the
# status says which kind of failure it was:
#   1  it was STARTED and exited with a status of its own: 1 to 123, or 127
#      without `timeout`'s own could-not-start text. A binary that was
#      started and exits 127 is taken to be at fault on disk; a stand-in that
#      exits 127 itself is the case tested. That is evidence about the tree.
#   2  it gave no answer of its own. `timeout` stopped it at the bound (124);
#      `timeout` itself failed (125); the binary was found and could not be
#      invoked (126); `timeout` printed its could-not-start text (127: the
#      file, its interpreter or its loader was not found); it ended with a status
#      of 128 or above (128 plus a signal's number is a death by that signal:
#      137 is SIGKILL, which is also what an out-of-memory kill gives, and an
#      abort or a segmentation fault is in this arm too, whatever caused it);
#      or this machine has no `timeout`. None of those is
#      taken as evidence about the tree, because acting on it would take the
#      entry from jobs still building from it.
#
# LC_ALL=C for the probe, so `timeout`'s own message is the text matched below
# whatever locale the job runs in. Two implementations word it differently:
#   GNU coreutils 9.4 (read 2026-12-13), exit 126 or 127:
#     "timeout: failed to run command '<path>': <reason>"
#   uutils coreutils 0.10.0, the `timeout` of Ubuntu 26.04 and so of GitHub's
#   ubuntu-latest (read 2026-12-26), exit 126 or 127:
#     "timeout: failed to execute process: <reason>"
PROBE_OUT=""
probe() { # label command...
  local label="$1" rc=0
  shift
  if ! command -v timeout >/dev/null 2>&1; then
    VERIFY_WHY="$label was not run: this machine has no 'timeout'"
    return 2
  fi
  PROBE_OUT=$(LC_ALL=C timeout -k 5 "$PROBE_TIMEOUT_SECS" "$@" 2>&1) || rc=$?
  case "$rc" in
    0) return 0 ;;
    124) VERIFY_WHY="$label was stopped at its ${PROBE_TIMEOUT_SECS}s bound (exit 124)"; return 2 ;;
    125|126) VERIFY_WHY="$label could not be started (exit $rc): ${PROBE_OUT:0:300}"; return 2 ;;
    127)
      case $'\n'"$PROBE_OUT" in
        *$'\n''timeout: failed to run command '* | *$'\n''timeout: failed to execute process: '*) VERIFY_WHY="$label could not be started (exit 127): ${PROBE_OUT:0:300}"; return 2 ;;
      esac
      VERIFY_WHY="$label was started and could not load or run (exit 127): ${PROBE_OUT:0:300}"
      return 1
      ;;
  esac
  if [ "$rc" -ge 128 ]; then VERIFY_WHY="$label ended with exit $rc, which is 128 or above: a death by signal, not an answer of its own"; return 2; fi
  VERIFY_WHY="$label ran and failed (exit $rc): ${PROBE_OUT:0:300}"
  return 1
}

# ── the store ───────────────────────────────────────────────────────────────

STORE="" ENTRIES="" LOCKS="" USED="" ENTRY="" LOCK_FILE="" LOCK_FD=""
LOCK_DEADLINE_S=0 LOCK_WAIT_MS=0 LOCK_REQUESTED_MS="" LOCK_ACQUIRED_MS=""
INSTALL_STARTED_MS="" INSTALL_ENDED_MS="" STAGING="" STAGING_USED="" ROLE=""

account_home() {
  # From the passwd entry, never $HOME: jobs replace $HOME with a job-local
  # directory, and the store must be the one place every job of the account
  # agrees on.
  local home
  # `|| home=""`: getent exits non-zero for an account with no entry, and
  # without it the pipeline would end the script before the message below.
  home=$(getent passwd "$(id -u)" | cut -d: -f6) || home=""
  [ -n "$home" ] || die_host "the account (uid $(id -u)) has no passwd entry with a home directory."
  ACCOUNT_HOME=$home
}

check_store_root() { # root
  local root="$1" probe fstype
  [[ "$root" =~ ^/[A-Za-z0-9._/@+-]+$ ]] || die "store root '$root' must be an absolute path of [A-Za-z0-9._/@+-] characters."
  case "$root/" in
    */../*|*/./*|*//*) die "store root '$root' has an empty, . or .. component." ;;
  esac
  # The host's job-started hook applies its disk policy to every
  # <home>/.cache/<x>-ci, so a toolchain store must never be one.
  if [[ "$root/" =~ /\.cache/[^/]*-ci/ ]]; then
    die "store root '$root' sits under a .cache/<name>-ci directory, which the host's job-started hook cleans. Choose a name that does not end in -ci."
  fi
  probe=$root
  while [ ! -e "$probe" ]; do
    probe=${probe%/*}
    [ -n "$probe" ] || probe=/
  done
  if [ -n "${RUST_TOOLCHAIN_STORE_TEST_FSTYPE:-}" ]; then
    fstype=$RUST_TOOLCHAIN_STORE_TEST_FSTYPE
  else
    fstype=$(stat -f -c %T -- "$probe" 2>/dev/null) || fstype=""
  fi
  # flock does not exclude across hosts on a network filesystem, and several
  # give no atomic rename.
  case "$fstype" in
    '') die_host "the filesystem type of '$probe' cannot be read, so whether a lock holds there is UNKNOWN." ;;
    nfs|nfs4|cifs|smb|smb2|smb3|smbfs|v9fs|9p|afs|ceph|coda|ncp|ncpfs|lustre|gfs|gfs2|ocfs2|gpfs|panfs|acfs|snfs|vxfs|fuse|fuseblk|vboxsf|vmhgfs|prl_fs)
      die_host "store root '$root' is on a '$fstype' filesystem, where flock and rename do not give the guarantees the store rests on. Give the account a home on a local disk."
      ;;
  esac
}

# The one removal door: a single path component directly under entries/.
remove_under_entries() { # path
  local p="$1" name
  name=${p##*/}
  case "$name" in ''|.|..) log "REFUSED to remove '$p'"; return 1 ;; esac
  if [ "$p" != "$ENTRIES/$name" ]; then log "REFUSED to remove '$p' (not directly under $ENTRIES)"; return 1; fi
  if [ -L "$p" ]; then
    rm -f -- "$p"
    return
  fi
  chmod -R u+w -- "$p" 2>/dev/null || true
  rm -rf -- "$p"
}

open_lock() { # file -> LOCK_FD
  # A symlinked lock would lock a file outside the store: unlink it.
  if [ -L "$1" ]; then rm -f -- "$1"; fi
  exec {LOCK_FD}>>"$1"
}

# Bounded by LOCK_DEADLINE_S. The lock is held by this shell and inherited by
# its children, so it is free only when every writer has exited.
take_lock() { # -s | -x
  local mode="$1" t0 remaining rc=0
  t0=$(now_ms)
  remaining=$((LOCK_DEADLINE_S - $(date +%s)))
  [ "$remaining" -ge 0 ] || remaining=0
  flock "$mode" -w "$remaining" "$LOCK_FD" || rc=$?
  LOCK_WAIT_MS=$((LOCK_WAIT_MS + $(now_ms) - t0))
  if [ "$rc" -ne 0 ]; then
    local holder
    holder=$(head -n 1 -- "$LOCK_FILE" 2>/dev/null) || holder=""
    die "waited ${LOCK_WAIT_MS} ms for the lock on $KEY and did not get it ($LOCK_FILE). Last installer to hold it: ${holder:-not recorded}. An install that is still running holds the lock until every process of it has exited."
  fi
  [ "$LOCK_FILE" -ef "/proc/self/fd/$LOCK_FD" ] || die "the lock file $LOCK_FILE was replaced while it was being taken."
  LOCK_ACQUIRED_MS=$(now_ms)
}

release_lock() {
  if [ -n "$LOCK_FD" ]; then exec {LOCK_FD}>&-; fi
  LOCK_FD=""
}

fetch_rustup_init() { # destination
  local dest="$1" sha url
  case "$TRIPLE" in
    x86_64-unknown-linux-gnu) sha=$RUSTUP_INIT_SHA256_X86_64 ;;
    aarch64-unknown-linux-gnu) sha=$RUSTUP_INIT_SHA256_AARCH64 ;;
    *) die_host "no rustup-init digest is pinned for host '$TRIPLE'." ;;
  esac
  url="https://static.rust-lang.org/rustup/archive/$RUSTUP_INIT_VERSION/$TRIPLE/rustup-init"
  if [ -n "${RUST_TOOLCHAIN_STORE_TEST_INIT_FILE:-}" ]; then
    cp -- "$RUST_TOOLCHAIN_STORE_TEST_INIT_FILE" "$dest"
  else
    local rc=0
    curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 \
      --connect-timeout 10 --max-time 120 \
      --retry 5 --retry-delay 5 --retry-max-time 180 --retry-all-errors \
      -o "$dest" "$url" || rc=$?
    [ "$rc" -eq 0 ] || die "rustup-init $RUSTUP_INIT_VERSION could not be downloaded (curl exit $rc from $url). Nothing was published; re-run the job."
  fi
  # Checked before the file is made executable, so a file that differs never runs.
  if ! printf '%s  %s\n' "$sha" "$dest" | sha256sum -c --status -; then
    rm -f -- "$dest"
    die "rustup-init $RUSTUP_INIT_VERSION for $TRIPLE does not match its pinned sha256 $sha. It was not run and nothing was published."
  fi
  chmod u+x -- "$dest"
}

# Runs an installer with every `::` in what it prints broken up, as
# proof-leg.sh does, so no line of its output can start a workflow command.
# Its two streams come out as one. The status is the installer's (pipefail).
neutralised() { "$@" 2>&1 | sed -e 's/::/: :/g'; }

install_into_staging() {
  if [ -n "${RUST_TOOLCHAIN_STORE_TEST_INSTALLER:-}" ]; then
    local seam_rc=0
    neutralised "$RUST_TOOLCHAIN_STORE_TEST_INSTALLER" "$STAGING" "$CHANNEL" "$TRIPLE" "$PROFILE" "$COMPONENTS" "$TARGETS" || seam_rc=$?
    [ "$seam_rc" -eq 0 ] || die "the stand-in installer exited $seam_rc. Nothing was published."
    return 0
  fi
  # The file must be NAMED rustup-init: the binary picks its role from its own
  # name and answers "unknown proxy name" under any other (read 2026-12-13).
  local init="$STAGING/rustup-init" item
  local -a args=(-y --no-modify-path --profile "$PROFILE" --default-toolchain "$CHANNEL") items=()
  fetch_rustup_init "$init"
  if [ -n "$COMPONENTS" ]; then
    IFS=',' read -ra items <<<"$COMPONENTS"
    for item in "${items[@]}"; do args+=(--component "$item"); done
  fi
  if [ -n "$TARGETS" ]; then
    IFS=',' read -ra items <<<"$TARGETS"
    for item in "${items[@]}"; do args+=(--target "$item"); done
  fi
  # Both homes are inside the staging directory, so this is the only rustup
  # write the store ever makes and nothing else can reach it. Under -y,
  # rustup-init prints "cannot install while Rust is installed" when another
  # rustup is on PATH and "$HOME differs from euid-obtained home directory"
  # when the job replaced $HOME; it continues past both (read 2026-12-13).
  if [ "${GITHUB_ACTIONS:-}" = true ]; then echo "::group::rustup-init $RUSTUP_INIT_VERSION ${args[*]}"; fi
  local rc=0
  (
    cd "$STAGING"
    neutralised env -u RUSTUP_TOOLCHAIN RUSTUP_HOME="$STAGING" CARGO_HOME="$STAGING/cargo" "$init" "${args[@]}"
  ) || rc=$?
  if [ "${GITHUB_ACTIONS:-}" = true ]; then echo "::endgroup::"; fi
  [ "$rc" -eq 0 ] || die "rustup-init exited $rc installing $CHANNEL for $TRIPLE. Nothing was published; re-run the job."
  rm -f -- "$init"
}

write_entry_manifest() { # dir
  {
    echo "key=$KEY"
    echo "channel=$CHANNEL"
    echo "host=$TRIPLE"
    echo "profile=$PROFILE"
    echo "components=$COMPONENTS"
    echo "targets=$TARGETS"
    echo "rustup_init_version=$RUSTUP_INIT_VERSION"
    echo "verified_files=$VERIFIED_FILES"
    echo "rustc=$RUSTC_VERSION"
    echo "cargo=$CARGO_VERSION"
    echo "installed_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "installed_by=$(clean "${RUNNER_NAME:-none}")"
  } > "$1/$ENTRY_MANIFEST"
}

# Removes what an install that never published left behind. Runs only while
# this shell holds the key's exclusive lock, so no live install owns them.
remove_staging_leftovers() {
  local d
  for d in "$ENTRIES"/.staging-"$KEY"-*; do
    [ -e "$d" ] || [ -L "$d" ] || continue
    if remove_under_entries "$d"; then log "removed a leftover staging directory: ${d##*/}"; fi
  done
}

install_and_publish() {
  local stamp
  stamp=$(date +%s)
  if [ -e "$ENTRY" ] || [ -L "$ENTRY" ]; then
    # A damaged entry is renamed aside. It is never edited in place. The
    # caller comes here only on evidence of damage (verify_home returned 1, or
    # the name is not a directory): jobs that verified this entry earlier may
    # still be building from it, and a probe that gave no answer is no reason
    # to take it from them.
    local aside why="$VERIFY_WHY"
    # A name that is not a directory was never verified, so VERIFY_WHY is
    # empty or left from an earlier look: say what was actually seen.
    if [ ! -d "$ENTRY" ]; then why="entries/$KEY is not a directory"; fi
    aside=$(mktemp -u "$ENTRIES/.broken-$KEY-$stamp-XXXXXXXX")
    mv -T -- "$ENTRY" "$aside"
    log "entry failed verification ($why): moved aside to ${aside##*/}"
  fi
  remove_staging_leftovers
  STAGING=$(mktemp -d "$ENTRIES/.staging-$KEY-$stamp-XXXXXXXX")
  STAGING_USED=$STAGING
  # mktemp makes it 0700. An entry holds nothing private, and whoever reads the
  # host back should be able to list it.
  chmod 755 -- "$STAGING"
  INSTALL_STARTED_MS=$(now_ms)
  log "installing $TOOLCHAIN (profile $PROFILE; components ${COMPONENTS:-none}; targets ${TARGETS:-none}) into ${STAGING##*/}"
  install_into_staging
  local vrc=0
  verify_home "$STAGING" 0 || vrc=$?
  case "$vrc" in
    0) ;;
    2) die_unverified "could not verify the fresh install of $KEY: $VERIFY_WHY. Nothing was published; re-run the job." ;;
    *) die "the fresh install of $KEY failed verification: $VERIFY_WHY. Nothing was published." ;;
  esac
  write_entry_manifest "$STAGING"
  # Sealed before it is published, so no instant exists at which entries/<key>
  # is writable.
  chmod -R a-w -- "$STAGING"
  # Both names are in entries/, so publication is one rename.
  mv -T -- "$STAGING" "$ENTRY"
  STAGING=""
  INSTALL_ENDED_MS=$(now_ms)
  ROLE=installed
}

# Under each key's lock, taken without waiting, delete entries, broken entries
# and staging directories unused for EVICT_AGE_DAYS. Best effort: nothing here
# fails the job.
evict() {
  local cutoff d name key stamp efd lockf
  cutoff=$(($(date +%s) - EVICT_AGE_DAYS * 86400))
  for d in "$ENTRIES"/* "$ENTRIES"/.broken-* "$ENTRIES"/.staging-*; do
    [ -e "$d" ] || [ -L "$d" ] || continue
    name=${d##*/}
    stamp=""
    if [[ "$name" =~ ^\.(broken|staging)-(.+-[0-9a-f]{16})-([0-9]+)-[A-Za-z0-9]+$ ]]; then
      key=${BASH_REMATCH[2]}
      stamp=${BASH_REMATCH[3]}
    elif [[ "$name" =~ ^[A-Za-z0-9.]+(-[A-Za-z0-9_.]+)+-[0-9a-f]{16}$ ]]; then
      key=$name
    else
      log "evict: kept ${name} (not a name the store writes)"
      continue
    fi
    lockf="$LOCKS/$key.lock"
    if [ -L "$lockf" ]; then rm -f -- "$lockf"; fi
    if ! exec {efd}>>"$lockf"; then continue; fi
    if flock -n -x "$efd"; then
      # Read under the lock: a job that used the entry a moment ago has
      # already touched its marker.
      if [ -z "$stamp" ]; then
        stamp=$(stat -c %Y -- "$USED/$key" 2>/dev/null) || stamp=$(stat -c %Y -- "$d" 2>/dev/null) || stamp=""
      fi
      if [[ "$stamp" =~ ^[0-9]+$ ]] && [ "$stamp" -lt "$cutoff" ]; then
        if remove_under_entries "$d"; then
          if [ "$key" = "$name" ]; then rm -f -- "$USED/$key"; fi
          log "evict: removed $name (unused for more than $EVICT_AGE_DAYS days)"
        else
          log "evict: could not remove $name"
        fi
      fi
    elif [ "$key" = "$name" ] && [ "$key" != "$KEY" ]; then
      log "evict: kept $name (its lock is held)"
    fi
    exec {efd}>&-
  done
}

hand_over() {
  local entry="$ENTRY" bin="$ENTRY/toolchains/$TOOLCHAIN/bin" runner line job_cargo_bin
  runner=${RUNNER_NAME:-none}
  runner=${runner//[^A-Za-z0-9._-]/_}
  # The job's own CARGO_HOME is left alone: its registry, its build caches and
  # the tools it installs stay where they are.
  job_cargo_bin="${CARGO_HOME:-${HOME:-$ACCOUNT_HOME}/.cargo}/bin"
  if [ -n "${GITHUB_ENV:-}" ]; then
    {
      echo "RUSTUP_HOME=$entry"
      echo "RUSTUP_TOOLCHAIN=$TOOLCHAIN"
    } >> "$GITHUB_ENV"
  else
    echo "would export: RUSTUP_HOME=$entry"
    echo "would export: RUSTUP_TOOLCHAIN=$TOOLCHAIN"
  fi
  # $GITHUB_PATH prepends, so the LAST line written comes first on PATH: the
  # entry's real binaries, then the entry's own rustup and proxies, then the
  # job's cargo bin. `cargo`, `rustc`, `cargo-fmt` and `cargo-clippy` are real
  # binaries, and any proxy something still calls resolves into this entry.
  if [ -n "${GITHUB_PATH:-}" ]; then
    {
      echo "$job_cargo_bin"
      echo "$entry/cargo/bin"
      echo "$bin"
    } >> "$GITHUB_PATH"
  else
    echo "would prepend to PATH: $bin:$entry/cargo/bin:$job_cargo_bin"
  fi
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    {
      echo "entry=$entry"
      echo "toolchain-bin=$bin"
      echo "role=$ROLE"
      echo "key=$KEY"
      echo "lock-wait-ms=$LOCK_WAIT_MS"
      echo "toolchain=$TOOLCHAIN"
      echo "verified-files=$VERIFIED_FILES"
      echo "lock-requested-ms=$LOCK_REQUESTED_MS"
      echo "lock-acquired-ms=$LOCK_ACQUIRED_MS"
      echo "install-started-ms=$INSTALL_STARTED_MS"
      echo "install-ended-ms=$INSTALL_ENDED_MS"
      echo "staging=$STAGING_USED"
    } >> "$GITHUB_OUTPUT"
  fi
  echo "toolchain-store-timing: lock_requested_ms=$LOCK_REQUESTED_MS lock_acquired_ms=$LOCK_ACQUIRED_MS install_started_ms=${INSTALL_STARTED_MS:-none} install_ended_ms=${INSTALL_ENDED_MS:-none} staging=${STAGING_USED:-none}"
  line="toolchain-store: key=$KEY entry=$entry role=$ROLE lock_wait_ms=$LOCK_WAIT_MS verified_files=$VERIFIED_FILES rustc=$RUSTC_VERSION cargo=$CARGO_VERSION runner=$runner"
  # The evidence line, once as a log line and once as an annotation. The
  # annotation is what a reader of the check run sees: a log tail is too short
  # to hold a line printed this early in a long job.
  echo "$line"
  echo "::notice title=toolchain-store::$line"
}

# Verifies the published entry and decides what this job may do with it.
# Returns 0 when it verifies and 1 when it is damaged, which only the holder of
# the exclusive lock acts on. When it could not be verified the job ends here,
# with the entry untouched: a probe that was stopped or could not start says
# nothing about the entry.
entry_verifies() {
  local vrc=0
  verify_home "$ENTRY" 1 || vrc=$?
  case "$vrc" in
    0) return 0 ;;
    2) die_unverified "could not verify the entry; it was left in place. Key $KEY: $VERIFY_WHY. That is a fact about this machine at this moment, not about the entry, so the entry was neither moved aside nor replaced. Re-run the job." ;;
    *) return 1 ;;
  esac
}

cmd_ensure() {
  local tool wait_s
  for tool in flock curl sha256sum getent stat mktemp; do
    command -v "$tool" >/dev/null 2>&1 || die_host "it lacks '$tool' (flock is util-linux)."
  done
  resolve_request
  account_home
  STORE=${OPT_STORE_ROOT:-$ACCOUNT_HOME/$STORE_SUBPATH}
  STORE=${STORE%/}
  check_store_root "$STORE"
  wait_s=${OPT_LOCK_WAIT:-$DEFAULT_LOCK_WAIT_SECS}
  [[ "$wait_s" =~ ^[0-9]{1,6}$ ]] || die "lock wait '$wait_s' is not a number of seconds."
  ENTRIES="$STORE/entries" LOCKS="$STORE/locks" USED="$STORE/used"
  mkdir -p -- "$ENTRIES" "$LOCKS" "$USED"
  ENTRY="$ENTRIES/$KEY"
  LOCK_FILE="$LOCKS/$KEY.lock"
  LOCK_DEADLINE_S=$(($(date +%s) + wait_s))

  # Shared lock, verify, use.
  open_lock "$LOCK_FILE"
  LOCK_REQUESTED_MS=$(now_ms)
  take_lock -s
  if [ -d "$ENTRY" ] && entry_verifies; then
    ROLE=reused
    touch -- "$USED/$KEY"
  fi
  release_lock

  if [ -z "$ROLE" ]; then
    # Otherwise the exclusive lock, and a second look: an entry another job
    # published while this one waited is reused.
    open_lock "$LOCK_FILE"
    take_lock -x
    if [ -d "$ENTRY" ] && entry_verifies; then
      ROLE=reused
    else
      printf 'pid=%s runner=%s run=%s job=%s since=%s\n' "$$" "$(clean "${RUNNER_NAME:-none}")" \
        "${GITHUB_RUN_ID:-none}" "$(clean "${GITHUB_JOB:-none}")" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$LOCK_FILE"
      install_and_publish
      # A job reads a toolchain only from entries/<key>, after verifying it.
      # The same rule as above: an entry that could not be verified ends the
      # job and stays; one that is damaged ends the job too, and the next job
      # moves it aside.
      if ! entry_verifies; then
        die "the entry just published for $KEY does not verify: $VERIFY_WHY."
      fi
    fi
    touch -- "$USED/$KEY"
    release_lock
  fi

  evict
  hand_over
}

cmd_resolve() {
  resolve_request
  echo "channel=$CHANNEL"
  echo "profile=$PROFILE"
  echo "components=$COMPONENTS"
  echo "targets=$TARGETS"
  echo "host=$TRIPLE"
  echo "toolchain=$TOOLCHAIN"
  echo "key=$KEY"
}

cmd_verify() {
  [ -n "$OPT_RUSTUP_HOME" ] || die "verify needs --rustup-home."
  resolve_request
  local vrc=0
  verify_home "$OPT_RUSTUP_HOME" 0 || vrc=$?
  case "$vrc" in
    0) echo "verified: $OPT_RUSTUP_HOME holds $TOOLCHAIN ($VERIFIED_FILES files; rustc $RUSTC_VERSION; cargo $CARGO_VERSION)" ;;
    2) die_unverified "could not verify $OPT_RUSTUP_HOME: $VERIFY_WHY. Whether it holds a complete $TOOLCHAIN is UNKNOWN." ;;
    *) die "refused: $OPT_RUSTUP_HOME does not hold a complete $TOOLCHAIN: $VERIFY_WHY." ;;
  esac
}

cmd_fetch_init() {
  local tool
  [ -n "$OPT_DEST" ] || die "fetch-init needs --dest."
  # The binary picks its role from its own name, so the file must have it.
  [ "${OPT_DEST##*/}" = rustup-init ] || die "fetch-init --dest must name a file called rustup-init; got '$OPT_DEST'."
  [ -d "$(dirname -- "$OPT_DEST")" ] || die "fetch-init: the directory of '$OPT_DEST' does not exist."
  for tool in curl sha256sum; do
    command -v "$tool" >/dev/null 2>&1 || die_host "it lacks '$tool'."
  done
  host_triple
  fetch_rustup_init "$OPT_DEST"
  echo "rustup-init $RUSTUP_INIT_VERSION for $TRIPLE is at $OPT_DEST (sha256 matches the pin)"
}

cleanup() {
  # A staging directory this process created and did not publish. The lock is
  # still held here (the fd closes when the shell exits), so it is ours.
  if [ -n "$STAGING" ] && [ -n "$ENTRIES" ] && [ -e "$STAGING" ]; then
    remove_under_entries "$STAGING" || true
  fi
}

main() {
  local cmd="${1:-}" seam
  [ "$#" -gt 0 ] && shift
  for seam in $SEAMS; do
    if [ -n "${!seam:-}" ] && [ "${GITHUB_ACTIONS:-}" = true ]; then
      die "test seam $seam is set inside a GitHub Actions step. The seams exist for store-test.sh alone; refused."
    fi
  done
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --toolchain-file) OPT_FILE="${2-}"; shift 2 || die "$1 needs a value." ;;
      --channel) OPT_CHANNEL="${2-}"; shift 2 || die "$1 needs a value." ;;
      --components) OPT_COMPONENTS="${2-}"; shift 2 || die "$1 needs a value." ;;
      --targets) OPT_TARGETS="${2-}"; shift 2 || die "$1 needs a value." ;;
      --profile) OPT_PROFILE="${2-}"; shift 2 || die "$1 needs a value." ;;
      --store-root) OPT_STORE_ROOT="${2-}"; shift 2 || die "$1 needs a value." ;;
      --lock-wait) OPT_LOCK_WAIT="${2-}"; shift 2 || die "$1 needs a value." ;;
      --rustup-home) OPT_RUSTUP_HOME="${2-}"; shift 2 || die "$1 needs a value." ;;
      --dest) OPT_DEST="${2-}"; shift 2 || die "$1 needs a value." ;;
      *) die "unknown argument '$1'." ;;
    esac
  done
  case "$cmd" in
    ensure) trap cleanup EXIT; cmd_ensure ;;
    resolve) cmd_resolve ;;
    verify) cmd_verify ;;
    fetch-init) cmd_fetch_init ;;
    *) die "usage: store.sh ensure|resolve|verify|fetch-init [options]; see the header of this file." ;;
  esac
}

main "$@"
