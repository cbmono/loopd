"""The one port for side effects: git, claude, gh and the filesystem, with a replayable fake."""

import contextlib
import fcntl
import os
import subprocess
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Literal, Protocol, get_args

Tool = Literal["git", "claude", "gh"]


@dataclass(frozen=True)
class Completed:
    code: int
    out: str
    err: str


class Effects(Protocol):
    def run(self, tool: Tool, args: Sequence[str], cwd: Path | None = None) -> Completed: ...

    def read(self, path: Path) -> str | None: ...

    def append(self, path: Path, build: Callable[[str], str]) -> None: ...

    def write(self, path: Path, text: str) -> None: ...

    def remove(self, path: Path) -> None: ...


class RealEffects:
    def run(self, tool: Tool, args: Sequence[str], cwd: Path | None = None) -> Completed:
        if tool not in get_args(Tool):
            raise ValueError(f"effects: the core runs only {', '.join(get_args(Tool))}, not {tool}")
        if tool == "gh" and list(args[:2]) != ["api", "graphql"]:
            raise ValueError(
                f"effects: the core runs gh only as gh api graphql, not gh {' '.join(args)}"
            )
        done = subprocess.run([tool, *args], cwd=cwd, capture_output=True, text=True, check=False)
        return Completed(done.returncode, done.stdout, done.stderr)

    def read(self, path: Path) -> str | None:
        try:
            return path.read_text(encoding="utf-8")
        except FileNotFoundError:
            return None

    def append(self, path: Path, build: Callable[[str], str]) -> None:
        with path.open("a+", encoding="utf-8") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX)
            handle.seek(0)
            handle.write(build(handle.read()))

    def write(self, path: Path, text: str) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        part = path.with_name(f"{path.name}.{os.getpid()}")
        part.write_text(text, encoding="utf-8")
        part.replace(path)

    def remove(self, path: Path) -> None:
        with contextlib.suppress(FileNotFoundError):
            path.unlink()


@dataclass(frozen=True)
class Call:
    op: Literal["run", "read", "append", "write", "remove"]
    args: tuple[str, ...]
    result: Completed | str | None


@dataclass
class Recording:
    inner: Effects
    tape: list[Call] = field(default_factory=list)

    def run(self, tool: Tool, args: Sequence[str], cwd: Path | None = None) -> Completed:
        done = self.inner.run(tool, args, cwd)
        self.tape.append(Call("run", (tool, str(cwd or ""), *args), done))
        return done

    def read(self, path: Path) -> str | None:
        text = self.inner.read(path)
        self.tape.append(Call("read", (str(path),), text))
        return text

    def append(self, path: Path, build: Callable[[str], str]) -> None:
        seen: list[str] = []

        def record(old: str) -> str:
            seen[:] = [old, build(old)]
            return seen[1]

        self.inner.append(path, record)
        self.tape.append(Call("append", (str(path), seen[0]), seen[1]))

    def write(self, path: Path, text: str) -> None:
        self.inner.write(path, text)
        self.tape.append(Call("write", (str(path), text), None))

    def remove(self, path: Path) -> None:
        self.inner.remove(path)
        self.tape.append(Call("remove", (str(path),), None))


class ReplayMismatch(Exception):
    pass


@dataclass
class Replay:
    tape: Sequence[Call]
    at: int = 0

    def _next(self, op: str, args: tuple[str, ...]) -> Call:
        if self.at >= len(self.tape):
            raise ReplayMismatch(f"no call left on the tape for {op} {args}")
        call = self.tape[self.at]
        if (call.op, call.args) != (op, args):
            raise ReplayMismatch(f"call {self.at}: tape has {call.op} {call.args}, got {op} {args}")
        self.at += 1
        return call

    @property
    def done(self) -> bool:
        return self.at == len(self.tape)

    def run(self, tool: Tool, args: Sequence[str], cwd: Path | None = None) -> Completed:
        result = self._next("run", (tool, str(cwd or ""), *args)).result
        if not isinstance(result, Completed):
            raise ReplayMismatch(f"call {self.at - 1}: a run holds no completed process")
        return result

    def read(self, path: Path) -> str | None:
        result = self._next("read", (str(path),)).result
        if isinstance(result, Completed):
            raise ReplayMismatch(f"call {self.at - 1}: a read holds a completed process")
        return result

    def append(self, path: Path, build: Callable[[str], str]) -> None:
        if self.at >= len(self.tape) or self.tape[self.at].op != "append":
            raise ReplayMismatch(f"call {self.at}: the tape holds no append of {path}")
        old = self.tape[self.at].args[1]
        call = self._next("append", (str(path), old))
        added = build(old)
        if added != call.result:
            raise ReplayMismatch(
                f"call {self.at - 1}: appended {added!r}, tape has {call.result!r}"
            )

    def write(self, path: Path, text: str) -> None:
        self._next("write", (str(path), text))

    def remove(self, path: Path) -> None:
        self._next("remove", (str(path),))
