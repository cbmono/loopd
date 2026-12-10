"""A `reviewers` list's order mode, the runnable probe and the next reviewer `first` mode asks."""

import json
from pathlib import Path

import config
import pytest
from effects import SLACK_ENV, RealEffects, Recording, Replay

REPO = "acme/widget"
A = {"login": "example-user-007", "trigger": "@example-user-007 review"}
B = {"login": "example-user-008", "trigger": "slack:#pr-reviews"}
ROWS = (
    "configured\texample-user-007\t@example-user-007 review\n"
    "configured\texample-user-008\tslack:#pr-reviews\n"
)


def bundle(tmp: Path, value: object, local: object = None) -> Path:
    doc = {"reviewers": {REPO: value}}
    (tmp / "instance.config.json").write_text(json.dumps(doc), encoding="utf-8")
    if local is not None:
        (tmp / "instance.config.local.json").write_text(json.dumps(local), encoding="utf-8")
    return tmp


def ask(tmp: Path, *args: str) -> tuple[int, str]:
    return config.reviewer(RealEffects(), tmp, args)


@pytest.mark.parametrize(
    ("value", "mode"),
    [
        ([A, B], "all"),
        ({"reviewers": [A, B]}, "all"),
        ({"mode": "all", "reviewers": [A, B]}, "all"),
        ({"mode": "first", "reviewers": [A, B]}, "first"),
        ({"mode": "first", "coderabbit": False, "reviewers": [A, B]}, "first"),
        (A, "all"),
        ("qa", "all"),
    ],
)
def test_the_mode_and_the_rows_it_leaves_alone(tmp_path: Path, value: object, mode: str) -> None:
    bundle(tmp_path, value)
    assert ask(tmp_path, "--mode", REPO) == (0, f"{mode}\n")
    if isinstance(value, list) or (isinstance(value, dict) and "reviewers" in value):
        assert ask(tmp_path, "--configured", REPO) == (0, ROWS)


def test_no_entry_is_all(tmp_path: Path) -> None:
    (tmp_path / "instance.config.json").write_text("{}", encoding="utf-8")
    assert ask(tmp_path, "--mode", REPO) == (0, "all\n")


@pytest.mark.parametrize(
    "value",
    [
        {"mode": "any", "reviewers": [A, B]},
        {"mode": "First", "reviewers": [A, B]},
        {"mode": None, "reviewers": [A, B]},
        {"mode": "first", "reviewers": [A]},
        {"mode": "all", "reviewers": [A]},
        {**A, "mode": "first"},
        {"coderabbit": False, "mode": "first"},
        {"mode": "first", "reviewers": [{**A, "mode": "first"}, B]},
    ],
)
def test_a_malformed_mode_is_unknown(tmp_path: Path, value: object) -> None:
    bundle(tmp_path, value)
    assert ask(tmp_path, "--configured", REPO) == (2, "")
    assert ask(tmp_path, "--mode", REPO) == (2, "")
    assert ask(tmp_path, REPO) == (2, "")


def test_runnable_needs_a_slack_credential_for_a_slack_trigger(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.delenv(SLACK_ENV, raising=False)
    bundle(tmp_path, {"mode": "first", "reviewers": [A, B]})
    no = "example-user-008\tno\tno Slack credential on this machine\n"
    assert ask(tmp_path, "--runnable", REPO) == (0, f"example-user-007\tyes\t-\n{no}")
    bundle(tmp_path, {"mode": "first", "reviewers": [A, B]}, {"slackToken": "x"})
    assert ask(tmp_path, "--runnable", REPO) == (
        0,
        "example-user-007\tyes\t-\nexample-user-008\tyes\t-\n",
    )
    (tmp_path / "instance.config.local.json").unlink()
    monkeypatch.setenv(SLACK_ENV, "x")
    assert ask(tmp_path, "--runnable", REPO)[1].count("\tyes\t") == 2


def test_runnable_reads_and_never_writes(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv(SLACK_ENV, raising=False)
    bundle(tmp_path, [A, B])
    tape = Recording(RealEffects())
    first = config.reviewer(tape, tmp_path, ["--runnable", REPO])
    assert {call.op for call in tape.tape} == {"read", "slack_ready"}
    replay = Replay(tape.tape)
    assert config.reviewer(replay, tmp_path, ["--runnable", REPO]) == first
    assert replay.done


@pytest.mark.parametrize(
    ("states", "answer"),
    [
        (["a:0:no", "b:3:no"], "clear\ta\n"),
        (["a:3:yes", "b:0:no"], "clear\tb\n"),
        (["a:3:no", "b:6:no"], "threads\tb\n"),
        (["a:2:no", "b:3:no"], "unread\ta\n"),
        (["a:3:spent", "b:3:no"], "last-round\ta\n"),
        (["a:3:no", "b:3:no"], "ask\ta\n"),
        (["a:3:yes", "b:3:no"], "wait\ta\n"),
        (["a:1:no", "b:3:no"], "wait\ta\n"),
        (["a:4:expired", "b:3:no"], "ask\tb\n"),
        (["a:3:unrunnable", "b:8:no"], "ask\tb\n"),
        (["a:5:no", "b:3:yes"], "wait\tb\n"),
        (["a:3:expired", "b:3:unrunnable", "c:5:no"], "gone\ta b c\n"),
    ],
)
def test_first_asks_in_order_and_passes_the_unavailable(states: list[str], answer: str) -> None:
    assert config.first(states) == (0, answer)
    assert config.reviewer(RealEffects(), Path(), ["--next", *states]) == (0, answer)


@pytest.mark.parametrize(
    "args",
    [
        ["--next", "a:3:no"],
        ["--next", "a:3:no", "b:9:no"],
        ["--next", "a:3:x", "b:3:no"],
        [REPO, "--next", "a:3:no", "b:3:no"],
        ["--mode"],
        ["--mode", REPO, "--runnable"],
    ],
)
def test_usage(args: list[str]) -> None:
    assert config.reviewer(RealEffects(), Path(), args) == (4, "")
