//! # qontinui-types
//!
//! Canonical DTO types shared across the Qontinui stack.
//!
//! Rust is the **single source of truth**. TypeScript and Python bindings are
//! generated from the JSON Schemas emitted by `schemars` on these types;
//! regenerate with `qontinui-runner/src-tauri/scripts/generate_types.sh`,
//! which drives the compilers in `qontinui-schemas/scripts/`.
//!
//! ## Conventions
//!
//! - Every field that is optional on the wire uses
//!   `#[serde(default, skip_serializing_if = "Option::is_none")]` so absence and
//!   `null` are distinguishable and round-trip faithfully.
//! - Dates and times are ISO 8601 `String`s. Do **not** introduce
//!   `chrono::DateTime<Utc>` here — it complicates JSON Schema output and
//!   couples the DTO layer to a particular chrono version. The types crate is a
//!   wire-format layer, not a domain model.
//! - UUIDs are `String`s (wire-format), not `uuid::Uuid`. Same reason.
//! - Polymorphic step arrays use `Vec<serde_json::Value>`. JSON Schema emits
//!   `{ "type": "array", "items": {} }` → `unknown[]` in TS, `list[Any]` in
//!   Python. Typed step discriminated unions are a future migration (Wave 4).
//!
//! Drift between these Rust sources and the checked-in TS/Python bindings is
//! caught in CI by `.github/workflows/schema-drift.yml`, which regenerates
//! the bindings on every PR touching `rust/src/**` and fails if `git diff`
//! reports any non-timestamp change. The codegen toolchain (Tauri Linux deps,
//! datamodel-code-generator version) is pinned in that workflow — bump the
//! pins deliberately when upstream output changes.
//!
//! ## The functional-spec-contract v0 artifact set (frozen 2026-06-13)
//!
//! Three modules form the keystone contract for the website → mobile
//! regeneration program (`2026-06-13-functional-spec-contract.md`):
//!
//! - [`functional_spec`] — **Artifact 1**, the backend-agnostic [`functional_spec::FunctionalSpec`]
//!   that comprehension writes and generation reads. Its `ui_states` / `navigation`
//!   reuse [`ir`]`::{IrState, IrTransition}` (a literal type-level superset of the IR).
//! - [`completeness_verdict`] — **Artifact 2**, the Completeness Rubric +
//!   [`completeness_verdict::CompletenessVerdict`]. Borrows the `DriftVerdict` field
//!   vocabulary and embeds [`spec_check::SpecCheckResult`] for the UI dimension.
//! - [`priorities_profile`] — **Artifact 3**, the [`priorities_profile::Profile`] that
//!   parameterizes the generators.
//!
//! **v0 stability contract:** the `specVersion` / `profileVersion` fields are `"0"`.
//! Until they bump to `"1"`, changes are **additive-only** — new optional fields and
//! new enum variants only, never a rename, removal, or type change of an existing
//! field. (`deny_unknown_fields` is deliberately omitted on these three so a reader
//! tolerates a forward document.) Downstream plans #1 (app-gen), #2 (backend-gen),
//! and #3 (comprehension) build against this frozen interface in parallel.

pub mod accessibility;
/// Account-scoped **overrides** of the runner-embedded default agent commands
/// (`/vet-plan`, `/implement-plan`, …), plus their append-only version chain.
/// Resolution is user override → embedded default; a revert appends a new
/// version rather than mutating history. See
/// `2026-07-29-account-versioned-agent-commands.md`.
pub mod agent_commands;
/// The unified **agent text corpus** — one `kind`-discriminated text unit
/// (slash command, agent skill, agent definition, …) whose versions carry a
/// `relative path → text` file map. Supersedes [`agent_commands`], which stays
/// in place until the runner cuts over. See
/// `2026-08-20-fleet-served-agent-skills.md` Design decision 1.
pub mod agent_text_units;
pub mod ai_workflows;
pub mod app_events;
pub mod apps;
/// Build admission — the PURE decision core the runner's host broker uses to
/// admit cargo builds against measured host memory (and coord uses to explain
/// a host's verdicts). No I/O. See
/// `2026-10-06-builds-are-admitted-per-invocation-against-measured-host-memory.md`.
pub mod build_admission;
/// Build census — the PURE core that classifies who owns a build, rolls
/// builds up per owner class, and attributes a stalled host's capacity to a
/// class on positive evidence only. No I/O. See
/// `2026-10-21-every-build-on-a-box-has-an-owner-a-cost-and-a-bound.md`.
pub mod build_census;
pub mod canonical_hash;
/// Per-CLI AI-session handling — the [`cli_session::CliProfile`] manifest (one
/// record of session-behaviour facts per AI CLI), the
/// [`cli_session::SessionFailure`] taxonomy, and the shared
/// [`cli_session::CapabilityState`] tri-state. See
/// `2026-09-20-ai-session-handling-is-claude-shaped-provider-manifest-and-failure-taxonomy.md`.
pub mod cli_session;
/// Cloud twin contracts — worlds (prod / clone / fork), the allowlisted
/// CloudTrail-shaped audit projection (no field for a parameter value, only a
/// digest), the [`cloud_twin::SubstitutionBlock`] whose τ is computed never
/// stamped (private fields; the pure `compute` is its only constructor), and the rehearsal,
/// conformance and vendor-drift records. No TS/Python export yet — no
/// consumer. See `2026-10-11-local-cloud-as-twin-substrate.md` Phase 2.
pub mod cloud_twin;
/// Completeness **evaluation** — the deterministic rubric walk that turns a
/// [`functional_spec::FunctionalSpec`] + coverage evidence into a
/// [`completeness_verdict::CompletenessVerdict`] (node enumeration + gap diff +
/// per-section breakdown). The verify-phase rubric the website→mobile slice proves.
pub mod completeness_eval;
/// Completeness Rubric + Verdict — Artifact 2 of the functional-spec-contract
/// keystone. Scores a generated app against the [`functional_spec`] in spec
/// units; embeds [`spec_check`] for the UI dimension and borrows the
/// `DriftVerdict` field vocabulary. See
/// `2026-06-13-functional-spec-contract.md`.
pub mod completeness_verdict;
pub mod config;
pub mod constraints;
/// Canonical `DEV-*` dev-event outcome signatures (effect-side classification).
/// Companion to [`dev_states`]; same `UB-*`-style plain-enum template.
pub mod dev_signatures;
/// Canonical dev-environment state vocabulary (cause-side context) for the
/// dev-event cause-effect ledger. Plain Rust enum mirroring the
/// [`ui_bridge_diagnostics`] `UB-*` pattern — intentionally no DB, not codegen'd
/// to TS/Python. See `plans/2026-06-07-twin-dev-event-cause-effect-ledger.md`.
pub mod dev_states;
pub mod discovery;
/// Shared operation→endpoint derivation for the website→mobile regeneration program.
/// The single deterministic rule the app-generator (#1) and backend-generator (#2)
/// both call so the generated app's data layer and the generated backend's routes
/// agree without a runtime handoff. See `2026-06-14-app-generator-ir-inversion.md` /
/// `2026-06-14-backend-generator-from-spec.md` (the reconciliation block).
pub mod endpoint_for;
pub mod execution;
pub mod federation;
pub mod findings;
/// Functional Spec — Artifact 1 of the functional-spec-contract keystone: the
/// backend-agnostic contract between comprehension and generation. Reuses
/// [`ir`]`::{IrState, IrTransition}` for the `ui_states`/`navigation` section.
/// See `2026-06-13-functional-spec-contract.md`.
pub mod functional_spec;
pub mod geometry;
pub mod git_ops;
/// The product glossary, compiled in: [`glossary::GlossaryTerm`] and the
/// [`glossary::GLOSSARY`] table, generated from the repo-root
/// `glossary/terms.toml`. Typed ids let a [`refusal::Refusal`] cite only terms
/// that exist, and every surface renders definitions from its own build.
pub mod glossary;
/// Helper-task queue — human-judgment micro-tasks a runner emits for a
/// non-technical helper to answer (SpotCheck / Compare / WalkThrough / Describe
/// / Sort). See `2026-06-29-helper-task-queue-non-programmer-dev.md`.
pub mod helper_task;
/// Fleet calibration — the shared host fact types (workload-group pressure,
/// compile cache, build outcomes, build volume, leaks, disk use) and the pure
/// `/proc` + cgroup v2 + sccache parsers both the runner and the CI host agent
/// report through. See `2026-10-05-fleet-calibration-reversible-machine-tuning.md`.
pub mod host_calibration;
/// Host-derived cargo sizing — the ONE formula for `CARGO_BUILD_JOBS`, test
/// threads, a host's share across N concurrent builds, and the suggested
/// concurrent-build count. Moved from the runner's `ci_node::host_sizing` so the
/// runner, the supervisor and the bash wrappers (via a golden table) agree.
/// Pure arithmetic; only `host_sizing::probe` reads the host, behind the
/// `host-probe` feature. Not a schema type — nothing here is exported to TS or
/// Python. See
/// `2026-10-02-cargo-jobs-supervisor-build-pool-and-physical-disk-floors-follow-the-machine.md`.
pub mod host_sizing;
/// Image-slot specs — [`image_slot::ImageSlotSpec`], the declared contract of
/// one image placement (job, audience, contexts, geometry, style, content,
/// text and alt policy, check thresholds, and the asset bound to it). See
/// `2026-10-13-image-generation-and-visual-judgment.md` Phase 14.
pub mod image_slot;
pub mod ir;
/// Journey twin — observed edges between IR-named page configurations and
/// the frontier of seen-but-never-activated affordances. See
/// `2026-09-20-ui-bridge-represents-the-users-path-and-the-passage-of-time.md`.
pub mod journey;
/// The development-substrate ledger **envelope** v1 — the frozen,
/// versioned event contract every substrate writer emits
/// ([`ledger::LedgerEnvelope`], [`ledger::validate`],
/// [`ledger::chain_hash`]), pinned by a golden JSON Schema. Unrelated to
/// `ci-exec`'s executor step ledger. See
/// `2026-11-22-phase1-envelope-frozen-and-measurement-dispatch-proven.md`.
pub mod ledger;
pub mod mcp_config;
#[cfg(feature = "measurement-decl")]
pub mod measurement_decl;
pub mod memory;
pub mod orchestration_config;
/// The shared verdict vocabulary — `passed | failed | unknown` plus a typed
/// [`outcome::UnknownCode`] — and the one fold every instrument rolls verdicts
/// up with (an empty input is `unknown(no_results)`, never a pass). Twinned
/// with `qontinui-vision-core`'s MIT copy; see the module doc.
pub mod outcome;
/// Bounded reads — the shared [`page::Page`] type, the [`page::BoundedReadMeta`]
/// wire envelope and the keyset cursor codec every list-shaped read serves, so a
/// capped page can no longer read as the corpus. See
/// `2026-09-05-every-bounded-read-is-a-page-that-reads-as-a-corpus.md` §3.
pub mod page;
/// Workspace-root resolution — the single answer to "where do the Qontinui repo
/// checkouts live on this box?", shared by qontinui-runner and qontinui-coord so
/// no product binary carries a build machine's layout. See
/// `2026-08-04-remove-hardcoded-machine-paths-from-product-code.md`.
pub mod paths;
/// Priorities Profile — Artifact 3 of the functional-spec-contract keystone:
/// the declarative, gate-checkable generator parameterization. See
/// `2026-06-13-functional-spec-contract.md`.
pub mod priorities_profile;
pub mod process_management;
/// Project registry (`SavedProject`) + the joined Runner Projects Dashboard
/// view (`ProjectSnapshot` and its `*Lite` members). Moved here from
/// `qontinui-runner/src-tauri/src/settings.rs` when the 4-field runner-local
/// struct grew to 16 and its hand-mirrored TS interface became a drift
/// hazard. See `2026-07-24-runner-projects-dashboard.md` §4/§6.
pub mod projects;
pub mod rag;
/// The next-action contract: [`refusal::Refusal`], one envelope for every
/// operator-facing refusal, whose `next_action` is typed and never absent.
pub mod refusal;
/// The `run_outcomes` wire contract of coord's CI result door and its one
/// validator, shared by coord and the CI executor.
pub mod run_outcomes;
pub mod runner;
/// What a runner, coord and an investigating session say to each other about an
/// error the runner logged: the report, the outcome, coord's status, and the
/// one validator of the first two. Not a schema type — nothing here is exported
/// to TS or Python. See
/// `2026-12-30-runner-errors-start-their-own-investigation.md`.
pub mod runner_error_triage;
pub mod scheduler;
pub mod sdk_features;
/// Session run-record vocabulary — the ONE declaration of the session work
/// types, initiators, end reasons, end sources and bind origins, plus the
/// classifier version coord stores beside every work-type verdict. Carried as
/// embedded DATA, like `spawn_authorization`.
pub mod session_work_type;
/// Agent-spawn authorization — the ONE declaration of the spawn
/// configuration surface (spawn paths, dispositions, the fan-out default and
/// its ceiling, the coord seed tables). Carried as embedded DATA rather than
/// schemars types, because JSON Schema cannot express constant values.
pub mod spawn_authorization;
pub mod spec_api_events;
pub mod spec_check;
/// Spec model — the typed YAML frontmatter of a specification artifact
/// (request, requirement, interface mapping, story) and the EARS vocabulary.
/// `parse` / `render` need the `spec-yaml` feature.
pub mod spec_model;
pub mod state_machine;
pub mod targets;
pub mod task_run;
pub mod terminal;
pub mod text_norm;
pub mod ticket_system;
pub mod tree_events;
pub mod ui_bridge;
/// Canonical UI Bridge diagnostic code enum. **Generated** from
/// `ui-bridge/diagnostics/codes.json` by `ui-bridge/scripts/gen-diagnostics.ts`
/// — not from a `schemars` Rust source like the rest of this crate. Hand-edits
/// are overwritten; drift is gated by ui-bridge's `diagnostics:check`.
pub mod ui_bridge_diagnostics;
pub mod verification;
pub mod worker_output;
pub mod workflow;
pub mod workflow_step;

/// Rust-only cross-crate runner↔supervisor types.
///
/// See `wire/mod.rs` for the strictness convention. NOT generated to TS or
/// Python — these types only ever flow between Rust crates inside this
/// workspace.
pub mod wire;

// =========================================================================
// Forward-compat device-namespace aliases — unified-devices-registry rollout
// =========================================================================
//
// The unified-devices plan renames `Runner` → `Device` across the qontinui
// ecosystem. This 0.2.0 release ships **only the forward-compat aliases**:
// the underlying Rust types remain named `Runner*`, with `Device*` aliases
// added so new consumer code can write `qontinui_types::device::*` against
// this release.
//
// The actual rename direction-flip (move struct defs from `runner` to
// `device`, reverse the alias direction) is deferred to a coordinated
// future PR after every consumer has migrated to `device::*` imports and
// the runner-side `schema_export.rs` registers Device-named schemars
// titles. Doing the flip prematurely would drift the codegen output
// (schemars emits the Rust struct's actual name as the schema title)
// against the runner's hardcoded `add!("Runner", qrn::Runner)` calls.
//
// Removed (along with the reverse `runner::*` aliases) once the flip
// lands. The aliases are additive public API; semver-wise this is a
// minor bump (0.1.x → 0.2.0).
pub mod device {
    pub use crate::runner::*;
    pub type Device = crate::runner::Runner;
    pub type DeviceStatus = crate::runner::RunnerStatus;
    pub type DeviceCrash = crate::runner::RunnerCrash;
    pub type DeviceUiError = crate::runner::RunnerUiError;
    pub type DeviceInstance = crate::runner::RunnerInstance;
    pub type DeviceInstanceRole = crate::runner::RunnerInstanceRole;
}
