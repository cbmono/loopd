#!/usr/bin/env bash
# yolo-default.sh — may the loop take an open question's recommendation, or does the owner answer?
#   yolo-default.sh [--instance DIR] [--apply] <task-doc> <entry> | --guard <guard> <task-doc>
# Prints `auto <recommendation>` or `escalate <reason>`. The project's `autonomy:` is read at the
# committed HEAD; the AUTONOMY.md resolve-autonomy.sh prints must declare `takes-recommendations:
# <mode>`, which takes a receipted `Q<n>: advisor: … [class: none]` entry, and may declare
# `takes-any-recommendation: <mode>`, which takes any question with a `### Q<n>` Recommendation
# bar the guards yolo-keep-guards.sh keeps. --apply (tick lock held) records one `D<n>` and clears
# the entry citing it; --guard asks only whether the second line takes <guard>.
# Exit: 0 auto · 1 escalate · 2 usage · 3 auto, but the record failed and the entry stays open.
# Reasoning: the companion's AUTONOMY.md, its "Questions under" section.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
FOLD="$HERE/fold-answers.sh"
KEEP="$HERE/yolo-keep-guards.sh"
usage() { sed -n '3p' "$0" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "yolo-default: python3 is required" >&2; exit 2; }

inst=""; apply=0; task=""; entry=""; guard=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    --apply) apply=1; shift ;;
    --guard) [ $# -ge 2 ] || usage; guard="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) if [ -z "$task" ]; then task="$1"; elif [ -z "$entry" ]; then entry="$1"; else usage; fi; shift ;;
  esac
done
[ -n "$task" ] && [ -r "$task" ] || usage
if [ -n "$guard" ]; then [ -z "$entry" ] && [ "$apply" -eq 0 ] || usage; else [ -n "$entry" ] || usage; fi
tdir="$(cd "$(dirname "$task")" 2>/dev/null && pwd)" || usage
task="$tdir/$(basename "$task")"
proj="$(dirname "$tdir")/project.md"
[ -n "$inst" ] || inst="$(dirname "$(dirname "$(dirname "$tdir")")")"
inst="$(cd "$inst" 2>/dev/null && pwd)" || usage

escalate() { printf 'escalate %s\n' "$1"; exit 1; }

mode="$(git -C "$inst" show "HEAD:./projects/$(basename "$(dirname "$tdir")")/project.md" 2>/dev/null \
  | awk 'NR == 1 { if ($0 != "---") exit; next } /^---/ { exit } { print }' \
  | sed -n 's/^autonomy:[[:space:]]*["'"'"']*\([A-Za-z0-9_-]*\).*/\1/p' | head -1 | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')"
[ -n "$mode" ] && [ "$mode" != gated ] || escalate gated
autonomy_file="$(bash "$HERE/resolve-autonomy.sh" --bundle "$inst" 2>/dev/null)" || autonomy_file=""
[ -n "$autonomy_file" ] && [ -f "$autonomy_file" ] || escalate gated
grep -qiE "^#+[[:space:]]*Mode:[[:space:]]*\`?$mode\`?[[:space:]]*$" "$autonomy_file" || escalate gated
grep -qFx -- "takes-recommendations: $mode" "$autonomy_file" || escalate not-delegated
any=no; grep -qFx -- "takes-any-recommendation: $mode" "$autonomy_file" && any=yes
if [ -n "$guard" ]; then
  [ "$any" = yes ] || escalate not-delegated
  kept="$(bash "$KEEP" --instance "$inst" "$guard")"
  case $? in 0) echo auto; exit 0 ;; 1) escalate "${kept#keep }" ;; 2) usage ;; *) escalate keep-guards-unknown ;; esac
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/yolo-default.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
list() { bash "$FOLD" --list "$1" "$2" > "$TMP/$3" 2>/dev/null || escalate "unreadable $2"; }
list "$task" open_questions oq
list "$task" advisor_notes tn
list "$proj" advisor_notes pn
list "$proj" decisions pd
list "$proj" acknowledged_decisions pa
bash "$HERE/concern-class.sh" --list > "$TMP/classes" || exit 2
: > "$TMP/block"
if [[ "$entry" =~ ^(Q[0-9]+):\  ]]; then
  bash "$FOLD" --block "${BASH_REMATCH[1]}" "$task" > "$TMP/block" 2>/dev/null || : > "$TMP/block"
fi
held=no; [ -f "$inst/$AB_LOCK" ] && held=yes
tid="$(basename "$task" .md)"; [[ "$tid" =~ ^task-[0-9]+ ]] && tid="${BASH_REMATCH[0]}"

python3 - "$entry" "$TMP" "$tid" "$held" "$any" "$KEEP" "$inst" > "$TMP/verdict" <<'PY'
import json, os, re, subprocess, sys

entry, tmp, tid, held, anyrec, keep, inst = sys.argv[1:8]
anyrec = anyrec == "yes"
STAMP = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z(?: by [^\n]*?)? · ")
TAG = re.compile(r"^(.*\S) \[class: ([a-z-]+)\]$")
HEAD = re.compile(r"^(?:task-\d+(?: task-\d+)*: )?(?:(?:BLOCKER|WARNING|SUGGESTION) )?(pre-mortem|paraphrase): ")
ASK = re.compile(r"^ask (?:the )?(?:owner|human|user)\b", re.I)


def lines(name):
    return [l for l in open(os.path.join(tmp, name), encoding="utf-8").read().split("\n") if l]


def out(verdict, text):
    print("%s %s" % (verdict, text))
    sys.exit(0 if verdict == "auto" else 1)


CLASSES = lines("classes")
if lines("oq").count(entry) != 1 or " --- " in entry:
    out("escalate", "not-open")
m = re.match(r"^(Q\d+): (.*)$", entry)
body = m.group(2) if m else entry
advisor = body.startswith("advisor: ")
if not advisor:
    if not anyrec:
        out("escalate", "not-a-critique-concern")
    if re.match(r"^(?:do|dispatch refused): ", body):
        out("escalate", "not-a-question")
    if body.startswith("QA disagreement on "):
        out("escalate", "qa-disagreement")
concern = body[len("advisor: "):] if advisor else body
h = HEAD.match(concern) if advisor else None
head = h.group(1) if h else ""
if head and not anyrec:
    out("escalate", head)
t = TAG.match(concern)
tag = t.group(2) if t and t.group(2) in CLASSES else ""
if not anyrec:
    if not tag:
        out("escalate", "untagged")
    if tag != "none":
        out("escalate", tag)
text = t.group(1) if t else concern

receipts = []
for note in (lines("tn") + lines("pn")) if advisor else []:
    note = re.sub(r" · saw: .*$", "", STAMP.sub("", note, count=1))
    r = TAG.match(note)
    if (r.group(1) if r else note) == text:
        receipts.append(r.group(2) if r and r.group(2) in CLASSES else "")
confirmed = bool(tag) and bool(receipts) and "" not in receipts
if not anyrec and not confirmed:
    out("escalate", "untagged")
if tag == "none" and any(r not in ("", "none") for r in receipts):
    out("escalate", "lowered")
cls = tag if confirmed else "unclassed"

raw = open(os.path.join(tmp, "block"), encoding="utf-8").read().strip()
rec = (json.loads(raw).get("recommendation") or "").strip() if raw else ""
if not rec or re.match(r"(?i)none\b", rec) or (anyrec and ASK.match(rec)):
    out("escalate", "no-recommendation")
if " --- " in text or " --- " in rec:
    out("escalate", "unrecordable")
guards = [cls] + sorted(set(r for r in receipts if r and r != cls)) + ([head] if head else [])
kept = subprocess.run(["bash", keep, "--instance", inst] + guards, stdin=subprocess.DEVNULL,
                      stdout=subprocess.PIPE, universal_newlines=True)
if kept.returncode == 1:
    out("escalate", kept.stdout.split()[-1])
if kept.returncode != 0:
    out("escalate", "keep-guards-unknown")

key = ": %s → %s — alternatives: " % (text, rec)
taken = re.compile(r"^D\d+: yolo default \([^)]*\)(?: \[class: [a-z-]+\])?" + re.escape(key))
top, have = 0, ""
for d in lines("pd") + lines("pa"):
    d = STAMP.sub("", d, count=1)
    n = re.match(r"^D(\d+): ", d)
    if not n:
        continue
    top = max(top, int(n.group(1)))
    if taken.match(d):
        _, sep, answer = d.rpartition(" --- ")
        if sep and answer.strip() and answer.strip().lower() not in ("ok", "ack"):
            out("escalate", "overturn")
        have = "D" + n.group(1)
if held != "yes":
    out("escalate", "no-tick-lock")

label = have or "D%d" % (top + 1)
with open(os.path.join(tmp, "plan"), "w", encoding="utf-8") as fh:
    fh.write("%s\n%s\n%s: yolo default (%s) [class: %s]%sask the owner; why: the project's mode takes a %s "
             "that carries a recommendation; reversible: yes, answer this entry to overturn it\n"
             % (label, "have" if have else "new", label, tid, cls, key,
                "critique concern" if advisor else "question"))
out("auto", rec)
PY
rc=$?
if [ "$rc" -ne 0 ] || [ "$apply" -eq 0 ]; then
  cat "$TMP/verdict"; [ -s "$TMP/verdict" ] || escalate unreadable
  exit "$rc"
fi

label="$(sed -n 1p "$TMP/plan")"
if [ "$(sed -n 2p "$TMP/plan")" = new ]; then
  bash "$FOLD" --keys decisions acknowledged_decisions --add "$proj" "$(sed -n 3p "$TMP/plan")" >/dev/null 2>"$TMP/err" \
    || { echo "escalate record-failed: $(head -n1 "$TMP/err")"; exit 3; }
fi
bash "$FOLD" --clear "$entry" "yolo default: $label" "$task" >/dev/null 2>"$TMP/err" \
  || { echo "escalate record-failed: $(head -n1 "$TMP/err")"; exit 3; }
cat "$TMP/verdict"
printf 'yolo default: %s %s\n' "$tid" "$label"
