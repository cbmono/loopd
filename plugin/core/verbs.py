"""The core verbs, and the registry every one of them must be in. Only a read-only verb may be
shadowed, and a human verb never runs here."""

import re
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Literal

import awaiting
import config
import forge
import owners
import slack
import state
from effects import Effects

PLUGIN = Path(__file__).resolve().parent.parent
REGISTRY = PLUGIN / "data" / "verbs.tsv"
SHADOW = "shadow"
HEADER = "verb\tclass\thook"
NAME = re.compile(r"[a-z][a-z0-9-]*")
HOOK = re.compile(r"-|[a-z][a-z0-9-]*\.sh")

Class = Literal["human", "agent"]


@dataclass(frozen=True)
class Row:
    cls: Class
    hook: str | None


def parse(text: str) -> dict[str, Row] | None:
    lines = text.split("\n")
    if lines[-1] == "":
        lines.pop()
    if not lines or lines[0] != HEADER:
        return None
    rows: dict[str, Row] = {}
    for line in lines[1:]:
        fields = line.split("\t")
        if len(fields) != 3:
            return None
        verb, cls, hook = fields
        if not NAME.fullmatch(verb) or verb in rows or not HOOK.fullmatch(hook):
            return None
        if cls == "agent" and hook == "-":
            rows[verb] = Row("agent", None)
        elif cls == "human":
            rows[verb] = Row("human", None if hook == "-" else hook)
        else:
            return None
    return rows


def load(fx: Effects) -> dict[str, Row] | None:
    try:
        text = fx.read(REGISTRY)
    except OSError, UnicodeDecodeError:
        return None
    return None if text is None else parse(text)


def refusal(registry: Mapping[str, Row] | None, name: str) -> str | None:
    if registry is None:
        return f"the verb registry {REGISTRY} is missing or unparseable"
    row = registry.get(name)
    if row is None:
        return f"{name} is not in the verb registry"
    if row.cls == "human":
        return f"{name} is a human verb, never run by the core"
    return None


@dataclass(frozen=True)
class Result:
    code: int
    out: str


@dataclass(frozen=True)
class Verb:
    read_only: bool
    run: Callable[[Effects, Path, Sequence[str], str], Result]
    stdin: bool = False


def version(fx: Effects, instance: Path, args: Sequence[str], stdin: str) -> Result:
    text = fx.read(PLUGIN / "VERSION")
    if text is None:
        return Result(1, "")
    return Result(0, text.strip() + "\n")


def resolve_config(
    fx: Effects, instance: Path, args: Sequence[str], stdin: str
) -> Result:
    return Result(*config.resolve(fx, instance, args))


def reviewer(fx: Effects, instance: Path, args: Sequence[str], stdin: str) -> Result:
    return Result(*config.reviewer(fx, instance, args))


def forge_verb(fx: Effects, instance: Path, args: Sequence[str], stdin: str) -> Result:
    if args[:1] != ["lines"]:
        return Result(2, "")
    return Result(*forge.lines(fx, instance, args[1:]))


def slack_verb(fx: Effects, instance: Path, args: Sequence[str], stdin: str) -> Result:
    return Result(*slack.run(fx, instance, args))


def read_state(fx: Effects, instance: Path, args: Sequence[str], stdin: str) -> Result:
    return Result(*state.dump_all(fx, args))


def render(fx: Effects, instance: Path, args: Sequence[str], stdin: str) -> Result:
    registry = load(fx) or {}
    return Result(*awaiting.run(fx, instance, args, {*awaiting.REPLY_VERBS, *registry}))


def export(fx: Effects, instance: Path, args: Sequence[str], stdin: str) -> Result:
    return Result(*state.export(fx, instance))


def criteria_owners(
    fx: Effects, instance: Path, args: Sequence[str], stdin: str
) -> Result:
    return Result(*owners.run(fx, args))


VERBS: dict[str, Verb] = {
    "version": Verb(read_only=True, run=version),
    "config": Verb(read_only=True, run=resolve_config),
    "reviewer": Verb(read_only=True, run=reviewer),
    "forge": Verb(read_only=True, run=forge_verb),
    "state": Verb(read_only=True, run=read_state),
    "render": Verb(read_only=True, run=render),
    "criteria-owners": Verb(read_only=True, run=criteria_owners),
    "export": Verb(read_only=False, run=export),
    "slack": Verb(read_only=False, run=slack_verb),
}
