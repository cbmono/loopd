"""Task documents and their frontmatter, read as the bash readers read them, and the lifecycle."""

import hashlib
import json
import re
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Literal

from effects import Effects

FENCE = "---"
KEY = re.compile(r"([A-Za-z_][A-Za-z0-9_-]*):(.*)")
ITEM = re.compile(r"[ \t]*-([ \t]|$)")
Shape = Literal["ok", "unopened", "unclosed", "empty", "body"]

# --- the lifecycle: plugin/seed/SCHEMA.md "Task lifecycle", its table ---
STATUSES: Mapping[str, str] = {
    "draft": "Human or PM",
    "ready": "Human — or the loop where delegated",
    "in-progress": "PM (on dispatch) / role agent",
    "in-review": "Role agent",
    "blocked": "Anyone",
    "cancelled": "Human / PM",
    "done": "PM (reflects merge) / Human",
}
ACTIVE = ("ready", "in-progress", "in-review")
TERMINAL = ("done", "cancelled")
TRANSITIONS: frozenset[tuple[str, str]] = frozenset(
    {
        ("ready", "in-progress"),
        ("in-progress", "in-review"),
        ("in-review", "in-progress"),
        ("in-review", "done"),
        ("ready", "done"),
        ("in-progress", "done"),
        *((s, "blocked") for s in ACTIVE),
        *(("blocked", s) for s in ACTIVE[1:]),
        *((s, "cancelled") for s in STATUSES if s not in TERMINAL),
    }
)


@dataclass(frozen=True)
class Field:
    raw: str
    tail: tuple[str, ...]
    items: tuple[str, ...]


@dataclass(frozen=True)
class Document:
    shape: Shape
    head: tuple[str, ...]
    body: tuple[str, ...]
    fields: Mapping[str, Field]
    newline: bool = True


def lines(text: str) -> list[str]:
    out = text.split("\n")
    return out[:-1] if out[-1] == "" else out


def quoted(text: str, at: int) -> tuple[str, int, bool]:
    mark, buf, i = text[at], [], at + 1
    while i < len(text):
        c = text[i]
        if mark == '"' and c == "\\" and i + 1 < len(text):
            buf.append(text[i + 1])
            i += 2
            continue
        if c == mark:
            if mark == "'" and text[i + 1 : i + 2] == "'":
                buf.append("'")
                i += 2
                continue
            return "".join(buf), i + 1, True
        buf.append(c)
        i += 1
    return "".join(buf), i, False


def flow(text: str) -> tuple[str, ...]:
    items: list[str] = []
    word: list[str] = []
    i = text.index("[") + 1
    while i < len(text):
        c = text[i]
        if c in "\"'" and not "".join(word).strip():
            value, i, _ = quoted(text, i)
            items.append(value)
            word = []
            continue
        if c in ",]":
            if "".join(word).strip():
                items.append("".join(word).strip())
            word = []
            if c == "]":
                break
        else:
            word.append(c)
        i += 1
    return tuple(items)


def block(tail: Sequence[str]) -> tuple[str, ...]:
    items: list[str] = []
    for line in tail:
        if not line.strip():
            continue
        if not ITEM.match(line):
            break
        text = line.lstrip(" \t")[1:].lstrip(" \t")
        if text[:1] in ("'", '"'):
            items.append(quoted(text, 0)[0])
            continue
        text = re.sub(r"[ \t]+#.*$", "", text).strip(" \t")
        if text:
            items.append(text)
    return tuple(items)


def field(raw: str, tail: tuple[str, ...]) -> Field:
    if raw.startswith("["):
        return Field(raw, tail, flow("\n".join((raw, *tail))))
    if raw.strip(" \t") == "" or raw.startswith("#"):
        return Field(raw, tail, block(tail))
    return Field(raw, tail, ())


def fields(head: Sequence[str]) -> dict[str, Field]:
    out: dict[str, Field] = {}
    for n, line in enumerate(head):
        hit = KEY.match(line)
        if hit is None or hit.group(1) in out:
            continue
        end = n + 1
        while end < len(head) and (head[end] == "" or head[end][0] in " \t-"):
            end += 1
        out[hit.group(1)] = field(hit.group(2).lstrip(" \t"), tuple(head[n + 1 : end]))
    return out


def parse(text: str) -> Document:
    ls = lines(text)
    eol = text.endswith("\n") or not text
    if not ls:
        return Document("empty", (), (), {})
    if ls[0] != FENCE:
        return Document("unopened", (), tuple(ls), {}, eol)
    close = next((i for i in range(1, len(ls)) if ls[i] == FENCE), None)
    if close is None:
        return Document("unclosed", tuple(ls[1:]), (), fields(ls[1:]), eol)
    return Document(
        "ok", tuple(ls[1:close]), tuple(ls[close + 1 :]), fields(ls[1:close]), eol
    )


def parse_head(text: str) -> Document:
    ls = lines(text)
    return Document("body", tuple(ls), (), fields(ls))


def dump(name: str, doc: Document) -> str:
    out = [f"@ {name}", f"s {doc.shape}", *([] if doc.newline else ["e no"])]
    out += [f"h {line}" for line in doc.head]
    out += [f"b {line}" for line in doc.body]
    for key, f in doc.fields.items():
        out.append(f"f {key}\t{f.raw}")
        out += [f"c {key}\t{line}" for line in f.tail]
        out += [f"i {key}\t{item}" for item in f.items]
    return "".join(line + "\n" for line in out)


def dump_all(fx: Effects, args: Sequence[str]) -> tuple[int, str]:
    out: list[str] = []
    seen: dict[tuple[str, str], Document] = {}
    for arg in args:
        kind, _, path = arg.partition(":")
        text = fx.read(Path(path))
        if kind not in ("file", "text") or text is None:
            return 2, ""
        if (kind, text) not in seen:
            seen[kind, text] = parse(text) if kind == "file" else parse_head(text)
        out.append(dump(path, seen[kind, text]))
    return 0, "".join(out)


# --- state.json: the task state task-009's planner reads ---
STATE = Path(".loopd/.core/state.json")
TASKS = "projects/*/tasks/*.md"


def git(fx: Effects, instance: Path, *args: str) -> str | None:
    done = fx.run("git", ["-C", str(instance), *args])
    return done.out if done.code == 0 else None


def task_state(path: str, doc: Document) -> dict[str, object]:
    status = doc.fields.get("status")
    return {
        "path": path,
        "shape": doc.shape,
        "status": status.raw.strip(" \t") if status else None,
        "fields": {k: f.raw.rstrip(" \t") for k, f in doc.fields.items()},
        "lists": {k: list(f.items) for k, f in doc.fields.items() if f.items},
    }


def export(fx: Effects, instance: Path) -> tuple[int, str]:
    head = git(fx, instance, "rev-parse", "HEAD")
    listed = git(fx, instance, "ls-files", "-co", "--exclude-standard", "--", TASKS)
    dirty = git(
        fx,
        instance,
        "status",
        "--porcelain",
        "-z",
        "--untracked-files=all",
        "--",
        TASKS,
    )
    if head is None or listed is None or dirty is None:
        return 2, ""
    texts = {p: fx.read(instance / p) for p in sorted(set(listed.split("\n")) - {""})}
    changed = sorted({entry[3:] for entry in dirty.split("\0") if len(entry) > 3})
    key = {
        "head": head.strip(),
        "dirty": [
            [p, hashlib.sha256((texts.get(p) or "").encode("utf-8")).hexdigest()]
            for p in changed
        ],
    }
    target = instance / STATE
    old = fx.read(target)
    try:
        if old is not None and json.loads(old).get("key") == key:
            return 0, f"{target}\n"
    except ValueError, AttributeError:
        pass
    tasks = [task_state(p, parse(t)) for p, t in texts.items() if t is not None]
    if fx.read(target.parent / ".gitignore") is None:
        fx.write(target.parent / ".gitignore", "*\n")
    fx.write(
        target, json.dumps({"version": 1, "key": key, "tasks": tasks}, indent=1) + "\n"
    )
    return 0, f"{target}\n"
