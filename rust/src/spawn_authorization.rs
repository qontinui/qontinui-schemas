//! Agent-spawn authorization — the ONE declaration of the configuration
//! surface.
//!
//! Plan `2026-08-03-agent-spawn-authorization-ground-truth`, phase P0.
//!
//! ## The problem this exists to end
//!
//! > "There are too many places configuring these variables. Establish a
//! > ground truth." — the operator
//!
//! One decision — *may this spawn happen, and how wide* — was expressed in at
//! least eight places, in three key spaces, with two fold algorithms, and
//! nothing checked that any of them agreed. It had already caused an outage:
//! on 2026-08-03 coord seeded the nine spawn KINDS but not the per-PATH class
//! row the runner's unnamed funnel sites resolve, so **every coord-initiated
//! standing spawn was denied fleet-wide** while the registry cheerfully served
//! `gate_continuation, enabled: true`.
//!
//! `fanout_bound` was the still-live second instance: six declaration sites,
//! two disagreeing values (the DB default and the runner said 15; coord's seed
//! wrote 1), and two different ceilings for one field (coord 100, runner 1024).
//!
//! ## Why a DATA FILE and not Rust constants
//!
//! The values must reach Rust (coord + the runner), Python (the web seeder)
//! and TypeScript (the settings UI). The existing schemars → `export_schemas`
//! pipeline carries **type shapes only** — JSON Schema has no way to express
//! constant data — so the tables below could never have ridden it.
//!
//! [`CONTRACT_JSON`] is therefore the canonical artifact and this module is a
//! thin compile-time loader over it: `include_str!` + `serde`, so consumers
//! get a `const`-equivalent with no runtime fetch and no I/O.
//!
//! ## Editing rules
//!
//! - **Edit the JSON, never a consumer's literal.** The whole point is that no
//!   consumer re-declares these values. A copy that drifts is the bug.
//! - A class row that is deliberately NOT seeded records `seeded: false` **and
//!   a `reason`** ([`ClassSeed`]). An omission expressed as an absent literal
//!   is invisible; expressed as data, a test can assert on it.
//! - **Every key is declared.** All six types are `deny_unknown_fields`, so
//!   a key this module does not know fails the PARSE rather than being
//!   silently dropped. A hopeful `"disposition"` on a row type that has none
//!   would otherwise read as set and behave as absent — the 2026-08-03 shape,
//!   one level down. Adding a field to the JSON therefore means adding it here
//!   in the same change; that coupling is deliberate.
//! - A name the RUNNER authorizes a spawn under by name goes in
//!   `runner_keys` ([`RunnerKey`]), NEVER in `kind_seeds`: kind seeds are rows
//!   coord seeds, and runner keys must never be seeded.
//! - A Claude Code built-in Agent-tool `subagent_type` goes in
//!   `harness_builtin_roles` ([`HarnessBuiltinRole`]), lowercased and never
//!   seeded. Its name must collide with no kind seed, class seed or runner
//!   key: one registry name is one row, and a built-in sharing a kind's or a
//!   runner key's name would make a switch on one silently govern the other.
//! - An agent served policy makes REQUIRED goes in `policy_required_agents`
//!   ([`PolicyRequiredAgent`]): the list coord's seed is to write in every
//!   tenant with `policy_required = true` (Phase 2 of the plan named on that
//!   type; until coord adopts it, the list seeds nothing). No other
//!   agent ROLE is seeded: a role nobody requires is allowed without a row,
//!   and which roles a tenant has is a fact of its own repos.
//! - Adding a spawn path or disposition is a vocabulary change: the DB columns
//!   are deliberately `CHECK`-free (`agent_registry.rs`'s
//!   "Vocabulary lives in Rust, not the DB", citing coord's
//!   `sessions.rs:356-377`), so no migration is required — but coord's
//!   authoring validators and this file must agree, which coord's tests pin.
//!
//! ## Scope — Rust only, deliberately
//!
//! Only the Rust loader ships here. One physical file cannot serve all three
//! languages: `ts/tsconfig.json` sets `rootDir: "./src"` so a JSON outside
//! `ts/src/` cannot enter the TS build at all, poetry pins the Python copy
//! under `src/qontinui_schemas/`, and a publishable cargo crate pins its copy
//! under `rust/`. The TS and Python arms are therefore GENERATED copies riding
//! `scripts/check-generated-drift.sh`, and they land with their first consumer
//! (the web seeder / settings UI) rather than speculatively — a generator with
//! no consumer is exactly the kind of artifact that goes vacuously green.

use serde::{Deserialize, Serialize};

/// The canonical contract, embedded at compile time.
///
/// Exposed so a consumer in another language (or a test asserting the file is
/// the one that was loaded) can read the exact bytes.
pub const CONTRACT_JSON: &str = include_str!("spawn_authorization.json");

/// One coord-initiated spawn KIND: a concrete reason coord starts an agent.
///
/// `deny_unknown_fields`, here and on the types below, because serde's
/// default is to DROP a key it does not recognize. In an artifact whose whole
/// premise is that nothing silently disagrees, a mistyped or hopeful key
/// (`"dispostion"`, or a `"disposition"` on a row type that has none) would
/// read to a reviewer as set and behave as absent — the 2026-08-03 shape
/// exactly, one level down.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct KindSeed {
    pub agent_name: String,
    pub spawn_path: String,
    pub purpose: String,
}

/// One per-PATH CLASS row — the lever a user actually toggles for a whole
/// spawn class.
///
/// `seeded: false` carries a mandatory `reason`. That asymmetry is the point:
/// the 2026-08-03 outage was an omission nobody could see, because "we do not
/// seed this class" was expressed by a literal simply not being in a list.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ClassSeed {
    pub spawn_path: String,
    pub seeded: bool,
    /// Required when `seeded` is false; `None` when it is true.
    pub reason: Option<String>,
    pub purpose: String,
}

/// A name the RUNNER authorizes a spawn under BY NAME — declared, never
/// seeded.
///
/// The runner passes a literal registry key to `authorize_spawn` at a handful
/// of call sites (`Some("runner-instance")`, the `/sessions/spawn` roles, …),
/// and its `most_restrictive_disable` vetoes the spawn whenever ANY disabled
/// registry row carries that name, whatever the row's class. So a row of one
/// of these names is load-bearing even though no `.claude/agents/<name>.md`
/// defines it, and a "definition-less row" sweep that disabled it would stop
/// every spawn authorized under the key.
///
/// Declared here so the narrowing-only retire doors — coord's
/// `POST /coord/agent-registry/retire` and the web seeder's
/// `--retire-orphans` — read one list and REFUSE such a row rather than
/// disable it.
///
/// **Never seeded**, which is why this is not a [`KindSeed`]: seeding an
/// enabled row named after the key would let that row govern the spawn
/// outright (the runner's `lookup_row` step 1), so a class-level disable —
/// e.g. of `in_session_subagent` — would stop reaching it. Declaring a key
/// therefore changes no authorization decision. [`validate`] keeps the two
/// lists disjoint.
///
/// [`validate`]: SpawnAuthorizationContract::validate
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RunnerKey {
    /// The registry key, in the character-and-length half of coord's
    /// `validate_agent_name` grammar (see `is_registry_agent_name`).
    pub agent_name: String,
    /// The `SpawnPath` the runner passes alongside the key at its call site.
    pub spawn_path: String,
    /// Where in `qontinui-runner` the key is authorized. A runner guard test
    /// (Phase 3 of plan
    /// `2026-11-10-the-spawn-contract-names-the-runners-by-name-spawn-keys`)
    /// is to pin each key to such a site in both directions.
    pub call_site: String,
    pub purpose: String,
}

/// A Claude Code built-in Agent-tool `subagent_type` — declared, never
/// seeded.
///
/// Plan `2026-11-24-tenant-admins-switch-agent-spawns-off-per-agent-type`,
/// Phase 2. The harness ships these types itself, so no
/// `.claude/agents/<name>.md` in any repo declares them and no seeder writes
/// a row for them. Without a declaration they would be invisible to the
/// agent-registry catalog, and an admin could not switch one off until it
/// had first been spawned and observed.
///
/// `name` is the registry key, LOWERCASED (`Explore` -> `explore`): coord's
/// name grammar is `[a-z0-9_-]`, and the plan's D6 has every lookup (coord,
/// hook, runner) lowercase the name it is given, so a mixed-case declaration
/// could never match.
///
/// **Never seeded**, like a [`RunnerKey`]: a row is written only when an
/// admin flips the switch (the plan's D3), so declaring a built-in changes
/// no authorization decision on its own. `fork` is deliberately absent —
/// the guard hook treats it specially and it is not an agent type —
/// and [`validate`] refuses it.
///
/// Optional in the JSON (`#[serde(default)]` on the field) so a contract
/// file that predates this list still parses.
///
/// [`validate`]: SpawnAuthorizationContract::validate
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct HarnessBuiltinRole {
    /// The registry key: lowercase, in the character-and-length half of
    /// coord's `validate_agent_name` grammar (see `is_registry_agent_name`).
    pub name: String,
    /// Always [`HARNESS_BUILTIN_SPAWN_PATH`]: an Agent-tool subagent runs
    /// inside the session that spawned it.
    pub spawn_path: String,
    pub purpose: String,
}

/// An agent served policy makes REQUIRED, and whose row every tenant must have
/// with `policy_required = true`.
///
/// Plan `2026-12-08-a-new-tenants-agent-registry-has-no-code-reviewer-row`,
/// Phase 1; Phase 2 is to make coord's seed write these rows.
/// The review gate reads the agent's row, and a user records their
/// disposition (block, degrade or warn_proceed) against it, so a tenant
/// without the row can do neither. Everything on this list is required;
/// nothing else is. That is why there is no `policy_required` field to set
/// here: being listed IS the flag.
///
/// Meant to be seeded, unlike a [`RunnerKey`] or a [`HarnessBuiltinRole`], so
/// it is part of [`seeded_keys`], and [`validate`] keeps its name apart from
/// every other list. Two consequences follow:
///
/// - It is seeded with the contract's `default_enabled`, like every other
///   seeded row. A user turns it off with their own recorded preference.
/// - A row under the agent's own name governs it outright, so disabling the
///   `in_session_subagent` class does not reach a listed agent.
///
/// [`seeded_keys`]: SpawnAuthorizationContract::seeded_keys
/// [`validate`]: SpawnAuthorizationContract::validate
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PolicyRequiredAgent {
    /// The registry key: lowercase, in the character-and-length half of
    /// coord's `validate_agent_name` grammar (see `is_registry_agent_name`).
    pub agent_name: String,
    pub spawn_path: String,
    pub purpose: String,
}

/// The only `spawn_path` a [`HarnessBuiltinRole`] may declare.
pub const HARNESS_BUILTIN_SPAWN_PATH: &str = "in_session_subagent";

/// The Agent-tool `subagent_type` that is not an agent type at all (it
/// clones the calling session), so it must never be declared as one.
const FORK_SUBAGENT_TYPE: &str = "fork";

/// The longest `agent_name` coord's `validate_agent_name` admits.
const MAX_AGENT_NAME_LEN: usize = 64;

/// The character-and-length half of coord's registry-name grammar
/// (`validate_agent_name`): 1..=64 characters of `[a-z0-9_-]`. A runner key
/// outside it could never be stored as a row, so declaring it would protect
/// nothing and read as if it did. A policy-required agent outside it would
/// name a row no authoring door could address.
///
/// Coord also refuses a short list of RESERVED names (route segments such as
/// `prefs`). That list is coord's to own and is deliberately not copied here:
/// neither a runner key nor a policy-required agent needs one, and a copy would
/// be one more literal to drift. This check therefore ADMITS a reserved name.
fn is_registry_agent_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= MAX_AGENT_NAME_LEN
        && name
            .chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-' || c == '_')
}

/// The whole contract.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SpawnAuthorizationContract {
    /// The file's own header — the line that routes whoever opens the JSON to
    /// the editing rules in this module.
    ///
    /// Declared rather than tolerated: `deny_unknown_fields` admits no key it
    /// does not know, and waving `$comment` through with a catch-all would
    /// re-open the hole for every OTHER stray top-level key. [`validate`]
    /// requires it non-empty, so it stays a routing device rather than
    /// decoration.
    ///
    /// [`validate`]: SpawnAuthorizationContract::validate
    #[serde(rename = "$comment")]
    pub comment: String,
    /// Every legal `spawn_path` wire value.
    pub spawn_paths: Vec<String>,
    /// Every legal `disposition` wire value.
    pub dispositions: Vec<String>,
    /// The fan-out bound a row gets when it declares none. Must equal the
    /// alembic column default and the runner's `DEFAULT_FANOUT_BOUND`.
    pub default_fanout_bound: i32,
    /// The ceiling coord enforces on the authoring surface.
    ///
    /// NOT yet fleet-single-valued: `qontinui-runner`'s own
    /// `MAX_FANOUT_BOUND` is still 1024 on `origin/main`, so coord will
    /// reject a bound of 500 the runner would clamp and honour. Coord's side
    /// is pinned to this value; the runner arm closes when it adopts the
    /// contract. The divergence is asserted explicitly in coord's
    /// `one_fanout_default_and_one_ceiling` so that closing it is a
    /// deliberate act rather than a silent one.
    pub max_fanout_bound: i32,
    /// What a freshly seeded row's `default_enabled` is.
    pub default_enabled: bool,
    /// How old a last-known-good registry value may be and still decide a
    /// spawn while the registry cannot be read; past it, the class-aware cold
    /// arm decides instead. Without a bound, a read that fails for good (a
    /// revoked credential, a decommissioned database) would let a value from
    /// days ago override a preference the user changed since.
    ///
    /// Both enforcement points apply it, and they must agree, or for the
    /// difference between the two bounds coord and the runner answer the same
    /// switch differently. Both read it from here: coord's registry fallback
    /// (`max_retained_age`) and the runner's `max_snapshot_age()`
    /// (`agent_authorization.rs`). Neither declares its own copy, so an edit
    /// here moves both bounds together once each is rebuilt against it.
    pub max_snapshot_age_secs: u64,
    pub kind_seeds: Vec<KindSeed>,
    pub class_seeds: Vec<ClassSeed>,
    /// The runner's by-name spawn keys. Declared, NEVER seeded — see
    /// [`RunnerKey`]. Not part of [`seeded_keys`].
    ///
    /// [`seeded_keys`]: SpawnAuthorizationContract::seeded_keys
    pub runner_keys: Vec<RunnerKey>,
    /// The agents served policy makes required, for coord's seed to write in
    /// every tenant — see [`PolicyRequiredAgent`].
    ///
    /// No `#[serde(default)]`: the JSON is embedded in this crate, so a file
    /// without the key is a broken edit and must fail the parse rather than
    /// read as "no agent is required".
    pub policy_required_agents: Vec<PolicyRequiredAgent>,
    /// The harness's built-in Agent-tool subagent types. Declared, NEVER
    /// seeded — see [`HarnessBuiltinRole`]. Not part of [`seeded_keys`].
    ///
    /// `#[serde(default)]` so a contract file without the key still parses
    /// (as an empty list) for a consumer pinned to an older file.
    ///
    /// [`seeded_keys`]: SpawnAuthorizationContract::seeded_keys
    #[serde(default)]
    pub harness_builtin_roles: Vec<HarnessBuiltinRole>,
}

impl SpawnAuthorizationContract {
    /// Parse [`CONTRACT_JSON`].
    ///
    /// Prefer [`contract`], which parses once per process.
    pub fn load() -> Result<Self, serde_json::Error> {
        serde_json::from_str(CONTRACT_JSON)
    }

    /// The class rows that ARE seeded, in declaration order.
    pub fn seeded_classes(&self) -> impl Iterator<Item = &ClassSeed> {
        self.class_seeds.iter().filter(|c| c.seeded)
    }

    /// Is `value` a declared `spawn_path` wire value?
    ///
    /// The membership test [`validate`] itself uses, exposed because the
    /// consumers that must agree with this file — coord's authoring
    /// validators, per this module's editing rules — need exactly it, and a
    /// consumer that re-derives membership from its own copy of the list is
    /// the drift the contract exists to prevent.
    ///
    /// [`validate`]: SpawnAuthorizationContract::validate
    pub fn is_spawn_path(&self, value: &str) -> bool {
        self.spawn_paths.iter().any(|p| p == value)
    }

    /// Is `value` a declared `disposition` wire value?
    ///
    /// `dispositions` has no other reader in this crate — it is a vocabulary
    /// the DB deliberately does not `CHECK` (see this module's editing rules),
    /// so this accessor is where that vocabulary is enforceable at all.
    pub fn is_disposition(&self, value: &str) -> bool {
        self.dispositions.iter().any(|d| d == value)
    }

    /// The declared harness built-in role named `name`, compared
    /// case-insensitively (the plan's D6: `Explore` and `explore` are one
    /// key). `None` for any name the harness does not ship.
    pub fn harness_builtin_role(&self, name: &str) -> Option<&HarnessBuiltinRole> {
        let key = name.to_ascii_lowercase();
        self.harness_builtin_roles.iter().find(|r| r.name == key)
    }

    /// Is `name` (case-insensitively) a declared harness built-in role?
    pub fn is_harness_builtin_role(&self, name: &str) -> bool {
        self.harness_builtin_role(name).is_some()
    }

    /// The declared policy-required agent named `name`, compared
    /// case-insensitively, as [`harness_builtin_role`] does. `None` for a name
    /// the contract does not require.
    ///
    /// [`harness_builtin_role`]: SpawnAuthorizationContract::harness_builtin_role
    pub fn policy_required_agent(&self, name: &str) -> Option<&PolicyRequiredAgent> {
        let key = name.to_ascii_lowercase();
        self.policy_required_agents
            .iter()
            .find(|a| a.agent_name == key)
    }

    /// Every `(agent_name, spawn_path)` key a seeder writes — the KIND rows,
    /// the seeded CLASS rows, whose `agent_name` IS the class, and the
    /// policy-required AGENT rows.
    ///
    /// This is the set a divergence test compares against the keys the
    /// runner's lookup can resolve. A key the runner can resolve that is
    /// absent here (without a `seeded: false` + reason) is the 2026-08-03
    /// outage, exactly.
    pub fn seeded_keys(&self) -> Vec<(String, String)> {
        let mut keys: Vec<(String, String)> = self
            .kind_seeds
            .iter()
            .map(|k| (k.agent_name.clone(), k.spawn_path.clone()))
            .collect();
        keys.extend(
            self.seeded_classes()
                .map(|c| (c.spawn_path.clone(), c.spawn_path.clone())),
        );
        keys.extend(
            self.policy_required_agents
                .iter()
                .map(|a| (a.agent_name.clone(), a.spawn_path.clone())),
        );
        keys
    }

    /// Structural invariants the file must satisfy. Called by [`contract`], so
    /// a malformed contract is a panic at first use rather than a subtly wrong
    /// authorization decision later.
    pub fn validate(&self) -> Result<(), String> {
        if self.comment.trim().is_empty() {
            return Err("`$comment` must carry the file's header — it is what \
                        routes an editor to the rules in spawn_authorization.rs"
                .into());
        }
        // Both vocabularies, checked identically. A blank entry is not a wire
        // value (it would key a registry row nothing can look up), and a
        // REPEATED entry makes the contract disagree with itself one level
        // above the duplicate-class-row check below: the per-path loop would
        // resolve the same path twice while `seen_classes` still saw one row.
        for (label, values) in [
            ("spawn_paths", &self.spawn_paths),
            ("dispositions", &self.dispositions),
        ] {
            if values.is_empty() {
                return Err(format!("{label} must not be empty"));
            }
            let mut seen = std::collections::HashSet::new();
            for v in values {
                if v.trim().is_empty() {
                    return Err(format!("{label} contains a blank entry"));
                }
                if !seen.insert(v.as_str()) {
                    return Err(format!("{label} declares `{v}` twice"));
                }
            }
        }
        if self.default_fanout_bound < 1 || self.default_fanout_bound > self.max_fanout_bound {
            return Err(format!(
                "default_fanout_bound {} must be within 1..={}",
                self.default_fanout_bound, self.max_fanout_bound
            ));
        }
        // A zero bound retains nothing: every read error would take the cold
        // arm, which is the "unreadable resolves to a default" behaviour the
        // retained value exists to replace.
        if self.max_snapshot_age_secs == 0 {
            return Err("max_snapshot_age_secs must be positive — a zero bound \
                        retains no last-known value at all"
                .into());
        }
        // One kind is one row, so `agent_name` must resolve to exactly one
        // path. `seeded_keys` dedupes on the (name, path) PAIR and so cannot
        // see this: two rows for one kind on different paths both survive it,
        // leaving two answers to "which class governs this kind?".
        let mut seen_kinds = std::collections::HashSet::new();
        for k in &self.kind_seeds {
            if !self.is_spawn_path(&k.spawn_path) {
                return Err(format!(
                    "kind seed `{}` declares unknown spawn_path `{}`",
                    k.agent_name, k.spawn_path
                ));
            }
            if k.agent_name.trim().is_empty() {
                return Err("a kind seed has a blank agent_name".into());
            }
            // Class rows key as (spawn_path, spawn_path) in `seeded_keys`, so
            // a kind NAMED after a path shares that key space and is
            // indistinguishable from that path's class row.
            if self.is_spawn_path(&k.agent_name) {
                return Err(format!(
                    "kind seed `{}` is named after a declared spawn_path; class \
                     rows key as (spawn_path, spawn_path), so the two would be \
                     indistinguishable",
                    k.agent_name
                ));
            }
            if !seen_kinds.insert(k.agent_name.as_str()) {
                return Err(format!(
                    "kind `{}` is declared twice — one kind resolves to exactly \
                     one spawn_path, and `seeded_keys` dedupes on the (name, \
                     path) pair so it cannot catch a second path for one kind",
                    k.agent_name
                ));
            }
            if k.purpose.trim().is_empty() {
                return Err(format!("kind seed `{}` has an empty purpose", k.agent_name));
            }
        }
        // A class row for a path that does not exist, or TWO rows for one
        // path, would let `validate` (which uses `.find`, first wins) and
        // `seeded_classes` (which yields both) disagree about the same path —
        // inside the artifact whose entire purpose is that nothing disagrees.
        let mut seen_classes = std::collections::HashSet::new();
        for c in &self.class_seeds {
            if !self.is_spawn_path(&c.spawn_path) {
                return Err(format!(
                    "class_seeds entry `{}` names no declared spawn_path",
                    c.spawn_path
                ));
            }
            if !seen_classes.insert(c.spawn_path.as_str()) {
                return Err(format!(
                    "duplicate class_seeds entry for `{}` — `validate` takes the \
                     first and `seeded_classes` yields both, so the contract \
                     would disagree with itself",
                    c.spawn_path
                ));
            }
        }
        // EVERY path needs a class row — present-and-seeded, or
        // present-and-explicitly-not. Silence is what caused the outage.
        for path in &self.spawn_paths {
            let Some(c) = self.class_seeds.iter().find(|c| &c.spawn_path == path) else {
                return Err(format!(
                    "spawn_path `{path}` has no class_seeds entry — an omission \
                     must be RECORDED (`seeded: false` with a reason), never absent"
                ));
            };
            match (c.seeded, c.reason.as_deref().map(str::trim)) {
                (false, None) | (false, Some("")) => {
                    return Err(format!(
                        "class `{path}` is `seeded: false` with no reason — an \
                         unexplained omission is indistinguishable from an oversight"
                    ))
                }
                (true, Some(r)) if !r.is_empty() => {
                    return Err(format!(
                        "class `{path}` is seeded but carries a `reason` ({r}); \
                         reason documents an OMISSION only"
                    ))
                }
                _ => {}
            }
            if c.seeded && c.purpose.trim().is_empty() {
                return Err(format!("seeded class `{path}` has an empty purpose"));
            }
        }
        // Before the generic loop below, which also sees these rows and would
        // answer first with a message that does not name the list at fault.
        self.validate_policy_required_agents()?;
        let mut seen = std::collections::HashSet::new();
        for (name, path) in self.seeded_keys() {
            if !seen.insert((name.clone(), path.clone())) {
                return Err(format!("duplicate seeded key ({name}, {path})"));
            }
        }
        self.validate_runner_keys()?;
        self.validate_harness_builtin_roles()
    }

    /// The [`PolicyRequiredAgent`] arm of [`validate`](Self::validate).
    fn validate_policy_required_agents(&self) -> Result<(), String> {
        // An empty list would seed nothing and leave the review gate with no
        // row to read in every tenant, which is the defect the list ends.
        if self.policy_required_agents.is_empty() {
            return Err("policy_required_agents must not be empty — the pre-PR \
                        review gate reads the row this list seeds"
                .into());
        }
        let mut seen = std::collections::HashSet::new();
        for a in &self.policy_required_agents {
            let name = a.agent_name.as_str();
            if !is_registry_agent_name(name) {
                return Err(format!(
                    "policy-required agent `{name}` is outside the registry \
                     agent_name grammar (1..={MAX_AGENT_NAME_LEN} chars of \
                     [a-z0-9_-]; declare the name lowercased) — no row could \
                     ever carry it"
                ));
            }
            if !self.is_spawn_path(&a.spawn_path) {
                return Err(format!(
                    "policy-required agent `{name}` declares unknown spawn_path `{}`",
                    a.spawn_path
                ));
            }
            if a.purpose.trim().is_empty() {
                return Err(format!(
                    "policy-required agent `{name}` has a blank purpose"
                ));
            }
            if name == FORK_SUBAGENT_TYPE {
                return Err(format!(
                    "`{FORK_SUBAGENT_TYPE}` is not an agent type (it clones the \
                     calling session) and must not be declared as a \
                     policy-required agent"
                ));
            }
            // One registry name is one row, so a required agent sharing a name
            // with any other list would be that other row too. The name is
            // lowercase by the grammar arm; the other side is folded because
            // neither kind names nor built-in names are grammar-checked yet
            // at this point.
            let same = |other: &str| other.eq_ignore_ascii_case(name);
            // Every class seed's path is a declared spawn_path (checked in
            // `validate`), so the spawn_paths test covers a class name too.
            for (list, collides) in [
                (
                    "kind_seeds agent_name",
                    self.kind_seeds.iter().any(|k| same(&k.agent_name)),
                ),
                (
                    "spawn_path / class seed",
                    self.spawn_paths.iter().any(|p| same(p)),
                ),
                (
                    "runner_keys agent_name",
                    self.runner_keys.iter().any(|k| same(&k.agent_name)),
                ),
                (
                    "harness_builtin_roles name",
                    self.harness_builtin_roles.iter().any(|r| same(&r.name)),
                ),
            ] {
                if collides {
                    return Err(format!(
                        "policy-required agent `{name}` collides with a {list} — \
                         one registry name is one row, so the two would share \
                         one switch"
                    ));
                }
            }
            if !seen.insert(name) {
                return Err(format!("policy-required agent `{name}` is declared twice"));
            }
        }
        Ok(())
    }

    /// The [`HarnessBuiltinRole`] arm of [`validate`](Self::validate).
    fn validate_harness_builtin_roles(&self) -> Result<(), String> {
        let mut seen = std::collections::HashSet::new();
        for r in &self.harness_builtin_roles {
            if r.name.trim().is_empty() {
                return Err("a harness built-in role has a blank name".into());
            }
            if r.purpose.trim().is_empty() {
                return Err(format!(
                    "harness built-in role `{}` has a blank purpose",
                    r.name
                ));
            }
            if !is_registry_agent_name(&r.name) {
                return Err(format!(
                    "harness built-in role `{}` is outside the registry agent_name \
                     grammar (1..={MAX_AGENT_NAME_LEN} chars of [a-z0-9_-]; declare \
                     the name lowercased) — no row could ever carry it",
                    r.name
                ));
            }
            if r.spawn_path != HARNESS_BUILTIN_SPAWN_PATH {
                return Err(format!(
                    "harness built-in role `{}` declares spawn_path `{}`; an \
                     Agent-tool subagent is always `{HARNESS_BUILTIN_SPAWN_PATH}`",
                    r.name, r.spawn_path
                ));
            }
            if r.name == FORK_SUBAGENT_TYPE {
                return Err(format!(
                    "`{FORK_SUBAGENT_TYPE}` is not an agent type (it clones the \
                     calling session) and must not be declared as a harness \
                     built-in role"
                ));
            }
            // One registry name is one row. A built-in sharing a name with a
            // kind, a class or a runner key would make an admin's switch on
            // the built-in silently govern that other spawn too.
            // Case-insensitive: kind names are not grammar-checked here, and
            // a D6 lookup folds `Plan` onto `plan`.
            if self
                .kind_seeds
                .iter()
                .any(|k| k.agent_name.eq_ignore_ascii_case(&r.name))
            {
                return Err(format!(
                    "harness built-in role `{}` collides with a kind_seeds \
                     agent_name — one registry name is one row, so a switch on \
                     the built-in would govern that coord spawn kind too",
                    r.name
                ));
            }
            // Class rows key as (spawn_path, spawn_path), and every class
            // seed's path is a declared spawn_path (checked in `validate`).
            if self.is_spawn_path(&r.name) {
                return Err(format!(
                    "harness built-in role `{}` collides with a spawn_path / class \
                     seed — class rows key as (spawn_path, spawn_path), so the \
                     built-in would be that class row",
                    r.name
                ));
            }
            if self.runner_keys.iter().any(|k| k.agent_name == r.name) {
                return Err(format!(
                    "harness built-in role `{}` collides with a runner_keys \
                     agent_name — one registry name is one row, so a switch on \
                     the built-in would veto every spawn the runner authorizes \
                     under that key",
                    r.name
                ));
            }
            if !seen.insert(r.name.as_str()) {
                return Err(format!(
                    "harness built-in role `{}` is declared twice",
                    r.name
                ));
            }
        }
        Ok(())
    }

    /// The [`RunnerKey`] arm of [`validate`](Self::validate).
    fn validate_runner_keys(&self) -> Result<(), String> {
        let mut seen = std::collections::HashSet::new();
        for k in &self.runner_keys {
            if k.agent_name.trim().is_empty() {
                return Err("a runner key has a blank agent_name".into());
            }
            for (field, value) in [
                ("spawn_path", &k.spawn_path),
                ("call_site", &k.call_site),
                ("purpose", &k.purpose),
            ] {
                if value.trim().is_empty() {
                    return Err(format!("runner key `{}` has a blank {field}", k.agent_name));
                }
            }
            if !is_registry_agent_name(&k.agent_name) {
                return Err(format!(
                    "runner key `{}` is outside the registry agent_name grammar \
                     (1..={MAX_AGENT_NAME_LEN} chars of [a-z0-9_-]) — no row could \
                     ever carry it, so declaring it protects nothing",
                    k.agent_name
                ));
            }
            if !self.is_spawn_path(&k.spawn_path) {
                return Err(format!(
                    "runner key `{}` declares unknown spawn_path `{}`",
                    k.agent_name, k.spawn_path
                ));
            }
            if !seen.insert(k.agent_name.as_str()) {
                return Err(format!("runner key `{}` is declared twice", k.agent_name));
            }
            // A runner key is declared and NEVER seeded. One that is also a
            // kind seed would be seeded after all, and an enabled seeded row
            // governs the spawn outright, out of reach of a class disable.
            if self.kind_seeds.iter().any(|s| s.agent_name == k.agent_name) {
                return Err(format!(
                    "runner key `{}` is also a kind_seeds agent_name — runner \
                     keys are never seeded, and a seeded row of that name would \
                     govern the spawn outright",
                    k.agent_name
                ));
            }
            // Class rows key as (spawn_path, spawn_path), so a runner key named
            // after a path IS that class row. Every class seed's path is
            // already a declared spawn_path (checked above), so this one test
            // also covers a key named after a class seed.
            if self.is_spawn_path(&k.agent_name) {
                return Err(format!(
                    "runner key `{}` is named after a spawn_path / class seed; \
                     class rows key as (spawn_path, spawn_path), so the key would \
                     be that class row",
                    k.agent_name
                ));
            }
        }
        Ok(())
    }
}

/// The parsed, validated contract — parsed once per process.
///
/// Panics if the embedded JSON is malformed or violates [`validate`]. That is
/// deliberate: both are compile-time-constant faults that a test in this crate
/// catches, so a panic here can only mean the crate shipped broken.
///
/// [`validate`]: SpawnAuthorizationContract::validate
pub fn contract() -> &'static SpawnAuthorizationContract {
    static CONTRACT: std::sync::OnceLock<SpawnAuthorizationContract> = std::sync::OnceLock::new();
    CONTRACT.get_or_init(|| {
        let c = SpawnAuthorizationContract::load()
            .expect("embedded spawn_authorization.json must parse");
        c.validate()
            .expect("embedded spawn_authorization.json must satisfy its invariants");
        c
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_embedded_contract_parses_and_validates() {
        let c = contract();
        assert_eq!(c.kind_seeds.len(), 15, "the fifteen coord spawn kinds");
        assert_eq!(c.spawn_paths.len(), 3);
        assert_eq!(c.dispositions, vec!["block", "degrade", "warn_proceed"]);
    }

    /// The values the whole plan exists to unify.
    ///
    /// `default_fanout_bound` is 15 — matching the alembic column default and
    /// the runner's `DEFAULT_FANOUT_BOUND`. coord's seed used to hardcode
    /// **1**, which is why `parallel_fanout` could not be seeded at all: a
    /// class row carrying 1 would have replaced the runner's 15 and serialized
    /// every fan-out on the fleet.
    #[test]
    fn the_unified_fanout_values_are_the_agreed_ones() {
        let c = contract();
        assert_eq!(c.default_fanout_bound, 15);
        assert_eq!(c.max_fanout_bound, 100);
        // Pinned for the same reason as the two above: a freshly seeded row's
        // enabled state is a value the seeder reads, and it is the one field
        // of the contract that nothing else in this crate touches — so without
        // this assertion it could be flipped with no test going red.
        assert!(c.default_enabled);
    }

    /// The registry snapshot bound is 12 h. Coord and the runner both read
    /// it from the contract, so an edit moves both enforcement points at once
    /// — and nothing in this crate reads the field, so this is the assertion
    /// that keeps such an edit (it changes how long a stale preference can
    /// decide a spawn fleet-wide) a deliberate act rather than an unnoticed one.
    #[test]
    fn the_snapshot_age_bound_is_twelve_hours() {
        assert_eq!(contract().max_snapshot_age_secs, 12 * 60 * 60);
    }

    /// The vocabularies are queryable, and the accessors actually discriminate.
    ///
    /// The negative half is the load-bearing one: an `is_*` that returned
    /// `true` unconditionally would satisfy every positive assertion.
    #[test]
    fn the_vocabularies_are_queryable() {
        let c = contract();
        for p in &c.spawn_paths {
            assert!(c.is_spawn_path(p));
        }
        for d in &c.dispositions {
            assert!(c.is_disposition(d));
        }
        assert!(!c.is_spawn_path("not_a_path"));
        assert!(!c.is_disposition("not_a_disposition"));
        // The two vocabularies are separate namespaces, not one pool.
        assert!(!c.is_spawn_path("block"));
        assert!(!c.is_disposition("parallel_fanout"));
    }

    /// `parallel_fanout` IS seeded now, and the reason it could not be is gone.
    #[test]
    fn parallel_fanout_is_seeded_and_in_session_is_explicitly_not() {
        let c = contract();
        let by = |p: &str| {
            c.class_seeds
                .iter()
                .find(|x| x.spawn_path == p)
                .unwrap_or_else(|| panic!("no class row for {p}"))
        };
        assert!(by("parallel_fanout").seeded);
        assert!(by("standing_continuation").seeded);

        let in_session = by("in_session_subagent");
        assert!(!in_session.seeded);
        assert!(
            in_session.reason.as_deref().is_some_and(|r| !r.is_empty()),
            "a deliberate omission must carry its reason as DATA — an absent \
             literal is what made the 2026-08-03 outage invisible"
        );
    }

    /// The operator pager's remediation dispatch outlives the request that
    /// started it, so it must sit under the standing-continuation class —
    /// the counts above would not notice it moving to another path.
    #[test]
    fn operator_page_remediation_is_a_standing_continuation() {
        let c = contract();
        let k = c
            .kind_seeds
            .iter()
            .find(|k| k.agent_name == "operator_page_remediation")
            .expect("operator_page_remediation is seeded");
        assert_eq!(k.spawn_path, "standing_continuation");
    }

    /// Every crew spawn outlives the request that asked for it, so each crew
    /// kind is seeded under the standing-continuation class. On another path it
    /// would be shown under the wrong class and disagree with coord's
    /// `classify_spawn_kind`, and the count above would not notice.
    #[test]
    fn every_crew_kind_is_a_standing_continuation() {
        let c = contract();
        for name in ["crew_task", "crew_review", "crew_shepherd", "crew_distill"] {
            let k = c
                .kind_seeds
                .iter()
                .find(|k| k.agent_name == name)
                .unwrap_or_else(|| panic!("`{name}` is seeded"));
            assert_eq!(k.spawn_path, "standing_continuation", "{name}");
        }
    }

    /// The stalled-train responder is its OWN kind, not a passenger on the
    /// class row.
    ///
    /// coord consults it under its own key (`next_step::dispatch_admission_stall_fix`,
    /// `preflight_vetoing(.., "admission_stall_fix_dispatch", ..)`), exactly as
    /// it consults the PR and red-main fixers under theirs, so that an operator
    /// deselecting one fixer does not silence the other two. Without a seed
    /// that key resolved NO row and the consult fell through to the
    /// `standing_continuation` class row alone — whose only off-switch stops
    /// every standing spawn at once. Seeded, the responder has a per-path
    /// off-switch of its own and stays under the standing class.
    #[test]
    fn admission_stall_fix_dispatch_is_seeded_as_its_own_standing_kind() {
        let c = contract();
        let k = c
            .kind_seeds
            .iter()
            .find(|k| k.agent_name == "admission_stall_fix_dispatch")
            .expect("admission_stall_fix_dispatch is seeded");
        assert_eq!(k.spawn_path, "standing_continuation");
        assert!(
            c.seeded_keys().contains(&(
                "admission_stall_fix_dispatch".to_string(),
                "standing_continuation".to_string()
            )),
            "the seeder must WRITE the (kind, path) key coord's consult reads"
        );
    }

    /// The kind is the tenant's own switch for these sessions: without the seed
    /// the only one is the class row, which stops every standing spawn at once.
    #[test]
    fn runner_error_triage_is_seeded_as_its_own_standing_kind() {
        let c = contract();
        let k = c
            .kind_seeds
            .iter()
            .find(|k| k.agent_name == "runner_error_triage")
            .expect("runner_error_triage is seeded");
        assert_eq!(k.spawn_path, "standing_continuation");
        assert_eq!(
            k.purpose,
            "Investigate the errors the tenant's runners report about themselves, and end each \
             one with a fix, a dossier entry or a finding."
        );
        assert!(
            c.seeded_keys().contains(&(
                "runner_error_triage".to_string(),
                "standing_continuation".to_string()
            )),
            "the seeder must WRITE the (kind, path) key coord's consult reads"
        );
    }

    /// Every seeded key is unique and every kind's path is a declared path.
    #[test]
    fn seeded_keys_are_well_formed() {
        let c = contract();
        let keys = c.seeded_keys();
        assert_eq!(
            keys.len(),
            15 + 2 + 1,
            "15 kinds + 2 seeded classes + 1 policy-required agent"
        );
        for (_, path) in &keys {
            assert!(c.spawn_paths.contains(path), "unknown path {path}");
        }
    }

    // ── Assert the assertions: each invariant must be able to FAIL ──────────
    //
    // `check-generated-drift.sh`'s own header records that both TypeScript
    // drift arms were vacuously green for their entire life because they
    // diffed against an untracked directory: "a gate that cannot go red is
    // worse than no gate: it manufactures confidence." `validate` is this
    // crate's gate, so every arm of it is fed a deliberately broken contract
    // and REQUIRED to reject it.

    fn valid() -> SpawnAuthorizationContract {
        SpawnAuthorizationContract::load().expect("fixture base must parse")
    }

    #[test]
    fn validate_rejects_a_class_omission_with_no_reason() {
        let mut c = valid();
        let row = c
            .class_seeds
            .iter_mut()
            .find(|x| !x.seeded)
            .expect("fixture has an unseeded class");
        row.reason = None;
        assert!(
            c.validate().is_err(),
            "an unexplained omission must be refused — that is the whole \
             mechanism protecting against the 2026-08-03 failure"
        );
    }

    #[test]
    fn validate_rejects_a_path_with_no_class_row_at_all() {
        let mut c = valid();
        c.spawn_paths.push("brand_new_class".to_string());
        assert!(
            c.validate().is_err(),
            "a path with no class row is the outage shape: silence, not a decision"
        );
    }

    #[test]
    fn validate_rejects_a_kind_pointing_at_an_unknown_path() {
        let mut c = valid();
        c.kind_seeds[0].spawn_path = "not_a_real_path".to_string();
        assert!(c.validate().is_err());
    }

    #[test]
    fn validate_rejects_a_default_bound_above_the_ceiling() {
        let mut c = valid();
        c.default_fanout_bound = c.max_fanout_bound + 1;
        assert!(c.validate().is_err());
    }

    #[test]
    fn validate_rejects_a_zero_snapshot_age() {
        let mut c = valid();
        c.max_snapshot_age_secs = 0;
        assert!(
            c.validate().is_err(),
            "a zero bound retains nothing, so every registry read error would \
             resolve to the cold arm's default"
        );
    }

    #[test]
    fn validate_rejects_a_duplicate_seeded_key() {
        let mut c = valid();
        let dup = c.kind_seeds[0].clone();
        c.kind_seeds.push(dup);
        assert!(c.validate().is_err());
    }

    #[test]
    fn validate_rejects_a_whitespace_only_reason() {
        let mut c = valid();
        c.class_seeds
            .iter_mut()
            .find(|x| !x.seeded)
            .expect("fixture has an unseeded class")
            .reason = Some("   ".to_string());
        assert!(
            c.validate().is_err(),
            "`   ` is not a reason; it would satisfy every `omission is \
             recorded` assertion in both repos while explaining nothing"
        );
    }

    #[test]
    fn validate_rejects_two_class_rows_for_one_path() {
        let mut c = valid();
        let mut dup = c.class_seeds[0].clone();
        dup.seeded = !dup.seeded;
        dup.reason = if dup.seeded {
            None
        } else {
            Some("injected".into())
        };
        c.class_seeds.push(dup);
        assert!(
            c.validate().is_err(),
            "`validate` takes the FIRST row and `seeded_classes` yields BOTH, \
             so a duplicate makes the contract disagree with itself"
        );
    }

    #[test]
    fn validate_rejects_a_class_row_for_an_undeclared_path() {
        let mut c = valid();
        let mut orphan = c.class_seeds[0].clone();
        orphan.spawn_path = "not_in_spawn_paths".to_string();
        c.class_seeds.push(orphan);
        assert!(c.validate().is_err());
    }

    #[test]
    fn validate_rejects_a_duplicate_spawn_path() {
        let mut c = valid();
        c.spawn_paths.push(c.spawn_paths[0].clone());
        assert!(
            c.validate().is_err(),
            "a repeated vocabulary entry makes the contract disagree with itself \
             one level ABOVE the duplicate-class-row check: the class loop resolves \
             the same path twice while `seen_classes` still sees one row"
        );
    }

    #[test]
    fn validate_rejects_a_duplicate_disposition() {
        let mut c = valid();
        c.dispositions.push(c.dispositions[0].clone());
        assert!(c.validate().is_err());
    }

    #[test]
    fn validate_rejects_a_blank_vocabulary_entry() {
        let mut c = valid();
        c.spawn_paths.push("   ".to_string());
        assert!(
            c.validate().is_err(),
            "a blank wire value is not a path; it would key a registry row \
             nothing can ever look up"
        );

        let mut c = valid();
        c.dispositions.push(String::new());
        assert!(c.validate().is_err());
    }

    #[test]
    fn validate_rejects_one_kind_declared_on_two_paths() {
        let mut c = valid();
        let mut twin = c.kind_seeds[0].clone();
        twin.spawn_path = c
            .spawn_paths
            .iter()
            .find(|p| *p != &c.kind_seeds[0].spawn_path)
            .expect("fixture declares more than one path")
            .clone();
        c.kind_seeds.push(twin);
        assert!(
            c.validate().is_err(),
            "`seeded_keys` dedupes on the (name, path) PAIR, so one kind on two \
             paths survives it — and the contract then gives two answers to \
             `which class governs this kind?`"
        );
    }

    #[test]
    fn validate_rejects_a_kind_named_after_a_spawn_path() {
        let mut c = valid();
        let path = c.spawn_paths[0].clone();
        c.kind_seeds.push(KindSeed {
            agent_name: path,
            // A path DIFFERENT from its name, so the (name, path) pair is
            // unique and the existing duplicate-key check waves it through.
            spawn_path: c.spawn_paths[1].clone(),
            purpose: "injected".into(),
        });
        assert!(
            c.validate().is_err(),
            "class rows key as (spawn_path, spawn_path), so a kind named after a \
             path is indistinguishable from that path's class row"
        );
    }

    /// The runner's five by-name spawn keys are declared — and NOT seeded.
    #[test]
    fn the_runner_keys_are_declared_and_unseeded() {
        let c = contract();
        let names: Vec<&str> = c
            .runner_keys
            .iter()
            .map(|k| k.agent_name.as_str())
            .collect();
        assert_eq!(
            names,
            vec![
                "runner-instance",
                "orchestration-fix-agent",
                "auto-review",
                "summarize-session",
                "implement-plan",
            ]
        );
        let path = |n: &str| {
            c.runner_keys
                .iter()
                .find(|k| k.agent_name == n)
                .map(|k| k.spawn_path.as_str())
                .unwrap()
        };
        // The SpawnPath each runner call site passes beside the key.
        assert_eq!(path("runner-instance"), "in_session_subagent");
        assert_eq!(path("orchestration-fix-agent"), "in_session_subagent");
        for role in ["auto-review", "summarize-session", "implement-plan"] {
            assert_eq!(path(role), "standing_continuation");
        }
        let seeded: Vec<String> = c.seeded_keys().into_iter().map(|(n, _)| n).collect();
        for n in names {
            assert!(
                !seeded.iter().any(|s| s == n),
                "runner key `{n}` must never be seeded"
            );
        }
    }

    fn runner_key_err(mutate: impl FnOnce(&mut SpawnAuthorizationContract)) -> String {
        let mut c = valid();
        mutate(&mut c);
        c.validate()
            .expect_err("the mutated contract must be refused")
    }

    #[test]
    fn validate_rejects_a_runner_key_with_a_blank_name() {
        let e = runner_key_err(|c| c.runner_keys[0].agent_name = "  ".into());
        assert!(e.contains("blank agent_name"), "{e}");
    }

    #[test]
    fn validate_rejects_a_runner_key_with_a_blank_field() {
        for field in ["spawn_path", "call_site", "purpose"] {
            let e = runner_key_err(|c| {
                let k = &mut c.runner_keys[0];
                match field {
                    "spawn_path" => k.spawn_path = " ".into(),
                    "call_site" => k.call_site = String::new(),
                    _ => k.purpose = "\t".into(),
                }
            });
            assert!(e.contains(&format!("blank {field}")), "{field}: {e}");
        }
    }

    #[test]
    fn validate_rejects_a_runner_key_outside_the_registry_grammar() {
        // The looping supervisor's display-name shape: no row can carry it.
        for bad in ["Merge Shepherd", "runner.instance", "RUNNER-INSTANCE"] {
            let e = runner_key_err(|c| c.runner_keys[0].agent_name = bad.into());
            assert!(e.contains("registry agent_name grammar"), "{bad}: {e}");
        }
        let long = "a".repeat(MAX_AGENT_NAME_LEN + 1);
        let e = runner_key_err(|c| c.runner_keys[0].agent_name = long);
        assert!(e.contains("registry agent_name grammar"), "{e}");
        // The boundary itself is admitted.
        let mut c = valid();
        c.runner_keys[0].agent_name = "a".repeat(MAX_AGENT_NAME_LEN);
        assert!(c.validate().is_ok());
    }

    #[test]
    fn validate_rejects_a_runner_key_on_an_unknown_path() {
        let e = runner_key_err(|c| c.runner_keys[0].spawn_path = "not_a_path".into());
        assert!(e.contains("unknown spawn_path"), "{e}");
    }

    #[test]
    fn validate_rejects_a_duplicate_runner_key() {
        let e = runner_key_err(|c| {
            let dup = c.runner_keys[0].clone();
            c.runner_keys.push(dup);
        });
        assert!(e.contains("declared twice"), "{e}");
    }

    #[test]
    fn validate_rejects_a_runner_key_that_is_also_a_kind_seed() {
        let e = runner_key_err(|c| {
            let k = &c.kind_seeds[0];
            let (name, path) = (k.agent_name.clone(), k.spawn_path.clone());
            c.runner_keys[0].agent_name = name;
            c.runner_keys[0].spawn_path = path;
        });
        assert!(e.contains("also a kind_seeds agent_name"), "{e}");
    }

    #[test]
    fn validate_rejects_a_runner_key_named_after_a_spawn_path() {
        // Every class seed's path is a spawn_path (validated above), so this
        // covers both: a runner key IS the class row it is named after.
        for path in valid().spawn_paths {
            let e = runner_key_err(|c| c.runner_keys[0].agent_name = path.clone());
            assert!(e.contains("named after a spawn_path"), "{path}: {e}");
        }
    }

    /// The harness's built-in Agent-tool types are declared, lowercased,
    /// in-session, `fork`-free — and NOT seeded.
    #[test]
    fn the_harness_builtin_roles_are_declared_and_unseeded() {
        let c = contract();
        let names: Vec<&str> = c
            .harness_builtin_roles
            .iter()
            .map(|r| r.name.as_str())
            .collect();
        assert_eq!(
            names,
            vec![
                "general-purpose",
                "explore",
                "plan",
                "statusline-setup",
                "claude-code-guide",
            ]
        );
        assert!(!names.contains(&"fork"), "`fork` is not an agent type");
        for r in &c.harness_builtin_roles {
            assert_eq!(r.spawn_path, HARNESS_BUILTIN_SPAWN_PATH, "{}", r.name);
            assert_eq!(r.name, r.name.to_ascii_lowercase(), "{}", r.name);
        }
        let seeded: Vec<String> = c.seeded_keys().into_iter().map(|(n, _)| n).collect();
        for n in &names {
            assert!(
                !seeded.iter().any(|s| s == n),
                "harness built-in `{n}` must never be seeded"
            );
        }
    }

    #[test]
    fn harness_builtin_lookup_is_case_insensitive() {
        let c = contract();
        // The harness spells these `Explore` and `Plan`; the key is lowercase.
        assert_eq!(
            c.harness_builtin_role("Explore").map(|r| r.name.as_str()),
            Some("explore")
        );
        assert!(c.is_harness_builtin_role("Plan"));
        assert!(c.is_harness_builtin_role("general-purpose"));
        assert!(!c.is_harness_builtin_role("fork"));
        assert!(!c.is_harness_builtin_role("code-reviewer"));
    }

    #[test]
    fn a_contract_without_harness_builtin_roles_still_parses() {
        // `#[serde(default)]`: a consumer pinned to an older contract file
        // (one with no such key) must keep parsing it.
        let mut v: serde_json::Value = serde_json::from_str(CONTRACT_JSON).unwrap();
        assert!(
            v.as_object_mut()
                .unwrap()
                .remove("harness_builtin_roles")
                .is_some(),
            "the fixture must actually drop the key"
        );
        let c: SpawnAuthorizationContract = serde_json::from_value(v).unwrap();
        assert!(c.harness_builtin_roles.is_empty());
        assert!(c.validate().is_ok());
    }

    fn builtin_err(mutate: impl FnOnce(&mut SpawnAuthorizationContract)) -> String {
        runner_key_err(mutate)
    }

    #[test]
    fn validate_rejects_a_harness_builtin_role_named_after_a_kind_seed() {
        let e = builtin_err(|c| {
            c.harness_builtin_roles[0].name = c.kind_seeds[0].agent_name.clone();
        });
        assert!(e.contains("collides with a kind_seeds agent_name"), "{e}");
        // A mixed-case kind folds onto the built-in under a lowercasing lookup.
        let e = builtin_err(|c| {
            c.kind_seeds[0].agent_name = c.harness_builtin_roles[0].name.to_ascii_uppercase();
        });
        assert!(e.contains("collides with a kind_seeds agent_name"), "{e}");
    }

    #[test]
    fn validate_rejects_a_harness_builtin_role_named_after_a_class_seed() {
        for path in valid().spawn_paths {
            let e = builtin_err(|c| c.harness_builtin_roles[0].name = path.clone());
            assert!(
                e.contains("collides with a spawn_path / class seed"),
                "{path}: {e}"
            );
        }
    }

    #[test]
    fn validate_rejects_a_harness_builtin_role_named_after_a_runner_key() {
        let e = builtin_err(|c| {
            c.harness_builtin_roles[0].name = c.runner_keys[0].agent_name.clone();
        });
        assert!(e.contains("collides with a runner_keys agent_name"), "{e}");
    }

    #[test]
    fn validate_rejects_a_malformed_harness_builtin_role() {
        let e = builtin_err(|c| c.harness_builtin_roles[0].name = " ".into());
        assert!(e.contains("blank name"), "{e}");
        let e = builtin_err(|c| c.harness_builtin_roles[0].purpose = String::new());
        assert!(e.contains("blank purpose"), "{e}");
        // The harness's own spelling must be lowercased before it is declared.
        let e = builtin_err(|c| c.harness_builtin_roles[0].name = "Explore".into());
        assert!(e.contains("registry agent_name grammar"), "{e}");
        let e = builtin_err(|c| {
            c.harness_builtin_roles[0].spawn_path = "parallel_fanout".into();
        });
        assert!(e.contains("always `in_session_subagent`"), "{e}");
        let e = builtin_err(|c| c.harness_builtin_roles[0].name = "fork".into());
        assert!(e.contains("not an agent type"), "{e}");
        let e = builtin_err(|c| {
            let dup = c.harness_builtin_roles[0].clone();
            c.harness_builtin_roles.push(dup);
        });
        assert!(e.contains("declared twice"), "{e}");
    }

    /// The review gate's agent is declared, on the path the harness spawns it
    /// on. By name, not by count: renaming the entry must go red here.
    #[test]
    fn code_reviewer_is_a_policy_required_agent() {
        let c = contract();
        let names: Vec<&str> = c
            .policy_required_agents
            .iter()
            .map(|a| a.agent_name.as_str())
            .collect();
        assert_eq!(names, vec!["code-reviewer"]);
        let a = c
            .policy_required_agent("code-reviewer")
            .expect("code-reviewer is declared policy-required");
        assert_eq!(a.spawn_path, "in_session_subagent");
    }

    #[test]
    fn policy_required_agents_are_seeded() {
        assert!(
            contract().seeded_keys().contains(&(
                "code-reviewer".to_string(),
                "in_session_subagent".to_string()
            )),
            "the seeder must WRITE the row the review gate reads"
        );
    }

    #[test]
    fn policy_required_lookup_is_case_insensitive() {
        let c = contract();
        assert!(c.policy_required_agent("Code-Reviewer").is_some());
        assert!(c.policy_required_agent("test-generator").is_none());
        // A seeded kind is a row too, but no policy requires it.
        assert!(c.policy_required_agent("gate_continuation").is_none());
    }

    #[test]
    fn a_contract_without_policy_required_agents_does_not_parse() {
        let mut v: serde_json::Value = serde_json::from_str(CONTRACT_JSON).unwrap();
        assert!(
            v.as_object_mut()
                .unwrap()
                .remove("policy_required_agents")
                .is_some(),
            "the fixture must actually drop the key"
        );
        let e = serde_json::from_value::<SpawnAuthorizationContract>(v)
            .expect_err("a missing list must not read as `no agent is required`")
            .to_string();
        assert!(e.contains("missing field `policy_required_agents`"), "{e}");
    }

    #[test]
    fn a_policy_required_agent_with_an_unknown_key_is_refused() {
        // A pure addition: every required field is still present, so this can
        // only go green on `deny_unknown_fields`.
        let mut v: serde_json::Value = serde_json::from_str(CONTRACT_JSON).unwrap();
        v["policy_required_agents"][0]["disposition"] = "block".into();
        let e = serde_json::from_value::<SpawnAuthorizationContract>(v)
            .expect_err("an unknown key must fail the parse, not vanish")
            .to_string();
        assert!(e.contains("unknown field `disposition`"), "{e}");
    }

    #[test]
    fn validate_rejects_an_empty_policy_required_list() {
        let e = runner_key_err(|c| c.policy_required_agents.clear());
        assert!(
            e.contains("policy_required_agents must not be empty"),
            "{e}"
        );
    }

    #[test]
    fn validate_rejects_a_policy_required_agent_outside_the_registry_grammar() {
        for bad in ["", "  ", "Code-Reviewer", "code.reviewer"] {
            let e = runner_key_err(|c| c.policy_required_agents[0].agent_name = bad.into());
            assert!(e.contains("policy-required agent"), "{bad:?}: {e}");
            assert!(e.contains("agent_name grammar"), "{bad:?}: {e}");
        }
    }

    #[test]
    fn validate_rejects_a_policy_required_agent_on_an_unknown_path() {
        let e = runner_key_err(|c| c.policy_required_agents[0].spawn_path = "not_a_path".into());
        assert!(e.contains("policy-required agent"), "{e}");
        assert!(e.contains("unknown spawn_path `not_a_path`"), "{e}");
    }

    #[test]
    fn validate_rejects_a_policy_required_agent_with_a_blank_purpose() {
        let e = runner_key_err(|c| c.policy_required_agents[0].purpose = " ".into());
        assert!(
            e.contains("policy-required agent `code-reviewer` has a blank purpose"),
            "{e}"
        );
    }

    #[test]
    fn validate_rejects_a_duplicate_policy_required_agent() {
        let e = runner_key_err(|c| {
            let dup = c.policy_required_agents[0].clone();
            c.policy_required_agents.push(dup);
        });
        assert!(
            e.contains("policy-required agent `code-reviewer` is declared twice"),
            "{e}"
        );
    }

    #[test]
    fn validate_rejects_fork_as_a_policy_required_agent() {
        let e = runner_key_err(|c| c.policy_required_agents[0].agent_name = "fork".into());
        assert!(e.contains("not an agent type"), "{e}");
        assert!(e.contains("policy-required agent"), "{e}");
    }

    #[test]
    fn validate_rejects_a_policy_required_agent_named_after_a_kind_seed() {
        let e = runner_key_err(|c| {
            c.policy_required_agents[0].agent_name = c.kind_seeds[0].agent_name.clone();
        });
        assert!(e.contains("collides with a kind_seeds agent_name"), "{e}");
        assert!(e.contains("policy-required agent"), "{e}");
        // A mixed-case kind folds onto the agent under a lowercasing lookup.
        let e = runner_key_err(|c| c.kind_seeds[0].agent_name = "CODE-REVIEWER".into());
        assert!(e.contains("collides with a kind_seeds agent_name"), "{e}");
    }

    #[test]
    fn validate_rejects_a_policy_required_agent_named_after_a_spawn_path() {
        // Every class seed's path is a spawn_path, so this covers a class too.
        for path in valid().spawn_paths {
            let e = runner_key_err(|c| c.policy_required_agents[0].agent_name = path.clone());
            assert!(
                e.contains("collides with a spawn_path / class seed"),
                "{path}: {e}"
            );
            assert!(e.contains("policy-required agent"), "{path}: {e}");
        }
    }

    #[test]
    fn validate_rejects_a_policy_required_agent_named_after_a_runner_key() {
        let e = runner_key_err(|c| {
            c.policy_required_agents[0].agent_name = c.runner_keys[0].agent_name.clone();
        });
        assert!(e.contains("collides with a runner_keys agent_name"), "{e}");
        assert!(e.contains("policy-required agent"), "{e}");
    }

    #[test]
    fn validate_rejects_a_policy_required_agent_named_after_a_harness_builtin() {
        let e = runner_key_err(|c| {
            c.policy_required_agents[0].agent_name = c.harness_builtin_roles[0].name.clone();
        });
        assert!(
            e.contains("collides with a harness_builtin_roles name"),
            "{e}"
        );
        assert!(e.contains("policy-required agent"), "{e}");
    }

    #[test]
    fn an_unknown_field_in_the_contract_is_refused() {
        // Silently dropping a key is the failure mode this whole artifact
        // exists to end: a `disposition` a reviewer believes they set, on a row
        // whose type has no such field, reads as set and behaves as absent.
        //
        // The injected key must be a PURE ADDITION. Renaming an existing one
        // (`"seeded"` -> `"seeded_typo"`) also fails the parse today, but on
        // the REQUIRED FIELD MISSING arm — a green that says nothing about
        // whether unknown keys are refused. That is the vacuity this repo's
        // own `check-generated-drift.sh` header was written about.
        let anchor = "\"spawn_path\": \"parallel_fanout\"";
        assert!(
            CONTRACT_JSON.contains(anchor),
            "anchor must exist to inject at"
        );
        let broken = CONTRACT_JSON.replacen(
            anchor,
            "\"disposition\": \"block\", \"spawn_path\": \"parallel_fanout\"",
            1,
        );
        assert_ne!(
            broken, CONTRACT_JSON,
            "the fixture must actually be altered"
        );
        assert!(
            serde_json::from_str::<SpawnAuthorizationContract>(&broken).is_err(),
            "an unrecognized key must fail the parse, not vanish — every \
             required field is still present here, so this can only go green \
             on `deny_unknown_fields`"
        );
    }

    #[test]
    fn validate_accepts_the_shipped_contract() {
        // The companion to EVERY rejection above: proves they are refusing the
        // INJECTED fault, not failing for some unrelated reason that would make
        // every fixture red regardless. (Deliberately not a count — the "five"
        // this said originally was already stale by the time it landed, and a
        // number here rots on every added arm.)
        assert!(valid().validate().is_ok());
    }
}
