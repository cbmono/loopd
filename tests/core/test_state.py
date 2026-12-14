"""core.state: the parser's shapes and values, the lifecycle table, and state.json."""

import ast
import json
import shutil
import subprocess
from pathlib import Path

import state
from effects import RealEffects

REPO = Path(__file__).resolve().parents[2]
CORE = REPO / "plugin" / "core"
SCHEMA = REPO / "plugin" / "seed" / "SCHEMA.md"
BUNDLE = REPO / "tests" / "fixtures" / "bundle"


def schema_rows() -> dict[str, str]:
    text = SCHEMA.read_text(encoding="utf-8").split("\n# Task lifecycle\n", 1)[1]
    rows: dict[str, str] = {}
    for line in text.split("\n\n**", 1)[0].splitlines():
        cells = [c.strip() for c in line.strip("|").split("|")]
        if line.startswith("| `") and len(cells) == 3:
            rows[cells[0].strip("`")] = cells[2]
    return rows


def test_the_status_table_is_schema_md_rows() -> None:
    assert schema_rows() == dict(state.STATUSES)


def test_a_changed_schema_row_is_a_difference() -> None:
    rows = schema_rows()
    rows["blocked"] = "Nobody"
    assert rows != dict(state.STATUSES)


def test_every_transition_joins_two_statuses_and_none_enters_ready() -> None:
    assert all(a in state.STATUSES and b in state.STATUSES for a, b in state.TRANSITIONS)
    assert [t for t in state.TRANSITIONS if t[1] == "ready"] == []
    assert not any(a in state.TERMINAL for a, _ in state.TRANSITIONS)


def test_the_owner_closes_a_never_dispatched_research_task_from_ready_or_in_progress() -> None:
    assert {("ready", "done"), ("in-progress", "done"), ("in-review", "done")} <= state.TRANSITIONS


def ready_literals(path: Path) -> list[int]:
    tree = ast.parse(path.read_text(encoding="utf-8"))
    allowed: set[int] = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.AnnAssign | ast.Assign) and path.name == "state.py":
            targets = node.targets if isinstance(node, ast.Assign) else [node.target]
            names = {t.id for t in targets if isinstance(t, ast.Name)}
            if names & {"STATUSES", "ACTIVE"} and node.value is not None:
                parts = node.value.keys if isinstance(node.value, ast.Dict) else [node.value]
                allowed |= {id(n) for part in parts if part for n in ast.walk(part)}
    for node in ast.walk(tree):
        if isinstance(node, ast.Tuple) and len(node.elts) == 2:
            allowed.add(id(node.elts[0]))
    return [
        node.lineno
        for node in ast.walk(tree)
        if isinstance(node, ast.Constant)
        and isinstance(node.value, str)
        and ((node.value == "ready" and id(node) not in allowed) or "status: ready" in node.value)
    ]


def test_no_core_file_spells_a_transition_into_ready() -> None:
    found = {p.name: ready_literals(p) for p in sorted(CORE.rglob("*.py"))}
    assert {name: lines for name, lines in found.items() if lines} == {}


def test_the_static_check_names_a_write_of_ready(tmp_path: Path) -> None:
    bad = tmp_path / "planner.py"
    bad.write_text(
        'def promote() -> tuple[str, str]:\n    return ("draft", "ready")\n'
        'def write(set: object) -> None:\n    set(status="ready")\n    set("status: ready")\n'
        'FROM = ("ready", "in-progress")\n'
    )
    assert sorted(ready_literals(bad)) == [2, 4, 5]


def test_shapes() -> None:
    assert state.parse("").shape == "empty"
    assert state.parse("type: Task\n---\n").shape == "unopened"
    assert state.parse("---\ntype: Task\n").shape == "unclosed"
    doc = state.parse("---\ntype: Task\n---\nbody\nstatus: x\n")
    assert (doc.shape, doc.head, doc.body) == ("ok", ("type: Task",), ("body", "status: x"))
    assert list(doc.fields) == ["type"]
    assert state.parse("---\na: b\n---").newline is False


def test_the_first_key_wins_and_its_value_is_raw() -> None:
    doc = state.parse("---\nstatus: draft   # c\nstatus: done\ntitle:\n---\n")
    assert doc.fields["status"].raw == "draft   # c"
    assert doc.fields["title"].raw == ""


def test_lists_flow_block_and_quoting() -> None:
    doc = state.parse(
        "---\n"
        "a: [ \"x, `y` --- z\", 'it''s', plain ]\n"
        'b:\n  - "q \\"d\\" --- e" # c\n  - bare # c\n\n  - after-blank\n'
        "c: [ one,\n  two ]\n"
        "d: [ ]\n"
        "e: scalar\n"
        "---\n"
    )
    items = {k: f.items for k, f in doc.fields.items()}
    assert items == {
        "a": ("x, `y` --- z", "it's", "plain"),
        "b": ('q "d" --- e', "bare", "after-blank"),
        "c": ("one", "two"),
        "d": (),
        "e": (),
    }


def test_dump_names_every_part() -> None:
    out = state.dump("x", state.parse("---\npr:\n  - u\n---\nbody"))
    assert out.splitlines() == [
        "@ x",
        "s ok",
        "e no",
        "h pr:",
        "h   - u",
        "b body",
        "f pr\t",
        "c pr\t  - u",
        "i pr\tu",
    ]


def test_dump_all_parses_identical_documents_once(tmp_path: Path) -> None:
    for name in ("a", "b"):
        (tmp_path / name).write_text("---\nk: v\n---\n")
    code, out = state.dump_all(RealEffects(), [f"file:{tmp_path / 'a'}", f"text:{tmp_path / 'b'}"])
    assert code == 0
    assert out.count("f k\tv") == 2
    assert state.dump_all(RealEffects(), [f"file:{tmp_path / 'none'}"]) == (2, "")


def git(cwd: Path, *args: str) -> None:
    subprocess.run(["git", "-C", str(cwd), *args], check=True, capture_output=True)


def test_export_writes_state_json_from_the_fixture_bundle(tmp_path: Path) -> None:
    root = tmp_path / "bundle"
    shutil.copytree(BUNDLE, root)
    git(root, "init", "-q")
    git(root, "add", "-A")
    git(root, "-c", "user.email=t@example.com", "-c", "user.name=t", "commit", "-qm", "x")
    assert state.export(RealEffects(), root) == (0, f"{root / state.STATE}\n")
    out = json.loads((root / state.STATE).read_text())
    tasks = {t["path"]: t for t in out["tasks"]}
    assert sorted(tasks) == sorted(
        str(p.relative_to(BUNDLE)) for p in BUNDLE.glob("projects/*/tasks/*.md")
    )
    quoting = tasks["projects/demo/tasks/task-001-quoting.md"]
    assert (quoting["status"], out["key"]["dirty"]) == ("in-progress   # a trailing comment", [])
    assert quoting["lists"]["acceptance_criteria"][0].endswith("a ` --- ` divider")
    assert (root / ".loopd/.core/.gitignore").read_text() == "*\n"
    stamp = (root / state.STATE).stat().st_mtime_ns
    state.export(RealEffects(), root)
    assert (root / state.STATE).stat().st_mtime_ns == stamp
    (root / "projects/demo/tasks/task-003-ready.md").write_text("---\nstatus: blocked\n---\n")
    state.export(RealEffects(), root)
    out = json.loads((root / state.STATE).read_text())
    assert [d[0] for d in out["key"]["dirty"]] == ["projects/demo/tasks/task-003-ready.md"]
    assert {t["path"]: t["status"] for t in out["tasks"]}[
        "projects/demo/tasks/task-003-ready.md"
    ] == "blocked"


def test_export_outside_a_work_tree_writes_nothing(tmp_path: Path) -> None:
    assert state.export(RealEffects(), tmp_path) == (2, "")
    assert not (tmp_path / ".loopd").exists()
