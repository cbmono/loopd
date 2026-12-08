"""The shadow run: one read-only verb against the bash answer, counted in the day's record."""

import hashlib
import json
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path

from effects import Call, Effects, Recording
from verbs import Result, Verb

LIMIT = 2048
CRASHED = 70


@dataclass(frozen=True)
class Request:
    verb: str
    instance: Path
    script: str
    args: Sequence[str]
    stdin: str
    bash: Result
    log_dir: Path
    now: str


def dump(record: dict[str, object]) -> str:
    return json.dumps(record, separators=(",", ":"))


def clip(text: str) -> str:
    return text.encode("utf-8")[:LIMIT].decode("utf-8", errors="ignore")


def input_hash(args: Sequence[str], stdin: str, tape: Sequence[Call]) -> str:
    files = [[call.args[0], call.result] for call in tape if call.op == "read"]
    payload = json.dumps({"argv": list(args), "stdin": stdin, "files": files}, sort_keys=True)
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def counts(old: str, verb: str) -> tuple[int, int]:
    runs = div = 0
    for line in old.splitlines():
        try:
            rec = json.loads(line)
        except ValueError:
            continue
        if isinstance(rec, dict) and rec.get("k") == "run" and rec.get("verb") == verb:
            seen = (rec.get("runs"), rec.get("div"))
            if isinstance(seen[0], int) and isinstance(seen[1], int):
                runs, div = seen[0], seen[1]
    return runs, div


def shadow(fx: Effects, verbs: Mapping[str, Verb], req: Request) -> int:
    spec = verbs.get(req.verb)
    if spec is None or not spec.read_only:
        return 2
    tape = Recording(fx)
    try:
        core = spec.run(tape, req.instance, req.args, req.stdin)
    except Exception as exc:
        core = Result(CRASHED, f"{type(exc).__name__}: {exc}")
    diverged = core != req.bash

    def lines(old: str) -> str:
        runs, div = counts(old, req.verb)
        out = [] if old.endswith("\n") or not old else [""]
        if diverged:
            out.append(
                dump(
                    {
                        "k": "div",
                        "verb": req.verb,
                        "t": req.now,
                        "hash": input_hash(req.args, req.stdin, tape.tape),
                        "script": req.script,
                        "key": " ".join(req.args),
                        "bash": {"rc": req.bash.code, "out": clip(req.bash.out)},
                        "core": {"rc": core.code, "out": clip(core.out)},
                    }
                )
            )
        out.append(
            dump(
                {
                    "k": "run",
                    "verb": req.verb,
                    "t": req.now,
                    "runs": runs + 1,
                    "div": div + diverged,
                }
            )
        )
        return "".join(line + "\n" for line in out)

    fx.append(req.log_dir / f"{req.now[:10]}.jsonl", lines)
    return 0
