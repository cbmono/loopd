# answered_jobs.py — which `needs` lines of a role session only ask for a `Q<n>` its own task has
# already answered (loopd-core task-068)? One line shape closes: `Q<n>: …` or `answer Q<n>…`, one
# plain clause in that entry's own words, an optional `then merge PR #<n>` of the task's `pr:`. Else an owner job.
# Imported by session-handoff.sh (filing, --owed), handoff-evidence.py and tick-delta.sh.
#   python3 answered_jobs.py <task-doc> <session uuid> <hand-off id>   the needs lines on stdin
#     exit 0: the closed `Q<n>`s, then their answers, then each line still open · 1 none closes
# Reasoning: docs/pm-design.md#step-4. Verified by tests/session-handoff.test.sh.
import os, re, subprocess, sys, unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
STAMP = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z(?: by [^\n]*?)? · ")
QS = r"Q\d+(?:(?:, and |, | and | & )Q\d+)*"
LINE = re.compile(r"(?:Q\d+(?=:)|(?i:answer) %s)(?P<rest>.*)$" % QS)
MERGE = re.compile(r",? then merge PR #(\d+)\.?$")
CLAUSE = re.compile(
    r"[,;:·—–|()&+`>→]|[.!?]\s|\s[-/]+\s"
    r"|\b(?:then|and|also|plus|but|so|next|before|after|once|when|while|until|unless|if|merge)\b", re.I)
PLAIN = re.compile(r"[\w\s.?!/'\"%#-]*")
SMALL = set("a an the this that it its of in on at as for to with or is be".split())
FILED = re.compile(r"needs handed off ([0-9a-f-]+) · hand-off ([0-9a-f]{8}-[0-9a-f]{8}) · (Q\d+)\b(.*)$")
CLOSED = re.compile(r" · (all )?closed (Q\d+(?: Q\d+)*) · ")
JOIN = " · "


def listed(task, key):
    r = subprocess.run(["bash", os.path.join(HERE, "fold-answers.sh"), "--list", task, key],
                       stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, check=True)
    return [STAMP.sub("", e, count=1) for e in r.stdout.splitlines()]


def words(t):
    return set(re.findall(r"\w+", unicodedata.normalize("NFKC", t).casefold())) - SMALL


def answer_of(q, answered, open_q):
    """The one answer `q` has, or None: unanswered, asked twice, reopened, or a `do:` entry."""
    label = re.compile(r"(?:advisor: )?%s: " % q)
    hits = [e for e in answered if label.match(e)]
    if len(hits) != 1 or hits[0].startswith(q + ": do:") or any(label.match(e) for e in open_q):
        return None
    return hits[0].rpartition(" --- ")[2].strip() if " --- " in hits[0] else None


class Task:
    def __init__(self, path):
        src = open(path, encoding="utf-8").read()
        end = src.find("\n---", 3)
        self.fm, self.notes = src[:end], src[end + 4:].split("\n")
        self.answered, self.open_q = listed(path, "answered_questions"), listed(path, "open_questions")
        tasks = os.path.dirname(os.path.abspath(path))
        stem, project = os.path.basename(path)[:-3], os.path.basename(os.path.dirname(tasks))
        own = {stem} | set(re.findall(r"^task-\d+", stem))
        own |= {project + "/" + n for n in own} | {project + "/tasks/" + stem, "projects/" + project + "/tasks/" + stem}
        self.own = own | {n + ".md" for n in own}
        pr = re.search(r"^pr:.*(?:\n[ \t-].*)*", self.fm, re.M)
        self.prs = set(re.findall(r"/pull/(\d+)", pr.group(0))) if pr else set()

    def value(self, key):
        m = re.search(r"^%s:[ \t]*([^\s#]*)" % key, self.fm, re.M)
        return m.group(1).strip("\"'") if m else ""

    def routable(self, hid):
        """Whether --owed can name who takes the round: a `* DISPATCH` role above the hand-off."""
        at = next((i for i, l in enumerate(self.notes) if "· hand-off %s ·" % hid in l), len(self.notes))
        roles = [m.group(1) for m in (re.match(r"\* DISPATCH \S+ · ([^ ·]+) ·", l) for l in self.notes[:at]) if m]
        return bool(roles) and (roles[-1] != "qa-reviewer" or bool(self.value("assignee")))

    def closed_before(self, uuid, hid):
        """Every `Q<n>` already closed for this session, or for the one a resume forked it from."""
        line = {uuid.split("-")[0]}
        for l in reversed(self.notes):
            m = re.search(r"\bresumed ([0-9a-f]{8})[0-9a-f-]* for hand-off ([0-9a-f]{8})-", l)
            if m and m.group(1) in line:
                line.add(m.group(2))
        seen = set()
        for m in (FILED.search(l) for l in self.notes):
            if not m or m.group(1).split("-")[0] not in line or m.group(2) == hid:
                continue
            c = CLOSED.search(m.group(4))
            seen |= set(c.group(2).split()) if c else set()
            for e in self.answered + self.open_q:
                if e.startswith(m.group(3) + ": do: ") and "hand-off " + m.group(2) in e:
                    seen |= set(re.findall(r"(?:^|%s)(Q\d+): " % JOIN, e.rpartition(" --- ")[2]))
        return seen

    def asks(self, line):
        """The `Q<n>`s an answer-only line names, else []: text no named entry holds is another job."""
        m = LINE.match(line)
        if not m:
            return []
        refs = re.findall(r"[\w./-]*task-\d[\w./-]*", line, re.I)
        if any(r.strip("./") not in self.own for r in refs) or re.search(r"\btasks?[\s#]+\d", line, re.I):
            return []
        rest = m.group("rest")
        t = MERGE.search(rest)
        if t and t.group(1) in self.prs:
            rest = rest[:t.start()]
        w = re.match(r" (?:in|on|of) (\S+?)(?=[:.]?$|: )", rest)
        if w and w.group(1) in self.own:
            rest = rest[w.end():]
        if not re.match(r"\.?$|: ", rest) or not PLAIN.fullmatch(rest[1:]) or CLAUSE.search(rest[1:].rstrip(".?! ")):
            return []
        qs = list(dict.fromkeys(re.findall(r"(?<![A-Za-z0-9])Q\d+", line)))
        held = {w for e in self.answered if re.match(r"(?:advisor: )?(%s): " % "|".join(qs), e) for w in words(e)}
        return qs if words(rest) <= held | {q.casefold() for q in qs} else []

    def plan(self, lines, uuid, hid):
        """-> ({closed Q<n>: its answer}, the lines still open)."""
        closed, left = {}, []
        seen = self.closed_before(uuid, hid) if self.routable(hid) else None
        for l in lines:
            got = {q: answer_of(q, self.answered, self.open_q) for q in self.asks(l)}
            if seen is None or not got or not all(got.values()) or seen & set(got):
                left.append(l)
            else:
                closed.update(got)
        return closed, left


def text(answers):
    return JOIN.join("%s: %s" % qa for qa in answers.items())


def stored(task, store, hid):
    """The answers that close an open hand-off filed while its `Q<n>`s were open, else {}."""
    try:
        lines = open(os.path.join(store, hid + ".txt"), encoding="utf-8").read().split("\n")[1:]
    except OSError:
        return {}
    jobs = [l[len("filed job "):] for l in lines if l.startswith("filed job ")]
    if not jobs or not all(LINE.match(j) for j in jobs) or os.path.exists(os.path.join(store, hid + ".by")):
        return {}
    try:
        t = Task(task)
    except (OSError, subprocess.CalledProcessError):
        return {}
    uuid = next((m.group(1) for m in (FILED.search(l) for l in t.notes) if m and m.group(2) == hid), None)
    if not uuid or t.value("status") in ("done", "cancelled"):
        return {}
    closed, left = t.plan(jobs, uuid, hid)
    return {} if left else closed


def resume_text(task, hid, answer):
    """The human's answer to a mixed hand-off, then each answer its filing closed."""
    t = Task(task)
    c = next((CLOSED.search(m.group(4)) for m in (FILED.search(l) for l in t.notes) if m and m.group(2) == hid), None)
    if not c or c.group(1):
        return answer
    got = {q: answer_of(q, t.answered, t.open_q) for q in c.group(2).split()}
    return JOIN.join([answer] + [text({q: a}) for q, a in got.items() if a])


if __name__ == "__main__":
    closed, left = Task(sys.argv[1]).plan([l for l in sys.stdin.read().split("\n") if l.strip()], *sys.argv[2:4])
    if not closed:
        sys.exit(1)
    print("\n".join([" ".join(closed), text(closed)] + left))
