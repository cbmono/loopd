# agent-sessions-classify.py — the one classifier behind `agent-sessions.sh view|working|dead-ids|
# stop-ids`: reads one `claude agents --json --all` listing and prints that mode's rows.
#   python3 agent-sessions-classify.py <listing-json> <root> <wtroot> <terminal> <summary> <tasks>
#                                      <skip> <recs> <self-ids> <bounds> <projects-dir> <heads> <jobs-dir> [<qa-ids>]
# <qa-ids> the recorded qa-reviewer sessions (.loopd/.qa-dispatch/sessions), for stop-ids' `prompt` class.
# <heads> `<url> <state> <head> <committed ISO> <required pending>` per open PR (tick-delta.sh).
# <tasks> `<worktree> TAB <status> TAB <branch> TAB <task file>` per task that records a worktree.
# <summary> `counts`: `<working> <idle> <dead>`, `tick TAB <n>` (working sessions among
# <self-ids>, the tick's), then `<word> TAB <json task path>` per task whose worktree holds a
# session, the path relative to <root>.
# Exit 0 answered · 2 unreadable listing, or no row carries a pid (dead-ids) · 3 no row carries
# a pid (stop-ids): only `blocked`, which reads no pid, is printed; every other class is unknown.
# Reasoning: docs/pm-design.md#step-3-background.
import glob, json, os, re, subprocess, sys, time, unicodedata
from datetime import datetime
from pid_alive import alive
import prompt_pending
raw, root, wtroot, terminal, summary, tasks, skip, recs, self_ids, bounds, projects, heads, jobs = sys.argv[1:14]
qa_ids = set((sys.argv[14] if len(sys.argv) > 14 else "").split())
try:
    rows = json.loads(raw)
except Exception:
    sys.exit(2)
if not isinstance(rows, list):
    sys.exit(2)
dead, stop, skip, self_ids = summary in ("dead", "stop"), summary == "stop", set(skip.split()), set(self_ids.split())
# With no pid anywhere, every row would read dead — a CLI that stopped emitting it.
nopid = dead and rows and not any(isinstance(r, dict) and "pid" in r for r in rows)
if nopid:
    print("agent-sessions: no row carries a pid — liveness unknown", file=sys.stderr)
    if not stop:
        sys.exit(2)
terminal = set(terminal.split())
def canon(p):
    return os.path.realpath(os.path.expanduser(p)) if p else ""
def under(p, d):
    return bool(p and d) and (p == d or p.startswith(d.rstrip("/") + "/"))
by_wt, open_wt, done_wt = [], [], []
for line in tasks.splitlines():
    wt, st_, br, path = (line.split("\t", 3) + ["", "", ""])[:4]
    if wt and path:
        stem = os.path.basename(path)[:-3]
        m = re.match(r"(task-[0-9]+)-", stem)
        label = os.path.basename(os.path.dirname(os.path.dirname(path))) + "/" + (m.group(1) if m else stem)
        by_wt.append((canon(wt), label, path))
        if st_ not in ("done", "cancelled"):
            open_wt.append(canon(wt))
        else:
            done_wt.append((canon(wt), br))
def git(w, *a):
    try:
        p = subprocess.run(["git", "-C", w, *a], capture_output=True, text=True, timeout=10)
        return p.stdout.strip() if p.returncode == 0 else None
    except (OSError, subprocess.SubprocessError):
        return None
# Another bundle's task can hold the same `<worktreeRoot>/<task-id>`: a finished path is one
# that is gone, or still checked out on the finished task's own branch.
def finished(w, br):
    W = canon(wtroot)
    if not (W and w != W and under(w, W)):
        return False
    if not os.path.lexists(w):
        return True
    return bool(br) and git(w, "rev-parse", "--show-toplevel") == w and git(w, "symbolic-ref", "-q", "--short", "HEAD") == br
scope = [canon(root), canon(wtroot) if not dead else ""] + [w for w, _, _ in by_wt]
rec = {}
for line in recs.splitlines():
    s_, st_, path = (line.split("\t") + ["", ""])[:3]
    if s_ and path:
        rec[s_] = (st_, path)

def bound(v):
    return int(v) * 60 if re.fullmatch(r"[0-9]+", v) and int(v) > 0 else None
idle_s, busy_s, stall_s, prompt_s, block_s = (bound(v) for v in (bounds.split() + [""] * 5)[:5])

def user_text(e):
    c = (e.get("message") or {}).get("content") if isinstance(e.get("message"), dict) else None
    if isinstance(c, str):
        return True
    return (isinstance(c, list) and any(isinstance(b, dict) and b.get("type") == "text" for b in c)
            and not any(isinstance(b, dict) and b.get("type") == "tool_result" for b in c))

# The transcript is the only clock for a turn (D7): `startedAt` counts idle days as busy ones.
def last_entry(sid, want):
    found = glob.glob(os.path.join(glob.escape(projects), "*", sid + ".jsonl"))
    if len(found) != 1:
        return None
    t = None
    try:
        for line in open(found[0], encoding="utf-8"):
            try:
                e = json.loads(line)
            except ValueError:
                continue
            if isinstance(e, dict) and e.get("type") == want and (want != "user" or user_text(e)):
                t = e.get("timestamp")
        return datetime.fromisoformat(str(t).replace("Z", "+00:00")).timestamp() if t else None
    except (OSError, UnicodeDecodeError, ValueError):
        return None
    return True

def iso(v):
    try:
        return datetime.fromisoformat(str(v).replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None

def frontmatter(path):
    try:
        lines = open(path, encoding="utf-8").read().split("\n")
    except (OSError, UnicodeDecodeError):
        return None
    if not lines or lines[0] != "---" or "---" not in lines[1:]:
        return None
    return lines[1:lines.index("---", 1)]

# Every doubt is no: an unread head, a PR missing from the read, an unread job record.
def stalled(r, path, now):
    fm = frontmatter(path)
    if fm is None or any(re.match(r"assignee:\s*['\"]?qa-reviewer\b", l) for l in fm):
        return None
    urls, on = [], False
    for l in fm:
        on = l.startswith("pr:") or (on and (l[:1] in (" ", "-")))
        if on:
            urls += re.findall(r"https?://[^\s,'\"\]]+/pull/[0-9]+", l)
    try:
        read = {f[0]: f[1:] for f in (l.split() for l in open(heads, encoding="utf-8")) if len(f) == 5}
    except (OSError, UnicodeDecodeError):
        return None
    if not urls or any(u not in read for u in urls):
        return None
    live = [read[u] for u in urls if read[u][0] == "OPEN"]
    if not live:
        return None
    _, head, at, pending = live[-1]
    t = iso(at)
    if t is None or now - t < stall_s or pending != "0" or not re.fullmatch(r"[0-9a-f]{7,40}", head):
        return None
    try:
        d = json.load(open(os.path.join(jobs, str(r.get("id") or r["sessionId"].split("-")[0]), "state.json"), encoding="utf-8"))
        n = d["inFlight"]["tasks"]
    except Exception:
        return None
    return head if isinstance(n, int) and not isinstance(n, bool) and n == 0 else None

# An open task that is not `blocked` and holds no unanswered hand-off, or a recorded QA
# session, on its one pending call past maxPromptMinutes; every doubt is no.
def prompted(r, path, now):
    try:
        if path != "-":
            if re.search(r"^\s*- .*Q\d+: do: (?:chore )?(?:finish the agent's )?hand-off (?!.* --- \S)",
                         open(path, encoding="utf-8").read().split("\n---", 1)[0], re.M):
                return None
        why, c = prompt_pending.call(r, projects, prompt_pending.woke_at(path, r["sessionId"]) if path != "-" else 0)
    except Exception:
        return None
    return c[1] if not why and prompt_pending.past(c, prompt_s // 60) else None

def asked(fm):
    on = False
    for l in fm:
        if l.startswith("open_questions:"):
            v = re.sub(r"\s+|#.*$", "", l.split(":", 1)[1])
            if v not in ("", "[]", "null", "~"):
                return True
            on = True
        elif on and l[:1] in (" ", "-"):
            if l.strip().startswith("-"):
                return True
        else:
            on = False
    return False

# A recorded open task's session blocked with no `waitingFor`, no job `needs` and no question
# open on its task, its newest assistant turn past maxBlockedMinutes; every doubt is no.
def stuck(r, path, now):
    fm = frontmatter(path)
    if r.get("waitingFor") or fm is None or asked(fm):
        return False
    try:
        d = json.load(open(os.path.join(jobs, str(r.get("id") or r["sessionId"].split("-")[0]), "state.json"), encoding="utf-8"))
        if not isinstance(d, dict) or d.get("needs"):
            return False
    except FileNotFoundError:
        pass
    except Exception:
        return False
    t = last_entry(r["sessionId"], "assistant")
    return t is not None and now - t >= block_s

# Display only — classification above reads the raw value, as `in-flight` does.
# Every printed field comes from JSON or a file name, so no control character reaches a terminal.
def clean(v):
    return "".join(ch for ch in str(v) if unicodedata.category(ch)[0] != "C")

def secs(ms):
    if not isinstance(ms, (int, float)) or isinstance(ms, bool):
        return None
    return max(0, int(time.time() - ms / 1000))

def age(ms):
    s = secs(ms)
    if s is None:
        return "?"
    for unit, n in (("d", 86400), ("h", 3600), ("m", 60)):
        if s >= n:
            return "%d%s" % (s // n, unit)
    return "%ds" % s

out, working, idle, ghost, ended, cands, busy, per_task, tick = [], 0, 0, 0, 0, [], [], {}, 0
WORDS = ["working", "idle", "dead", "none"]
for r in rows:
    if not isinstance(r, dict) or r.get("kind", "background" if not dead else None) != "background":
        continue
    if dead and not r.get("state"):
        continue
    if stop:
        sid, state, s = str(r.get("sessionId") or ""), str(r.get("state")), secs(r.get("startedAt"))
        hit = rec.get(sid) or rec.get(sid.split("-")[0])
        cls = None
        if (not re.fullmatch(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", sid)
                or self_ids & {sid, sid.split("-")[0]}):
            pass
        elif (block_s and state == "blocked" and hit and hit[0] not in ("done", "cancelled", "blocked")
              and stuck(r, hit[1], time.time())):
            cls = "blocked"
        elif nopid or not alive(r.get("pid")):
            pass
        elif hit is None and state in terminal:
            c = canon(r.get("cwd") if isinstance(r.get("cwd"), str) else "")
            if (under(c, canon(root)) and not under(c, canon(wtroot))
                    and not any(under(c, w) for w, _, _ in by_wt)):
                cls = "finished"
        elif prompt_s and state == "blocked" and ((hit and hit[0] not in ("done", "cancelled", "blocked"))
                                                  or (not hit and qa_ids & {sid, sid.split("-")[0]})):
            tool = prompted(r, hit[1] if hit else "-", time.time())
            if tool:
                cls, hit = "prompt", (hit[0] if hit else "qa", (hit[1] if hit else "-") + " " + tool)
        elif hit and hit[0] not in ("done", "cancelled") and state not in terminal and state != "blocked":
            st, now = r.get("status"), time.time()
            if st == "idle" and (idle_s or stall_s):
                t = last_entry(sid, "assistant")
                head = stall_s and t is not None and now - t >= stall_s and stalled(r, hit[1], now)
                if head:
                    cls, hit = "stalled", (hit[0], hit[1] + " " + head)
                elif idle_s and t is not None and now - t >= idle_s:
                    cls = "idle"
            elif st == "busy" and busy_s:
                t = last_entry(sid, "user")
                cls = "busy" if t is not None and now - t >= busy_s else None
        if cls:
            cands.append((-(s or 0), sid, age(r.get("startedAt")), cls, hit[1] if hit else "-"))
            continue
        if nopid:
            continue
    cwd = r.get("cwd") if isinstance(r.get("cwd"), str) else ""
    c = canon(cwd)
    # Another bundle's session is out of scope; a row with no cwd cannot be placed, so it
    # is shown as unattributed rather than assumed to be someone else's.
    if c and not any(under(c, d) for d in scope):
        continue
    labels = sorted({l for w, l, _ in by_wt if under(c, w)})
    task = clean(",".join(labels) if labels else "unattributed")
    state = str(r.get("state") or r.get("status") or "?")
    pid = r.get("pid")
    if alive(pid):
        proc, rank = "pid %d" % pid, 0
        st = r.get("status")
        if st == "busy" or (st is None and state == "working"):
            working, word = working + 1, "working"
            busy.append(str(r.get("sessionId") or ""))
            tick += bool(self_ids & {busy[-1], busy[-1].split("-")[0]} - {""})
        else:
            idle, word = idle + 1, "idle"
    elif state in terminal:
        ended += 1
        continue
    else:
        proc, rank, word = "none", 1, "dead"
        ghost += 1
    # Two sessions on one task: the busiest word wins.
    for w_, _, path in by_wt:
        if under(c, w_):
            k = path[len(root.rstrip("/")) + 1:] if path.startswith(root.rstrip("/") + "/") else path
            if WORDS.index(word) < WORDS.index(per_task.get(k, "none")):
                per_task[k] = word
    if dead:
        sid, s = str(r.get("sessionId") or ""), secs(r.get("startedAt"))
        settled = (not any(under(c, w) for w in open_wt)
                   and any(under(c, w) and finished(w, br) for w, br in done_wt))
        if (proc == "none" and (settled or not labels) and c and s is not None
                and s >= (86400 if state == "blocked" and not settled else 600)
                and re.fullmatch(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", sid)
                and not skip & {sid, sid.split("-")[0]}):
            cands.append((-s, sid, age(r.get("startedAt")), "dead", "-"))
        continue
    sid = clean(r.get("id") or str(r.get("sessionId") or "?").split("-")[0])
    where = "" if labels else "  " + clean(cwd or "(no cwd)")
    out.append((rank, task, clean(state), proc, age(r.get("startedAt")), sid + where))

if dead:
    for _, sid, a, cls, task in sorted(cands):
        print(sid, sid.split("-")[0], a, *((cls, task) if stop else ()))
    sys.exit(3 if nopid else 0)
if summary == "1":
    print(working, idle, ghost)
    sys.exit(0)
if summary == "counts":
    print(working, idle, ghost)
    print("tick\t%d" % tick)
    for k in sorted(per_task):
        print(per_task[k] + "\t" + json.dumps(k))
    sys.exit(0)
if summary == "working":
    open_rec = {}
    for line in recs.splitlines():
        s_, st_, p_ = (line.split("\t") + ["", ""])[:3]
        if s_ and p_ and st_ not in ("done", "cancelled"):
            open_rec.setdefault(s_, os.path.basename(p_)[:-3])
    for sid in busy:
        short = sid.split("-")[0]
        print(clean(short or "?"), clean(open_rec.get(sid) or open_rec.get(short) or "unrecorded"))
    sys.exit(0)
w = max([len("TASK")] + [len(o[1]) for o in out])
fmt = "%-" + str(w) + "s  %-9s %-10s %-5s %s"
print(fmt % ("TASK", "STATE", "PROCESS", "AGE", "SESSION"))
for o in sorted(out):
    print(fmt % o[1:])
print("%d working · %d idle · %d dead · %d ended, not listed" % (working, idle, ghost, ended))
