"""The shadow run: a read-only verb, or a batch of adapter calls, against the bash answer."""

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
    payload = json.dumps(
        {"argv": list(args), "stdin": stdin, "files": files}, sort_keys=True
    )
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


@dataclass(frozen=True)
class Outcome:
    script: str
    key: str
    hash: str
    bash: Result
    core: Result


def record(
    fx: Effects, log_dir: Path, verb: str, now: str, outcomes: Sequence[Outcome]
) -> None:
    def lines(old: str) -> str:
        runs, div = counts(old, verb)
        out = [] if old.endswith("\n") or not old else [""]
        diverged = [o for o in outcomes if o.core != o.bash]
        for o in diverged:
            out.append(
                dump(
                    {
                        "k": "div",
                        "verb": verb,
                        "t": now,
                        "hash": o.hash,
                        "script": o.script,
                        "key": o.key,
                        "bash": {"rc": o.bash.code, "out": clip(o.bash.out)},
                        "core": {"rc": o.core.code, "out": clip(o.core.out)},
                    }
                )
            )
        out.append(
            dump(
                {
                    "k": "run",
                    "verb": verb,
                    "t": now,
                    "runs": runs + len(outcomes),
                    "div": div + len(diverged),
                }
            )
        )
        return "".join(line + "\n" for line in out)

    fx.append(log_dir / f"{now[:10]}.jsonl", lines)


def shadow(fx: Effects, verbs: Mapping[str, Verb], req: Request) -> int:
    spec = verbs.get(req.verb)
    if spec is None or not spec.read_only:
        return 2
    tape = Recording(fx)
    try:
        core = spec.run(tape, req.instance, req.args, req.stdin)
    except Exception as exc:
        core = Result(CRASHED, f"{type(exc).__name__}: {exc}")
    digest = input_hash(req.args, req.stdin, tape.tape)
    outcome = Outcome(req.script, " ".join(req.args), digest, req.bash, core)
    record(fx, req.log_dir, req.verb, req.now, [outcome])
    return 0


def captured(fx: Effects, script: str, meta: Path) -> Outcome | None:
    head = fx.read(meta)
    parts = [fx.read(Path(f"{meta}.{ext}")) for ext in ("in", "out", "core", "crc")]
    if head is None or None in parts:
        return None
    doc, out, core, crc = (p or "" for p in parts)
    fields = head.split("\n")[:-1]
    if len(fields) < 3 or not fields[2].isdecimal() or not crc.strip().isdecimal():
        return None
    argv = [fields[0], *fields[3:]]
    tape = [Call("read", (fields[1],), doc)]
    return Outcome(
        script,
        " ".join(argv),
        input_hash(argv, "", tape),
        Result(int(fields[2]), out),
        Result(int(crc.strip()), core),
    )


def batch(
    fx: Effects, verb: str, script: str, metas: Sequence[Path], log_dir: Path, now: str
) -> int:
    outcomes = [o for o in (captured(fx, script, m) for m in metas) if o is not None]
    if outcomes:
        record(fx, log_dir, verb, now, outcomes)
    return 0
