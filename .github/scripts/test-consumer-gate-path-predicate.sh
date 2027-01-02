#!/usr/bin/env bash
# Tests the step that decides whether the consumer gate runs at all (`id: gate`
# in runner-consumer-check.yml), run in CI on every PR by the job
# consumer-verdict-annotation-test. It runs the step's own text, cut out of the
# workflow, with a `git` that answers a prepared file list. No network.
#
# The case that matters is the long list. Until 2027-01-02 the step read
# `printf ... | grep -q`: grep stops at the first match, printf can then fail on
# the closed pipe, and pipefail makes the match read as none. The more names
# follow the match, the likelier that is; past about 128 KB it is certain. The
# gate would be skipped and its required context green.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
workflow="$here/../workflows/runner-consumer-check.yml"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# The step's `run: |` block: every line after it that is blank or indented by
# ten spaces or more, with that indentation removed (and a Windows checkout's CR).
awk '
                                    { sub(/\r$/, "") }
  /^      - name: /                 { in_step = 0; in_run = 0 }
  /^        id: gate[[:space:]]*$/  { in_step = 1 }
  in_run && /[^ ]/ && substr($0, 1, 10) != "          " { in_run = 0 }
  in_run                            { sub(/^          /, ""); print }
  in_step && /^        run: \|[[:space:]]*$/ { in_run = 1 }
' "$workflow" > "$tmp/step.sh"
# shellcheck disable=SC2016 # the step's own text, literally
if ! grep -qF 'git diff ' "$tmp/step.sh" ||
   ! grep -qF 'run_gate=$run_gate' "$tmp/step.sh"; then
  echo "FAIL: could not cut the gate step out of $workflow"
  exit 1
fi

# Both options belong to the step. Without `--no-renames` git lists a file moved
# out of `rust/` under its new name only, and without `-z` it quotes a name like
# `rust/src/café.rs`. Either way nothing matches a path of the surface.
mkdir "$tmp/bin"
cat > "$tmp/bin/git" <<'GIT'
#!/usr/bin/env bash
[ "$*" = "diff --no-renames --name-only -z base head" ] || { echo "unexpected: git $*" >&2; exit 64; }
[ -f "$FILE_LIST" ] || exit 128
tr '\n' '\0' < "$FILE_LIST"
GIT
cp -r "$tmp/bin" "$tmp/bin-broken-grep"
printf '#!/usr/bin/env bash\nexit 2\n' > "$tmp/bin-broken-grep/grep"
chmod +x "$tmp/bin/git" "$tmp/bin-broken-grep/git" "$tmp/bin-broken-grep/grep"

fails=0
cases=0

# expect <name> <event> <file list, or a missing path> <run_gate line, or "" when the step must fail> [<bin folder>]
expect() {
  local name="$1" event="$2" list="$3" want="$4" bin="${5:-$tmp/bin}" got rc=0
  cases=$((cases + 1))
  : > "$tmp/output"
  # `bash -e` is what GitHub runs a step with that names no shell.
  PATH="$bin:$PATH" FILE_LIST="$list" EVENT_NAME="$event" BASE_SHA=base HEAD_SHA=head \
    RUNNER_TEMP="$tmp" GITHUB_OUTPUT="$tmp/output" bash -e "$tmp/step.sh" > "$tmp/log" 2>&1 || rc=$?
  got="$(cat "$tmp/output")"
  if [ "$got" != "$want" ] || { [ -n "$want" ] && [ "$rc" -ne 0 ]; } || { [ -z "$want" ] && [ "$rc" -eq 0 ]; }; then
    echo "FAIL $name: rc=$rc, want '$want', got '$got'"
    tail -n 3 "$tmp/log" | cut -c1-200
    fails=$((fails + 1))
    return
  fi
  echo "ok   $name"
}

# The crates are read from Cargo.toml, so that a new member the filter does not
# name fails here.
members="$(sed -n 's/^members *= *\[\(.*\)\].*/\1/p' "$here/../../Cargo.toml" | tr -d '" ' | tr ',' ' ')"
if [ -z "$members" ]; then
  echo "FAIL: could not read the workspace members from Cargo.toml"
  exit 1
fi
member_paths=()
for member in $members; do member_paths+=("$member/src/lib.rs"); done

for path in "${member_paths[@]}" rust/src/café.rs \
            Cargo.toml Cargo.lock .github/workflows/runner-consumer-check.yml; do
  printf '%s\n' README.md "$path" ts/a.ts > "$tmp/one"
  expect "$path runs the gate" pull_request "$tmp/one" run_gate=true
done
printf '%s\n' README.md docs/rust/a.md ts/Cargo.toml Cargo.toml.md Cargo.lock.md rustfmt.toml \
  docs/.github/workflows/runner-consumer-check.yml .github/workflows/runner-consumer-check.yml.md > "$tmp/outside"
: > "$tmp/empty"
# One path of the gate's surface first, then 190 KB of others.
{ echo rust/src/lib.rs; for i in $(seq 1 5000); do echo "ts/generated/some/module/file-$i.ts"; done; } > "$tmp/long"
{ tail -n +2 "$tmp/long"; echo Cargo.lock; } > "$tmp/long-last"

expect "a long list whose first path matches runs it" pull_request "$tmp/long" run_gate=true
expect "a long list whose last path matches runs it" pull_request "$tmp/long-last" run_gate=true
expect "paths that only look like the surface skip it" pull_request "$tmp/outside" run_gate=false
expect "an empty diff skips it" pull_request "$tmp/empty" run_gate=false
expect "a diff that cannot be read fails the step" pull_request "$tmp/missing" ""
expect "a list that cannot be searched fails the step" pull_request "$tmp/outside" "" "$tmp/bin-broken-grep"
expect "a push always runs it" push "$tmp/outside" run_gate=true
expect "a manual run always runs it" workflow_dispatch "$tmp/outside" run_gate=true

if [ "$fails" -ne 0 ]; then
  echo "$fails of $cases cases failed"
  exit 1
fi
echo "all $cases cases passed"
