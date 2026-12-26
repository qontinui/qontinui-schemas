#!/usr/bin/env bash
# Tests for ci-refresh-source-mtimes.sh, with the real cargo: two checkouts of
# one crate share a target, as two runner registrations share a cache slot.
# No network and no dependencies; everything is under a temp dir.
# Run: bash <this file>
# Mutation runs: CI_REFRESH_SUT=<a mutated copy> bash <this file>
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="${CI_REFRESH_SUT:-$here/ci-refresh-source-mtimes.sh}"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export CARGO_TARGET_DIR="$T/target" CARGO_INCREMENTAL=0

make_checkout() { # name
  local d="$T/$1"
  mkdir -p "$d/src" "$d/tests"
  printf '[package]\nname = "demo"\nversion = "0.1.0"\nedition = "2021"\n[workspace]\n' > "$d/Cargo.toml"
  printf 'fn main() { println!("%s"); }\n' "$1" > "$d/src/main.rs"
  cat > "$d/tests/t.rs" <<'RS'
#[test]
fn t() {
    let out = std::process::Command::new(env!("CARGO_BIN_EXE_demo")).output().unwrap();
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
    println!("dir={}", dir.file_name().unwrap().to_str().unwrap());
    println!("bin={}", String::from_utf8_lossy(&out.stdout).trim());
}
RS
  git -C "$d" init -q
  git -C "$d" add -A
  # A persistent checkout: its files predate the build in the slot.
  find "$d" -path "$d/.git" -prune -o -type f -exec touch -d '2 days ago' {} +
}
ran() { # name -> "dir=<checkout> bin=<checkout>", from the test that executed
  local out
  out=$(cd "$T/$1" && cargo test --offline --test t -- --nocapture 2>&1) || { printf '%s\n' "$out" >&2; return 1; }
  printf '%s\n' "$out" | grep -oE '(dir|bin)=[a-z]+' | sort -r | paste -sd' ' -
}
expect() { # label want got
  if [ "$2" = "$3" ]; then echo "ok   - $1"; else echo "FAIL - $1: want '$2', got '$3'"; exit 1; fi
}

make_checkout alpha
make_checkout beta
expect "alpha builds the shared target" "dir=alpha bin=alpha" "$(ran alpha)"
# The control: without the refresh this harness reproduces the defect.
control="$(ran beta)"
if [ "$control" = "dir=beta bin=beta" ]; then
  echo "FAIL - control: this cargo no longer replays another checkout's build, so"
  echo "       ci-refresh-source-mtimes.sh, its step and this test may be removable"
  exit 1
fi
expect "control: beta replays alpha's build" "dir=alpha bin=alpha" "$control"
bash "$SUT" "$T/beta"
expect "after the refresh beta runs its own code" "dir=beta bin=beta" "$(ran beta)"
mkdir "$T/empty" && git -C "$T/empty" init -q
if bash "$SUT" "$T/empty" >/dev/null 2>&1; then echo "FAIL - a checkout with no tracked files is refused"; exit 1; fi
echo "ok   - a checkout with no tracked files is refused"
