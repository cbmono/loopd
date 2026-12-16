"""The Slack reviewer trigger: one post of a PR's title and URL per channel, recorded on the PR
by a hidden marker comment that only a login of this bundle may author. The marker is written
before the post, so a failed post is never repeated: it leaves a second marker and exit 1, and
`state` answers `owed` with that marker's time."""

import json
import re
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import Any

import config
from effects import Effects
from forge import dig

ASKED = "<!-- loopd:slack-trigger {} -->"
OWED = "<!-- loopd:slack-trigger-unposted {} -->"
PAGES = 20
STAMP = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z")
CONTROL = re.compile(r"[\x00-\x1f\x7f-\x9f]+")
READ = """query($o:String!,$r:String!,$n:Int!,$c:String){viewer{login}
repository(owner:$o,name:$r){pullRequest(number:$n){id url title state isDraft
comments(first:100,after:$c){pageInfo{hasNextPage endCursor}
nodes{url body createdAt author{login}}}}}}"""
ADD = """mutation($s:ID!,$b:String!){addComment(input:{subjectId:$s,body:$b}){
commentEdge{node{url}}}}"""


@dataclass(frozen=True)
class Pull:
    id: str
    url: str
    title: str
    ready: str
    marks: tuple[tuple[str, str], ...]


def call(fx: Effects, query: str, fields: Sequence[str]) -> Any:
    done = fx.run("gh", ["api", "graphql", "-f", f"query={query}", *fields])
    if done.code != 0:
        return None
    try:
        return dig(json.loads(done.out), ("data",))
    except ValueError:
        return None


def authors(fx: Effects, instance: Path) -> set[str]:
    doc = config.tracked(fx, instance, "people") or {}
    people = doc.get("people")
    names = [*people] if isinstance(people, dict) else []
    names.append(doc.get("defaultOwner"))
    return {name.translate(config.LOWER) for name in names if isinstance(name, str)}


def read(fx: Effects, instance: Path, repo: str, num: str, channel: str) -> Pull | None:
    owner, name = repo.split("/")
    kinds = {ASKED.format(channel): "asked", OWED.format(channel): "owed"}
    trusted: set[str] | None = None
    marks: list[tuple[str, str]] = []
    fields = ["-f", f"o={owner}", "-f", f"r={name}", "-F", f"n={num}"]
    cursor: list[str] = []
    for _ in range(PAGES):
        data = call(fx, READ, [*fields, *cursor])
        pr = dig(data, ("repository", "pullRequest"))
        viewer = dig(data, ("viewer", "login"))
        nodes = dig(pr, ("comments", "nodes"))
        head = [dig(pr, (key,)) for key in ("id", "url", "title", "state")]
        if not isinstance(nodes, list) or not all(
            isinstance(v, str) for v in [viewer, *head]
        ):
            return None
        trusted = trusted or {*authors(fx, instance), viewer.translate(config.LOWER)}
        for node in nodes:
            body, at, who = (
                dig(node, path)
                for path in (("body",), ("createdAt",), ("author", "login"))
            )
            kind = kinds.get(body.strip()) if isinstance(body, str) else None
            known = isinstance(who, str) and who.translate(config.LOWER) in trusted
            if kind and known and isinstance(at, str) and STAMP.fullmatch(at):
                marks.append((at, kind))
        if dig(pr, ("comments", "pageInfo", "hasNextPage")) is not True:
            ready = (
                "closed" if head[3] != "OPEN" else "draft" if pr.get("isDraft") else ""
            )
            return Pull(head[0], head[1], head[2], ready, tuple(marks))
        end = dig(pr, ("comments", "pageInfo", "endCursor"))
        if not isinstance(end, str):
            return None
        cursor = ["-f", f"c={end}"]
    return None


def add(fx: Effects, pull: Pull, body: str) -> str:
    data = call(fx, ADD, ["-f", f"s={pull.id}", "-f", f"b={body}"])
    url = dig(data, ("addComment", "commentEdge", "node", "url"))
    return url if isinstance(url, str) else ""


def answered(fx: Effects, task: Path | None, repo: str, num: str, channel: str) -> bool:
    try:
        text = fx.read(task) if task else None
    except OSError, UnicodeDecodeError:
        return False
    entry = rf": do: slack post \S*/{re.escape(repo)}/pull/{num} in {re.escape(channel)} .* --- \S"
    return bool(re.search(entry, text or "", re.IGNORECASE))


def message(pull: Pull) -> str:
    title = CONTROL.sub(" ", pull.title).replace("&", "&amp;").replace("<", "&lt;")
    return f"{title.replace('>', '&gt;')}\n{pull.url}"


def run(fx: Effects, instance: Path, args: Sequence[str]) -> tuple[int, str]:
    rest = list(args)
    task = None
    if "--task" in rest[:-1]:
        i = rest.index("--task")
        task = Path(rest[i + 1])
        del rest[i : i + 2]
    if len(rest) != 4 or rest[0] not in ("state", "post"):
        return (4, "")
    mode, repo, num, channel = rest
    if not config.REPO.fullmatch(repo) or not num.isdecimal():
        return (4, "")
    if channel not in config.channels(fx, instance, repo):
        return (4, "")
    pull = read(fx, instance, repo, num, channel)
    if pull is None:
        return (2, "")
    at, kind = max(pull.marks, default=("", "none"))
    done = answered(fx, task, repo, num, channel)
    epoch = int(datetime.fromisoformat(at).timestamp()) if at else 0
    if kind == "asked":
        return (0, f"asked\t{epoch}\n" if mode == "state" else "already\n")
    if mode == "state":
        return (
            0,
            "answered\n" if done else f"owed\t{epoch}\n" if epoch else f"{kind}\n",
        )
    if done:
        url = add(fx, pull, ASKED.format(channel))
        return (0, f"answered\t{url}\n") if url else (2, "")
    if kind == "owed":
        return (1, "owed\n")
    if pull.ready:
        return (0, f"{pull.ready}\n")
    url = add(fx, pull, ASKED.format(channel))
    if not url:
        return (2, "")
    sent = fx.slack(instance, channel, message(pull))
    if sent.code == 0:
        return (0, f"posted\t{url}\n")
    owed = add(fx, pull, OWED.format(channel))
    return (1, f"failed\t{f'{url} {owed}'.strip()}\t{sent.err}\n")
