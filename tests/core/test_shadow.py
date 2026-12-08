"""The shadow run: counts per verb, the divergence record, the input hash, what it refuses."""

import json
from collections.abc import Sequence
from pathlib import Path
from typing import Any

from effects import Effects, RealEffects
from shadow import LIMIT, Request, batch, shadow
from verbs import Result, Verb

NOW = "2026-12-08T07:00:00Z"


def echo(fx: Effects, instance: Path, args: Sequence[str], stdin: str) -> Result:
    return Result(0, (fx.read(instance / "in") or "") + " ".join(args) + stdin)


def crash(fx: Effects, instance: Path, args: Sequence[str], stdin: str) -> Result:
    raise ValueError("boom")


VERBS = {
    "echo": Verb(read_only=True, run=echo),
    "other": Verb(read_only=True, run=echo),
    "crash": Verb(read_only=True, run=crash),
    "write": Verb(read_only=False, run=echo),
}


def run(tmp: Path, verb: str, bash: Result, args: Sequence[str] = ("k",), stdin: str = "") -> int:
    request = Request(verb, tmp, "scripts/x.sh", args, stdin, bash, tmp, NOW)
    return shadow(RealEffects(), VERBS, request)


def records(tmp: Path) -> list[dict[str, Any]]:
    return [json.loads(line) for line in (tmp / "2026-12-08.jsonl").read_text().splitlines()]


def test_an_agreeing_run_counts_and_records_no_divergence(tmp_path: Path) -> None:
    assert run(tmp_path, "echo", Result(0, "k")) == 0
    assert records(tmp_path) == [{"k": "run", "verb": "echo", "t": NOW, "runs": 1, "div": 0}]


def test_counts_are_per_verb_and_cumulative(tmp_path: Path) -> None:
    for bash in ("k", "bash says", "k"):
        run(tmp_path, "echo", Result(0, bash))
    run(tmp_path, "other", Result(0, "k"))
    last = {
        rec["verb"]: (rec["runs"], rec["div"]) for rec in records(tmp_path) if rec["k"] == "run"
    }
    assert last == {"echo": (3, 1), "other": (1, 0)}


def test_a_divergence_names_verb_time_hash_script_key_and_both_outputs(tmp_path: Path) -> None:
    run(tmp_path, "echo", Result(3, "bash says"), args=("maxPrLoc", "x"))
    div = records(tmp_path)[0]
    digest = div.pop("hash")
    assert isinstance(digest, str) and len(digest) == 64
    assert div == {
        "k": "div",
        "verb": "echo",
        "t": NOW,
        "script": "scripts/x.sh",
        "key": "maxPrLoc x",
        "bash": {"rc": 3, "out": "bash says"},
        "core": {"rc": 0, "out": "maxPrLoc x"},
    }


def test_a_differing_exit_code_alone_is_a_divergence(tmp_path: Path) -> None:
    run(tmp_path, "echo", Result(1, "k"))
    assert [rec["k"] for rec in records(tmp_path)] == ["div", "run"]


def test_both_outputs_are_cut_to_2_kb_on_a_character_boundary(tmp_path: Path) -> None:
    run(tmp_path, "echo", Result(0, "é" * 5000), args=("x" * 5000,))
    div = records(tmp_path)[0]
    assert div["bash"]["out"] == "é" * (LIMIT // 2)
    assert div["core"]["out"] == "x" * LIMIT
    run(tmp_path, "echo", Result(0, "a" + "é" * 5000))
    assert records(tmp_path)[2]["bash"]["out"] == "a" + "é" * (LIMIT // 2 - 1)


def test_the_hash_covers_argv_stdin_and_the_files_read(tmp_path: Path) -> None:
    inst = tmp_path / "inst"
    inst.mkdir()
    logs = iter(range(10))

    def digest(args: Sequence[str], stdin: str, content: str | None) -> str:
        log = tmp_path / f"log{next(logs)}"
        log.mkdir()
        (inst / "in").unlink(missing_ok=True)
        if content is not None:
            (inst / "in").write_text(content)
        shadow(
            RealEffects(), VERBS, Request("echo", inst, "s", args, stdin, Result(9, ""), log, NOW)
        )
        return str(records(log)[0]["hash"])

    base = digest(["a"], "", "file")
    assert digest(["a"], "", "file") == base
    assert digest(["b"], "", "file") != base
    assert digest(["a"], "stdin", "file") != base
    assert digest(["a"], "", "other") != base
    assert digest(["a"], "", None) != base


def test_a_writing_or_unknown_verb_is_not_shadowed(tmp_path: Path) -> None:
    assert run(tmp_path, "write", Result(0, "k")) == 2
    assert run(tmp_path, "nope", Result(0, "k")) == 2
    assert list(tmp_path.iterdir()) == []


def test_a_crashing_verb_is_a_divergence_not_a_silence(tmp_path: Path) -> None:
    assert run(tmp_path, "crash", Result(0, "k")) == 0
    div, count = records(tmp_path)
    assert div["core"] == {"rc": 70, "out": "ValueError: boom"}
    assert (count["runs"], count["div"]) == (1, 1)


def test_a_torn_last_line_does_not_swallow_the_next_record(tmp_path: Path) -> None:
    run(tmp_path, "echo", Result(0, "k"))
    log = tmp_path / "2026-12-08.jsonl"
    log.write_text(log.read_text() + '{"k":"run","verb":"echo","ru')
    run(tmp_path, "echo", Result(0, "k"))
    lines = log.read_text().splitlines()
    assert json.loads(lines[-1]) == {"k": "run", "verb": "echo", "t": NOW, "runs": 2, "div": 0}
    assert len(lines) == 3


def capture(tmp: Path, name: str, rc: int, out: str, core: str, crc: int) -> Path:
    meta = tmp / name
    meta.write_text(f"sa_x\nfile\n{rc}\nstatus\n")
    for ext, text in (
        ("in", "---\nstatus: x\n---\n"),
        ("out", out),
        ("core", core),
        ("crc", f"{crc}\n"),
    ):
        Path(f"{meta}.{ext}").write_text(text)
    return meta


def test_a_batch_counts_every_call_in_one_run_line(tmp_path: Path) -> None:
    metas = [
        capture(tmp_path, "c.a", 0, "x\n", "x\n", 0),
        capture(tmp_path, "c.b", 0, "x\n", "y\n", 0),
        capture(tmp_path, "c.c", 4, "", "", 3),
    ]
    (tmp_path / "c.d").write_text("")
    assert (
        batch(RealEffects(), "state", "scripts/x.sh", [*metas, tmp_path / "c.d"], tmp_path, NOW)
        == 0
    )
    recs = records(tmp_path)
    assert recs[-1] == {"k": "run", "verb": "state", "t": NOW, "runs": 3, "div": 2}
    divs = [(r["key"], r["bash"], r["core"]) for r in recs if r["k"] == "div"]
    assert divs == [
        ("sa_x status", {"rc": 0, "out": "x\n"}, {"rc": 0, "out": "y\n"}),
        ("sa_x status", {"rc": 4, "out": ""}, {"rc": 3, "out": ""}),
    ]


def test_an_empty_batch_writes_nothing(tmp_path: Path) -> None:
    assert batch(RealEffects(), "state", "scripts/x.sh", [], tmp_path, NOW) == 0
    assert not (tmp_path / "2026-12-08.jsonl").exists()
