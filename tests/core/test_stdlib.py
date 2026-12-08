"""plugin/core imports the standard library and its own modules, nothing else."""

import ast
import sys
from pathlib import Path

CORE = Path(__file__).resolve().parents[2] / "plugin" / "core"


def foreign(source: str, local: set[str]) -> set[str]:
    names: set[str] = set()
    for node in ast.walk(ast.parse(source)):
        if isinstance(node, ast.Import):
            names |= {alias.name.split(".")[0] for alias in node.names}
        elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
            names.add(node.module.split(".")[0])
    return names - sys.stdlib_module_names - local


def test_core_imports_only_the_standard_library() -> None:
    files = sorted(CORE.rglob("*.py"))
    local = {path.stem for path in files}
    assert "__main__" in local
    found = {path.name: foreign(path.read_text(encoding="utf-8"), local) for path in files}
    assert {name: names for name, names in found.items() if names} == {}


def test_a_third_party_import_is_named() -> None:
    source = "import json\nimport requests\n\ndef lazy():\n    from yaml.nodes import Node\n"
    assert foreign(source, set()) == {"requests", "yaml"}


def test_a_sibling_module_is_not_third_party() -> None:
    assert foreign("import effects\n", {"effects"}) == set()
    assert foreign("import effects\n", set()) == {"effects"}
