"""core.owners: the criteria table read as pr-body-clearance.sh --tally reads it, and each ✗
criterion's owner resolved against the tasks beside the closing one."""

import json
import re
import subprocess
from collections.abc import Callable, Mapping, Sequence
from pathlib import Path

import owners
import pytest
from effects import Completed, Tool

REPO = Path(__file__).resolve().parents[2]
FIXTURES = REPO / "tests" / "fixtures" / "pr-body"
CLEARANCE = REPO / "plugin" / "scripts" / "pr-body-clearance.sh"
INCIDENT = (FIXTURES / "loopd-slices-incident.md").read_text(encoding="utf-8")
URL = "https://github.com/example-user-007/app/pull/"

ROWS = "| # | Criterion | | Verified by |\n|---|---|---|---|\n"
EDGES = {
    "mismatch": "## C (1 ✓ / 1 ✗ — later)\n\n" + ROWS + "| 1 | a | ✓ | `x.sh` 1/0 |\n",
    "unexplained": "## C (0 ✓ / 1 ✗)\n\n" + ROWS + "| 1 | a | ✗ | not yet run |\n",
    "noheading": ROWS + "| 1 | a | ✓ | `x.sh` 1/0 |\n",
    "nottallied": "## Criteria\n\n" + ROWS + "| 1 | a | ✓ | `x.sh` 1/0 |\n",
    "fenced": "## C (1 ✓ / 0 ✗)\n\n```\n" + ROWS + "| 1 | a | ✓ | x |\n```\n",
    "unmarked": "## C\n\n" + ROWS + "| 1 | a | b | c |\n",
    "crlf": "## C (1 ✓ / 1 ✗ — slice 2)\r\n\r\n"
    + ROWS.replace("\n", "\r\n")
    + "| 1 | a | ✓ | `x.sh` 1/0 |\r\n| 2 | the b row | ✗ | later |\r\n",
    "long-reason": "## C (0 ✓ / 1 ✗ — " + "slice 2 " * 12 + ")\n\n" + ROWS + "| 1 | a | ✗ | x |\n",
}


def bodies() -> list[tuple[str, str]]:
    files = [(p.name, p.read_text(encoding="utf-8")) for p in sorted(FIXTURES.glob("*.md"))]
    return files + sorted(EDGES.items())


@pytest.mark.parametrize(("name", "body"), bodies())
def test_the_tally_line_agrees_with_pr_body_clearance(name: str, body: str, tmp_path: Path) -> None:
    path = tmp_path / name
    path.write_bytes(body.encode("utf-8"))
    bash = subprocess.run(
        ["bash", str(CLEARANCE), "--body-file", str(path), "--tally"],
        capture_output=True,
        check=False,
    )
    assert owners.tally_line(body) == (bash.returncode, bash.stdout.decode("utf-8"))


def test_the_incident_body_reads_nine_crossed_rows_and_the_heading_reason() -> None:
    table = owners.scan(INCIDENT)
    assert [r.mark for r in table.rows].count("crs") == 9
    assert table.tally == ("ok", "3", "9", "slices 2-5 own the rest")


@pytest.mark.parametrize(
    ("text", "want"),
    [
        ("slices 2-5 own the rest", ["slice 2", "slice 3", "slice 4", "slice 5"]),
        ("slices 2\u20133", ["slice 2", "slice 3"]),
        ("slice 4", ["slice 4"]),
        ("needs task-12 and task-012", ["task-012"]),
        ("#770 and #771", ["#770", "#771"]),
        ("PR 2, PR #3", ["#2", "#3"]),
        ("a later slice", []),
        ("&#123; and colour#1", []),
        ("slices 1-20", [f"slice {n}" for n in range(1, 21)]),
    ],
)
def test_the_owner_grammar(text: str, want: list[str]) -> None:
    assert owners.owners(text) == want


@pytest.mark.parametrize(
    "text", ["slices 1-99", "slices 0-20", "slice 5-3", "slice 1000", "task-12345"]
)
def test_an_owner_it_cannot_read_raises(text: str) -> None:
    with pytest.raises(owners.Unreadable):
        owners.owners(text)


class Fake:
    def __init__(self, files: Mapping[Path, str], prs: Mapping[int, tuple[str, str]]) -> None:
        self.files = dict(files)
        self.prs = prs
        self.calls: list[tuple[str, ...]] = []

    def run(self, tool: Tool, args: Sequence[str], cwd: Path | None = None) -> Completed:
        self.calls.append((tool, *args))
        if tool == "git":
            where = Path(args[1])
            names = [p.name for p in self.files if p.parent == where]
            return Completed(0, "".join(n + "\0" for n in names), "")
        query = args[-1]
        data = {}
        for i, num in enumerate(int(n) for n in _numbers(query)):
            got = self.prs.get(num)
            node = {"state": got[0], "body": got[1]} if got else None
            data[f"p{i}"] = {"pullRequest": node}
        return Completed(0, json.dumps({"data": data}), "")

    def read(self, path: Path) -> str | None:
        return self.files.get(path)

    def append(self, path: Path, build: Callable[[str], str]) -> None:
        raise AssertionError("criteria-owners is read-only")

    def write(self, path: Path, text: str) -> None:
        raise AssertionError("criteria-owners is read-only")

    def remove(self, path: Path) -> None:
        raise AssertionError("criteria-owners is read-only")

    def slack(self, instance: Path, channel: str, text: str) -> Completed:
        raise AssertionError("criteria-owners posts nothing")

    def slack_ready(self, instance: Path) -> bool:
        raise AssertionError("criteria-owners posts nothing")


def _numbers(query: str) -> list[str]:
    return re.findall(r"pullRequest\(number:([0-9]+)\)", query)


TASKS = Path("/b/projects/p/tasks")
CLOSING = TASKS / "task-034-route-table.md"


def task(title: str, status: str = "draft", pr: Sequence[int] = ()) -> str:
    urls = "".join(f"\n  - {URL}{n}" for n in pr)
    return f'---\ntype: Task\ntitle: "{title}"\nstatus: {status}\npr:{urls or " []"}\n---\n'


def verb(
    others: Mapping[str, str], prs: Mapping[int, tuple[str, str]], pr: Sequence[int] = (1,)
) -> tuple[int, list[str], Fake]:
    files = {CLOSING: task("Route table", "in-review", pr)}
    files |= {TASKS / name: text for name, text in others.items()}
    fx = Fake(files, prs)
    code, out = owners.run(fx, [str(CLOSING)])
    return code, out.splitlines(), fx


def test_the_incident_misses_all_four_slices() -> None:
    code, out, fx = verb({}, {1: ("MERGED", INCIDENT)})
    assert code == 1
    assert len(out) == 36
    assert {line.split("\t")[1] for line in out} == {f"slice {n}" for n in (2, 3, 4, 5)}
    assert {line.split("\t")[0] for line in out} == {"missing"}
    assert all(call[0] in ("git", "gh") for call in fx.calls)


def test_a_slice_task_naming_the_parent_is_found_and_others_are_not() -> None:
    others = {
        "task-035-slice-2.md": task("Slice 2 of task-034: writes"),
        "task-036-slice-3.md": task("Slice 3 of task-034: templates", status="cancelled"),
        "task-037-slice-4.md": task("Slice 4 of task-099: another parent"),
    }
    code, out, _ = verb(others, {1: ("MERGED", INCIDENT)})
    seen = {line.split("\t")[1]: line.split("\t")[0] for line in out}
    assert code == 1
    assert seen == {
        "slice 2": "found",
        "slice 3": "missing",
        "slice 4": "missing",
        "slice 5": "missing",
    }


def test_the_closing_tasks_own_title_never_finds_its_slices() -> None:
    files = {CLOSING: task("Slice 2 of task-034 and slice 3", "in-review", (1,))}
    code, _ = owners.run(Fake(files, {1: ("MERGED", INCIDENT)}), [str(CLOSING)])
    assert code == 1


def test_an_existing_task_owner_exits_0() -> None:
    body = (
        "## C (1 ✓ / 1 ✗ — task-040 owns it)\n\n"
        + ROWS
        + "| 1 | a | ✓ | x.sh 1/0 |\n| 2 | the b row | ✗ | later |\n"
    )
    code, out, _ = verb({"task-040-later.md": task("Later")}, {1: ("MERGED", body)})
    assert (code, out) == (0, ["found\ttask-040\tthe b row"])


def test_the_row_cell_wins_over_the_heading_reason() -> None:
    body = "## C (0 ✓ / 1 ✗ — slices 2-5)\n\n" + ROWS + "| 1 | the a row | ✗ | task-040 owns it |\n"
    code, out, _ = verb({"task-040-later.md": task("Later")}, {1: ("MERGED", body)})
    assert (code, out) == (0, ["found\ttask-040\tthe a row"])


def test_an_ownerless_cross_names_the_merged_set_and_exits_0() -> None:
    body = (
        "## C (1 ✓ / 1 ✗ — flaky upstream)\n\n"
        + ROWS
        + "| 1 | a | ✓ | x.sh 1/0 |\n| 2 | the b row | ✗ | flaky |\n"
    )
    code, out, _ = verb({}, {1: ("MERGED", body)})
    assert (code, out) == (0, [f"ownerless\t{URL}1\tthe b row"])
    code, out, _ = verb({}, {1: ("MERGED", body), 2: ("MERGED", body)}, pr=(1, 2))
    assert (code, out) == (0, [f"ownerless\t{URL}1 {URL}2\tthe b row"])


def test_two_bodies_that_each_tick_the_others_cross_exit_0() -> None:
    one = (
        "## C (1 ✓ / 1 ✗ — #2 owns b)\n\n"
        + ROWS
        + "| 1 | the a row | ✓ | x 1/0 |\n| 2 | the b row | ✗ | #2 |\n"
    )
    two = (
        "## C (1 ✓ / 1 ✗ — #1 owns a)\n\n"
        + ROWS
        + "| 1 | the a row | ✗ | #1 |\n| 2 | the b row | ✓ | y 1/0 |\n"
    )
    code, out, _ = verb({}, {1: ("MERGED", one), 2: ("MERGED", two)}, pr=(1, 2))
    assert (code, out) == (0, [])


def test_a_pr_owner_is_found_only_when_merged_in_pr() -> None:
    body = (
        "## C (1 ✓ / 1 ✗ — #2 owns b)\n\n"
        + ROWS
        + "| 1 | the a row | ✓ | x 1/0 |\n| 2 | the b row | ✗ | #2 |\n"
    )
    assert verb({}, {1: ("MERGED", body)})[:2] == (1, ["missing\t#2\tthe b row"])
    later = {2: ("OPEN", body), 1: ("MERGED", body)}
    assert verb({}, later, pr=(1, 2))[:2] == (1, ["missing\t#2\tthe b row"])


@pytest.mark.parametrize(
    ("prs", "pr", "why"),
    [
        ({1: ("MERGED", "no table here\n")}, (1,), "no criteria table"),
        ({1: ("OPEN", INCIDENT)}, (1,), "no merged pull request"),
        ({}, (), "no pull request URL"),
        ({}, (1,), "no pull request answered"),
    ],
)
def test_an_unreadable_answer_is_exit_2(
    prs: Mapping[int, tuple[str, str]], pr: Sequence[int], why: str
) -> None:
    code, out, _ = verb({}, prs, pr)
    assert code == 2
    assert out[0].startswith("unknown\t-\t") and why in out[0]


CROSS = ROWS + "| 1 | a | ✓ | x.sh 1/0 |\n| 2 | the b row | ✗ | later |\n"


@pytest.mark.parametrize(
    ("body", "why"),
    [
        ("## C (1 ✓ / 0 ✗)\n\n" + CROSS, "the heading claims 0 ✗, the table carries 1 ✗"),
        ("## C (1 ✓ / 2 ✗ — later)\n\n" + CROSS, "the heading claims 2 ✗, the table carries 1 ✗"),
        ("## Criteria\n\n" + CROSS, "no N ✓ / M ✗ tally"),
        (CROSS, "no heading over the criteria table"),
        (
            "## C (0 ✓ / 1 ✗ — slices 5-3)\n\n" + ROWS + "| 1 | a | ✗ | x |\n",
            "slices 5-3 is reversed",
        ),
        ("## C (0 ✓ / 1 ✗ — slices 2-40)\n\n" + ROWS + "| 1 | a | ✗ | x |\n", "spans 20 or more"),
        (
            "## C (0 ✓ / 1 ✗ — later)\n\n" + ROWS + "| 1 | a | ✗ | slice 1000 |\n",
            "slice 1000 is not",
        ),
        (
            "## C (0 ✓ / 1 ✗ — later)\n\n" + ROWS + "| 1 | a | ✗ | task-12345 |\n",
            "task-12345 is not",
        ),
    ],
)
def test_a_bad_tally_or_owner_is_unknown_never_accepted(body: str, why: str) -> None:
    code, out, _ = verb({}, {1: ("MERGED", body)})
    assert code == 2 and len(out) == 1
    assert out[0].startswith("unknown\t-\t") and why in out[0] and f"{URL}1" in out[0]


def test_an_unknown_body_wins_over_another_bodys_missing_owner() -> None:
    bad = "## C (1 ✓ / 0 ✗)\n\n" + CROSS
    code, out, _ = verb({}, {1: ("MERGED", INCIDENT), 2: ("MERGED", bad)}, pr=(1, 2))
    assert (code, len(out)) == (2, 1) and f"{URL}2" in out[0]


def test_a_tally_with_no_cross_needs_no_tally() -> None:
    body = "## Criteria\n\n" + ROWS + "| 1 | a | ✓ | x.sh 1/0 |\n"
    assert verb({}, {1: ("MERGED", body)})[:2] == (0, [])
