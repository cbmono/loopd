"""The one port for side effects: git, claude, gh, the filesystem and one Slack post, with a
replayable fake. The Slack token is read inside the port and reaches no argument, tape or result."""

import contextlib
import fcntl
import json
import os
import re
import subprocess
import urllib.request
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Literal, Protocol, get_args

Tool = Literal["git", "claude", "gh"]
SLACK_API = "https://slack.com/api/chat.postMessage"
SLACK_ENV = "LOOPD_SLACK_TOKEN"
SLACK_KEY = "slackToken"
SLACK_LOCAL = "instance.config.local.json"
SLACK_ERROR = re.compile(r"[a-z0-9_]{1,60}")
NO_CREDENTIAL = 3


@dataclass(frozen=True)
class Completed:
    code: int
    out: str
    err: str


class Effects(Protocol):
    def run(
        self, tool: Tool, args: Sequence[str], cwd: Path | None = None
    ) -> Completed: ...

    def read(self, path: Path) -> str | None: ...

    def append(self, path: Path, build: Callable[[str], str]) -> None: ...

    def write(self, path: Path, text: str) -> None: ...

    def remove(self, path: Path) -> None: ...

    def slack(self, instance: Path, channel: str, text: str) -> Completed: ...

    def slack_ready(self, instance: Path) -> bool: ...


class RealEffects:
    def run(
        self, tool: Tool, args: Sequence[str], cwd: Path | None = None
    ) -> Completed:
        if tool not in get_args(Tool):
            raise ValueError(
                f"effects: the core runs only {', '.join(get_args(Tool))}, not {tool}"
            )
        if tool == "gh" and list(args[:2]) != ["api", "graphql"]:
            raise ValueError(
                f"effects: the core runs gh only as gh api graphql, not gh {' '.join(args)}"
            )
        done = subprocess.run(
            [tool, *args], cwd=cwd, capture_output=True, text=True, check=False
        )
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

    def slack(self, instance: Path, channel: str, text: str) -> Completed:
        token = os.environ.get(SLACK_ENV) or self._slack_token(instance)
        if not token:
            return Completed(NO_CREDENTIAL, "", "no Slack credential on this machine")
        request = urllib.request.Request(
            SLACK_API,
            data=json.dumps({"channel": channel, "text": text}).encode("utf-8"),
            headers={
                "Authorization": f"Bearer {token}",
                "Content-Type": "application/json; charset=utf-8",
            },
        )
        try:
            with urllib.request.urlopen(request, timeout=10) as answer:
                doc = json.loads(answer.read())
        except OSError, ValueError:
            return Completed(1, "", "the Slack call failed")
        if isinstance(doc, dict) and doc.get("ok") is True:
            return Completed(0, "", "")
        why = doc.get("error") if isinstance(doc, dict) else None
        known = isinstance(why, str) and SLACK_ERROR.fullmatch(why) and token not in why
        return Completed(
            1, "", f"Slack answered {why}" if known else "Slack answered not ok"
        )

    def slack_ready(self, instance: Path) -> bool:
        return bool(os.environ.get(SLACK_ENV) or self._slack_token(instance))

    def _slack_token(self, instance: Path) -> str:
        try:
            doc = json.loads(self.read(instance / SLACK_LOCAL) or "null")
        except OSError, ValueError:
            return ""
        token = doc.get(SLACK_KEY) if isinstance(doc, dict) else None
        return token if isinstance(token, str) else ""


@dataclass(frozen=True)
class Call:
    op: Literal["run", "read", "append", "write", "remove", "slack", "slack_ready"]
    args: tuple[str, ...]
    result: Completed | str | None


@dataclass
class Recording:
    inner: Effects
    tape: list[Call] = field(default_factory=list)

    def run(
        self, tool: Tool, args: Sequence[str], cwd: Path | None = None
    ) -> Completed:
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

    def slack(self, instance: Path, channel: str, text: str) -> Completed:
        done = self.inner.slack(instance, channel, text)
        self.tape.append(Call("slack", (str(instance), channel, text), done))
        return done

    def slack_ready(self, instance: Path) -> bool:
        ready = self.inner.slack_ready(instance)
        self.tape.append(
            Call("slack_ready", (str(instance),), "yes" if ready else "no")
        )
        return ready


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
            raise ReplayMismatch(
                f"call {self.at}: tape has {call.op} {call.args}, got {op} {args}"
            )
        self.at += 1
        return call

    @property
    def done(self) -> bool:
        return self.at == len(self.tape)

    def run(
        self, tool: Tool, args: Sequence[str], cwd: Path | None = None
    ) -> Completed:
        result = self._next("run", (tool, str(cwd or ""), *args)).result
        if not isinstance(result, Completed):
            raise ReplayMismatch(
                f"call {self.at - 1}: a run holds no completed process"
            )
        return result

    def read(self, path: Path) -> str | None:
        result = self._next("read", (str(path),)).result
        if isinstance(result, Completed):
            raise ReplayMismatch(
                f"call {self.at - 1}: a read holds a completed process"
            )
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

    def slack(self, instance: Path, channel: str, text: str) -> Completed:
        result = self._next("slack", (str(instance), channel, text)).result
        if not isinstance(result, Completed):
            raise ReplayMismatch(
                f"call {self.at - 1}: a Slack post holds no completed call"
            )
        return result

    def slack_ready(self, instance: Path) -> bool:
        return self._next("slack_ready", (str(instance),)).result == "yes"
