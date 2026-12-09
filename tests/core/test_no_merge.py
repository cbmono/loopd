"""The core never runs or builds a merge: no merge string, argv or caller in plugin/core."""

import ast
import re
import subprocess
from pathlib import Path
from typing import cast

import pytest
from effects import RealEffects, Tool

CORE = Path(__file__).resolve().parents[2] / "plugin" / "core"
MERGE = re.compile(r"pr\s+merge|/merge|mergepullrequest|auto-?merge|merge-(line|permit)", re.I)


def text(node: ast.expr) -> str | None:
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return node.value
    if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Add):
        left, right = text(node.left), text(node.right)
        return None if left is None or right is None else left + right
    if isinstance(node, ast.JoinedStr):
        return "".join(text(part) or "" for part in node.values)
    return None


def findings(source: str) -> list[str]:
    found: list[str] = []
    for node in ast.walk(ast.parse(source)):
        if isinstance(node, ast.List | ast.Tuple):
            words = [word for word in map(text, node.elts) if word is not None]
            if MERGE.search(" ".join(words)):
                found.append(" ".join(words))
        elif isinstance(node, ast.expr) and (word := text(node)) and MERGE.search(word):
            found.append(word)
        if isinstance(node, ast.Call):
            func = node.func
            name = func.id if isinstance(func, ast.Name) else getattr(func, "attr", "")
            if "merge" in name.lower():
                found.append(f"{name}()")
    return found


def test_the_core_carries_no_merge() -> None:
    files = sorted(CORE.rglob("*.py"))
    assert files
    found = {path.name: findings(path.read_text(encoding="utf-8")) for path in files}
    assert {name: hits for name, hits in found.items() if hits} == {}


@pytest.mark.parametrize(
    "source",
    [
        'run("gh", ["pr", "merge", "--squash", n])',
        'args = ("gh", "pr", "merge")',
        'gh = ["api", f"repos/{repo}/pulls/{n}/merge", "-X", "PUT"]',
        'query = "mutation { mergePullRequest(input: $i) { clientMutationId } }"',
        'query = "mutation { enablePullRequestAutoMerge(input: $i) { clientMutationId } }"',
        'cmd = "gh " + "pr merge"',
        'cmd = f"gh pr merge {n} --auto"',
        'line = ["bash", "plugin/scripts/merge-line.sh", url]',
        'permit = "merge-permit.sh"',
        "forge.merge(pr)",
        "merge_pull_request(pr)",
    ],
)
def test_each_merge_shape_is_found(source: str) -> None:
    assert findings(source) != []


@pytest.mark.parametrize(
    "source",
    [
        'run("git", ["merge-base", "HEAD", "origin/main"])',
        'run("gh", ["pr", "view", n])',
        'state = "MERGED"',
        "rows = {**a, **b}",
    ],
)
def test_a_neighbour_is_not_a_merge(source: str) -> None:
    assert findings(source) == []


def test_real_effects_refuses_a_tool_outside_its_port(monkeypatch: pytest.MonkeyPatch) -> None:
    started: list[object] = []
    monkeypatch.setattr("subprocess.run", lambda *a, **k: started.append(a))
    with pytest.raises(ValueError, match="not curl"):
        RealEffects().run(cast(Tool, "curl"), ["--version"])
    with pytest.raises(ValueError, match="not gh"):
        RealEffects().run("gh", ["pr", "merge", "1", "--squash"])
    assert started == []


def test_real_effects_runs_gh_api_graphql(monkeypatch: pytest.MonkeyPatch) -> None:
    started: list[object] = []

    def run(*a: object, **k: object) -> subprocess.CompletedProcess[str]:
        started.append(a)
        return subprocess.CompletedProcess([], 0, "", "")

    monkeypatch.setattr("subprocess.run", run)
    RealEffects().run("gh", ["api", "graphql", "-f", "query={viewer{login}}"])
    assert len(started) == 1
