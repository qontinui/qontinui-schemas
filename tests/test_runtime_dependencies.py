"""A runtime dependency added here must reach the migrator image's lock first.

qontinui-stack builds the image that applies production's database migrations.
It installs this package from a path and everything else from
``migrator/poetry.lock``, which records the dependencies this package had when
the lock was made. Poetry does not notice that one was added since:
``poetry check --lock`` passes, ``poetry install`` leaves the package out, and
the production web deploy's image build fails.

Plan: 2027-01-01-the-migrator-image-resolves-its-packages-unlocked-at-every-build
"""

import tomllib
from pathlib import Path

PYPROJECT = Path(__file__).resolve().parents[1] / "pyproject.toml"

LOCKED_BY_THE_MIGRATOR = {"python": "^3.12", "pydantic": "^2.0.0"}
RELOCK_FIRST = (
    "The runtime dependencies changed. First relock qontinui-stack's "
    "migrator/poetry.lock against this change (the comment in "
    "migrator/pyproject.toml has the command) and land that. Then update "
    "LOCKED_BY_THE_MIGRATOR here."
)


def test_runtime_dependencies_are_the_ones_the_migrator_lock_has() -> None:
    config = tomllib.loads(PYPROJECT.read_text(encoding="utf-8"))
    declared = config["tool"]["poetry"]["dependencies"]
    assert declared == LOCKED_BY_THE_MIGRATOR, RELOCK_FIRST
    # PEP 621 dependencies would bypass the table above.
    assert "dependencies" not in config.get("project", {}), RELOCK_FIRST
