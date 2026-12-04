"""License posture of the generated contract bindings.

The generated bindings -- ``src/qontinui_schemas/generated/`` (Python) and
``ts/src/generated/`` (TypeScript) -- are MIT-licensed, while the rest of this
repository is AGPL-3.0-or-later (coord decision_record
``schemas-generated-bindings-are-mit-licensed``). That split holds only while
the MIT files depend on nothing AGPL, so this test fails when:

* either directory's ``LICENSE`` stops being the MIT licence;
* a generated Python module imports anything other than the standard library,
  ``pydantic``, or another module inside ``generated/`` (relative imports);
* a generated TypeScript file imports anything other than a sibling file in
  ``ts/src/generated/``.

It cannot see the licence of ``pydantic`` itself (MIT) or of what a consumer
installs beside the bindings; those stay a question for review.
"""

import ast
import re
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parent.parent
PY_DIR = REPO / "src" / "qontinui_schemas" / "generated"
TS_DIR = REPO / "ts" / "src" / "generated"

ALLOWED_THIRD_PARTY = {"pydantic"}

# Module specifiers in a .ts/.d.ts file, matched per statement so a string literal
# type such as `"from" | "to"` is not read as an import. Covers `import ... from`,
# `export ... from`, side-effect `import "x"`, `import x = require("x")`, dynamic
# `import("x")` and `/// <reference types|path="x" />`.
TS_SPECS = (
    re.compile(
        r"""^\s*(?:import|export)\b[^;]*?(?<=[\s}*])from\s*(['"])([^'"]+)\1""",
        re.M | re.S,
    ),
    re.compile(r"""^\s*import\s*(['"])([^'"]+)\1""", re.M),
    re.compile(r"""\brequire\s*\(\s*(['"])([^'"]+)\1"""),
    re.compile(r"""\bimport\s*\(\s*(['"])([^'"]+)\1"""),
    re.compile(
        r"""^\s*///\s*<reference\s+(?:types|path)\s*=\s*(['"])([^'"]+)\1""", re.M
    ),
)


@pytest.mark.parametrize("directory", [PY_DIR, TS_DIR], ids=["python", "typescript"])
def test_generated_directory_carries_the_mit_licence(directory: Path) -> None:
    licence = directory / "LICENSE"
    assert licence.is_file(), f"{licence} is missing: the generated bindings are MIT"
    text = licence.read_text(encoding="utf-8")
    assert text.startswith("MIT License"), f"{licence} is not the MIT licence"
    assert "Permission is hereby granted, free of charge" in text


def test_generated_python_imports_nothing_agpl() -> None:
    modules = sorted(PY_DIR.rglob("*.py"))
    assert modules, f"no generated Python modules under {PY_DIR}"
    # importlib is excluded: generated models have no use for it, and a bare
    # `import_module(...)` would otherwise load AGPL modules unseen.
    stdlib = (set(sys.stdlib_module_names) | {"__future__"}) - {"importlib"}
    offenders: list[str] = []
    for path in modules:
        tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                roots = [alias.name.split(".")[0] for alias in node.names]
            elif isinstance(node, ast.ImportFrom):
                if node.level > 0:
                    # Relative: must stay inside generated/. per_type/x.py sits one
                    # level below generated/, so it may climb at most one level.
                    depth = len(path.relative_to(PY_DIR).parts) - 1
                    if node.level - 1 > depth:
                        rel = path.relative_to(REPO)
                        offenders.append(f"{rel}: relative import leaves generated/")
                    continue
                roots = [(node.module or "").split(".")[0]]
            elif isinstance(node, ast.Call) and (
                (isinstance(node.func, ast.Name) and node.func.id == "__import__")
                or (
                    isinstance(node.func, ast.Attribute)
                    and node.func.attr == "import_module"
                )
            ):
                offenders.append(f"{path.relative_to(REPO)}: dynamic import")
                continue
            else:
                continue
            for root in roots:
                if root not in stdlib and root not in ALLOWED_THIRD_PARTY:
                    offenders.append(f"{path.relative_to(REPO)}: imports {root}")
    assert not offenders, "MIT bindings must not import AGPL code:\n" + "\n".join(
        offenders
    )


def test_generated_typescript_imports_only_siblings() -> None:
    files = sorted(TS_DIR.rglob("*.ts"))
    assert files, f"no generated TypeScript files under {TS_DIR}"
    offenders: list[str] = []
    for path in files:
        source = path.read_text(encoding="utf-8")
        for pattern in TS_SPECS:
            for _, spec in pattern.findall(source):
                target = (path.parent / spec).resolve()
                if not spec.startswith(".") or not target.is_relative_to(
                    TS_DIR.resolve()
                ):
                    offenders.append(f"{path.relative_to(REPO)}: imports {spec}")
    assert not offenders, "MIT bindings must not import AGPL code:\n" + "\n".join(
        offenders
    )
