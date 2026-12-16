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


def test_without_configured_no_entry_is_1_because_detection_stays_bash(
    tmp_path: Path,
) -> None:
    bundle(tmp_path, {"reviewers": {REPO: "qa"}})
    assert ask(tmp_path, REPO) == (0, QA)
    assert ask(tmp_path, "acme/other") == (1, "")
    assert ask(tmp_path, "acme/x/y") == (4, "")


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


DAY = ("--today", "2027-01-01")


def off(tmp: Path, cfg: object, *args: str) -> tuple[int, str]:
    return ask(bundle(tmp, cfg), *DAY, "--coderabbit", *args)


def test_coderabbit_is_on_with_neither_key(tmp_path: Path) -> None:
    assert off(tmp_path, {}, REPO) == (0, "on\t-\n")
    assert off(tmp_path, {}) == (0, "on\t-\n")
    assert off(tmp_path, {"reviewers": {REPO: ENTRY}}, REPO) == (0, "on\t-\n")


@pytest.mark.parametrize(
    ("value", "printed"),
    [
        ("2027-01-01", "off\tcoderabbitUntil 2027-01-01\n"),
        ("2026-06-30", "off\tcoderabbitUntil 2026-06-30\n"),
        ("2027-01-02", "on\tcoderabbitUntil 2027-01-02\n"),
    ],
)
def test_coderabbit_until_is_off_on_and_after_its_date(
    tmp_path: Path, value: str, printed: str
) -> None:
    assert off(tmp_path, {"coderabbitUntil": value}) == (0, printed)
    assert off(tmp_path, {"coderabbitUntil": value}, REPO) == (0, printed)


@pytest.mark.parametrize(
    "value", ["soon", "20270101", "2027-1-1", "2027-02-30", "2027-01-01T00:00:00Z", 2027, True, []]
)
def test_a_malformed_coderabbit_until_is_ignored(tmp_path: Path, value: object) -> None:
    assert off(tmp_path, {"coderabbitUntil": value}, REPO) == (0, "on\tcoderabbitUntil malformed\n")
    assert ask(tmp_path, *DAY, REPO) == (1, "")


def test_the_injected_clock_decides_and_a_bad_one_is_usage(tmp_path: Path) -> None:
    bundle(tmp_path, {"coderabbitUntil": "2027-01-01"})
    assert ask(tmp_path, "--today", "2026-12-31", "--coderabbit") == (
        0,
        "on\tcoderabbitUntil 2027-01-01\n",
    )
    assert ask(tmp_path, "--today", "tomorrow", "--coderabbit") == (4, "")
    assert ask(tmp_path, "--today") == (4, "")


def test_a_repo_entry_turns_coderabbit_off_for_that_repo_only(tmp_path: Path) -> None:
    cfg = {"reviewers": {REPO: {"coderabbit": False}}}
    assert off(tmp_path, cfg, REPO) == (0, "off\treviewers entry\n")
    assert off(tmp_path, cfg, "acme/other") == (0, "on\t-\n")
    assert ask(tmp_path, *DAY, REPO) == (0, QA)
    assert ask(tmp_path, "--configured", REPO) == (0, QA)
    assert ask(tmp_path, *DAY, "acme/other") == (1, "")


def test_a_repo_entry_opts_back_in_after_the_date(tmp_path: Path) -> None:
    cfg = {"coderabbitUntil": "2026-01-01", "reviewers": {REPO: {"coderabbit": True}}}
    assert off(tmp_path, cfg, REPO) == (0, "on\treviewers entry\n")
    assert ask(tmp_path, *DAY, REPO) == (1, "")
    assert ask(tmp_path, "--configured", REPO) == (1, "")
    assert off(tmp_path, cfg, "acme/other") == (0, "off\tcoderabbitUntil 2026-01-01\n")
    assert ask(tmp_path, *DAY, "acme/other") == (0, QA)


def test_an_off_repo_keeps_its_configured_reviewer(tmp_path: Path) -> None:
    flagged: dict[str, object] = {"reviewers": {REPO: {**ENTRY, "coderabbit": False}}}
    assert ask(bundle(tmp_path, flagged), *DAY, REPO) == (0, FOUND)
    assert off(tmp_path, flagged, REPO) == (0, "off\treviewers entry\n")
    dated: dict[str, object] = {"coderabbitUntil": "2026-01-01", "reviewers": {REPO: ENTRY}}
    assert ask(bundle(tmp_path, dated), *DAY, REPO) == (0, FOUND)


@pytest.mark.parametrize("value", [{"coderabbit": "no"}, {"coderabbit": 0}, {"coderabbit": None}])
def test_a_coderabbit_field_that_is_not_a_boolean_is_unknown(tmp_path: Path, value: object) -> None:
    assert entry(tmp_path, value) == (2, "")
    assert off(tmp_path, {"reviewers": {REPO: value}}, REPO) == (2, "")


@pytest.mark.parametrize(
    "args", [[REPO, "acme/other"], ["--configured", REPO], ["--each", REPO], ["acme"]]
)
def test_coderabbit_usage_is_exit_4(tmp_path: Path, args: list[str]) -> None:
    assert off(tmp_path, {}, *args) == (4, "")


BOT = {"login": "example-bot[bot]", "trigger": "@example-bot review", "waitMinutes": 10}
BOT_ROW = "configured\texample-bot\t@example-bot review\t10\n"


def test_a_list_prints_one_row_per_reviewer_with_its_wait(tmp_path: Path) -> None:
    assert entry(tmp_path, [BOT, ENTRY]) == (0, BOT_ROW + FOUND)
    assert entry(tmp_path, [ENTRY]) == (0, FOUND)
    assert entry(tmp_path, {**ENTRY, "waitMinutes": 5}) == (0, FOUND.rstrip("\n") + "\t5\n")


def test_rounds_is_a_fifth_field_its_wait_a_dash_when_absent(tmp_path: Path) -> None:
    assert entry(tmp_path, [{**BOT, "rounds": 2}]) == (0, BOT_ROW.rstrip("\n") + "\t2\n")
    assert entry(tmp_path, {**ENTRY, "rounds": 3}) == (0, FOUND.rstrip("\n") + "\t-\t3\n")


def test_a_wrapper_carries_the_flag_and_the_list(tmp_path: Path) -> None:
    wrapped = {"coderabbit": False, "reviewers": [BOT, ENTRY]}
    assert entry(tmp_path, wrapped) == (0, BOT_ROW + FOUND)
    assert off(tmp_path, {"reviewers": {REPO: wrapped}}, REPO) == (0, "off\treviewers entry\n")
    assert entry(tmp_path, {"coderabbit": False}) == (0, QA)


@pytest.mark.parametrize(
    "value",
    [
        [],
        [ENTRY, "qa"],
        [ENTRY, {**ENTRY, "login": "EXAMPLE-USER-007[bot]"}],
        [{**ENTRY, "coderabbit": False}],
        [{**ENTRY, "waitMinutes": 0}],
        [{**ENTRY, "waitMinutes": True}],
        [{**ENTRY, "waitMinutes": "10"}],
        [{**ENTRY, "rounds": 0}],
        [{**ENTRY, "rounds": False}],
        {"reviewers": []},
        {"reviewers": [ENTRY], "login": "x"},
        {"coderabbit": False, "reviewers": ENTRY},
    ],
)
def test_a_malformed_list_is_unknown(tmp_path: Path, value: object) -> None:
    assert entry(tmp_path, value) == (2, "")


NEED = {"requiredReviewers": ["Example-User-008", "example-bot[BOT]"]}
ROWS = "required\texample-user-008\t-\nrequired\texample-bot\t-\n"


def test_required_is_tracked_only_and_prints_a_row_per_login(tmp_path: Path) -> None:
    assert config.files(RealEffects(), "requiredReviewers") == (
        ("tracked", "instance.config.json"),
    )
    bundle(tmp_path, NEED)
    assert ask(tmp_path, REPO) == (0, ROWS)
    assert ask(tmp_path, "--required", REPO) == (0, "example-user-008\nexample-bot\n")
    assert ask(tmp_path, "--required") == (0, "example-user-008\tuser\nexample-bot\tapp\n")
    assert ask(tmp_path, "--configured", REPO) == (1, "")
    assert ask(bundle(tmp_path, {}, NEED), "--required", REPO) == (1, "")


@pytest.mark.parametrize("value", [ENTRY, "qa", [ENTRY], {"reviewers": [ENTRY]}])
def test_a_repo_entry_shadows_required(tmp_path: Path, value: object) -> None:
    bundle(tmp_path, {**NEED, "reviewers": {REPO: value}})
    assert ask(tmp_path, "--required", REPO) == (1, "")
    assert ask(tmp_path, REPO) == ask(tmp_path, "--configured", REPO)


@pytest.mark.parametrize("flag", [True, False])
def test_a_flag_only_entry_and_the_until_date_do_not_shadow_required(
    tmp_path: Path, flag: bool
) -> None:
    bundle(tmp_path, {**NEED, "reviewers": {REPO: {"coderabbit": flag}}})
    assert ask(tmp_path, REPO) == (0, ROWS)
    bundle(tmp_path, {**NEED, "coderabbitUntil": "2020-01-01"})
    assert ask(tmp_path, REPO) == (0, ROWS)


@pytest.mark.parametrize("value", ["x", {}, [1], [""], ["a b"], ["a", "A[bot]"], [["a"]]])
def test_a_malformed_required_is_two_everywhere(tmp_path: Path, value: object) -> None:
    bundle(tmp_path, {"requiredReviewers": value})
    assert ask(tmp_path, "--required", REPO) == (2, "")
    assert ask(tmp_path, "--required") == (2, "")
    assert ask(tmp_path, REPO) == (2, "")


def test_required_absent_null_or_empty_is_one_and_a_broken_entry_two(tmp_path: Path) -> None:
    docs: list[dict[str, object]] = [{}, {"requiredReviewers": None}, {"requiredReviewers": []}]
    for doc in docs:
        assert ask(bundle(tmp_path, doc), "--required", REPO) == (1, "")
    broken = {**NEED, "reviewers": {REPO: {"login": "x"}}}
    assert ask(bundle(tmp_path, broken), "--required", REPO) == (2, "")
    assert ask(tmp_path, "--required", REPO, REPO) == (4, "")
    assert ask(tmp_path, "--required", "--configured", REPO) == (4, "")
