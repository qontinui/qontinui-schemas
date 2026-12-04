# Contributing

Thanks for your interest in contributing to qontinui. This document explains how to submit changes and what you're agreeing to when you do.

## License: AGPL-3.0-or-later

This project is licensed under the **GNU Affero General Public License v3 or later** (`AGPL-3.0-or-later`). The full text is in [`LICENSE`](LICENSE).

What this means for you as a contributor:

- Anyone can use, modify, and redistribute the code under the same AGPL terms.
- If you (or anyone else) runs a modified version of qontinui as a network service, the AGPL requires you to publish your modifications under AGPL too — this is the "network copyleft" provision and the reason this project chose AGPL.
- For typical self-hosting, internal use, forking, or contributing back, AGPL is no different from GPL in practice.

**Exception — `rust-vision-core/` is MIT.** The `qontinui-vision-core` crate and its `vision-audit` binary are licensed under the MIT License ([`rust-vision-core/LICENSE`](rust-vision-core/LICENSE)); every Rust source file in it starts with `// SPDX-License-Identifier: MIT`. Contributions to that directory are licensed inbound under MIT; contributions anywhere else are AGPL-3.0-or-later. Keep `rust-vision-core` free of dependencies on the AGPL crates in this workspace, by path or from crates.io, or it can no longer be distributed under MIT. [`rust-vision-core/tests/license_posture.rs`](rust-vision-core/tests/license_posture.rs) fails `cargo test` if a source file loses the header, if the manifest or `LICENSE` stops saying MIT, or if a direct dependency declares a source other than crates.io or is named after a crate in this workspace. It cannot see the licence of a crates.io dependency, a `[patch]` on any other crate, or transitive dependencies, so those stay a question for review.

**Exception — the generated contract bindings are MIT.** `src/qontinui_schemas/generated/` (Python) and `ts/src/generated/` (TypeScript) are licensed under the MIT License (the `LICENSE` file in each directory), so permissively licensed tools such as qontinui-studio can use the contracts they are bound by. Note that `import qontinui_schemas.generated` still runs the AGPL top-level `qontinui_schemas/__init__.py`, and the npm `exports` map has no subpath into `src/generated`; the MIT files are self-contained and can be taken on their own. The rest of the Python package and of `@qontinui/shared-types` stays AGPL-3.0-or-later, so each distribution as a whole is `AGPL-3.0-or-later AND MIT` (npm's `license` field says so; the Python metadata keeps `AGPL-3.0-or-later` because Poetry's `[tool.poetry] license` cannot carry a compound expression without also declaring the wheel proprietary, and the per-directory `LICENSE` governs the generated files); versions published before this change stay AGPL-3.0-or-later. The generator (qontinui-runner `src-tauri/scripts/generate_types.sh`) deletes only `per_type/*.py`, `models.py`, `*.d.ts` and `index.ts` and rewrites `__init__.py`, so each `LICENSE` survives regeneration. [`tests/test_generated_license_posture.py`](tests/test_generated_license_posture.py) fails if either `LICENSE` stops being MIT, or if a generated file imports anything but the standard library, `pydantic` or a sibling generated file. Recorded as coord `decision_record/schemas-generated-bindings-are-mit-licensed`.

If your employer has policies about contributing to AGPL projects, please confirm with them before you submit a PR.

## Developer Certificate of Origin (DCO)

Contributions are accepted under the **Developer Certificate of Origin (DCO) 1.1** — *not* a CLA. The DCO text is kept in [`DCO.txt`](DCO.txt) for reference. Certify that you wrote (or otherwise have the right to submit) your contribution by adding a `Signed-off-by` trailer to every commit:

    git commit -s -m "your message"

This appends `Signed-off-by: Your Name <your@email>` from your `git config user.name` / `user.email`. The DCO bot verifies the trailer on every PR commit. Your contributions are licensed inbound under the same licence as the code they change — `AGPL-3.0-or-later`, or MIT inside `rust-vision-core/` and the two generated-bindings directories (inbound = outbound); you retain copyright in your contributions. No relicensing rights are granted — the apps/libraries in this repository keep no dual-/commercial-license lever (the embeddable `ui-bridge` library, which used to keep one through a CLA, is now MIT-licensed and takes contributions under the DCO as well).

Trivial changes (typo fixes, single-line documentation tweaks) still benefit from a sign-off but the maintainer may waive it at their discretion.


## Code style

This repository follows the conventions documented in `CLAUDE.md` (project root). Highlights:

- Edit existing files in preference to creating new ones; keep changes scoped to the task.
- No comments unless the *why* is non-obvious. Don't narrate what well-named code already says.
- No backwards-compatibility shims unless explicitly requested.
- For Python: Black + ruff. For TypeScript/JavaScript: project's Prettier + ESLint config. For Rust: `cargo fmt` + `cargo clippy`.
- Run the test suite before opening a PR. CI will reject unformatted or lint-failing code.

## Submitting a change

1. Fork the repository and create a feature branch.
2. Make your change. Add tests where appropriate.
3. Run the local checks (lint, format, tests) — the per-repo `README` documents the exact commands.
4. Open a pull request against `main`. Describe the *why* in the PR body, not the *what* — the diff already shows the *what*.
5. Ensure every commit carries a `Signed-off-by` trailer (`git commit -s`) — the DCO bot checks this.
6. A maintainer will review. Expect feedback; we keep the bar high because every change becomes part of the shipped product.

## CI & Merge Readiness

A PR is ready to merge when every required workflow is green on the PR's HEAD commit. This repo's CI is small — three real merge gates plus three release-time workflows. Don't conflate them.

### Merge gates

These must be green on your PR before merge:

- `commitlint.yml` — runs on every PR (`commitlint`). Hard-enforces conventional-commits via `@commitlint/config-conventional`. PRs with non-conforming commit messages must rewrite history before merge. (The *why* — release-please derives version bumps from these — lives in [`## Releasing`](#releasing).)
- `rust-ci.yml` — `cargo fmt --check`, `cargo clippy -- -D warnings`, `cargo build --workspace --all-targets`, `cargo test --workspace` on `ubuntu-latest` (`rust-ci`). **Runs on every PR.** Its `pull_request:` trigger carries no path filter, deliberately: branch protection matches check-runs created by the `pull_request` event, so a path-filtered trigger that doesn't fire leaves the required check permanently "missing" and unsatisfiable short of admin bypass. The `paths:` list in that file (`Cargo.toml`, `Cargo.lock`, `rust/**`, `rust-runner-client/**`, `rust-vision-core/**`, `code-graph/**`, `fleet-nouns.toml` and `.github/scripts/fleet-nouns-portability.*` (validated only by a `rust/tests` test and this workflow's cross-engine step), `glossary/**` (validated only by `rust/tests/glossary_source.rs`), and the workflow file) filters the **push-to-`main`** trigger only — and it enumerates the whole cargo workspace, because a version that omitted two members once let a break land on `main` uncompiled.
- `schema-drift.yml` — regenerates the TS + Python bindings via the qontinui-runner codegen script and fails on drift (`check-drift`). **Also runs on every PR** — same no-path-filter reasoning. Its `paths:` list — `rust/src/**`, the workflow file, **and both generated directories** (`ts/src/generated/**`, `src/qontinui_schemas/generated/**`) — likewise filters only the push-to-`main` trigger. The generated directories are load-bearing there rather than tidiness: a bindings-only PR (the whole class the sibling resolver exists to unblock) touches neither of the other two entries, and since `candidate-ci.yml` excludes `check-drift` from candidate refs, that push run is the only post-merge measurement this gate ever gets. If it goes red, regenerate locally via the qontinui-runner sibling checkout (or download the `regenerated-bindings` artifact that the failing run uploads) and commit the result.

  **If the bindings you are committing belong to a type that does not exist on qontinui-runner `main` yet, regenerating cannot help you** — and that is the common case for a "regenerate bindings for `<type>`" PR, because the Rust type is authored in qontinui-runner and this repo carries only the generated output. Regenerating against runner `main` *deletes* the very files your PR adds, so `check-drift` reds no matter what you push here. The missing input is in the other repo.

  Declare the pair instead. Label **this** PR `coord:downstream-of=qontinui-runner#<n>` (use the `coord-pr-label` skill — it validates the namespace before sending), naming the runner PR that authors the type. `check-drift` then regenerates against **that PR's** tree instead of runner `main`, and it re-runs automatically on the `labeled` event — no manual re-run needed. The same label is what tells coord to land the runner PR first, so satisfying this gate produces the correct cross-repo landing order rather than being extra bookkeeping. The run's summary states which runner tree it used, so check there before believing either colour.

  **Both merge orders are followed.** `check-drift` asks a question about the *pair* — "do the checked-in artifacts match what the paired tree generates" — so it must read the declared tree whichever side lands first, and since 2026-08-27 it does (`accept-trailing-sibling` is passed at the resolver step). All four label forms resolve; one edge is enough, because a coord dep-edge is visible from both ends, which is what lets a single declaration serve both repos' gates.

  | Which of the pair lands FIRST | Label **this** PR… | …or label the **runner** PR |
  | --- | --- | --- |
  | The runner PR — it authors a type this PR carries bindings for | `coord:downstream-of=qontinui-runner#<n>` | `coord:upstream-of=qontinui-schemas#<n>` |
  | **This** PR — the runner adapts afterwards | `coord:upstream-of=qontinui-runner#<n>` | `coord:downstream-of=qontinui-schemas#<n>` |

  Declare **one** direction. A pair declared in both is a cycle in coord's dependency graph that would hold both PRs forever, so the resolver hard-fails on it rather than quietly picking a side.

  So if you declared a pair and the run still reports `declaration=none`, **direction is no longer a possible explanation** — it was the right first guess before 2026-08-27 and it is now a dead end. What remains: no coord dep-edge label on either PR, a malformed value, or one naming a **closed** or nonexistent PR.

  A green `check-drift` against a declared sibling is a claim about a tree that **hasn't landed**. When this PR is the one that lands FIRST, the push run on `main` afterwards regenerates against runner `main`, which does not register your type yet, so it deletes your bindings. Until 2026-10-13 that read red, and while `main` is red coord holds *every* PR in this repo (measured 2026-08-30: ~33h after qontinui-schemas#144; and again four times in twelve days in October).

  **Declare the wait in the same PR: `codegen/pending-registration.toml`.** Add one row per type your PR adds bindings for:

  ```toml
  [[pending]]
  type = "CliProfile"                             # exactly as the runner's add!("…") names it
  runner_pr = "qontinui/qontinui-runner#1990"     # the PR that registers it
  added = 2026-10-12                              # a date between this PR's creation and today (UTC)
  schemas_pr = "qontinui/qontinui-schemas#212"    # this PR
  ```

  `check-drift` enforces it: when it resolved a TRAILING runner declaration it requires a row for every binding file this PR adds, naming exactly that declared runner PR, naming **this** PR as `schemas_pr`, and already ACTIVE-eligible (the PR open, its head registering the type). On a miss it prints the rows to paste, with both PR numbers filled in. On `main`, a row lets arm 2 accept the deletion of exactly that type's 2 files (`ts/src/generated/<T>.d.ts`, its `per_type/<module>.py`) and 3 barrel lines, and only while the runner PR is open, its head registers the type, and the row is at most 14 days old. Anything else — a binding regenerated *differently*, any other barrel line, any other file — still reds. Each run's summary lists every row as `ACTIVE`, `INERT (<reason>)` or `STALE`. When the runner PR lands the row reads `STALE`; delete it (the daily `pending-registration-audit` workflow reds until you do, without holding any PR). The full contract is in the file's header and in `scripts/pending_registration.py`.

  If `main` is red on `check-drift` for some OTHER reason, clearing it needs a **re-run of the failed push run** (`gh run rerun --failed <run-id>`) once the cause is fixed — a re-run re-executes at the same sha, so against an unchanged world it just reproduces the red. A re-run keeps `event: push`, which is what coord ingests as a baseline; `gh workflow run schema-drift.yml --ref main` refreshes the GitHub checkmark but writes no baseline at all (`establishes_main_baseline` accepts `event == Some("push")` and nothing else — qontinui-coord `crates/coord/src/ci_baseline.rs`), so it leaves coord red while looking like it worked.

  **The sanctioned-break exception: coord re-runs it for you.** When this repo's `main` reds because a breaking schemas PR landed BEFORE its declared consumer adaptation — the sanctioned order, declared with `coord:upstream-of=qontinui-runner#<n>` **on the schemas PR** — coord re-runs it for you. When that adaptation lands (coord-recorded, after the red run's latest attempt started), and the red is a genuine failure of a push run whose `head_sha` is the schemas PR's land sha or a later schemas land's, coord's red-main self-heal re-runs the failed push run's jobs once; the re-run keeps `event: push` and re-reads runner `main` live, so it now measures against the adaptation and `main` clears. Coord latches it per landed adaptation in the `red_main` alert's `detail.adaptation_reruns.<workflow>` (at most 3 per episode and workflow), on the `auto_fix_red_main` arm (default ON), and only for workflows listed in [`.qontinui/cross-repo-gates.toml`](.qontinui/cross-repo-gates.toml) at the red run's head sha (today `runner-consumer-check` and `schema-drift`). The edge lives as long as the schemas PR's `coord:upstream-of` label: removing it from a merged PR disables the re-run. It does **not** fire for a `coord:downstream-of` declaration on the consumer PR alone, an undeclared break, an adaptation landing more than ~7 days after the schemas PR (coord only looks back 7 days from the schemas land), a workflow the file does not list, a red whose run did not measure the schemas PR, or a red with some other cause. It also fails closed (no re-run until a later tick reads it) when coord cannot read the declaration file, the run's start time or the schemas PR's land sha — for those, `gh run rerun --failed` on the failed push run (after the cause is fixed) remains the remedy. The mechanism: qontinui-coord `crates/coord/src/stuck_pr_watcher/adaptation_rerun.rs`.

  **This is not a `schema-drift` quirk.** coord's baseline table is keyed per repo and workflow name, and `establishes_main_baseline()` inspects only the event — so a `workflow_dispatch` of *any* push-triggered gate in this repo, `rust-ci` very much included, refreshes that workflow's badge and leaves coord holding every PR. `rust-ci`'s dispatch is the one an operator reaches for on a red `main`, and it is the wrong lever. Whichever gate reddened `main`, the remedy is the same: `gh run rerun --failed` on *its* failed push run (unless coord's sanctioned-break re-run above already covers it).

  One more asymmetry to expect when the runner PR TRAILS: its head is not merged with runner `main`, so a red here can come from an unrelated type whose codegen input moved on `main` since that head branched. Check that before regenerating anything.

Both are therefore green-or-blocking on *every* PR, not just Rust-touching ones. "Required when it runs" is still the rulesets default in general — checks that didn't trigger don't show as `pending` and don't block merge — but for these two the antecedent is always satisfied. Don't reach for an admin bypass on the theory that one of them "shouldn't have fired".

### Not merge gates

These three are release-time, not PR-time. See [`## Releasing`](#releasing) for full mechanics; the one-liners below exist only so the merge-gate set above isn't conflated with them:

- `release-please.yml` — runs on push to `main` to maintain the release PR.
- `publish.yml` — `ts-v*` tag-triggered npm publish.
- `publish-rust.yml` — `rust-v*` / `rust-runner-client-v*` tag-triggered crates.io publish.

If any of the three goes red on a tag push, that's a release-time problem — file an issue but don't treat it as merge-blocking on unrelated PRs.

### Test locally first

For changes that touch Rust:

```bash
cargo fmt --all -- --check
cargo clippy --workspace --all-targets -- -D warnings
cargo build --workspace --all-targets
cargo test --workspace
```

Those four commands are not just a convenience list — they are duplicated, as argv arrays, in [`.qontinui/ci.toml`](.qontinui/ci.toml), the manifest the runner-as-CI-node lane executes when a build is dispatched to a machine instead of to GitHub Actions. **If you change a gate command in `rust-ci.yml`, change it there too, in the same PR.** Nothing enforces this: the manifest is read by the runner at dispatch time and never by CI, so drift between the two lanes is silent. That file's header also records which gates the lane deliberately cannot mirror, and why.

For changes that touch `rust/src/**`, the schema-drift check will fire in CI. To pre-flight it locally you need both `qontinui-schemas` and `qontinui-runner` checked out as siblings, plus the same `datamodel-code-generator` version CI uses:

```bash
pip install 'datamodel-code-generator==0.57.0'
bash qontinui-runner/src-tauri/scripts/generate_types.sh
git -C qontinui-schemas diff --exit-code -I '^#   timestamp:' \
    ts/src/generated src/qontinui_schemas/generated
```

The version pin matters — unpinned upstream releases tweak Pydantic output and surface as spurious drift. If you don't have qontinui-runner cloned, the CI run is your check.

### Editing `fleet-nouns.toml`

[`fleet-nouns.toml`](fleet-nouns.toml) is data read by lints in **other** repos, so a green PR here is only half the change. Pre-flight it locally, from the repo root, with the same two commands `rust-ci`'s cross-engine step runs (needs `python3` and `node` on PATH):

```bash
FLEET_NOUNS_MATRIX_OUT=/tmp/fleet-nouns-rust.json \
  cargo test -p qontinui-types --test fleet_nouns_vocabulary \
  hit_matrix_for_the_cross_engine_check
python3 .github/scripts/fleet-nouns-portability.py /tmp/fleet-nouns-rust.json
```

(`cargo test --workspace` runs the Rust half, `rust/tests/fleet_nouns_vocabulary.rs`, on its own.)

**Merging here changes no consumer's CI verdict.** Each consumer's CI reads the file at a *pinned* schemas commit, not at this repo's `main`, and the two pin shapes behave differently:

- **sha256-pinned** consumers pin the file itself by ref **and** digest. A digest mismatch is red; they read the pinned blob locally as well as in CI, and an advisory drift step warns when schemas `main` has moved away from the pin.
- **Sibling-pinned** consumers read `../qontinui-schemas/fleet-nouns.toml` from the SHA-pinned sibling checkout they already build against. That pin covers CI only: locally they read whatever commit your sibling checkout is on, and nothing warns them that `main` has moved.

An edit therefore reaches a consumer's CI only when that consumer bumps its pin, in its own PR, where its own ratchet re-counts against the new patterns. So:

- A pattern fix or a new class is **not live** until every consumer that should see it has bumped. Find them with `gh search code --owner qontinui fleet-nouns` rather than from a list here — it searches default branches only, so a consumer still adopting the file in an open PR will not show, and it also returns non-consumers (plans, docs) — and open (or declare, via `coord:upstream-of=<repo>#<n>`) the bump PRs. Some sibling-pinned consumers bump on their own (coord's `schemas-pin-bump.yml` opens its pin + lock bump PR on a schedule and on each schemas release), so check for an open bump PR before opening one by hand.
- The digest covers the **whole file**, comments included. Existing pins stay valid (they name an immutable ref), but a comment-only edit fires every drift warning and forces each consumer's next bump to re-pin the `sha256` — batch header edits with a substantive change rather than landing them alone.
- Renaming or removing a class `id` breaks any consumer that keys an allowance or a disposition on it, and widening a `pattern` raises their counts. Either one reds or re-baselines the consumer at bump time, which is the intended place to settle it — say in this PR which consumers will need re-baselining.

### Active workstream awareness

CI is a shared surface. Before opening a PR that touches `.github/workflows/` or anything CI-adjacent, check what's already in flight:

```bash
gh pr list --repo qontinui/qontinui-schemas --state open
```

If there's a related open PR, coordinate (or rebase onto it) rather than opening a parallel attempt.

### Branch protection

The merge-gate set above is mechanically enforced by the `main-merge-gates` Repository Ruleset on `qontinui-schemas` `main` (ruleset id `16104588`, [admin UI](https://github.com/qontinui/qontinui-schemas/rules/16104588)). The rule blocks force-push, branch deletion, and any merge to `main` whose PR doesn't have these check contexts green:

- `commitlint` — required on every PR.
- `rust-ci` — required on every PR. Its `pull_request:` trigger has no path filter (see [`### Merge gates`](#merge-gates)); the `paths:` list in `rust-ci.yml` scopes the push-to-`main` trigger, not this one.
- `check-drift` — required on every PR, for the same reason. `schema-drift.yml`'s `paths:` list (`rust/src/**` plus the workflow file) likewise scopes only its push trigger.

Required-when-run is the rulesets default: checks that didn't trigger on a PR don't show as `pending` and don't block merge. For these three the trigger always fires, so in practice all three are always required. PRs also have to go through a pull request — direct push to `main` is blocked.

#### Admin bypass

The ruleset has `OrganizationAdmin` as a `bypass_mode: always` actor. The org owner (currently jspinak) can override any rule — required checks, force-push block, deletion block — without going through the gate. This exists for two reasons:

1. **Solo-maintainer rescue.** With one admin, getting locked out by a misconfigured rule has no recovery path short of GitHub Support.
2. **Human-policy escape valve.** Some merge decisions are judgment calls the ruleset can't natively express (e.g. a release-please flow, a surprise GitHub Actions context rename, a documented hosted-runner pathology). An admin override is the mechanical answer for those cases.

If you find yourself overriding routinely, the rule is wrong, not the override. Fix the rule.

#### How to override (admin runbook)

When you legitimately need to merge a red PR — documented infrastructure block, in-flight project-side fix, etc. — and the escape-valve criteria above are satisfied:

1. Confirm the failure matches a tracked plan or open issue and link it in the PR description.
2. Click `Merge` on the PR. GitHub surfaces a "Bypass branch protections" prompt for org admins. Select "Bypass and merge."
3. Note in the merge commit message which rule was bypassed and why.

If a rule fires unexpectedly — e.g. a `.github/workflows/*.yml` job was renamed and the check context the ruleset pins no longer matches — update the ruleset, don't override repeatedly. Renaming a workflow job is a silent ruleset break: the ruleset references check contexts by name (`commitlint`, `rust-ci`, `check-drift`), and those names follow each workflow file's `jobs.<id>`. Sync the ruleset whenever those rename.

#### release-please PRs always need admin-bypass

`release-please.yml` opens its release PR (`chore: release main` on the `release-please--branches--main` branch) using the default `GITHUB_TOKEN`. GitHub's loop-prevention rule suppresses downstream workflows on bot-opened PRs using `GITHUB_TOKEN`, so **`commitlint` never fires on the release-please PR** — `gh api .../commits/<head>/check-runs` returns `total: 0`. With the required-checks rule live, the release PR can never go green naturally; merging it requires the admin "Bypass and merge" path every time. This is expected; it's exactly the kind of human-judgment escape valve the bypass exists for. If release frequency makes the bypass routine and the friction is real, switch `release-please.yml` to a PAT (workflow scope) or GitHub App `token:` so the PR is opened under a non-`GITHUB_TOKEN` identity and `commitlint` fires naturally.

### Quick checklist before clicking merge

- [ ] Local `cargo fmt --check`, `cargo clippy -- -D warnings`, `cargo build --workspace --all-targets`, `cargo test --workspace` pass on whatever you're authoring on
- [ ] Commit messages conform to conventional-commits (`commitlint` will reject non-conforming ones)
- [ ] `rust-ci` green if it ran (or didn't run because no Rust paths matched)
- [ ] `check-drift` green if it ran (or didn't run because no schema paths matched)
- [ ] No open PR is doing the same work

## Releasing

This repo publishes three artifacts to two registries:

| Artifact | Path | Registry | Tag prefix |
|---|---|---|---|
| `qontinui-types` (Rust crate) | `rust/` | crates.io | `rust-v*` |
| `qontinui-runner-client` (Rust crate) | `rust-runner-client/` | crates.io | `rust-runner-client-v*` |
| `@qontinui/shared-types` (npm package) | `ts/` | npm | `ts-v*` |

Versioning and changelog generation are managed by [release-please](https://github.com/googleapis/release-please) in monorepo mode (`release-please-config.json` + `release-please-manifest.json`). Conventional-commits is a hard rule (enforced by `commitlint.yml` on every PR) — `feat:` → minor, `fix:` → patch, `feat!:` / `BREAKING CHANGE:` → major.

### The standard release flow

1. **Land conventional commits on `main`.** Each PR's commits are linted; merge whatever subset of `feat:` / `fix:` / etc. you want in the next release.
2. **release-please opens a release PR** (`chore: release ...`) on every push to `main`. The PR contains version bumps in the Cargo.toml's / package.json + auto-generated CHANGELOG entries derived from the commits since the last release.
3. **Review the release PR carefully** — read the version bumps, read the CHANGELOG entries. Edit them if needed (release-please respects manual edits).
4. **Merge the release PR.** This:
   - Creates per-component tags: e.g. `rust-v0.1.2`, `rust-runner-client-v0.1.0`, `ts-v0.2.4`.
   - Tag pushes fire `publish-rust.yml` (Rust crates) or `publish.yml` (TS package).

The publish workflows: re-run full `rust-ci.yml` on the tagged SHA (F2 hard gate), check whether the version is already on the registry (skip-if-published guard), run `cargo publish --dry-run` (F4 packaging pre-flight), then the real `cargo publish`, authenticated with a ~30-minute crates.io Trusted Publishing token minted from the job's GitHub OIDC identity by `rust-lang/crates-io-auth-action` (no repo secret; see "Provisioning credentials"). Any failure leaves the registry unchanged.

**No auto-merge on release PRs.** The release PR is the human gate; auto-merging it defeats the purpose. `cargo publish` is irreversible — `cargo yank` only hides the version, it does not free the version number for reuse.

### Manual override (emergency / anchor tag)

For situations where release-please isn't appropriate — emergency hotfix, a new crate's release-please anchor tag (its first version is an owner-local `cargo publish`; see "Pre-release / RC channel"), or a publish retry — bypass the release PR and tag directly. **Three files must move in lock-step:**

1. `<crate>/Cargo.toml` (or `package.json`) — version bump.
2. `release-please-manifest.json` — the component entry must match the new version.
3. The tag `<component>-v<version>` on the merge SHA (which also fires the publish workflow and creates the GitHub release). **The tag, not `last-release-sha`, is what anchors release-please** — see "Why `last-release-sha` matters — and what actually anchors a release" below. Setting the component's `last-release-sha` in `release-please-config.json` is optional bookkeeping; it is not consulted once a manifest version is set.

If you skip step 3, release-please's next "chore: release main" PR will re-propose every conventional commit in the component's history, including the change you just shipped — see PRs #34 → #35 → #36 → #37 (2026-05-10) for the full thrash and recovery, and qontinui-schemas#160 (2026-09) for the same shape reached through a release PR that landed untagged.

Recommended flow — prep PR + tag from main, mirroring phases 10a/b/c of `qontinui-dev-notes/rust-release-engineering`:

```bash
git checkout -b chore/types-0.1.3 origin/main

# Bump the version in Cargo.toml + manifest, refresh Cargo.lock.
cargo update -p qontinui-types
git commit -am "chore: release qontinui-types 0.1.3"
git push -u origin chore/types-0.1.3
gh pr create --title "chore: release qontinui-types 0.1.3"
# review, merge — note the squash-merge SHA (e.g. 7cf1daf)

# After merge, tag from main:
git checkout main && git pull
git tag rust-v0.1.3
git push origin rust-v0.1.3
# Tag fires publish-rust.yml → verify-ci → F4 dry-run → cargo publish

# The tag above is the anchor release-please reads. (Historical step 4 —
# a follow-up PR bumping rust.last-release-sha in release-please-config.json
# — is optional bookkeeping: that key is not consulted once a manifest
# version is set. See "what actually anchors a release" below.)
```

Or use the `workflow_dispatch` escape hatch (skips the tag, fires the workflow directly):

```bash
gh workflow run publish-rust.yml -f crate=both
gh workflow run publish-rust.yml -f crate=qontinui-types
gh workflow run publish-rust.yml -f crate=qontinui-runner-client
```

Both paths still go through the F2 + F4 gates.

#### Why `last-release-sha` matters — and what actually anchors a release

release-please decides which version to propose by scanning conventional commits
for each component's path since that component's **latest release**, and it
finds the latest release by looking for a GitHub release / tag named
`<component>-v<manifest-version>` (in `manifest.ts`: recently merged release
PRs first, then GitHub releases, then tags). The manifest tells release-please
"we're currently at vN"; the tag named after vN tells it *where* vN is. A
per-package `last-release-sha` is **not** consulted on that path once a manifest
version is set (see "Bootstrapping a new release-please component" below) — it
was believed to be the anchor when the paragraph above this one was written, and
the 2026-09 incident below proved it is not.

When the tag for the manifest version is missing, release-please falls back to
walking the **entire** history for that path and re-proposes every conventional
commit ever made — including any old `feat!` — so a stale anchor shows up as a
wrong, usually *major*, bump plus a changelog reaching back to the first commit.
Two ways to get there:

- **A manual-override release shipped without the tag** (the case the recipe
  above exists for) — the fix is step 3 of that recipe, the tag.
- **A release PR that landed without GitHub marking it merged.** coord lands PRs
  by rebase + push to `main`; when that rebase rewrites the release PR's SHA
  (its tip was behind `main`), GitHub never records the merge, so release-please
  never creates the release or tag for the version that just landed. Its next
  run then re-derives the bogus major, force-pushes it onto the same open PR,
  and the consumers' version bounds turned five checks red with a
  version-resolution error (qontinui-schemas#160, 2026-09-02 → 09-07,
  10+ coord `ci-not-green` cycles). The `release-pr-sanity` workflow now fails
  a release PR with this recipe when a base manifest version of a package in
  `release-please-config.json` has no tag. A manifest row with no package there
  (`ci-exec`, written by the cargo-workspace plugin, `publish = false`) never
  gets a tag and is skipped:
  1. find the landed release commit —
     `git log --format='%h %an %s' -3 -- release-please-manifest.json`;
  2. create the release release-please would have, for each component:
     `gh release create <component>-v<version> --target <sha> --title '<component>: v<version>' --notes "<CHANGELOG section>"`;
  3. `gh workflow run release-please.yml --ref main`;
  4. close the stale release PR if release-please leaves it unchanged (it only
     rewrites on a body change). **Never** land the bogus bump: its proposed
     versions come from the whole history and are not trustworthy.

**Consumer version bounds (and why a REAL major must not wedge anyone).**
The target state is that consumers of these crates depend on them as bare
`path =` dependencies on a sibling checkout, with **no `version =` bound**. A
bound on a path dep can only refuse the sibling, never select one. When
release-please computed a real 2.0.0 (qontinui-schemas#169, 2026-09-13),
every `<2.0.0` bound wedged the release PR and all of its consumers, and
nothing moved them. What protects a consumer is the `consumer-gate` compile
check, not a range.

Where each consumer stands (verified against `origin/main` 2026-09-20):

| Consumer | Bounds |
|---|---|
| qontinui-coord | none |
| qontinui-supervisor | none — removed by qontinui-supervisor#188 |
| qontinui-runner | none — removed by qontinui-runner#1525: seven `version =` bounds across `src-tauri/Cargo.toml` and the four `crates/*/Cargo.toml` that depend on schemas |

Every consumer is now unbounded, so a `qontinui-types` major no longer needs any
consumer's BOUND widened before the release PR can go green — which is the whole
point of removing them. That is narrower than "needs no consumer touched": the
`consumer-gate` compile check still can, and should, go red on a genuinely
breaking major, and the answer there is a consumer adaptation, never a range. Do
not add a new `version` bound to a consumer's schemas path dep; that re-creates
the wedge.

Note the asymmetry while you are here: `consumer-check`'s matrix covers only
qontinui-runner and qontinui-supervisor, so a `qontinui-types` major is never
proved against qontinui-coord *on this side*. coord is not unprotected — it PINS
the schemas sibling (`qontinui-coord/.github/sibling-pins.conf`) and takes a new
schemas commit only through a commit that moves the pin and `Cargo.lock`
together — automatically via `schemas-pin-bump.yml`, or by hand via
`schemas-pin.sh rewrite` inside a coord PR. Either way coord's own CI compiles it
at the new pin. So a break surfaces as a red PR in coord — usually
`chore/schemas-pin-bump`, within a cron cycle (`23 */6 * * *`, longer if a bump
PR is already open, since the workflow comments rather than moving an open
branch) — rather than as coord main going red with no coord commit, the failure
the pin exists to prevent and which a `qontinui-types` release caused five times
before it. It never reds the schemas PR. `schemas-pin-bump.yml` also accepts a
`repository_dispatch` of `schemas-released`, but this repo sends none, so the
cron is the only automatic trigger today.

Do not trust this table over the repos. Re-check in each of the four checkouts —
`git grep` exits 1 on no match, so the "returns nothing" case is a non-zero exit,
which matters if you lift this into a `set -e` script:

```bash
git fetch origin && \
git grep -nE 'qontinui-(types|code-graph|vision-core|runner-client).*version' origin/main -- '*Cargo.toml'
```

The `git fetch` is not optional: `origin/main` is a local remote-tracking ref, so
without it you get a confident answer about whatever you last fetched. It should
return nothing in qontinui-coord, qontinui-supervisor and qontinui-runner, and
exactly one line in this repo (the `rust-runner-client` bound below).

One shape the regex cannot see: it matches `version` only on the same line as the
crate name, so a bound written as a `[dependencies.qontinui-types]` section would
read as unbounded. No consumer uses that form today — every schemas dep in all
four repos is a single-line inline table — so this is a caveat on the census, not
a hole in the table.

The one bound that stays is in this repo. `rust-runner-client` is published
to crates.io, and `cargo publish` needs a `version` on its `qontinui-types`
path dep. **release-please owns that line**: its `cargo-workspace` plugin
rewrites the requirement to the new version inside the release PR itself,
patch-bumps `qontinui-runner-client`, and regenerates the root `Cargo.lock`.
So do not hand-widen it. `rust-ci` checks the lock with `cargo fetch --locked`,
and `publish-rust.yml` makes the runner-client publish wait until the required
qontinui-types version is on crates.io.
The one exception is a feature PR that hand-declares the next `qontinui-types`
version so a consumer's sibling pin can tell it from `main`: when that version
is a MAJOR, this bound moves to it in the same commit (a `^N` bound cannot
select N+1), and release-please later rewrites it to the same value. Such a
hand-declared version must equal what release-please computes from the tagged
manifest anchor over EVERY unreleased commit under the component's path, not
just this PR's (the highest of: `fix` = one patch, `feat` = one minor, `feat!` =
one major above the anchor), never stack on another unreleased hand bump, and
never touch `release-please-manifest.json`.

**On a qontinui-types MAJOR, give runner-client a real version too.** The
plugin always PATCH-bumps a dependent, so 0.2.0 would become 0.2.1 while its
public API, built on `qontinui-types::wire`, changes major under it. A
crates.io user on `^0.2` would then silently pick up qontinui-types 2.x. Land
a commit touching `rust-runner-client/` with a `Release-As: 0.3.0` footer in
the same release. A `feat!` does not do this: without `bump-minor-pre-major`,
release-please turns a breaking change on a 0.x crate into 1.0.0. Plan:
`2026-09-13-schemas-major-release-wedges-consumers`.
`release-pr-sanity` fails the release PR if runner-client's minor did not move.

The footer only counts while nothing but trailers follows it to the end of the
message; a blank line does not protect it from later prose. `git cherry-pick -x`
appends `(cherry picked from commit …)` after it, and release-please then reads
no `Release-As` at all, without any error. That
happened to the 0.3.0 commit (`f6107595`) when #269 carried it over from #206,
so release PR #262 proposed runner-client 0.2.14. To carry such a commit to a new
branch, cherry-pick it without `-x`, or remove that line from the message. A
`Rebased-By:` trailer added at land is harmless. The check is the release PR
itself: it must name the version you asked for, and if it does not, land another
commit with a clean footer. The type can stay `docs`, because a commit carrying
this footer is listed in the changelog even though `docs` is otherwise hidden.

The ergonomics of skipping the anchor: every override generates one stale
"chore: release main" PR proposing the wrong version that you close by hand. The
ergonomics of doing it: one tag.

### Pre-release / RC channel

A crate that does not exist on crates.io yet cannot be published by `publish-rust.yml`: Trusted Publishing only authorizes uploads to an existing crate. Its first version is an owner-local `cargo publish`, after which the owner registers the trusted publisher (see "Provisioning credentials") and tag-driven publishing works from the second version on.

The first publish of any new crate to crates.io should ship as `-rc.1` first, validate the registry round-trip (consumer pulls from crates.io, integration works), then promote to stable. This is decision 5 in `qontinui-dev-notes/rust-release-engineering/SESSION_PROMPT.md`. For a NEW crate that `-rc.1` is the owner-local first publish above; its tag is then only the release-please anchor (the workflow's skip-if-published guard no-ops the run). Tag-driven RC publishing, as in the example below, applies to a crate that already exists.

```bash
# Existing crate: bump rust/Cargo.toml to 0.1.2-rc.1 + update manifest
git tag rust-v0.1.2-rc.1 && git push origin rust-v0.1.2-rc.1

# Validate by adding the RC to a throwaway test repo:
#   qontinui-types = "=0.1.2-rc.1"
# and `cargo build`-ing.

# Phase 10 promotion: bump to 0.1.2 and re-tag.
git tag rust-v0.1.2 && git push origin rust-v0.1.2
```

**Cross-crate RC dependency wrinkle.** When `qontinui-types` is at an RC version on crates.io but `qontinui-runner-client` needs to consume it (e.g. while a runner-client release depends on a types RC), Cargo's caret range `^0.1` does NOT match pre-release versions like `0.1.2-rc.1` — pre-releases require an explicit pre-release version specifier. Pin runner-client's `qontinui-types` dep to `=0.1.2-rc.1` for the duration of the RC, then change it back to `^0.1.2` after the types crate promotes to stable.

### Bootstrapping a new release-please component

Adding a new package to `release-please-config.json` and `release-please-manifest.json` does **not** by itself give release-please enough state to behave correctly. release-please's monorepo strategy needs an *anchor tag* per component (`<component>-v<manifest-version>`) — without one, it falls back to walking all of git history for that component's path and applies conventional-commit rules from the very beginning, which routinely produces wrong bumps (e.g. attributing the commit that *introduced* the package as a `feat:` and proposing a minor bump on its first appearance).

The `bootstrap-sha` and `last-release-sha` per-package config keys are documented but are **not** honored on this code path once the manifest version is set; they only apply in narrower scenarios. In practice, the only reliable bootstrap is to do the new component's first release manually (the same direct-tag ceremony described above under "Manual override"):

1. Bump the new component's `Cargo.toml` / `package.json` to the intended first-publish version, in lockstep with `release-please-manifest.json`.
2. Open + merge a `chore:` PR with those bumps.
3. Tag the merge SHA as `<component>-v<version>` and push the tag — this fires the publish workflow and creates the first GitHub release. For a Rust crate that is not on crates.io yet, the workflow cannot publish it (Trusted Publishing needs an existing crate): publish that first version from an owner's machine with `cargo publish` and register the trusted publisher before tagging.
4. From then on, release-please finds the anchor tag, walks only post-tag commits affecting the component's path, and proposes correct bumps.

Until step 3 lands, expect release-please to open release PRs proposing wrong bumps on the new component. Force-close them; they'll be regenerated correctly once the anchor tag exists.

### When a publish fails

`cargo publish` is irreversible. The recovery options:

- **Bug found post-publish, version still healthy enough to ship:** open a follow-up PR, let release-please bump to the next patch (`0.1.2` → `0.1.3`), re-publish.
- **Bug makes the version actively dangerous:** `cargo yank --version 0.1.2 qontinui-types` makes the version invisible to new dependency resolutions but does NOT free the version number for re-publish. Then bump to `0.1.3` and re-publish.
- **Workflow failed before the real publish (e.g. dry-run caught an issue):** fix the issue, push a new tag (re-tagging is fine since the workflow's skip-if-published guard makes re-runs safe).

The `cargo publish --dry-run` step (F4) catches the most common failure modes (missing license file, malformed manifest, unbuildable extracted package) before the real publish ever runs. Treat a dry-run failure as a normal CI failure.

### Provisioning credentials

- **crates.io trusted publishing** (OIDC): `publish-rust.yml` mints a short-lived token per job with `rust-lang/crates-io-auth-action`, so there is no repo secret to provision or rotate. A crate owner registers, once per crate at crates.io → crate → Settings → Trusted Publishing, a GitHub publisher with owner `qontinui`, repository `qontinui-schemas`, workflow `publish-rust.yml` and no environment, and enables **Trusted Publishing only** on the same page so token uploads are refused. The long-lived token this replaced expired silently: every `rust-v*` tag from 1.2.0 through 1.9.0 failed at upload with `the remote server responded with an error (status 403 Forbidden): authentication failed`.
- **npm trusted publishing** (OIDC): `publish.yml` uses GitHub Actions' OIDC integration with npm, no static token required. See npm's "Trusted Publishers" documentation if the OIDC trust needs to be re-established.

## Reporting bugs / requesting features

Open a GitHub issue. For security vulnerabilities, please email the maintainers directly rather than filing a public issue.

## Code of conduct

Be kind. Be specific. No harassment. Discussions stay on the technical merits.
