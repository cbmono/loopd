#!/usr/bin/env bash
#
# answer.sh — answer one open question of one task: option n, free text, or `more`.
#
#   Usage: answer.sh [--instance DIR] [--first | --grant] <task-doc> [Q<n>] <n | more | later | --text <answer> | --text-file <path> | <answer>...>
#          answer.sh [--instance DIR] <project.md> D<n> <ok | --text <overturn> | --text-file <path>>
#
# `D<n>` acknowledges or overturns one unanswered decision, left in `decisions:` for the tick's
# fold; refused while any tick lock exists (lib/tick-running.sh) — a closed tick awaiting the reaper
# names the tick-reap.sh command that frees it — and an ok-like overturn or a dirty project.md is exit 3.
# `--grant` records the owner's conditional grant as one stamped `# Notes` line through
# unblock.sh: no status, no list, no promotion.
# No Q<n> ⇒ the first unanswered entry. A bare integer is an option of its `### Q<n>` block.
# `--text-file` reads the answer from a file, so no caller has to put free text in an argument.
# `later` appends `<task path>#Q<n>` to AB_ANSWER_LATER; neither it nor `more` edits a tracked file.
# A recorded answer, decision, grant or unblock touches the `.tick-wanted` marker (tick-wanted.sh); it spawns nothing.
# A `blocked` task with no Q<n> goes to unblock.sh: no words show the blocker, words are the
# decision (`more`, `later` or a bare integer only with --text); refused while it still has an
# open question. `--first` answers its first open question instead, numbered or not.
# Exit: 0 done · 1 refused, one sentence · 2 usage · 3 the move refused, nothing written
#       4 recorded, but the commit, rebase or push failed — nothing forced · 5 `more` is past the stored depths
#       6 `more` or `later` could not save its record, nothing printed
# Reasoning: simple-board/task-002; the blocked route, article-batch-8-hygiene/task-013.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
. "$HERE/lib/tick-running.sh" || exit 2
. "$HERE/lib/rerender-awaiting.sh" || exit 2
usage() { sed -n '5,6p' "$0" >&2; exit 2; }
refuse() { echo "$*"; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "answer: python3 is required" >&2; exit 2; }

inst="."; inst_set=0; doc=""; label=""; forced=0; first=0; grant=0; words=(); text_file=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; inst_set=1; shift 2 ;;
    --first)    first=1; shift ;;
    --grant)    grant=1; shift ;;
    --text)     forced=1; shift; words+=("$@"); break ;;
    --text-file) [ $# -eq 2 ] || usage; forced=1; text_file="$2"; words=(file); shift 2 ;;
    -h|--help)  usage ;;
    *) if [ -z "$doc" ]; then doc="$1"
       elif [ -z "$label" ] && [ ${#words[@]} -eq 0 ] && [[ "$1" =~ ^[QD][0-9]+$ ]]; then label="$1"
       else words+=("$1"); fi
       shift ;;
  esac
done
[ -n "$doc" ] || usage
[ -r "$doc" ] || refuse "No task document at $doc."
reply="${words[*]-}"
if [ -n "$text_file" ]; then
  [ -r "$text_file" ] || refuse "No answer file at $text_file."
  reply="$(tr '\n\r\t' '   ' < "$text_file")"
fi
task="$(basename "$doc" .md)"

# wanted — touch the tick marker in this answer's bundle: --instance, else the nearest directory
# above the document holding instance.config.json, never the git toplevel.
wanted() {
  local b="$inst"
  if [ "$inst_set" -eq 0 ]; then
    b="$(cd "$(dirname "$doc")" && pwd -P)"
    while [ "$b" != / ] && [ ! -f "$b/instance.config.json" ]; do b="$(dirname "$b")"; done
  fi
  bash "$HERE/tick-wanted.sh" touch --instance "$b" --by answer >/dev/null 2>&1
}
# unblocked <unblock.sh args> — a recorded grant or decision (exit 0, or 4: committed) wants a tick.
unblocked() { local rc; bash "$HERE/unblock.sh" --instance "$inst" "$doc" "$@"; rc=$?; case $rc in 0|4) wanted ;; esac; exit "$rc"; }

# publish <subject> — commit the document as the human, push it, re-render the queue and the snapshot.
publish() {
  local dir root rc
  dir="$(cd "$(dirname "$doc")" && pwd -P)"
  wanted
  root="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git work tree: nothing committed"; exit 0; }
  ( cd "$root" && bash "$HERE/commit-as.sh" human "$1" --stage -- "$dir/$(basename "$doc")" >/dev/null ) ||
    { echo "answer: recorded, but the commit failed — commit it by hand" >&2; exit 4; }
  bash "$HERE/push-commit.sh" "$root"; rc=$?
  rerender_awaiting "$dir/$(basename "$doc")"
  case $rc in
    0) echo "committed and pushed" ;;
    3) echo "committed; no upstream, so not pushed" ;;
    *) exit 4 ;;
  esac
  exit 0
}

if [[ "$label" =~ ^D[0-9]+$ ]]; then
  [ "$(basename "$doc")" = project.md ] || refuse "$label is a decision; answer it on its project.md, not on $task."
  [ "$first" -eq 0 ] && [ "$grant" -eq 0 ] || usage
  slug="$(basename "$(dirname "$doc")")"
  [ "$inst_set" -eq 1 ] || inst="$(cd "$(dirname "$(dirname "$(dirname "$doc")")")" && pwd -P)" || refuse "No bundle above $doc."
  tick_running "$inst"; case $? in
    0) ;;
    5) echo "The last tick closed, but its lock is not reaped yet, so $label on $slug was not recorded; reap it, then retry."
       grep 'tick-reap.sh' <<<"$TICK_RUNNING_MSG" | sed 's/^[[:space:]]*//' >&2; exit 1 ;;
    *) refuse "A tick is running, so $label on $slug was not recorded; retry after it." ;;
  esac
  if [ "$forced" -eq 0 ]; then
    [ "$reply" = ok ] || refuse "$label takes ok, or an overturn with --text <answer>."
  elif [[ "$(tr '[:upper:]' '[:lower:]' <<<"$reply" | sed 's/^[[:space:]]*//')" =~ ^(ok|okay|ack)([^[:alnum:]]|$) ]] || [ -z "${reply// /}" ]; then
    echo "answer: an overturn needs its own text; to acknowledge $label, answer ok" >&2; exit 3
  fi
  dir="$(cd "$(dirname "$doc")" && pwd -P)"
  if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 &&
     [ -n "$(git -C "$dir" status --porcelain -- "$(basename "$doc")")" ]; then
    echo "answer: $doc has uncommitted changes; commit or discard them first" >&2; exit 3
  fi
  dl="$(bash "$HERE/fold-answers.sh" --list "$doc" decisions)" || exit 3
  al="$(bash "$HERE/fold-answers.sh" --list "$doc" acknowledged_decisions)" || exit 3
  entry="$(grep -m1 -- "^$label: " <<<"$dl")"
  [ -n "$entry" ] || {
    sed -E 's/^[0-9TZ:-]+( by [^·]*)? · //' <<<"$al" | grep -q -- "^$label: " && refuse "$label on $slug is already answered."
    refuse "$label is not a decision on $slug."
  }
  case "$entry" in *" --- "*) rest="${entry##* --- }"; [ -z "${rest// /}" ] || refuse "$label on $slug is already answered." ;; esac
  bash "$HERE/fold-answers.sh" --instance "$inst" --keys decisions acknowledged_decisions --answer-only "$entry" "$reply" "$doc" >/dev/null || exit 3
  verb=overturn; [ "$forced" -eq 1 ] || verb=acknowledge
  echo "${verb%e}ed $label on $slug: $reply"
  publish "docs: $verb $label on $slug"
fi

if [ "$grant" -eq 1 ]; then
  [ "$first" -eq 0 ] || usage
  reply="${label:+$label${reply:+ }}$reply"
  [ -n "${reply// /}" ] || usage
  unblocked --grant "$reply"
fi

open_list="$(bash "$HERE/fold-answers.sh" --list "$doc" open_questions)" || exit 3
status="$(awk 'NR==1{if($0!="---")exit;next} $0=="---"{exit} /^status:/{sub(/^status:[ \t]*/,"");gsub(/["\047 \t\r]/,"");print;exit}' "$doc")"
if [ "$status" = blocked ] && [ -z "$label" ] && [ "$first" -eq 0 ]; then
  pending=""
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    case "$e" in *" --- "*) rest="${e##* --- }"; [ -n "${rest// /}" ] && continue ;; esac
    name="an unnumbered entry"; [[ "$e" =~ ^(Q[0-9]+): ]] && name="${BASH_REMATCH[1]}"
    pending="${pending:+$pending, }$name"
  done <<<"$open_list"
  [ -z "$pending" ] || refuse "$task is blocked and still has open questions ($pending) — answer each with $doc Q<n> <answer>, or the first with --first $doc <answer>, then unblock it."
  [ -n "${reply// /}" ] || { [ "$forced" -eq 0 ] || usage; exec bash "$HERE/unblock.sh" --instance "$inst" "$doc"; }
  [ "$forced" -eq 1 ] || ! [[ "$reply" =~ ^(more|later|[0-9]+)$ ]] ||
    refuse "$task is blocked, so '$reply' would be its unblock decision; to record that, use --text $reply."
  unblocked --decision "$reply"
fi
[ -n "${reply// /}" ] || usage
entry=""
while IFS= read -r e; do
  [ -n "$e" ] || continue
  case "$e" in *" --- "*) rest="${e##* --- }"; [ -n "${rest// /}" ] && continue ;; esac
  if [ -z "$label" ] || [ "${e%%:*}" = "$label" ]; then entry="$e"; break; fi
done <<<"$open_list"
if [ -z "$entry" ]; then
  [ -n "$label" ] && refuse "$label is not an open question on $task."
  refuse "$task has no open question."
fi
qlabel=""; [[ "$entry" =~ ^(Q[0-9]+): ]] && qlabel="${BASH_REMATCH[1]}"
state="$inst/$AB_ANSWER_DEPTH"
depth_file="$state/$(printf '%s\n%s' "$(cd "$(dirname "$doc")" && pwd -P)/$task" "$entry" | cksum | awk '{print $1}')"
later="$inst/$AB_ANSWER_LATER"
doc_abs="$(cd "$(dirname "$doc")" && pwd -P)/$(basename "$doc")"
inst_abs="$(cd "$inst" 2>/dev/null && pwd -P)"
key=""; [ -n "$qlabel" ] && [ -n "$inst_abs" ] && [ "${doc_abs#"$inst_abs"/}" != "$doc_abs" ] && key="${doc_abs#"$inst_abs"/}#$qlabel"
# unlater [<line>] — drop this question's key from the later file, then append <line>.
unlater() {
  [ -n "$key" ] && { [ -f "$later" ] || [ -n "${1:-}" ]; } || return 0
  mkdir -p "$(dirname "$later")" && { grep -vxF -- "$key" "$later" 2>/dev/null; [ -z "${1:-}" ] || printf '%s\n' "$1"; } > "$later.tmp.$$" &&
    mv -f "$later.tmp.$$" "$later"
}

# block <option|depth> <k> — prints how many are stored, then item k when it exists.
block() {
  python3 - "$doc" "$qlabel" "$1" "$2" <<'PY'
import re, sys
doc, label, kind, k = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
lines = open(doc, encoding="utf-8").read().split("\n")
start = 0
if lines and lines[0] == "---":
    start = next((i + 1 for i in range(1, len(lines)) if lines[i] == "---"), len(lines))
blk = []
for i in range(start, len(lines)):
    if label and re.match(r"###\s+%s\s*$" % re.escape(label), lines[i]):
        for l in lines[i + 1:]:
            if re.match(r"#{1,3}\s", l):
                break
            blk.append(l)
        break
items, field, cur = {}, None, None
for l in blk:
    m = re.match(r"(\w+):\s*$", l)
    if m:
        field, cur = m.group(1), None
        continue
    if kind == "option" and field == "Options":
        m = re.match(r"\s*(\d+)\.\s+(.*\S)", l)
        if m:
            items[int(m.group(1))] = m.group(2)
    elif kind == "depth" and field == "Context":
        m = re.match(r"\s*-\s*Depth\s+(\d+):\s*(.*)$", l)
        if m:
            cur = int(m.group(1))
            items[cur] = [m.group(2).strip()]
        elif cur:
            items[cur].append(l.strip())
n = 0
while n + 1 in items:
    n += 1
print(n)
if 1 <= k <= n:
    v = items[k]
    print(v if isinstance(v, str) else "\n".join(v).strip())
PY
}

if [ "$forced" -eq 0 ] && [ "$reply" = "later" ]; then
  [ -n "$qlabel" ] || refuse "Only a numbered question (Q<n>) can wait; answer this one now."
  [ -n "$key" ] || refuse "$doc is not under the bundle at $inst, so later has nowhere to record it."
  unlater "$key" 2>/dev/null || { echo "answer: could not save later under $later" >&2; exit 6; }
  echo "$qlabel on $task moved to the end."
  exit 0
fi

if [ "$forced" -eq 0 ] && [ "$reply" = "more" ]; then
  seen="$(cat "$depth_file" 2>/dev/null || echo 0)"
  out="$(block depth $((seen + 1)))"
  stored="$(head -n1 <<<"$out")"
  if [ "$((seen + 1))" -gt "$stored" ]; then
    echo "${qlabel:-This question} has no stored depth past $stored — answer it from the task in this session."
    exit 5
  fi
  { mkdir -p "$state" && { grep -qx '\*' "$state/.gitignore" 2>/dev/null || echo '*' > "$state/.gitignore"; } &&
    echo "$((seen + 1))" > "$depth_file.tmp" && mv -f "$depth_file.tmp" "$depth_file"; } 2>/dev/null ||
    { echo "answer: could not save the depth under $state, so nothing is shown" >&2; exit 6; }
  echo "Depth $((seen + 1)) of $stored · ${qlabel}"
  tail -n +2 <<<"$out"
  exit 0
fi

answer="$reply"
if [ "$forced" -eq 0 ] && [[ "$reply" =~ ^[0-9]+$ ]]; then
  [ -n "$qlabel" ] || refuse "This question has no options; to record the number itself, use --text $reply."
  out="$(block option "$reply")"
  have="$(head -n1 <<<"$out")"
  [ "$reply" -ge 1 ] && [ "$reply" -le "$have" ] ||
    refuse "$qlabel has no option $reply (it has $have); to record the number itself, use --text $reply."
  answer="$(tail -n +2 <<<"$out")"
fi

bash "$HERE/fold-answers.sh" --instance "$inst" --answer "$entry" "$answer" "$doc" >/dev/null || exit 3
rm -f "$depth_file"
unlater 2>/dev/null
echo "answered ${qlabel:-the question} on $task: $answer"
publish "docs: answer ${qlabel:-a question} on $task"
