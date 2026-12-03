#!/usr/bin/env bash
# critique-score.sh — plan-architect critiques scored per class against the bundle's own labels
# (answered `Q<n>: advisor:` entries, acknowledged `yolo default` D<n>), closed projects read from
# git history, child tokens split over the receipts each critique child wrote. Read-only. Its output
# is an input to tick-oversight-cost/task-002's lever ranking: "batch or drop critique classes".
#
#   critique-score.sh --bundle <root> [--from <date>] [--to <date>] [--projects-dir <dir>]
#
# Exit: 0 printed · 1 UNKNOWN (no python3, no projects/) · 3 usage · 4 printed, a list unread (named).
# Reasoning: tick-oversight-cost/task-003.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 3

usage() { sed -n '2,7p' "$0" >&2; exit 3; }
unknown() { printf 'critique-score UNKNOWN (%s)\n' "$1"; exit 1; }

bundle=""; from=""; to=""; pdir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case "$1" in
    --bundle) bundle="$2" ;;
    --from) from="$2" ;;
    --to) to="$2" ;;
    --projects-dir) pdir="$2" ;;
    *) usage ;;
  esac
  shift 2
done
ts_re='^[0-9]{4}-[0-9]{2}-[0-9]{2}(T[0-9]{2}:[0-9]{2}(:[0-9]{2})?Z)?$'
for d in "$from" "$to"; do [ -z "$d" ] || [[ $d =~ $ts_re ]] || usage; done
[[ $from =~ T[0-9]{2}:[0-9]{2}Z$ ]] && from="${from%Z}:00Z"
[[ $to =~ T[0-9]{2}:[0-9]{2}Z$ ]] && to="${to%Z}:00Z"
[ -n "$bundle" ] || usage
[ -d "$bundle/projects" ] || unknown "no projects/ under $bundle"
command -v python3 >/dev/null 2>&1 || unknown "no python3"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/critique-score.XXXXXX")" || unknown "no temp dir"
trap 'rm -rf "$TMP"' EXIT

python3 - "$bundle" "$pdir" "$from" "$to" "$HERE" "$TMP" "$AB_LEDGER" "$AB_LEDGER_DIR" <<'PY'
import datetime, glob, hashlib, json, math, os, re, subprocess, sys, urllib.parse

bundle, pdir, frm, to, here, tmp, ledger, ledger_dir = sys.argv[1:9]
FOLD = os.path.join(here, "fold-answers.sh")
CLASSES = ["gate", "ask-human", "none", "deletion", "spend", "credential", "overturn"]
STAMP = re.compile(r"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z)(?: by ([^\n]*?))? · ")
TAG = re.compile(r"^(.*\S) \[class: ([A-Za-z-]+)\]$")
SAW = re.compile(r" · saw: [^·]*$")
NOT_RUN = re.compile(r"^advisor: (?:approach|project) critique — not run \((.*)\)")
NO_CONCERNS = re.compile(r"^advisor: (?:approach|project) critique — no concerns")
YOLO_NOTE = re.compile(r"^yolo default: (D\d+)$")
ISO = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z")


def in_window(stamp):
    if not stamp:
        return not frm and not to
    return (not frm or stamp >= frm) and (not to or stamp < to)


def answered_in_time(stamp):
    return not to or (stamp is not None and stamp < to)


unread = []


def unreadable(what):
    unread.append(what)


def git(*args):
    r = subprocess.run(["git", "-C", bundle] + list(args), capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else ""


def has_key(text, key):
    return re.search(r"(?m)^%s:" % key, text) is not None


def flist(d, text, key):
    if not has_key(text, key):
        return []
    r = subprocess.run(["bash", FOLD, "--list", d["path"], key], capture_output=True, text=True)
    if r.returncode != 0:
        unreadable("%s:%s" % (d["name"], key))
        return []
    return [l for l in r.stdout.split("\n") if l]


def fblock(d, label):
    r = subprocess.run(["bash", FOLD, "--block", label, d["path"]], capture_output=True, text=True)
    if r.returncode == 1:
        return {}
    try:
        if r.returncode == 0:
            return json.loads(r.stdout)
    except ValueError:
        pass
    unreadable("%s:%s" % (d["name"], label))
    return {}


def split_stamp(entry):
    m = STAMP.match(entry)
    return (m.group(1), m.group(2), entry[m.end():]) if m else (None, None, entry)


def concern_key(text):
    text = re.sub(r"^Q\d+: ", "", text)
    text = re.sub(r"^advisor: ", "", text)
    tag = None
    while True:
        s = SAW.sub("", text)
        t = TAG.match(s)
        if t:
            s, tag = t.group(1), tag or t.group(2)
        if s == text:
            break
        text = s
    return " ".join(text.replace(" --- ", " -- ").split()), tag


def norm(s):
    s = re.sub(r"[`*_\"']", "", s.strip().lower())
    return re.sub(r"\s+", " ", s).rstrip(" .;:!")


# Documents
docs = []
live = sorted(d for d in glob.glob(os.path.join(bundle, "projects", "*")) if os.path.isfile(os.path.join(d, "project.md")))
live_slugs = {os.path.basename(d) for d in live}
for d in live:
    slug = os.path.basename(d)
    for p in [os.path.join(d, "project.md")] + sorted(glob.glob(os.path.join(d, "tasks", "*.md"))):
        docs.append({"slug": slug, "src": "live", "path": p, "name": os.path.relpath(p, bundle), "project": p.endswith("/project.md")})
history = 0
gone = {}
for line in git("log", "--diff-filter=D", "--format=%H", "--name-only", "--", "projects/*/project.md").split("\n"):
    if re.fullmatch(r"[0-9a-f]{40}", line):
        sha = line
    elif line.startswith("projects/") and line.endswith("/project.md"):
        slug = line.split("/")[1]
        if slug not in live_slugs and slug not in gone:
            gone[slug] = sha
for slug, sha in sorted(gone.items()):
    names = [n for n in git("ls-tree", "-r", "--name-only", sha + "^", "projects/%s/" % slug).split("\n")
             if n == "projects/%s/project.md" % slug or re.fullmatch(r"projects/%s/tasks/[^/]+\.md" % re.escape(slug), n)]
    if not names:
        continue
    history += 1
    for n in names:
        dest = os.path.join(tmp, "history", n)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        r = subprocess.run(["git", "-C", bundle, "show", "%s^:%s" % (sha, n)], capture_output=True, text=True)
        if r.returncode != 0:
            unreadable("%s@%s" % (n, sha[:12]))
            continue
        with open(dest, "w", encoding="utf-8") as fh:
            fh.write(r.stdout)
        docs.append({"slug": slug, "src": "history", "path": dest, "name": "%s@%s" % (n, sha[:12]), "project": n.endswith("/project.md")})

receipts, questions, harness, dmaps, context_lines = [], [], {}, {}, []
for d in docs:
    try:
        text = open(d["path"], encoding="utf-8").read()
    except (OSError, UnicodeDecodeError):
        unreadable(d["name"])
        continue
    context_lines += text.split("\n")
    if "advisor" not in text and "yolo default" not in text:
        continue
    for e in flist(d, text, "advisor_notes"):
        stamp, _, body = split_stamp(e)
        m = NOT_RUN.match(body)
        if m:
            if in_window(stamp):
                reason = re.sub(r"[^a-z0-9]+", "_", m.group(1).lower()).strip("_") or "unstated"
                harness[reason] = harness.get(reason, 0) + 1
            continue
        if NO_CONCERNS.match(body):
            receipts.append({"stamp": stamp, "src": d["src"], "slug": d["slug"], "kind": "none", "key": "", "cls": None})
            continue
        key, tag = concern_key(body)
        cls = tag if tag else "untagged"
        receipts.append({"stamp": stamp, "src": d["src"], "slug": d["slug"], "kind": "concern", "key": key, "cls": cls})
    if d["project"]:
        dm = dmaps.setdefault(d["slug"], {})
        for e in flist(d, text, "decisions"):
            m = re.match(r"^(D\d+): yolo default \(", split_stamp(e)[2])
            if m:
                dm.setdefault(m.group(1), {"acked": False})
        for e in flist(d, text, "acknowledged_decisions"):
            stamp, login, body = split_stamp(e)
            m = re.match(r"^(D\d+): yolo default \(", body)
            if m and login:
                ans = body.rpartition(" --- ")[2] if " --- " in body else ""
                dm[m.group(1)] = {"acked": True, "stamp": stamp, "answer": ans}
        continue
    for e in flist(d, text, "open_questions"):
        if re.match(r"^Q\d+: advisor: ", e):
            key, tag = concern_key(e.split(" --- ", 1)[0])
            questions.append({"key": key, "tag": tag, "state": "open", "stamp": None, "slug": d["slug"]})
    for e in flist(d, text, "answered_questions"):
        stamp, login, body = split_stamp(e)
        m = re.match(r"^(Q\d+): advisor: ", body)
        if not m or " --- " not in body:
            continue
        qtext, _, answer = body.rpartition(" --- ")
        key, tag = concern_key(qtext)
        q = {"key": key, "tag": tag, "stamp": stamp, "slug": d["slug"], "answer": answer.strip()}
        y = YOLO_NOTE.match(answer.strip())
        if login:
            q.update(state="human", block=fblock(d, m.group(1)))
        elif y:
            q.update(state="yolo", dlabel=y.group(1))
        else:
            continue
        questions.append(q)


def label(q):
    if q["state"] == "open":
        return "question", "unlabelled"
    if q["state"] == "yolo":
        dd = dmaps.get(q["slug"], {}).get(q["dlabel"])
        if not dd or not dd["acked"] or not answered_in_time(dd["stamp"]):
            return "decision", "unlabelled"
        return "decision", "acknowledged" if norm(dd["answer"]) in ("ok", "ack") else "overturned"
    if not answered_in_time(q["stamp"]):
        return "question", "unlabelled"
    a, blk = norm(q["answer"]), q.get("block") or {}
    opts = {n: norm(o) for n, o in blk.get("options", [])}
    if a in ("1", "ok", "ack", "yes") or a == opts.get(1) or (blk.get("recommendation") and a == norm(blk["recommendation"])):
        return "question", "acknowledged"
    if any(n != 1 and a in (o, str(n)) for n, o in opts.items()):
        return "question", "overturned"
    return "question", "changed"


RANK = {"human": 0, "yolo": 1, "open": 2}
best = {}
for q in questions:
    cur = best.get((q["slug"], q["key"]))
    if cur is None or (RANK[q["state"]], q["stamp"] or "~") < (RANK[cur["state"]], cur["stamp"] or "~"):
        best[(q["slug"], q["key"])] = q

concerns = {}
for r in sorted((r for r in receipts if r["kind"] == "concern"), key=lambda r: r["stamp"] or "~"):
    concerns.setdefault((r["slug"], r["key"]), r)
concerns = {k: r for k, r in concerns.items() if in_window(r["stamp"])}
nones = [r for r in receipts if r["kind"] == "none" and in_window(r["stamp"])]

# Critique children
children = []
for meta in sorted(glob.glob(os.path.join(pdir, "*", "*", "subagents", "agent-*.meta.json"))):
    try:
        mj = json.load(open(meta, encoding="utf-8"))
    except (OSError, ValueError):
        continue
    if not re.search(r"(^|:)plan-architect$", str(mj.get("agentType", ""))):
        continue
    usage, final_tool, final_text, end = {}, None, None, ""
    try:
        lines = open(meta[: -len(".meta.json")] + ".jsonl", encoding="utf-8").read().split("\n")
    except OSError:
        lines = []
    for l in lines:
        try:
            o = json.loads(l)
        except ValueError:
            continue
        if not isinstance(o, dict):
            continue
        end = max(end, str(o.get("timestamp") or ""))
        msg = o.get("message") if isinstance(o.get("message"), dict) else {}
        if o.get("type") != "assistant":
            continue
        if isinstance(msg.get("usage"), dict) and msg.get("id"):
            u = msg["usage"]
            usage[msg["id"]] = sum(int(u.get(k) or 0) for k in ("input_tokens", "cache_creation_input_tokens", "output_tokens"))
        for b in msg.get("content") or []:
            if not isinstance(b, dict):
                continue
            if b.get("type") == "tool_use" and b.get("name") == "SubagentHandback":
                inp = b.get("input")
                final_tool = inp.get("message") if isinstance(inp, dict) and isinstance(inp.get("message"), str) else json.dumps(inp)
            elif b.get("type") == "text" and b.get("text"):
                final_text = b["text"]
    final = final_tool if final_tool is not None else (final_text or "")
    session_dir = os.path.dirname(os.path.dirname(meta))
    tick, versions = False, set()
    try:
        ptext = open(session_dir + ".jsonl", encoding="utf-8").read()
        for l in ptext.split("\n"):
            if '"type":"user"' in l.replace(" ", ""):
                tick = "Tick id: `tick-" in l
                break
        versions = set(re.findall(r"/([0-9]+\.[0-9]+\.[0-9]+[^/ \"]*)/scripts/", ptext))
    except OSError:
        pass
    children.append({"tokens": sum(usage.values()) if usage else None, "final": norm(final), "end": end,
                     "words": set(re.findall(r"[a-z0-9][a-z0-9_.-]{3,}", norm(final))), "tick": tick,
                     "versions": versions, "receipts": []})


def gap(stamp, end):
    return abs(secs(stamp) - secs(end))


def secs(s):
    try:
        return datetime.datetime.strptime((s or "")[:19], "%Y-%m-%dT%H:%M:%S").replace(tzinfo=datetime.timezone.utc).timestamp()
    except ValueError:
        return 0


for r in concerns.values():
    words = set(re.findall(r"[a-z0-9][a-z0-9_.-]{3,}", norm(r["key"])))
    scored = [(len(words & c["words"]) / len(words), -gap(r["stamp"], c["end"]), i)
              for i, c in enumerate(children) if words]
    scored = [s for s in scored if s[0] >= 0.6]
    if scored:
        c = children[max(scored)[2]]
        c["receipts"].append(r)
        r["child"] = c
for r in nones:
    free = [(-gap(r["stamp"], c["end"]), i) for i, c in enumerate(children) if not c["receipts"] and "no concerns" in c["final"]]
    if free:
        c = children[max(free)[1]]
        c["receipts"].append(r)
        r["child"] = c
for c in children:
    for r in c["receipts"]:
        r["share"] = None if c["tokens"] is None else c["tokens"] / len(c["receipts"])

# Report
def sha(path):
    try:
        return hashlib.sha256(open(path, "rb").read()).hexdigest()[:16]
    except OSError:
        return "UNKNOWN"


try:
    version = open(os.path.join(here, "..", "VERSION"), encoding="utf-8").read().strip()
except OSError:
    version = "UNKNOWN"
print("critique-score window=%s..%s filter=receipt-stamp answers_until=%s plugin=%s script_sha256=%s critic_sha256=%s "
      "runs=1 labels=escalated-concerns-only rates=question:answered-Q,decision:yolo-default-D-ack unreadable=%d"
      % (frm or "-", to or "-", to or "none", version, sha(os.path.join(here, "critique-score.sh")),
         sha(os.path.join(here, "..", "agents", "plan-architect.md")), len(unread)))
seen = {}
for c in children:
    if c["receipts"]:
        for v in c["versions"]:
            seen[v] = seen.get(v, 0) + 1
if len(seen) > 1:
    for v in sorted(seen):
        print("ruler version=%s children=%d" % (v, seen[v]))
print("projects live=%d history=%d" % (len(live), history))


def cov(rs):
    out = []
    for s in ("live", "history"):
        t = [r for r in rs if r["src"] == s]
        out.append("%s:%d/%d" % (s, sum(1 for r in t if r.get("child")), len(t)))
    out.append("non_tick:%d" % sum(1 for r in rs if r.get("child") and not r["child"]["tick"]))
    return ",".join(out)


def tokens(rs):
    matched = [r for r in rs if r.get("child")]
    unknown = sum(1 for r in matched if r["share"] is None)
    if rs and len(matched) / len(rs) < 0.25:
        return "n/a", unknown
    return str(int(round(sum(r["share"] for r in matched if r["share"] is not None)))), unknown


def rate(n, k):
    return "%.2f" % (k / n) if n else "n/a"


rows = {}
for key, r in concerns.items():
    q = best.get(key)
    src, verdict = label(q) if q else (None, "resolved")
    rows.setdefault(r["cls"], []).append((r, src, verdict))
order = CLASSES + ["untagged"] + sorted("other:" + c for c in rows if c not in CLASSES + ["untagged"])
for name in order:
    cls = name[len("other:"):] if name.startswith("other:") else name
    got = rows.get(cls, [])
    count = {(s, v): sum(1 for _, s2, v2 in got if s2 == s and v2 == v)
             for s in ("question", "decision") for v in ("acknowledged", "changed", "overturned")}
    t, unk = tokens([r for r, _, _ in got])
    print("class=%s concerns=%d resolved=%d unlabelled=%d %s tokens=%s tokens_unknown=%d coverage=%s" % (
        name, len(got), sum(1 for _, _, v in got if v == "resolved"), sum(1 for _, _, v in got if v == "unlabelled"),
        " ".join("%s=question:%d,decision:%d" % (v, count[("question", v)], count[("decision", v)])
                 for v in ("acknowledged", "changed", "overturned")),
        t, unk, cov([r for r, _, _ in got])))
    for s in ("question", "decision"):
        n = sum(count[(s, v)] for v in ("acknowledged", "changed", "overturned"))
        print("class=%s source=%s cases=%d band=%s %s" % (
            name, s, n, "±%.2f" % (1 / math.sqrt(n)) if n else "n/a",
            " ".join("%s_rate=%s" % (v, rate(n, count[(s, v)])) for v in ("acknowledged", "changed", "overturned"))))

orphans = {}
receipt_keys = {(r["slug"], r["key"]) for r in receipts if r["kind"] == "concern"}
for key, q in sorted(best.items()):
    if key in receipt_keys:
        continue
    if (q["state"] == "open" and (frm or to)) or (q["state"] != "open" and not in_window(q["stamp"])):
        continue
    orphans.setdefault(q["tag"] or "untagged", []).append(label(q))
for tag in sorted(orphans):
    got = orphans[tag]
    print("orphan=%s concerns=%d unlabelled=%d %s" % (
        tag, len(got), sum(1 for _, v in got if v == "unlabelled"),
        " ".join("%s=question:%d,decision:%d" % (v, sum(1 for s, v2 in got if s == "question" and v2 == v),
                                                   sum(1 for s, v2 in got if s == "decision" and v2 == v))
                 for v in ("acknowledged", "changed", "overturned"))))

nt, nu = tokens(nones)
print("no_concerns receipts=%d tokens=%s tokens_unknown=%d coverage=%s" % (len(nones), nt, nu, cov(nones)))
allr = list(concerns.values()) + nones
print("tokens critique_children=%d matched_children=%d receipts=%d matched=%d tokens_unknown=%d coverage=%s" % (
    len(children), sum(1 for c in children if c["receipts"]), len(allr), sum(1 for r in allr if r.get("child")),
    sum(1 for r in allr if r.get("child") and r["share"] is None), cov(allr)))
print("harness not_run=%d%s" % (sum(harness.values()), "".join(" %s=%d" % kv for kv in sorted(harness.items()))))

for p in [os.path.join(bundle, ledger)] + sorted(glob.glob(os.path.join(bundle, ledger_dir, "**", "*"), recursive=True)):
    if os.path.isfile(p):
        try:
            context_lines += open(p, encoding="utf-8", errors="replace").read().split("\n")
        except OSError:
            pass
ctx = {"dispatch_refused": "dispatch refused:", "stalled_stop": " stalled stop ", "dead_tick": "ended with no ledger entry"}
counts = {k: 0 for k in ctx}
for l in context_lines:
    for k, needle in ctx.items():
        if needle in l:
            m = ISO.search(l)
            if in_window(m.group(0) if m else None):
                counts[k] += 1
print("tick_context %s" % " ".join("%s=%d" % kv for kv in counts.items()))
print("unreadable count=%d%s" % (len(unread), "".join(" " + urllib.parse.quote(u, safe="/:@._-") for u in unread)))
sys.exit(4 if unread else 0)
PY
