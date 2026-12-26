#!/usr/bin/env python3
"""pending_registration.py — declared, bounded waits for bindings ahead of runner main.

Plan: 2026-10-13-schemas-check-drift-red-while-bindings-await-runner-registration
Dossier: schemas-bindings-ahead-of-runner-generator

WHY. qontinui-schemas checks in generated bindings for types that
qontinui-runner's `src-tauri/src/schema_export.rs` registers with `add!`. A
schemas PR that adds a type lands BEFORE its runner registration (the runner's
`add!` cannot compile until the type exists on its pinned sibling). The push
run on `main` then regenerates against runner MAIN, which deletes the new
bindings, and `check-drift` reads red until the runner PR lands. While schemas
main is red, coord holds every PR in the repo.

`codegen/pending-registration.toml` declares those waits. This module decides,
per entry, whether the wait is legitimate RIGHT NOW. Only a legitimate
(ACTIVE) entry may absorb anything, and it absorbs exactly:

  files (2)  ts/src/generated/<T>.d.ts
             src/qontinui_schemas/generated/per_type/<module>.py
  lines (3)  `export type { T } from './T';`    in ts/src/generated/index.ts
             `from .per_type.<module> import T` in src/qontinui_schemas/generated/__init__.py
             `    "T",`                          in that file's __all__

and only where the regeneration DELETED them (present in HEAD, absent from the
regenerated working tree). A file regenerated with different content, or any
other line, is never absorbed.

An entry is ACTIVE only when ALL hold; otherwise it is INERT and absorbs nothing:
  1. `added` is a date, not in the future, and at most MAX_AGE_DAYS old;
  2. `runner_pr` names a PR in SIBLING_REPO;
  3. that PR is OPEN (read on this run);
  4. that PR's head registers T: `add!( "T",` across newlines, comments stripped;
  5. every read above succeeded. GitHub is read with GITHUB_TOKEN only; with no
     token the reader returns unknown(no token) and makes NO unauthenticated call.

`check-drift` is a GATING consumer: an unknown input withholds the tolerance,
it never grants it. Any failure of this module makes the caller absorb nothing.

Modes (all print to stdout; the caller treats a non-zero exit as failure):
  decide   JSON verdict for check-generated-drift.sh arm 2
  require  a leading PR with a TRAILING sibling must carry entries for the bindings it adds,
           each naming the declared runner PR and this PR (`schemas_pr`)
  audit    the scheduled check: red on any INERT or near-expiry entry, and on a
           merged runner PR whose type runner main does not (readably) register.
           A row whose type runner main registers hides nothing: it is a
           `::notice::`, not a failure
  prune    deletes exactly those harmless rows. Run it whenever convenient:
           GITHUB_TOKEN=$(gh auth token) python3 scripts/pending_registration.py prune
"""

from __future__ import annotations

import argparse
import base64
import datetime as dt
import json
import os
import re
import subprocess
import sys
import tomllib
import urllib.error
import urllib.request
from dataclasses import dataclass
from pathlib import Path

# ── constants ────────────────────────────────────────────────────────────────

# A ceiling on FORGETTING, not an expected wait. Measured windows were about
# 2 days; runner#1990 was open 9 days when this was written.
MAX_AGE_DAYS = 14
# The audit warns this many days before an entry expires.
EXPIRY_WARNING_DAYS = 3

SIBLING_REPO = "qontinui/qontinui-runner"
# The sibling's default branch: only a runner PR merged into it has landed.
SIBLING_DEFAULT_BRANCH = "main"
# The repo whose PRs add the bindings; a row's `schemas_pr` names one of them.
THIS_REPO = "qontinui/qontinui-schemas"
SCHEMA_EXPORT_PATH = "src-tauri/src/schema_export.rs"

TOML_PATH = "codegen/pending-registration.toml"
TS_DIR = "ts/src/generated"
TS_BARREL = "ts/src/generated/index.ts"
PY_DIR = "src/qontinui_schemas/generated"
PY_BARREL = "src/qontinui_schemas/generated/__init__.py"
BARRELS = (TS_BARREL, PY_BARREL)


# The trailing declaration forms of qontinui-runner's checkout-sibling action.
TRAILING_FORMS = ("self-upstream-of", "sibling-downstream-of")
# Every declaration form the action can emit.
DECLARED_FORMS = ("downstream-of", "upstream-of") + TRAILING_FORMS

# The only test seam: a JSON file standing in for GitHub. Never honoured inside
# the two workflows that make real decisions.
FIXTURE_ENV = "PENDING_REGISTRATION_FIXTURE"
REFUSE_FIXTURE_IN_WORKFLOWS = ("schema-drift", "pending-registration-audit")

TYPE_NAME_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
RUNNER_PR_RE = re.compile(r"^([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)#([0-9]+)$")
SHA_RE = re.compile(r"^[0-9a-f]{40}$")
PR_NUMBER_RE = re.compile(r"^[1-9][0-9]*$")


class ModuleError(Exception):
    """A failure that must make the caller absorb nothing."""


# ── the entry file ───────────────────────────────────────────────────────────


@dataclass
class Entry:
    type: str
    runner_pr: str
    added: object  # a datetime.date when valid; anything else is invalid
    schemas_pr: str = ""


def load_entries(repo_root: Path) -> list[Entry]:
    """Parse the toml. An absent file is no entries; a malformed one is a ModuleError."""
    path = repo_root / TOML_PATH
    if not path.exists():
        return []
    try:
        data = tomllib.loads(path.read_text(encoding="utf-8"))
    except (OSError, tomllib.TOMLDecodeError) as exc:
        raise ModuleError(f"{TOML_PATH} unreadable: {exc}") from exc
    rows = data.get("pending", [])
    if not isinstance(rows, list):
        raise ModuleError(f"{TOML_PATH}: `pending` must be an array of tables")
    entries = []
    seen: set[str] = set()
    for i, row in enumerate(rows):
        if not isinstance(row, dict):
            raise ModuleError(f"{TOML_PATH}: pending[{i}] is not a table")
        t = row.get("type")
        pr = row.get("runner_pr")
        if not isinstance(t, str) or not TYPE_NAME_RE.match(t):
            raise ModuleError(f"{TOML_PATH}: pending[{i}].type must be a Rust type name")
        if not isinstance(pr, str):
            raise ModuleError(f"{TOML_PATH}: pending[{i}].runner_pr must be a string")
        if t in seen:
            raise ModuleError(f"{TOML_PATH}: duplicate row for type {t}; "
                              "edit the existing row instead of adding a second one")
        seen.add(t)
        entries.append(Entry(t, pr, row.get("added"), str(row.get("schemas_pr", ""))))
    return entries


# ── reading GitHub ───────────────────────────────────────────────────────────


@dataclass
class PrState:
    state: str  # "open" | "closed"
    head_sha: str
    merged: bool = False
    base_ref: str | None = None  # the branch it targets; None: the read carried none


class Unknown(Exception):
    """A read that could not be made. Renders as INERT(unknown(<reason>))."""


def _base_ref(pr_json: dict) -> str | None:
    """The branch a GitHub PR object targets, or None when it names none."""
    base = pr_json.get("base")
    ref = base.get("ref") if isinstance(base, dict) else None
    return ref if isinstance(ref, str) else None


class GitHubReader:
    """The only network code. Token-only, timeout-bounded, typed failures."""

    def __init__(self, token: str | None, fetch=None, timeout: float = 15.0):
        self.token = token or None
        self.timeout = timeout
        self._fetch = fetch or self._urlopen
        self.calls = 0

    def _urlopen(self, url: str) -> bytes:
        req = urllib.request.Request(
            url,
            headers={
                "Authorization": f"Bearer {self.token}",
                "Accept": "application/vnd.github+json",
                "X-GitHub-Api-Version": "2022-11-28",
                "User-Agent": "qontinui-schemas-pending-registration",
            },
        )
        with urllib.request.urlopen(req, timeout=self.timeout) as resp:
            return resp.read()

    def _get_json(self, path: str):
        if not self.token:
            raise Unknown("no token")
        self.calls += 1
        try:
            raw = self._fetch(f"https://api.github.com{path}")
        except urllib.error.HTTPError as exc:
            raise Unknown(f"GET {path} -> HTTP {exc.code}") from exc
        except Exception as exc:  # network, timeout, anything: never a grant
            raise Unknown(f"GET {path} -> {type(exc).__name__}") from exc
        try:
            return json.loads(raw)
        except ValueError as exc:
            raise Unknown(f"GET {path} -> unparsable JSON") from exc

    def pr(self, repo: str, number: int) -> PrState:
        data = self._get_json(f"/repos/{repo}/pulls/{number}")
        try:
            return PrState(str(data["state"]), str(data["head"]["sha"]),
                           bool(data.get("merged")), _base_ref(data))
        except (KeyError, TypeError) as exc:
            raise Unknown(f"PR {repo}#{number}: unexpected shape") from exc

    def prs_for_commit(self, repo: str, sha: str) -> list[tuple[int, PrState]]:
        data = self._get_json(f"/repos/{repo}/commits/{sha}/pulls")
        try:
            return [(int(d["number"]), PrState(str(d["state"]), str(d["head"]["sha"]),
                                               bool(d.get("merged_at")), _base_ref(d)))
                    for d in data]
        except (KeyError, TypeError, ValueError) as exc:
            raise Unknown(f"commit {repo}@{sha} pulls: unexpected shape") from exc

    def file_at(self, repo: str, path: str, ref: str) -> str:
        data = self._get_json(f"/repos/{repo}/contents/{path}?ref={ref}")
        try:
            return base64.b64decode(data["content"]).decode("utf-8")
        except (KeyError, TypeError, ValueError) as exc:
            raise Unknown(f"{repo}:{path}@{ref}: unexpected shape") from exc


class FixtureReader:
    """Test-only stand-in for GitHubReader, fed from a JSON file.

    Shape: {"prs": {"<owner/repo>#<n>": {"state": "open", "head_sha": "...", "merged": false,
             "base_ref": "main", "schema_export": "<file text at head>"}},
            "main_schema_export": "<file text at the sibling's default branch>"}
    A PR or file missing from the fixture reads as Unknown, like a 404. A PR
    row without base_ref targets the sibling's default branch.
    """

    def __init__(self, data: dict):
        self.data = data
        self.calls = 0

    @staticmethod
    def _state(row: dict) -> PrState:
        return PrState(row["state"], row["head_sha"], bool(row.get("merged", False)),
                       row.get("base_ref", SIBLING_DEFAULT_BRANCH))

    def pr(self, repo: str, number: int) -> PrState:
        self.calls += 1
        row = self.data.get("prs", {}).get(f"{repo}#{number}")
        if row is None:
            raise Unknown(f"PR {repo}#{number} not found")
        return self._state(row)

    def prs_for_commit(self, repo: str, sha: str) -> list[tuple[int, PrState]]:
        self.calls += 1
        out = []
        for key, row in self.data.get("prs", {}).items():
            r, _, n = key.partition("#")
            if r == repo and row.get("head_sha") == sha:
                out.append((int(n), self._state(row)))
        return out

    def file_at(self, repo: str, path: str, ref: str) -> str:
        self.calls += 1
        if ref == SIBLING_DEFAULT_BRANCH:
            text = self.data.get("main_schema_export")
        else:
            text = next(
                (r.get("schema_export") for r in self.data.get("prs", {}).values()
                 if r.get("head_sha") == ref),
                None,
            )
        if text is None:
            raise Unknown(f"{repo}:{path}@{ref} not found")
        return text


def make_reader():
    """The fixture seam when allowed, else the real reader."""
    fixture = os.environ.get(FIXTURE_ENV)
    if fixture:
        workflow = os.environ.get("GITHUB_WORKFLOW", "")
        if workflow in REFUSE_FIXTURE_IN_WORKFLOWS:
            raise ModuleError(f"{FIXTURE_ENV} is refused inside the {workflow} workflow")
        if os.environ.get("GITHUB_ACTIONS") == "true":
            # Covers every CI caller, the runner's `qontinui-types drift` mirror
            # included: a decision made in CI is never made from a fixture.
            raise ModuleError(f"{FIXTURE_ENV} is refused on a GitHub Actions run")
        path = Path(fixture)
        if not path.is_file():
            raise ModuleError(f"{FIXTURE_ENV} points at a missing file: {fixture}")
        try:
            return FixtureReader(json.loads(path.read_text(encoding="utf-8")))
        except ValueError as exc:
            raise ModuleError(f"{FIXTURE_ENV} is not valid JSON: {exc}") from exc
    return GitHubReader(os.environ.get("GITHUB_TOKEN"))


# ── the `add!` registration test ─────────────────────────────────────────────


def strip_rust_comments(text: str) -> str:
    """Remove `//` line comments and `/* */` block comments, outside string literals."""
    out = []
    i, n = 0, len(text)
    in_str = False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if c == '"':
                in_str = False
            i += 1
        elif c == '"':
            in_str = True
            out.append(c)
            i += 1
        elif text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j == -1 else j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            i = n if j == -1 else j + 2
            out.append(" ")
        else:
            out.append(c)
            i += 1
    return "".join(out)


def registers(schema_export_text: str, type_name: str) -> bool:
    """True when `add!( "T",` appears in code (rustfmt may split it across lines)."""
    code = strip_rust_comments(schema_export_text)
    return re.search(r"add!\s*\(\s*\"" + re.escape(type_name) + r"\"\s*,", code) is not None


# ── per-entry metadata verdict ───────────────────────────────────────────────


def metadata_verdict(entry: Entry, reader, today: dt.date) -> tuple[bool, str]:
    """(eligible, reason). Conditions 1-5 of the module docstring, in order."""
    added = entry.added
    if not isinstance(added, dt.date) or isinstance(added, dt.datetime):
        return False, "invalid date"
    if added > today:
        return False, "invalid date"
    if (today - added).days > MAX_AGE_DAYS:
        return False, "expired"
    m = RUNNER_PR_RE.match(entry.runner_pr)
    if not m or m.group(1) != SIBLING_REPO:
        return False, "runner_pr not in the sibling repo"
    number = int(m.group(2))
    try:
        pr = reader.pr(SIBLING_REPO, number)
    except Unknown as exc:
        return False, f"unknown({exc})"
    if pr.state != "open":
        if pr.merged and pr.base_ref != SIBLING_DEFAULT_BRANCH:
            # Not a land: the change reaches main only with the PR it merged
            # into. A base the read did not carry is unknown, never "not main".
            if not pr.base_ref:
                return False, ("runner PR merged; "
                               "base branch unknown(the PR read named none)")
            return False, (f"runner PR merged into {pr.base_ref}, "
                           f"not {SIBLING_DEFAULT_BRANCH}")
        return False, "runner PR closed"
    try:
        text = reader.file_at(SIBLING_REPO, SCHEMA_EXPORT_PATH, pr.head_sha)
    except Unknown as exc:
        return False, f"unknown({exc})"
    if not registers(text, entry.type):
        return False, f"not registered at {pr.head_sha[:12]}"
    return True, ""


# ── the trees ────────────────────────────────────────────────────────────────


class Trees:
    """HEAD (via git) and the regenerated working tree."""

    def __init__(self, repo_root: Path):
        self.root = repo_root

    def head(self, path: str) -> str | None:
        r = subprocess.run(
            ["git", "-C", str(self.root), "show", f"HEAD:{path}"],
            capture_output=True,
        )
        if r.returncode != 0:
            # Distinguish "not in HEAD" from "git broke".
            probe = subprocess.run(
                ["git", "-C", str(self.root), "rev-parse", "--verify", "HEAD"],
                capture_output=True,
            )
            if probe.returncode != 0:
                raise ModuleError("git cannot read HEAD")
            return None
        return r.stdout.decode("utf-8")

    def work(self, path: str) -> str | None:
        p = self.root / path
        if not p.exists():
            return None
        return p.read_text(encoding="utf-8")

    def head_bytes(self, path: str) -> bytes | None:
        text = self.head(path)  # existence and error semantics, decoded
        if text is None:
            return None
        return subprocess.run(["git", "-C", str(self.root), "show", f"HEAD:{path}"],
                              capture_output=True, check=True).stdout

    def work_bytes(self, path: str) -> bytes | None:
        p = self.root / path
        return p.read_bytes() if p.exists() else None


def ts_export_line(t: str) -> str:
    return f"export type {{ {t} }} from './{t}';"


def py_all_line(t: str) -> str:
    return f'    "{t}",'


def py_module_for(t: str, head_py_barrel: str | None) -> str | None:
    if head_py_barrel is None:
        return None
    m = re.search(
        r"^from \.per_type\.([A-Za-z0-9_]+) import " + re.escape(t) + r"$",
        head_py_barrel,
        re.M,
    )
    return m.group(1) if m else None


def lines_of(text: str | None) -> list[str]:
    return [] if text is None else text.splitlines()


def absorb_set(t: str, trees: Trees, head_barrels: dict, work_barrels: dict):
    """(files, {barrel: [lines]}) when T has exactly the pending shape, else (None, reason)."""
    module = py_module_for(t, head_barrels[PY_BARREL])
    if module is None:
        return None, f"shape: no `from .per_type.<m> import {t}` line in HEAD {PY_BARREL}"
    files = [f"{TS_DIR}/{t}.d.ts", f"{PY_DIR}/per_type/{module}.py"]
    for f in files:
        if trees.head(f) is None:
            return None, f"shape: {f} is not in HEAD"
        if trees.work(f) is not None:
            return None, f"shape: {f} was regenerated, not deleted"
    want = {
        TS_BARREL: [ts_export_line(t)],
        PY_BARREL: [f"from .per_type.{module} import {t}", py_all_line(t)],
    }
    for barrel, wanted in want.items():
        head_lines = lines_of(head_barrels[barrel])
        work_lines = lines_of(work_barrels[barrel])
        for line in wanted:
            if head_lines.count(line) != 1:
                return None, f"shape: `{line.strip()}` is not exactly once in HEAD {barrel}"
            if line in work_lines:
                return None, f"shape: `{line.strip()}` is still in the regenerated {barrel}"
    return (files, want), ""


def produced(t: str, trees: Trees) -> bool:
    return trees.work(f"{TS_DIR}/{t}.d.ts") is not None


def produced_identically(t: str, trees: Trees, head_py_barrel: str | None) -> bool:
    """The regeneration produced T's bindings exactly as HEAD has them.

    The `.d.ts` must be byte-identical; the per-type `.py`, when HEAD names its
    module, must match apart from the `#   timestamp:` header every run rewrites.
    """
    ts = f"{TS_DIR}/{t}.d.ts"
    if trees.head_bytes(ts) != trees.work_bytes(ts):
        return False
    module = py_module_for(t, head_py_barrel)
    if module is None:
        return True
    py = f"{PY_DIR}/per_type/{module}.py"
    h, w = trees.head_bytes(py), trees.work_bytes(py)
    if h is None or w is None:
        return h == w
    return strip_ts_bytes(h) == strip_ts_bytes(w)


def produced_label(source: str | None) -> str:
    """How to name a type the regeneration produced, by which tree regenerated it."""
    if source is None or source == "":
        return "PRODUCED (source not declared)"
    if source == "none":
        return "STALE (runner default branch produces it; delete this row)"
    if source.endswith("+pinned"):
        return "PRODUCED (pinned sibling)"
    forms = source.split("+")
    if any(f in DECLARED_FORMS for f in forms):
        return "PRODUCED-BY-DECLARED-SIBLING"
    return f"PRODUCED (source {source})"


# Same filter check-generated-drift.sh arm 2 passes to `git diff -I`.
TIMESTAMP_BYTES_RE = re.compile(rb"^#   timestamp:")


def strip_ts_bytes(data: bytes) -> list[bytes]:
    """Split on b"\\n" ONLY, so a CR, a missing or extra final newline, or any
    other byte difference survives the comparison. Timestamp header lines drop out."""
    return [l for l in data.split(b"\n") if not TIMESTAMP_BYTES_RE.match(l)]


def decide(repo_root: Path, entries: list[Entry], reader, today: dt.date,
           source: str | None, trees: Trees | None = None) -> dict:
    """The arm-2 verdict. Pure apart from reading the two trees and the reader."""
    trees = trees or Trees(repo_root)
    head_barrels = {b: trees.head(b) for b in BARRELS}
    work_barrels = {b: trees.work(b) for b in BARRELS}
    rows, exclude, absorbed_lines = [], [], {b: [] for b in BARRELS}
    for e in entries:
        if produced(e.type, trees):
            if produced_identically(e.type, trees, head_barrels[PY_BARREL]):
                rows.append((e.type, produced_label(source)))
            else:
                rows.append((e.type, "MODIFIED (regenerated differently from HEAD; not absorbed)"))
            continue
        ok, reason = metadata_verdict(e, reader, today)
        if not ok:
            rows.append((e.type, f"INERT ({reason})"))
            continue
        result, why = absorb_set(e.type, trees, head_barrels, work_barrels)
        if result is None:
            rows.append((e.type, f"INERT ({why})"))
            continue
        files, lines = result
        exclude.extend(files)
        for b, ls in lines.items():
            absorbed_lines[b].extend(ls)
        rows.append((e.type, "ACTIVE (absorbed 2 files, 3 lines)"))

    barrel_errors = []
    if exclude:
        # The barrels leave the git diff; compare them here as BYTES split on
        # b"\n", after removing exactly the absorbed lines. (The caller checks
        # their file modes with `git diff --summary`.)
        for b in BARRELS:
            hb, wb = trees.head_bytes(b), trees.work_bytes(b)
            if hb is None or wb is None:
                barrel_errors.append(b)
                continue
            head = hb.split(b"\n")
            for line in absorbed_lines[b]:
                head.remove(line.encode("utf-8"))
            if strip_ts_bytes(b"\n".join(head)) != strip_ts_bytes(wb):
                barrel_errors.append(b)
    return {
        "version": 1,
        "exclude": exclude,
        "barrels_excluded": bool(exclude),
        "barrel_errors": barrel_errors,
        "rows": [{"type": t, "verdict": v} for t, v in rows],
    }


# ── require mode ─────────────────────────────────────────────────────────────


def is_trailing(source: str | None) -> bool:
    return bool(source) and any(f in TRAILING_FORMS for f in source.split("+"))


def ensure_commit(repo_root: Path, sha: str) -> None:
    """CI checks out the PR merge ref at depth 1, so the base commit is usually
    absent. A tree diff needs only the commit, so fetch exactly that, shallow."""
    have = subprocess.run(["git", "-C", str(repo_root), "cat-file", "-e", f"{sha}^{{commit}}"],
                          capture_output=True)
    if have.returncode == 0:
        return
    r = subprocess.run(["git", "-C", str(repo_root), "fetch", "--no-tags", "--depth=1", "origin", sha],
                       capture_output=True, text=True)
    if r.returncode != 0:
        raise ModuleError(f"cannot fetch base {sha}: {r.stderr.strip()}")


def merge_base_parent(repo_root: Path, pr_head: str) -> str:
    """The base this run's HEAD merges the PR into: HEAD's FIRST parent.

    A pull_request run checks out refs/pull/<n>/merge — the PR head merged into
    the base branch's tip as of this event, parents [base tip, PR head]. "Added
    by this PR" is the diff from that first parent. NOT
    `github.event.pull_request.base.sha`: that is the base as of the PR's last
    sync and can be days stale, so diffing from it counts every binding the
    base gained since as the PR's own (qontinui-schemas#223, 2026-10-13).

    Read from the raw commit object, which carries its parent lines even in the
    depth-1 checkout CI makes. Fails closed — never a fallback to another sha —
    unless HEAD has exactly two parents and the second is the PR head.
    """
    r = subprocess.run(["git", "-C", str(repo_root), "cat-file", "commit", "HEAD"],
                       capture_output=True, text=True)
    if r.returncode != 0:
        raise ModuleError(f"cannot establish the base this PR merges into: "
                          f"cannot read HEAD: {r.stderr.strip()}")
    header = r.stdout.split("\n\n", 1)[0]
    parents = [ln.split()[1] for ln in header.splitlines() if ln.startswith("parent ")]
    if len(parents) != 2:
        raise ModuleError(f"cannot establish the base this PR merges into: HEAD has "
                          f"{len(parents)} parent(s), so it is not the PR merged into its "
                          "base (require needs the pull_request merge ref checked out)")
    if parents[1] != pr_head:
        raise ModuleError(f"cannot establish the base this PR merges into: HEAD's second "
                          f"parent {parents[1][:12]} is not the PR head {pr_head[:12]}")
    return parents[0]


def added_types(repo_root: Path, base: str) -> list[str]:
    ensure_commit(repo_root, base)
    r = subprocess.run(
        ["git", "-C", str(repo_root), "diff", "--name-only", "--diff-filter=A",
         base, "HEAD", "--", f"{TS_DIR}/*.d.ts"],
        capture_output=True, text=True,
    )
    if r.returncode != 0:
        raise ModuleError(f"git diff against base {base} failed: {r.stderr.strip()}")
    return sorted(Path(p).name[: -len(".d.ts")] for p in r.stdout.split())


def resolve_declared_pr(reader, sibling_sha: str | None) -> tuple[str | None, str]:
    """The trailing runner PR this run regenerated against, from the sibling sha.

    (ref, "") on success, else (None, reason). The checkout-sibling action
    reports the declared PR's head sha; the open PR whose head is that sha is
    the one the rows must name.
    """
    if not sibling_sha or not SHA_RE.match(sibling_sha):
        return None, "the sibling step reported no head sha for the declared runner PR"
    try:
        prs = reader.prs_for_commit(SIBLING_REPO, sibling_sha)
    except Unknown as exc:
        return None, f"cannot resolve the declared runner PR: unknown({exc})"
    matches = sorted(n for n, st in prs if st.state == "open" and st.head_sha == sibling_sha)
    if len(matches) != 1:
        why = (f"cannot resolve the declared runner PR: {len(matches)} open "
               f"{SIBLING_REPO} PRs have head {sibling_sha[:12]}")
        if not matches:
            why += "; the declared runner PR's head may have moved since the sibling checkout; re-run"
        return None, why
    return f"{SIBLING_REPO}#{matches[0]}", ""


def require(entries: list[Entry], new_types: list[str], pr_created: dt.date,
            today: dt.date, declared_pr: str | None, reader,
            this_pr: str | None = None) -> list[str]:
    """Problems with a trailing-sibling PR's entries; empty means satisfied.

    Each row a new binding needs must name the DECLARED runner PR and must
    already be ACTIVE-eligible (open, registering the type, readable) — a row
    that passes here and reads INERT on main's next push would re-open the very
    red window this exists to close.

    Each such row must also name THIS PR as its `schemas_pr` — the provenance
    the daily audit's STALE row points a reader back to. `this_pr` is
    `qontinui/qontinui-schemas#<n>` when the run knows its PR number; without
    it only the field's shape is checked.
    """
    by_type = {e.type: e for e in entries}
    problems = []
    for t in new_types:
        e = by_type.get(t)
        if e is None:
            problems.append(f"missing entry for {t}")
            continue
        m = RUNNER_PR_RE.match(e.runner_pr)
        if not m or m.group(1) != SIBLING_REPO:
            problems.append(f"{t}: runner_pr must be {SIBLING_REPO}#<n>")
            continue
        if declared_pr is not None and e.runner_pr != declared_pr:
            problems.append(f"{t}: runner_pr is {e.runner_pr}, but this run's declared "
                            f"runner PR is {declared_pr}")
            continue
        if this_pr is not None:
            if e.schemas_pr != this_pr:
                problems.append(f"{t}: schemas_pr is {e.schemas_pr or '(absent)'}, "
                                f"but this PR is {this_pr}")
                continue
        else:
            sm = RUNNER_PR_RE.match(e.schemas_pr)
            if not sm or sm.group(1) != THIS_REPO:
                problems.append(f"{t}: schemas_pr must be {THIS_REPO}#<n> (this PR)")
                continue
        a = e.added
        if not isinstance(a, dt.date) or isinstance(a, dt.datetime):
            problems.append(f"{t}: added must be a date")
            continue
        if not (pr_created <= a <= today):
            problems.append(f"{t}: added {a} is outside [{pr_created}, {today}] "
                            "(the PR's creation date to the run date)")
            continue
        ok, reason = metadata_verdict(e, reader, today)
        if not ok:
            problems.append(f"{t}: the row would be INERT ({reason})")
    return problems


def paste_rows(types: list[str], runner_pr_hint: str, today: dt.date,
               schemas_pr_hint: str | None = None) -> str:
    schemas_pr_hint = schemas_pr_hint or f"{THIS_REPO}#<this PR>"
    out = []
    for t in types:
        out.append("[[pending]]")
        out.append(f'type = "{t}"')
        out.append(f'runner_pr = "{runner_pr_hint}"')
        out.append(f"added = {today.isoformat()}")
        out.append(f'schemas_pr = "{schemas_pr_hint}"')
        out.append("")
    return "\n".join(out)


# ── audit mode ───────────────────────────────────────────────────────────────


def read_runner_main(reader) -> str:
    """runner main's schema_export.rs; raises Unknown when it cannot be read."""
    return reader.file_at(SIBLING_REPO, SCHEMA_EXPORT_PATH, SIBLING_DEFAULT_BRANCH)


def audit(entries: list[Entry], reader, today: dt.date) -> list[tuple[str, str, str]]:
    """(type, verdict, level) per entry; level is "error", "notice" or "ok".

    Only an "error" row fails the audit. Runner main registering the type is
    decided FIRST and is a "notice": the regeneration produces the binding, so
    the row has nothing to absorb and hides nothing. `prune` removes it.

    A runner PR merged into runner main whose type main does NOT register is an
    "error": the binding has no producer, so the row must not simply go. A
    runner PR merged into another branch has not landed: it reads INERT, naming
    that branch, until runner main registers the type.

    When runner main cannot be read, STALE is undecided, and every row says so. A runner PR that coord landed by
    rebasing it onto main reads CLOSED with merged=false on GitHub, just as an
    abandoned one does (a land that kept the PR's tip reads MERGED). Of what
    this audit reads, only runner main tells the two apart: landed (`prune`
    removes the row) or abandoned (drop the row and its bindings).
    """
    out = []
    try:
        main_text = read_runner_main(reader)
    except Unknown as exc:
        main_text, main_err = None, str(exc)
    for e in entries:
        if main_text is not None and registers(main_text, e.type):
            out.append((e.type, "STALE (runner main registers it; harmless, "
                                "`prune` removes it)", "notice"))
            continue
        m = RUNNER_PR_RE.match(e.runner_pr)
        if m and m.group(1) == SIBLING_REPO:
            try:
                st = reader.pr(SIBLING_REPO, int(m.group(2)))
                if (st.state != "open" and st.merged
                        and st.base_ref == SIBLING_DEFAULT_BRANCH):
                    if main_text is None:
                        why = f"runner PR merged; STALE undecided: unknown({main_err})"
                    else:
                        why = ("runner PR merged, but runner main does not register it: "
                               "the binding has no producer")
                    out.append((e.type, why, "error"))
                    continue
            except Unknown:
                pass  # metadata_verdict below reports it
        ok, reason = metadata_verdict(e, reader, today)
        if not ok:
            if main_text is None:
                reason = f"{reason}; STALE undecided: unknown({main_err})"
            out.append((e.type, f"INERT ({reason})", "error"))
            continue
        if main_text is None:
            out.append((e.type, f"INERT (STALE undecided: unknown({main_err}))", "error"))
            continue
        left = MAX_AGE_DAYS - (today - e.added).days
        if left < EXPIRY_WARNING_DAYS:
            out.append((e.type, f"ACTIVE, expires in {left} day(s)", "error"))
            continue
        out.append((e.type, f"ACTIVE ({left} day(s) left)", "ok"))
    return out


# ── prune mode ───────────────────────────────────────────────────────────────

ROW_HEADER_RE = re.compile(r"^\s*\[\[\s*pending\s*\]\]\s*(#.*)?$")


def prune_text(text: str, drop: set[str]) -> str:
    """`text` without the rows whose type is in `drop`.

    A text edit, because tomllib cannot write. The comment block that opens the
    file is its header and always stays. A comment block directly above a row
    covers that row and the rows after it up to the next comment block, and goes
    only when every row it covers goes. The result is parsed and must equal the
    original data minus those rows; anything else is a ModuleError.
    """
    data = tomllib.loads(text)
    rows = data.get("pending", [])
    lines = re.findall(r"[^\n]*\n|[^\n]+", text)

    def is_comment(i: int) -> bool:
        return lines[i].lstrip().startswith("#")

    def is_blank(i: int) -> bool:
        return not lines[i].strip()

    starts = [i for i, line in enumerate(lines) if ROW_HEADER_RE.match(line)]
    if len(starts) != len(rows):
        raise ModuleError(f"{TOML_PATH}: found {len(starts)} [[pending]] line(s) for "
                          f"{len(rows)} row(s); prune by hand")

    cut: set[int] = set()

    def cut_with_blank_tail(start: int, end: int) -> None:
        while end < len(lines) and is_blank(end):
            end += 1
        cut.update(range(start, end))

    # Each comment block outside a row, as [start, end, types of the rows it covers].
    blocks: list[list] = []
    i = 0
    row = 0
    while i < len(lines):
        if is_comment(i):
            start = i
            while i < len(lines) and is_comment(i):
                i += 1
            blocks.append([start, i, []])
        elif row < len(starts) and i == starts[row]:
            limit = starts[row + 1] if row + 1 < len(starts) else len(lines)
            end = limit
            while is_blank(end - 1) or is_comment(end - 1):
                end -= 1  # what follows the row's last key belongs to the next one
            name = rows[row]["type"]
            if blocks and (blocks[-1][2] or blocks[-1][1] == i):
                blocks[-1][2].append(name)
            if name in drop:
                cut_with_blank_tail(i, end)
            i = end
            row += 1
        else:
            i += 1
    header = next((n for n in range(len(lines)) if not is_blank(n)), None)
    for start, end, covers in blocks:
        if start != header and covers and set(covers) <= drop:
            cut.update(range(start, end))

    kept: list[str] = []
    gap = ""  # a blank line inside the cut just passed
    for n, line in enumerate(lines):
        if n in cut:
            gap = gap or (line if is_blank(n) else "")
            continue
        if n - 1 in cut and not gap and is_comment(n):
            gap = "\r\n" if line.endswith("\r\n") else "\n"
        # Two texts the cut used to separate stay separate, above all a later
        # comment and the header. A shared comment stays on the row it covers.
        if (gap and kept and kept[-1].strip() and line.strip()
                and (is_comment(n) or not kept[-1].lstrip().startswith("#"))):
            kept.append(gap)
        gap = ""
        kept.append(line)
    if cut and max(cut) == len(lines) - 1:
        while kept and not kept[-1].strip():
            kept.pop()  # the blank line that separated the last kept text from a cut row
    result = "".join(kept)

    want = {k: v for k, v in data.items() if k != "pending"}
    left = [r for r in rows if r["type"] not in drop]
    if left:
        want["pending"] = left
    try:
        got = tomllib.loads(result)
    except tomllib.TOMLDecodeError as exc:
        raise ModuleError(f"{TOML_PATH}: pruning would leave it unparsable ({exc}); "
                          "nothing written, prune by hand") from exc
    if got != want:
        raise ModuleError(f"{TOML_PATH}: pruning would change more than the rows to drop; "
                          "nothing written, prune by hand")
    return result


def prune(root: Path, entries: list[Entry], reader) -> list[str]:
    """Delete the rows whose type runner main registers; return their types.

    An unreadable runner main decides nothing, so nothing is written.
    """
    try:
        main_text = read_runner_main(reader)
    except Unknown as exc:
        raise ModuleError(f"prune: runner main unreadable: unknown({exc}); "
                          "nothing written") from exc
    drop = [e.type for e in entries if registers(main_text, e.type)]
    if drop:
        path = root / TOML_PATH
        try:
            # Bytes, so line endings survive.
            text = path.read_bytes().decode("utf-8")
            path.write_bytes(prune_text(text, set(drop)).encode("utf-8"))
        except OSError as exc:
            raise ModuleError(f"prune: {TOML_PATH}: {exc}") from exc
    return drop


# ── CLI ──────────────────────────────────────────────────────────────────────


def _today() -> dt.date:
    return dt.datetime.now(dt.timezone.utc).date()


def _summary(lines: list[str]) -> None:
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if not path:
        return
    try:
        with open(path, "a", encoding="utf-8") as fh:
            fh.write("\n".join(lines) + "\n")
    except OSError:
        pass  # diagnostic only; never the reason the gate fails


def _rows_table(title: str, rows) -> list[str]:
    out = [f"### {title}", "", "| type | verdict |", "| --- | --- |"]
    out += [f"| `{t}` | {v} |" for t, v in rows]
    return out + [""]


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("mode", choices=["decide", "require", "audit", "prune"])
    ap.add_argument("--repo-root", default=".")
    ap.add_argument("--source", default=os.environ.get("SIBLING_SOURCE"))
    ap.add_argument("--pr-head", default=os.environ.get("PR_HEAD_SHA"))
    ap.add_argument("--pr-created-at", default=os.environ.get("PR_CREATED_AT"))
    ap.add_argument("--sibling-sha", default=os.environ.get("SIBLING_SHA"))
    ap.add_argument("--pr-number", default=os.environ.get("PR_NUMBER"))
    args = ap.parse_args(argv)
    root = Path(args.repo_root)
    today = _today()

    try:
        entries = load_entries(root)
        if args.mode == "decide":
            reader = make_reader() if entries else None
            verdict = decide(root, entries, reader, today, args.source)
            print(json.dumps(verdict))
            rows = [(r["type"], r["verdict"]) for r in verdict["rows"]]
            if rows:
                for t, v in rows:
                    print(f"pending-registration: {t}: {v}", file=sys.stderr)
                _summary(_rows_table("Pending registrations (codegen/pending-registration.toml)", rows))
            return 0

        if args.mode == "require":
            if not is_trailing(args.source):
                print("pending-registration require: source is not a trailing declaration; nothing to require")
                return 0
            if not args.pr_head or not args.pr_created_at or not args.pr_number:
                raise ModuleError("require needs --pr-head, --pr-created-at and --pr-number")
            if not SHA_RE.match(args.pr_head):
                raise ModuleError(f"--pr-head must be a 40-hex commit sha, got {args.pr_head!r}")
            try:
                created = dt.datetime.fromisoformat(args.pr_created_at.replace("Z", "+00:00")).date()
            except ValueError as exc:
                raise ModuleError(f"--pr-created-at is not ISO-8601: {args.pr_created_at}") from exc
            if not PR_NUMBER_RE.match(args.pr_number):
                raise ModuleError(f"--pr-number must be a PR number, got {args.pr_number!r}")
            this_pr = f"{THIS_REPO}#{args.pr_number}"
            new_types = added_types(root, merge_base_parent(root, args.pr_head))
            reader = make_reader()
            declared, why = resolve_declared_pr(reader, args.sibling_sha)
            failing = {t: found for t in new_types
                       if (found := require(entries, [t], created, today, declared,
                                            reader, this_pr))}
            problems = [p for found in failing.values() for p in found]
            if new_types and declared is None:
                problems.insert(0, why)
            hint = declared or f"{SIBLING_REPO}#<runner PR number>"
            if not problems:
                print(f"pending-registration require: {len(new_types)} added binding(s), all declared")
                return 0
            print("::error::This PR adds bindings that only its trailing qontinui-runner PR "
                  "produces, without matching codegen/pending-registration.toml entries:")
            for p in problems:
                print(f"  - {p}")
            have = {e.type for e in entries}
            missing = [t for t in failing if t not in have]
            if missing:
                print("Add these rows to codegen/pending-registration.toml:\n")
                print(paste_rows(missing, hint, today, this_pr))
            for t, found in failing.items():
                # Only when the replacement would read differently: a row that is
                # already right (its runner PR lacks the type, or could not be
                # read) must not be "replaced" with itself.
                if t in have and declared and found != require(
                        [Entry(t, declared, today, this_pr)], [t], created, today,
                        declared, reader, this_pr):
                    print(f"replace the existing row for `{t}`; a second row is refused "
                          "as a duplicate:\n")
                    print(paste_rows([t], hint, today, this_pr))
            return 1

        if args.mode == "prune":
            if not (root / TOML_PATH).is_file():
                raise ModuleError(f"prune: no {TOML_PATH} under {root}; run it from the "
                                  "repo root or pass --repo-root")
            dropped = prune(root, entries, make_reader()) if entries else []
            for t in dropped:
                print(f"pending-registration prune: removed {t}")
            if not dropped:
                print("pending-registration prune: nothing to prune")
            return 0

        # audit
        if not entries:
            print("pending-registration audit: no entries")
            return 0
        results = audit(entries, make_reader(), today)
        prefix = {"error": "::error::", "notice": "::notice::", "ok": ""}
        for t, v, level in results:
            print(f"{prefix[level]}pending-registration: {t}: {v}")
        _summary(_rows_table("Pending-registration audit", [(t, v) for t, v, _ in results]))
        return 1 if any(level == "error" for _, _, level in results) else 0

    except ModuleError as exc:
        print(f"::error::pending-registration: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
