#!/usr/bin/env bash
#
# fold-answers.sh — move every ` --- `-answered `open_questions` entry (`--keys`: SRC) into
# `answered_questions` (DST, created if absent), stamped `<ISO 8601> by <login> · <entry verbatim>`.
#
#   Usage: fold-answers.sh [--instance DIR] [--keys SRC DST] [--answer <entry> <text>] <doc>
#          fold-answers.sh --list <task-doc> <frontmatter-key>   # read-only
#          fold-answers.sh --block Q<n> <task-doc>   # read-only: the ### Q<n> block as JSON (`deadline` when it has one, `hash` while Q<n> is open), exit 1 if absent
#          fold-answers.sh --hash Q<n> <task-doc>    # read-only: the shown-hash, the open entry, then the raw block; exit 1 if Q<n> is not open
#          fold-answers.sh --hash D<n> <project.md>  # read-only: the shown-hash of the unanswered `decisions:` entry, then it; exit 1 if none
#          fold-answers.sh [--keys SRC DST] --add <doc> <entry>...  # append, skipping any open or answered
#          fold-answers.sh --sweep <entry> <note> <doc>  # append ` · sweep: <note>` to one open entry, fold nothing
#          fold-answers.sh --clear <entry> <note> <doc>  # move that one entry as `<ISO 8601> · <entry> --- <note>`: no human answered, so no `by`
#          fold-answers.sh [--keys SRC DST] --answer-only <entry> <text> <doc>  # append ` --- <text>` to one unanswered entry, move nothing
# `--answer` appends ` --- <text>` to that one open entry first (answer.sh's in-session answer).
# Exit: 0 done (nothing to move is also 0) · 2 usage · 3 a list it could not round-trip,
# nothing written · 4 the move would leave one entry in BOTH lists, or `--add` would give one
# `D<n>` label to two entries, nothing written.
#
# THE MECHANICAL MOVE ONLY. Baking the answer into `# Context` or a criterion is the
# model's, before this runs; this script neither writes nor checks it.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '6,15p' "$0" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "fold-answers: python3 is required" >&2; exit 2; }

inst="."; doc=""; src_key="open_questions"; dst_key="answered_questions"; list_key=""; ans_entry=""; ans_text=""; block_label=""; hash_mode=""; add_json=""; sweep_entry=""; sweep_note=""; clear_entry=""; clear_note=""; only_entry=""; only_text=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    --list)     [ $# -ge 3 ] || usage; doc="$2"; list_key="$3"; shift 3 ;;
    --keys)     [ $# -ge 3 ] && [[ "$2" =~ ^[a-z_]+$ && "$3" =~ ^[a-z_]+$ && "$2" != "$3" ]] || usage
                src_key="$2"; dst_key="$3"; shift 3 ;;
    --answer)   [ $# -ge 3 ] || usage; ans_entry="$2"; ans_text="$3"; shift 3 ;;
    --sweep)    [ $# -ge 3 ] || usage; sweep_entry="$2"; sweep_note="$3"; shift 3 ;;
    --clear)    [ $# -ge 3 ] || usage; clear_entry="$2"; clear_note="$3"; shift 3 ;;
    --answer-only) [ $# -ge 3 ] || usage; only_entry="$2"; only_text="$3"; shift 3 ;;
    --block|--hash) [ $# -ge 3 ] && { [[ "$2" =~ ^Q[0-9]+$ ]] || [[ "$1$2" =~ ^--hashD[0-9]+$ ]]; } || usage
                block_label="$2"; doc="$3"; hash_mode="${1#--}"; shift 3 ;;
    # The ONE writer of a new entry, so it goes through the parser that round-trips.
    --add)      [ $# -ge 3 ] || usage; doc="$2"; shift 2
                add_json="$(python3 -c 'import json, sys; print(json.dumps(sys.argv[1:]))' "$@")" || usage
                set -- ;;
    -h|--help)  usage ;;
    -*)         usage ;;
    *)          [ -z "$doc" ] || usage; doc="$1"; shift ;;
  esac
done
[ -n "$doc" ] && [ -r "$doc" ] || { echo "fold-answers: no readable task document given" >&2; exit 2; }

# **`by <login>` names the human whose answer it was**, and it is never the model's to pick:
# `--author` attributes a reply that arrived as a ` --- ` line in a commit (its git author's
# email resolves through `people`, so a reply pushed from the OTHER clone attributes to the
# other human, not to whoever's loop folded it in), `--self` where the answer was given in
# session. Unattributable prints `<unknown>` and is written as-is — an omitted stamp is
# indistinguishable from a decision nobody made. `SCHEMA.md` → "Decisions name the human".
#
# WHICH OF THE TWO IS DECIDED PER ENTRY, never once for the whole document: one fold can
# carry an answer that arrived in a commit AND one given in this session, and a single
# document-level test stamps the second with the first one's human. The COMMITTED
# `open_questions` is the discriminator — an entry already there belongs to that commit's
# author; one that exists in the working tree alone was answered in this session. An
# unresolvable author stays `<unknown>` rather than being stamped with whoever's loop is
# folding it.
login_self="<unknown>"; login_author="<unknown>"; committed_state="absent"; committed_file=""
if [ -z "$list_key$block_label$add_json$sweep_entry$clear_entry$only_entry" ] && [ -x "$HERE/decision-stamp.sh" ]; then
  committed_file="$(mktemp -t fold-answers.XXXXXX)"; head_doc="$(mktemp -t fold-answers-head.XXXXXX)"
  trap 'rm -f "$committed_file" "$head_doc"' EXIT
  login_self="$(bash "$HERE/decision-stamp.sh" --instance "$inst" --self 2>/dev/null || true)"
  [ -n "$login_self" ] || login_self="<unknown>"
  if git -C "$(dirname "$doc")" show "HEAD:./$(basename "$doc")" > "$head_doc" 2>/dev/null; then
    # Read through this script's own `--list`, so the committed copy is scanned by the one
    # parser. A list it refuses leaves every entry unattributable rather than mis-attributed.
    if bash "$HERE/$(basename "$0")" --list "$head_doc" "$src_key" > "$committed_file" 2>/dev/null; then
      committed_state="read"
      login_author="$(bash "$HERE/decision-stamp.sh" --instance "$inst" --author "$doc" 2>/dev/null || true)"
      [ -n "$login_author" ] || login_author="<unknown>"
    else
      committed_state="unknown"
    fi
  fi
fi

python3 - "$doc" "$list_key" "$login_self" "$login_author" "$committed_state" \
         "$committed_file" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$ans_entry" "$ans_text" "$block_label" "$add_json" "$src_key" "$dst_key" "$sweep_entry" "$sweep_note" "$clear_entry" "$clear_note" "$only_entry" "$only_text" "$hash_mode" <<'PY'
import hashlib, json, os, re, sys, tempfile

ESCAPES = {"n": "\n", "t": "\t", '"': '"', "\\": "\\", "/": "/"}

path, list_key = sys.argv[1], sys.argv[2]
login_self, login_author, committed_state, committed_file, stamp, ans_entry, ans_text, block_label, add_json, SRC, DST, sweep_entry, sweep_note, clear_entry, clear_note, only_entry, only_text, hash_mode = sys.argv[3:21]
src = open(path, encoding="utf-8").read()


def die(code, msg):
    sys.stderr.write("fold-answers: %s\n" % msg)
    sys.exit(code)


def frontmatter(text):
    if not text.startswith("---\n"):
        die(3, "no frontmatter")
    end = text.find("\n---", 3)
    if end < 0:
        die(3, "unterminated frontmatter")
    return 4, end + 1


FM_START, FM_END = frontmatter(src)


def scan_dq(text, i, key=""):
    """The body of a double-quoted scalar, from just past its opening quote."""
    n = len(text)
    buf = []
    while True:
        if i >= n:
            die(3, "unterminated double-quoted entry in %s" % (key or "the list"))
        c = text[i]
        if c == "\\":
            if i + 1 >= n:
                die(3, "trailing escape")
            nxt = text[i + 1]
            # ONLY THE ESCAPES emit() CAN REPRODUCE. A `\u263A` would otherwise read
            # as `u263A` and re-parse to `u263A`, so the round-trip guard — which
            # uses this same scanner — cannot see that the backslash was dropped.
            if nxt not in ESCAPES:
                die(3, "unsupported escape \\%s in %s" % (nxt, key or "the list"))
            buf.append(ESCAPES[nxt])
            i += 2
            continue
        if c == '"':
            return "".join(buf), i + 1
        buf.append(c)
        i += 1


def scan_sq(text, i, key=""):
    """The body of a single-quoted scalar, from just past its opening quote."""
    n = len(text)
    buf = []
    while True:
        if i >= n:
            die(3, "unterminated single-quoted entry in %s" % (key or "the list"))
        if text[i] == "'":
            if i + 1 < n and text[i + 1] == "'":
                buf.append("'")
                i += 2
                continue
            return "".join(buf), i + 1
        buf.append(text[i])
        i += 1


def scan_flow(text, i, key=""):
    """A real scanner for a YAML flow sequence of scalars: returns (entries, end_index).

    `key` is the frontmatter key being scanned, and it is a PARAMETER rather than the
    module global it used to read: the global is set only by `--list`, so on the main
    path every refusal below named the empty string and the operator was told a list
    they could not identify was not a flow list.

    Quoted scalars are consumed by their own grammar, which is the whole point — a
    bracket, a comma or a ` --- ` inside an entry is data, and every hand-rolled
    split on this shape has cut an entry in half on exactly one of the three."""
    n = len(text)
    while i < n and text[i] in " \t\n":
        i += 1
    if i >= n or text[i] != "[":
        die(3, "%s is not a flow list" % (key or "the list"))
    i += 1
    out = []
    while True:
        while i < n and text[i] in " \t\n,":
            i += 1
        if i >= n:
            die(3, "unterminated flow list in %s" % (key or "the list"))
        if text[i] == "]":
            return out, i + 1
        if text[i] == '"':
            v, i = scan_dq(text, i + 1, key)
            out.append(v)
        elif text[i] == "'":
            v, i = scan_sq(text, i + 1, key)
            out.append(v)
        else:
            j = i
            while j < n and text[j] not in ",]\n":
                j += 1
            v = text[i:j].strip()
            if v:
                out.append(v)
            i = j


def scan_block(text, i, key):
    """A block sequence (`key:` then `  - entry` lines): returns (entries, end_index, comment).

    `i` is the rest of the key line. Its comment is returned so a rewrite keeps it. An
    indented line that is not an entry — a continuation, a nested mapping — is a refusal:
    the rewrite would leave it stranded under whatever entry it emits last. Entries at
    column 0 are valid YAML too; a block mixing both indents is a refusal."""
    line_end = text.find("\n", i)
    if line_end < 0:
        line_end = len(text)
    rest = text[i:line_end].strip()
    if rest and not rest.startswith("#"):
        die(3, "%s is neither a flow nor a block list" % key)
    out, end, pos, col0 = [], line_end, line_end + 1, None
    SPANS[key] = spans = []
    while pos < FM_END:
        nl = text.find("\n", pos)
        if nl < 0:
            nl = len(text)
        line = text[pos:nl]
        m = re.match(r"[ \t]*-(?:[ \t]+|$)", line)
        if m:
            if col0 is None:
                col0 = line[0] == "-"
            elif col0 != (line[0] == "-"):
                die(3, "%s mixes column-0 and indented entries" % key)
        else:
            if not line.strip():
                pos = nl + 1
                continue
            if line[0] in " \t":
                die(3, "%s has an indented line that is not a list entry" % key)
            break
        k = pos + m.end()
        if k < nl and text[k] in "\"'":
            v, k = (scan_dq if text[k] == '"' else scan_sq)(text, k + 1, key)
            if "\n" in text[pos:k]:
                die(3, "a quoted entry in %s spans lines" % key)
            tail = text[k:nl].strip()
            if tail and not tail.startswith("#"):
                die(3, "text after a quoted entry in %s" % key)
            spans.append((pos + m.end(), k))
        else:
            cut = re.split(r"[ \t]#", text[k:nl], 1)[0]
            v = cut.strip()
            if not v:
                die(3, "an empty entry in %s" % key)
            spans.append((k + len(cut) - len(cut.lstrip()), k + len(cut.rstrip())))
        out.append(v)
        end, pos = nl, nl + 1
    return out, end, (rest if rest.startswith("#") else "")


SPANS = {}


def find_key(key):
    m = re.search(r"(?m)^%s:" % re.escape(key), src[FM_START:FM_END])
    if not m:
        return None
    return FM_START + m.end()


def read(key):
    """(entries, at, end, comment) — `at` is just past the colon, so a rewrite owns the
    whole value whichever form it was, and either form may be written back."""
    at = find_key(key)
    if at is None:
        return None, None, None, ""
    j = at
    while j < FM_END and src[j] in " \t":
        j += 1
    if src[j:j + 1] == "[":
        entries, end = scan_flow(src, j, key)
        return entries, at, end, ""
    entries, end, comment = scan_block(src, j, key)
    return entries, at, end, comment


def emit(entries, comment=""):
    """SCHEMA.md's form: `[ ]` when empty, else one quoted entry per line."""
    head = " [ ]" if not entries else ""
    if comment:
        head += "  " + comment
    lines = []
    for e in entries:
        if "\n" in e:
            die(3, "an entry contains a newline; refusing to write a damaged list")
        lines.append('\n  - "%s"' % e.replace("\\", "\\\\").replace('"', '\\"'))
    return head + "".join(lines)


def write_out(out):
    """Written beside the document and renamed over it: opening `path` for writing
    truncates it first, so an interrupted write leaves a task document with half its
    frontmatter."""
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(os.path.abspath(path)), prefix=".fold-answers.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(out)
            fh.flush()
            os.fsync(fh.fileno())
        os.chmod(tmp, os.stat(path).st_mode & 0o7777)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


if add_json:
    # `--add`: append entries to `open_questions`, creating the key — and an empty
    # `answered_questions`, which the later fold of an acknowledged entry refuses without.
    # An entry already open is skipped, so a re-run adds nothing. ` --- ` would read as
    # an answer, so it is refused rather than rewritten.
    adds = json.loads(add_json)
    for e in adds:
        if not e.strip() or "\n" in e or " --- " in e:
            die(3, "an entry to add must be one non-empty line without ` --- `")
    open_q, o_at, o_end, o_cmt = read(SRC)
    have = list(open_q or [])
    ans_q = read(DST)[0] or []
    seen = {e.split(" --- ", 1)[0] for e in have} | {
        re.sub(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z(?: by [^\n]*?)? · ", "", a, count=1).split(" --- ", 1)[0]
        for a in ans_q}
    new_q = have + [e for i, e in enumerate(adds) if e not in seen and e not in adds[:i]]
    taken = {m.group(0) for m in (re.match(r"D\d+(?=: )", e) for e in seen) if m}
    for e in new_q[len(have):]:
        m = re.match(r"D\d+(?=: )", e)
        if m and m.group(0) in taken:
            die(4, "%s already labels another entry; nothing written" % m.group(0))
        taken |= {m.group(0)} if m else set()
    if len(new_q) == len(have):
        print("added: 0 entries")
        sys.exit(0)
    if o_at is None:
        out = src[:FM_END] + SRC + ":" + emit(new_q) + "\n" + src[FM_END:]
    else:
        out = src[:o_at] + emit(new_q, o_cmt) + src[o_end:]
    src = out
    FM_START, FM_END = frontmatter(out)
    if find_key(DST) is None:
        out = out[:FM_END] + DST + ": [ ]\n" + out[FM_END:]
        src = out
        FM_START, FM_END = frontmatter(out)
    back, _, _, _ = read(SRC)
    if back != new_q:
        die(3, "the re-parse does not match; nothing written")
    write_out(out)
    print("added: %d entr%s -> %s" % (len(new_q) - len(have), "y" if len(new_q) - len(have) == 1 else "ies", SRC))
    sys.exit(0)

if block_label.startswith("D"):
    entry = next((e for e in read("decisions")[0] or [] if e.split(":", 1)[0] == block_label
                  and not (" --- " in e and e.rpartition(" --- ")[2].strip())), None)
    if entry is None:
        sys.exit(1)
    print("\n".join([hashlib.sha256(entry.encode("utf-8")).hexdigest(), entry]))
    sys.exit(0)

if block_label:
    # The same heading and field grammar as answer.sh's reader: the block runs to the
    # next heading of level 1-3, `Options:`/`Context:` open a field on their own line.
    lines = src[FM_END:].split("\n")
    blk = None
    for i, l in enumerate(lines):
        if re.match(r"###\s+%s\s*$" % re.escape(block_label), l):
            blk = []
            for x in lines[i + 1:]:
                if re.match(r"#{1,3}\s", x):
                    break
                blk.append(x)
            while blk and not blk[-1].strip():
                blk.pop()
            break
    # THE ONE SHOWN-HASH: the open entry plus the raw block, so a reworded entry, option or
    # wrapped line all change it. Every caller asks here (answer.sh --show/--shown, the board).
    entry = next((e for e in read(SRC)[0] or [] if e.split(":", 1)[0] == block_label
                  and not (" --- " in e and e.rpartition(" --- ")[2].strip())), None)
    digest = None
    if entry is not None:
        digest = hashlib.sha256("\n".join([entry] + (blk or [])).encode("utf-8")).hexdigest()
    if hash_mode == "hash":
        if digest is None:
            sys.exit(1)
        print("\n".join([digest, entry] + (["### " + block_label] + blk if blk is not None else [])))
        sys.exit(0)
    if blk is None:
        sys.exit(1)
    rec, opts, deps, field, due = "", {}, {}, None, ""
    for l in blk:
        m = re.match(r"Recommendation:\s*(.*\S)", l)
        if m:
            rec, field = m.group(1), None
            continue
        m = re.match(r"Deadline:\s*(\S+)\s*$", l)
        if m:
            due, field = m.group(1), None
            continue
        m = re.match(r"(\w+):\s*$", l)
        if m:
            field = m.group(1)
            continue
        if field == "Options":
            m = re.match(r"\s*(\d+)\.\s+(.*\S)", l)
            if m:
                opts[int(m.group(1))] = m.group(2)
        elif field == "Context":
            m = re.match(r"\s*-\s*Depth\s+(\d+):\s*(.*)$", l)
            if m:
                cur = int(m.group(1))
                deps[cur] = [m.group(2).strip()]
            elif deps:
                deps[max(deps)].append(l.strip())
    out = {
        "recommendation": rec,
        "options": [[n, opts[n]] for n in sorted(opts)],
        "depths": ["\n".join(deps[n]).strip() for n in sorted(deps)],
    }
    if due:
        out["deadline"] = due
    if digest:
        out["hash"] = digest
    print(json.dumps(out))
    sys.exit(0)

if list_key:
    entries, _, _, _ = read(list_key)
    for e in entries or []:
        # ONE ENTRY PER LINE IS THE CONTRACT every caller reads this by, and a quoted
        # scalar may legally span lines — so an entry that would print as two records is
        # refused here rather than silently counted twice downstream.
        if "\n" in e:
            die(3, "an entry contains a newline; cannot print one entry per line")
        print(e)
    sys.exit(0)

# AN ANSWER MUST HAVE CONTENT. The test was `" --- " in e`, so an entry that merely
# ENDED with the separator — the shape you get when the separator is pre-placed as an
# affordance for the answer, and the shape a template leaves behind — counted as
# answered: it moved to answered_questions carrying nothing, and open_questions
# emptied. Since an empty open_questions IS the promotion signal, that turned "nobody
# has answered this yet" into "this task is ready", which is the worst thing this
# script can do. Measured on three task documents whose every question was written
# that way: ten entries, none answered, all ten would have folded.
# THE LAST SEPARATOR IS THE ANSWER'S, not the first: a question may carry ` --- ` in its
# own text, and a search anywhere in the entry folded `Q: compare a --- b --- ` unanswered.
def answered_entry(entry):
    """True when the text after the FINAL ` --- ` has content."""
    _, sep, answer = entry.rpartition(" --- ")
    return bool(sep) and bool(answer.strip())


open_q, o_at, o_end, o_cmt = read(SRC)
ans_q, a_at, a_end, a_cmt = read(DST)
if open_q is None:
    if sweep_entry or clear_entry or only_entry:
        die(3, "no %s to sweep, clear or answer" % SRC)
    sys.exit(0)
if ans_q is None:
    ans_q, a_at, a_end = [], None, None
if sweep_entry or only_entry:
    one = sweep_entry or only_entry
    hits = [i for i, e in enumerate(open_q) if e == one]
    if len(hits) != 1 or answered_entry(one):
        die(3, "the entry is not in %s exactly once, unanswered" % SRC)
    keep = list(open_q)
    if only_entry:
        if not only_text.strip() or "\n" in only_text or " --- " in only_text:
            die(3, "an answer must be one non-empty line without ` --- `")
        head, sep, _ = only_entry.rpartition(" --- ")
        keep[hits[0]] = (head if sep else only_entry) + " --- " + only_text
    else:
        if not sweep_note.strip() or "\n" in sweep_note or " --- " in sweep_note:
            die(3, "a sweep note is one non-empty line without ` --- `, on an unanswered entry")
        # Before an empty pre-placed ` --- `, or the note would become the answer.
        head, sep, tail = sweep_entry.rpartition(" --- ")
        keep[hits[0]] = (head + " · sweep: " + sweep_note + sep + tail) if sep else (sweep_entry + " · sweep: " + sweep_note)
    if SPANS.get(SRC):
        # Only that one scalar is rewritten, so every other entry's `# comment` survives.
        a, b = SPANS[SRC][hits[0]]
        out = src[:a] + emit([keep[hits[0]]]).lstrip()[2:] + src[b:]
    else:
        out = src[:o_at] + emit(keep, o_cmt) + src[o_end:]
    src = out
    FM_START, FM_END = frontmatter(out)
    if read(SRC)[0] != keep:
        die(3, "the re-parse does not match; nothing written")
    write_out(out)
    print("answered: 1 entry, not moved" if only_entry else "swept: 1 entry")
    sys.exit(0)
if ans_entry:
    hits = [i for i, e in enumerate(open_q) if e == ans_entry]
    if len(hits) != 1:
        die(3, "the entry to answer is not in %s exactly once" % SRC)
    if not ans_text.strip() or "\n" in ans_text:
        die(3, "an answer must be one non-empty line")
    open_q = list(open_q)
    open_q[hits[0]] += " --- " + ans_text

answered = [e for e in open_q if answered_entry(e)]
if clear_entry:
    hits = [i for i, e in enumerate(open_q) if e == clear_entry]
    if len(hits) != 1 or answered_entry(clear_entry):
        die(3, "the entry to clear is not in %s exactly once, unanswered" % SRC)
    if not clear_note.strip() or "\n" in clear_note:
        die(3, "a clear note must be one non-empty line")
    answered = [clear_entry + " --- " + clear_note]
    keep = [e for i, e in enumerate(open_q) if i != hits[0]]
else:
    keep = [e for e in open_q if not answered_entry(e)]
if not answered:
    sys.exit(0)

COMMITTED = set()
if committed_state == "read":
    COMMITTED = set(open(committed_file, encoding="utf-8").read().splitlines())


def login_for(entry):
    if committed_state == "unknown":
        return "<unknown>"
    return login_author if entry in COMMITTED else login_self


moved = ["%s · %s" % (stamp, e) for e in answered] if clear_entry else \
    ["%s by %s · %s" % (stamp, login_for(e), e) for e in answered]
new_ans = ans_q + moved

STAMP = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z(?: by [^\n]*?)? · ")


def question(entry):
    """An entry's identity: its text before ` --- `, with any stamp prefix removed."""
    return STAMP.sub("", entry, count=1).split(" --- ", 1)[0].strip()


# THE FAILURE THIS SCRIPT EXISTS FOR. An entry left in both lists blocks the draft forever
# and nothing downstream can see it — so refuse rather than write it. WHOLE ENTRIES, never
# substrings: an open question that merely appears inside a longer answered one is not a
# double listing, and `in` refused those folds at exit 4.
answered_ids = {question(a) for a in new_ans}
for e in keep:
    if question(e) in answered_ids:
        die(4, "entry would remain in BOTH lists: %s" % e[:80])
if len(keep) + len(answered) != len(open_q):
    die(4, "entry count does not balance; nothing written")

new = emit(keep, o_cmt)
new_a = emit(new_ans, a_cmt)

# Highest offset first, so the earlier span's indices stay valid.
edits = sorted([(o_at, o_end, new)] + ([(a_at, a_end, new_a)] if a_at is not None else []), reverse=True)
out = src
for at, end, text in edits:
    out = out[:at] + text + out[end:]
# Every pair creates its destination on the first move; the round trip below still guards it.
if a_at is None:
    end = frontmatter(out)[1]
    out = out[:end] + DST + ":" + new_a + "\n" + out[end:]

# THE ROUND TRIP IS THE GUARD: re-read what we are about to write and refuse unless both
# lists parse back to exactly what we meant.
src = out
FM_START, FM_END = frontmatter(out)
back_o, _, _, _ = read(SRC)
back_a, _, _, _ = read(DST)
if back_o != keep or back_a != new_ans:
    die(3, "the re-parse does not match; nothing written")

write_out(out)
print("folded: %d entr%s -> %s" % (len(moved), "y" if len(moved) == 1 else "ies", DST))
PY
