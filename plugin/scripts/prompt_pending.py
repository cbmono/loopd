# prompt_pending.py — a session's one call waiting on a permission prompt, read by
# `agent-sessions.sh prompt-stall` and its `stop-ids` `prompt` class, and the per-clone record
# of that call. Only measured `waitingFor` values match (PROMPTS); any doubt is Unknown.
# Reasoning: docs/pm-design.md#step-4. Verified by tests/prompt-stall.test.sh.
import glob, hashlib, json, os, re, time
from datetime import datetime

PROMPTS = ("permission prompt",)
SIMPLE = re.compile(r"[A-Za-z0-9_./@%+,:-]+( [A-Za-z0-9_./@%+,:=-]+)*")


class Unknown(Exception):
    pass


def _ms(v):
    try:
        return datetime.fromisoformat(str(v).replace("Z", "+00:00")).timestamp() * 1000
    except ValueError:
        raise Unknown(v)


def woke_at(task, sid):
    """ms of the task's newest `woke`/`resumed` note naming this session, else 0."""
    t, short = 0, re.escape(sid.split("-")[0])
    try:
        lines = open(task, encoding="utf-8").read().split("\n")
    except (OSError, UnicodeDecodeError):
        raise Unknown(task)
    for l in lines:
        m = re.match(r"\* (\S+Z) .*\b(?:woke|resumed) %s[0-9a-f-]*\b" % short, l)
        if m:
            t = max(t, _ms(m.group(1)))
    return t


def _pending(path, since):
    try:
        lines = open(path, encoding="utf-8").read().splitlines()
    except (OSError, UnicodeDecodeError):
        raise Unknown(path)
    uses, done = {}, set()
    for i, line in enumerate(lines):
        try:
            e = json.loads(line)
        except ValueError:
            if i == len(lines) - 1:
                continue
            raise Unknown(path)
        if not isinstance(e, dict) or e.get("type") not in ("assistant", "user"):
            continue
        m = e.get("message")
        content = m.get("content") if isinstance(m, dict) else None
        for b in content if isinstance(content, list) else []:
            if not isinstance(b, dict):
                continue
            if e["type"] == "user" and b.get("type") == "tool_result":
                done.add(b.get("tool_use_id"))
            elif e["type"] == "assistant" and b.get("type") == "tool_use" and b.get("id"):
                t = _ms(e.get("timestamp"))
                if t >= since:
                    uses[b["id"]] = (t, str(b.get("name") or ""), b.get("input"))
    return [u for k, u in uses.items() if k not in done]


def call(row, projects, since=0):
    """-> (None, (ms, tool, input)) for the one pending call, or (reason, None)."""
    state = str(row.get("state") or row.get("status") or "")
    if state != "blocked":
        return re.sub(r"[^A-Za-z0-9_-]", "", state) or "unknown", None
    if row.get("waitingFor") not in PROMPTS:
        return "waiting-for-other" if row.get("waitingFor") else "no-waiting-for", None
    started = row.get("startedAt")
    if not isinstance(started, (int, float)) or isinstance(started, bool):
        raise Unknown("startedAt")
    found = glob.glob(os.path.join(glob.escape(projects), "*", str(row.get("sessionId")) + ".jsonl"))
    if len(found) != 1:
        raise Unknown("transcript")
    p = _pending(found[0], max(started, since))
    if len(p) != 1:
        if p:
            raise Unknown("several pending")
        return "no-pending", None
    c = p[0]
    if c[1] in ("Agent", "Task"):
        subs = glob.glob(os.path.join(glob.escape(found[0][:-len(".jsonl")]), "subagents", "agent-*.jsonl"))
        inner = [u for f in subs for u in _pending(f, max(started, since))]
        if len(inner) != 1:
            return "subagent", None
        c = inner[0]
    return None, (c[0], re.sub(r"[^A-Za-z0-9_.:-]", "", c[1]) or "unknown", c[2])


def minutes(c):
    return int((time.time() * 1000 - c[0]) / 60000)


def past(c, limit):
    """The one limit predicate: the call has waited at least `limit` minutes."""
    return time.time() * 1000 - c[0] >= limit * 60000


CLASSES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "data", "script-classes.txt")


def rule(c, cwd, classes=CLASSES):
    """The allow rule that would match this call, or why there is none."""
    cmd = c[2].get("command") if c[1] == "Bash" and isinstance(c[2], dict) else None
    if not isinstance(cmd, str) or not SIMPLE.fullmatch(cmd):
        return "no rule matches: rewrite as one command per call"
    m = re.match(r"(\S*)/scripts/([A-Za-z0-9_.-]+\.sh)(?: |$)", cmd)
    cls = None
    if m and (os.path.realpath(m.group(1) + "/scripts") == os.path.dirname(os.path.realpath(__file__))
              or re.search(r"/plugins/cache/loopd/loopd/[^/]+$", m.group(1))):
        try:
            cls = next((l.split()[1] for l in open(classes, encoding="utf-8") if l.split()[:1] == [m.group(2)]), None)
        except (OSError, UnicodeDecodeError, IndexError):
            cls = None
    if cls == "read-only":
        return "a loopd read-only script: run /loopd:init, which writes its allow rule"
    if cls == "writing":
        return "no rule: a loopd script that writes is never pre-allowed"
    return "Bash(%s) — exact match; add it to permissions.allow in %s/.claude/settings.local.json" % (cmd, cwd or "<session cwd>")


def record(store, row, c, classes=CLASSES):
    """Write the call and its rule to <store>/<id>.txt (ignored, per clone); -> <id>."""
    sid = str(row.get("sessionId"))
    body = json.dumps(c[2], ensure_ascii=False, sort_keys=True)
    rid = "%s-%s" % (sid.split("-")[0], hashlib.sha256((sid + str(c[0]) + body).encode()).hexdigest()[:8])
    os.makedirs(store, exist_ok=True)
    ign = os.path.join(store, ".gitignore")
    if not os.path.exists(ign):
        open(ign, "w").write("*\n")
    with open(os.path.join(store, rid + ".txt"), "w", encoding="utf-8") as f:
        f.write("session %s\ntool %s\nwaited %dm on a permission prompt\ncall %s\nrule %s\n"
                % (sid, c[1], minutes(c), body, rule(c, row.get("cwd"), classes)))
    return rid
