#!/usr/bin/env python3
"""Tests for proof-verdict.py: one good pair is accepted, and every shape the
verdict exists to refuse is refused AT THE ROW THAT NAMES IT.

A checker that has never been seen to fail proves nothing, so each refusal
case states which rows must read FAIL, and a case passes only when exactly
those rows do (or, for a leg that never reported, when at least those do).

The evidence is written out here as literals. Nothing in this file is produced
by the code under test.

This file runs INSIDE a CI job, so the checker's output is captured and never
echoed raw: its `::notice` line must not become an annotation on the job that
runs these tests.

Standard library only. Run: python3 -I -B proof-verdict-test.py
Mutation runs: PROOF_VERDICT_SUT=<a mutated copy of proof-verdict.py> python3 -I -B <this file>
"""

from __future__ import annotations

import copy
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SUT = os.environ.get("PROOF_VERDICT_SUT") or os.path.join(HERE, "proof-verdict.py")

# The number of cases this file defines. A case that silently stops running
# makes the count differ and the run red.
EXPECTED_CASES = 53

RUN = "9000000001-1"
HOME = "/home/runner"
RUN_DIR = HOME + "/.cache/qontinui-toolchain-proof/" + RUN
STORE = RUN_DIR + "/store"
KEY = "1.95.0-x86_64-unknown-linux-gnu-0c6afc67cf3d8c33"
ENTRY = STORE + "/entries/" + KEY
TOOLCHAIN = "1.95.0-x86_64-unknown-linux-gnu"
BIN = ENTRY + "/toolchains/" + TOOLCHAIN + "/bin"
DIGEST = "5f1d6a0f3b1c4e7a9d2b8c6e4f0a1b3c5d7e9f1a2b4c6d8e0f1a3b5c7d9e1f20"
OTHER_DIGEST = "aa1d6a0f3b1c4e7a9d2b8c6e4f0a1b3c5d7e9f1a2b4c6d8e0f1a3b5c7d9e1f20"
ALL_OK = {
    "path_build": 0,
    "path_test": 0,
    "path_fmt": 0,
    "path_clippy": 0,
    "proxy_build": 0,
    "proxy_test": 0,
    "proxy_fmt": 0,
    "proxy_clippy": 0,
}

# Leg a installed: it asked for the lock at ...000, got it at once, and its
# install ran from ...030 to ...10100. Leg b asked at ...005, while that
# install was running, and got the lock at ...10140, after it ended. Both used
# the entry from about ...40000 to about ...52000.
GOOD_A = {
    "schema": 1,
    "leg": "a",
    "run": RUN,
    "runner_name": "nilan-org-07",
    "hostname": "nilan",
    "boot_id": "3f2b0c1e-7a54-4d0e-9a55-0d4c7e6b1a10",
    "account": "runner",
    "account_home": HOME,
    "run_dir": RUN_DIR,
    "store_root": STORE,
    "key": KEY,
    "toolchain": TOOLCHAIN,
    "entry": ENTRY,
    "entry_inode": "2049:9175042",
    "toolchain_bin": BIN,
    "rustup_home": ENTRY,
    "role": "installed",
    "lock_requested_ms": 1797150000000,
    "lock_acquired_ms": 1797150000020,
    "install_started_ms": 1797150000030,
    "install_ended_ms": 1797150010100,
    "staging": STORE + "/entries/.staging-" + KEY + "-1797150000-Ab12Cd34",
    "use_instant_ms": 1797150040000,
    "use_started_ms": 1797150040003,
    "use_ended_ms": 1797150052400,
    "digest_before": DIGEST,
    "digest_after": DIGEST,
    "cargo_path": BIN + "/cargo",
    "rustc_path": BIN + "/rustc",
    "commands": dict(ALL_OK),
    "write_rc": 1,
    "write_output": "error: component download failed for rust-src: error opening file for download",
}
GOOD_B = {
    "schema": 1,
    "leg": "b",
    "run": RUN,
    "runner_name": "nilan-org-31",
    "hostname": "nilan",
    "boot_id": "3f2b0c1e-7a54-4d0e-9a55-0d4c7e6b1a10",
    "account": "runner",
    "account_home": HOME,
    "run_dir": RUN_DIR,
    "store_root": STORE,
    "key": KEY,
    "toolchain": TOOLCHAIN,
    "entry": ENTRY,
    "entry_inode": "2049:9175042",
    "toolchain_bin": BIN,
    "rustup_home": ENTRY,
    "role": "reused",
    "lock_requested_ms": 1797150000005,
    "lock_acquired_ms": 1797150010140,
    "install_started_ms": None,
    "install_ended_ms": None,
    "staging": "",
    "use_instant_ms": 1797150040000,
    "use_started_ms": 1797150040009,
    "use_ended_ms": 1797150051800,
    "digest_before": DIGEST,
    "digest_after": DIGEST,
    "cargo_path": BIN + "/cargo",
    "rustc_path": BIN + "/rustc",
    "commands": dict(ALL_OK),
    "write_rc": 1,
    "write_output": "error: component download failed for rust-src: error opening file for download",
}

# Every row the checker prints, in order. The good pair must print exactly
# these, all PASS: a row that stops being printed is a check that stopped running.
ROWS = [
    "both legs reported",
    "both leg jobs succeeded",
    "the evidence is from this run",
    "two different runner names",
    "one host",
    "one account",
    "exactly one leg installed",
    "the waiter asked for the lock before the install ended",
    "the waiter got the lock only after the install ended",
    "the use windows overlap",
    "one entry",
    "the entry is inside the scratch store",
    "RUSTUP_HOME is the entry",
    "cargo resolved inside the entry",
    "rustc resolved inside the entry",
    "the entry digest is equal across legs",
    "the entry digest is unchanged by use",
    "the write attempt failed in both legs",
    "every cargo command succeeded in both legs",
]
ASKED = "the waiter asked for the lock before the install ended"
GOT = "the waiter got the lock only after the install ended"


def with_(base: dict, **changes) -> dict:
    """A copy of a literal with some fields replaced; `DROP` removes one."""
    out = copy.deepcopy(base)
    for key, value in changes.items():
        if value is DROP:
            out.pop(key, None)
        else:
            out[key] = value
    return out


DROP = object()
NEWLINE = chr(10)


def moved(base: dict, old: str, new: str) -> dict:
    """A copy of a literal with one path prefix replaced in every path field."""
    out = copy.deepcopy(base)
    for key, value in out.items():
        if isinstance(value, str) and value.startswith(old):
            out[key] = new + value[len(old):]
    return out


def run_sut(a, b, result_a="success", result_b="success", run=RUN):
    """Runs the checker as the workflow does. `a`/`b`: a dict, a raw string, or None (variable unset)."""
    env = {k: v for k, v in os.environ.items() if not k.startswith("PROOF_")}
    for name, value in (("PROOF_EVIDENCE_A", a), ("PROOF_EVIDENCE_B", b)):
        if value is not None:
            env[name] = value if isinstance(value, str) else json.dumps(value)
    for name, value in (("PROOF_RESULT_A", result_a), ("PROOF_RESULT_B", result_b), ("PROOF_RUN", run)):
        if value is not None:
            env[name] = value
    proc = subprocess.run(
        [sys.executable, "-I", "-B", SUT], env=env, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=60
    )
    rows = {}
    for line in proc.stdout.splitlines():
        parts = line.split(" | ")
        if len(parts) == 4 and parts[0] in ("PASS", "FAIL"):
            rows[parts[1]] = parts[0]
    commands = [line for line in proc.stdout.splitlines() + proc.stderr.splitlines() if line.startswith("::")]
    return proc.returncode, rows, commands, proc.stdout + proc.stderr


class Case:
    def __init__(self, name, a, b, fails=(), at_least=False, results=("success", "success"), run=RUN, runners=None):
        self.name, self.a, self.b = name, a, b
        self.fails, self.at_least = set(fails), at_least
        self.results, self.run, self.runners = results, run, runners

    def problems(self) -> tuple[list[str], str]:
        rc, rows, commands, output = run_sut(self.a, self.b, self.results[0], self.results[1], self.run)
        failed = {name for name, result in rows.items() if result == "FAIL"}
        out: list[str] = []
        if list(rows) != ROWS:
            out.append(f"printed rows {list(rows)}, want exactly the {len(ROWS)} known rows in order")
        if len(commands) != 1 or not commands[0].startswith("::notice title=proof-verdict::"):
            out.append(f"want exactly one workflow command, the proof-verdict notice; got {len(commands)}")
        notice = commands[0] if commands else ""
        if self.fails:
            if rc != 1:
                out.append(f"exit {rc}, want 1")
            if "::conclusion=refused " not in notice:
                out.append("the notice does not say conclusion=refused")
            if self.at_least and not self.fails <= failed:
                out.append(f"rows that failed: {sorted(failed)}; want at least {sorted(self.fails)}")
            if not self.at_least and failed != self.fails:
                out.append(f"rows that failed: {sorted(failed)}; want exactly {sorted(self.fails)}")
        else:
            if rc != 0:
                out.append(f"exit {rc}, want 0")
            if failed:
                out.append(f"rows that failed: {sorted(failed)}; want none")
            if "::conclusion=proved " not in notice:
                out.append("the notice does not say conclusion=proved")
        if self.runners is not None and f" runners={self.runners} " not in notice:
            out.append(f"the notice does not carry runners={self.runners}")
        return out, output


ELSEWHERE = "/home/runner/.cache/qontinui-rust-toolchains/v1"
OTHER_KEY_ENTRY = STORE + "/entries/1.95.0-x86_64-unknown-linux-gnu-8c4a5fa334303488"
OLD_RUN = "9000000001-7"

CASES = [
    # ── accepted ────────────────────────────────────────────────────────────
    Case("a good pair is accepted, and the notice names both runners", GOOD_A, GOOD_B, runners="nilan-org-07,nilan-org-31"),
    Case(
        "a good pair with the roles the other way round is accepted",
        with_(GOOD_B, leg="a", runner_name="nilan-org-07"),
        with_(GOOD_A, leg="b", runner_name="nilan-org-31"),
    ),
    Case(
        "a runner name carrying workflow-command text is accepted and cannot start a command",
        with_(GOOD_A, runner_name="evil\n::error::x"),
        GOOD_B,
        runners="evil___error__x,nilan-org-31",
    ),
    # ── the shapes the plan names ───────────────────────────────────────────
    Case("the same runner twice", GOOD_A, with_(GOOD_B, runner_name="nilan-org-07"), {"two different runner names"}),
    Case("two hostnames", GOOD_A, with_(GOOD_B, hostname="nawa"), {"one host"}),
    Case(
        "windows that do not overlap",
        GOOD_A,
        with_(GOOD_B, use_started_ms=1797150052400, use_ended_ms=1797150064000),
        {"the use windows overlap"},
    ),
    Case(
        "two installers",
        GOOD_A,
        with_(GOOD_B, role="installed", install_started_ms=1797150010150, install_ended_ms=1797150020000),
        {"exactly one leg installed", ASKED, GOT},
    ),
    Case(
        "no installer",
        with_(GOOD_A, role="reused", install_started_ms=None, install_ended_ms=None),
        GOOD_B,
        {"exactly one leg installed", ASKED, GOT},
    ),
    Case("a digest changed by use", with_(GOOD_A, digest_after=OTHER_DIGEST), GOOD_B, {"the entry digest is unchanged by use"}),
    Case(
        "cargo resolved outside the entry",
        GOOD_A,
        with_(GOOD_B, cargo_path="/home/runner/.cargo/bin/cargo"),
        {"cargo resolved inside the entry"},
    ),
    Case("a write that succeeded", GOOD_A, with_(GOOD_B, write_rc=0, write_output=""), {"the write attempt failed in both legs"}),
    Case("a missing leg: empty evidence", GOOD_A, "", {"both legs reported"}, at_least=True),
    Case("a missing leg: the variable is not set", None, GOOD_B, {"both legs reported"}, at_least=True),
    # ── the rest of what it must refuse ─────────────────────────────────────
    Case("two boot ids under one hostname", GOOD_A, with_(GOOD_B, boot_id="9d1c0c1e-7a54-4d0e-9a55-0d4c7e6b1a10"), {"one host"}),
    Case("two accounts", GOOD_A, with_(GOOD_B, account="runner-coord-trusted"), {"one account"}),
    Case(
        "rustc resolved outside the entry",
        with_(GOOD_A, rustc_path="/usr/bin/rustc"),
        GOOD_B,
        {"rustc resolved inside the entry"},
    ),
    Case(
        "cargo resolved to the entry's proxy, not its real binary",
        with_(GOOD_A, cargo_path=ENTRY + "/cargo/bin/cargo"),
        GOOD_B,
        {"cargo resolved inside the entry"},
    ),
    Case(
        "digests that differ across legs",
        GOOD_A,
        with_(GOOD_B, digest_before=OTHER_DIGEST, digest_after=OTHER_DIGEST),
        {"the entry digest is equal across legs"},
    ),
    Case(
        "the waiter got the lock before the install ended",
        GOOD_A,
        with_(GOOD_B, lock_acquired_ms=1797150010099),
        {GOT},
    ),
    Case(
        "the waiter asked for the lock after the install ended: not a race",
        GOOD_A,
        with_(GOOD_B, lock_requested_ms=1797150010120),
        {ASKED},
    ),
    Case(
        "the waiter asked at the very instant the install ended: not before it",
        GOOD_A,
        with_(GOOD_B, lock_requested_ms=1797150010100),
        {ASKED},
    ),
    Case(
        "an entry outside the scratch store: the account's real store",
        moved(GOOD_A, STORE, ELSEWHERE) | {"store_root": STORE},
        moved(GOOD_B, STORE, ELSEWHERE) | {"store_root": STORE},
        {"the entry is inside the scratch store"},
    ),
    Case(
        "an entry under a directory that only shares a name prefix with the store's entries",
        moved(GOOD_A, STORE + "/entries/", STORE + "/entries-other/"),
        moved(GOOD_B, STORE + "/entries/", STORE + "/entries-other/"),
        {"the entry is inside the scratch store"},
    ),
    Case(
        "a run directory that is not the proof's own, with its store and entry inside it",
        moved(GOOD_A, RUN_DIR, HOME + "/.cache/qontinui-rust-toolchains/" + RUN),
        moved(GOOD_B, RUN_DIR, HOME + "/.cache/qontinui-rust-toolchains/" + RUN),
        {"the entry is inside the scratch store"},
    ),
    Case(
        "a store root that is not the run directory's",
        moved(GOOD_A, STORE, HOME + "/elsewhere/store"),
        moved(GOOD_B, STORE, HOME + "/elsewhere/store"),
        {"the entry is inside the scratch store"},
    ),
    Case("two entry paths", GOOD_A, moved(GOOD_B, ENTRY, OTHER_KEY_ENTRY), {"one entry"}),
    Case("one entry path, two directories behind it", GOOD_A, with_(GOOD_B, entry_inode="2049:9175999"), {"one entry"}),
    Case("a RUSTUP_HOME that is not the entry", with_(GOOD_A, rustup_home="/home/runner/.rustup"), GOOD_B, {"RUSTUP_HOME is the entry"}),
    Case("a write attempt that timed out", with_(GOOD_A, write_rc=124), GOOD_B, {"the write attempt failed in both legs"}),
    # `timeout -k` kills a command that ignores its first signal and exits 137.
    Case("a write attempt that was killed at its bound", GOOD_A, with_(GOOD_B, write_rc=137), {"the write attempt failed in both legs"}),
    # 125: `timeout` itself failed. 126, 127: the command was not invoked or not
    # found. The sealed tree refused nothing in any of them.
    *[
        Case(f"a write attempt that could not be started (exit {rc})", GOOD_A, with_(GOOD_B, write_rc=rc), {"the write attempt failed in both legs"})
        for rc in (125, 126, 127)
    ],
    # 128 or above: the attempt died of a signal, and refused nothing.
    *[
        Case(f"a write attempt that died of a signal (exit {rc})", GOOD_A, with_(GOOD_B, write_rc=rc), {"the write attempt failed in both legs"})
        for rc in (128, 134, 139)
    ],
    Case("a schema that is the boolean true, not the integer 1", GOOD_A, with_(GOOD_B, schema=True), {"both legs reported"}),
    Case("a schema that is the float 1.0, not the integer 1", GOOD_A, with_(GOOD_B, schema=1.0), {"both legs reported"}),
    Case("a write attempt refused with an ordinary status just below those is accepted", GOOD_A, with_(GOOD_B, write_rc=123)),
    Case(
        "a cargo command that failed",
        GOOD_A,
        with_(GOOD_B, commands=dict(ALL_OK, proxy_clippy=101)),
        {"every cargo command succeeded in both legs"},
    ),
    Case(
        "a cargo command that never ran",
        with_(GOOD_A, commands={k: v for k, v in ALL_OK.items() if k != "path_test"}),
        GOOD_B,
        {"every cargo command succeeded in both legs"},
    ),
    Case(
        "a cargo command whose exit status is the float 0.0, not an integer",
        GOOD_A,
        with_(GOOD_B, commands=dict(ALL_OK, path_build=0.0)),
        {"every cargo command succeeded in both legs"},
    ),
    Case(
        "digests that end in a newline are not sha256, though equal",
        with_(GOOD_A, digest_before=DIGEST + NEWLINE, digest_after=DIGEST + NEWLINE),
        with_(GOOD_B, digest_before=DIGEST + NEWLINE, digest_after=DIGEST + NEWLINE),
        {"the entry digest is equal across legs", "the entry digest is unchanged by use"},
    ),
    Case(
        "a run named with a trailing newline is not a run, though the evidence and its paths say the same",
        moved(with_(GOOD_A, run=RUN + NEWLINE), RUN_DIR, RUN_DIR + NEWLINE),
        moved(with_(GOOD_B, run=RUN + NEWLINE), RUN_DIR, RUN_DIR + NEWLINE),
        {"the evidence is from this run", "the entry is inside the scratch store"},
        run=RUN + NEWLINE,
    ),
    Case("a leg job that failed after it reported", GOOD_A, GOOD_B, {"both leg jobs succeeded"}, results=("success", "failure")),
    Case("a leg job whose result was not given", GOOD_A, GOOD_B, {"both leg jobs succeeded"}, results=(None, "success")),
    Case(
        "evidence from another attempt of the run",
        moved(with_(GOOD_A, run=OLD_RUN), RUN_DIR, HOME + "/.cache/qontinui-toolchain-proof/" + OLD_RUN),
        moved(with_(GOOD_B, run=OLD_RUN), RUN_DIR, HOME + "/.cache/qontinui-toolchain-proof/" + OLD_RUN),
        {"the evidence is from this run"},
    ),
    Case("no run named to judge against", GOOD_A, GOOD_B, {"the evidence is from this run"}, run=None),
    Case("evidence that is not JSON", GOOD_A, '{"schema": 1, "leg": "b"', {"both legs reported"}, at_least=True),
    Case("evidence that is JSON and not an object", "[]", GOOD_B, {"both legs reported"}, at_least=True),
    Case("leg b's evidence in leg a's place", with_(GOOD_B, runner_name="nilan-org-07"), GOOD_B, {"both legs reported"}, at_least=True),
    Case("a missing field", GOOD_A, with_(GOOD_B, use_ended_ms=DROP), {"the use windows overlap"}),
    Case("an instant that is a string, not a number", GOOD_A, with_(GOOD_B, lock_acquired_ms="1797150010140"), {GOT}),
]


def main() -> int:
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    if not os.path.isfile(SUT):
        print(f"FAIL - the checker under test does not exist: {SUT}")
        return 1
    ran = failed = 0
    for case in CASES:
        ran += 1
        problems, output = case.problems()
        if problems:
            failed += 1
            print(f"FAIL - {case.name}")
            for problem in problems:
                print(f"      {problem}")
            for line in output.splitlines()[:40]:
                print("      | " + line.replace("::", ": :"))
        else:
            want = "accepted" if not case.fails else "refused at: " + "; ".join(sorted(case.fails))
            print(f"ok   - {case.name} ({want})")
    print()
    print(f"{ran} cases, {failed} failed")
    if ran != EXPECTED_CASES or len(CASES) != EXPECTED_CASES:
        print(f"FAIL - {ran} cases ran, {len(CASES)} are defined and this file expects {EXPECTED_CASES}: a case stopped running, or EXPECTED_CASES was not updated")
        return 1
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
