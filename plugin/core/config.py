"""resolve-config.sh's raw answer, no defaults applied, and the reviewer registry: the tracked
`reviewers` entry as resolve-reviewer.sh --configured answers it, its order `mode`, whether each
listed reviewer's trigger can run here, the next reviewer `first` mode asks, the bundle-wide
`requiredReviewers`, and whether CodeRabbit is off for a repo (`coderabbitUntil`, a `reviewers`
entry's `coderabbit`). The key list is config.schema.json."""

import json
import re
import string
from collections.abc import Callable, Sequence
from datetime import UTC, date, datetime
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

SCHEMA = Path(__file__).resolve().parent / "config.schema.json"
FILES = {"tracked": LAYERS[:1], "local": LAYERS[1:], "either": LAYERS}
REPO = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+")
LOGIN = re.compile(r"[A-Za-z0-9\u017f\u212a-]+(\[[Bb][Oo][Tt]\])?")
REQUIRED = re.compile(r"[A-Za-z0-9-]+(\[[Bb][Oo][Tt]\])?")
TRIGGER = re.compile(r"@[A-Za-z0-9-]+(\[bot\])?( [^\x00-\x1f\x7f-\x9f]{1,200})?")
SLACK = re.compile(r"slack:(#[a-z0-9][a-z0-9._-]{0,79})")
SECRET = frozenset({"slackToken"})
MASK = "***"
DATE = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
LOWER = str.maketrans(string.ascii_uppercase, string.ascii_lowercase)
QA = "qa\tqa-reviewer\t-\n"
MODES = ("all", "first")
STATE = re.compile(r"([A-Za-z0-9-]+):([0-8]):(no|yes|expired|spent|unrunnable)")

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
                src[k] = {
                    **(was if isinstance(was, dict) else {}),
                    **dict.fromkeys(v, origin),
                }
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
                out.append(
                    f"{leaf}\t{k}\t{ek}\t{MASK if k in SECRET else flat(render(v[ek]))}"
                )
        elif v is not None:
            out.append(f"{where}\t{k}\t\t{MASK if k in SECRET else flat(render(v))}")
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
            mode = (
                "source" if arg == "--source" else "json" if arg == "--json" else "dump"
            )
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
    if key in SECRET:
        val = MASK
    if mode == "source":
        return (0, f"{where}\t{flat(render(val))}\n")
    if mode == "json":
        return (0, json.dumps(val, separators=(",", ":")) + "\n")
    return (0, render(val) + "\n")


def files(fx: Effects, key: str) -> tuple[tuple[str, str], ...]:
    schema = load(fx, SCHEMA)
    keys = schema.get("keys") if isinstance(schema, dict) else None
    spec = keys.get(key) if isinstance(keys, dict) else None
    where = spec.get("file") if isinstance(spec, dict) else None
    return FILES.get(where, ()) if isinstance(where, str) else ()


def tracked(fx: Effects, instance: Path, key: str) -> dict[str, object] | None:
    layers = files(fx, key)
    if len(layers) != 1:
        return None
    try:
        text = fx.read(instance / layers[0][1])
        doc = None if text is None else json.loads(text.removeprefix("\ufeff"))
    except OSError, ValueError:
        return None
    return doc if isinstance(doc, dict) else None


def entry_of(fx: Effects, instance: Path, repo: str) -> tuple[int, object]:
    doc = tracked(fx, instance, "reviewers")
    if doc is None:
        return (2, None)
    table = {} if doc.get("reviewers") is None else doc["reviewers"]
    if not isinstance(table, dict):
        return (2, None)
    want = repo.translate(LOWER)
    found = [
        v for k, v in table.items() if v is not None and k.translate(LOWER) == want
    ]
    if not found:
        return (1, None)
    if len(found) > 1:
        return (2, None)
    return (0, found[0])


def configured(fx: Effects, instance: Path, repo: str) -> tuple[int, str]:
    if not any(REPO.fullmatch(line) for line in repo.split("\n")):
        return (4, "")
    code, entry = entry_of(fx, instance, repo)
    if code:
        return (code, "")
    if entry == "qa":
        return (0, QA)
    if isinstance(entry, list):
        return listed(entry)
    if not isinstance(entry, dict):
        return (2, "")
    flag = entry.get("coderabbit")
    if flag is not None and not isinstance(flag, bool):
        return (2, "")
    if "reviewers" in entry:
        mode = entry.get("mode", "all")
        items = entry["reviewers"]
        if not entry.keys() <= {"coderabbit", "reviewers", "mode"} or mode not in MODES:
            return (2, "")
        if "mode" in entry and isinstance(items, list) and len(items) < 2:
            return (2, "")
        return listed(items)
    if "mode" in entry:
        return (2, "")
    if flag is not None and entry.keys() <= {"coderabbit"}:
        return (0, QA) if flag is False else (1, "")
    row = one(entry)
    return (0, row) if row else (2, "")


def one(item: object) -> str:
    if not isinstance(item, dict):
        return ""
    login = item.get("login")
    trigger = item.get("trigger")
    wait = item.get("waitMinutes")
    rounds = item.get("rounds")
    if not isinstance(login, str) or not LOGIN.fullmatch(login):
        return ""
    if not isinstance(trigger, str) or not (
        TRIGGER.fullmatch(trigger) or SLACK.fullmatch(trigger)
    ):
        return ""
    if not all(v is None or positive(v) for v in (wait, rounds)):
        return ""
    row = f"configured\t{login.translate(LOWER).removesuffix('[bot]')}\t{trigger}"
    if rounds is not None:
        return f"{row}\t{wait or '-'}\t{rounds}\n"
    return row + "\n" if wait is None else f"{row}\t{wait}\n"


def positive(v: object) -> bool:
    return isinstance(v, int) and not isinstance(v, bool) and v >= 1


def listed(items: object) -> tuple[int, str]:
    if not isinstance(items, list) or not items:
        return (2, "")
    rows = [
        one(item)
        if isinstance(item, dict) and not item.keys() & {"coderabbit", "mode"}
        else ""
        for item in items
    ]
    logins = [row.split("\t")[1] for row in rows if row]
    if len(logins) != len(items) or len(set(logins)) != len(logins):
        return (2, "")
    return (0, "".join(rows))


def required(fx: Effects, instance: Path, repo: str) -> tuple[int, str]:
    if repo and not REPO.fullmatch(repo):
        return (4, "")
    doc = tracked(fx, instance, "requiredReviewers")
    if doc is None:
        return (2, "")
    value = doc.get("requiredReviewers")
    if value is None or value == []:
        return (1, "")
    if repo and (code := shadowed(fx, instance, repo)):
        return (code, "")
    if not isinstance(value, list):
        return (2, "")
    names = [
        v.translate(LOWER)
        for v in value
        if isinstance(v, str) and REQUIRED.fullmatch(v)
    ]
    logins = [name.removesuffix("[bot]") for name in names]
    if len(logins) != len(value) or len(set(logins)) != len(logins):
        return (2, "")
    if repo:
        return (0, "".join(f"{login}\n" for login in logins))
    kinds = ["app" if name.endswith("[bot]") else "user" for name in names]
    return (
        0,
        "".join(
            f"{login}\t{kind}\n" for login, kind in zip(logins, kinds, strict=True)
        ),
    )


def shadowed(fx: Effects, instance: Path, repo: str) -> int:
    code, entry = entry_of(fx, instance, repo)
    if code:
        return 0 if code == 1 else code
    if configured(fx, instance, repo)[0] == 2:
        return 2
    return 0 if isinstance(entry, dict) and entry.keys() <= {"coderabbit"} else 1


def channels(fx: Effects, instance: Path, repo: str) -> list[str]:
    code, out = configured(fx, instance, repo)
    rows = [line.split("\t") for line in out.splitlines()] if code == 0 else []
    found = [SLACK.fullmatch(row[2]) for row in rows if len(row) > 2]
    return [m.group(1) for m in found if m]


def order(fx: Effects, instance: Path, repo: str) -> tuple[int, str]:
    code, _ = configured(fx, instance, repo)
    if code == 1:
        return (0, "all\n")
    if code:
        return (code, "")
    entry = entry_of(fx, instance, repo)[1]
    mode = entry.get("mode", "all") if isinstance(entry, dict) else "all"
    return (0, f"{mode}\n") if mode in MODES else (2, "")


def runnable(fx: Effects, instance: Path, repo: str) -> tuple[int, str]:
    code, out = configured(fx, instance, repo)
    if code:
        return (code, "")
    rows = [
        line.split("\t") for line in out.splitlines() if line.startswith("configured\t")
    ]
    ready = (
        fx.slack_ready(instance)
        if any(SLACK.fullmatch(row[2]) for row in rows)
        else True
    )
    return (
        0,
        "".join(
            f"{row[1]}\tno\tno Slack credential on this machine\n"
            if SLACK.fullmatch(row[2]) and not ready
            else f"{row[1]}\tyes\t-\n"
            for row in rows
        ),
    )


def first(states: Sequence[str]) -> tuple[int, str]:
    found = [STATE.fullmatch(s) for s in states]
    rows = [(m.group(1), m.group(2), m.group(3)) for m in found if m]
    if len(rows) != len(states) or len(rows) < 2:
        return (4, "")

    def named(word: str, keep: Callable[[str, str], bool]) -> str:
        hit = [login for login, rc, req in rows if keep(rc, req)]
        return f"{word}\t{' '.join(hit)}\n" if hit else ""

    for word, keep in (
        ("clear", lambda rc, req: rc == "0"),
        ("threads", lambda rc, req: rc == "6"),
        ("unread", lambda rc, req: rc == "2"),
        ("last-round", lambda rc, req: req == "spent"),
    ):
        if said := named(word, keep):
            return (0, said)
    for login, rc, req in rows:
        if rc == "5" or req in ("expired", "unrunnable"):
            continue
        return (0, f"{'wait' if rc == '1' or req == 'yes' else 'ask'}\t{login}\n")
    return (0, named("gone", lambda rc, req: True))


def until(value: object) -> date | None:
    if not isinstance(value, str) or not DATE.fullmatch(value):
        return None
    try:
        return date.fromisoformat(value)
    except ValueError:
        return None


def coderabbit(fx: Effects, instance: Path, repo: str, today: date) -> tuple[int, str]:
    if repo:
        if not REPO.fullmatch(repo):
            return (4, "")
        code, entry = entry_of(fx, instance, repo)
        if code == 2 or (code == 0 and configured(fx, instance, repo)[0] == 2):
            return (2, "")
        flag = entry.get("coderabbit") if isinstance(entry, dict) else None
        if isinstance(flag, bool):
            return (0, f"{'on' if flag else 'off'}\treviewers entry\n")
    doc = tracked(fx, instance, "coderabbitUntil")
    if doc is None:
        return (2, "")
    value = doc.get("coderabbitUntil")
    if value is None:
        return (0, "on\t-\n")
    day = until(value)
    if day is None:
        return (0, "on\tcoderabbitUntil malformed\n")
    return (
        0,
        f"{'off' if today >= day else 'on'}\tcoderabbitUntil {day.isoformat()}\n",
    )


def reviewer(fx: Effects, instance: Path, args: Sequence[str]) -> tuple[int, str]:
    flags = {"--configured": False, "--each": False, "--coderabbit": False}
    flags |= {"--mode": False, "--runnable": False, "--required": False}
    repos: list[str] = []
    today = datetime.now(UTC).date()
    rest = list(args)
    while rest:
        arg = rest.pop(0)
        if arg in ("--instance", "--today"):
            if not rest:
                return (4, "")
            value = rest.pop(0)
            if arg == "--instance":
                instance = Path(value)
                continue
            day = until(value)
            if day is None:
                return (4, "")
            today = day
        elif arg == "--next":
            return first(rest) if not repos and not any(flags.values()) else (4, "")
        elif arg in flags:
            flags[arg] = True
        elif arg.startswith("-"):
            return (4, "")
        else:
            repos.append(arg)
    if flags["--coderabbit"]:
        if len(repos) > 1 or sum(flags.values()) != 1:
            return (4, "")
        return coderabbit(fx, instance, repos[0] if repos else "", today)
    if flags["--required"]:
        if len(repos) > 1 or sum(flags.values()) != 1:
            return (4, "")
        return required(fx, instance, repos[0] if repos else "")
    if flags["--mode"] or flags["--runnable"]:
        if len(repos) != 1 or sum(flags.values()) != 1:
            return (4, "")
        if not REPO.fullmatch(repos[0]):
            return (4, "")
        return (order if flags["--mode"] else runnable)(fx, instance, repos[0])
    if flags["--each"]:
        rows = [(repo, *configured(fx, instance, repo)) for repo in repos]
        return (
            0,
            "".join(
                f"{repo}\t{code}\t{out.rstrip('\n')}\n" for repo, code, out in rows
            ),
        )
    if any(repos[:-1]):
        return (4, "")
    repo = repos[-1] if repos else ""
    code, out = configured(fx, instance, repo)
    if flags["--configured"]:
        return (code, out)
    if REPO.fullmatch(repo):
        need, names = required(fx, instance, repo)
        if need != 1:
            return (
                need,
                "".join(f"required\t{name}\t-\n" for name in names.splitlines()),
            )
    if code != 1:
        return (code, out)
    code, out = coderabbit(fx, instance, repo, today)
    if code:
        return (code, "")
    return (0, QA) if out.startswith("off\t") else (1, "")
