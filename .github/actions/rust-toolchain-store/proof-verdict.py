#!/usr/bin/env python3
"""Judge one run of the toolchain store's two-runner proof.

The workflow `Rust toolchain store proof` runs two legs at once on two runners
of one host. Each leg (proof-leg.sh) emits one JSON document of evidence. This
script reads both and decides whether the run DEMONSTRATED that two jobs at
once, as one Unix account on one host, raced a real first install and then
used one sealed entry together without either changing it.

A run that did not demonstrate it is refused, whatever the reason: a leg that
never reported, two legs on one runner, two hosts, no race, windows that do not
overlap. Missing or ill-typed evidence fails the row that needs it. Nothing
here passes by default.

Input, all from the environment (the workflow passes job outputs this way):
  PROOF_EVIDENCE_A, PROOF_EVIDENCE_B   each leg's evidence document
  PROOF_RESULT_A, PROOF_RESULT_B       each leg job's result (`needs.<job>.result`)
  PROOF_RUN                            `<run id>-<run attempt>` of THIS run

Output: one table row per check, `PASS | <check> | <leg-a> | <leg-b>` or
`FAIL | ...`, then exactly one `::notice title=proof-verdict::` line carrying
`conclusion=proved` or `conclusion=refused`, both runner names, the roles and
the use windows. Exit 0 only when every row passed.

Standard library only. Run: python3 -I -B proof-verdict.py
Tests: proof-verdict-test.py, beside this file.
"""

from __future__ import annotations

import json
import os
import posixpath
import re
import sys

PROOF_SUBPATH = ".cache/qontinui-toolchain-proof"
# The eight cargo commands a leg runs: four by PATH, four through the entry's proxy.
COMMANDS = (
    "path_build",
    "path_test",
    "path_fmt",
    "path_clippy",
    "proxy_build",
    "proxy_test",
    "proxy_fmt",
    "proxy_clippy",
)
# Both are used with fullmatch: `$` would also match before a trailing newline.
HEX64 = re.compile(r"[0-9a-f]{64}")
RUN_RE = re.compile(r"[0-9]+-[0-9]+")
# Exit statuses of a write attempt that the sealed tree did not refuse, because
# the attempt gave no answer of its own. `timeout -k` exits 124 when it had to
# end the command; 125 when `timeout` itself failed; 126 and 127 when the
# command could not be invoked or was not found. 128 or above is a death by
# signal (137 when `timeout` had to kill it, 134 an abort, 139 a segmentation
# fault), the same line store.sh draws for its probes. The write did not
# succeed, but nothing was shown to REFUSE it either.
NO_ANSWER = (124, 125, 126, 127)
SIGNAL_FLOOR = 128


def no_answer(rc: int) -> bool:
    return rc in NO_ANSWER or rc >= SIGNAL_FLOOR


class Missing(Exception):
    """Evidence a check needs is absent or of the wrong type."""


def load(label: str, raw: str | None) -> tuple[dict | None, str]:
    """One leg's evidence document, or None with the reason."""
    if raw is None or not raw.strip():
        return None, f"leg-{label} emitted no evidence (the job failed, was skipped, or never ran)"
    try:
        data = json.loads(raw)
    except ValueError:
        return None, f"leg-{label}'s evidence is not JSON"
    if not isinstance(data, dict):
        return None, f"leg-{label}'s evidence is not a JSON object"
    return data, ""


def text(leg: dict | None, label: str, key: str) -> str:
    if leg is None:
        raise Missing(f"leg-{label} has no evidence")
    value = leg.get(key)
    if not isinstance(value, str) or not value:
        raise Missing(f"leg-{label}.{key} is missing or not a non-empty string")
    return value


def number(leg: dict | None, label: str, key: str) -> int:
    if leg is None:
        raise Missing(f"leg-{label} has no evidence")
    value = leg.get(key)
    # bool is an int in Python; an instant is never true or false.
    if isinstance(value, bool) or not isinstance(value, int) or value < 0:
        raise Missing(f"leg-{label}.{key} is missing or not a non-negative integer")
    return value


def path(leg: dict | None, label: str, key: str) -> str:
    value = text(leg, label, key)
    if not value.startswith("/") or posixpath.normpath(value) != value:
        raise Missing(f"leg-{label}.{key} is not a normalised absolute path")
    return value


def inside(child: str, parent: str) -> bool:
    """True when `child` is strictly under `parent`: a component boundary, never a bare prefix."""
    return child.startswith(parent.rstrip("/") + "/")


def shown(value: object) -> str:
    """A value as a table cell: one line, no workflow command, bounded."""
    s = re.sub(r"[\x00-\x1f\x7f]", " ", str(value)).replace("::", ": :").replace("|", "/")
    return s if len(s) <= 70 else s[:33] + "..." + s[-34:]


def safe_name(value: object) -> str:
    """A value inside the annotation: a plain token that cannot end or start a command."""
    return re.sub(r"[^A-Za-z0-9._-]", "_", str(value))[:64] or "unknown"


class Verdict:
    def __init__(self, a: dict | None, b: dict | None, env: dict[str, str]):
        self.a, self.b, self.env = a, b, env
        self.rows: list[tuple[bool, str, str, str]] = []

    def row(self, name: str, check) -> None:
        """Run one check. Missing evidence is a FAIL of this row, never a pass."""
        try:
            ok, cell_a, cell_b = check()
        except Missing as exc:
            ok, cell_a, cell_b = False, f"UNKNOWN: {exc}", ""
        self.rows.append((bool(ok), name, shown(cell_a), shown(cell_b)))

    def both(self, getter, key: str):
        return getter(self.a, "a", key), getter(self.b, "b", key)

    def installer_and_waiter(self) -> tuple[dict, str, dict, str]:
        role_a, role_b = self.both(text, "role")
        if (role_a, role_b) == ("installed", "reused"):
            return self.a, "a", self.b, "b"
        if (role_a, role_b) == ("reused", "installed"):
            return self.b, "b", self.a, "a"
        raise Missing(f"no single installer to order against (roles {role_a}, {role_b})")

    # ── the checks ──────────────────────────────────────────────────────────

    def reported(self, problem_a: str, problem_b: str):
        cells = []
        ok = True
        for leg, label, problem in ((self.a, "a", problem_a), (self.b, "b", problem_b)):
            if leg is None:
                ok = False
                cells.append(problem)
            # Exactly the integer 1: True and 1.0 both compare equal to it.
            elif type(leg.get("schema")) is not int or leg.get("schema") != 1 or leg.get("leg") != label:
                ok = False
                cells.append(f"schema {leg.get('schema')!r}, leg {leg.get('leg')!r}: not leg-{label}'s schema-1 evidence")
            else:
                cells.append("evidence, schema 1")
        return ok, cells[0], cells[1]

    def jobs_succeeded(self):
        res_a, res_b = self.env.get("PROOF_RESULT_A", ""), self.env.get("PROOF_RESULT_B", "")
        return res_a == "success" and res_b == "success", res_a or "not given", res_b or "not given"

    def this_run(self):
        expected = self.env.get("PROOF_RUN", "")
        if not RUN_RE.fullmatch(expected):
            raise Missing("PROOF_RUN does not name this run as <run id>-<attempt>")
        run_a, run_b = self.both(text, "run")
        return run_a == expected and run_b == expected, run_a, f"{run_b} (this run is {expected})"

    def two_runners(self):
        name_a, name_b = self.both(text, "runner_name")
        return name_a != name_b, name_a, name_b

    def one_host(self):
        host_a, host_b = self.both(text, "hostname")
        boot_a, boot_b = self.both(text, "boot_id")
        return host_a == host_b and boot_a == boot_b, f"{host_a} boot {boot_a}", f"{host_b} boot {boot_b}"

    def one_account(self):
        acct_a, acct_b = self.both(text, "account")
        home_a, home_b = self.both(path, "account_home")
        return acct_a == acct_b and home_a == home_b, f"{acct_a} ({home_a})", f"{acct_b} ({home_b})"

    def one_installer(self):
        role_a, role_b = self.both(text, "role")
        return sorted((role_a, role_b)) == ["installed", "reused"], role_a, role_b

    def waiter_asked_before(self):
        inst, il, wait, wl = self.installer_and_waiter()
        ended = number(inst, il, "install_ended_ms")
        asked = number(wait, wl, "lock_requested_ms")
        return asked < ended, f"leg-{il} install ended {ended}", f"leg-{wl} asked {asked}"

    def waiter_got_after(self):
        # Sound with >=: the installer records install_ended_ms after the
        # rename that publishes the entry and BEFORE it releases the key's
        # lock, and the waiter records lock_acquired_ms after flock returned,
        # which is after that release. Both read one host's clock (the
        # "one host" row), so the waiter's instant cannot precede the
        # installer's unless the two did not exclude each other.
        inst, il, wait, wl = self.installer_and_waiter()
        ended = number(inst, il, "install_ended_ms")
        got = number(wait, wl, "lock_acquired_ms")
        return got >= ended, f"leg-{il} install ended {ended}", f"leg-{wl} got the lock {got}"

    def windows_overlap(self):
        start_a, start_b = self.both(number, "use_started_ms")
        end_a, end_b = self.both(number, "use_ended_ms")
        ok = start_a < end_a and start_b < end_b and max(start_a, start_b) < min(end_a, end_b)
        return ok, f"{start_a}..{end_a}", f"{start_b}..{end_b}"

    def one_entry(self):
        entry_a, entry_b = self.both(path, "entry")
        inode_a, inode_b = self.both(text, "entry_inode")
        return entry_a == entry_b and inode_a == inode_b, f"{entry_a} [{inode_a}]", f"{entry_b} [{inode_b}]"

    def in_scratch_store(self):
        cells = []
        ok = True
        for leg, label in ((self.a, "a"), (self.b, "b")):
            home, run = path(leg, label, "account_home"), text(leg, label, "run")
            run_dir, store = path(leg, label, "run_dir"), path(leg, label, "store_root")
            entry = path(leg, label, "entry")
            if not RUN_RE.fullmatch(run):
                raise Missing(f"leg-{label}.run is not <run id>-<attempt>")
            good = (
                run_dir == f"{home}/{PROOF_SUBPATH}/{run}"
                and store == f"{run_dir}/store"
                and inside(entry, f"{store}/entries")
            )
            ok = ok and good
            cells.append(entry if good else f"{entry} is not under {home}/{PROOF_SUBPATH}/{run}/store/entries")
        return ok, cells[0], cells[1]

    def rustup_home_is_entry(self):
        home_a, home_b = self.both(path, "rustup_home")
        entry_a, entry_b = self.both(path, "entry")
        return home_a == entry_a and home_b == entry_b, home_a, home_b

    def resolved_in_entry(self, key: str):
        def check():
            cells = []
            ok = True
            for leg, label in ((self.a, "a"), (self.b, "b")):
                where = path(leg, label, key)
                # The entry's REAL binaries, under toolchains/: a proxy under
                # the entry's cargo/bin would be inside the entry too, and is
                # not what "real binaries first on PATH" hands a job.
                ok = ok and inside(where, path(leg, label, "entry") + "/toolchains")
                cells.append(where)
            return ok, cells[0], cells[1]

        return check

    def digest_equal(self):
        dig_a, dig_b = self.both(text, "digest_before")
        if not (HEX64.fullmatch(dig_a) and HEX64.fullmatch(dig_b)):
            raise Missing("digest_before is not a sha256 in both legs")
        return dig_a == dig_b, dig_a, dig_b

    def digest_unchanged(self):
        cells = []
        ok = True
        for leg, label in ((self.a, "a"), (self.b, "b")):
            before, after = text(leg, label, "digest_before"), text(leg, label, "digest_after")
            if not (HEX64.fullmatch(before) and HEX64.fullmatch(after)):
                raise Missing(f"leg-{label}'s digests are not sha256")
            ok = ok and before == after
            cells.append("unchanged" if before == after else f"{before[:16]} became {after[:16]}")
        return ok, cells[0], cells[1]

    def write_failed(self):
        rc_a, rc_b = self.both(number, "write_rc")
        ok = all(rc != 0 and not no_answer(rc) for rc in (rc_a, rc_b))
        return ok, self.write_cell(self.a, rc_a), self.write_cell(self.b, rc_b)

    @staticmethod
    def write_cell(leg: dict, rc: int) -> str:
        why = leg.get("write_output")
        tail = f": {why}" if isinstance(why, str) and why else ""
        if rc == 0:
            return "exit 0: the write SUCCEEDED"
        if no_answer(rc):
            return f"exit {rc}: stopped, killed or not started, so whether the entry refuses a write is UNKNOWN"
        return f"exit {rc}{tail}"

    def commands_succeeded(self):
        cells = []
        ok = True
        for leg, label in ((self.a, "a"), (self.b, "b")):
            if leg is None:
                raise Missing(f"leg-{label} has no evidence")
            commands = leg.get("commands")
            if not isinstance(commands, dict) or sorted(commands) != sorted(COMMANDS):
                raise Missing(f"leg-{label}.commands does not hold exactly the {len(COMMANDS)} cargo commands")
            # An exit status is an int and nothing else: True, False and 0.0
            # all compare equal to an int in Python and are none of them one.
            bad = [f"{name}={commands[name]!r}" for name in COMMANDS if type(commands[name]) is not int or commands[name] != 0]
            ok = ok and not bad
            cells.append(", ".join(bad) if bad else f"{len(COMMANDS)} commands, all exit 0")
        return ok, cells[0], cells[1]

    # ── the annotation ──────────────────────────────────────────────────────

    def field(self, leg: dict | None, key: str) -> str:
        value = None if leg is None else leg.get(key)
        return "unknown" if value is None or isinstance(value, (dict, list)) else safe_name(value)

    def notice(self, proved: bool) -> str:
        failed = [name for ok, name, _, _ in self.rows if not ok]
        windows = ",".join(
            f"{self.field(leg, 'use_started_ms')}-{self.field(leg, 'use_ended_ms')}" for leg in (self.a, self.b)
        )
        return (
            "::notice title=proof-verdict::"
            f"conclusion={'proved' if proved else 'refused'}"
            f" run={safe_name(self.env.get('PROOF_RUN') or 'unknown')}"
            f" runners={self.field(self.a, 'runner_name')},{self.field(self.b, 'runner_name')}"
            f" host={self.field(self.a, 'hostname')}"
            f" roles={self.field(self.a, 'role')},{self.field(self.b, 'role')}"
            f" use_windows={windows}"
            f" checks={len(self.rows) - len(failed)}/{len(self.rows)}"
            f" first_failed={safe_name(failed[0]) if failed else 'none'}"
        )


def judge(env: dict[str, str]) -> tuple[bool, list[str]]:
    a, problem_a = load("a", env.get("PROOF_EVIDENCE_A"))
    b, problem_b = load("b", env.get("PROOF_EVIDENCE_B"))
    v = Verdict(a, b, env)
    v.row("both legs reported", lambda: v.reported(problem_a, problem_b))
    v.row("both leg jobs succeeded", v.jobs_succeeded)
    v.row("the evidence is from this run", v.this_run)
    v.row("two different runner names", v.two_runners)
    v.row("one host", v.one_host)
    v.row("one account", v.one_account)
    v.row("exactly one leg installed", v.one_installer)
    v.row("the waiter asked for the lock before the install ended", v.waiter_asked_before)
    v.row("the waiter got the lock only after the install ended", v.waiter_got_after)
    v.row("the use windows overlap", v.windows_overlap)
    v.row("one entry", v.one_entry)
    v.row("the entry is inside the scratch store", v.in_scratch_store)
    v.row("RUSTUP_HOME is the entry", v.rustup_home_is_entry)
    v.row("cargo resolved inside the entry", v.resolved_in_entry("cargo_path"))
    v.row("rustc resolved inside the entry", v.resolved_in_entry("rustc_path"))
    v.row("the entry digest is equal across legs", v.digest_equal)
    v.row("the entry digest is unchanged by use", v.digest_unchanged)
    v.row("the write attempt failed in both legs", v.write_failed)
    v.row("every cargo command succeeded in both legs", v.commands_succeeded)
    proved = bool(v.rows) and all(ok for ok, _, _, _ in v.rows)
    lines = [f"proof-verdict: run {shown(env.get('PROOF_RUN') or 'unknown')}", "RESULT | CHECK | leg-a | leg-b"]
    lines += [f"{'PASS' if ok else 'FAIL'} | {name} | {cell_a} | {cell_b}" for ok, name, cell_a, cell_b in v.rows]
    failed = sum(1 for ok, _, _, _ in v.rows if not ok)
    lines.append(f"proof-verdict: {len(v.rows) - failed} of {len(v.rows)} checks passed")
    if proved:
        lines.append("proof-verdict: PROVED. Two jobs at once on two runners of one host raced one install and used one sealed entry together.")
    else:
        lines.append("proof-verdict: REFUSED. This run did not demonstrate the property; it is not evidence that the store is unsafe, and never a pass.")
    lines.append(v.notice(proved))
    return proved, lines


def main() -> int:
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    try:
        proved, lines = judge(dict(os.environ))
    except Exception as exc:  # noqa: BLE001 - a crash must still refuse, with one annotation
        print(f"proof-verdict: the checker itself failed: {shown(type(exc).__name__)}: {shown(exc)}")
        print("::notice title=proof-verdict::conclusion=refused run=unknown runners=unknown,unknown first_failed=checker_error")
        return 1
    print("\n".join(lines))
    return 0 if proved else 1


if __name__ == "__main__":
    sys.exit(main())
