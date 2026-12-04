# qontinui-schemas

Shared type contracts for the [Qontinui](https://github.com/qontinui/qontinui) software factory.

Qontinui is a **software factory**: AI agents develop software autonomously and in parallel against a **digital twin of the software-development process** (served by coord), built on a mathematical model of that process (observation space, transitions, effects, verification credibility; formalised in [qontinui-research](https://github.com/qontinui/qontinui-research)) and governed by served policy, gates and evidence. The project *started* as model-based GUI automation ([Spinak 2025, "Model-Based GUI Automation"](https://link.springer.com/article/10.1007/s10270-025-01319-9), SoSyM); that is its origin, not its focus.

## Overview

This repo holds the types that the factory's services exchange, in three language bindings:

- **Rust** (`rust/`, crate `qontinui-types`) - the source of truth for the wire types (findings, work/run records, agent commands, scheduler, memory, execution, and more), plus `rust-runner-client`, `code-graph` and `ci-exec`
- **TypeScript** (`ts/`, `@qontinui/shared-types`) - generated bindings consumed by qontinui-web and qontinui-runner
- **Python** (`src/qontinui_schemas/`, package `qontinui-schemas`) - Pydantic models, partly generated, consumed by qontinui-web's backend and other Python services

Consumers include:
- **qontinui-web** - operator console, plan library and memory API (frontend and backend)
- **qontinui-runner** - the machine-local runner that hosts agent sessions
- **qontinui-coord** - the digital twin and merge authority
- **qontinui** - the core GUI-automation library (the workflow/action config models below originate there)

## CI schema drift check

The generated TypeScript (`ts/src/generated/`) and Python (`src/qontinui_schemas/generated/`) bindings are produced from this repo's Rust schema crate by qontinui-runner's `src-tauri/scripts/generate_types.sh`. The codegen contract is two-sided: a binding exists only when the type is **defined here** and **registered for export** in the runner (`src-tauri/src/schema_export.rs`). `.github/workflows/schema-drift.yml` (`check-drift`, a required context) re-runs that generator in CI and fails if it produces any diff under those two directories.

It runs on **every pull request**. The `pull_request` trigger deliberately carries no path filter: branch protection matches check-runs created by the `pull_request` event, so a filtered trigger that does not fire would leave the required check permanently "missing" and unsatisfiable short of an admin bypass. The `paths:` list filters the **push-to-`main`** trigger only, and it is `rust/src/**`, the workflow file, and both generated directories — the generated directories because a bindings-only PR touches nothing else, and that push run is the only post-merge measurement this gate gets.

Drift introduced from the *other* side of the contract — the runner's `schema_export.rs`, `tauri_event_payloads.rs`, `relay_envelopes.rs`, or `generate_types.sh` itself — is caught by the mirror workflow, qontinui-runner's `qontinui-types-drift.yml`. The two are one cross-repo gate; a `paths:` filter in this repo cannot watch files in that one.

**If `check-drift` reds**, the cheap path is the `regenerated-bindings` artifact the run uploads — it is uploaded on failed runs too, precisely so a red hands you the exact bytes CI expected instead of a diff to reverse-engineer. Download it and commit those bytes. Reproducing the regeneration locally needs a sibling qontinui-runner checkout, its Rust toolchain, and the pinned `datamodel-code-generator`.

**But if the bindings belong to a type that does not exist on qontinui-runner `main` yet, regenerating cannot help you** — that is the common shape for a "regenerate bindings for `<type>`" PR, and the fix is to declare the cross-repo pair with a `coord:` dep-edge label rather than to push anything here. That case, both merge orders, and what a red `main` costs (coord holds *every* PR in this repo until it clears, and only a re-run of the failed **push** run clears it — a `workflow_dispatch` refreshes the badge and leaves coord red) are documented in [CONTRIBUTING.md → CI & Merge Readiness](CONTRIBUTING.md#ci--merge-readiness).

This repo is standalone. The workflow does not assume a `qontinui-root` mono-repo checkout: it checks qontinui-runner out itself, SHA-pinned, through the shared `checkout-sibling` action, and recreates the side-by-side layout (`qontinui-schemas/` + `qontinui-runner/` under `$GITHUB_WORKSPACE`) that `generate_types.sh` and the runner crate's path-deps expect.

## Why This Package Exists

The schema definitions need to be shared across multiple services and languages, but the main `qontinui` package has heavy dependencies (PyTorch, Transformers, OpenCV, etc.). This lightweight package extracts just the schemas with minimal dependencies, allowing web services and APIs to use the same definitions without pulling in ML libraries.

## Installation

### From PyPI (when published)
```bash
pip install qontinui-schemas
```

### From Source (Development)
```bash
git clone https://github.com/qontinui/qontinui-schemas.git
cd qontinui-schemas
pip install -e .
```

### With Poetry
```bash
poetry add qontinui-schemas
```

## Usage

Python models are imported from their subpackages, for example:

```python
from qontinui_schemas.config.models.action import Action
from qontinui_schemas.config.property_groups import CoreProperties, VisionProperties
from qontinui_schemas.task_run import TaskRunCreate, TaskRunResponse
from qontinui_schemas.findings import FindingCreate, FindingDetail
```

## Package Structure

```
qontinui-schemas/
├── rust/                    # qontinui-types: source of truth for wire types
├── ts/                      # @qontinui/shared-types (generated TypeScript)
├── src/qontinui_schemas/    # Python package
│   ├── generated/           # generated from the Rust crate (see drift check)
│   ├── config/              # workflow/action config models and property groups (GUI-automation origin)
│   ├── findings/  task_run/ events/  execution/  discovery/  extraction/ ...
│   └── rag/                 # RAG-related schemas
├── rust-runner-client/      # Rust client for the runner's API
├── rust-vision-core/        # vision-audit analyzer (MIT)
├── glossary/                # the one product glossary
├── pyproject.toml
└── README.md
```

## Dependencies

- **Python**: ^3.12
- **pydantic**: ^2.0.0

That's it! No heavy ML dependencies.

## Development

### Install Development Dependencies

```bash
poetry install
```

### Run Code Quality Checks

```bash
# Format code
poetry run ruff format src/

# Lint (includes import sorting via the `I` rule)
poetry run ruff check src/

# Type check
poetry run mypy src/
```

## Schema Categories

The Python package is organised by domain; browse `src/qontinui_schemas/` for the full set. Notable groups:

- **Findings and task runs** (`findings/`, `task_run/`) - records of what agent sessions found and ran
- **Events, execution, discovery, extraction** (`events/`, `execution/`, `discovery/`, `extraction/`) - runtime and observation payloads
- **RAG models** (`rag/`) - search results, document chunks, vector metadata

### Configuration Models (`config/models/`, GUI-automation origin)

Workflow and action configuration shared with [qontinui](https://github.com/qontinui/qontinui): actions (mouse, keyboard, find, shell, code), workflows, control flow, data operations, state machines, search options.

### Property Groups (`config/property_groups/`)

Reusable property groups: core, vision, timing, input, output, display, logging and debug properties.

## Contributing

This is an open-source project maintained by Joshua Spinak. Breaking changes are acceptable during active development.

## License

Licensed under the GNU Affero General Public License v3.0 or later (AGPL-3.0-or-later). See [LICENSE](LICENSE) for full terms.

**One exception: the `vision-audit` analyzer is MIT.** The [`rust-vision-core/`](rust-vision-core/) crate (`qontinui-vision-core`) and the `vision-audit` binary built from it are licensed under the MIT License — see [`rust-vision-core/LICENSE`](rust-vision-core/LICENSE). The analyzer runs inside other people's development pipelines (CI style gates, acceptance harnesses), so it carries the same permissive licence as the UI Bridge. It depends on no other crate in this repository. Everything else here stays AGPL-3.0-or-later.

**Second exception: the generated contract bindings are MIT.** `src/qontinui_schemas/generated/` and `ts/src/generated/` carry the MIT License (a `LICENSE` file in each directory), because tools outside the AGPL apps (qontinui-studio, MIT) import the contracts they are bound by. They import only the standard library, `pydantic` and each other, which `tests/test_generated_license_posture.py` enforces. The packages that ship them (`qontinui-schemas`, `@qontinui/shared-types`) are therefore `AGPL-3.0-or-later AND MIT`; versions published earlier stay AGPL-3.0-or-later. Importing them through the packages still loads the AGPL top-level modules (Python `qontinui_schemas/__init__.py`; the npm entry points), so a permissive consumer that must avoid AGPL code takes the self-contained generated files on their own.

## Related Projects

- [qontinui-coord](https://github.com/qontinui/qontinui-coord) - the digital twin of the development process and merge authority
- [qontinui-web](https://github.com/qontinui/qontinui-web) - operator console, plan library, memory API
- [qontinui-runner](https://github.com/qontinui/qontinui-runner) - machine-local runner hosting agent sessions
- [qontinui-research](https://github.com/qontinui/qontinui-research) - the mathematical model behind the factory
- [qontinui](https://github.com/qontinui/qontinui) - core GUI-automation library
