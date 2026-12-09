"""The reviewer registry: the tracked `reviewers` entry, by resolve-reviewer.sh's rules."""

import json
from pathlib import Path

import config
import pytest
from effects import RealEffects
from verbs import VERBS, Result

REPO = "acme/widget"
ENTRY = {"login": "example-user-007", "trigger": "@example-user-007 review"}
FOUND = "configured\texample-user-007\t@example-user-007 review\n"
QA = "qa\tqa-reviewer\t-\n"


def bundle(tmp: Path, tracked: object, local: object = None) -> Path:
    text = tracked if isinstance(tracked, str) else json.dumps(tracked)
    (tmp / "instance.config.json").write_text(text, encoding="utf-8")
    if local is not None:
        (tmp / "instance.config.local.json").write_text(json.dumps(local), encoding="utf-8")
    return tmp


def ask(tmp: Path, *args: str) -> tuple[int, str]:
    return config.reviewer(RealEffects(), tmp, args)


def entry(tmp: Path, value: object, repo: str = REPO) -> tuple[int, str]:
    return ask(bundle(tmp, {"reviewers": {REPO: value}}), "--configured", repo)


def test_the_schema_marks_reviewers_tracked_only() -> None:
    assert config.files(RealEffects(), "reviewers") == (("tracked", "instance.config.json"),)
    assert config.files(RealEffects(), "core") == config.LAYERS
    assert config.files(RealEffects(), "noSuchKey") == ()


def test_a_local_entry_is_ignored(tmp_path: Path) -> None:
    bundle(tmp_path, {}, {"reviewers": {REPO: ENTRY}})
    assert ask(tmp_path, "--configured", REPO) == (1, "")


def test_the_file_the_schema_names_is_the_one_read(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    bundle(tmp_path, {}, {"reviewers": {REPO: "qa"}})
    monkeypatch.setitem(config.FILES, "tracked", config.LAYERS[1:])
    assert ask(tmp_path, "--configured", REPO) == (0, QA)
    monkeypatch.setitem(config.FILES, "tracked", config.LAYERS)
    assert ask(tmp_path, "--configured", REPO) == (2, "")


def test_an_entry_and_qa(tmp_path: Path) -> None:
    assert entry(tmp_path, ENTRY) == (0, FOUND)
    assert entry(tmp_path, "qa") == (0, QA)


def test_keys_match_case_insensitively_and_bot_is_dropped(tmp_path: Path) -> None:
    value = {"login": "Example-User-007[BOT]", "trigger": "@example-user-007 review"}
    bundle(tmp_path, {"reviewers": {"Acme/Widget": value}})
    assert ask(tmp_path, "--configured", "ACME/widget") == (0, FOUND)


def test_only_ascii_folds_in_a_key(tmp_path: Path) -> None:
    bundle(tmp_path, {"reviewers": {"acme/\u212ait": "qa"}})
    assert ask(tmp_path, "--configured", "acme/kit") == (1, "")


def test_two_entries_for_one_repo_are_unknown(tmp_path: Path) -> None:
    bundle(tmp_path, {"reviewers": {REPO: "qa", "ACME/widget": "qa"}})
    assert ask(tmp_path, "--configured", REPO) == (2, "")
    bundle(tmp_path, {"reviewers": {REPO: "qa", "ACME/widget": None}})
    assert ask(tmp_path, "--configured", REPO) == (0, QA)


def test_null_is_absence(tmp_path: Path) -> None:
    assert entry(tmp_path, None) == (1, "")
    assert ask(bundle(tmp_path, {"reviewers": None}), "--configured", REPO) == (1, "")
    assert ask(bundle(tmp_path, {}), "--configured", REPO) == (1, "")


def test_only_the_matched_entry_is_validated(tmp_path: Path) -> None:
    bundle(tmp_path, {"reviewers": {REPO: ENTRY, "acme/other": 42}})
    assert ask(tmp_path, "--configured", REPO) == (0, FOUND)
    assert ask(tmp_path, "--configured", "acme/other") == (2, "")
    assert ask(tmp_path, "--configured", "acme/third") == (1, "")


@pytest.mark.parametrize(
    "value",
    [
        "coderabbit",
        42,
        ["qa"],
        {"login": "example-user-007"},
        {"trigger": "@x review"},
        {"login": "a b", "trigger": "@x review"},
        {"login": "x\n", "trigger": "@x review"},
        {"login": "x", "trigger": "@x review\n"},
        {"login": "x", "trigger": "a\tb"},
        {"login": "x", "trigger": "@x a\tb"},
        {"login": "x", "trigger": ""},
        {"login": "x", "trigger": "x review"},
        {"login": "x", "trigger": "@x[BOT] review"},
        {"login": "x", "trigger": "@x " + "r" * 201},
        {"login": "x", "trigger": "@x \u0085"},
        {"login": "\u0131x", "trigger": "@x review"},
    ],
)
def test_a_malformed_entry_is_unknown(tmp_path: Path, value: object) -> None:
    assert entry(tmp_path, value) == (2, "")


@pytest.mark.parametrize(
    ("login", "trigger", "printed"),
    [
        ("x", "@x", "x\t@x"),
        ("x", "@x[bot] " + "r" * 200, "x\t@x[bot] " + "r" * 200),
        ("X[Bot]", "@x r\u00e9vise \u200b", "x\t@x r\u00e9vise \u200b"),
        ("\u212a\u017f", "@x review", "\u212a\u017f\t@x review"),
    ],
)
def test_the_edges_jq_accepts(tmp_path: Path, login: str, trigger: str, printed: str) -> None:
    value = {"login": login, "trigger": trigger}
    assert entry(tmp_path, value) == (0, f"configured\t{printed}\n")


@pytest.mark.parametrize(
    "text",
    [
        "",
        "[]",
        "null",
        '{"reviewers": false}',
        '{"reviewers": ["acme/widget"]}',
        '{"a": 1} {"a": 1}',
        "{",
    ],
)
def test_a_config_that_is_not_one_object_with_a_reviewers_map_is_unknown(
    tmp_path: Path, text: str
) -> None:
    assert ask(bundle(tmp_path, text), "--configured", REPO) == (2, "")


def test_a_missing_config_is_unknown_and_a_bom_is_read(tmp_path: Path) -> None:
    assert ask(tmp_path, "--configured", REPO) == (2, "")
    bundle(tmp_path, "\ufeff" + json.dumps({"reviewers": {REPO: "qa"}}))
    assert ask(tmp_path, "--configured", REPO) == (0, QA)


@pytest.mark.parametrize(
    "args",
    [
        ["--configured"],
        ["--configured", ""],
        ["--configured", "acme/widget/x"],
        ["--configured", "acme"],
        ["--configured", REPO, "acme/other"],
        ["--configured", "--nope", REPO],
        ["--configured", REPO, "--instance"],
    ],
)
def test_usage_is_exit_4_before_the_config_is_read(tmp_path: Path, args: list[str]) -> None:
    assert ask(tmp_path, *args) == (4, "")


def test_instance_in_the_arguments_names_the_bundle(tmp_path: Path) -> None:
    bundle(tmp_path, {"reviewers": {REPO: "qa"}})
    assert ask(Path("/nonexistent"), "--instance", str(tmp_path), "--configured", REPO) == (0, QA)


def test_without_configured_no_entry_is_unknown_because_detection_stays_bash(
    tmp_path: Path,
) -> None:
    bundle(tmp_path, {"reviewers": {REPO: "qa"}})
    assert ask(tmp_path, REPO) == (0, QA)
    assert ask(tmp_path, "acme/other") == (2, "")


def test_each_answers_every_repo_in_one_call(tmp_path: Path) -> None:
    bundle(tmp_path, {"reviewers": {REPO: ENTRY, "acme/qa": "qa", "acme/bad": 42}})
    code, out = ask(tmp_path, "--each", REPO, "acme/qa", "acme/none", "acme/bad", "nope")
    assert code == 0
    assert out == (
        f"{REPO}\t0\t{FOUND}"
        "acme/qa\t0\tqa\tqa-reviewer\t-\n"
        "acme/none\t1\t\n"
        "acme/bad\t2\t\n"
        "nope\t4\t\n"
    )
    assert ask(tmp_path, "--each") == (0, "")


def test_the_verb_is_read_only_and_runs_the_registry(tmp_path: Path) -> None:
    bundle(tmp_path, {"reviewers": {REPO: "qa"}})
    verb = VERBS["reviewer"]
    assert verb.read_only
    assert verb.run(RealEffects(), tmp_path, ["--configured", REPO], "") == Result(0, QA)
