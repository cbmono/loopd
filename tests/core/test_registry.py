"""The verb registry: every core verb is in it, a human verb never runs in the core."""

import importlib.util
from collections.abc import Callable, Sequence
from pathlib import Path

import pytest
import verbs
from effects import Effects, RealEffects
from verbs import PLUGIN, REGISTRY, SHADOW, VERBS, Result, Row, Verb, load, parse, refusal

HEADER = "verb\tclass\thook\n"


def core_main() -> Callable[[Sequence[str]], int]:
    spec = importlib.util.spec_from_file_location("core_main", PLUGIN / "core" / "__main__.py")
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    main: Callable[[Sequence[str]], int] = module.main
    return main


def unregistered(names: set[str], rows: dict[str, Row]) -> set[str]:
    return {name for name in names if name not in rows or rows[name].cls != "agent"}


def registry() -> dict[str, Row]:
    rows = load(RealEffects())
    assert rows is not None
    return rows


def test_the_registry_is_the_file_the_hook_reads() -> None:
    hook = (PLUGIN / "hooks" / "deny-destructive.sh").read_text(encoding="utf-8")
    assert REGISTRY == PLUGIN / "data" / "verbs.tsv"
    assert 'VERB_REGISTRY="${CLAUDE_PLUGIN_ROOT:-${_self%/hooks/*}}/data/verbs.tsv"' in hook


def test_every_cli_subcommand_is_a_registered_agent_verb() -> None:
    assert unregistered(set(VERBS) | {SHADOW}, registry()) == set()


def test_an_unregistered_or_human_name_is_named() -> None:
    rows = registry()
    assert unregistered({"version", "nope", "promote"}, rows) == {"nope", "promote"}


def test_the_human_rows() -> None:
    rows = registry()
    hooked = {verb: row.hook for verb, row in rows.items() if row.cls == "human"}
    assert hooked == {
        "promote": "promote.sh",
        "answer": "answer.sh",
        "unblock": "unblock.sh",
        "reply": "reply.sh",
        "report-upstream": "report-upstream.sh",
        "add-task": None,
    }


@pytest.mark.parametrize(
    "text",
    [
        "",
        "verb\tclass\n",
        HEADER + "x\tagent\n",
        HEADER + "x\tagent\t-\textra\n",
        HEADER + "x\tagent\t-\nx\tagent\t-\n",
        HEADER + "x\tmachine\t-\n",
        HEADER + "x\tagent\tx.sh\n",
        HEADER + "x\thuman\tx.py\n",
        HEADER + "X\tagent\t-\n",
        HEADER + "x\tagent\t-\n\n",
        HEADER + "x\tagent\t-\r\n",
        HEADER + "\tagent\t-\n",
    ],
)
def test_an_unparseable_registry_is_none(text: str) -> None:
    assert parse(text) is None


def test_a_header_alone_and_a_missing_final_newline_parse() -> None:
    assert parse(HEADER) == {}
    assert parse(HEADER + "x\thuman\tx.sh") == {"x": Row("human", "x.sh")}


def test_no_registry_refuses_every_verb() -> None:
    assert refusal(None, "version") is not None
    assert refusal({"version": Row("agent", None)}, "version") is None


def test_unblock_is_a_human_verb_the_core_refuses() -> None:
    assert registry()["unblock"] == Row("human", "unblock.sh")
    assert refusal(registry(), "unblock") == "unblock is a human verb, never run by the core"


def ran(calls: list[str]) -> Callable[[Effects, Path, Sequence[str], str], Result]:
    def run(fx: Effects, instance: Path, args: Sequence[str], stdin: str) -> Result:
        calls.append("ran")
        return Result(0, "")

    return run


def test_the_cli_never_runs_a_human_verb(monkeypatch: pytest.MonkeyPatch) -> None:
    calls: list[str] = []
    monkeypatch.setitem(VERBS, "promote", Verb(read_only=True, run=ran(calls)))
    monkeypatch.setitem(VERBS, "fresh", Verb(read_only=True, run=ran(calls)))
    main = core_main()
    assert (main(["promote"]), main(["fresh"]), calls) == (2, 2, [])


def test_the_cli_refuses_everything_without_a_registry(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    main = core_main()
    assert main(["version"]) == 0
    monkeypatch.setattr(verbs, "REGISTRY", tmp_path / "verbs.tsv")
    assert main(["version"]) == 2
    (tmp_path / "verbs.tsv").write_text(HEADER + "version\tagent\t-\n", encoding="utf-8")
    assert main(["version"]) == 0
    assert "is missing or unparseable" in capsys.readouterr().err
