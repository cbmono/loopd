"""loopd core. Run as a directory: <loopd-python> -I plugin/core <args>."""

import sys
from collections.abc import Sequence
from datetime import UTC, datetime
from pathlib import Path

from effects import RealEffects
from shadow import Request, batch, shadow
from verbs import SHADOW, VERBS, Result, load, refusal

USAGE = """usage: core --version
       core [--instance DIR] <verb> [arg...]
       core shadow --script NAME --log-dir DIR --bash-out FILE --bash-rc N
                   [--instance DIR] <verb> [arg...]
       core shadow --script NAME --log-dir DIR --batch VERB <capture>..."""
SHADOW_OPTIONS = {"script", "log-dir", "bash-out", "bash-rc"}


def options(argv: Sequence[str]) -> tuple[dict[str, str], list[str]]:
    opts: dict[str, str] = {}
    rest = list(argv)
    while len(rest) >= 2 and rest[0].startswith("--"):
        opts[rest[0][2:]] = rest[1]
        rest = rest[2:]
    return opts, rest


def main(argv: Sequence[str]) -> int:
    opts, rest = options(["version"] if list(argv) == ["--version"] else argv)
    shadowed = rest[:1] == [SHADOW]
    if shadowed:
        more, rest = options(rest[1:])
        opts |= more
    now = datetime.now(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")
    batched = shadowed and "batch" in opts
    if batched and (
        not opts.keys() >= {"script", "log-dir"} or opts["batch"] not in VERBS
    ):
        print(USAGE, file=sys.stderr)
        return 2
    if not batched and (
        not rest
        or rest[0].startswith("-")
        or (shadowed and not opts.keys() >= SHADOW_OPTIONS)
    ):
        print(USAGE, file=sys.stderr)
        return 2
    name, args = (opts["batch"], rest) if batched else (rest[0], rest[1:])
    fx = RealEffects()
    registry = load(fx)
    for verb in [SHADOW, name] if shadowed else [name]:
        why = refusal(registry, verb)
        if why is not None:
            print(f"core: {why}", file=sys.stderr)
            return 2
    if batched:
        captures = [Path(a) for a in args]
        return batch(fx, name, opts["script"], captures, Path(opts["log-dir"]), now)
    spec = VERBS.get(name)
    if spec is None:
        print(f"core: unknown verb: {name}", file=sys.stderr)
        return 2
    instance = Path(opts.get("instance", "."))
    stdin = sys.stdin.read() if spec.stdin else ""
    if not shadowed:
        result = spec.run(fx, instance, args, stdin)
        sys.stdout.write(result.out)
        return result.code
    bash_out = fx.read(Path(opts["bash-out"]))
    if bash_out is None or not opts["bash-rc"].isdecimal():
        print(USAGE, file=sys.stderr)
        return 2
    request = Request(
        verb=name,
        instance=instance,
        script=opts["script"],
        args=args,
        stdin=stdin,
        bash=Result(int(opts["bash-rc"]), bash_out),
        log_dir=Path(opts["log-dir"]),
        now=now,
    )
    return shadow(fx, VERBS, request)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
