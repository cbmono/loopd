"""handoff-evidence.py — `session-handoff.sh --evidence`: close an open hand-off whose every
job (each `filed job` line) names a URL and every URL has evidence: a PR open at filing (its
`filed pr` record) and MERGED now, or a workflow's run on this repo's default branch, not from
a pull request, concluding `success` after the hand-off's stamp whose head contains the commit
the hand-off waited on; or one whose every `filed job` line is the CLI's transport error
(transport_error.py), or asks only for a `Q<n>` answered since (answered_jobs.py), with no read. Anything else, or any failed read, keeps it open and writes nothing.
10 URLs per hand-off, 20 needing reads per call; one batched PR read (pr-states.sh); run reads
share one 10 s budget. Exit 0 · 2 a close that could not be written.
Reasoning: docs/pm-design.md#step-4. Verified by tests/session-handoff.test.sh."""
import json
import os
import re
import subprocess
import sys
import time
from urllib.parse import quote

import answered_jobs
from transport_error import transport_only

CAP, MAX_URLS, MAX_HANDOFFS = 10, 10, 20
PR = re.compile(r"https://(github\.com)/([\w.-]+)/([\w.-]+)/pull/(\d+)")
RUN = re.compile(r"https://(github\.com)/([\w.-]+)/([\w.-]+)/actions/(?:(runs)/(\d+)|(workflows)/([\w.-]*[\w-]))")
SHA = re.compile(r"[0-9a-f]{40}")
here, store_rel, tasks = sys.argv[1], sys.argv[2], sys.argv[3:]
CAP = int(os.environ["PR_STATES_CAP"]) if os.environ.get("PR_STATES_CAP", "").isdigit() else CAP
DEADLINE = None


class Unknown(Exception):
    pass


def gh(host, path, jq=None):
    cmd = ["gh", "api", "--hostname", host, path] + (["--jq", jq] if jq else [])
    left = DEADLINE - time.monotonic()
    try:
        if left <= 0:
            raise OSError()
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=left, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.TimeoutExpired):
        raise Unknown()
    if r.returncode != 0 or not r.stdout.strip():
        raise Unknown()
    return r.stdout.strip()


def root_of(task):
    root = os.path.abspath(os.path.join(os.path.dirname(task), "..", "..", ".."))
    return root if os.path.isfile(os.path.join(root, "instance.config.json")) else os.getcwd()


def task_prs(src):
    fm = src.split("\n---", 1)[0]
    m = re.search(r"^pr:(.*(?:\n[ \t-].*)*)", fm, re.M)
    return sorted(u for u in set(re.findall(r"https://[^\] ,\"']+/pull/[0-9]+", m.group(1))) if PR.fullmatch(u)) if m else []


def waited(h, host, owner, repo):
    commits = [h["merge"][u] for u in h["prs"]
               if PR.fullmatch(u).group(1, 2, 3) == (host, owner, repo) and SHA.fullmatch(h["merge"].get(u, ""))]
    if commits:
        return commits
    pairs = zip(h["task_prs"], h["heads"]) if len(h["task_prs"]) == len(h["heads"]) == 1 else []
    return [t for u, t in pairs if PR.fullmatch(u).group(1, 2, 3) == (host, owner, repo) and SHA.fullmatch(t)]


def run_green(h, m):
    host, owner, repo = m.group(1, 2, 3)
    kind, ref = (m.group(4), m.group(5)) if m.group(4) else (m.group(6), m.group(7))
    commits = waited(h, host, owner, repo)
    if not commits:
        return "no-commit"
    base = "repos/%s/%s" % (owner, repo)
    wf = gh(host, "%s/actions/runs/%s" % (base, ref), ".workflow_id") if kind == "runs" else ref
    if not re.fullmatch(r"[\w.-]+", wf):
        raise Unknown()
    default = gh(host, base, ".default_branch")
    runs = json.loads(gh(host, "%s/actions/workflows/%s/runs?branch=%s&per_page=10" % (base, wf, quote(default, safe=""))))
    runs = sorted((r for r in runs.get("workflow_runs", []) if str(r.get("created_at", "")) > h["stamp"]
                   and r.get("head_branch") == default and not str(r.get("event", "pull_request")).startswith("pull_request")
                   and str((r.get("head_repository") or {}).get("full_name", "")).lower() == base[6:].lower()),
                  key=lambda r: r["created_at"], reverse=True)
    for r in runs:
        head = str(r.get("head_sha", ""))
        if all(c == head or gh(host, "%s/compare/%s...%s" % (base, c, head), ".status") in ("ahead", "identical")
               for c in commits):
            return None if (r.get("status"), r.get("conclusion")) == ("completed", "success") else "run-not-success"
    return "no-run"


def handoffs():
    for task in tasks:
        root = root_of(task)
        try:
            src = open(task, encoding="utf-8").read()
            open_q = subprocess.run(["bash", os.path.join(here, "fold-answers.sh"), "--list", task, "open_questions"],
                                    capture_output=True, text=True, check=True).stdout.splitlines()
        except (OSError, subprocess.CalledProcessError):
            print("session-handoff: cannot read %s" % task, file=sys.stderr)
            continue
        for e in open_q:
            m = re.match(r"(Q\d+): do: (?:finish the agent's|chore) hand-off ([0-9a-f]{8}-[0-9a-f]{8})\b", e)
            if not m or " --- " in e:
                continue
            q, hid = m.groups()
            yield task, root, src, e, q, hid


def assess(task, root, src, entry, q, hid):
    note = re.search(r"^\* (\S+) needs handed off \S+ · hand-off %s · %s\b.*?(?: · heads (.*))?$" % (hid, q), src, re.M)
    try:
        lines = open(os.path.join(root, store_rel, hid + ".txt"), encoding="utf-8").read().split("\n")
    except OSError:
        return None, "no-text"
    if not note:
        return None, "no-note"
    needs, filed = lines[0], {}
    jobs = [l[len("filed job "):] for l in lines[1:] if l.startswith("filed job ")]
    if transport_only(jobs):
        return {"task": task, "root": root, "entry": entry, "q": q, "hid": hid, "transport": True}, None
    answers = answered_jobs.stored(task, os.path.join(root, store_rel), hid)
    if answers:
        return {"task": task, "root": root, "entry": entry, "q": q, "hid": hid, "answers": answers}, None
    for l in lines[1:]:
        f = l.split()
        if len(f) == 6 and f[:2] == ["filed", "pr"]:
            filed[f[2]] = f[3]
    prs = list(dict.fromkeys(m.group(0) for m in PR.finditer(needs)))
    runs = list(dict.fromkeys(m.group(0) for m in RUN.finditer(needs)))
    if not prs + runs:
        return None, "no-url"
    if len(prs + runs) > MAX_URLS:
        return None, "over-bound"
    if not jobs:
        return None, "unrecorded"
    for job in (j for line in jobs for j in re.split(r";|(?<=[.!?])\s+", line)):
        if re.search(r"[A-Za-z]{2}", job) and not (PR.search(job) or RUN.search(job)):
            return None, "no-url"
    for u in prs:
        if filed.get(u) != "OPEN":
            return None, "unrecorded" if u not in filed else "not-open-at-filing"
    return {"task": task, "root": root, "entry": entry, "q": q, "hid": hid, "prs": prs, "runs": runs,
            "stamp": note.group(1), "heads": (note.group(2) or "").split(), "task_prs": task_prs(src), "merge": {}}, None


def close(h, note):
    r = subprocess.run(["bash", os.path.join(here, "fold-answers.sh"), "--clear", h["entry"], note, h["task"]],
                       cwd=h["root"], capture_output=True, text=True)
    if r.returncode != 0:
        print("session-handoff: could not close hand-off %s in %s" % (h["hid"], h["task"]), file=sys.stderr)
        return 1
    print("closed %s %s" % (h["hid"], h["q"]))
    return 0


def close_answered(h):
    """Closed, its text is stored as a filing that closed every job stores it: a repeat then files."""
    if close(h, answered_jobs.text(h["answers"])):
        return 1
    path = os.path.join(h["root"], store_rel, h["hid"] + ".txt")
    old = open(path, encoding="utf-8").read()
    with open(path[:-len(".txt")] + ".closed", "a", encoding="utf-8") as fh:
        fh.write(old)
    kept = [l for l in old.split("\n") if l.startswith("closed job ")]
    with open(path, "w", encoding="utf-8") as fh:
        fh.write("\n".join([""] + kept + ["closed job " + q for q in h["answers"]]) + "\n")
    return 0


def main():
    pending, failed = [], 0
    for args in handoffs():
        h, why = assess(*args)
        if h and h.get("transport"):
            failed |= close(h, "closed: transport error, no owner job")
        elif h and h.get("answers"):
            failed |= close_answered(h)
        elif h and len(pending) >= MAX_HANDOFFS:
            print("deferred %s" % args[5])
        elif h:
            pending.append(h)
        else:
            print("open %s %s" % (args[5], why))
    urls = list(dict.fromkeys(u for h in pending for u in h["prs"]))
    states = {}
    if urls:
        r = subprocess.run(["bash", os.path.join(here, "pr-states.sh")] + urls, capture_output=True, text=True)
        if r.returncode != 0:
            for h in pending:
                print("open %s unknown" % h["hid"])
            return 0
        for l in r.stdout.splitlines():
            u, st, _, merge = l.split()
            states[u] = (st, merge)
    global DEADLINE
    DEADLINE = time.monotonic() + CAP
    for h in pending:
        if any(states[u][0] != "MERGED" for u in h["prs"]):
            print("open %s pr-not-merged" % h["hid"])
            continue
        h["merge"] = {u: states[u][1] for u in h["prs"]}
        why = None
        try:
            for u in h["runs"]:
                why = run_green(h, RUN.fullmatch(u))
                if why:
                    break
        except (Unknown, ValueError, KeyError, TypeError):
            why = "unknown"
        if why:
            print("open %s %s" % (h["hid"], why))
            continue
        failed |= close(h, "closed on evidence: " + " ".join(h["prs"] + h["runs"]))
    return 2 if failed else 0


sys.exit(main())
