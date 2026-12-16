"""AWAITING.json: the typed Needs-you rows, their schema check and the one render function.
The render is pure of the document: it reads no file, no forge and no clock."""

import json
import re
from collections.abc import Collection, Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path

from effects import Effects

PAGE = Path(".loopd/AWAITING.json")
SCHEMA = Path(__file__).with_name("awaiting.schema.json")
HEADING = "\u2139\ufe0f **Needs you:**"
NOTHING = "Nothing needs you.\n"
OPTIONAL = "Optional ({}):"
ALL_AT_ONCE = "All items at once, with the recommendations: "
REPLY_VERBS = ("ok", "appr", "ans", "q", "prom", "prm", "mrg", "cncl", "del")
INVALID = 3
ABSENT = 4

TYPES: dict[str, type] = {"object": dict, "array": list, "string": str, "integer": int}
HEAD = re.compile(r"\S+ \*\*[a-z]+\*\* — \[(?:\\.|[^\]\\])*\]\([^)\s]*\) · ")
WARNED = re.compile(
    r"^  > warning: |recommend(?:ed)?: (wait|don.?t|do not)", re.I | re.M
)
MARKED = re.compile(
    r"^(unverified|stale|no design yet) |(?<![^\W\d_])wait(?![^\W\d_])", re.I | re.M
)
ESCAPED = re.compile(r"([\\`*_\[\]()<>|~!#])")
DECISION = re.compile(r"D\d+:")
FOLDED = ("merge", "held")
PULL = re.compile(r"https://github\.com/[\w.-]+/([\w.-]+)/pull/(\d+)")
LINKED = re.compile(
    r"(?P<url>https?://[^\s<>]+)"
    r"|(?<![\w./#@-])(?:(?P<own>[A-Za-z0-9][\w.-]*)/)?(?P<repo>[A-Za-z][\w.-]*)#(?P<n>\d+)\b"
    r"|\bPR #?(?P<pr>\d+)\b"
    r"|(?<![\w./#@-])#(?P<bare>\d+)\b"
    r"|\b(?P<verb>run(?: rerun| view| watch)?) (?P<run>\d{6,})\b"
)
OWN_COMMAND = re.compile(r"\bgh |;|\bthen\b")
REPO_FLAG = re.compile(r"(?:-R|--repo)[ =]([\w.-]+/[\w.-]+)")
CAP = 400


@dataclass(frozen=True)
class Handoff:
    sentence: str
    text: str
    file: str
    question: str
    repo: str
    owner: str
    known: tuple[str, ...]
    prs: tuple[str, ...]


@dataclass(frozen=True)
class Row:
    id: int
    verb: str
    text: str
    task: str | None = None
    kind: str | None = None
    recommendation: str | None = None
    reply: str | None = None
    command: str | None = None
    note: str | None = None
    deferred: bool = False
    link: str | None = None
    hash: str | None = None
    handoff: Handoff | None = None
    optional: bool = False
    hidden: bool = False


def check(value: object, schema: Mapping[str, object], where: str) -> list[str]:
    kind = schema.get("type")
    if isinstance(kind, str) and (
        not isinstance(value, TYPES[kind])
        or (kind == "integer" and isinstance(value, bool))
    ):
        return [f"{where} is not of type {kind}"]
    errors: list[str] = []
    low = schema.get("minLength")
    if isinstance(value, str) and isinstance(low, int) and len(value) < low:
        errors.append(f"{where} is empty")
    least = schema.get("minimum")
    if isinstance(value, int) and isinstance(least, int) and value < least:
        errors.append(f"{where} is below {least}")
    required = schema.get("required")
    props = schema.get("properties")
    if isinstance(value, dict):
        if isinstance(required, list):
            errors += [f"{where} has no {key}" for key in required if key not in value]
        if isinstance(props, dict):
            for key, sub in props.items():
                if key in value and isinstance(sub, dict):
                    errors += check(value[key], sub, f"{where}.{key}")
    items = schema.get("items")
    if isinstance(value, list) and isinstance(items, dict):
        for i, item in enumerate(value):
            errors += check(item, items, f"{where}[{i}]")
    return errors


def validate(doc: object, schema: object) -> list[str]:
    if not isinstance(schema, dict):
        return ["the schema awaiting.schema.json is missing or unparseable"]
    return check(doc, schema, "AWAITING.json")


def text_of(raw: Mapping[str, object], key: str) -> str | None:
    value = raw.get(key)
    return value if isinstance(value, str) else None


def names(raw: Mapping[str, object], key: str) -> tuple[str, ...]:
    value = raw.get(key)
    return (
        tuple(v for v in value if isinstance(v, str)) if isinstance(value, list) else ()
    )


def handoff_of(raw: object) -> Handoff | None:
    if (
        not isinstance(raw, dict)
        or not text_of(raw, "sentence")
        or not text_of(raw, "text")
    ):
        return None
    return Handoff(
        sentence=text_of(raw, "sentence") or "",
        text=text_of(raw, "text") or "",
        file=text_of(raw, "file") or "",
        question=text_of(raw, "question") or "",
        repo=text_of(raw, "repo") or "",
        owner=text_of(raw, "owner") or "",
        known=names(raw, "known"),
        prs=names(raw, "prs"),
    )


def rows_of(doc: Mapping[str, object]) -> list[Row]:
    listed = doc.get("rows")
    rows: list[Row] = []
    for raw in listed if isinstance(listed, list) else []:
        rows.append(
            Row(
                id=raw["id"],
                verb=raw["verb"],
                text=raw["text"],
                task=text_of(raw, "task"),
                kind=text_of(raw, "kind"),
                recommendation=text_of(raw, "recommendation"),
                reply=text_of(raw, "reply"),
                command=text_of(raw, "command"),
                note=text_of(raw, "note"),
                deferred=raw.get("deferred") is True,
                link=text_of(raw, "link"),
                hash=text_of(raw, "hash"),
                handoff=handoff_of(raw.get("handoff")),
                optional=raw.get("optional") is True,
                hidden=raw.get("hidden") is True,
            )
        )
    return rows


def ranged(token: str, ids: Sequence[int]) -> str:
    nums = sorted(ids)
    out = [token]
    start = 0
    while start < len(nums):
        end = start
        while end + 1 < len(nums) and nums[end + 1] == nums[end] + 1:
            end += 1
        if end - start >= 2:
            out.append(f"{nums[start]}-{nums[end]}")
        else:
            out += [str(n) for n in nums[start : end + 1]]
        start = end + 1
    return " ".join(out)


def trailer(row: Row) -> str:
    first = row.text.split("\n", 1)[0]
    head = HEAD.match(first)
    return (first[head.end() :] if head else first).split(" · [design](", 1)[0]


def token(row: Row) -> str | None:
    """build-awaiting.sh's all_tok: the row's verb in the all-at-once line, or none."""
    if row.deferred or row.optional or row.hidden:
        return None
    judged = trailer(row) + (f"\n{row.note}" if row.note else "")
    if WARNED.search(judged):
        return None
    if row.verb in ("prom", "merge"):
        if MARKED.search(judged):
            return None
        return "prom" if row.verb == "prom" else "mrg"
    if row.verb == "review":
        return "ok" if DECISION.match(judged) and " · ok queued" not in judged else None
    if row.verb in ("answer", "grant") and row.recommendation is not None:
        return "ans"
    return None


def grouped(pairs: Sequence[tuple[str, int]]) -> dict[str, list[int]]:
    groups: dict[str, list[int]] = {}
    for name, row_id in pairs:
        groups.setdefault(name, []).append(row_id)
    return groups


def all_at_once(rows: Sequence[Row]) -> str | None:
    pairs = [(name, row.id) for row in rows if (name := token(row)) is not None]
    if len(pairs) < 2:
        return None
    return "; ".join(ranged(name, ids) for name, ids in grouped(pairs).items())


def escape(text: str) -> str:
    return ESCAPED.sub(r"\\\1", text)


def reply_shape(verbs: Collection[str]) -> re.Pattern[str]:
    names = "|".join(sorted((re.escape(v) for v in verbs), key=len, reverse=True))
    one = rf"(?:{names})(?: \d+(?:-\d+)?)+"
    shape = rf"{one}(?:; {one})*"
    return re.compile(rf"`{shape}`|(?<![\w./#@`-]){shape}(?![\w`-])(?! [^\W_])")


def linked(h: Handoff, text: str) -> str:
    owner = h.repo.split("/")[0] if h.repo else h.owner
    known = set(h.known) | ({h.repo.split("/")[1]} if h.repo else set())
    out: list[str] = []
    pos = 0
    for m in LINKED.finditer(text):
        out.append(escape(text[pos : m.start()]))
        pos = m.end()
        number = m["pr"] or m["bare"]
        if m["repo"] and (m["own"] or m["repo"] in known) and (m["own"] or owner):
            own = m["own"] or owner
            out.append(
                f"[{m['repo']}#{m['n']}](https://github.com/{own}/{m['repo']}/pull/{m['n']})"
            )
        elif number:
            urls = [u for u in h.prs if (p := PULL.fullmatch(u)) and p[2] == number]
            found = PULL.fullmatch(urls[0]) if len(urls) == 1 else None
            if found:
                out.append(
                    ("PR " if m["pr"] else "") + f"[{found[1]}#{number}]({urls[0]})"
                )
            else:
                out.append(escape(m[0]))
        elif m["run"]:
            flag = REPO_FLAG.search(OWN_COMMAND.split(text[m.end() :], maxsplit=1)[0])
            repo = flag[1] if flag else h.repo
            run = f"[{m['run']}](https://github.com/{repo}/actions/runs/{m['run']})"
            out.append(f"{escape(m['verb'])} {run if repo else m['run']}")
        else:
            out.append(escape(m[0]))
    out.append(escape(text[pos:]))
    return "".join(out)


def sentence(h: Handoff, verbs: Collection[str]) -> str:
    """A hand-off's row sentence: the agent's text escaped, a reply-token shape dropped, and
    only the links built here."""
    text = " ".join(reply_shape(verbs).sub("", h.text).split())
    tail = ""
    if len(text) > CAP:
        cut = text.rfind(" ", 0, CAP)
        text = text[: cut if cut > 0 else CAP]
        tail = f" … (truncated, full text: `{h.file}`)"
    then = f" · then answer {h.question} `done`" if h.question else ""
    return linked(h, text) + tail + then


def body(row: Row, verbs: Collection[str]) -> str:
    if row.handoff is None or row.handoff.sentence not in row.text:
        return row.text
    return row.text.replace(row.handoff.sentence, sentence(row.handoff, verbs), 1)


def lines_of(row: Row, verbs: Collection[str]) -> list[str]:
    reply = f" `{row.reply}`" if row.reply and not row.optional else ""
    note = None if row.verb in FOLDED else row.note
    return [f"- #{row.id} {body(row, verbs)}{reply}"] + [
        x for x in (row.command, note) if x
    ]


def render(rows: Sequence[Row], verbs: Collection[str]) -> tuple[int, str]:
    rows = [row for row in rows if not row.hidden]
    if not rows:
        return 1, NOTHING
    counted = [row for row in rows if not row.optional]
    optional = [row for row in rows if row.optional]
    out = [HEADING]
    for row in counted:
        out += lines_of(row, verbs)
    line = all_at_once(counted)
    if line is not None:
        out.append(f"{ALL_AT_ONCE}`{line}`")
    if optional:
        out.append(OPTIONAL.format(len(optional)))
        for row in optional:
            out += lines_of(row, verbs)
    return 0, "".join(f"{entry}\n" for entry in out)


def load(fx: Effects, path: Path) -> object:
    try:
        text = fx.read(path)
        return None if text is None else json.loads(text)
    except OSError, ValueError:
        return None


def run(
    fx: Effects, instance: Path, args: Sequence[str], verbs: Collection[str]
) -> tuple[int, str]:
    page = Path(args[0]) if args else instance / PAGE
    if fx.read(page) is None:
        return ABSENT, ""
    doc = load(fx, page)
    errors = validate(doc, load(fx, SCHEMA))
    if errors or not isinstance(doc, dict):
        return INVALID, "".join(f"awaiting: {e}\n" for e in errors)
    return render(rows_of(doc), verbs)
