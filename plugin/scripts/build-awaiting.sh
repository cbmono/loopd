#!/usr/bin/env bash
#
# build-awaiting.sh — render AWAITING.md. The SCRIPT owns the page's structure; the model
# owns only each row's trailing sentence.
#
#   Usage: build-awaiting.sh [--instance DIR] [--out FILE]
#                            [--trailer <task-path>=<sentence>]...
#                            [--merge   <task-path>=<pr markdown link>]...
#                            [--held    <task-path>=<session-live|hand-off|session-unknown|review-unread|review-missing|base-open|base-not-default|threads-waiting> <pr markdown link>]...
#                            [--note    <task-path>=<one line under that task's merge or held row>]...
#                            [--facts   <task-path>=<verified-facts.sh verdict>]...
#                            [--carry [--touched <task-path or project.md>]... [--drop-merged <task-path>]...]
#
# Exit: 0 rendered (or no AWAITING.md, which is the off switch) · 2 usage · 3 a path it
# could not read. Why the structure is not prose: docs/pm-design.md#step-8.
#
# `🧰 grant` AND `❓ answer` are different asks, and that is why `grant` has a glyph of
# its own: an `open_questions` entry asking for a tool, an install, a credential or an
# access grant renders as `🧰 **grant**`, never as `❓ **answer**`, and `is_grant()` below
# decides it — never the model. The **reply mechanism is the same** — the human still
# appends ` --- <answer>` to the entry — so the glyph changes what the human is being asked
# to *do*, not how they answer.
#
# Keep the `## 🔴 Awaiting you` heading and the `*` marker followed by one space exactly as
# `row()` renders them — session-banner.sh greps for both literally.
# **A new verb is free; a new marker is not**: the glyph sits AFTER the `* `, which is why
# one writer emits every row and no caller ever composes one.
#
# ROW ORDER IS AN EXECUTION ORDER, read top to bottom, so it is sorted after the walk rather
# than left in glob order: (1) a task's blocker above it, via `depends_on`, transitively
# through tasks that have no row; (2) then grant, unblock, do, answer, review, prom, merge and held, close, continue, inputs, report;
# (3) then glob order, so an unchanged bundle renders the same page. A cycle or a reference
# to no live task drops only that edge. The sort reorders `row()`'s output and never
# composes or drops a row: a failed sort renders glob order.
#
# A `Q<n>: do: …hand-off <id>…` entry is a stopped role session's HAND-OFF
# (session-handoff.sh): ONE `👉 **do**` row, whose sentence is the agent's own `needs` read
# from the per-clone `$AB_HANDOFFS/<id>.txt` — never from a tracked file — escaped, capped at
# a word boundary, with the PR and run references it names linked. It renders on a done task
# too until it is answered: jobs left for after the merge are the point of it. A
# `Q<n>: do: chore hand-off <id> …` entry renders the same row. So does a
# `Q<n>: do: deploy …` entry (reflect-deploy.sh), a `Q<n>: do: slack post …` entry
# (slack-trigger.sh), a `Q<n>: do: qa rerun …` entry (qa-dispatch.sh owe) and a `Q<n>: do: session unknown …`
# entry (park-session.sh), each as its own text and never a hand-off.
#
# A `close` row, like `continue`, renders only where `mine` clears the project.md, so it
# FAILS CLOSED: an `owner:` on a clone with no ownerGithubUser (task-owner.sh 1), or a
# malformed one (2), shows no close row. Nor does a project whose terminal task still shows a
# `👉 do` row: closing it would set `status: done` and drop that row from the page.
# A `👀 review` row — one per unanswered `D<n>` in project.md's `decisions:` — passes the
# same two gates, and sorts before `prom` without withholding it. It ends
# `(recommended: ok)`: the D<n> is the recommendation, and ` --- ok` takes it. None renders
# where `well-specified.sh --info-only` says the project's D<n> are information (yolo). An `ok`
# reply.sh queued (web-queue.sh oks) marks it `ok queued`, out of the all-at-once line, until
# the next tick's consume; a verdict other than `saved` or `replaced` then marks it with that. A queued
# overturn (answer.sh --queue) reads `recommended: wait`, and one that recorded nothing is a `👉 do` row
# instead, as is a queued ok whose D<n> has no review row, until that D<n> is answered or queued again.
# A second `👀 review` row, one per gate-file PR the tick merged that touches a critical class
# (critical-class.sh; the `# Notes` line records every one), names the class, links the PR and lasts until
# an update changes the running plugin's VERSION or the owner's `ok` signs its mark; it has no reply token.
#
# A build draft's `prom` row is marked `unverified` (no `## Verified facts`, or a facts
# verdict of unknown) or `stale`. The verdict is verified-facts.sh's, passed in with --facts:
# this script never runs git. With no --facts it reads presence only. Never on research.
# It is marked `no design yet` while its project has no design.md (never on research).
#
# Two or more rows that carry a recommendation, or whose verb is the advice (a prom with no
# facts or design mark, a review, a merge), end the section with one unnumbered all-at-once
# line of their reply tokens by stored row id (by position where a --out preview has none).
# A warned row, do, unblock, close and an answer or grant with any unrecommended question are
# left out (needs-you-prom-verb D7, D9; a do row's `done <id>` is typed per row, task-094 D519).
# needs-you-block.sh prints it through ab_all_at_once. A blocked task's unblock row shows its
# `last_blocker:` (escaped, capped) and a recommendation, and a `  > step: /loopd:answer <task>` note.
#
# An answer or grant row's key also carries fold-answers.sh's hash of each open `### Q<n>` block
# (`.row-ids/hashes`, beside the map): an edited block takes a new id, the old one resolves stale,
# and --carry writes that row afresh. A map with no hashes file keeps its ids.
#
# A render to the real AWAITING.md also writes AWAITING.json beside it: the rows as data,
# needs-you-block.sh's block as `rendered` (its merge-line.sh read and link rewrite happen here)
# and the all-at-once tokens (plugin/core/awaiting.schema.json). Only where git ignores it, never
# with AWAITING_GH_READ=off on a page with a merge row; a failed write removes it and leaves
# AWAITING.md alone, and a reader then falls back to AWAITING.md.
#
# A task's newest `# Notes` grant (`answer.sh --grant`) trails each of its rows; it never adds,
# drops or reorders a row. A grant is conditional, so it marks the `prom` row `deferred by grant`
# (never where the tick promotes: a yolo project whose companion declares `promotes: yolo`)
# and leaves its token out of the all-at-once line; a `mrg` row only for a grant whose line
# records a status past `draft` (`(at <status>)`; none recorded ⇒ unmarked). Only a typed `prom`
# or `mrg` acts.
#
# `--carry` is the out-of-tick render (lib/rerender-awaiting.sh, after an answer or a promote):
# the rows only a tick supplies are carried from the current page. An untouched task's merge,
# held, answer, grant, prom, unblock and close rows keep their old text, trailer and facts mark;
# a --touched one's are derived afresh and its merge or held row keeps only its link and notes.
# A draft whose answers are not baked yet (lib/rebake-owed.sh) shows no prom row. A --drop-merged
# task, every PR of it read MERGED, shows no merge or held row. The page keeps the tick's
# `Last refreshed:` and adds `Updated:` for this write.
#
# A row nothing waits on is OPTIONAL, decided at its `add` call and only read after: a ready research
# row whose verdict is incomplete or unchecked, and a held row for hand-off. A row the loop still works
# on, or nobody can act on yet, is HIDDEN, decided there too: a ready research row whose `not_before:`
# date is still ahead (`not before <date>`), a held row for session-live or session-unknown, and a
# hand-off the main session has not tried — not
# `--busy` or `--prompt`, no `human-only` mark in `$AB_HANDOFFS/<id>`, fewer than two passes in
# `<id>.passes` (tick-reap.sh --brief); its text opens `untried hand-off <id> <Q<n>> · `. A marked one
# shows its step as a `  > step: ` note, rendered as the row's command line (loopd-core D287).
# Every other row counts. Optional rows render under `## Optional (n)`, hidden ones under
# `## Hidden (n)` last; both keep their ids and take no reply token, and no reader but the board prints a hidden one.
#
# GENERIC PLUGIN FILE — no org, repo or path literals.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
. "$HERE/counts.sh" || exit 2
. "$HERE/lib/rebake-owed.sh" || exit 2
. "$HERE/lib/parked-note.sh" || exit 2
. "$HERE/lib/not-before.sh" || exit 2
. "$HERE/lib/gate-mark.sh" || exit 2
usage() { echo "Usage: $(basename "$0") [--instance DIR] [--out FILE] [--trailer PATH=TEXT]... [--merge PATH=LINK]... [--held PATH=WHY LINK]... [--note PATH=TEXT]... [--facts PATH=VERDICT]... [--carry [--touched PATH]... [--drop-merged PATH]...]" >&2; exit 2; }
fail3() { echo "build-awaiting: $1" >&2; exit 3; }

inst="$PWD"; out=""
trailer_paths=(); trailer_texts=(); touched_in=(); merge_paths=(); merge_links=(); facts_paths=(); facts_verdicts=()
hold_paths=(); hold_vals=(); note_paths=(); note_texts=(); note_owner=(); row_paths=(); row_vals=(); carry=0; touched=" "; dropped_in=(); dropped=" "
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    --out)      [ $# -ge 2 ] || usage; out="$2";  shift 2 ;;
    --trailer)  [ $# -ge 2 ] || usage
                case "$2" in *=*) ;; *) usage ;; esac
                trailer_paths+=("${2%%=*}"); trailer_texts+=("${2#*=}"); shift 2 ;;
    --merge)    [ $# -ge 2 ] || usage
                case "$2" in *=*) ;; *) usage ;; esac
                merge_paths+=("${2%%=*}");   merge_links+=("${2#*=}");   row_paths+=("${2%%=*}"); row_vals+=("merge ${2#*=}"); shift 2 ;;
    --held)     [ $# -ge 2 ] || usage
                case "${2#*=}" in session-live\ ?*|hand-off\ ?*|session-unknown\ ?*|review-unread\ ?*|review-missing\ ?*|base-open\ ?*|base-not-default\ ?*|threads-waiting\ ?*) ;; *) usage ;; esac
                hold_paths+=("${2%%=*}");    hold_vals+=("${2#*=}");     row_paths+=("${2%%=*}"); row_vals+=("held ${2#*=}"); shift 2 ;;
    --note)     [ $# -ge 2 ] || usage
                case "$2" in *=?*) ;; *) usage ;; esac
                no=-1; for ((mi = ${#row_paths[@]} - 1; mi >= 0; mi--)); do [ "${row_paths[$mi]}" = "${2%%=*}" ] && { no=$mi; break; }; done
                note_paths+=("${2%%=*}");    note_texts+=("$(printf '%s' "${2#*=}" | tr -d '\r\n')"); note_owner+=("$no"); shift 2 ;;
    --facts)    [ $# -ge 2 ] || usage
                case "${2#*=}" in verified|missing|stale|unknown|research) ;; *) usage ;; esac
                facts_paths+=("${2%%=*}");   facts_verdicts+=("${2#*=}"); shift 2 ;;
    --carry)    carry=1; shift ;;
    --touched)  [ $# -ge 2 ] || usage; touched_in+=("$2"); shift 2 ;;
    --drop-merged) [ $# -ge 2 ] || usage; dropped_in+=("$2"); shift 2 ;;
    -h|--help)  usage ;;
    *) usage ;;
  esac
done
inst="$(cd "$inst" 2>/dev/null && pwd)" || fail3 "no such instance directory"
[ -n "$out" ] || out="$inst/$AB_AWAITING"

# Resolve every caller-supplied path the same way the walk resolves the ones it finds.
# Without this, `/var/…` and `/private/var/…` are two spellings of one file and a --trailer
# silently does nothing — which looks exactly like the model not having passed one.
norm() { # <path>
  local d; d="$(cd "$(dirname "$1")" 2>/dev/null && pwd)" || { printf '%s' "$1"; return; }
  printf '%s/%s' "$d" "$(basename "$1")"
}
pkey() { ab_task_key "$1" || norm "$1"; }
for ((_i = 0; _i < ${#trailer_paths[@]}; _i++)); do trailer_paths[$_i]="$(pkey "${trailer_paths[$_i]}")"; done
for ((_i = 0; _i < ${#merge_paths[@]};   _i++)); do merge_paths[$_i]="$(pkey "${merge_paths[$_i]}")"; done
for ((_i = 0; _i < ${#facts_paths[@]};   _i++)); do facts_paths[$_i]="$(pkey "${facts_paths[$_i]}")"; done
for ((_i = 0; _i < ${#hold_paths[@]};    _i++)); do hold_paths[$_i]="$(pkey "${hold_paths[$_i]}")"; done
for ((_i = 0; _i < ${#note_paths[@]};    _i++)); do note_paths[$_i]="$(pkey "${note_paths[$_i]}")"; done
for ((_i = 0; _i < ${#row_paths[@]};     _i++)); do row_paths[$_i]="$(pkey "${row_paths[$_i]}")"; done
for _t in ${touched_in[@]+"${touched_in[@]}"}; do
  case "$_t" in */project.md|project.md) _t="projects/$(basename "$(dirname "$(norm "$_t")")")/project.md" ;; *) _t="$(pkey "$_t")" ;; esac
  touched="$touched$_t "
done
for _t in ${dropped_in[@]+"${dropped_in[@]}"}; do dropped="$dropped$(pkey "$_t") "; done

# ABSENCE IS THE OFF SWITCH, and it is the script's rule rather than the caller's — the
# same shape write-snapshot.sh uses for SNAPSHOT.json. Never create the file.
[ -f "$out" ] || exit 0

o_verb=(); o_rel=(); o_text=(); o_used=()
if [ "$carry" = 1 ]; then
  refreshed="$(sed -n 's/.*Last refreshed:[[:space:]]*\([^[:space:]]*\).*/\1/p' "$out" | head -n1)"; refreshed="${refreshed%.}"
  [[ "$refreshed" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || refreshed=never
  python3 - "$out" > "$out.carry.$$" <<'PY' || { rm -f "$out.carry.$$"; fail3 "cannot read $out"; }
import re, sys
rows, cur = [], None
for l in open(sys.argv[1], encoding="utf-8").read().split("\n"):
    m = re.match(r"\* \S+ \*\*(\w+)\*\*(?: #\d+)? — \[(?:\\.|[^\]\\])*\]\((/[^)\s]*)\) · (.*)$", l)
    if m:
        cur = [m.group(1), m.group(2), m.group(3)]; rows.append(cur)
    elif cur and l.startswith("  > "):
        cur[2] += "\n" + l
    else:
        cur = None
sys.stdout.write("".join("\x1f".join(r) + "\0" for r in rows))
PY
  while IFS=$'\x1f' read -r -d '' _v _r _t; do
    o_verb+=("$_v"); o_rel+=("$_r"); o_text+=("$_t"); o_used+=(0)
  done < "$out.carry.$$"
  rm -f "$out.carry.$$"
fi

fmfirst() { sed -n "s/^$2:[[:space:]]*\([^[:space:]].*\)/\1/p" "$1" | head -n1; }

# Entries of a `key: [ ... ]` flow list, one per line. Delegated rather than re-implemented:
# these lists carry backticks, commas, ` --- ` and square brackets, and a second parser is a
# second place for them to be cut in half. fold-answers.sh owns the one that round-trips.
# A parser failure is NOT an empty list: swallowing it renders a draft as a clean
# `prom` row while its unresolved questions are still on the page. Exit 3 instead.
entries() { # <file> <key>
  bash "$HERE/fold-answers.sh" --list "$1" "$2" 2>/dev/null
}

# The hand-off row's sentence. Agent text is ESCAPED, so it cannot make a link or format
# of its own; the links are ours: `owner/repo#N`, `<known repo>#N` (a `repos/` entry or the
# task's `target_repo`), `PR #N` and a bare `#N` on the task's repo, and a run id on the repo its own `-R`
# names, else the task's. Nothing inside a URL is linked. No text file ⇒ the entry's own.
handoff_text() { # <entry> <task-file>
  local id tr known
  id="$(printf '%s' "$1" | grep -oE 'hand-off [0-9a-f]{8}-[0-9a-f]{8}' | head -1)"; id="${id#hand-off }"
  tr="$(fmfirst "$2" target_repo)"
  [ -n "$tr" ] || tr="$(fmfirst "$(dirname "$(dirname "$2")")/project.md" target_repo)"
  known="$(ls "$inst/repos" 2>/dev/null | tr '\n' ' ')"
  [ -n "${org+x}" ] || org="$(bash "$HERE/resolve-config.sh" --instance "$inst" org 2>/dev/null)" || org=""
  python3 - "$1" "$tr" "$org" "$known" "$AB_HANDOFFS" "$inst/$AB_HANDOFFS/$id.txt" <<'PY' 2>/dev/null || printf '%s' "$1"
import os, re, sys
entry, tr, org, known, store, path = sys.argv[1:7]
tr = re.sub(r"\s+#.*$", "", tr).strip().strip("\"'")
tr = tr if re.fullmatch(r"[\w.-]+/[\w.-]+", tr) else ""
owner = tr.split("/")[0] if tr else org
known = set(known.split()) | ({tr.split("/")[1]} if tr else set())
try:
    text = open(path, encoding="utf-8").read().split("\n")[0].strip()
except OSError:
    text = ""
if not text:
    print(re.sub(r"([\\`*_\[\]()<>|~!#])", r"\\\1", entry), end=""); sys.exit(0)
tail = ""
if len(text) > 400:
    cut = text.rfind(" ", 0, 400)
    text = text[:cut if cut > 0 else 400]
    tail = " … (truncated, full text: `%s/%s`)" % (store, os.path.basename(path))
esc = lambda x: re.sub(r"([\\`*_\[\]()<>|~!#])", r"\\\1", x)
TOK = re.compile(r"(?P<url>https?://[^\s<>]+)"
                 r"|(?<![\w./#@-])(?:(?P<own>[A-Za-z0-9][\w.-]*)/)?(?P<repo>[A-Za-z][\w.-]*)#(?P<n>\d+)\b"
                 r"|\bPR #?(?P<pr>\d+)\b"
                 r"|(?<![\w./#@-])#(?P<bare>\d+)\b"
                 r"|\b(?P<verb>run(?: rerun| view| watch)?) (?P<run>\d{6,})\b")
out, pos = [], 0
for m in TOK.finditer(text):
    out.append(esc(text[pos:m.start()])); pos = m.end(); g = m.group
    if g("repo") and (g("own") or g("repo") in known) and (g("own") or owner):
        o = g("own") or owner
        out.append("[%s#%s](https://github.com/%s/%s/pull/%s)" % (g("repo"), g("n"), o, g("repo"), g("n")))
    elif g("pr") and tr:
        out.append("PR [%s#%s](https://github.com/%s/pull/%s)" % (tr.split("/")[1], g("pr"), tr, g("pr")))
    elif g("bare") and tr:
        # A bare `#N` ("merge #556 once CI is green") is the task's own repo's PR — the one
        # shape an agent writes most and the one the row could not link until 2026-10-28.
        out.append("[%s#%s](https://github.com/%s/pull/%s)" % (tr.split("/")[1], g("bare"), tr, g("bare")))
    elif g("run"):
        # Its OWN command's `-R` only: the rest of this command, up to the next `gh `,
        # `;` or `then` — never a later command's.
        own = re.split(r"\bgh |;|\bthen\b", text[m.end():], maxsplit=1)[0]
        r = re.search(r"(?:-R|--repo)[ =]([\w.-]+/[\w.-]+)", own)
        rr = r.group(1) if r else tr
        out.append(esc(g("verb")) + " " + ("[%s](https://github.com/%s/actions/runs/%s)" % (g("run"), rr, g("run")) if rr else g("run")))
    else:
        out.append(esc(m.group(0)))
out.append(esc(text[pos:]))
q = re.match(r"(Q\d+):", entry)
print("".join(out) + tail + (" · then answer %s `done`" % q.group(1) if q else ""), end="")
PY
}

# A blocked task's `last_blocker:` as row text: YAML quotes off, one line, capped at 160 at a word, escaped as rec_of escapes.
blocker_of() { # <task>
  local v; v="$(fmfirst "$1" last_blocker)"; [ -n "$v" ] || return 0
  python3 - "$v" <<'PY' 2>/dev/null || true
import re, sys
v = sys.argv[1].strip()
m = re.fullmatch(r"""(["'])(.*)\1\s*(?:#.*)?""", v)
if m: v = m.group(2).replace('\\"', '"').replace("\\\\", "\\") if m.group(1) == '"' else m.group(2).replace("''", "'")
v = " ".join(v.split())
if len(v) > 160:
    cut = v.rfind(" ", 0, 160); v = v[:cut if cut > 0 else 160].rstrip() + " …"
if v and v not in ("null", "~"): print(re.sub(r"([\\`*_\[\]()<>|~!#])", r"\\\1", v), end="")
PY
}

# design.md's `pre_mortem:` as row text: YAML quotes off, capped at 200 at a word, escaped.
pre_mortem_of() { # <design.md>
  local v; v="$(fmfirst "$1" pre_mortem)"; [ -n "$v" ] || return 0
  python3 - "$v" <<'PY' 2>/dev/null || true
import re, sys
v = sys.argv[1].strip()
m = re.fullmatch(r"""(["'])(.*)\1\s*(?:#.*)?""", v)
if m: v = m.group(2).replace('\\"', '"') if m.group(1) == '"' else m.group(2).replace("''", "'")
v = v.strip()
if len(v) > 200:
    cut = v.rfind(" ", 0, 200); v = v[:cut if cut > 0 else 200].rstrip() + " …"
if v: print(" · " + re.sub(r"([\\`*_\[\]()<>|~!#])", r"\\\1", v), end="")
PY
}

# An open question's recommendation as row text, from its `### Q<n>` block through
# fold-answers.sh --block, escaped and capped at a word. `none — <reason>` is `no recommendation
# — <reason>`; a Q<n> entry with neither says `— not given`; an unlabelled or `advisor:` one, nothing.
rec_of() { # <file> <entry> -> <the block's hash> US <the recommendation text>
  local o h=""
  [[ "$2" =~ ^(Q[0-9]+): ]] || return 0
  o="$(bash "$HERE/fold-answers.sh" --block "${BASH_REMATCH[1]}" "$1" 2>/dev/null | python3 -c '
import json, re, sys
try: b = json.load(sys.stdin) or {}
except ValueError: b = {}
r = b.get("recommendation", "").strip()
if len(r) > 160:
    cut = r.rfind(" ", 0, 160); r = r[:cut if cut > 0 else 160].rstrip() + " …"
esc = lambda t: re.sub(r"([\\`*_\[\]()<>|~!#])", r"\\\1", t)
none = re.match(r"(?i)none\b[\s:—-]*(.*)", r, re.S)
out = ("no recommendation — " + (esc(none.group(1).strip()) or "not given")) if none else ("recommended: " + esc(r) if r else "")
print(b.get("hash", "") + "\x1f" + out, end="")
' 2>/dev/null)"
  case "$o" in *$'\x1f'*) h="${o%%$'\x1f'*}"; o="${o#*$'\x1f'}" ;; esac
  o="${o:-no recommendation — not given}"
  case "$o|${2#*: }" in 'no recommendation — not given|advisor:'*) o="" ;; esac
  printf '%s\x1f%s' "$h" "$o"
}

handoff_tier() { # <hand-off id> <Q<n>> -> TIER_PRE (hidden: the untried prefix), TIER_STEP (marked: its notes); cur_opt
  local d="$inst/$AB_HANDOFFS" n l
  TIER_PRE=""; TIER_STEP=""
  if [ -f "$d/$1" ] && IFS= read -r l < "$d/$1" && [ "${l#"human-only $1: "}" != "$l" ]; then
    TIER_STEP=$'\n'"  > step: ${l#"human-only $1: "}"
    while IFS= read -r l; do
      case "$l" in 'Claude in Chrome prompt: '?*|'report back: '?*) TIER_STEP+=$'\n'"  > $l" ;; esac
    done < <(tail -n +2 "$d/$1")
    return
  fi
  grep -qxE 'filed by --(busy|prompt)' "$d/$1.by" 2>/dev/null && return
  n="$(grep -c . "$d/$1.passes" 2>/dev/null)"
  [ "${n:-0}" -ge 2 ] && return
  TIER_PRE="untried hand-off $1 $2 · "; cur_opt=2
}

do_row() { # <entry> <file> <rel> <title>
  local r t h=""; r="$(rec_of "$2" "$1")"; r="${r#*$'\x1f'}"
  local l; l="$(printf '%s' "$1" | grep -oE 'hand-off [0-9a-f]{8}-[0-9a-f]{8}' | head -1)"; l="${l#hand-off }"
  TIER_PRE=""; TIER_STEP=""
  case "$1" in
    *'hand-off '*) t="$(handoff_text "$1" "$2")"; h="$l"$'\x1d'"$(qlabel "$1")"$'\x1d'"$t"
                   handoff_tier "$l" "$(qlabel "$1")"
                   # Its sentence already ends "then answer Q<n> done": the recommendation, said once.
                   case "$r|$t" in 'recommended: done|'*'`done`') r="" ;; esac ;;
    *) t="$1" ;;
  esac
  [ -n "$l" ] || l="$(qlabel "$1")"
  cur_handoff="$h"; add "👉" do "$l" "$4" "$3" "$TIER_PRE$t${r:+ ($r)}$TIER_STEP"; cur_handoff=""; cur_opt=0
}

handoffs_of() { # <file> <rel> <title> -> one 👉 row per unanswered hand-off or deploy entry
  local e
  while IFS= read -r e; do
    case "$e" in
      *' --- '*) continue ;;
      Q[0-9]*': do: deploy '*|Q[0-9]*': do: slack post '*|Q[0-9]*': do: qa rerun '*|Q[0-9]*': do: session unknown '*|Q[0-9]*': do: '*'hand-off '*) do_row "$e" "$1" "$2" "$3" ;;
    esac
  done <<EOF
$(entries "$1" open_questions || true)
EOF
}

grant_line() { # <file> -> the newest grant line under `# Notes`, or nothing
  awk '/^# /{n = ($0 ~ /^# Notes[[:space:]]*$/); next}
       n && /^- [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[^ ]* by [^ ]*: grant — / && $2 >= t {t = $2; g = $0}
       END {print g}' "$1"
}

grant_status() { # <grant line> -> the status its `(at <status>)` recorded, or nothing
  [[ "$1" =~ ^'- '[0-9]{4}-[0-9]{2}-[0-9]{2}T[^\ ]*' by '[^\ ]*': '[a-z]+' — (at '([a-z][a-z-]*)') ' ]] && printf '%s' "${BASH_REMATCH[1]}"
}

grant_of() { # <grant line> -> " · grant: <text>", or nothing
  printf '%s' "$1" | python3 -c '
import re, sys
v = re.split(r": [a-z]+ — ", sys.stdin.read().strip(), maxsplit=1)
v = re.sub(r"^\(at [a-z][a-z-]*\) ", "", v[1].strip()) if len(v) == 2 else ""
if len(v) > 160:
    cut = v.rfind(" ", 0, 160); v = v[:cut if cut > 0 else 160].rstrip() + " …"
if v: print(" · grant: " + re.sub(r"([\\`*_\[\]()<>|~!#])", r"\\\1", v), end="")
' 2>/dev/null || true
}

# Escaped with the trailers' set, so a link or `**` in a title cannot pose as the row's own.
title_of() { # <file>
  local t; t="$(fmfirst "$1" title)"
  t="${t%\"}"; t="${t#\"}"
  [ -n "$t" ] || t="$(basename "$1" .md)"
  printf '%s' "$t" | LC_ALL=C sed 's/[][\\`*_()<>|~!#]/\\&/g'
}

# THE GLYPH IS NEVER THE MODEL'S. A question asking for a tool, an install, a credential or
# an access grant is a `grant`; everything else is an `answer`. Classified from the entry
# itself so the two asks cannot drift apart across ticks.
is_grant() { # <entry text>
  printf '%s' "$1" | grep -qiE '\b(install|grant|credential|token|access|api key|permission|enable the|tool)\b'
}

# On a shared instance the queue narrows to what THIS clone's human can decide. Exit 0 is
# the only clearance, exactly as the dispatch gate reads it; a missing script is a
# single-human instance and clears.
mine() { # <task-path>
  [ -f "$HERE/task-owner.sh" ] || return 0
  # From the instance root: task-owner.sh refuses anywhere else (exit 2), and a refusal
  # caused by the caller's cwd would silently empty the queue.
  ( cd "$inst" && bash "$HERE/task-owner.sh" "$1" ) >/dev/null 2>&1
}

# A `⏸ waits` row per `depends_on` entry of a live task of mine naming another owner's unfinished
# task: only their clone moves it, and `coverOwners` is the only override (task-004, task-008 Q5).
held_deps() { # <file> <rel> <title>
  local d t o out es=()
  while IFS= read -r d; do [ -n "$d" ] && es+=("$d"); done <<EOF
$(entries "$1" depends_on || true)
EOF
  [ ${#es[@]} -gt 0 ] || return 0
  out="$(bash "$HERE/dep-resolve.sh" "$1" "${es[@]}")"; [ $? -le 1 ] || return 0
  while IFS= read -r t; do
    case "$t" in /projects/*) ;; *) continue ;; esac
    case "$(fmfirst "$inst$t" status)" in done*|cancelled*) continue ;; esac
    o="$( cd "$inst" && bash "$HERE/owner-gate.sh" --offline "${t#/}" 2>/dev/null)" || continue
    case "${o%%$'\t'*}" in mine|covered) continue ;; esac
    o="${o#*$'\t'}"
    add "⏸" waits "" "$3" "$2" "waits on [$(basename "$t" .md)]($t), ${o%%$'\t'*}'s unfinished task — only their clone moves it; \`coverOwners\` in \`instance.config.local.json\` is the override"
  done <<<"$out"
}

# A paused project keeps its `merge` rows and nothing else: only the human merges, and a PR
# that finished during the pause must not wait for the resume. Exit 1 is the only skip.
paused() { # <path under projects/<slug>/>
  [ -f "$HERE/project-paused.sh" ] || return 1
  ( cd "$inst" && bash "$HERE/project-paused.sh" "$1" ) >/dev/null 2>&1
  [ $? -eq 1 ]
}

# A project still waiting for its input files (project-inputs.sh exit 1) renders ONE
# `📥 inputs` row and none of its task rows but `merge`, exactly as a pause holds them: its
# drafts are not refined yet, so nothing there is the human's to decide. Any other exit
# renders it as before — an unreadable `inputs:` must never hide a project's work.
waiting_inputs() { # <project.md>
  [ -f "$HERE/project-inputs.sh" ] || return 1
  ( cd "$inst" && bash "$HERE/project-inputs.sh" "$1" ) >/dev/null 2>&1
  [ $? -eq 1 ]
}

lookup() { # <path> <"trailer"|"merge"|"held"|"facts">  -> prints the value, or nothing
  local p kind="$2" i n
  p="$(pkey "$1")"
  if [ "$kind" = held ]; then
    n=${#hold_paths[@]}
    for ((i = 0; i < n; i++)); do
      [ "${hold_paths[$i]}" = "$p" ] && { printf '%s' "${hold_vals[$i]}"; return; }
    done
  elif [ "$kind" = facts ]; then
    n=${#facts_paths[@]}
    for ((i = 0; i < n; i++)); do
      [ "${facts_paths[$i]}" = "$p" ] && { printf '%s' "${facts_verdicts[$i]}"; return; }
    done
  elif [ "$kind" = trailer ]; then
    n=${#trailer_paths[@]}
    for ((i = 0; i < n; i++)); do
      [ "${trailer_paths[$i]}" = "$p" ] && { printf '%s' "${trailer_texts[$i]}"; return; }
    done
  else
    n=${#merge_paths[@]}
    for ((i = 0; i < n; i++)); do
      [ "${merge_paths[$i]}" = "$p" ] && { printf '%s' "${merge_links[$i]}"; return; }
    done
  fi
}

# Every --note for a task, in the order given, one `  > ` line each under its merge or held row;
# a merge-queue.sh `merge-row:` token (`##mq1`/`##mq2`) reads as its warning. With <row index>,
# only the notes given after that --merge or --held (a slice PR's own row), plus any given before
# every one when <first> is set.
notes_of() { # <file> [<row index> [<first>]]
  local i n w k
  k="$(pkey "$1")"
  for ((i = 0; i < ${#note_paths[@]}; i++)); do
    [ "${note_paths[$i]}" = "$k" ] || continue
    [ -z "${2:-}" ] || [ "${note_owner[$i]}" = "$2" ] || { [ -n "${3:-}" ] && [ "${note_owner[$i]}" = -1 ]; } || continue
    n="${note_texts[$i]}"
    case "$n" in
      '##mq1 '*) w="${n#\#\#mq1 }"; n="warning: a ${w#* } run is in progress on ${w%% *}; merging now cancels it" ;;
      '##mq2 '*) n="warning: concurrency unknown: ${n#\#\#mq2 }" ;;
    esac
    printf '\n  > %s' "$n"
  done
}

WHY_LIVE="role session live — its round is still running; the row returns once it ends"
WHY_HANDOFF="hand-off open — finish its do row first"
WHY_UNKNOWN="session unknown — no fresh session listing (agent-sessions.sh save); the next tick reads it again"
held_why() { # <held kind> -> sets why, and cur_opt for a session hold
  case "$1" in
    session-live) why="$WHY_LIVE"; cur_opt=2 ;;
    hand-off) why="$WHY_HANDOFF"; cur_opt=1 ;;
    review-unread) why="review state unread twice in a row (step4-hold.sh bound) — read it, then re-run step 4" ;;
    review-missing) why="a required review is missing (class out-of-band) — the note names the reviewer" ;;
    base-open) why="stack in progress — waits for the lower PR" ;;
    base-not-default) why="base is not the default branch — retarget and rebase first" ;;
    threads-waiting) why="every open review thread waits on a person — the notes name each: an open Q<n>, or a declined finding its reviewer resolves or answers" ;;
    *) why="$WHY_UNKNOWN"; cur_opt=2 ;;
  esac
}
# A task whose --merge and per-PR --held (review-*, threads-waiting) name two or more PRs (slice PRs) gets one row per
# PR, unless a session hold covers the whole task. Each such row's id key carries its PR URL, and
# so does a sliced task's one row, so a slice row never inherits another slice's id.
sliced() { bash "$HERE/slice-map.sh" hash "$1" >/dev/null 2>&1; }
pr_label() { # <row text> -> the PR URL of its leading `[x](url)` link
  local l="${1%% · *}"; l="${l%% *}"
  case "$l" in '['*'](http'*')'*) l="${l#*](}"; printf '%s' "${l%%)*}" ;; esac
}
merge_rows() { # <file> <rel> <title> <trailer> — the 🔀 merge row, or the ⏸ held row in its place (a base hold rides under a merge row as a note)
  local m h why p i j v l ri=() links=$'\n' merged=$'\n' nl=0 first="" tw="" bs="" bn
  [ "${dropped#* "${2#/}" }" = "$dropped" ] || return 0
  p="$(pkey "$1")"
  for ((i = 0; i < ${#row_paths[@]}; i++)); do
    [ "${row_paths[$i]}" = "$p" ] || continue
    ri+=("$i"); v="${row_vals[$i]}"
    case "$v" in
      merge\ *) l="${v#merge }"; l="${l%% · *}"; merged="$merged$l"$'\n' ;;
      held\ review-*|held\ threads-waiting\ *) l="${v#held }"; l="${l#* }" ;;
      held\ base-*) [ -n "$bs" ] || { bs=no; ! sliced "$1" || bs=yes; }
                    [ "$bs" = yes ] || continue; l="${v#held }"; l="${l#* }" ;;
      *) tw=yes; continue ;;
    esac
    case "$links" in *$'\n'"$l"$'\n'*) ;; *) links="$links$l"$'\n'; nl=$((nl + 1)) ;; esac
  done
  if [ "$nl" -gt 1 ] && [ -z "$tw" ]; then
    first=yes
    for i in "${ri[@]}"; do
      v="${row_vals[$i]}"; cur_opt=0
      case "$v" in
        merge\ *) l="${v#merge }"; l="${l%% · *}"; bn=""
           for j in "${ri[@]}"; do
             h="${row_vals[$j]#held }"
             case "${row_vals[$j]}" in "held base-"*) [ "${h#* }" = "$l" ] || continue
               held_why "${h%% *}"; bn="$bn$(printf '\n  > %s merge held: %s' "$l" "$why")$(notes_of "$1" "$j")" ;; esac
           done
           add "🔀" merge "$(pr_label "${v#merge }")" "$3" "$2" "${v#merge }${4:+ · $4}$bn$(notes_of "$1" "$i" $first)" ;;
        "held base-"*) h="${v#held }"; case "$merged" in *$'\n'"${h#* }"$'\n'*) continue ;; esac
           held_why "${h%% *}"
           add "⏸" held "$(pr_label "${h#* }")" "$3" "$2" "${h#* } merge held: $why${4:+ · $4}$(notes_of "$1" "$i" $first)" ;;
        *) h="${v#held }"; held_why "${h%% *}"
           add "⏸" held "$(pr_label "${h#* }")" "$3" "$2" "${h#* } merge held: $why${4:+ · $4}$(notes_of "$1" "$i" $first)" ;;
      esac
      first=""
    done
    cur_opt=0
    return 0
  fi
  m="$(lookup "$1" merge)"
  h="$(lookup "$1" held)"
  [ -z "$h" ] || held_why "${h%% *}"
  local lb="" sl=""
  [ -z "$m$h" ] && [ "$carry" != 1 ] || ! sliced "$1" || sl=1
  if [ -n "$m" ] && case "${h%% *}" in base-open|base-not-default) true ;; *) false ;; esac; then
    cur_opt=0; [ -z "$sl" ] || lb="$(pr_label "$m")"
    add "🔀" merge "$lb" "$3" "$2" "$m${4:+ · $4}$(printf '\n  > %s merge held: %s' "${h#* }" "$why")$(notes_of "$1")"
  elif [ -n "$h" ]; then
    [ -z "$sl" ] || lb="$(pr_label "${h#* }")"
    add "⏸" held "$lb" "$3" "$2" "${h#* } merge held: $why${4:+ · $4}$(notes_of "$1")"
  elif [ -n "$m" ]; then
    cur_opt=0; [ -z "$sl" ] || lb="$(pr_label "$m")"
    add "🔀" merge "$lb" "$3" "$2" "$m${4:+ · $4}$(notes_of "$1")"
  elif [ "$carry" = 1 ]; then
    carried_merge "$2" "$3" "$sl"
  fi
  cur_opt=0
}

# Every old merge and held row of the task is carried, so slice PRs keep one row each, with the
# PR URL in the id key where merge_rows gave it one.
carried_merge() { # <link> <title> [<sliced>]
  local v g t first lb="" i n=0
  for ((i = 0; i < ${#o_verb[@]}; i++)); do
    [ "${o_used[$i]}" = 0 ] && [ "${o_rel[$i]}" = "$1" ] && case "${o_verb[$i]}" in merge|held) n=$((n + 1)) ;; esac
  done
  for v in merge held; do
   while old_row "$v" "$1"; [ "$OLD" -ge 0 ]; do
    g="🔀"; [ "$v" = merge ] || g="⏸"; cur_opt=0
    [ "$n" -lt 2 ] && [ -z "${3:-}" ] || lb="$(pr_label "${o_text[$OLD]}")"
    case "$v|${o_text[$OLD]%%$'\n'*}" in "held|"*" merge held: $WHY_HANDOFF"*) cur_opt=1 ;; "held|"*" merge held: $WHY_LIVE"*|"held|"*" merge held: $WHY_UNKNOWN"*) cur_opt=2 ;; esac
    if [ "${touched#* "${1#/}" }" = "$touched" ]; then add "$g" "$v" "$lb" "$2" "$1" ""; continue; fi
    o_used[$OLD]=1; t="${o_text[$OLD]% · grant: *}"; t="${t%"$DEFER"}"; first="${t%%$'\n'*}"; t="${t#"$first"}"
    case "$v|$first" in
      merge\|*') · head '*) g="${first#*) · head }"; first="${first%%) · *}) · head ${g%% *}"; g="🔀" ;;
      merge\|*') · '*) first="${first%%) · *})" ;;
      held\|*' merge held: '*' · '*) g="${first#* merge held: }"; first="${first%% merge held: *} merge held: ${g%% · *}"; g="⏸" ;;
    esac
    add "$g" "$v" "$lb" "$2" "$1" "$first$t"
   done
  done
  cur_opt=0
}

facts_mark() { # <file> <rel> -> "unverified · ", "stale · " or nothing
  local v; v="$(bash "$HERE/verified-facts.sh" --presence "$1" 2>/dev/null)"
  case "$v" in research|missing) ;; *) v="$(lookup "$1" facts)" ;; esac
  case "$v" in
    missing) printf 'unverified · ' ;;
    unknown) printf 'unverified (facts UNKNOWN) · ' ;;
    stale)   printf 'stale · ' ;;
  esac
}

# A build draft whose project has no design.md yet: step 2 owes it (`design owed`), and the
# row says so rather than withhold the promote, which stays the human's.
# The PROJECT's kind decides, as in tick-delta.sh: design.md is drawn once per build project.
design_mark() { # <task> <project.md> -> "no design yet · " or nothing
  [ -z "$cur_design" ] || return 0
  [ "$(fmfirst "$2" kind | tr -d "\"'" | sed 's/^[[:space:]]*//' | grep -oE '^[a-z]+')" = research ] \
    || printf 'no design yet · '
}

# A yolo build draft yolo-clean.sh clears. Where the companion declares `promotes: yolo` the tick
# promotes it in step 2, so a row still here names promote-permit.sh's refusal (AUTONOMY.md →
# "Promotion under `yolo`"); elsewhere the owner promotes it with `prom`.
yolo_mark() { # <task> -> "yolo-clean · ", "yolo promote refused: <why> · " or nothing
  local why
  [ "$yolo_on" = 1 ] && [ "$cur_yolo" = 1 ] || return 0
  bash "$HERE/yolo-clean.sh" "$1" >/dev/null 2>&1 || return 0
  if [ "$yolo_promotes" = 1 ] && ! why="$(bash "$HERE/promote-permit.sh" --bundle "$inst" --role project-manager "$1" 2>&1)"; then
    why="${why#"$(basename "$1" .md)": }"; printf 'yolo promote refused: %s · ' "${why:-promote-permit.sh could not answer}"; return 0
  fi
  printf 'yolo-clean · '
}

# A row is `* <glyph> **<verb>** #<id> — [<title>](<link>) · <trailer>` and nothing else
# (the id's one place: lib/row-id.awk). One writer for every row, so a new verb cannot arrive
# with a new marker: session-banner.sh greps the `* ` literally.
row() { printf '* %s **%s**%s — [%s](%s) · %s\n' "$1" "$2" "${3:+ #$3}" "$4" "$5" "$6"; }

# A row's id key is its link, verb and entry label: D<n> on review, Q<n> on grant, the
# hand-off id (else Q<n>) on do, and empty on every other verb.
qlabel() { [[ "$1" =~ ^(Q[0-9]+): ]] && printf '%s' "${BASH_REMATCH[1]}"; }

row_txt=(); row_key=(); row_node=(); row_sev=(); row_design=(); row_tok=(); row_opt=(); cur_opt=0; cur_design=""; cur_grant=""; all_rec=0
not_given=""; row_hash=(); row_rec=(); row_handoff=(); cur_hash=""; cur_handoff=""
cur_grant_status=""; DEFER=' · deferred by grant'
node_lines=""; node=0
sev_of() { case "$1" in grant) echo 0 ;; unblock) echo 1 ;; do) echo 2 ;; answer) echo 3 ;; review) echo 4 ;;
                        prom) echo 5 ;; merge) echo 6 ;; held) echo 6 ;; waits) echo 6 ;; close) echo 7 ;; continue) echo 8 ;; inputs) echo 9 ;;
                        report) echo 10 ;; *) echo 11 ;; esac; }
old_row() { # <verb> <link> -> OLD, the first unused old row's index, or -1
  local i; OLD=-1
  for ((i = 0; i < ${#o_verb[@]}; i++)); do
    [ "${o_used[$i]}" = 0 ] && [ "${o_verb[$i]}" = "$1" ] && [ "${o_rel[$i]}" = "$2" ] && { OLD=$i; return; }
  done
}
old_hash() { # <verb> <link> <label> -> the hash the last render stored for that key; `none` when it stored no entry
  [ -f "$inst/$AB_ROW_IDS/hashes" ] || { echo none; return 0; }
  awk -F'\t' -v k="$1	$2	$3" 'FILENAME == ARGV[1] { h[$1] = $2; next }
    $2 "\t" $3 "\t" $4 == k { print (($1 in h) ? h[$1] : "none"); exit }' "$inst/$AB_ROW_IDS/hashes" "$inst/$AB_ROW_IDS/map" 2>/dev/null
}
carried() { # <verb> <link> <fresh> <label>
  local h
  CARRIED="$3"
  [ "$carry" = 1 ] && [ "${touched#* "${2#/}" }" = "$touched" ] || return 0
  old_row "$1" "$2"; [ "$OLD" -ge 0 ] || return 0
  o_used[$OLD]=1
  case "$1" in answer|grant) h="$(old_hash "$1" "$2" "$4")"; [ "$h" = none ] || [ "$h" = "$cur_hash" ] || return 0 ;; esac
  CARRIED="${o_text[$OLD]%% · \[design\](*}"
  [ -z "$cur_grant" ] || { CARRIED="${CARRIED% · grant: *}"; CARRIED="${CARRIED%"$DEFER"}"; }
}
deferred() { # <verb> -> 0 when the task's grant defers this row's verb
  [ -n "$cur_grant" ] || return 1
  case "$1" in
    prom) [ "$yolo_promotes" = 1 ] && [ "$cur_yolo" = 1 ] && return 1; return 0 ;;
    merge) [ -n "$cur_grant_status" ] && [ "$cur_grant_status" != draft ] ;;
    *) return 1 ;;
  esac
}
add() { # <glyph> <verb> <label> <title> <link> <text>
        local mark=""; ! deferred "$2" || mark="$DEFER"
        case "$2" in answer|grant|prom|unblock|close|merge|held) carried "$2" "$5" "$6" "$3" ;; *) CARRIED="$6" ;; esac
        row_txt+=("$1"$'\x1f'"$2"$'\x1f'"$4"$'\x1f'"$5"$'\x1f'"$CARRIED$mark$cur_grant"); row_key+=("$2	$5	$3")
        row_hash+=("$cur_hash"); row_rec+=("$all_rec"); row_handoff+=("$cur_handoff")
        row_node+=("$node"); row_sev+=("$(sev_of "$2")"); row_opt+=("$cur_opt")
        [ "$2" = prom ] && row_design+=("$cur_design") || row_design+=("")
        if [ -n "$mark" ] || [ "$cur_opt" != 0 ]; then row_tok+=(""); else row_tok+=("$(all_tok "$2" "$CARRIED$cur_grant")"); fi; }
all_tok() { # <verb> <row text> -> its token in the all-at-once line, or nothing
  printf '%s' "$2" | grep -qiE '^  > warning: |recommended: (wait|don.?t|do not)' && return 0
  case "$1" in
    prom|merge) printf '%s' "$2" | grep -qiE '^(unverified|stale|no design yet) |(^|[^[:alpha:]])wait([^[:alpha:]]|$)' \
                  || { [ "$1" = prom ] && printf prom || printf mrg; } ;;
    review) [[ ! "$2" =~ ^D[0-9]+: ]] || [[ "$2" == *' · ok queued'* ]] || printf ok ;;
    answer|grant) [ "$all_rec" = 0 ] || printf ans ;;
  esac
}
# A live task becomes a sort node whether or not it renders a row, so an edge through an
# in-progress or other-owner task still orders what it separates.
add_node() { # <file> <rel> <slug>
  node=$((node + 1))
  local b; b="$(basename "$2" .md)"
  node_lines="${node_lines}N	$node	$3	$b	$2
"
  [ "$2" = "${2#/projects/*/tasks/}" ] && return
  local d
  # Unparsable `depends_on` is no edge, not a failed render: ordering is the only casualty.
  while IFS= read -r d; do
    [ -n "$d" ] && node_lines="${node_lines}D	$node	$d
"
  done <<EOF
$(entries "$1" depends_on || true)
EOF
}

# A never-dispatched research task research-deliverable.sh clears: one `👉 do` row to start or close it.
research_row() { # <file> <rel> <title> <status>
  local v ask rec="" nb hold=""
  v="$(bash "$HERE/research-deliverable.sh" "$1" 2>/dev/null | sed -n 1p)" || return 0
  ask="review the deliverable and close it"; [ "$4" != ready ] || ask="start it, or $ask"
  case "$v" in
    complete) ask="deliverable looks complete: review it, then close"; rec=" (recommended: close — every criterion passes)" ;;
    incomplete) rec=" (recommended: start — a criterion still fails)"; [ "$4" = ready ] || rec=" (recommended: finish it — a criterion still fails)" ;;
    unchecked) ;;
    *) return 0 ;;
  esac
  if [ "$4" = ready ]; then
    case "$v" in incomplete|unchecked) cur_opt=1 ;; esac
    if nb="$(not_before "$1")" && [[ "$nb" > "$(nb_today)" ]]; then
      cur_opt=2; hold="not before $nb — "; rec=" (recommended: wait until $nb)"
    fi
  fi
  add "👉" do research "$3" "$2" "$hold$ask; close: \`answer.sh --done ${2#/}\`$rec"; cur_opt=0
}

# A session whose recorded profile this clone cannot use reads unknown for good: forgetting the
# record, from the bundle root, is the owner's one way out (SCHEMA.md → `session:`).
profile_row() { # <task> <rel> <title>
  local sid
  case "$(fmfirst "$1" status)" in done|cancelled) return 0 ;; esac
  sid="$(awk 'NR == 1 && $0 == "---" { fm = 1; next } fm && $0 == "---" { exit }
    fm && index($0, "session:") == 1 { sub(/^session:[[:space:]]*/, ""); sub(/[[:space:]]+#.*$/, ""); gsub(/["\047 ]/, ""); print; exit }' "$1")"
  [[ "$sid" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})?$ ]] || return 0
  bash "$HERE/agent-sessions.sh" --profile-of "$1" profile >/dev/null 2>&1; [ $? -eq 4 ] || return 0
  add "👉" do session "$3" "$2" "session ${sid%%-*} unknown: its recorded profile is gone or not usable on this clone, so it may still be running — once it is over, run \`agent-sessions.sh forget . $sid\` from the bundle root (recommended: check it under that profile first)"
}

# One `👉 do` row per D<n> whose queued answer ended in a verdict that recorded nothing and whose review
# row does not already say so: an overturn, or a project whose D<n> render no review row.
queued_rows() { # <project.md> <slug> <D<n>s already marked>
  local t q v k ds="" al="" read=0 e rest again
  while IFS=$'\t' read -r t q v k; do
    [ "$t" = "${1#"$inst"/}" ] && [ "${3#* "$q" }" = "$3" ] || continue
    case "$v" in mismatch|refused|failed|expired|interrupted|invalid) ;; *) continue ;; esac
    if [ "$read" = 0 ]; then
      ds="$(entries "$1" decisions)" && al="$(entries "$1" acknowledged_decisions)" || fail3 "cannot read decisions in $t"
      read=1
    fi
    again="send it again: \`/loopd:answer $t $q ok\`"; [ "$k" = ok ] || again="send it again: \`/loopd:answer $t $q --text <answer>\`"
    e="$(grep -m1 -- "^$q: " <<<"$ds")"
    if [ -n "$e" ]; then
      case "$e" in *" --- "*) rest="${e##* --- }"; [ -z "${rest//[[:space:]]/}" ] || continue ;; esac
    else
      ! sed -E 's/^[0-9TZ:-]+( by [^·]*)? · //' <<<"$al" | grep -q -- "^$q: " || continue
      again="$q is no longer listed there: read the project's decisions first"
    fi
    add_node "$1" "/$t" "$2"
    add "👉" do "$q" "$(title_of "$1")" "/$t" "$q: your queued $k ended $v, so nothing was recorded (recommended: $again)"
  done <<<"$oks"
}

# The default trailers, assigned rather than inlined: a backtick or an apostrophe inside a
# `${x:-…}` default is re-parsed by the shell and the script will not even load.
DEF_PROM='refined & clean'
DEF_UNBLOCK='blocked — run `/loopd:answer <task path>` with your decision'
REC_BLOCKER=' (recommended: unblock — once it clears, else cancel it)'
REC_NO_BLOCKER='blocked, no blocker recorded (recommended: read the task — then unblock or cancel it)'
DEF_CLOSE='all tasks terminal → `/close-project '
DEF_PARKED=' (recommended: unblock — fresh round on the kept branch)'
PARKED_RE='^[-*] ([0-9T:Z-]+) parked: (agent-sessions\.sh full exit [12]|session back: [a-z]+|pr closed) on [^ ]+( · (https://github\.com/[A-Za-z0-9._-]+/([A-Za-z0-9._-]+)/pull/([0-9]+)) (draft|open|closed)( · checks (pass|fail|pending|unknown))?)?$'

# A blocked task's current `parked:` note (lib/parked-note.sh) with a PR, or a session back, names
# both on its unblock row; any other blocked task keeps DEF_UNBLOCK. A session whose
# recorded profile (agent-sessions.sh remember) this clone cannot use is unknown: its row recommends no unblock.
parked_text() { # <task> -> the unblock row's text, or nothing
  local n ts cause pr="" st="" ck="" rec=""
  n="$(parked_note "$1" 2>/dev/null)" || return 0
  [[ "$n" =~ $PARKED_RE ]] || return 0
  ts="${BASH_REMATCH[1]}"; cause="${BASH_REMATCH[2]}"
  [ -n "${BASH_REMATCH[4]}" ] && pr=" · [${BASH_REMATCH[5]}#${BASH_REMATCH[6]}](${BASH_REMATCH[4]}) ${BASH_REMATCH[7]}"
  [ -n "${BASH_REMATCH[9]}" ] && ck=" · checks ${BASH_REMATCH[9]}"
  if ! bash "$HERE/agent-sessions.sh" --profile-of "$1" profile >/dev/null 2>&1; then
    printf 'parked: session unknown, its profile not readable here%s%s · read %s — do not unblock: it may still be running' "$pr" "$ck" "$ts"
    return 0
  fi
  case "$cause" in
    'agent-sessions.sh full exit '*) [ -n "$pr" ] || return 0; st="session gone"; rec="$DEF_PARKED" ;;
    'session back: '*|'pr closed') st="$cause" ;;
    *) return 0 ;;
  esac
  printf 'parked: %s%s%s · read %s — %s%s' "$st" "$pr" "$ck" "$ts" "${DEF_UNBLOCK#blocked — }" "$rec"
}

# The `continue` row's sentence is the script's, not the model's: it carries the one line the
# human pastes to answer, and a per-tick rewording would lose it.
due="$(bash "$HERE/continue-checkpoint.sh" --instance "$inst" 2>/dev/null)" || due=""
oks=""; [ ! -d "$inst/${AB_QUEUE%/*}" ] || oks="$(bash "$HERE/web-queue.sh" oks --instance "$inst" 2>/dev/null)" || oks=""
yolo_on=0; yolo_promotes=0; ya="$(bash "$HERE/resolve-autonomy.sh" --bundle "$inst" 2>/dev/null)" && yolo_on=1
[ "$yolo_on" = 1 ] && grep -qx 'promotes: yolo' "$ya" 2>/dev/null \
  && bash "$HERE/yolo-keep-guards.sh" --instance "$inst" gate >/dev/null 2>&1 && yolo_promotes=1
# Only an answered `held` holds the close row: a helper that fails shows it, as before the delay.
close_held() { [ "$(bash "$HERE/close-delay.sh" --instance "$inst" "$1" 2>/dev/null | cut -f3)" = held ]; }

# A done task whose `pr:` still names an OPEN PR gets one ⏸ held row per such PR, and holds its project's close
# row: one pr-states.sh read over the done tasks changed within closeAfterDays (absent ⇒ 5; at least 1 day),
# `pr:` frontmatter only (loopd-core D544). An unread state, or AWAITING_GH_READ=off, shows no row.
WHY_DONE_OPEN="the task is done but this PR is still open — merge it through its review, or close it"
done_open=""
dpairs=""
if [ "${AWAITING_GH_READ:-on}" != off ]; then
  cad="$(bash "$HERE/resolve-config.sh" --instance "$inst" closeAfterDays 2>/dev/null)"
  case "$cad" in ''|*[!0-9]*) cad=5 ;; esac; [ "$cad" -ge 1 ] || cad=1
  recent=""
  if git -C "$inst" rev-parse --verify -q HEAD >/dev/null 2>&1; then
    recent=" $( { git -C "$inst" log --since="$cad days ago" --name-only --relative --format= -- projects
      git -C "$inst" diff --name-only --relative HEAD -- projects
      git -C "$inst" ls-files --others --exclude-standard -- projects; } 2>/dev/null | sort -u | tr '\n' ' ')"
  fi
  dpairs="$(for pm in "$inst"/projects/*/project.md; do
    [ -f "$pm" ] && [ "$(fmfirst "$pm" status)" != done ] || continue
    for f in "$(dirname "$pm")"/tasks/*.md; do
      [ -f "$f" ] && [ "$(fmfirst "$f" status)" = done ] || continue
      r="${f#"$inst"/}"; [ -z "$recent" ] || [ "${recent#* "$r" }" != "$recent" ] || continue
      awk 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { exit } /^pr:/ { on = 1; print; next }
           on && /^[A-Za-z_]+:/ { exit } on' "$f" | grep -oE 'https://github\.com/[^]"[:space:],/]+/[^]"[:space:],/]+/pull/[0-9]+' |
        awk -v r="/$r" '!seen[$0]++ { print r "\t" $0 }'
    done
  done)"
  if [ -n "$dpairs" ]; then
    dstates="$(bash "$HERE/pr-states.sh" $(cut -f2 <<<"$dpairs" | sort -u) 2>/dev/null)" &&
      done_open="$(awk 'NR == FNR { if ($2 == "OPEN") o[$1] = 1; next } o[$2]' <(printf '%s\n' "$dstates") FS='\t' <(printf '%s\n' "$dpairs"))"
  fi
fi

for pm in "$inst"/projects/*/project.md; do
  [ -f "$pm" ] || continue
  [ -r "$pm" ] || fail3 "cannot read $pm"
  [ "$(fmfirst "$pm" status)" = done ] && continue
  slug="$(basename "$(dirname "$pm")")"
  ntask=0; nterm=0; owed=0
  held=0; paused "$pm" && held=1
  if [ "$held" = 0 ] && waiting_inputs "$pm" && mine "$pm"; then
    held=1; add_node "$pm" "${pm#"$inst"}" "$slug"
    add "📥" inputs "" "$(title_of "$pm")" "${pm#"$inst"}" \
      "add your files to \`projects/$slug/sources/\` — the next tick releases it and refines from them · no files after all ⇒ set \`inputs: now\` in project.md"
  fi
  pkind="$(fmfirst "$pm" kind | tr -d "\"' ")"
  cur_yolo=0; [ "$(fmfirst "$pm" autonomy | tr -d "\"'" | sed 's/[[:space:]]*$//')" = yolo ] && cur_yolo=1
  cur_design=""; [ -f "$(dirname "$pm")/design.md" ] && cur_design="${pm%project.md}design.md" && cur_design="${cur_design#"$inst"}"

  for f in "$(dirname "$pm")"/tasks/*.md; do
    cur_grant=""
    [ -f "$f" ] || continue
    [ -r "$f" ] || fail3 "cannot read $f"
    gline="$(grant_line "$f")"; cur_grant="$(grant_of "$gline")"; cur_grant_status="$(grant_status "$gline")"
    rel="${f#"$inst"}"
    st="$(fmfirst "$f" status)"; st="${st%% *}"
    ntask=$((ntask + 1))
    case "$st" in
      done|cancelled)
        nterm=$((nterm + 1))
        ol="$(awk -F'\t' -v r="$rel" '$1 == r { print $2 }' <<<"$done_open")"
        ho=""; ! grep -qE 'hand-off |: do: (deploy|slack post) ' "$f" || ho=1
        if [ -n "$ol$ho" ] && mine "$f"; then
          n0=${#row_txt[@]}; add_node "$f" "$rel" "$slug"; t="$(title_of "$f")"; [ -z "$ho" ] || handoffs_of "$f" "$rel" "$t"
          while IFS= read -r u; do
            [ -n "$u" ] || continue
            l="${u#https://github.com/*/}"; add "⏸" held "$u" "$t" "$rel" "[${l%%/*}#${u##*/}]($u) merge held: $WHY_DONE_OPEN"
          done <<<"$ol"
          [ "${#row_txt[@]}" -gt "$n0" ] && owed=1
        fi
        continue ;;
    esac
    add_node "$f" "$rel" "$slug"
    mine "$f" || continue
    t="$(title_of "$f")"
    trail="$(lookup "$f" trailer)"
    if [ "$held" = 1 ]; then
      merge_rows "$f" "$rel" "$t" "$trail"
      continue
    fi
    profile_row "$f" "$rel" "$t"

    # UNANSWERED questions only: an entry carrying ` --- ` is answered and belongs to
    # step 2's fold, not to the human's queue.
    # A --trailer replaces the question text, never its recommendation: that follows it.
    qs=""; qr=""; qn=0; qall=1; qh=""
    qlist="$(entries "$f" open_questions)" || fail3 "cannot read open_questions in $rel"
    while IFS= read -r e; do
      [ -n "$e" ] || continue
      case "$e" in *' --- '*) continue ;; esac
      qn=$((qn + 1))
      case "$e" in
        Q[0-9]*': do: deploy '*|Q[0-9]*': do: slack post '*|Q[0-9]*': do: qa rerun '*|Q[0-9]*': do: session unknown '*|Q[0-9]*': do: '*'hand-off '*) do_row "$e" "$f" "$rel" "$t"; continue ;;
      esac
      r="$(rec_of "$f" "$e")"; rh="${r%%$'\x1f'*}"; r="${r#*$'\x1f'}"
      [ "$r" != "no recommendation — not given" ] || not_given="$not_given$rel $(qlabel "$e")"$'\n'
      [ -z "$rh" ] || rh="$(qlabel "$e")=$rh"
      if is_grant "$e"; then
        all_rec=0; [ "${r#recommended: }" = "$r" ] || all_rec=1
        cur_hash="$rh"
        if [ -n "$trail" ]; then add "🧰" grant "$(qlabel "$e")" "$t" "$rel" "$trail${r:+ (${e%%:*} $r)}"
        else add "🧰" grant "$(qlabel "$e")" "$t" "$rel" "$e${r:+ ($r)}"; fi
        cur_hash=""
        continue
      fi
      [ -z "$rh" ] || qh="${qh:+$qh;}$rh"
      qs="${qs:+$qs; }$e${r:+ ($r)}"
      [ "${r#recommended: }" != "$r" ] || qall=0
      [ -z "$r" ] || qr="${qr:+$qr; }${e%%:*} $r"
    done <<EOF
$qlist
EOF
    all_rec=$qall; cur_hash="$qh"
    if [ -n "$qs" ] && [ -n "$trail" ]; then add "❓" answer "" "$t" "$rel" "$trail${qr:+ ($qr)}"
    elif [ -n "$qs" ]; then add "❓" answer "" "$t" "$rel" "$qs"; fi
    cur_hash=""

    merge_rows "$f" "$rel" "$t" "$trail"

    case "$st" in
      draft)
        # A draft with questions is already queued above as answer/grant; only a CLEAN
        # refined draft is the human's promote.
        crit="$(entries "$f" acceptance_criteria)" || fail3 "cannot read acceptance_criteria in $rel"
        rb=1; [ "$carry" = 0 ] || { rebake_owed "$f"; rb=$?; }
        if [ "$qn" = 0 ] && [ -n "$crit" ] && [ "$rb" = 1 ]; then
          pm_mark="$(facts_mark "$f" "$rel")$(design_mark "$f" "$pm")"; [ -n "$pm_mark" ] || pm_mark="$(yolo_mark "$f")"
          add "✅" prom "" "$t" "$rel" "$pm_mark${trail:-$DEF_PROM}"
        fi ;;
      blocked)
        pk="$(parked_text "$f")"; bl=""
        [ -n "$pk$trail" ] || { bl="$(blocker_of "$f")"; bl="${bl:+blocked: $bl$REC_BLOCKER}"; }
        add "⛔" unblock "" "$t" "$rel" "${pk:-${trail:-${bl:-$REC_NO_BLOCKER}}}"$'\n'"  > step: /loopd:answer ${rel#/}" ;;
    esac
    [ "$st" != ready ] || held_deps "$f" "$rel" "$t"
    case "$st" in ready|in-progress|in-review)
      tk="$(fmfirst "$f" kind | tr -d "\"' ")"; [ "${tk:-$pkind}" != research ] || research_row "$f" "$rel" "$t" "$st" ;;
    esac
  done
  cur_grant=""

  qshown=" "; d_info=0; [ "$yolo_on" = 1 ] && [ "$cur_yolo" = 1 ] && bash "$HERE/well-specified.sh" --info-only "$pm" && d_info=1
  if [ "$held" = 0 ] && [ "$d_info" = 0 ] && grep -q '^decisions:' "$pm" && mine "$pm"; then
    dlist="$(entries "$pm" decisions)" || fail3 "cannot read decisions in ${pm#"$inst"}"
    add_node "$pm" "${pm#"$inst"}" "$slug"
    while IFS= read -r e; do
      case "$e" in D[0-9]*:*) ;; *) continue ;; esac
      case "$e" in *' --- '*[![:space:]]*) [ -n "$(printf '%s' "${e##* --- }" | tr -d '[:space:]')" ] && continue ;; esac
      okq="$(awk -F'\t' -v t="${pm#"$inst"/}" -v q="${e%%:*}" '$1 == t && $2 == q { print $4 " " $3 }' <<<"$oks")"
      okrec=ok
      case "$okq" in
        'ok pending') okq=' · ok queued: the next tick applies it' ;;
        'overturn pending') okq=""; okrec="wait — your overturn is queued, and the next tick applies it" ;;
        ok\ mismatch|ok\ refused|ok\ failed|ok\ expired|ok\ interrupted|ok\ invalid)
          okq=" · queued $okq: reply ok again"; qshown="$qshown${e%%:*} " ;;
        overturn\ mismatch|overturn\ refused|overturn\ failed|overturn\ expired|overturn\ interrupted|overturn\ invalid) continue ;;
        *) okq="" ;;
      esac
      add "👀" review "${e%%:*}" "$(title_of "$pm")" "${pm#"$inst"}" "$e (recommended: $okrec)$okq"
    done <<EOF
$dlist
EOF
  fi
  queued_rows "$pm" "$slug" "$qshown"

  if [ "$held" = 0 ] && [ "$owed" = 0 ] && [ "$ntask" -gt 0 ] && [ "$ntask" = "$nterm" ] && mine "$pm" && ! close_held "$slug"; then
    add_node "$pm" "${pm#"$inst"}" "$slug"
    pt="$(title_of "$pm")"; ptrail="$(lookup "$pm" trailer)"
    add "🏁" close "" "$pt" "${pm#"$inst"}" "${ptrail:-$DEF_CLOSE$slug\`}"
  fi

  ck="$(printf '%s\n' "$due" | awk -F'\t' -v p="${pm#"$inst"}" '$1 == p { print; exit }')"
  if [ -n "$ck" ] && [ "$held" = 0 ] && mine "$pm"; then
    IFS=$'\t' read -r _ ckwho ckwhy ckrec <<EOF
$ck
EOF
    add_node "$pm" "${pm#"$inst"}" "$slug"
    add "⏳" continue "" "$(title_of "$pm")" "${pm#"$inst"}" \
      "$ckwho: should this continue? $ckwhy · yes ⇒ add \`continued: $ckrec\` to project.md · no ⇒ pause or close it"
  fi
done

# A `👀 review` row per gate-file PR the tick merged whose mark names a critical class (lib/gate-mark.sh),
# while the plugin that merged it is the one running. It carries no D<n>; a single-id `ok` signs its mark (reply.sh).
gate_ver="$(head -n1 "$HERE/../VERSION" 2>/dev/null | tr -cd '0-9A-Za-z.-')"
for m in "$inst/$AB_GATE_MERGES"/*; do
  gm_read "$m" || continue
  [ -n "$gate_ver" ] && [ "$GM_VER" = "$gate_ver" ] && [ -z "$GM_SIGNED" ] && [ "$GM_CLASS" != - ] && [[ "$GM_HEAD" =~ ^[0-9a-f]{40}$ ]] || continue
  [[ "$GM_URL" =~ ^https://github\.com/[A-Za-z0-9._-]+/([A-Za-z0-9._-]+)/pull/([0-9]+)$ ]] || continue
  add_node "$m" "$GM_URL" gate-merges
  add "👀" review "" "${BASH_REMATCH[1]}#${BASH_REMATCH[2]}" "$GM_URL" \
    "the loop merged this gate-file PR at ${GM_HEAD:0:7}, touches ${GM_CLASS//,/, } (recommended: read it before \`/loopd:update\` installs it)"
done

# A `👉 report` row per loopd-generic cause review-causes.sh queued (D13): never a question, so no yolo tick answers it.
UPQ=.loopd/review-ledger/upstream-pending.txt
if [ -s "$inst/$UPQ" ] && [ "$(bash "$HERE/resolve-config.sh" --instance "$inst" upstreamLearnings 2>/dev/null)" != off ]; then
  while IFS=$'\t' read -r ufp ucat _; do
    [[ "$ufp" =~ ^[0-9a-f]{12}$ ]] && [[ "$ucat" =~ ^[a-z-]+$ ]] || continue
    add_node "$inst/$UPQ" "/$UPQ" upstream
    add "👉" report "" "report to loopd? $ucat" "/$UPQ" \
      "a review cause seen across PRs here, maybe in other installations too · \`/loopd:report-upstream $ufp\` shows the exact text before anything is posted (no recommendation)"
  done < <(awk -F'\t' '!s[$1]++' "$inst/$UPQ")
fi

order_rows() { # -> row indexes, one per line, in render order
  local i
  { printf '%s' "$node_lines"
    for f in "$inst"/projects/*/tasks/*.md; do [ -f "$f" ] && printf 'F\t%s\n' "${f#"$inst"}"; done
    for ((i = 0; i < ${#row_txt[@]}; i++)); do
      printf 'R\t%s\t%s\t%s\n' "$i" "${row_node[$i]}" "${row_sev[$i]}"
    done
  } | awk -F'\t' "$(cat "$HERE/lib/dep-resolve.awk")"'
    $1 == "F" { files[$2] = 1; next }
    $1 == "N" { slug[$2] = $3; rel[$2] = $5; node_of[$5] = $2; nodes[++nn] = $2; next }
    $1 == "D" { dep[$2, ++nd[$2]] = $3; next }
    $1 == "R" { r = $2; rnode[r] = $3; rsev[r] = $4; rows[++nr] = r; nrows[$3]++; next }
    function resolve(d, e,   t) {   # edge blocker -> dependent e
      t = dep_resolve(d, slug[e], files)
      if (t in node_of) addedge(node_of[t], e)
    }
    function addedge(b, e) { if (!((b, e) in edge)) { edge[b, e] = 1; out[b, ++no[b]] = e } }
    END {
      for (k = 1; k <= nn; k++) { e = nodes[k]; for (j = 1; j <= nd[e]; j++) resolve(dep[e, j], e) }
      # reach[s, t]: t is reachable from s. An edge whose dependent reaches its blocker is
      # inside a cycle, and is dropped.
      for (k = 1; k <= nn; k++) {
        s = nodes[k]; h = 0; t = 0
        for (j = 1; j <= no[s]; j++) { x = out[s, j]; if (!((s, x) in reach)) { reach[s, x] = 1; q[++t] = x } }
        while (h < t) {
          y = q[++h]
          for (j = 1; j <= no[y]; j++) { x = out[y, j]; if (!((s, x) in reach)) { reach[s, x] = 1; q[++t] = x } }
        }
      }
      for (k in edge) { split(k, p, SUBSEP); if (!((p[2], p[1]) in reach)) { kept[p[1], p[2]] = 1; blockers[p[2]]++ } }
      # A task is cleared once every row of it and every blocker of it has rendered; a row
      # is free once every blocker of its task is cleared. Of the free rows, the smallest
      # (severity, glob position) renders next.
      left = nr
      while (left > 0) {
        do {
          moved = 0
          for (k = 1; k <= nn; k++) {
            n = nodes[k]
            if (!(n in cleared) && nrows[n] + 0 == 0 && waiting(n) == 0) { cleared[n] = 1; moved = 1
              for (j = 1; j <= no[n]; j++) if ((n, out[n, j]) in kept) pend[out[n, j]]++ }
          }
        } while (moved)
        best = ""
        for (j = 1; j <= nr; j++) {
          r = rows[j]
          if (r in done || waiting(rnode[r]) > 0) continue
          if (best == "" || rsev[r] + 0 < rsev[best] + 0 || (rsev[r] + 0 == rsev[best] + 0 && r + 0 < best + 0)) best = r
        }
        if (best == "") for (j = 1; j <= nr; j++) if (!(rows[j] in done)) { best = rows[j]; break }
        print best; done[best] = 1; nrows[rnode[best]]--; left--
      }
    }
    function waiting(n) { return blockers[n] - pend[n] }
  '
}

# Never drop a row and never print one twice: anything the sort did not return exactly
# once, in range, renders in glob order instead.
rows=""
ord="$(order_rows 2>/dev/null)" || ord=""
nrow=${#row_txt[@]}
if [ "$(printf '%s\n' "$ord" | grep -cE '^[0-9]+$')" != "$nrow" ] \
   || [ "$(printf '%s\n' "$ord" | grep -E '^[0-9]+$' | sort -un | awk -v n="$nrow" '$1 < n' | wc -l | tr -d ' ')" != "$nrow" ]; then
  ord="$(seq 0 $((nrow - 1)) 2>/dev/null)"
fi
[ "$nrow" -gt 0 ] || ord=""
ord="$(for want in 0 1 2; do while IFS= read -r i; do [ -z "$i" ] || [ "${row_opt[$i]}" != "$want" ] || echo "$i"; done <<<"$ord"; done)"

# STABLE ROW IDS. Only a render to the real AWAITING.md moves the map: a new key takes the
# next value of a counter that never goes back, not even past the largest id on the page, and
# the map keeps only this render's rows. It is written under a mkdir lock, temp + mv, before
# the page; a failed write leaves the page as it was. Another --out reads it and shows ids only
# when every row has one.
map="$inst/$AB_ROW_IDS/map"; lockd="$inst/$AB_ROW_IDS/lock"; locked=""
trap '[ -z "$locked" ] || rmdir "$locked" 2>/dev/null' EXIT
real=0; [ "$(norm "$out")" = "$inst/$AB_AWAITING" ] && real=1
if [ "$real" = 1 ]; then
  { mkdir -p "$inst/$AB_ROW_IDS" && { [ -e "$inst/$AB_ROW_IDS/.gitignore" ] || printf '*\n' > "$inst/$AB_ROW_IDS/.gitignore"; }; } 2>/dev/null \
    || fail3 "cannot create $AB_ROW_IDS"
  for _w in $(seq 1 50); do
    mkdir "$lockd" 2>/dev/null && { locked="$lockd"; break; }
    [ -n "$(find "$lockd" -maxdepth 0 -mmin +1 2>/dev/null)" ] && rmdir "$lockd" 2>/dev/null
    sleep 0.1
  done
  [ -n "$locked" ] || fail3 "the row-id map is locked: $lockd"
fi
keys=""; hashes="$inst/$AB_ROW_IDS/hashes"
while IFS= read -r i; do [ -z "$i" ] || keys="$keys${row_key[$i]}	${row_hash[$i]}
"; done <<EOF
$ord
EOF
ids="$(printf '%s' "$keys" | awk -F'\t' -v map="$map" -v page="$out" -v real="$real" -v tmp="$map.tmp.$$" -v hashes="$hashes" \
  "$(cat "$HERE/lib/row-id.awk")"'
  BEGIN {
    next_id = 1
    while ((getline l < map) > 0) {
      split(l, f, "\t")
      if (f[1] == "next" && f[2] ~ /^[0-9]+$/) { if (f[2] + 0 > next_id) next_id = f[2] + 0; continue }
      if (f[1] ~ /^[0-9]+$/) { k = f[2] "\t" f[3] "\t" f[4]; id[k] = f[1]; if (f[1] + 1 > next_id) next_id = f[1] + 1 }
    }
    close(map)
    while ((getline l < hashes) > 0) { split(l, f, "\t"); hs[f[1]] = f[2] }
    close(hashes)
    while ((getline l < page) > 0) { x = rowid(l); if (x != "" && x + 1 > next_id) next_id = x + 1 }
    close(page)
  }
  { k = $1 "\t" $2 "\t" $3; if (++seen[k] > 1) k = k "#" seen[k]
    if (k in id && (!(id[k] in hs) || hs[id[k]] == $4)) got = id[k]; else if (real) { got = next_id++; id[k] = got } else got = ""
    out[NR] = got; key[NR] = k; hash[NR] = $4 }
  END {
    if (real) {
      printf "next\t%d\n", next_id > tmp
      for (i = 1; i <= NR; i++) { printf "%s\t%s\n", out[i], key[i] > tmp; printf "%s\t%s\n", out[i], hash[i] > (tmp ".h") }
      if (close(tmp) != 0 || (NR && close(tmp ".h") != 0)) exit 3
    }
    for (i = 1; i <= NR; i++) print out[i]
  }')" || { rm -f "$map.tmp.$$" "$map.tmp.$$.h"; fail3 "cannot write the row-id map"; }
if [ "$real" = 1 ]; then
  [ -e "$map.tmp.$$.h" ] || : > "$map.tmp.$$.h"
  mv "$map.tmp.$$.h" "$hashes" 2>/dev/null && mv "$map.tmp.$$" "$map" 2>/dev/null \
    || { rm -f "$map.tmp.$$" "$map.tmp.$$.h"; fail3 "cannot write the row-id map"; }
elif [ "$(printf '%s\n' "$ids" | grep -c .)" != "$nrow" ]; then ids=""
fi

linked=" "; pos=0; all=""; orows=""; hrows=""
while IFS= read -r i; do
  [ -n "$i" ] || continue
  pos=$((pos + 1)); rid="$(printf '%s\n' "$ids" | sed -n "${pos}p")"
  [ -z "${row_tok[$i]}" ] || all="$all${row_tok[$i]} ${rid:-$pos}
"
  r="${row_txt[$i]}"; rg="${r%%$'\x1f'*}"; r="${r#*$'\x1f'}"; rv="${r%%$'\x1f'*}"; r="${r#*$'\x1f'}"
  rt="${r%%$'\x1f'*}"; r="${r#*$'\x1f'}"; rl="${r%%$'\x1f'*}"; r="${r#*$'\x1f'}"
  line="$(row "$rg" "$rv" "$rid" "$rt" "$rl" "$r")"
  dz="${row_design[$i]}"
  if [ "${row_opt[$i]}" = 2 ]; then hrows="$hrows$line
"
  elif [ "${row_opt[$i]}" = 1 ]; then orows="$orows$line
"
  # One design link per project: its first promote row in render order, never again.
  elif [ -n "$dz" ] && [ "${linked#* "$dz" }" = "$linked" ]; then
    rows="$rows$line · [design]($dz)$(pre_mortem_of "$inst$dz")
"; linked="$linked$dz "
  else
    rows="$rows$line
"
  fi
done <<EOF
$ord
EOF

n="$(printf '%s' "$rows" | ab_need_you "$inst" -)" || fail3 "cannot count the rows"
no="$(printf '%s' "$orows" | grep -c '^\* ')"; nh="$(printf '%s' "$hrows" | grep -c '^\* ')"
body="$rows"
[ -n "$rows" ] || body="_None._
"
all="$(printf '%s' "$all" | awk "$(cat "$HERE/lib/reply-ranges.awk")"'
  { if (!($1 in n)) order[++k] = $1; nums[$1, ++n[$1]] = $2 }
  END { if (NR < 2) exit
        for (i = 1; i <= k; i++) printf "%s%s", (i > 1 ? "; " : ""), ranged(order[i]) }')"
[ -z "$all" ] || body="$body
$AB_ALL_AT_ONCE\`$all\`
"

tmp="$out.tmp.$$"
{
  printf '# Awaiting you\n\n'
  printf 'Derived and gitignored — **do not hand-edit**. Rewritten from `projects/*/tasks/*.md`\n'
  printf 'by each dispatch tick that changed something. Set "awaiting": false in instance.config.json to turn the queue off.\n'
  if [ "$carry" = 1 ]; then
    printf 'Last refreshed: %s.\nUpdated: %s.\n\n' "$refreshed" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  else
    printf 'Last refreshed: %s.\n\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  fi
  printf '## 🔴 Awaiting you (%s)\n' "$n"
  printf '%s' "$body"
  [ -z "$orows" ] || printf '\n## Optional (%s)\n%s' "$no" "$orows"
  [ -z "$hrows" ] || printf '\n## Hidden (%s)\n%s' "$nh" "$hrows"
} > "$tmp" || { rm -f "$tmp"; fail3 "cannot write beside $out"; }
mv "$tmp" "$out" || { rm -f "$tmp"; fail3 "cannot replace $out"; }

write_json() {
  local json="${out%.md}.json" blk="$out.blk.$$" recs="$out.rows.$$" rc i r rl pos=0 tr prs org="" known=""
  [ ! -e "$inst/.git" ] || git -C "$inst" check-ignore -q "$json" 2>/dev/null || return 0
  rm -f "$json"
  [ "${AWAITING_GH_READ:-on}" != off ] || ! grep -q '^\* [^ ]* \*\*merge\*\*' "$out" || return 0
  bash "$HERE/needs-you-block.sh" --instance "$inst" > "$blk" 2>/dev/null; rc=$?
  case "$rc" in 0|1) ;; *) rm -f "$blk"; return 0 ;; esac
  while IFS= read -r i; do
    [ -n "$i" ] || continue
    pos=$((pos + 1)); tr=""; prs=""
    if [ -n "${row_handoff[$i]}" ]; then
      r="${row_txt[$i]}"; r="${r#*$'\x1f'}"; r="${r#*$'\x1f'}"; r="${r#*$'\x1f'}"; rl="$inst${r%%$'\x1f'*}"
      tr="$(fmfirst "$rl" target_repo)"; [ -n "$tr" ] || tr="$(fmfirst "$(dirname "$(dirname "$rl")")/project.md" target_repo)"
      prs="$(entries "$rl" pr 2>/dev/null | tr '\n' ' ')"
      [ -n "$known" ] || known="$(ls "$inst/repos" 2>/dev/null | tr '\n' ' ') "
      [ -n "$org" ] || org="$(bash "$HERE/resolve-config.sh" --instance "$inst" org 2>/dev/null)" || org=""
    fi
    printf '%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\0' "$(printf '%s\n' "$ids" | sed -n "${pos}p")" "${row_txt[$i]}" \
      "${row_rec[$i]}" "${row_hash[$i]}" "${row_handoff[$i]}" "$tr" "$prs" "${row_opt[$i]}"
  done > "$recs" <<EOF
$ord
EOF
  python3 - "$blk" "$recs" "$json" "$all" "$inst" "$AB_HANDOFFS" "$org" "$known" "$AB_ALL_AT_ONCE" <<'PY' 2>/dev/null || rm -f "$json"
import json, os, re, sys, time
blk, recs, dst, all_line, inst, store, org, known, all_pre = sys.argv[1:10]
rendered = open(blk, encoding="utf-8").read()
lines = rendered.split("\n")
recs = [r.split("\x1f") for r in open(recs, encoding="utf-8").read().split("\0") if r]
shape = lambda l: l.startswith(all_pre) or re.fullmatch(r"`(prom|mrg|cls|ans|ok|done)( \d+(-\d+)?)+`|Optional \(\d+\):", l)
tail = len(lines)
while tail and (lines[tail - 1] == "" or shape(lines[tail - 1])):
    tail -= 1
at = {}
for n, l in enumerate(lines[:tail]):
    m = re.match(r"- #(\d+) ", l)
    if m: at.setdefault(m.group(1), n)
rows = []
for k, (rid, glyph, verb, title, link, text, rec, digest, handoff, tr, prs, opt) in enumerate(recs):
    kind = "project" if link.endswith("/project.md") else "task"
    if opt == "2":
        rows.append({"id": int(rid), "verb": verb, "text": text.split("\n")[0], "task": link, "kind": kind, "hidden": True})
        continue
    a = at[rid]; end = next((at[r[0]] for r in recs[k + 1:] if r[11] != "2"), tail)
    stepped = text.count("\n  > step: ")
    under = [l for l in lines[a + 1:end] if not shape(l)]; notes = text.count("\n") - stepped; shown = 0 if verb in ("merge", "held") else notes
    if len(under) - shown not in (0, 1): raise ValueError(rid)
    head = lines[a][len("- #%s " % rid):]
    row = {"id": int(rid), "verb": verb, "text": head, "task": link, "kind": kind}
    if opt == "1": row["optional"] = True
    m = re.search(r" `((?:prom|mrg|cls|ans|ok|done) %s)`$" % rid, head)
    if m: row["reply"] = m.group(1); row["text"] = head = head[:m.start()]
    found = re.findall(r"recommended: ((?:\\.|[^)\\])*)\)", text)
    if verb in ("answer", "grant"):
        if rec == "1": row["recommendation"] = "; ".join(found)
    elif found: row["recommendation"] = found[0]
    if len(under) > shown: row["command"] = under[0]
    if notes: row["note"] = "\n".join(under[len(under) - notes:] if shown else [l for l in text.split("\n")[1:] if not l.startswith("  > step: ")])
    if " · deferred by grant · grant: " in "\n".join([text] + under): row["deferred"] = True
    m = re.search(r"\]\((https://github\.com/[^)\s]+/pull/\d+)\)", text)
    if m and verb in ("merge", "held"): row["link"] = m.group(1)
    if digest: row["hash"] = digest
    if handoff:
        hid, q, sentence = handoff.split("\x1d", 2)
        try: said = open(os.path.join(inst, store, hid + ".txt"), encoding="utf-8").read().split("\n")[0].strip()
        except OSError: said = ""
        tr = re.sub(r"\s+#.*$", "", tr).strip().strip("\"'")
        if said:
            row["handoff"] = {"sentence": sentence, "text": said, "file": "%s/%s.txt" % (store, hid), "question": q,
                              "repo": tr if re.fullmatch(r"[\w.-]+/[\w.-]+", tr) else "", "owner": org,
                              "known": known.split(), "prs": prs.split()}
    rows.append(row)
doc = {"schema_version": 1, "written_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "renderer": "bash", "rows": rows}
if all_line: doc["all_at_once"] = all_line
doc["rendered"] = rendered
with open(dst + ".tmp.%d" % os.getpid(), "w", encoding="utf-8") as f:
    json.dump(doc, f, ensure_ascii=False, indent=1); f.write("\n")
os.replace(f.name, dst)
PY
  rm -f "$blk" "$recs" "$json".tmp.*
}
[ "$real" != 1 ] || write_json || true
printf '%s' "$not_given" | sed '/^$/d; s/^/awaiting: no recommendation given: /'
echo "awaiting: $n item(s)${orows:+ (+$no optional)} -> $out"
