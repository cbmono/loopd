"""needs-you-rows.py — needs-you-block.sh's row compactor: stdin is its rendered block, stdout the same
block with each `- ` row on one line: `#<id>`, glyph, verb, the title at 60 characters, the
first clause of the ask (an answer or grant row: its first question whole, options and code included), `Recommend: <answer> — <reason>`, then the reply token. Every other line passes
unchanged. The full question and its commands stay in the linked task. A 🔀 merge or ⏸ held row's
`  > ` notes fold into `⚠ N warning(s)` before `Recommend:` and leave the block; --verbose keeps them.
--hidden: stdin is AWAITING.md's rows, stdout the id of each row whose one line hides a recommendation.
Reasoning: loopd-core task-031. Verified by tests/needs-you-block.test.sh."""
import re
import sys

TITLE, REC = 60, 44
RAW = re.compile(r"^\S+ \*\*[a-z]+\*\* #(\d+) — (.*)$")
ROW = re.compile(r"^- (?:#(\d+) )?(\S+) \*\*([a-z]+)\*\* — (.*?)(?: `([a-z]+ \d+)`)?$")
LINK = re.compile(r"\[(?:\\.|[^\]\\])*\]\([^)\s]*\)")
HEAD = re.compile(r"^(\[(?:\\.|[^\]\\])*\])(\([^)\s]*\))(?: · (.*))?$")
PAREN = re.compile(r" ?\(((?:Q\d+ )?(?:recommended: |no recommendation)(?:\\.|[^()\\])*)\)")
PART = re.compile(r"^(?:Q\d+ )?(?:recommended: (.*)|no recommendation(?: — (.*))?)$")
DESIGN = re.compile(r" · (\[design\]\([^)\s]*\))")
DONE = re.compile(r" · (then answer Q\d+ `done`)$")
DEFER = " · deferred by grant · grant: "
FOLDED = ("merge", "held")
QUESTIONS = ("answer", "grant")
CLAUSE = re.compile(r" — | → |; |(?<=[.?!]) ")
MARKED = re.compile(r"^(unverified|stale|no design yet)\b|(?<![^\W\d_])wait(?![^\W\d_])", re.I)
UNIT = re.compile(r"\[(?:\\.|[^\]\\])*\]\([^)\s]*\)|\\.|\*\*|.", re.S)
DO_STEPS = (
    (re.compile(r"^Q\d+: do: deploy "), "deploy it — then answer done"),
    (re.compile(r"^Q\d+: do: slack post "), "post it — then answer done"),
    (re.compile(r"^Q\d+: do: qa rerun "), "rerun the qa review — then answer done"),
    (re.compile(r"^Q\d+: do: session unknown "), "check the session — then answer done"),
    (re.compile(r"close: "), "review the deliverable — then close it"),
)


def width(unit: str) -> int:
    if unit == "**":
        return 0
    if unit.startswith("[") and len(unit) > 1:
        return sum(width(u) for u in UNIT.findall(unit[1 : unit.index("](")]))
    return 1


def cut(text: str, cap: int) -> str:
    units = UNIT.findall(text)
    if sum(width(u) for u in units) <= cap:
        return text
    out, used = [], 0
    for u in units:
        if used + width(u) > cap - 1:
            break
        out.append(u)
        used += width(u)
    kept = "".join(out)
    space = kept.rfind(" ")
    if space >= len(kept) - 15 and space > 0:
        kept = kept[:space]
    return kept.rstrip(" ·,:;—") + "…"


def ask_of(verb: str, trailer: str) -> str:
    clauses = re.split(r"; (?=Q\d+:)", trailer)
    first = clauses[0]
    if verb not in QUESTIONS:
        first = re.sub(r"`[^`]*`", "", CLAUSE.split(first, maxsplit=1)[0])
    first = " ".join(first.split()).rstrip(" ·,:;—")
    more = f" (+{len(clauses) - 1} more)" if len(clauses) > 1 else ""
    return first + more if first else ""


def recs_of(trailer: str) -> list[str]:
    return [p for inner in PAREN.findall(trailer) for p in re.split(r"; (?=Q\d+ )", inner)]


def advice(verb: str, trailer: str, notes: str, deferred: bool, recs: list[str]) -> str:
    if verb == "do" and "  > report back: " in notes:
        return "run the step below — then report back"
    if recs:
        m = PART.match(recs[0])
        if m and m.group(1) is not None:
            return m.group(1).strip()
        reason = (m.group(2) or "").strip() if m else ""
        return "none — " + (reason or "not given")
    if verb == "approve":
        verb = "prom"
    if verb == "review" and re.match(r"D\d+:", trailer):
        return "ok — acknowledge the decision"
    if verb in ("prom", "merge"):
        if deferred:
            return "wait — deferred by grant"
        if re.search(r"^  > warning: ", notes, re.M):
            return "wait — see the warning"
        marked = MARKED.search(trailer)
        if marked:
            return f"wait — {marked.group(0).lower()}"
        return "prom — no flag on it" if verb == "prom" else "mrg — cleared for merge"
    if verb == "do":
        return next((step for kind, step in DO_STEPS if kind.search(trailer)), "do its jobs")
    return {"close": "cls — project finished", "held": "wait — merge held"}.get(verb, "none — not given")


def compact(line: str, notes: str) -> str:
    m = ROW.match(line)
    if not m:
        return line
    rid, glyph, verb, body, reply = m.groups()
    head = HEAD.match(body)
    title, link, trailer = (head.group(1), head.group(2), head.group(3) or "") if head else ("", "", body)
    deferred = DEFER in trailer or DEFER in notes
    trailer = trailer.split(DEFER, 1)[0]
    recs = recs_of(trailer)
    trailer = PAREN.sub("", trailer)
    design = DESIGN.search(trailer)
    trailer = DESIGN.sub("", trailer)
    done = DONE.search(trailer)
    trailer = DONE.sub("", trailer)
    rec = advice(verb, trailer, notes, deferred, recs)
    ask = ask_of(verb, trailer)
    lead = f"[{cut(title[1:-1], TITLE)}]{link}" if head else ask
    parts = [f"{glyph} **{verb}** — {lead}".rstrip()]
    if head and ask:
        parts.append(ask)
    if design:
        parts.append(design.group(1))
    count = notes.count("\n") + 1 if notes and verb in FOLDED else 0
    if count:
        parts.append(f"⚠ {count} warning{'' if count == 1 else 's'}")
    parts.append(f"Recommend: {cut(rec, REC)}")
    if done:
        parts.append(done.group(1))
    out = ("- #%s " % rid if rid else "- ") + " · ".join(parts)
    return out + (f" `{reply}`" if reply else "")


def main() -> None:
    if sys.argv[1:] == ["--hidden"]:
        for line in sys.stdin:
            m = RAW.match(line.split("\x1e", 1)[0].rstrip("\n"))
            if m and len(recs_of(m.group(2).split(DEFER, 1)[0])) > 1:
                print(m.group(1))
        return
    verbose = sys.argv[1:] == ["--verbose"]
    lines = sys.stdin.read().split("\n")
    out, fold = [], False
    for n, line in enumerate(lines):
        if line.startswith("- "):
            m = ROW.match(line)
            fold = not verbose and bool(m) and m.group(3) in FOLDED
        elif fold and line.startswith("  > "):
            continue
        notes = []
        for under in lines[n + 1 :]:
            if under.startswith("- "):
                break
            if under.startswith("  > "):
                notes.append(under)
        out.append(compact(line, "\n".join(notes)))
    sys.stdout.write("\n".join(out))


if __name__ == "__main__":
    main()
