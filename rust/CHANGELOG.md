# Changelog

## [9.6.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v9.5.0...rust-v9.6.0) (2026-12-31)


### Features

* let a recurring agent's target name the testbed role ([c1e740c](https://github.com/qontinui/qontinui-schemas/commit/c1e740c8cc3ee2ad7f39337b30c91505c6d91ab6))

## [9.5.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v9.4.0...rust-v9.5.0) (2026-12-31)


### Features

* add the runner_error_triage spawn kind, its work type and its forms ([5c3201a](https://github.com/qontinui/qontinui-schemas/commit/5c3201a85822196552932d12887b61b3ade1992b))
* name the case that no computer may take a runner-error session ([a3f4a9a](https://github.com/qontinui/qontinui-schemas/commit/a3f4a9a942c5af6b2c93a316faa295df522de798))

## [9.4.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v9.3.0...rust-v9.4.0) (2026-12-28)


### Features

* let state targets carry search options ([8915990](https://github.com/qontinui/qontinui-schemas/commit/8915990a72796534bb6b09d6a8bb657fe07b1f9a))

## [9.3.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v9.2.0...rust-v9.3.0) (2026-12-27)


### Features

* let an accessibility target name its browser tab ([1aa57c8](https://github.com/qontinui/qontinui-schemas/commit/1aa57c8792a8a04c13d8eda05b6e9d5043b93446))

## [9.2.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v9.1.0...rust-v9.2.0) (2026-12-24)


### Features

* **spawn-contract:** declare the policy-required agents coord seeds ([b284fba](https://github.com/qontinui/qontinui-schemas/commit/b284fba3109e09e54072f03560a5e6b05dd3b94b))

## [9.1.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v9.0.0...rust-v9.1.0) (2026-12-23)


### Features

* add the four crew session work types and spawn kinds ([fbc0427](https://github.com/qontinui/qontinui-schemas/commit/fbc0427f865488e4bfdd524a7fa26b33f7451b8e))


### Bug Fixes

* say what the crew shepherd and review kinds really do ([f082a51](https://github.com/qontinui/qontinui-schemas/commit/f082a5124cbc4f6660548033d0e9537767c08ffd))

## [9.0.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v8.0.0...rust-v9.0.0) (2026-12-14)


### ⚠ BREAKING CHANGES

* spec_check::AssertionOutcome is renamed SpecAssertionVerdict and gains `Unknown { code: outcome::UnknownCode }` (`{"status":"unknown", "code":...}` on the wire), freeing the AssertionOutcome name for the shared three-state enum.

### Features

* one three-state verdict vocabulary and one fold, with no pass from an absence ([aa83241](https://github.com/qontinui/qontinui-schemas/commit/aa83241e013e56170361bbb250d76492666935c1))
* **spec-api-events:** the demote event names its verdict; result schema v2 is the unknown verdict ([a68c4c1](https://github.com/qontinui/qontinui-schemas/commit/a68c4c17c3d5f8031e69946cdecaa389bcbcbef8))


### Bug Fixes

* a folded outcome read off the wire cannot claim a pass the fold could not give ([985237d](https://github.com/qontinui/qontinui-schemas/commit/985237da1a47eaf56eb5f88f775008fa36e38bd4))
* **outcome:** carry main's vision-core UnknownCode doc text into the qontinui-types twin ([157d2f3](https://github.com/qontinui/qontinui-schemas/commit/157d2f388c7368a3371e3a732231218d8d8994f6))
* **outcome:** scope FoldedOutcome's promise to Rust, saturate total(), label failed-line codes ([7d48af5](https://github.com/qontinui/qontinui-schemas/commit/7d48af5972f03141a5719c65503fa50453c28d15))
* refuse an overflowing count sum and close the schema-vs-deserializer gaps ([df7c66a](https://github.com/qontinui/qontinui-schemas/commit/df7c66a0bc0e31e89c1bead713068874c3bca379))

## [8.0.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v7.0.0...rust-v8.0.0) (2026-12-12)


### ⚠ BREAKING CHANGES

* the three types leave qontinui_schemas.api and the qontinui-types crate.

### Features

* delete the Historical Playback execution schemas (supersedes [#312](https://github.com/qontinui/qontinui-schemas/issues/312)) ([8a2843d](https://github.com/qontinui/qontinui-schemas/commit/8a2843d25cc895aececdbdd75702937082e34a17))

## [7.0.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v6.2.0...rust-v7.0.0) (2026-12-09)


### ⚠ BREAKING CHANGES

* **types:** CanonicalHashError drops Canonicalize and gains NonFiniteNumber, UnsafeInteger and Serialize. Hashes change for inputs whose object keys sort differently in RFC 8785 than in serde_jcs (a key that prefixes another followed by U+0020/U+0021, control characters, or supplementary-plane vs U+E000-U+FFFF keys) and for any f32 field, which is now hashed as its widened f64. Keys made of ASCII letters, digits, _, - and . are unchanged. Inputs holding NaN, infinity or integers beyond 2^53-1 now return an error instead of a hash. SpecCheckResult.spec_content_hash is Option<String>.
* qontinui-types no longer exports WorkerCoordinationMessage or ExtendIterationsRequest; the runner's schema_export registrations for them must be removed alongside (paired runner PR).
* **vision-core:** element_above without paint-order evidence is unknown{hit_test_unmeasurable}
* qontinui_types::verification::VerificationAgentContext and its TS/Python bindings are removed; they had no producer or consumer (coord finding 7c536351 item 1).
* qontinui_types::verification no longer exports VerificationResult, DomainVerificationResult, IterationVerificationResults or TaskCompletionResult; qontinui_schemas.generated no longer exports their bindings, and @qontinui/shared-types no longer ships them under src/generated (no entry point ever re-exported them).

### Features

* declare dispatch_settable on each session work type ([ecac6bc](https://github.com/qontinui/qontinui-schemas/commit/ecac6bc2c9b28e087fc193f5562cc8bdd00e8eca))
* delete producer-less WorkerCoordinationMessage and ExtendIterationsRequest ([cf02ead](https://github.com/qontinui/qontinui-schemas/commit/cf02ead93549e55225e108f72ed641bb63ee3725))
* delete the dead VerificationAgentContext DTO ([4c1d051](https://github.com/qontinui/qontinui-schemas/commit/4c1d05168f92e8ee2c3e7552c38b894219080518))
* delete the orchestrator verifier's result DTOs ([92badbd](https://github.com/qontinui/qontinui-schemas/commit/92badbd052a1fae4ac0df1deb10210efa6d123df))
* **host-calibration:** shared fact types and pure /proc + cgroup parsers ([098ae59](https://github.com/qontinui/qontinui-schemas/commit/098ae590c6f433a52b617f31486eb18ec0297f12))
* **journey:** EdgeOutcome::VerdictUnknown for an action whose own verdict was not stated ([f0302fa](https://github.com/qontinui/qontinui-schemas/commit/f0302fa0df2de2dae9f6366c38587dcebbee1c37))
* **scheduler:** add ScheduledTaskType::Command and CommandOutput ([4ee3077](https://github.com/qontinui/qontinui-schemas/commit/4ee307777e1b1e2c01446eaf047fb09e15b696a7))
* **spawn-contract:** declare the harness built-in Agent-tool roles ([e153623](https://github.com/qontinui/qontinui-schemas/commit/e1536233af4b10e18c97ff3e6c41cec627615821))
* **types:** freeze the ledger envelope v1 with a golden schema ([6f3c547](https://github.com/qontinui/qontinui-schemas/commit/6f3c5475a63d6f8737d383fce194a9e051f216c7))
* **types:** measurement declaration grammar for .qontinui/measurements.toml ([9178ace](https://github.com/qontinui/qontinui-schemas/commit/9178ace9dfc546f898dc5d9449191c65520ca739))
* **vision-core:** hit_test_unmeasurable, and element_above answers it ([39a64bc](https://github.com/qontinui/qontinui-schemas/commit/39a64bcba20dfde940b6aea201e9c54e1cf6fa79))


### Bug Fixes

* merge_train glossary lists what actually holds a green PR (glossary v3) ([c9014c6](https://github.com/qontinui/qontinui-schemas/commit/c9014c63f00ef40a879ad1ca1b932d7756a69f94))
* merge_train glossary names an unknown main as a hold too ([3b6e951](https://github.com/qontinui/qontinui-schemas/commit/3b6e9518df987cc574c2e0cf6b62dbdfde2b5b8c))
* name the escalate-review lane in merge_shepherd; tighten missing-field test ([ee717e3](https://github.com/qontinui/qontinui-schemas/commit/ee717e3baa2ed63ab732bc2fb91bad58e7d0bb4d))
* **spawn-contract:** fold case in the built-in/kind collision check ([8088f9f](https://github.com/qontinui/qontinui-schemas/commit/8088f9f4b8b6943d9cce450dbebc81c86f5a6b07))
* **types:** audit map values only and pin the variant path pops ([334bef2](https://github.com/qontinui/qontinui-schemas/commit/334bef25f3640ef3b9505eb3db899e74542bd492))
* **types:** bound envelope integers and make its patterns newline-proof ([ebeeb4b](https://github.com/qontinui/qontinui-schemas/commit/ebeeb4ba462d24ba27a8d7ec1139d607a00d306c))
* **types:** enforce the ledger engine checker's declared rules and correct the ajv recipe docs ([3558adb](https://github.com/qontinui/qontinui-schemas/commit/3558adb14a208dec00854cbfab66d6277befdde2))
* **types:** gate measurement_decl behind a feature and tighten its parser ([d1826d8](https://github.com/qontinui/qontinui-schemas/commit/d1826d8fb46ff479abd4b93e41302e3b1a90f30f))
* **types:** hash the ledger chain over a genuine RFC 8785 canonicalizer ([d6c14fe](https://github.com/qontinui/qontinui-schemas/commit/d6c14fe018ed1d22256e860ce740386b22146ef1))
* **types:** make canonical_hash genuine RFC 8785 and delete serde_jcs ([4dcf924](https://github.com/qontinui/qontinui-schemas/commit/4dcf924aa2c3a68c94ad12839ab7fe6e11a1d874))
* **types:** make the envelope chain hash reproducible across languages ([89a7672](https://github.com/qontinui/qontinui-schemas/commit/89a7672c514f33bc146cd3562927888749bd9e16))
* **types:** make the frozen ledger envelope schema carry validate()'s rules ([50f3729](https://github.com/qontinui/qontinui-schemas/commit/50f37298130e00337e73129dba567d9c38cca557))
* **types:** pin the ledger checker's ajv to NODE_PATH by resolved path and count each refusal once ([28b36ca](https://github.com/qontinui/qontinui-schemas/commit/28b36ca504dbf44bc93b90853c7ec5bd48241334))
* **types:** satisfy clippy needless_bool on Rust 1.100 in JourneyFilter::keeps ([a334b16](https://github.com/qontinui/qontinui-schemas/commit/a334b16ffb2c5744abe0c9b3a7131e6d23036f12))

## [6.2.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v6.1.0...rust-v6.2.0) (2026-11-10)


### Features

* **spawn-contract:** declare the runner's by-name spawn keys as unseeded runner_keys ([9377410](https://github.com/qontinui/qontinui-schemas/commit/93774102e7bf9208af0a5a2fb4ceb5a00a74906b))


### Bug Fixes

* **spawn-contract:** name the half of coord's grammar runner_keys checks; drop an unreachable branch ([39287a8](https://github.com/qontinui/qontinui-schemas/commit/39287a8d51831411a98d2cb6776faebfac619393))

## [6.1.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v6.0.0...rust-v6.1.0) (2026-11-09)


### Features

* **refusal:** add request_access next-action kind ([cfea2b8](https://github.com/qontinui/qontinui-schemas/commit/cfea2b88430591186b50b2b6e2e4e381ef649824))
* **schemas:** RunnerCrash carries the crashed process's pid ([dfe1964](https://github.com/qontinui/qontinui-schemas/commit/dfe19640728b484b298ecfa1ab11e26b04c2ef8d))
* **terminal:** TerminalLayout wire type for the runner's GET /terminal-layout ([f6c2016](https://github.com/qontinui/qontinui-schemas/commit/f6c20161c931c4be61f2bac09af308e7e6144db0))

## [6.0.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v5.0.1...rust-v6.0.0) (2026-11-08)


### ⚠ BREAKING CHANGES

* delete ExecutePlaybookStep.playbook_path, which no executor reads

### Features

* delete ExecutePlaybookStep.playbook_path, which no executor reads ([c945e03](https://github.com/qontinui/qontinui-schemas/commit/c945e036fceeeaf56ec169ed25fa1cb776802a6f))

## [5.0.1](https://github.com/qontinui/qontinui-schemas/compare/rust-v5.0.0...rust-v5.0.1) (2026-11-03)


### Bug Fixes

* **scheduler:** match RecurringAgentParamSchema to coord's served shape; accept TARGET_NONE ([b654866](https://github.com/qontinui/qontinui-schemas/commit/b65486669b0c4c28410efc2fc3fc768636435e92))

## [5.0.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v4.8.0...rust-v5.0.0) (2026-11-02)


### ⚠ BREAKING CHANGES

* WorkspaceRoot::require returns WorkspaceRootUnresolved; qontinui_workspace_root and resolve_workspace_root take a session_repo argument; WorkspaceRootKind gains SessionRepoParent.

### Features

* declare the registry snapshot age bound in the spawn contract ([3655957](https://github.com/qontinui/qontinui-schemas/commit/36559574eecc4b6b569b943a11ea0881361fc893))
* **scheduler:** recurring-agent spec, target, status report; ScheduledTask managed + timezone ([8dad1d5](https://github.com/qontinui/qontinui-schemas/commit/8dad1d5cd2c82430859bcef5832bf4646e859aab))
* **scheduler:** RemoteAgent carries effort, ultracode and effort_profile ([55eedce](https://github.com/qontinui/qontinui-schemas/commit/55eedceb1a60d0f348866c221338e7a162f98bc4))
* **session-work-type:** the session run-record vocabulary contract ([b12e73f](https://github.com/qontinui/qontinui-schemas/commit/b12e73f152ab92a24d11cf4825ba1870b7c7cc53))
* **spawn-authorization:** seed admission_stall_fix_dispatch as its own kind ([a14ee98](https://github.com/qontinui/qontinui-schemas/commit/a14ee98cda4f0af69b6262539df4f07db85ae710))
* spec_model — typed spec-artifact frontmatter and the EARS vocabulary ([162dd0a](https://github.com/qontinui/qontinui-schemas/commit/162dd0a9df655e483799876c62eb4aed70106b23))
* typed workspace-root refusal and the session-repository rung ([441c49d](https://github.com/qontinui/qontinui-schemas/commit/441c49d854b884c9ee2ffd7176d9838d3e2b1800))
* **types:** journey graph queries over the edge ledger, pinned to multistate ([429d17f](https://github.com/qontinui/qontinui-schemas/commit/429d17f64f28c5aafcdc089f48d04ee70a9670fd))
* **types:** public trusted_edge_row and JourneyFilter::keeps for the runner's edge-timing route ([31b2286](https://github.com/qontinui/qontinui-schemas/commit/31b2286e5459868abc014ab95b6f0aefbd4bb837))
* **vision-core:** interaction timeline, timeline assertions, ledger projection and edge timing ([3d6c9bf](https://github.com/qontinui/qontinui-schemas/commit/3d6c9bfb338bb240fba1b021f59ce2b0a557c07d))


### Bug Fixes

* **paths:** a symlinked worktree spelling still resolves; pin the format against real git ([f44a1c3](https://github.com/qontinui/qontinui-schemas/commit/f44a1c35427023723e5249edf71ca1b00f2598d8))
* **types:** a departure left out of the navigation set never settles a negative ([06f15ac](https://github.com/qontinui/qontinui-schemas/commit/06f15ac3130d6d6ba5aeabf587e1e998f2e91801))
* **types:** a rejected row's trigger is untrusted; absent gate names an unobserved subject ([6a83a29](https://github.com/qontinui/qontinui-schemas/commit/6a83a29f0966691517bb02dcd4b547852eeb4052))
* **types:** a settle_timeout-only destination is unconfirmed, never a settled dead end ([280b7f5](https://github.com/qontinui/qontinui-schemas/commit/280b7f5899e6c17459c5b3317a4d58083ada377d))
* **types:** a URL-trigger row is never a genuine negative; test the pop settle_timeout self-loop ([d9d1349](https://github.com/qontinui/qontinui-schemas/commit/d9d13492bad0f0ae67e87399ec53320e9bdd18ea))
* **types:** absent is unreachable over an empty or non-writing ledger; count back arrivals ([9edc750](https://github.com/qontinui/qontinui-schemas/commit/9edc750639a338a4f6b684a81b459a15132bbc9c))
* **types:** an error arrival does not confirm a destination ([b2d0c4a](https://github.com/qontinui/qontinui-schemas/commit/b2d0c4a50c41ed396894b8930e0f4e93579d8e7d))
* **types:** count an excluded negative on a node the graph drops; enumeration invariant ([a595ddd](https://github.com/qontinui/qontinui-schemas/commit/a595ddd842d077bb0a0b09c86bacb20dbed32ad7))
* **types:** error click elsewhere has unknown destination; self-loops are not arrivals ([49f7dae](https://github.com/qontinui/qontinui-schemas/commit/49f7dae193087622c8211cb266659b8aff1d9b33))
* **types:** nothing in a rejected row is trusted; settle_timeout elsewhere is unknown ([5af035b](https://github.com/qontinui/qontinui-schemas/commit/5af035ba5ccd53396586e592887aadd188e8187c))
* **types:** placement keys on the full row; invalid frontier nodes are unplaced ([f064e72](https://github.com/qontinui/qontinui-schemas/commit/f064e72db13e7e0da3aec3afbafc0444e701f18e))
* **types:** prior knowledge never settles beside an open frontier or a non-writing ledger ([7f76b2f](https://github.com/qontinui/qontinui-schemas/commit/7f76b2fc692d0fcbeb9a01e01f51c4a791f46669))
* **types:** settle_timeout self-loop is unmeasured; an error self-loop is a genuine negative ([ecf7248](https://github.com/qontinui/qontinui-schemas/commit/ecf7248c0638e6c4660f7bdb552fdd18d478e455))
* **types:** unplaceable frontier rows, URL arrivals and graph-wide doubt never settle a negative ([58bd297](https://github.com/qontinui/qontinui-schemas/commit/58bd2976cb5dc0175f4a73fffb88830c9438b2ee))
* **vision-core:** the ledger projection keeps element counts, never element identities ([a7b5c4b](https://github.com/qontinui/qontinui-schemas/commit/a7b5c4b9a9dc7170d01b07bccea1455fb6384644))

## [4.8.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v4.7.0...rust-v4.8.0) (2026-10-22)


### Features

* add ScheduledTaskType::Script (command, working_directory, timeout_seconds) ([20c02a8](https://github.com/qontinui/qontinui-schemas/commit/20c02a87d257a34fbff761c8f8f82f3a2c9fa44a))
* build_census pure core, owner classifier and capacity cause ([ac4b36e](https://github.com/qontinui/qontinui-schemas/commit/ac4b36e840a6ccf9223e0ca6a81ddf9ed9fe3716))
* **ci-exec:** capture run outcomes and share coord's run_outcomes validator ([2f886a3](https://github.com/qontinui/qontinui-schemas/commit/2f886a3f2650d82a91b4cd0e7a43a4e9113578d4))
* **spawn-authorization:** operator_page_remediation spawn kind ([9777f7e](https://github.com/qontinui/qontinui-schemas/commit/9777f7e91b7965495d7e7d2f10043dae48700f50))
* **types:** host_sizing — shared cargo job/slot sizing + golden table ([5a75977](https://github.com/qontinui/qontinui-schemas/commit/5a75977cdfdd75fcdf16e510ee673ff31d417748))


### Bug Fixes

* **ci-exec:** bound and harden the run-outcomes capture ([d8bd1bc](https://github.com/qontinui/qontinui-schemas/commit/d8bd1bc7ce0e90b68554bc9630167e7a376defc8))
* **ci-exec:** bump zip to 9 for RUSTSEC-2026-0367..0369 ([3ac862b](https://github.com/qontinui/qontinui-schemas/commit/3ac862bcb2ed38860445a4befbd30185096d6ef0))
* restore run-outcomes capture and ts 2.4.0 reverted by 3ac862bc ([0d2fd65](https://github.com/qontinui/qontinui-schemas/commit/0d2fd65ed1f2b7e71b7276901b0266270c167aa9))
* **types:** pin build_jobs rounding and the 8 GiB edge; mirror host-probe in ci.toml ([03960d9](https://github.com/qontinui/qontinui-schemas/commit/03960d9f25c4d6701d64ed97ef8b6c2ef343984c))

## [4.7.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v4.6.0...rust-v4.7.0) (2026-10-13)


### Features

* **cloud_twin:** add cloud twin contract module ([8e40ed8](https://github.com/qontinui/qontinui-schemas/commit/8e40ed8f4ccd15a20dc1a94c40f61e70483b1eb1))
* **cloud_twin:** compute SubstitutionBlock here and validate wire invariants ([eda1fff](https://github.com/qontinui/qontinui-schemas/commit/eda1fff782851dc8ca0d19b6391b09d23aa466a4))


### Bug Fixes

* **cloud_twin:** bound n and oracle_share of unknown-op blocks on the wire ([490fb97](https://github.com/qontinui/qontinui-schemas/commit/490fb97541eee52d28d6fecb3d780947780b3145))
* **cloud_twin:** check substitution blocks against their exercised ops ([fe01f37](https://github.com/qontinui/qontinui-schemas/commit/fe01f37975d0baa7d1eb0299360c4a2717e62a3d))
* **cloud_twin:** close remaining wire gaps and refuse misspelled fields ([13cd143](https://github.com/qontinui/qontinui-schemas/commit/13cd1437957555c6dad7b26460122dc4fae24609))

## [4.6.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v4.5.1...rust-v4.6.0) (2026-10-13)


### Features

* **types:** add ImageSlotSpec, the declared contract of one image placement ([1288679](https://github.com/qontinui/qontinui-schemas/commit/12886796e2c83d8b9fce7ceec204a1c230e0a091))


### Bug Fixes

* **types:** close the ImageSlotSpec pre-PR review findings ([775abdc](https://github.com/qontinui/qontinui-schemas/commit/775abdcc7577e496c4f67ff5263fdab5b6eee2c6))
* **types:** make the stale-binding fixture's history true and checkable ([89c3c3d](https://github.com/qontinui/qontinui-schemas/commit/89c3c3db4712ca35901294b40d9192f2dcdb10c2))
* **types:** pin the stale-binding exemption and compare region edges exactly ([73a6085](https://github.com/qontinui/qontinui-schemas/commit/73a6085746f433686277de70b5feaa51ac1e2170))

## [4.5.1](https://github.com/qontinui/qontinui-schemas/compare/rust-v4.5.0...rust-v4.5.1) (2026-10-13)


### Bug Fixes

* address pre-PR review of the glossary v2 corrections ([e797a9b](https://github.com/qontinui/qontinui-schemas/commit/e797a9b443121d3580b7d6129b4ed961378639b7))
* correct seven glossary terms that disagree with the services (glossary v2) ([2253e55](https://github.com/qontinui/qontinui-schemas/commit/2253e55cc8d40a90508484dc3ff65d3231616b68))

## [4.5.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v4.4.0...rust-v4.5.0) (2026-10-13)


### Features

* **types:** CliProfile, SessionFailure and a shared CapabilityState ([0662611](https://github.com/qontinui/qontinui-schemas/commit/066261185d58160f06a1c3c69c1a157730974233))

## [4.4.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v4.3.0...rust-v4.4.0) (2026-10-06)


### Features

* build_admission — the pure per-invocation build admission core ([cdb815a](https://github.com/qontinui/qontinui-schemas/commit/cdb815a655149bb453ea312af89d31426fb63c22))


### Bug Fixes

* build_admission backfill uses p50 shadow and p90 candidates; floor respects the reserve ([cb72d39](https://github.com/qontinui/qontinui-schemas/commit/cb72d397b6aea6bc89ae20764a38946797388a05))
* build_admission names BelowReserve when an idle host holds the floor back ([3ca5b0a](https://github.com/qontinui/qontinui-schemas/commit/3ca5b0aeb372872d717c814c783a99332823cb21))
* build_admission review findings — jobs identity, lone paused lease, floor scope ([bc4d7df](https://github.com/qontinui/qontinui-schemas/commit/bc4d7dfd960249f11fe7c0cd50ee060fa01ae4a3))

## [4.3.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v4.2.0...rust-v4.3.0) (2026-10-06)


### Features

* **journey:** a Navigation trigger names no affordance at all ([862b5d5](https://github.com/qontinui/qontinui-schemas/commit/862b5d58eac25984add58b50d8c4d22297bfab54))
* **journey:** validate the Navigation trigger invariant ([db340c6](https://github.com/qontinui/qontinui-schemas/commit/db340c67a38d7ca4f2289bd7d931b79105059679))

## [4.2.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v4.1.0...rust-v4.2.0) (2026-10-06)


### Features

* **journey:** ChokePoint::Navigation for agent-driven navigation ([0b9dba5](https://github.com/qontinui/qontinui-schemas/commit/0b9dba5bf9141ca5175f395f124abc9ba1e55291))
* **refusal:** generic HTTP-class refusal codes every producer can share ([3db4fba](https://github.com/qontinui/qontinui-schemas/commit/3db4fba446afa07774cd04991ce93cd29e5e0ae5))
* **rust:** commit the refusal render fixture generator ([d9e7fd4](https://github.com/qontinui/qontinui-schemas/commit/d9e7fd4c1ddbc30c7adb634520c9d02dc519faf8))
* **types:** shared Page&lt;T&gt;, Bound and keyset cursor codec for bounded reads ([d6cc075](https://github.com/qontinui/qontinui-schemas/commit/d6cc075278ccf8e53404288a302f502ce91abf0a))


### Bug Fixes

* **refusal:** a retry_later target says what to re-check before retrying ([ccf7b86](https://github.com/qontinui/qontinui-schemas/commit/ccf7b86f4e9b22c0f61f07e79ad68994e92848aa))
* **refusal:** carry the retry_later target doc into the generated bindings ([c1be97a](https://github.com/qontinui/qontinui-schemas/commit/c1be97a259900ff8bb56bad8840bb98e7c1d00c2))

## [4.1.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v4.0.0...rust-v4.1.0) (2026-10-02)


### Features

* add require_probe scheduler condition (ProbeCondition) ([9374ddc](https://github.com/qontinui/qontinui-schemas/commit/9374ddc1ea11cd9995b09bbaa18739469dc99f21))
* compiled-in product glossary and the Refusal next-action envelope ([030c749](https://github.com/qontinui/qontinui-schemas/commit/030c7494c84727c7489aa9a678d7ad43528a9cc8))
* **ts:** publish the glossary table and refusal types to TypeScript ([c0af6ca](https://github.com/qontinui/qontinui-schemas/commit/c0af6ca8ebad89295a6060db1c4f5da86d6d52c4))


### Bug Fixes

* continuation deploy/migrate wording, newest-row ledger, relay fidelity ([8f651dd](https://github.com/qontinui/qontinui-schemas/commit/8f651dda78b918d7ee83546de72ae66ba6b57a3b))
* refusal decodes a newer producer's envelope; glossary text matches coord ([a66c34e](https://github.com/qontinui/qontinui-schemas/commit/a66c34e204298225bf48e9f77b38733ac690eb09))
* **ts:** quote glossary table keys so the generator does not lean on the id invariant ([6564c0f](https://github.com/qontinui/qontinui-schemas/commit/6564c0f7f4850016205b822777acf8097904ab86))

## [4.0.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v3.1.0...rust-v4.0.0) (2026-09-30)


### ⚠ BREAKING CHANGES

* UiBridgeAction's #[default] moves from Navigate to Snapshot. An action-less ui_bridge step is displayed as `snapshot` by both step editors and run as one by the runner's handler; only the typed view said `navigate`. Code that relied on UiBridgeAction::default() (or on UiBridgeStep::default().action) being Navigate now gets Snapshot.
* FullRunnerStep and UiBridgeAction are public, non-#[non_exhaustive] enums and gain variants, so an exhaustive match on either no longer compiles.

### Features

* FullRunnerStep covers all 20 registered handlers and parses every live step shape ([8502266](https://github.com/qontinui/qontinui-schemas/commit/8502266f3894f5c0c2c7d0485f751ea1835c6ab6))
* **journey:** journey-twin edge-observation and frontier wire types ([273592f](https://github.com/qontinui/qontinui-schemas/commit/273592f7f29c0a3b48651d074e974ae8d1ebd556))
* UiBridgeAction defaults to snapshot and gains component_action ([f733c88](https://github.com/qontinui/qontinui-schemas/commit/f733c88910dd559f9618e54098964d9c3c5430bb))


### Bug Fixes

* **journey:** close review findings on the journey wire types ([a6ab9e1](https://github.com/qontinui/qontinui-schemas/commit/a6ab9e13a4b78cd0bef146d484b7d6cb6fff81b9))
* **journey:** no concrete URL path in a node; changed may join equal keys ([9e98bca](https://github.com/qontinui/qontinui-schemas/commit/9e98bca6334675ee5ab2ba679eddf9a01b20a902))

## [3.1.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v3.0.0...rust-v3.1.0) (2026-09-23)


### Features

* **schemas:** Runner.instances — per-instance wire rows ([a3711db](https://github.com/qontinui/qontinui-schemas/commit/a3711db3741adaaf89ea1db68c38c22368fce1b8))

## [3.0.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v2.0.0...rust-v3.0.0) (2026-09-19)


### ⚠ BREAKING CHANGES

* **ui-bridge:** delete the transitional bare-name tolerance; the wire is objects only

### Features

* **ui-bridge:** delete the transitional bare-name tolerance; the wire is objects only ([b8e860d](https://github.com/qontinui/qontinui-schemas/commit/b8e860d5c435e01b3b90ed37ce284c576adf816a))

## [2.0.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v1.9.0...rust-v2.0.0) (2026-09-13)


### ⚠ BREAKING CHANGES

* **ui-bridge:** the published schema for `UIBridgeElement.customActions` changes from `string[] | null` to `ElementActionInfo[] | null`. Backward compatibility is deliberately not preserved — no shim, no union type.

### Features

* **ui-bridge:** accept the legacy bare-name custom action, transitionally ([c6bce2a](https://github.com/qontinui/qontinui-schemas/commit/c6bce2af6a19fc7ce093b727690b8c17a5c48b24))
* **ui-bridge:** element custom actions become objects that can carry `effect` ([cbcbe2f](https://github.com/qontinui/qontinui-schemas/commit/cbcbe2fa3452942edb1ecc87ab37e15b3aeb87c7))

## [1.9.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v1.8.0...rust-v1.9.0) (2026-09-02)


### Features

* AgentTextUnitDefault — the embedded-default layer the corpus never had ([de80cca](https://github.com/qontinui/qontinui-schemas/commit/de80ccab1ebcf29ea6f71c572ba3c2b345a399f8))

## [1.8.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v1.7.0...rust-v1.8.0) (2026-08-31)


### Features

* add AgentTextUnit canonical types for the agent text corpus ([c61fc22](https://github.com/qontinui/qontinui-schemas/commit/c61fc2220f76fd0b09567c68099772a366fe0442))

## [1.7.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v1.6.0...rust-v1.7.0) (2026-08-22)


### Features

* declare paramSchema, path, actionInvocationPath and effect on the canonical types ([bcfb344](https://github.com/qontinui/qontinui-schemas/commit/bcfb34490e36350c07093d33f2031706568c0e47))

## [1.6.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v1.5.0...rust-v1.6.0) (2026-08-15)


### Features

* **paths:** give WorkspaceRoot a success-side resolution kind ([e8018d2](https://github.com/qontinui/qontinui-schemas/commit/e8018d2cd1ef986fdc891cefb552326d9f2be4e5))

## [1.5.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v1.4.0...rust-v1.5.0) (2026-08-06)


### Features

* **schemas:** add ElementState.disabled + ariaDisabled ([2c4fd12](https://github.com/qontinui/qontinui-schemas/commit/2c4fd129c4ec81a43146a117a829fe29f081c1da))

## [1.4.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v1.3.0...rust-v1.4.0) (2026-08-05)


### Features

* **spawn-authorization:** the one declaration of the spawn config surface ([a4faca1](https://github.com/qontinui/qontinui-schemas/commit/a4faca1e3fb4ca8290be26285886adcbdc794709))


### Bug Fixes

* **spawn-authorization:** close the validate() gaps PR [#125](https://github.com/qontinui/qontinui-schemas/issues/125) left open ([e53d062](https://github.com/qontinui/qontinui-schemas/commit/e53d0624f1e4f32608ca9098d2946c39fe3508ac))

## [1.3.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v1.2.0...rust-v1.3.0) (2026-08-05)


### Features

* **paths:** add qontinui_workspace_root, one shared workspace-root resolver ([5dedef7](https://github.com/qontinui/qontinui-schemas/commit/5dedef7ad1ad67f29679fce4f40b0d4a1e072f28))

## [1.2.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v1.1.0...rust-v1.2.0) (2026-08-04)


### Features

* add AgentCommand + AgentCommandVersion canonical types ([f8acb40](https://github.com/qontinui/qontinui-schemas/commit/f8acb40f4bf71b3b96ca6e12079d3f26a2e6b271))
* define the agent-command write boundary (name validation + checksum) ([b6c471e](https://github.com/qontinui/qontinui-schemas/commit/b6c471ea846509da839a8ece6b274d929305cb17))

## [1.1.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v1.0.0...rust-v1.1.0) (2026-07-29)


### Features

* add projects module — SavedProject registry and ProjectSnapshot view ([6ba7a07](https://github.com/qontinui/qontinui-schemas/commit/6ba7a077bc1c2121cfc7efe90a6798c0809ee3fb))

## [1.0.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v0.9.0...rust-v1.0.0) (2026-07-12)


### ⚠ BREAKING CHANGES

* extend UIBridgeElement with accessibility fields; replace IrState.required_elements with assertions

### Features

* add federation report wire types for memory federation dashboard ([9b2ec2d](https://github.com/qontinui/qontinui-schemas/commit/9b2ec2db8d56eef6209b1a3ce3215d6f5a5fcbc8))
* add git_ops wire types for GitOp federation ([6e3e175](https://github.com/qontinui/qontinui-schemas/commit/6e3e175eb52fb966b0034601250bec27cd5aa925))
* add HelperTask/HelperAnswer schema types for helper task queue ([0ed6889](https://github.com/qontinui/qontinui-schemas/commit/0ed68896d425bc4eae5c6a13cca64b14be5daf1c))
* add memory shared types for runner-mediated federation ([#58](https://github.com/qontinui/qontinui-schemas/issues/58)) ([cc7b5b3](https://github.com/qontinui/qontinui-schemas/commit/cc7b5b36cb553ec769f0a46bd6782159bd48a99a))
* add multi-tenant app registry types (spec-multi-app Stream A) ([bc9d56d](https://github.com/qontinui/qontinui-schemas/commit/bc9d56d05fd5d940fc3584bf5132d8a084caff99))
* **canonical_hash:** promote canonical_hash&lt;T&gt; to qontinui-types ([f4bb0cf](https://github.com/qontinui/qontinui-schemas/commit/f4bb0cf0c53006242e4eff8939e20a98db760f69))
* **codegen:** cross-file TypeScript generation via schema preprocessing ([db27f3f](https://github.com/qontinui/qontinui-schemas/commit/db27f3f08f562930f1ab1b8172c1714382b8b70a))
* **completeness:** website→mobile vertical-slice rubric walk + anti-drift gate ([#81](https://github.com/qontinui/qontinui-schemas/issues/81)) ([1b873bd](https://github.com/qontinui/qontinui-schemas/commit/1b873bd109f34693cf83f71cb4a1d51ca1e0387c))
* **dev-states:** DevState + DevSignature registries for dev-event action snapshots ([#77](https://github.com/qontinui/qontinui-schemas/issues/77)) ([f6f9f24](https://github.com/qontinui/qontinui-schemas/commit/f6f9f24c8183e8684ce4a3c47cc7242ff5321f66))
* **diagnostics:** generated ui_bridge_diagnostics Rust mirror ([#55](https://github.com/qontinui/qontinui-schemas/issues/55)) ([9606e93](https://github.com/qontinui/qontinui-schemas/commit/9606e930c3e232bd9bfafe5310431bd4012c291b))
* **events:** canonical UI Bridge HTTP envelopes (error + health) ([#68](https://github.com/qontinui/qontinui-schemas/issues/68)) ([235295c](https://github.com/qontinui/qontinui-schemas/commit/235295caf9780f09de71d1be294c491ebfe95609))
* **events:** concretize loose Tauri payloads to typed structs ([101a557](https://github.com/qontinui/qontinui-schemas/commit/101a557896ee3e31e3bb40df823f614cf9584bea))
* **events:** typed UI Bridge request/response envelopes ([2aca16e](https://github.com/qontinui/qontinui-schemas/commit/2aca16e190b9359dc4650dc23c4dc2ae19382742))
* extend UIBridgeElement with accessibility fields; replace IrState.required_elements with assertions ([861644a](https://github.com/qontinui/qontinui-schemas/commit/861644a843a3eac657d5a4478a8fa9b541b9c371))
* **fleet-fresh:** P1a fields — add auto-fresh config to App schema ([aa38216](https://github.com/qontinui/qontinui-schemas/commit/aa382168e2d27be9a50b64f7b3ac153339f6a97e))
* **fleet-fresh:** RegisterAppRequest::new() constructor + fix test literal ([32edc97](https://github.com/qontinui/qontinui-schemas/commit/32edc97030a42d0b411c963615aca594a0b04345))
* **fleet-fresh:** validate_update_strategy + InvalidUpdateStrategy variant ([9482f81](https://github.com/qontinui/qontinui-schemas/commit/9482f8174a769f2cc31e15c27ee0d9ffd39dc80c))
* **functional-spec:** freeze functional-spec-contract v0 (spec + rubric + profile) ([#79](https://github.com/qontinui/qontinui-schemas/issues/79)) ([6b86061](https://github.com/qontinui/qontinui-schemas/commit/6b860617e543a35a4ea06613c4251e0ceac48bd0))
* **ir:** add IrApiCheck type for Spec CI API-contract assertions ([#66](https://github.com/qontinui/qontinui-schemas/issues/66)) ([598a6ae](https://github.com/qontinui/qontinui-schemas/commit/598a6ae86ed864a8fe71766cd06d393a64e034e8))
* **ir:** add IrProvenance.status + ProposalStatus enum for flywheel ([ee1e75f](https://github.com/qontinui/qontinui-schemas/commit/ee1e75fd7dd42d287dbb03027b94208d37a6882b))
* **orchestration:** conductor LoopPhase variants (Approach-D Phase 3) ([#83](https://github.com/qontinui/qontinui-schemas/issues/83)) ([a68b1c3](https://github.com/qontinui/qontinui-schemas/commit/a68b1c369eee71093949ec93344b19acd0e2edf0))
* **process-state:** add ExternallyOwned variant + regenerate bindings ([#65](https://github.com/qontinui/qontinui-schemas/issues/65)) ([89058f6](https://github.com/qontinui/qontinui-schemas/commit/89058f673fb0adfda8716c0b4ed9198805a11f88))
* **regen:** shared endpoint_for derivation + connect-runner state assertions ([#82](https://github.com/qontinui/qontinui-schemas/issues/82)) ([f8c91d3](https://github.com/qontinui/qontinui-schemas/commit/f8c91d3f0889afbe43f60e6e0c2ccde7c1097ddc))
* **rust-vision-core:** cache + Pipeline::hash + multi_run (Phase 3.1) ([#40](https://github.com/qontinui/qontinui-schemas/issues/40)) ([ec4b32e](https://github.com/qontinui/qontinui-schemas/commit/ec4b32e65a0f9b0658e248a9796b8068448167d1))
* **rust:** UIBridgeSnapshot carries modalStack/toasts/undoRedo + route ([5d1b1ce](https://github.com/qontinui/qontinui-schemas/commit/5d1b1ce4e99fd797ab5720566c5d46b0f0326faa))
* **schemas:** add canonical Runner type ([ed315d3](https://github.com/qontinui/qontinui-schemas/commit/ed315d3ac071aa6c2901a14d679728999de9f71a))
* **schemas:** Add classification thresholds for spec evaluation ([e72c478](https://github.com/qontinui/qontinui-schemas/commit/e72c47894ab2e4ca9d4a8c4e7fb2fc7291e8a2b0))
* **schemas:** add FullRunnerStep typed union covering all 16 runner step variants (the count at the time; 17 with `vga_automate`, and 20 from the release adding `spec_check` / `wrapper_action` / `effect_check`) ([d2a083c](https://github.com/qontinui/qontinui-schemas/commit/d2a083cdfff6b6376eeeaeccc5ad543332048482))
* **schemas:** add HTN config fields to UnifiedWorkflow ([c5b35be](https://github.com/qontinui/qontinui-schemas/commit/c5b35be5978cecbb8bb91bd7a7327dbbe4b48af1))
* **schemas:** add scheduler reliability fields + RemoteAgent task type ([0079343](https://github.com/qontinui/qontinui-schemas/commit/00793432877c3b68cbf2728f7a469a58e348ed0d))
* **schemas:** auto_commit_subagents field on UnifiedWorkflow ([ea5d4a5](https://github.com/qontinui/qontinui-schemas/commit/ea5d4a5538c55923483dfffdefdcbd5b96c6663a))
* **schemas:** Classification thresholds for spec evaluation ([8973f27](https://github.com/qontinui/qontinui-schemas/commit/8973f27edf6a93a4897a1e650f7ff9533fe19e3d))
* **schemas:** derive Deserialize on AppListResponse for supervisor cron ([5b34033](https://github.com/qontinui/qontinui-schemas/commit/5b34033a402e7a05a4132ecf9c6f0b7b0db80313))
* **schemas:** forward-compat device-namespace aliases for unified-devices rollout ([#54](https://github.com/qontinui/qontinui-schemas/issues/54)) ([07726bf](https://github.com/qontinui/qontinui-schemas/commit/07726bf625a02b8542eec4c9bcf451944d84c5d6))
* **schemas:** Rust source-of-truth for task-run, execution, state-machine ([db33145](https://github.com/qontinui/qontinui-schemas/commit/db331459354633661992f8d26ffe04d915fbaaf1))
* **spec-api-events:** add SpecApiEvent enum for Plan 06 broadcasts ([#43](https://github.com/qontinui/qontinui-schemas/issues/43)) ([df1baeb](https://github.com/qontinui/qontinui-schemas/commit/df1baebe1289afec4c9ab7ffc6cf6f8ae7ba9332))
* **spec-check:** add snapshot_sha256 field to SpecCheckResult ([#60](https://github.com/qontinui/qontinui-schemas/issues/60)) ([95af1aa](https://github.com/qontinui/qontinui-schemas/commit/95af1aa8b3d0090fadb46f2f160dc81d8e738644))
* **spec-check:** add SpecCheckSummary.recommendation_reason ([#45](https://github.com/qontinui/qontinui-schemas/issues/45)) ([0b70bd4](https://github.com/qontinui/qontinui-schemas/commit/0b70bd47242e40ceefc96dd13f76aa4bb9420a6c))
* surface element bbox + visibility on UIBridgeElement ([5094dcd](https://github.com/qontinui/qontinui-schemas/commit/5094dcdc8281b5be377a2dd22444e75c449b9d45))
* **types:** add discovery, orchestration_config, verification modules ([717015a](https://github.com/qontinui/qontinui-schemas/commit/717015a36d2e7198fbe69e744befa3da2e3fb1c9))
* **types:** add findings, process_management, ticket_system modules; expand execution ([59d97c3](https://github.com/qontinui/qontinui-schemas/commit/59d97c3a450064b715c3339c1a83467825f8b992))
* **types:** add ir, spec_check, text_norm modules (Plan 01 foundation) ([c7790cc](https://github.com/qontinui/qontinui-schemas/commit/c7790cc58007b53796374b6bed288711027f592f))
* **types:** add mcp_config and terminal modules ([b28a541](https://github.com/qontinui/qontinui-schemas/commit/b28a541e7bc9b9952be3aec42f937559ca328731))
* **types:** add ui_bridge, ai_workflows modules; expand rag ([93e7562](https://github.com/qontinui/qontinui-schemas/commit/93e7562a45c4da957f5f10ae3998d244ec6b0fc6))
* **types:** extract AppEvent + FlowEvent to app_events module ([10faa25](https://github.com/qontinui/qontinui-schemas/commit/10faa25e52c788828244d9e8404cf9305fd73616))
* **types:** extract WorkerOutput family — schema_export now mirror-free ([dc49658](https://github.com/qontinui/qontinui-schemas/commit/dc49658bd27e9183256b8795939ed6723c161aa9))
* **types:** host the SDK_FEATURES inventory as a shared module ([d5dd04c](https://github.com/qontinui/qontinui-schemas/commit/d5dd04c38f56740bcac6d6ea1f5813cc503e56b5))
* **types:** port accessibility + config from Pydantic to Rust ([7ff7ade](https://github.com/qontinui/qontinui-schemas/commit/7ff7ade905eb1f09aa79a66c824f8002a2e64240))
* **types:** port geometry + tree_events from Pydantic to Rust ([ab1eab5](https://github.com/qontinui/qontinui-schemas/commit/ab1eab51df5527502bb94a985d5117db1d735fbf))
* **types:** port targets + rag to Rust, delete Pydantic TS pipeline ([b68131c](https://github.com/qontinui/qontinui-schemas/commit/b68131c3b4b81cd25d1088fcb74481a4128583de))
* **types:** rename RunnerKind serde tag from "kind" to "type" ([45d0ced](https://github.com/qontinui/qontinui-schemas/commit/45d0ced287d96ae1c9c92f774c4f38032ffefb7f))
* **types:** runner-supervisor modularity types (wire::placement, RunnerKind, webview2_data_dir, rust-runner-client) ([#6](https://github.com/qontinui/qontinui-schemas/issues/6)) ([5788fcf](https://github.com/qontinui/qontinui-schemas/commit/5788fcfd424508dd7b2c1ca05f257d12858a835a))
* **types:** universal camelCase wire normalization with backward-compat aliases ([854d4b7](https://github.com/qontinui/qontinui-schemas/commit/854d4b74064d58fa71044256a261f1951d11f038))
* **ui_bridge:** opaque effect_verification on ActionResponse (D3 Phase 3a) ([#70](https://github.com/qontinui/qontinui-schemas/issues/70)) ([11936fb](https://github.com/qontinui/qontinui-schemas/commit/11936fb9b310aa45f6513d14bc5c256f97e08e48))


### Bug Fixes

* **apps:** serialize AppError fields as camelCase ([#61](https://github.com/qontinui/qontinui-schemas/issues/61)) ([6c0cf31](https://github.com/qontinui/qontinui-schemas/commit/6c0cf311ef2ac1dc2c05081f0bc5a07fce18429a))
* **ci:** pin datamodel-codegen 0.57.0 + regen artifacts (post-PR-[#24](https://github.com/qontinui/qontinui-schemas/issues/24)) ([#25](https://github.com/qontinui/qontinui-schemas/issues/25)) ([b961022](https://github.com/qontinui/qontinui-schemas/commit/b961022c52d763e74ab1aedd0a2aff30e12b541c))
* **ci:** repair schema-drift sibling-checkout layout for standalone repo ([#24](https://github.com/qontinui/qontinui-schemas/issues/24)) ([98888a3](https://github.com/qontinui/qontinui-schemas/commit/98888a310cb3b0a733750da680bfc8e424f7b92b))
* **clippy:** unbreak rust-ci clippy on main ([569f371](https://github.com/qontinui/qontinui-schemas/commit/569f3717db1672dffdfd8ec1fdee84103a69c3c7))
* **codegen:** set Confidence enum title to SpecCheckConfidence ([#44](https://github.com/qontinui/qontinui-schemas/issues/44)) ([79238b2](https://github.com/qontinui/qontinui-schemas/commit/79238b2433e3771e9576c18be3aadcafd2e76065))
* **regen:** connect-runner assertion criteria to camelCase (textContains) ([1e35258](https://github.com/qontinui/qontinui-schemas/commit/1e3525801091c2c0526bb56f909d04a2a247821d))
* **schemas:** align TaskRunFinding/Session wire name with backend ([6246c7a](https://github.com/qontinui/qontinui-schemas/commit/6246c7a2711915ad5f48e837f3c68d10624c0595))
* **schemas:** make TransitionInfo.to_state required-nullable ([3c30b44](https://github.com/qontinui/qontinui-schemas/commit/3c30b4444dbc0e0c0bcc83cd048d013a8c0fc697))
* **types:** add deny_unknown_fields to eliminate TS index signatures ([380e4ab](https://github.com/qontinui/qontinui-schemas/commit/380e4aba2c5aca381d920929fba23e775d17ad96))
* **types:** add Manual variant to FindingActionType + rebuild stale dist ([33640c6](https://github.com/qontinui/qontinui-schemas/commit/33640c6acac4a37b31f045eff8021b685617fd99))

## [0.9.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v0.8.0...rust-v0.9.0) (2026-07-06)


### Features

* **fleet-fresh:** P1a fields — add auto-fresh config to App schema ([aa38216](https://github.com/qontinui/qontinui-schemas/commit/aa382168e2d27be9a50b64f7b3ac153339f6a97e))
* **fleet-fresh:** RegisterAppRequest::new() constructor + fix test literal ([32edc97](https://github.com/qontinui/qontinui-schemas/commit/32edc97030a42d0b411c963615aca594a0b04345))
* **fleet-fresh:** validate_update_strategy + InvalidUpdateStrategy variant ([9482f81](https://github.com/qontinui/qontinui-schemas/commit/9482f8174a769f2cc31e15c27ee0d9ffd39dc80c))

## [0.8.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v0.7.0...rust-v0.8.0) (2026-07-02)


### Features

* **schemas:** Add classification thresholds for spec evaluation ([e72c478](https://github.com/qontinui/qontinui-schemas/commit/e72c47894ab2e4ca9d4a8c4e7fb2fc7291e8a2b0))
* **schemas:** Classification thresholds for spec evaluation ([8973f27](https://github.com/qontinui/qontinui-schemas/commit/8973f27edf6a93a4897a1e650f7ff9533fe19e3d))


### Bug Fixes

* **clippy:** unbreak rust-ci clippy on main ([569f371](https://github.com/qontinui/qontinui-schemas/commit/569f3717db1672dffdfd8ec1fdee84103a69c3c7))

## [0.7.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v0.6.0...rust-v0.7.0) (2026-06-29)


### Features

* add HelperTask/HelperAnswer schema types for helper task queue ([0ed6889](https://github.com/qontinui/qontinui-schemas/commit/0ed68896d425bc4eae5c6a13cca64b14be5daf1c))

## [0.6.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v0.5.0...rust-v0.6.0) (2026-06-15)


### Features

* **completeness:** website→mobile vertical-slice rubric walk + anti-drift gate ([#81](https://github.com/qontinui/qontinui-schemas/issues/81)) ([1b873bd](https://github.com/qontinui/qontinui-schemas/commit/1b873bd109f34693cf83f71cb4a1d51ca1e0387c))
* **functional-spec:** freeze functional-spec-contract v0 (spec + rubric + profile) ([#79](https://github.com/qontinui/qontinui-schemas/issues/79)) ([6b86061](https://github.com/qontinui/qontinui-schemas/commit/6b860617e543a35a4ea06613c4251e0ceac48bd0))
* **orchestration:** conductor LoopPhase variants (Approach-D Phase 3) ([#83](https://github.com/qontinui/qontinui-schemas/issues/83)) ([a68b1c3](https://github.com/qontinui/qontinui-schemas/commit/a68b1c369eee71093949ec93344b19acd0e2edf0))
* **regen:** shared endpoint_for derivation + connect-runner state assertions ([#82](https://github.com/qontinui/qontinui-schemas/issues/82)) ([f8c91d3](https://github.com/qontinui/qontinui-schemas/commit/f8c91d3f0889afbe43f60e6e0c2ccde7c1097ddc))


### Bug Fixes

* **regen:** connect-runner assertion criteria to camelCase (textContains) ([1e35258](https://github.com/qontinui/qontinui-schemas/commit/1e3525801091c2c0526bb56f909d04a2a247821d))

## [0.5.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v0.4.0...rust-v0.5.0) (2026-06-07)


### Features

* **dev-states:** DevState + DevSignature registries for dev-event action snapshots ([#77](https://github.com/qontinui/qontinui-schemas/issues/77)) ([f6f9f24](https://github.com/qontinui/qontinui-schemas/commit/f6f9f24c8183e8684ce4a3c47cc7242ff5321f66))
* **events:** canonical UI Bridge HTTP envelopes (error + health) ([#68](https://github.com/qontinui/qontinui-schemas/issues/68)) ([235295c](https://github.com/qontinui/qontinui-schemas/commit/235295caf9780f09de71d1be294c491ebfe95609))
* **ir:** add IrApiCheck type for Spec CI API-contract assertions ([#66](https://github.com/qontinui/qontinui-schemas/issues/66)) ([598a6ae](https://github.com/qontinui/qontinui-schemas/commit/598a6ae86ed864a8fe71766cd06d393a64e034e8))
* **ui_bridge:** opaque effect_verification on ActionResponse (D3 Phase 3a) ([#70](https://github.com/qontinui/qontinui-schemas/issues/70)) ([11936fb](https://github.com/qontinui/qontinui-schemas/commit/11936fb9b310aa45f6513d14bc5c256f97e08e48))

## [0.4.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v0.3.0...rust-v0.4.0) (2026-05-25)


### Features

* add federation report wire types for memory federation dashboard ([9b2ec2d](https://github.com/qontinui/qontinui-schemas/commit/9b2ec2db8d56eef6209b1a3ce3215d6f5a5fcbc8))
* add git_ops wire types for GitOp federation ([6e3e175](https://github.com/qontinui/qontinui-schemas/commit/6e3e175eb52fb966b0034601250bec27cd5aa925))
* **process-state:** add ExternallyOwned variant + regenerate bindings ([#65](https://github.com/qontinui/qontinui-schemas/issues/65)) ([89058f6](https://github.com/qontinui/qontinui-schemas/commit/89058f673fb0adfda8716c0b4ed9198805a11f88))
* **spec-check:** add snapshot_sha256 field to SpecCheckResult ([#60](https://github.com/qontinui/qontinui-schemas/issues/60)) ([95af1aa](https://github.com/qontinui/qontinui-schemas/commit/95af1aa8b3d0090fadb46f2f160dc81d8e738644))


### Bug Fixes

* **apps:** serialize AppError fields as camelCase ([#61](https://github.com/qontinui/qontinui-schemas/issues/61)) ([6c0cf31](https://github.com/qontinui/qontinui-schemas/commit/6c0cf311ef2ac1dc2c05081f0bc5a07fce18429a))

## [0.3.0](https://github.com/qontinui/qontinui-schemas/compare/rust-v0.2.0...rust-v0.3.0) (2026-05-23)


### Features

* add memory shared types for runner-mediated federation ([#58](https://github.com/qontinui/qontinui-schemas/issues/58)) ([cc7b5b3](https://github.com/qontinui/qontinui-schemas/commit/cc7b5b36cb553ec769f0a46bd6782159bd48a99a))
* add multi-tenant app registry types (spec-multi-app Stream A) ([bc9d56d](https://github.com/qontinui/qontinui-schemas/commit/bc9d56d05fd5d940fc3584bf5132d8a084caff99))
* **schemas:** derive Deserialize on AppListResponse for supervisor cron ([5b34033](https://github.com/qontinui/qontinui-schemas/commit/5b34033a402e7a05a4132ecf9c6f0b7b0db80313))
