"""criteria-owners: each ✗ criterion of a task's merged PR bodies, and whether its owner exists.
The table rules are pr-body-clearance.sh's (render_body, table_scan, tally_line)."""

import re
from collections.abc import Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import forge
import state
from effects import Effects

CHK = "✓"
CRS = "✗"
SPACE = " \t\n\r\f\v"
FENCE_OPEN = re.compile(r"[ \t\n\r\f\v]{0,3}(`{3,}|~{3,})")
FENCE_CLOSE = re.compile(r"[ \t\n\r\f\v]{0,3}(`{3,}|~{3,})[ \t\n\r\f\v]*")
HEADING = re.compile(r"[ \t\n\r\f\v]{0,3}#{1,6}[ \t\n\r\f\v]+")
DELIM_CELL = re.compile(r":?-+:?")
TALLY = re.compile(r"([0-9]+)[ \t]*" + CHK + r"[ \t]*/[ \t]*([0-9]+)[ \t]*" + CRS)
TASK_ID = re.compile(r"task-([0-9]+)")
OWNER = re.compile(
    r"\btask-(?P<task>[0-9]+)"
    r"|\bslices?[ \t]+(?P<lo>[0-9]+)(?:[ \t]*[-\u2013\u2014][ \t]*(?P<hi>[0-9]+))?"
    r"|(?:(?<![\w&])#|\bPR[ \t]*#?)(?P<pr>[0-9]{1,6})(?![0-9])",
    re.IGNORECASE,
)
MAX_RANGE = 20
QUERY = "state body"
BAD_TALLY = ("noheading", "nottallied", "mismatch")


class Unreadable(ValueError):
    pass


@dataclass(frozen=True)
class Row:
    mark: str
    criterion: str
    rest: str


@dataclass
class Table:
    state: str = "none"
    rows: list[Row] = field(default_factory=list)
    tally: tuple[str, ...] = ()


def render(body: str) -> list[str]:
    out: list[str] = []
    fence = ""
    lines = body.replace("\r", "").split("\n")
    for line in lines[:-1] if lines[-1] == "" else lines:
        if not fence:
            hit = FENCE_OPEN.match(line)
            if hit:
                fence = hit.group(1)
                continue
            out.append(line)
            continue
        if FENCE_CLOSE.fullmatch(line):
            closer = re.sub(r"\s", "", line)
            if closer[0] == fence[0] and len(closer) >= len(fence):
                fence = ""
    return out


def nbytes(text: str) -> int:
    return len(text.encode("utf-8"))


def cells(line: str) -> list[str]:
    s = line.strip(SPACE).replace("\\|", "\x02")
    s = s.removeprefix("|").removesuffix("|")
    return [] if s == "" else s.split("|")


def cellcount(line: str) -> int:
    s = line.strip(SPACE).replace("\\|", "")
    s = s.removeprefix("|").removesuffix("|")
    return 0 if s == "" else len(s.split("|"))


def is_delim(line: str) -> bool:
    s = line.strip(SPACE)
    if "|" not in s:
        return False
    s = s.removeprefix("|").removesuffix("|")
    parts = [] if s == "" else s.split("|")
    return bool(parts) and all(DELIM_CELL.fullmatch(p.strip(SPACE)) for p in parts)


def has_mark(text: str) -> bool:
    return CHK in text or CRS in text


def bare(cell: str) -> str:
    return re.sub(r"[*_` ~]", "", cell)


def mark_only(cell: str) -> bool:
    t = bare(cell)
    return t != "" and has_mark(t) and nbytes(t) <= 3


def mark_of(cell: str) -> str:
    t = bare(cell)
    if t == "" or nbytes(t) > 3:
        return ""
    return "chk" if CHK in t else "crs" if CRS in t else ""


def row_mark(line: str) -> str:
    for cell in cells(line):
        m = mark_of(cell)
        if m:
            return m
    s = line.strip(SPACE)
    if CHK in s and CRS in s:
        return ""
    return "chk" if CHK in s else "crs" if CRS in s else ""


def split_row(line: str, mark: str) -> Row:
    parts = cells(line)
    crit = ""
    rest: list[str] = []
    for n, raw in enumerate(parts):
        c = raw.strip(SPACE).replace("\x02", "|")
        if c == "" or mark_only(c):
            continue
        if n < len(parts) - 1 and nbytes(c) > nbytes(crit):
            if crit:
                rest.append(crit)
            crit = c
        else:
            rest.append(c)
    return Row(mark, crit, " ".join(rest))


def heading(lines: Sequence[str], idx: int) -> str | None:
    for k in range(idx, -1, -1):
        if HEADING.match(lines[k]):
            h = re.sub(r"^[ \t\n\r\f\v]*#+[ \t\n\r\f\v]*", "", lines[k])
            return re.sub(r"[ \t\n\r\f\v]*#+[ \t\n\r\f\v]*$", "", h)
    return None


def excerpt(text: str) -> str:
    raw = bytes(b if 0x20 <= b <= 0x7E else 0x2E for b in text.encode("utf-8")).decode(
        "ascii"
    )
    return raw[:57] + "..." if len(raw) > 60 else raw


def scan(body: str) -> Table:
    lines = render(body)
    table = Table()
    head: str | None = None
    seen = False
    chk = crs = ambig = 0
    for i in range(1, len(lines)):
        top = lines[i - 1]
        if not is_delim(lines[i]) or "|" not in top or cellcount(top) < 2:
            continue
        if cellcount(top) != cellcount(lines[i]):
            continue
        count, marked, rows = 0, False, []
        for line in lines[i + 1 :]:
            if "|" not in line or line.strip(SPACE) == "":
                break
            count += 1
            if not has_mark(line):
                continue
            marked = True
            m = row_mark(line)
            chk, crs, ambig = chk + (m == "chk"), crs + (m == "crs"), ambig + (m == "")
            rows.append(split_row(line, m))
        if count < 1:
            continue
        table.state = "ok" if marked or table.state == "ok" else "unmarked"
        if marked and not seen:
            seen, head, table.rows = True, heading(lines, i - 2), rows
    if table.state == "ok":
        table.tally = tally(head, chk, crs, ambig)
    return table


def tally(head: str | None, chk: int, crs: int, ambig: int) -> tuple[str, ...]:
    if head is None:
        return ("noheading",)
    hit = TALLY.search(head)
    if hit is None:
        return ("nottallied", excerpt(head))
    claim_chk, claim_crs = int(hit.group(1)), int(hit.group(2))
    if (claim_chk, claim_crs) != (chk, crs):
        return (
            "mismatch",
            str(claim_chk),
            str(claim_crs),
            str(chk),
            str(crs),
            str(ambig),
        )
    rest = head[hit.end() :]
    if claim_crs > 0 and not re.search(r"[0-9A-Za-z]", rest):
        return ("unexplained", str(claim_crs), excerpt(head))
    why = re.sub(r"[^0-9A-Za-z.]+$", "", re.sub(r"^[^0-9A-Za-z]+", "", rest))
    return ("ok", str(claim_chk), str(claim_crs), why)


def tally_line(body: str) -> tuple[int, str]:
    table = scan(body)
    if table.state != "ok":
        return 1, "criteria: unknown (no criteria table in the PR body)\n"
    t = table.tally
    match t[0]:
        case "ok":
            why = excerpt(t[3]) or "no reason on the heading"
            return 0, "" if t[2] == "0" else f"{t[2]} {CRS} criteria: {why}\n"
        case "unexplained":
            return 1, f"{t[1]} {CRS} criteria: no reason on the heading\n"
        case "mismatch":
            return (
                1,
                f"criteria: unknown (the heading claims {t[2]} {CRS},"
                f" the table carries {t[4]} {CRS})\n",
            )
        case "noheading":
            return 1, "criteria: unknown (no heading over the criteria table)\n"
    return (
        1,
        f"criteria: unknown (no N {CHK} / M {CRS} tally on the criteria heading)\n",
    )


def owners(text: str) -> list[str]:
    out: list[str] = []
    for hit in OWNER.finditer(text):
        if hit.group("task"):
            if len(hit.group("task")) > 4:
                raise Unreadable(f"task-{hit.group('task')} is not a task id")
            found = [f"task-{int(hit.group('task')):03d}"]
        elif hit.group("lo"):
            lo, hi = int(hit.group("lo")), int(hit.group("hi") or hit.group("lo"))
            if max(len(hit.group("lo")), len(hit.group("hi") or "")) > 3:
                raise Unreadable(f"{hit.group(0)} is not a slice number")
            if hi < lo or hi - lo >= MAX_RANGE:
                raise Unreadable(
                    f"{hit.group(0)} is reversed or spans {MAX_RANGE} or more"
                )
            found = [f"slice {n}" for n in range(lo, hi + 1)]
        else:
            found = [f"#{int(hit.group('pr'))}"]
        out += [o for o in found if o not in out]
    return out


def names(owner: str, text: str) -> bool:
    n = str(int(re.sub(r"[^0-9]", "", owner)))
    if owner.startswith("slice"):
        pattern = rf"\bslice[ \t]+0*{n}(?![0-9])"
    elif owner.startswith("task-"):
        pattern = rf"\btask-0*{n}(?![0-9])"
    else:
        pattern = rf"(?:(?<![\w&])#|\bPR[ \t]*#?)0*{n}(?![0-9])"
    return re.search(pattern, text, re.IGNORECASE) is not None


@dataclass(frozen=True)
class Sibling:
    name: str
    status: str
    text: str


def siblings(fx: Effects, task: Path) -> list[Sibling] | None:
    done = fx.run(
        "git", ["-C", str(task.parent), "ls-files", "-co", "--exclude-standard", "-z"]
    )
    if done.code != 0:
        return None
    out: list[Sibling] = []
    for name in sorted(
        n for n in done.out.split("\0") if n.endswith(".md") and "/" not in n
    ):
        if name == task.name:
            continue
        doc = state.parse(fx.read(task.parent / name) or "")
        got = {
            k: doc.fields[k].raw
            for k in ("status", "title", "original_request")
            if k in doc.fields
        }
        status = (got.pop("status", "").split() or [""])[0].strip("\"'")
        out.append(Sibling(name, status, " ".join(got.values())))
    return out


def verdict(
    owner: str, parent: str, tasks: Sequence[Sibling], merged: Sequence[int]
) -> str:
    if owner.startswith("#") and int(owner[1:]) in merged:
        return "found"
    for t in tasks:
        if t.status == "cancelled":
            continue
        own = TASK_ID.match(t.name)
        if owner.startswith("task-") and own and int(own.group(1)) == int(owner[5:]):
            return "found"
        if names(owner, t.text) and names(parent, t.text):
            return "found"
    return "missing"


def clean(text: str) -> str:
    out = re.sub(r"[\x00-\x1f\x7f]+", " ", text).strip()
    return out[:197] + "..." if len(out) > 200 else out


def unknown(why: str) -> tuple[int, str]:
    return 2, f"unknown\t-\t{why}\n"


def read_bodies(fx: Effects, urls: Sequence[str]) -> tuple[list[tuple[str, str]], str]:
    hosts: dict[str, list[str]] = {}
    for url in urls:
        hosts.setdefault(forge.parts(url)[0], []).append(url)
    bodies: list[tuple[str, str]] = []
    for host, group in hosts.items():
        query = " ".join(
            f"p{i}:" + forge.repo(*forge.parts(u)[1:], QUERY)
            for i, u in enumerate(group)
        )
        data, err = forge.graphql(fx, host, "query{" + query + "}")
        if data is None:
            return [], f"gh could not read {group[0]}: {err}"
        for i, url in enumerate(group):
            node: Any = forge.dig(data, (f"p{i}", "pullRequest"))
            if not isinstance(node, dict) or not isinstance(node.get("state"), str):
                return [], f"no pull request answered for {url}"
            if node["state"] != "MERGED":
                continue
            if not isinstance(node.get("body"), str):
                return [], f"no body read for {url}"
            bodies.append((url, node["body"]))
    return bodies, ""


def run(fx: Effects, args: Sequence[str]) -> tuple[int, str]:
    if len(args) != 1:
        return 2, ""
    task = Path(args[0])
    text = fx.read(task)
    parent = TASK_ID.match(task.name)
    if text is None or parent is None:
        return unknown(f"cannot read the task document {task}")
    pr = state.parse(text).fields.get("pr")
    urls = list(
        dict.fromkeys(forge.URL.findall("\n".join((pr.raw, *pr.tail))) if pr else [])
    )
    links = [f"https://{h}/{o}/{r}/pull/{n}" for h, o, r, n in urls]
    if not links:
        return unknown("no pull request URL in pr:")
    bodies, why = read_bodies(fx, links)
    if why:
        return unknown(why)
    if not bodies:
        return unknown("no merged pull request in pr:")
    done: set[str] = set()
    open_rows: dict[str, list[str]] = {}
    for url, body in bodies:
        table = scan(body)
        if table.state != "ok":
            return unknown(f"no criteria table in the body of {url}")
        crossed = any(row.mark == "crs" for row in table.rows)
        if table.tally[0] in BAD_TALLY and (crossed or table.tally[0] == "mismatch"):
            return unknown(f"{tally_line(body)[1].strip()} in {url}")
        try:
            reason = owners(table.tally[3]) if table.tally[0] == "ok" else []
            own = {row: owners(row.rest) for row in table.rows if row.mark == "crs"}
        except Unreadable as err:
            return unknown(f"{err} in {url}")
        for row in table.rows:
            key = (
                " ".join(row.criterion.split()).casefold()
                or " ".join(row.rest.split()).casefold()
            )
            if row.mark == "chk":
                done.add(key)
            elif row.mark == "crs":
                got = open_rows.setdefault(key, [clean(row.criterion or row.rest)])
                got += [o for o in (own[row] or reason) if o not in got]
    tasks = siblings(fx, task)
    if tasks is None:
        return unknown(f"cannot list the tasks beside {task.name}")
    merged = [int(forge.parts(u)[3]) for u, _ in bodies]
    pid = f"task-{int(parent.group(1)):03d}"
    out: list[str] = []
    missing = False
    for key, (crit, *who) in open_rows.items():
        if key in done:
            continue
        if not who:
            out.append(f"accepted\t-\t{crit}\n")
        for owner in who:
            v = verdict(owner, pid, tasks, merged)
            missing = missing or v == "missing"
            out.append(f"{v}\t{owner}\t{crit}\n")
    return int(missing), "".join(out)
