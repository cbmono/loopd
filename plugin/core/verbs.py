"""The registry of core verbs. Only a read-only verb may be shadowed."""

from collections.abc import Callable, Sequence
from dataclasses import dataclass
from pathlib import Path

import config
from effects import Effects

PLUGIN = Path(__file__).resolve().parent.parent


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


def resolve_config(fx: Effects, instance: Path, args: Sequence[str], stdin: str) -> Result:
    return Result(*config.resolve(fx, instance, args))


VERBS: dict[str, Verb] = {
    "version": Verb(read_only=True, run=version),
    "config": Verb(read_only=True, run=resolve_config),
}
