"""The effects port: the real one, and a recorded tape replayed with no filesystem."""

from pathlib import Path

import pytest
from effects import Call, Completed, RealEffects, Recording, Replay, ReplayMismatch


def exercise(fx: RealEffects | Recording | Replay, log: Path) -> list[object]:
    seen: list[object] = [fx.read(log)]
    fx.append(log, lambda old: f"{len(old)}\n")
    fx.append(log, lambda old: f"{len(old)}\n")
    seen.append(fx.read(log))
    seen.append(fx.run("git", ["--version"]))
    return seen


def test_real_effects_read_append_and_run(tmp_path: Path) -> None:
    missing, text, done = exercise(RealEffects(), tmp_path / "log")
    assert missing is None
    assert text == "0\n2\n"
    assert isinstance(done, Completed)
    assert (done.code, done.out[:11], done.err) == (0, "git version", "")


def test_a_recorded_tape_replays_without_the_filesystem(tmp_path: Path) -> None:
    log = tmp_path / "log"
    recording = Recording(RealEffects())
    first = exercise(recording, log)
    log.unlink()
    replay = Replay(recording.tape)
    assert not replay.done
    assert exercise(replay, log) == first
    assert replay.done
    assert not log.exists()


def test_replay_refuses_a_call_the_tape_does_not_hold(tmp_path: Path) -> None:
    tape = [Call("read", (str(tmp_path / "a"),), "x")]
    with pytest.raises(ReplayMismatch):
        Replay(tape).read(tmp_path / "b")
    with pytest.raises(ReplayMismatch):
        Replay(tape).run("git", ["status"])
    replay = Replay(tape)
    assert replay.read(tmp_path / "a") == "x"
    with pytest.raises(ReplayMismatch):
        replay.read(tmp_path / "a")


def test_replay_refuses_an_append_that_writes_other_text(tmp_path: Path) -> None:
    tape = [Call("append", (str(tmp_path / "a"), "old"), "new\n")]
    Replay(tape).append(tmp_path / "a", lambda old: "new\n")
    with pytest.raises(ReplayMismatch):
        Replay(tape).append(tmp_path / "a", lambda old: "other\n")
    with pytest.raises(ReplayMismatch):
        Replay(tape).append(tmp_path / "b", lambda old: "new\n")
