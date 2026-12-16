"""Forge: a tick's PRs in one aliased GraphQL query, rendered as tick-delta.sh's pr line."""

import calendar
import json
import re
import time
from collections.abc import Collection, Sequence
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from effects import Effects

PLUGIN = Path(__file__).resolve().parent.parent
URL = re.compile(r"https://([\w.-]+)/([\w.-]+)/([\w.-]+)/pull/(\d+)")
TICK = re.compile(r"tick-[0-9]{8}T[0-9]{6}Z-[0-9a-z]+")
PAGES = 2
CTX = (
    "totalCount pageInfo{hasNextPage endCursor} nodes{__typename"
    " ... on CheckRun{name status conclusion isRequired(pullRequestNumber:%d)}"
    " ... on StatusContext{context state description isRequired(pullRequestNumber:%d)}}"
)
THR = "totalCount pageInfo{hasNextPage endCursor} nodes{isResolved}"
FIELDS = (
    "state headRefOid reviewDecision mergeable mergeStateStatus"
    " reviews(last:1){totalCount nodes{id state submittedAt author{login}}}"
    " reviewThreads(first:100){%s}"
    " comments(last:20){nodes{id databaseId author{login __typename} body createdAt}}"
    " commits(last:1){nodes{commit{committedDate statusCheckRollup{contexts(first:100){%s}}}}}"
)
REQUIRED = "required"
REVIEWED = (
    " createdAt reviewed:reviews(last:100){nodes{state submittedAt body author{login}}}"
    " ready:timelineItems(last:1,itemTypes:[READY_FOR_REVIEW_EVENT])"
    "{nodes{... on ReadyForReviewEvent{createdAt}}}"
)
CONNS = (
    (
        "contexts",
        "status contexts at the head",
        ("commits", "nodes", -1, "commit", "statusCheckRollup", "contexts"),
    ),
    ("threads", "review threads", ("reviewThreads",)),
)


@dataclass(frozen=True)
class Ask:
    url: str
    reviewer: str
    trigger: str
    own: tuple[str, ...]

    @property
    def key(self) -> str:
        host, owner, repo, num = parts(self.url)
        return f"{host}_{owner}_{repo}_{num}".lower()


@dataclass
class Read:
    nodes: dict[str, Any] = field(default_factory=dict)
    causes: dict[str, str] = field(default_factory=dict)
    truncated: set[str] = field(default_factory=set)


def parts(url: str) -> tuple[str, str, str, int]:
    m = URL.fullmatch(url)
    if m is None:
        raise ValueError(url)
    return m.group(1), m.group(2), m.group(3), int(m.group(4))


def repo(owner: str, name: str, num: int, inner: str) -> str:
    return (
        f"repository(owner:{json.dumps(owner)},name:{json.dumps(name)})"
        f"{{pullRequest(number:{num}){{{inner}}}}}"
    )


def query(urls: Sequence[str], required: Collection[str] = ()) -> str:
    out = []
    for i, url in enumerate(urls):
        _, owner, name, num = parts(url)
        more = REVIEWED if url in required else ""
        out.append(f"p{i}:" + repo(owner, name, num, FIELDS % (THR, CTX % (num, num)) + more))
    return "query{rateLimit{cost} " + " ".join(out) + "}"


def follow_query(pages: Sequence[tuple[str, str, str]]) -> str:
    out = []
    for i, (url, conn, cursor) in enumerate(pages):
        _, owner, name, num = parts(url)
        after = f"first:100,after:{json.dumps(cursor)}"
        inner = (
            "commits(last:1){nodes{commit{statusCheckRollup{"
            f"contexts({after}){{{CTX % (num, num)}}}}}}}}}}}"
            if conn == "contexts"
            else f"reviewThreads({after}){{{THR}}}"
        )
        out.append(f"f{i}:" + repo(owner, name, num, "headRefOid " + inner))
    return "query{rateLimit{cost} " + " ".join(out) + "}"


def dig(value: Any, path: Sequence[str | int]) -> Any:
    for step in path:
        if isinstance(step, int):
            value = value[step] if isinstance(value, list) and value else None
        else:
            value = value.get(step) if isinstance(value, dict) else None
    return value


def alt(value: Any, default: Any) -> Any:
    return default if value is None or value is False else value


def graphql(fx: Effects, host: str, body: str) -> tuple[dict[str, Any] | None, str]:
    done = fx.run("gh", ["api", "graphql", "--hostname", host, "-f", f"query={body}"])
    if done.code != 0:
        return None, (done.err.splitlines() or [""])[0]
    try:
        data = json.loads(done.out)
    except ValueError:
        return None, "an answer that is not JSON"
    if not isinstance(data, dict) or not isinstance(data.get("data"), dict):
        return None, "an answer with no data"
    return data["data"], ""


def count(conn: Any, what: str) -> str:
    nodes = conn.get("nodes") if isinstance(conn, dict) else None
    total = conn.get("totalCount") if isinstance(conn, dict) else None
    return f"{tojson(total)} {what}, {len(nodes) if isinstance(nodes, list) else 0} read"


def paged(url: str, reason: str) -> str:
    return f"gh PR query for {url}: {reason}"


def page_more(fx: Effects, host: str, read: Read, urls: Sequence[str]) -> None:
    wanted: list[tuple[str, str, str]] = []
    for url in urls:
        node = read.nodes.get(url)
        if url in read.causes or why(node) != "PAGED":
            continue
        for conn, what, path in CONNS:
            got = dig(node, path)
            if dig(got, ("pageInfo", "hasNextPage")) is not True:
                continue
            cursor = dig(got, ("pageInfo", "endCursor"))
            if not cursor:
                read.causes.setdefault(
                    url, paged(url, f"{count(got, what)} (page 2 has no cursor)")
                )
                continue
            wanted.append((url, conn, cursor))
    if not wanted:
        return
    data, _ = graphql(fx, host, follow_query(wanted))
    for i, (url, conn, _cursor) in enumerate(wanted):
        if url in read.causes:
            continue
        node = read.nodes[url]
        what, path = next((w, p) for c, w, p in CONNS if c == conn)
        got = dig(node, path)
        page = dig(data, (f"f{i}", "pullRequest"))
        more = dig(page, path)
        if (
            dig(page, ("headRefOid",)) != node.get("headRefOid")
            or not isinstance(dig(more, ("nodes",)), list)
            or not isinstance(dig(more, ("pageInfo", "hasNextPage")), bool)
        ):
            read.causes[url] = paged(url, f"{count(got, what)} (page 2 unreadable)")
            continue
        got["nodes"] = got["nodes"] + more["nodes"]
        got["pageInfo"] = more["pageInfo"]
        if more["pageInfo"]["hasNextPage"]:
            read.truncated.add(url)
            read.causes[url] = paged(url, f"{count(got, what)} (truncated at {PAGES} pages)")


def fetch(fx: Effects, urls: Sequence[str], read: Read, required: Collection[str] = ()) -> None:
    hosts: dict[str, list[str]] = {}
    for url in urls:
        hosts.setdefault(parts(url)[0], []).append(url)
    for host, group in hosts.items():
        data, err = graphql(fx, host, query(group, required))
        if data is None:
            read.causes[group[0]] = f"gh PR query failed for {group[0]}: {err}"
            continue
        for i, url in enumerate(group):
            read.nodes[url] = dig(data, (f"p{i}", "pullRequest"))
        page_more(fx, host, read, group)


def gate_files(fx: Effects) -> set[str] | None:
    text = fx.read(PLUGIN / "scripts" / "required-checks.sh")
    if text is None:
        return None
    lines = text.splitlines()
    if 'GATE_FILES="' not in lines:
        return None
    start = lines.index('GATE_FILES="') + 1
    end = next((i for i in range(start, len(lines)) if lines[i] == '"'), len(lines))
    return set(lines[start:end])


def cache_dir(fx: Effects, instance: Path, caller: str, tick: str) -> Path | None:
    if tick == "-":
        return None
    gate = gate_files(fx)
    if gate is None or f"plugin/{caller}" in gate:
        return None
    return instance / ".loopd" / ".forge" / tick


def read_prs(fx: Effects, asks: Sequence[Ask], cache: Path | None) -> Read:
    read = Read()
    live: list[str] = []
    required = {ask.url for ask in asks if ask.trigger == REQUIRED}
    for ask in asks:
        if ask.url in read.nodes or ask.url in live:
            continue
        text = fx.read(cache / f"{ask.key}.json") if cache else None
        if text is not None:
            try:
                node = json.loads(text)
            except ValueError:
                node = None
            if node is not None and (ask.url not in required or "reviewed" in node):
                read.nodes[ask.url] = node
                continue
        live.append(ask.url)
    fetch(fx, live, read, required)
    if cache is not None:
        ignore = cache.parent / ".gitignore"
        if live and fx.read(ignore) is None:
            fx.write(ignore, "*\n")
        for ask in asks:
            node = read.nodes.get(ask.url)
            if ask.url in live and ask.url not in read.causes and why(node) == "":
                fx.write(cache / f"{ask.key}.json", json.dumps(node))
    return read


def tojson(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, separators=(",", ":")).replace("\x7f", "\\u007f")


def text(value: Any) -> str:
    return value if isinstance(value, str) else tojson(value)


def joined(value: Any) -> str:
    return "" if value is None else text(value)


def rank(value: Any) -> tuple[Any, ...]:
    if value is None:
        return (0,)
    if isinstance(value, bool):
        return (2 if value else 1,)
    if isinstance(value, int | float):
        return (3, value)
    if isinstance(value, str):
        return (4, value)
    if isinstance(value, list):
        return (5, tuple(rank(v) for v in value))
    return (6, tojson(value))


def epoch(value: Any) -> str:
    if not isinstance(value, str):
        return "-"
    try:
        return str(calendar.timegm(time.strptime(value, "%Y-%m-%dT%H:%M:%SZ")))
    except ValueError:
        return "-"


def trim(value: str) -> str:
    return re.sub(r"\s+$", "", re.sub(r"^\s+", "", value))


def login(value: Any) -> str:
    name = alt(value, "")
    return re.sub(r"\[bot\]$", "", "".join(c.lower() if "A" <= c <= "Z" else c for c in text(name)))


def is_type(value: Any, kind: type | tuple[type, ...]) -> bool:
    return isinstance(value, kind) and not (kind is not bool and isinstance(value, bool))


def why(pr: Any) -> str:
    if not isinstance(pr, dict):
        return "no pullRequest object"
    r = (alt(dig(pr, ("reviews", "nodes")), []) or [None])[-1]
    c = (alt(dig(pr, ("commits", "nodes")), []) or [None])[-1]
    x = alt(dig(c, ("commit", "statusCheckRollup", "contexts")), {"totalCount": 0, "nodes": []})
    s = alt(dig(x, ("nodes",)), [])
    t = pr.get("reviewThreads")
    ks = dig(pr, ("comments", "nodes"))
    total = dig(pr, ("reviews", "totalCount"))
    if not is_type(total, (int, float)):
        return "no review count"
    if not isinstance(dig(c, ("commit",)), dict):
        return "no head commit object"
    if total > 0 and (alt(dig(r, ("id",)), "") == "" or alt(dig(r, ("state",)), "") == ""):
        return "a counted review with no id or state"
    if not isinstance(pr.get("mergeable"), str):
        return "no mergeable state"
    if not isinstance(pr.get("mergeStateStatus"), str):
        return "no merge state status"
    if not isinstance(s, list):
        return "status contexts not a list"
    xt = dig(x, ("totalCount",))
    if not is_type(xt, (int, float)):
        return "no status context count"
    if xt > len(s):
        if dig(x, ("pageInfo", "hasNextPage")) is True:
            return "PAGED"
        return f"{tojson(xt)} status contexts at the head, {len(s)} read (no next page)"
    if any(not context_ok(n) for n in s):
        return "a status context with no name or state"
    if not isinstance(ks, list):
        return "comments not a list"
    if any(not isinstance(k, dict) or alt(k.get("id"), "") == "" for k in ks):
        return "a comment with no id"
    tt = dig(t, ("totalCount",))
    if not is_type(tt, (int, float)):
        return "no review thread count"
    tn = dig(t, ("nodes",))
    if not isinstance(tn, list):
        return "review threads not a list"
    if tt > len(tn):
        if dig(t, ("pageInfo", "hasNextPage")) is True:
            return "PAGED"
        return f"{tojson(tt)} review threads, {len(tn)} read (no next page)"
    if any(not isinstance(dig(n, ("isResolved",)), bool) for n in tn):
        return "a review thread with no isResolved"
    return ""


def context_ok(node: Any) -> bool:
    kind = dig(node, ("__typename",))
    if kind == "CheckRun":
        return isinstance(node.get("name"), str) and isinstance(node.get("status"), str)
    if kind == "StatusContext":
        return isinstance(node.get("state"), str)
    return False


def line(pr: dict[str, Any], ask: Ask) -> str:
    r = (alt(dig(pr, ("reviews", "nodes")), []) or [None])[-1]
    c = (alt(dig(pr, ("commits", "nodes")), []) or [None])[-1]
    ks: list[Any] = dig(pr, ("comments", "nodes"))
    trigger = "" if ask.trigger == REQUIRED else trim(ask.trigger)
    reviewer = ask.reviewer or "-"

    def own(k: Any) -> bool:
        return (
            trigger != ""
            and isinstance(k, dict)
            and isinstance(k.get("body"), str)
            and trim(k["body"]) == trigger
            and dig(k, ("author", "__typename")) != "Bot"
            and login(dig(k, ("author", "login"))) != reviewer
        )

    def mine(k: Any) -> bool:
        d = alt(dig(k, ("databaseId",)), "")
        return text(d) != "" and text(d) in ask.own

    first = ks[0] if len(ks) >= 20 else None
    lt = next((k for k in reversed(ks) if own(k)), None)
    ln = next((k for k in reversed(ks) if not mine(k)), None)
    last = lt if lt is not None else ln if ln is not None else first
    kn = next((k for k in reversed(ks) if not (own(k) or mine(k))), None)
    k = kn if kn is not None else first
    x = alt(dig(c, ("commit", "statusCheckRollup", "contexts")), {"totalCount": 0, "nodes": []})
    s: list[Any] = alt(dig(x, ("nodes",)), [])
    threads = dig(pr, ("reviewThreads", "nodes"))
    status = sorted(
        (
            [n.get("name"), n.get("status"), alt(n.get("conclusion"), "-")]
            if n.get("__typename") == "CheckRun"
            else [n.get("context"), n.get("state"), n.get("description")]
            for n in s
        ),
        key=rank,
    )
    pending = sum(
        1
        for n in s
        if n.get("isRequired") is True
        and (
            n.get("status") != "COMPLETED"
            if n.get("__typename") == "CheckRun"
            else n.get("state") in ("PENDING", "EXPECTED")
        )
    )
    head = " ".join(
        joined(v)
        for v in [
            pr.get("state"),
            pr.get("headRefOid"),
            alt(pr.get("reviewDecision"), "NONE"),
            f"merge={text(pr['mergeable'])}/{text(pr['mergeStateStatus'])}",
            f"threads={sum(1 for t in threads if not t.get('isResolved'))}",
            f"reviews={text(dig(pr, ('reviews', 'totalCount')))}:"
            f"{text(alt(dig(r, ('id',)), '-'))}:{text(alt(dig(r, ('state',)), '-'))}",
            f"comments={text(alt(dig(k, ('id',)), '-'))}:"
            f"{text(alt(dig(k, ('author', 'login')), '-'))}",
            f"status={tojson(status)}",
        ]
    )
    commit = text(alt(dig(c, ("commit", "committedDate")), "-"))
    wait = (
        f"{text(alt(dig(last, ('id',)), '-'))} {epoch(dig(last, ('createdAt',)))}"
        f" {login(alt(dig(r, ('author', 'login')), '-'))} {epoch(dig(r, ('submittedAt',)))}"
    )
    if ask.trigger == REQUIRED:
        wait = required_wait(pr, reviewer)
    return f"{head}\t{commit} {pending}\t{wait}"


def required_wait(pr: dict[str, Any], reviewer: str) -> str:
    seen = [
        n
        for n in alt(dig(pr, ("reviewed", "nodes")), [])
        if login(dig(n, ("author", "login"))) == reviewer
        and not (n.get("state") == "COMMENTED" and trim(joined(n.get("body"))) == "")
        and epoch(n.get("submittedAt")) != "-"
    ]
    at = f"{reviewer} {epoch(seen[-1]['submittedAt'])}" if seen else "- -"
    ready = dig(pr, ("ready", "nodes"))
    start = dig(ready, (-1, "createdAt")) if ready else pr.get("createdAt")
    since = epoch(start) if isinstance(ready, list) else "-"
    return f"required:{reviewer} {since} {at}"


def rows(read: Read, asks: Sequence[Ask]) -> str:
    out = []
    for ask in asks:
        reason = read.causes.get(ask.url) or why(read.nodes.get(ask.url))
        if reason:
            if ask.url not in read.causes:
                reason = paged(ask.url, reason)
            out.append(f"{ask.url}\tCAUSE\t{reason}")
            break
        out.append(f"{ask.url}\t{line(read.nodes[ask.url], ask)}")
    return "".join(f"{row}\n" for row in out)


def parse(args: Sequence[str]) -> tuple[str, str, list[Ask]] | None:
    rest = list(args)
    if len(rest) < 4 or rest[0] != "--caller" or rest[2] != "--tick":
        return None
    caller, tick, rest = rest[1], rest[3], rest[4:]
    if not rest or len(rest) % 4 or not (tick == "-" or TICK.fullmatch(tick)):
        return None
    asks = []
    for i in range(0, len(rest), 4):
        url, reviewer, trigger, own = rest[i : i + 4]
        if URL.fullmatch(url) is None:
            return None
        asks.append(Ask(url, reviewer, trigger, tuple(own.split())))
    return caller, tick, asks


def lines(fx: Effects, instance: Path, args: Sequence[str]) -> tuple[int, str]:
    parsed = parse(args)
    if parsed is None:
        return 2, ""
    caller, tick, asks = parsed
    return 0, rows(read_prs(fx, asks, cache_dir(fx, instance, caller, tick)), asks)
