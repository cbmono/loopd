#!/usr/bin/env bash
# prompt-stall.sh — stop a session waiting past maxPromptMinutes (absent ⇒ 15; 0 off) on a permission prompt.
#   prompt-stall.sh <task-doc>  -> what `--role`, `--qa` (each PR head's newest QA session) and `--owed` acted on
#   --role <task-doc> [--dry-run]           `redispatch <uuid> <tool> <id>` (stall count 1) | `parked Q<n> …`
#   --qa <session> <task-doc> [--dry-run]   `stopped-qa <uuid> <tool> <id>`: stop and note only
#   --owed <task-doc>                       `owed <uuid> <id>` once its `do` entry is answered; count reset
# `redispatch`/`owed` add `message:` (the resume's) and `tag:` (its note's suffix). The call and its rule go
# only to the ignored .loopd/.prompts/<id>.txt. Exit 0 acted · 1 nothing (`skip|not-prompt|not-owed <why>`,
# `would-stop`) · 2 unknown or a write failed · 3 a stop did not land, nothing written. Reasoning:
# step-4-advance.md. Tests: tests/prompt-stall.test.sh.
set -uo pipefail
unset CDPATH
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
usage() { sed -n '2,10p' "$0" >&2; exit 2; }

mode=all; task=""; qsid=""; dry=0; projects=()
while [ $# -gt 0 ]; do
  case "$1" in
    --qa) [ $# -ge 2 ] || usage; mode=qa; qsid="$2"; shift 2 ;;
    --owed) mode=owed; shift ;;
    --role) mode=role; shift ;;
    --dry-run) dry=1; shift ;;
    --projects-dir) [ $# -ge 2 ] || usage; projects=(--projects-dir "$2"); shift 2 ;;
    -*) usage ;;
    *) [ -z "$task" ] || usage; task="$1"; shift ;;
  esac
done
[ -n "$task" ] && [ -f "$task" ] && [ -r "$task" ] || usage
command -v python3 >/dev/null 2>&1 || { echo "prompt-stall: python3 is required" >&2; exit 2; }
. "$HERE/bundle-paths.sh" || exit 2
root="$(cd "$(dirname "$task")/../../.." 2>/dev/null && pwd)"
[ -n "$root" ] && [ -f "$root/instance.config.json" ] || { echo "prompt-stall: $task is not in a bundle" >&2; exit 2; }
store="$root/$AB_PROMPTS"

if [ "$mode" = all ]; then
  rcs=""
  each() { local o r; o="$(bash "$0" "$@" ${projects[@]+"${projects[@]}"})"; r=$?; rcs="$rcs $r"
    [ "$r" = 1 ] || [ -z "$o" ] || printf '%s\n' "$o"; }
  each --role "$task"
  while read -r u; do
    h="$(U="$u" awk '$1 == ENVIRON["U"] && $2 == "OPEN" { print $3; exit }' "$root/$AB_TICK_START/heads" 2>/dev/null)"
    [[ "$h" =~ ^[0-9a-f]{40}$ ]] || continue
    IFS=/ read -r _ o r _ n <<<"${u#https://}"
    q="$(bash "$HERE/qa-dispatch.sh" latest --repo "$o/$r" --pr "$n" --head "$h" --instance "$root" 2>/dev/null)" && each --qa "$q" "$task"
  done <<<"$(awk '/^---[[:space:]]*$/ { fm++; if (fm == 2) exit; next } fm == 1 && /^[A-Za-z_][A-Za-z0-9_-]*:/ { inpr = ($0 ~ /^pr:/) }
      fm == 1 && inpr' "$task" | grep -oE 'https://[^] ,"'"'"']+/pull/[0-9]+' | sort -u)"
  each --owed "$task"
  case "$rcs " in *" 3 "*) exit 3 ;; *" 2 "*) exit 2 ;; *" 0 "*) exit 0 ;; *) exit 1 ;; esac
fi

fmval() { awk -v k="$1" 'NR == 1 && $0 != "---" { exit } /^---$/ { n++; if (n == 2) exit; next }
  n == 1 && index($0, k ":") == 1 { sub(/^[^:]*:[[:space:]]*/, ""); sub(/[[:space:]]+#.*$/, ""); gsub(/["\047 ]/, ""); print; exit }' "$task"; }
status="$(fmval status)"
sid="$(fmval session)"; [ "$mode" = qa ] && sid="$qsid"
[ -n "$sid" ] || { echo "skip no-session"; exit 1; }
prof="$(bash "$HERE/agent-sessions.sh" profile-of "$root" "$sid" 2>/dev/null)"
SESS=(bash "$HERE/agent-sessions.sh"); [ -z "$prof" ] || SESS+=(--profile "$prof")
lists() { bash "$HERE/fold-answers.sh" --list "$task" open_questions && bash "$HERE/fold-answers.sh" --list "$task" answered_questions; }

if [ "$mode" = owed ]; then
  case "$status" in done|cancelled) echo "not-owed task-$status"; exit 1 ;; esac
  qs="$(lists 2>/dev/null)" || exit 2
  owed="$(python3 - "$task" "$qs" <<'PY'
import re, sys
path, qs = sys.argv[1:3]
notes, last = open(path, encoding="utf-8").read().split("\n"), None
for i, l in enumerate(notes):
    m = re.search(r"prompt stall stop ([0-9a-f-]{36}) · .* · record ([0-9a-f]{8}-[0-9a-f]{8}) · parked (Q\d+)", l)
    if m:
        last = (i, m.group(1), m.group(2), m.group(3))
if not last:
    print("not-owed no-park"); sys.exit(1)
i, uuid, pid, q = last
if any(re.search(r"\b(woke|resumed) [0-9a-f-]{8,} for prompt stall " + re.escape(pid) + r"\b", l) for l in notes[i + 1:]):
    print("not-owed already-resumed"); sys.exit(1)
for e in qs.splitlines():
    body = re.sub(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z(?: by [^\n]*?)? · ", "", e, count=1)
    if body.startswith(q + ": do: prompt stall " + pid + " "):
        _, sep, ans = body.rpartition(" --- ")
        if sep and ans.strip():
            print("owed %s %s" % (uuid, pid))
            print("message: The human answered prompt stall %s: %s. Carry on with this task." % (pid, ans.strip()))
            print("tag: for prompt stall " + pid)
            sys.exit(0)
print("not-owed unanswered"); sys.exit(1)
PY
)"; rc=$?
  [ $rc -eq 0 ] || { [ -z "$owed" ] || echo "$owed"; exit $rc; }
  st="$("${SESS[@]}" state "$sid" 2>/dev/null)" || exit 2
  case "$st" in stopped|done|gone) ;; *) echo "not-owed session-$st"; exit 1 ;; esac
  bash "$HERE/stall-counter.sh" reset "$task" >/dev/null 2>&1 </dev/null || exit 2
  echo "$owed"; exit 0
fi

bash "$HERE/owner-gate.sh" --instance "$root" --offline --write "$task" >/dev/null 2>&1 || { echo "skip other-owner"; exit 1; }
case "$status" in blocked|done|cancelled) echo "skip task-$status"; exit 1 ;; esac
open="$(bash "$HERE/fold-answers.sh" --list "$task" open_questions 2>/dev/null)" || exit 2
printf '%s\n' "$open" | grep -v ' --- ' | grep -qE ': do: (.*hand-off |prompt stall )' && { echo "skip hand-off-open"; exit 1; }
limit="$(bash "$HERE/resolve-config.sh" --instance "$root" maxPromptMinutes 2>/dev/null)"
[ -n "$limit" ] && [ "$limit" != null ] || limit=15
[[ "$limit" =~ ^[0-9]+$ ]] || limit=0

tmp="$(mktemp -d "${TMPDIR:-/tmp}/prompt-stall.XXXXXX")" || exit 2
trap 'rm -rf "$tmp"' EXIT
out="$("${SESS[@]}" prompt-stall "$sid" --limit "$limit" ${projects[@]+"${projects[@]}"} --input-to "$tmp/call.json" 2>/dev/null)"; rc=$?
[ $rc -eq 1 ] && { echo "$out"; exit 1; }
[ $rc -eq 0 ] || { echo "skip unknown"; exit 2; }
read -r _ uuid minutes tool <<<"$out"
short="${uuid%%-*}"
[ "$dry" = 0 ] || { echo "would-stop $uuid $minutes $tool"; exit 1; }

"${SESS[@]}" stop "$short" >/dev/null 2>&1 </dev/null
after="$("${SESS[@]}" state "$uuid" 2>/dev/null)" || after=unknown
case "$after" in stopped|done|gone) ;; *) echo "stop-failed $short"; exit 3 ;; esac

id="$(python3 - "$tmp/call.json" "$store" "$uuid" "$minutes" <<'PY'
import hashlib, json, os, re, sys
src, store, uuid, minutes = sys.argv[1:5]
d = json.load(open(src, encoding="utf-8"))
tool, inp, cwd = d.get("tool") or "unknown", d.get("input"), d.get("cwd") or "<session cwd>"
cmd = inp.get("command") if tool == "Bash" and isinstance(inp, dict) and isinstance(inp.get("command"), str) else None
call = cmd if cmd is not None else json.dumps(inp, sort_keys=True)
first, arg = r"[A-Za-z0-9_./@%+,:-]+", r"[A-Za-z0-9_./@%+,:=-]+"
if cmd is not None and re.fullmatch(first + "( " + arg + ")*", cmd):
    rule = "Bash(%s) — exact match; add it to permissions.allow in %s" % (cmd, os.path.join(cwd, ".claude", "settings.local.json"))
else:
    rule = "no rule matches: rewrite as one command per call"
pid = "%s-%s" % (uuid.split("-")[0], hashlib.sha256((uuid + "\n" + call).encode()).hexdigest()[:8])
os.makedirs(store, exist_ok=True)
if not os.path.exists(os.path.join(store, ".gitignore")):
    open(os.path.join(store, ".gitignore"), "w").write("*\n")
with open(os.path.join(store, pid + ".txt"), "w", encoding="utf-8") as f:
    f.write("session: %s\ntool: %s\nwaited: %sm on a permission prompt\ncall: %s\nrule: %s\n" % (uuid, tool, minutes, call, rule))
print(pid)
PY
)" || { echo "prompt-stall: could not write the record in $store" >&2; exit 2; }
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
note="* $now prompt stall stop $uuid · $tool waited ${minutes}m on a permission prompt · record $id"

write_doc() { # <note> [<Q<n>> <entry>] -> the note, and the entry with its block, in one write read back
  local w="$(dirname "$task")/.prompt-stall.$$.md"
  cp -p "$task" "$w" || return 2
  if [ $# -ge 3 ]; then bash "$HERE/fold-answers.sh" --add "$w" "$3" >/dev/null || { rm -f "$w"; return 2; }; fi
  python3 - "$w" "$1" "${2:-}" "$id" "$AB_PROMPTS" <<'PY' || { rm -f "$w"; return 2; }
import re, sys
path, note, q, pid, store = sys.argv[1:6]
src = open(path, encoding="utf-8").read()
end = src.find("\n---", 3) + 4
head, lines = src[:end], src[end:].rstrip("\n").split("\n")
def append_to(heading, add):
    at = next((i for i, l in enumerate(lines) if re.match(re.escape(heading) + r"\s*$", l)), None)
    if at is None:
        lines.extend(["", heading, ""] + add)
        return
    e = next((j for j in range(at + 1, len(lines)) if re.match(r"#{1,2}\s", lines[j])), len(lines))
    while e > at + 1 and not lines[e - 1].strip():
        e -= 1
    lines[e:e] = add
if q:
    append_to("## Question details", ["", "### " + q, "Recommendation: done", "Options:", "1. done", "Context:",
        "- Depth 1: The role session waited past maxPromptMinutes on a permission prompt in two rounds, and the tick stopped it both times.",
        "- Depth 2: The call and the allow rule that would match it are in `%s/%s.txt` on the clone that stopped it." % (store, pid),
        "- Depth 3: Add the rule, or answer with how the agent should rewrite the call; your answer resumes the session once."])
append_to("# Notes", [note])
open(path, "w", encoding="utf-8").write(head + "\n".join(lines) + "\n")
PY
  [ "$(grep -cxF -- "$1" "$w")" = 1 ] || { rm -f "$w"; return 2; }
  if [ $# -ge 3 ]; then
    [ "$(bash "$HERE/fold-answers.sh" --list "$w" open_questions 2>/dev/null | grep -cF "$2: do: prompt stall $id ")" = 1 ] || { rm -f "$w"; return 2; }
  fi
  mv -f "$w" "$task"
}

if [ "$mode" = qa ]; then
  write_doc "$note · qa-reviewer" || { echo "prompt-stall: could not note the stop in $task" >&2; exit 2; }
  echo "stopped-qa $uuid $tool $id"; exit 0
fi

count="$(bash "$HERE/stall-counter.sh" record "$task" --blocker "permission prompt" 2>/dev/null </dev/null)"; rc=$?
count="$(printf '%s\n' "$count" | sed -n 's/^[A-Z]*  stall \([0-9][0-9]*\)\/.*/\1/p' | head -n 1)"
[ $rc -le 1 ] && [[ "$count" =~ ^[0-9]+$ ]] || { echo "prompt-stall: stall-counter.sh could not count $task" >&2; exit 2; }
if [ "$count" = 1 ]; then
  write_doc "$note · count 1 · redispatch" || exit 2
  echo "redispatch $uuid $tool $id"
  echo "message: The tick stopped this session: a $tool call waited past maxPromptMinutes on a permission prompt (prompt stall $id). Read files with the Read tool and call each script as one command per call by its absolute path, then carry on with this task."
  echo "tag: for prompt stall $id"; exit 0
fi
qn="$( { lists; sed -n 's/^### \(Q[0-9][0-9]*\)[[:space:]]*$/\1:/p' "$task"; } 2>/dev/null \
      | grep -oE '(^|[^A-Za-z0-9])Q[0-9]+:' | grep -oE '[0-9]+' | sort -n | tail -n 1)"
q="Q$(( ${qn:-0} + 1 ))"
write_doc "$note · parked $q" "$q" "$q: do: prompt stall $id — a $tool call waited on a permission prompt in two rounds; the call and the allow rule that would match it are in $AB_PROMPTS/$id.txt; add the rule or answer how to rewrite the call" || exit 2
echo "parked $q $uuid $tool $id"
