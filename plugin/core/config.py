"""resolve-config.sh's raw answer, no defaults applied. The key list is config.schema.json."""

import json
from collections.abc import Sequence
from pathlib import Path
from typing import Literal

from effects import Effects

LAYERS = (("tracked", "instance.config.json"), ("local", "instance.config.local.json"))
HELP = """# resolve-config.sh — the ONE implementation of the two-file config precedence.
#
#   Usage: resolve-config.sh [--instance DIR] <key> [<entry>]
#          resolve-config.sh [--instance DIR] --source <key> [<entry>]
#          resolve-config.sh [--instance DIR] --json <key> [<entry>]
#          resolve-config.sh [--instance DIR] --dump
"""

Mode = Literal["value", "source", "json", "dump"]
Source = str | dict[str, str]


def load(fx: Effects, path: Path) -> object:
    try:
        text = fx.read(path)
        return None if text is None else json.loads(text)
    except OSError, ValueError:
        return None


def layered(fx: Effects, instance: Path) -> tuple[dict[str, object], dict[str, Source]]:
    cfg: dict[str, object] = {}
    src: dict[str, Source] = {}
    for origin, name in LAYERS:
        layer = load(fx, instance / name)
        if not isinstance(layer, dict):
            continue
        for k, v in layer.items():
            old = cfg.get(k)
            if isinstance(v, dict) and isinstance(old, dict):
                cfg[k] = {**old, **v}
                was = src.get(k)
                src[k] = {**(was if isinstance(was, dict) else {}), **dict.fromkeys(v, origin)}
            else:
                cfg[k] = v
                src[k] = dict.fromkeys(v, origin) if isinstance(v, dict) else origin
    return cfg, src


def render(v: object) -> str:
    if isinstance(v, str):
        return v
    if v is True:
        return "true"
    if v is False:
        return "false"
    if isinstance(v, (int, float)):
        return json.dumps(v)
    return json.dumps(v, separators=(",", ":"))


def flat(s: str) -> str:
    return " ".join(s.split())


def dump(cfg: dict[str, object], src: dict[str, Source]) -> str:
    out = []
    for k in sorted(cfg):
        v = cfg[k]
        where = src.get(k, "")
        if isinstance(v, dict):
            for ek in sorted(v):
                if v[ek] is None:
                    continue
                leaf = where[ek] if isinstance(where, dict) else where
                out.append(f"{leaf}\t{k}\t{ek}\t{flat(render(v[ek]))}")
        elif v is not None:
            out.append(f"{where}\t{k}\t\t{flat(render(v))}")
    return "".join(line + "\n" for line in out)


def resolve(fx: Effects, instance: Path, args: Sequence[str]) -> tuple[int, str]:
    mode: Mode = "value"
    words: list[str] = []
    rest = list(args)
    while rest:
        arg = rest.pop(0)
        if arg == "--instance":
            if not rest:
                return (2, "")
            instance = Path(rest.pop(0))
        elif arg in ("--source", "--json", "--dump"):
            mode = "source" if arg == "--source" else "json" if arg == "--json" else "dump"
        elif arg in ("-h", "--help"):
            return (0, HELP)
        elif arg.startswith("-") or len(words) == 2:
            return (2, "")
        else:
            words.append(arg)
    if (mode == "dump") != (not words):
        return (2, "")
    cfg, src = layered(fx, instance)
    if mode == "dump":
        return (0, dump(cfg, src))
    key, entry = words[0], words[1] if len(words) > 1 else ""
    if cfg.get(key) is None:
        return (1, "")
    val = cfg[key]
    where = src.get(key, "")
    if entry:
        if not isinstance(val, dict) or val.get(entry) is None:
            return (1, "")
        where = where[entry] if isinstance(where, dict) else where
        val = val[entry]
    elif isinstance(where, dict):
        where = "merged"
    if mode == "source":
        return (0, f"{where}\t{flat(render(val))}\n")
    if mode == "json":
        return (0, json.dumps(val, separators=(",", ":")) + "\n")
    return (0, render(val) + "\n")
