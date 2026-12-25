#!/usr/bin/env bash
#
# answer.sh — answer one open question of one task: option n, free text, or `more`.
#
#   Usage: answer.sh [--instance DIR] [--first | --grant | --note | --shown <hash>] <task-doc> [Q<n>] <n | more | later | --text <answer> | --text-file <path> | <answer>...>
#          answer.sh [--instance DIR] --show <task-doc> Q<n>
#          answer.sh [--instance DIR] --done <task-doc>
#          answer.sh [--instance DIR] --not-before <task-doc> <YYYY-MM-DD | none>
#          answer.sh [--instance DIR] [--claimant <id> | --queue] [--shown <hash>] <project.md> D<n> <ok | --text <overturn> | --text-file <path>>
#          answer.sh [--instance DIR] <project.md> D<a>-D<b> ok | --batch-file <path>
#
# `D<n>` acknowledges or overturns one unanswered decision, left in `decisions:` for the tick's
# fold; refused while any tick lock exists (lib/tick-running.sh) but the live one whose claim names `--claimant` (web-queue.sh
# consume) — a closed tick awaiting the reaper names the tick-reap.sh command that frees it — and an ok-like overturn is exit 3. A dirty document
# is exit 3 on every path that writes it.
# `--queue` (one D<n>): under a live tick lock the answer joins web-queue.sh's queue with the committed line's
# hash, no document changes, and the next tick applies it; text past the queue's limit is exit 1, never cut.
#
#   Mode                                      | no lock          | live tick                      | closed, not reaped (or stale, unreadable)
#   Q<n>, --first, a batch of Q<n>            | recorded at once | recorded at once               | recorded at once
#   --note, --grant                           | recorded at once | recorded at once               | recorded at once
#   D<n> ok, D<n> --text <overturn>           | recorded at once | queued with --queue, else refused | refused
#   D<a>-D<b> ok, a batch holding a D<n>      | recorded at once | refused                        | refused
#   --done, an unblock decision, a promotion  | recorded at once | recorded at once, never queued | recorded at once
#   --not-before                              | recorded at once | recorded at once               | recorded at once
#
# A range acknowledges each unanswered D<n> in it; `--batch-file` takes `<doc>\t<Q<n>|D<n>>\t<answer>[\t<hash>]` lines.
# A batch is checked whole, then written in one commit and one push. Reasoning: session-friction/task-001.
# `--show` prints Q<n>'s entry and block, then `shown: <hash>` (fold-answers.sh --hash); it writes nothing.
# `--shown <hash>` on a Q<n> answer, or a D<n> (its entry answered, removed or reworded), is exit 7 when it changed since it was shown: nothing written,
# the current block and `shown:` on stderr, one reason line on stdout. A batch line takes a trailing hash;
# once one row mismatches, every refused row stands alone, the rest are written, the exit is 7 and
# each row prints `<doc>\t<label>\tok|mismatch|refused`. Reasoning: reply-sh/task-003.
# `--grant` records the owner's conditional grant as one stamped `# Notes` line through
# unblock.sh: no status, no list, no promotion. `--note` records the main session's recovery context
# the same way, as a `note — ` line that is never a grant.
# `--done` is the owner's close of a never-dispatched research task (D242): exit 3, nothing written, unless
# research-deliverable.sh clears it; then unblock.sh --done writes `done`, `artifacts:` and `# Result`.
# `--not-before` writes or replaces a research task's `not_before:` (SCHEMA.md), and `none` removes it; a
# value lib/not-before.sh's NB_DATE refuses, or a task that is not research, is exit 1 with nothing written.
# No Q<n> ⇒ the first unanswered entry. A bare integer is an option of its `### Q<n>` block.
# `--text-file` reads the answer from a file, so no caller has to put free text in an argument.
# `--no-publish`, before the answer in every mode: write only — no commit, push, `.tick-wanted` touch or rebuild (reply.sh publishes).
# `later` appends `<task path>#Q<n>` to AB_ANSWER_LATER; neither it nor `more` edits a tracked file.
# A recorded answer, decision, grant or unblock touches the `.tick-wanted` marker (tick-wanted.sh); it spawns nothing.
# `build` or `done` on an in-review task's `Q<n>: do: slice <ids> of … has no PR` entry, each slice still in
# `pr_criteria:` with no PR, also writes `status: ready` and a `slices to build` Notes line, as the human; not under a tick lock.
# A `blocked` task with no Q<n> goes to unblock.sh: no words show the blocker, words are the
# decision (`more`, `later` or a bare integer only with --text); refused while it still has an
# open question. `--first` answers its first open question instead, numbered or not.
# Exit: 0 done · 1 refused, one sentence · 2 usage · 3 the move refused, nothing written
#       4 recorded, but the commit, rebase or push failed — nothing forced · 5 `more` is past the stored depths
#       6 `more` or `later` could not save its record, nothing printed · 7 the block changed since it was shown
# Reasoning: simple-board/task-002; the blocked route, article-batch-8-hygiene/task-013.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
. "$HERE/lib/tick-running.sh" || exit 2
. "$HERE/lib/rerender-awaiting.sh" || exit 2
. "$HERE/lib/not-before.sh" || exit 2
usage() { sed -n '5,10p' "$0" >&2; exit 2; }
refuse() { echo "$*"; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "answer: python3 is required" >&2; exit 2; }

inst="."; inst_set=0; claimant=""; doc=""; label=""; forced=0; first=0; grant=0; note=0; words=(); text_file=""; batch_file=""; nopub=0; show=0; shown=""; done_rc=0; close=0; nbset=0; queue=0; queued=0; qtmp=""
HEX64='^[0-9a-f]{64}$'
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; inst_set=1; shift 2 ;;
    --first)    first=1; shift ;;
    --grant)    grant=1; shift ;;
    --note)     note=1; shift ;;
    --no-publish) nopub=1; shift ;;
    --show)     show=1; shift ;;
    --done)     close=1; shift ;;
    --not-before) nbset=1; shift ;;
    --queue)    queue=1; shift ;;
    --shown)    [ $# -ge 2 ] && [[ "$2" =~ $HEX64 ]] || usage; shown="$2"; shift 2 ;;
    --claimant) [ $# -ge 2 ] && [[ "$2" =~ ^[A-Za-z0-9._-]+$ ]] || usage; claimant="$2"; shift 2 ;;
    --batch-file) [ $# -eq 2 ] || usage; batch_file="$2"; shift 2 ;;
    --text)     forced=1; shift; words+=("$@"); break ;;
    --text-file) [ $# -eq 2 ] || usage; forced=1; text_file="$2"; words=(file); shift 2 ;;
    -h|--help)  usage ;;
    *) if [ -z "$doc" ]; then doc="$1"
       elif [ -z "$label" ] && [ ${#words[@]} -eq 0 ] && [[ "$1" =~ ^([QD][0-9]+|D[0-9]+-D[0-9]+)$ ]]; then label="$1"
       else words+=("$1"); fi
       shift ;;
  esac
done
[ "$grant$note" != 11 ] || usage
[ "$queue" -eq 0 ] || { [[ "$label" =~ ^D[0-9]+$ ]] && [ -z "$claimant$batch_file" ]; } || usage
[ "$close" -eq 0 ] || { [ "$show" -eq 0 ] && [ -z "$shown$batch_file$label$text_file" ] && [ ${#words[@]} -eq 0 ] &&
  [ "$first$grant$note" = 000 ]; } || usage
[ -z "$shown" ] || { [[ "$label" =~ ^[QD][0-9]+$ ]] && [ -z "$batch_file" ] && [ "$first$grant$note$show" = 0000 ] &&
  { [ "$forced" -eq 1 ] || ! [[ "${words[*]-}" =~ ^(more|later)$ ]]; }; } || usage
[ "$nbset" -eq 0 ] || { [ "$close$show$queue$first$grant$note$forced" = 0000000 ] && [ -z "$shown$batch_file$label$claimant" ] &&
  [ ${#words[@]} -eq 1 ]; } || usage
if [ -n "$batch_file" ]; then
  [ -z "$doc" ] && [ ${#words[@]} -eq 0 ] && [ "$first$grant$note" = 000 ] || usage
  [ -r "$batch_file" ] || refuse "No batch file at $batch_file."
  doc="$batch_file"
fi
[ -n "$doc" ] || usage
[ -r "$doc" ] || refuse "No task document at $doc."
reply="${words[*]-}"
if [ -n "$text_file" ]; then
  [ -r "$text_file" ] || refuse "No answer file at $text_file."
  reply="$(tr '\n\r\t' '   ' < "$text_file")"
fi
task="$(basename "$doc" .md)"
# snap <doc> <Q<n>> — sets snap to fold-answers.sh --hash's one read: hash, entry, block.
snap() { snap="$(bash "$HERE/fold-answers.sh" --hash "$2" "$1")"; }
if [ "$show" -eq 1 ]; then
  [[ "$label" =~ ^Q[0-9]+$ ]] && [ ${#words[@]} -eq 0 ] && [ "$first$grant$note$nopub" = 0000 ] || usage
  snap "$doc" "$label" || refuse "$label is not an open question on $task."
  tail -n +2 <<<"$snap"; echo "shown: $(head -n1 <<<"$snap")"
  exit 0
fi

# wanted [<doc>] — touch the tick marker in this answer's bundle: --instance, else the nearest directory
# above the document holding instance.config.json, never the git toplevel.
wanted() {
  local b="$inst"
  [ "$nopub" -eq 0 ] || return 0
  if [ "$inst_set" -eq 0 ]; then
    b="$(cd "$(dirname "${1:-$doc}")" && pwd -P)"
    while [ "$b" != / ] && [ ! -f "$b/instance.config.json" ]; do b="$(dirname "$b")"; done
  fi
  bash "$HERE/tick-wanted.sh" touch --instance "$b" --by answer >/dev/null 2>&1
}
# unblocked <unblock.sh args> — a recorded grant or decision (exit 0, or 4: committed) wants a tick.
unblocked() { local rc np=(); [ "$nopub" -eq 0 ] || np=(--no-publish); bash "$HERE/unblock.sh" --instance "$inst" ${np[@]+"${np[@]}"} "$doc" "$@"; rc=$?; case $rc in 0|4) wanted ;; esac; exit "$rc"; }

if [ "$close" -eq 1 ]; then
  v="$(bash "$HERE/research-deliverable.sh" "$doc")"; rc=$?
  case $rc in
    0) ;;
    1) echo "$task was not closed: ${v#ineligible: }."; exit 3 ;;
    *) echo "$task was not closed: research-deliverable.sh could not read it (exit $rc)."; exit 3 ;;
  esac
  arts=(); while IFS= read -r l; do case "$l" in 'artifact '*) arts+=("${l#artifact }") ;; esac; done <<<"$v"
  unblocked --done ${arts[@]+"${arts[@]}"}
fi

# publish <subject> <doc>... — commit the documents as the human, push it, re-render the queue and the snapshot.
publish() {
  local subject="$1" dir root rc p paths=()
  shift
  [ "$nopub" -eq 0 ] || { echo "written, not committed (--no-publish)"; exit "$done_rc"; }
  for p in "$@"; do paths+=("$(cd "$(dirname "$p")" && pwd -P)/$(basename "$p")"); done
  dir="$(dirname "${paths[0]}")"
  wanted "${paths[0]}"
  root="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git work tree: nothing committed"; exit "$done_rc"; }
  ( cd "$root" && bash "$HERE/commit-as.sh" human "$subject" --stage -- "${paths[@]}" >/dev/null ) ||
    { echo "answer: recorded, but the commit failed — commit it by hand" >&2; exit 4; }
  bash "$HERE/push-commit.sh" "$root"; rc=$?
  rerender_awaiting "${paths[@]}"
  case $rc in
    0) echo "committed and pushed" ;;
    3) echo "committed; no upstream, so not pushed" ;;
    *) exit 4 ;;
  esac
  exit "$done_rc"
}

# slice_build <doc> <entry> <answer> — the owner's build/done on a slice entry moves in-review → ready (criteria-close.sh files it).
slice_build() {
  local q ids a b st sl id got login re='^(Q[0-9]+): do: slice ([0-9][0-9 ]*) of task-[0-9]+ has no PR'
  [[ "$2" =~ $re ]] || return 0
  q="${BASH_REMATCH[1]}"; ids="${BASH_REMATCH[2]% }"
  a="$(tr '[:upper:]' '[:lower:]' <<<"$3" | sed 's/^[[:space:]]*//')"
  [[ "$a" =~ ^(build|done)([^a-z]|$) ]] || return 0
  st="$(awk 'NR==1{if($0!="---")exit;next} $0=="---"{exit} /^status:/{sub(/^status:[ \t]*/,"");gsub(/["\047 \t\r]/,"");print;exit}' "$1")"
  [ "$st" = in-review ] || return 0
  b="$inst"
  if [ "$inst_set" -eq 0 ]; then
    b="$(cd "$(dirname "$1")" && pwd -P)"
    while [ "$b" != / ] && [ ! -f "$b/instance.config.json" ]; do b="$(dirname "$b")"; done
  fi
  tick_running "$b"; [ $? -eq 0 ] || { echo "a tick holds its lock, so $(basename "$1" .md) stays in-review; the next tick asks again with the command"; return 0; }
  sl="$(bash "$HERE/slice-map.sh" slices "$1" 2>/dev/null)" || return 0
  for id in $ids; do
    got="$(awk -F'\t' -v i="$id" '$1 == i { print "s" $2; exit }' <<<"$sl")"
    [ "$got" = s ] || return 0
  done
  login="$(bash "$HERE/decision-stamp.sh" --instance "$b" --self 2>/dev/null)"
  python3 - "$1" "- $(date -u +%Y-%m-%dT%H:%M:%SZ) by ${login:-<unknown>}: slices to build · $ids · $q — $a" <<'PY' || { echo "answer: could not write status: ready" >&2; exit 3; }
import re, sys
path, note = sys.argv[1:3]
lines = open(path, encoding="utf-8").read().rstrip("\n").split("\n")
close = next(i for i in range(1, len(lines)) if lines[i] == "---")
st = next(i for i in range(1, close) if lines[i].startswith("status:"))
lines[st] = "status: ready"
at = next((i for i in range(close, len(lines)) if re.match(r"# Notes\s*$", lines[i])), None)
if at is None:
    lines += ["", "# Notes", "", note]
else:
    e = next((i for i in range(at + 1, len(lines)) if re.match(r"#{1,2}\s", lines[i])), len(lines))
    while e > at + 1 and not lines[e - 1].strip():
        e -= 1
    lines[e:e] = [note]
open(path, "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY
  echo "$(basename "$1" .md) is ready: slice $ids builds next"
}

# tick_gate <what> — refuse a decision while any tick lock exists, but the live one --claimant names; --queue sets queued on a live one.
tick_gate() {
  tick_running "$inst"; case $? in
    0) ;;
    1) [ -n "$claimant" ] && [ "$(awk '/^[[:space:]]*#/ { next } index($0, "claimant:") == 1 { sub(/^claimant:[[:space:]]*/, ""); sub(/[[:space:]]+$/, ""); print; exit }' \
         "$inst/$AB_LOCK_CLAIM" 2>/dev/null)" = "$claimant" ] || { [ "$queue" -eq 1 ] && queued=1; } || refuse "A tick is running, so $1 was not recorded; retry after it." ;;
    5) echo "The last tick closed, but its lock is not reaped yet, so $1 was not recorded; reap it, then retry."
       grep 'tick-reap.sh' <<<"$TICK_RUNNING_MSG" | sed 's/^[[:space:]]*//' >&2; exit 1 ;;
    *) refuse "A tick is running, so $1 was not recorded; retry after it." ;;
  esac
}

# dirty <doc> — true when the document has uncommitted changes.
dirty() {
  git -C "$(dirname "$1")" rev-parse --is-inside-work-tree >/dev/null 2>&1 &&
    [ -n "$(git -C "$(dirname "$1")" status --porcelain -- "$(basename "$1")")" ]
}

# dentry <project.md> <D<n>> — sets entry to that unanswered decision; else sets why and
# returns 1 not a decision, 2 already answered, 3 a list it could not read.
dentry() {
  local s rest
  s="$(basename "$(dirname "$1")")"; why=""
  if [ "${dl_doc-}" != "$1" ]; then
    dl="$(bash "$HERE/fold-answers.sh" --list "$1" decisions)" || return 3
    al="$(bash "$HERE/fold-answers.sh" --list "$1" acknowledged_decisions)" || return 3
    dl_doc="$1"
  fi
  entry="$(grep -m1 -- "^$2: " <<<"$dl")"
  [ -n "$entry" ] || {
    sed -E 's/^[0-9TZ:-]+( by [^·]*)? · //' <<<"$al" | grep -q -- "^$2: " && { why="$2 on $s is already answered."; return 2; }
    why="$2 is not a decision on $s."; return 1
  }
  case "$entry" in *" --- "*) rest="${entry##* --- }"; [ -z "${rest// /}" ] || { why="$2 on $s is already answered."; return 2; } ;; esac
  return 0
}

# queue_decision — hands this D<n>'s answer to web-queue.sh for the next tick, checked at the committed HEAD.
queue_decision() {
  local rel="projects/$slug/project.md" rc h from out
  [ "$inst/$rel" -ef "$doc" ] || refuse "$doc is not a project of the bundle at $inst, so $label was not queued."
  [[ "$reply" != *" --- "* ]] || { echo "answer: an overturn is one line without ' --- '" >&2; exit 3; }
  qtmp="$(mktemp -d "${TMPDIR:-/tmp}/answer-queue.XXXXXX")" || exit 3
  trap 'rm -rf "$qtmp"' EXIT
  mkdir -p "$qtmp/$slug"
  git -C "$inst" show "HEAD:./$rel" > "$qtmp/$slug/project.md" 2>/dev/null || refuse "$rel is not committed, so $label was not queued."
  dentry "$qtmp/$slug/project.md" "$label"; rc=$?
  h="$(bash "$HERE/fold-answers.sh" --hash "$label" "$qtmp/$slug/project.md" 2>/dev/null | head -n1)"
  if [ -n "$shown" ] && [ "$rc" -ne 3 ] && [ "$h" != "$shown" ]; then
    echo "$label on $slug changed since it was shown, so nothing was queued."; exit 7
  fi
  [ "$rc" -eq 0 ] || { [ -z "$why" ] || echo "$why"; exit $(( rc == 3 ? 3 : 1 )); }
  from="$(bash "$HERE/decision-stamp.sh" --instance "$inst" --self 2>/dev/null)"
  out="$(printf '%s' "$reply" | python3 -c '
import json, secrets, sys
rel, q, shown, forced = sys.argv[1:5]
e = {"type": "ok", "id": "cli-" + secrets.token_hex(8), "task": rel, "q": q, "shown": shown}
if forced == "1":
    e.update(type="overturn", text=sys.stdin.buffer.read().decode("utf-8", "replace"))
sys.stdout.buffer.write(json.dumps(e, ensure_ascii=False).encode("utf-8"))' "$rel" "$label" "$h" "$forced" |
    bash "$HERE/web-queue.sh" append --ok --from "${from:-<unknown>}" --instance "$inst" 2>&1)" ||
    { out="$(tail -n1 <<<"$out")"; refuse "$label on $slug was not queued: ${out#refused: }."; }
  echo "queued: the next tick applies it"
  exit 0
}

# block <option|depth> <k> — prints how many are stored, then item k when it exists.
block() {
  python3 - "$doc" "$qlabel" "$1" "$2" <<'PY'
import os, re, sys
doc, label, kind, k = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
text = os.environ.get("ANSWER_SNAP")
lines = (text if text is not None else open(doc, encoding="utf-8").read()).split("\n")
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

state="$inst/$AB_ANSWER_DEPTH"
later="$inst/$AB_ANSWER_LATER"
# qstate <doc> <entry> <Q<n>> — sets depth_file and key, this clone's records of that question.
qstate() {
  local doc_abs inst_abs
  doc_abs="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"
  depth_file="$state/$(printf '%s\n%s' "$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1" .md)" "$2" | cksum | awk '{print $1}')"
  inst_abs="$(cd "$inst" 2>/dev/null && pwd -P)"
  key=""; [ -n "$3" ] && [ -n "$inst_abs" ] && [ "${doc_abs#"$inst_abs"/}" != "$doc_abs" ] && key="${doc_abs#"$inst_abs"/}#$3"
  return 0
}
# unlater [<line>] — drop this question's key from the later file, then append <line>.
unlater() {
  [ -n "$key" ] && { [ -f "$later" ] || [ -n "${1:-}" ]; } || return 0
  mkdir -p "$(dirname "$later")" && { grep -vxF -- "$key" "$later" 2>/dev/null; [ -z "${1:-}" ] || printf '%s\n' "$1"; } > "$later.tmp.$$" &&
    mv -f "$later.tmp.$$" "$later"
}

# Batch: a decision range or a batch file
if [ -n "$batch_file" ] || [[ "$label" =~ - ]]; then
  bd=(); bl=(); bt=(); bh=(); bst=(); bsrc=(); mism=0
  bfail() { local rc="$1"; shift; echo "answer: batch refused, nothing written: ${bsrc[$i]}" >&2; [ -z "$*" ] || echo "$*"; exit "$rc"; }
  if [ -n "$batch_file" ]; then
    n=0
    while IFS= read -r line || [ -n "$line" ]; do
      n=$((n + 1)); line="${line%$'\r'}"
      [ -n "${line//[[:space:]]/}" ] || continue
      f1="${line%%$'\t'*}"; rest="${line#*$'\t'}"; f2="${rest%%$'\t'*}"; f3="${rest#*$'\t'}"
      i=${#bd[@]}; bsrc+=("line $n: $line"); h=""
      [[ "$f3" == *$'\t'* && "${f3##*$'\t'}" =~ $HEX64 ]] && { h="${f3##*$'\t'}"; f3="${f3%$'\t'*}"; }
      [ "$f1" != "$line" ] && [ "$f2" != "$rest" ] && [[ "$f2" =~ ^[QD][0-9]+$ ]] && [ -n "${f3//[[:space:]]/}" ] ||
        bfail 1 "Each line is <doc> TAB <Q<n>|D<n>> TAB <answer>, then an optional TAB <hash>."
      [ -z "$h" ] || [[ "$f2" =~ ^Q ]] || bfail 2 "A hash belongs on a Q<n> line, not on $f2."
      bd+=("$f1"); bl+=("$f2"); bt+=("$(tr '\t' ' ' <<<"$f3")"); bh+=("$h")
    done < "$batch_file"
    [ ${#bd[@]} -gt 0 ] || refuse "$batch_file holds no answer."
  else
    [ "$forced" -eq 0 ] && [ "$reply" = ok ] && [ "$first$grant$note" = 000 ] ||
      refuse "$label takes ok; overturn each decision with its own call."
    [ "$(basename "$doc")" = project.md ] || refuse "$label is a decision range; answer it on its project.md, not on $task."
    a="${label%%-*}"; b="${label#*-}"; a="${a#D}"; b="${b#D}"
    [ "$((10#$a))" -le "$((10#$b))" ] || refuse "$label runs backwards."
    skipped=""; absent=""
    for ((k = 10#$a; k <= 10#$b; k++)); do
      dentry "$doc" "D$k"; rc=$?
      case $rc in
        0) i=${#bd[@]}; bd+=("$doc"); bl+=("D$k"); bt+=(ok); bh+=(""); bsrc+=("D$k ok") ;;
        1) absent="${absent:+$absent, }D$k" ;;
        2) skipped="${skipped:+$skipped, }D$k" ;;
        *) exit 3 ;;
      esac
    done
    slug="$(basename "$(dirname "$doc")")"
    [ ${#bd[@]} -gt 0 ] || refuse "$label holds no unanswered decision on $slug."
  fi

  root=""; docs=()
  for i in "${!bd[@]}"; do
    d="${bd[$i]}"
    [ -r "$d" ] || bfail 1 "No document at $d."
    r="$(git -C "$(dirname "$d")" rev-parse --show-toplevel 2>/dev/null)"
    [ "$i" -eq 0 ] && root="$r"
    [ "$r" = "$root" ] || bfail 1 "A batch commits once, so every document must be in one repository."
    for ((j = 0; j < i; j++)); do
      [ "${bd[$j]}" -ef "$d" ] || continue
      [ "${bl[$j]}" != "${bl[$i]}" ] || bfail 1 "${bl[$i]} on $d is answered twice."
      continue 2
    done
    docs+=("$d")
  done
  has_d=0; for l in "${bl[@]}"; do [[ "$l" =~ ^D ]] && has_d=1; done
  if [ "$has_d" -eq 1 ]; then
    for i in "${!bd[@]}"; do [[ "${bl[$i]}" =~ ^D ]] && break; done
    [ "$inst_set" -eq 1 ] || inst="$(cd "$(dirname "$(dirname "$(dirname "${bd[$i]}")")")" && pwd -P)" || bfail 1 "No bundle above ${bd[$i]}."
    what="this batch"; [ -n "$batch_file" ] || what="$label on $slug"
    tick_gate "$what"
  fi

  # no <rc> [<why>] — a row's refusal, recorded by its caller: 7 is a mismatch.
  no() { r_rc="$1"; r_why="${2-}"; return 1; }
  # row <i> — checks one batch row; sets r_entry and r_ans, or returns 1 through no.
  row() {
    local d="${bd[$1]}" l="${bl[$1]}" t="${bt[$1]}" rc
    unset ANSWER_SNAP
    if [ -n "${bh[$1]}" ]; then
      snap "$d" "$l" || { no 1 "$l is not an open question on $(basename "$d" .md)."; return; }
      if [ "$(head -n1 <<<"$snap")" != "${bh[$1]}" ]; then
        { tail -n +2 <<<"$snap"; echo "shown: $(head -n1 <<<"$snap")"; } >&2; no 7; return
      fi
      export ANSWER_SNAP="$(tail -n +3 <<<"$snap")"
    fi
    dirty "$d" && { no 3 "$d has uncommitted changes; commit or discard them first."; return; }
    if [[ "$l" =~ ^D ]]; then
      [ "$(basename "$d")" = project.md ] || { no 1 "$l is a decision; answer it on its project.md, not on $(basename "$d" .md)."; return; }
      if [ "$t" != ok ] && { [[ "$(tr '[:upper:]' '[:lower:]' <<<"$t" | sed 's/^[[:space:]]*//')" =~ ^(ok|okay|ack)([^[:alnum:]]|$) ]] || [[ "$t" == *" --- "* ]]; }; then
        no 3 "An overturn needs its own text, one line without ' --- '; to acknowledge $l, answer ok."; return
      fi
      dentry "$d" "$l"; rc=$?
      [ "$rc" -eq 0 ] || { no $(( rc == 3 ? 3 : 1 )) "$why"; return; }
    else
      ol="$(bash "$HERE/fold-answers.sh" --list "$d" open_questions)" || { no 3; return; }
      entry=""
      while IFS= read -r e; do
        case "$e" in *" --- "*) rest="${e##* --- }"; [ -n "${rest// /}" ] && continue ;; esac
        [ "${e%%:*}" = "$l" ] && { entry="$e"; break; }
      done <<<"$ol"
      [ -n "$entry" ] || { no 1 "$l is not an open question on $(basename "$d" .md)."; return; }
      [ -z "${bh[$1]}" ] || entry="$(sed -n 2p <<<"$snap")"
      [[ "$t" =~ ^(more|later)$ ]] && { no 1 "$t is not an answer; use it in its own call."; return; }
      if [[ "$t" =~ ^[0-9]+$ ]]; then
        out="$(doc="$d" qlabel="$l"; block option "$t")"; have="$(head -n1 <<<"$out")"
        if [ "$have" -gt 0 ]; then
          [ "$t" -ge 1 ] && [ "$t" -le "$have" ] ||
            { no 1 "$l has no option $t (it has $have); to record the number itself, answer it in its own call with --text $t."; return; }
          t="$(tail -n +2 <<<"$out")"
        fi
      fi
      [[ "$t" == *" --- "* ]] && { no 3 "An answer must be one line without ' --- '; answer $l in its own call."; return; }
    fi
    r_entry="$entry"; r_ans="$t"
  }
  bent=(); bans=(); brc=(); bwhy=()
  for i in "${!bd[@]}"; do
    r_rc=0; r_why=""; r_entry=""; r_ans=""; bst+=(ok)
    row "$i" || { bst[$i]=refused; [ "$r_rc" -ne 7 ] || { bst[$i]=mismatch; mism=$((mism + 1)); }; }
    bent+=("$r_entry"); bans+=("$r_ans"); brc+=("$r_rc"); bwhy+=("$r_why")
  done
  if [ "$mism" -eq 0 ]; then
    for i in "${!bd[@]}"; do [ "${bst[$i]}" = ok ] || bfail "${brc[$i]}" "${bwhy[$i]}"; done
  fi
  for i in "${!bd[@]}"; do
    [ "${bst[$i]}" = refused ] || continue
    echo "answer: refused, not written: ${bsrc[$i]}${bwhy[$i]:+ — ${bwhy[$i]}}" >&2
  done

  bak="$(mktemp -d "${TMPDIR:-/tmp}/answer-batch.XXXXXX")" || exit 3
  for k in "${!docs[@]}"; do cp -p "${docs[$k]}" "$bak/$k"; done
  wdocs=()
  for i in "${!bd[@]}"; do
    d="${bd[$i]}"; l="${bl[$i]}"
    [ "${bst[$i]}" = ok ] || continue
    for w in ${wdocs[@]+"${wdocs[@]}"}; do [ "$w" -ef "$d" ] && continue 2; done; wdocs+=("$d")
  done
  for i in "${!bd[@]}"; do
    d="${bd[$i]}"; l="${bl[$i]}"
    [ "${bst[$i]}" = ok ] || continue
    if [[ "$l" =~ ^D ]]; then
      bash "$HERE/fold-answers.sh" --instance "$inst" --keys decisions acknowledged_decisions --answer-only "${bent[$i]}" "${bans[$i]}" "$d" >/dev/null
    else
      bash "$HERE/fold-answers.sh" --instance "$inst" --answer "${bent[$i]}" "${bans[$i]}" "$d" >/dev/null
    fi || {
      for k in "${!docs[@]}"; do cp -p "$bak/$k" "${docs[$k]}"; done
      rm -rf "$bak"; bfail 3 "The write failed, so every document was restored."
    }
  done
  rm -rf "$bak"
  if [ "$mism" -gt 0 ]; then
    for i in "${!bd[@]}"; do
      [ "${bst[$i]}" = ok ] && [[ "${bl[$i]}" =~ ^Q ]] && { qstate "${bd[$i]}" "${bent[$i]}" "${bl[$i]}"; rm -f "$depth_file"; unlater 2>/dev/null; slice_build "${bd[$i]}" "${bent[$i]}" "${bans[$i]}" >&2; }
      printf '%s\t%s\t%s\n' "${bd[$i]}" "${bl[$i]}" "${bst[$i]}"
    done
    done_rc=7
    [ ${#wdocs[@]} -gt 0 ] || exit 7
    nok=0; for s in "${bst[@]}"; do [ "$s" = ok ] && nok=$((nok + 1)); done
    publish "docs: answer $nok entries in ${#wdocs[@]} documents" "${wdocs[@]}" >&2
  fi
  for i in "${!bd[@]}"; do
    d="${bd[$i]}"; l="${bl[$i]}"; s="$(basename "$(dirname "$d")")"
    case "$l|${bt[$i]}" in
      D*"|ok") echo "acknowledged $l on $s: ok" ;;
      D*) echo "overturned $l on $s: ${bans[$i]}" ;;
      *) qstate "$d" "${bent[$i]}" "$l"; rm -f "$depth_file"; unlater 2>/dev/null
         echo "answered $l on $(basename "$d" .md): ${bans[$i]}"; slice_build "$d" "${bent[$i]}" "${bans[$i]}" ;;
    esac
  done
  [ -z "${skipped-}" ] || echo "skipped $skipped on $slug: already answered"
  [ -z "${absent-}" ] || echo "skipped $absent on $slug: not decisions"
  [ -n "$batch_file" ] || publish "docs: acknowledge $label on $slug" "$doc"
  publish "docs: answer ${#bd[@]} entries in ${#docs[@]} documents" "${docs[@]}"
fi

if [[ "$label" =~ ^D[0-9]+$ ]]; then
  [ "$(basename "$doc")" = project.md ] || refuse "$label is a decision; answer it on its project.md, not on $task."
  [ "$first$grant$note" = 000 ] || usage
  slug="$(basename "$(dirname "$doc")")"
  [ "$inst_set" -eq 1 ] || inst="$(cd "$(dirname "$(dirname "$(dirname "$doc")")")" && pwd -P)" || refuse "No bundle above $doc."
  tick_gate "$label on $slug"
  if [ "$forced" -eq 0 ]; then
    [ "$reply" = ok ] || refuse "$label takes ok, or an overturn with --text <answer>."
  elif [[ "$(tr '[:upper:]' '[:lower:]' <<<"$reply" | sed 's/^[[:space:]]*//')" =~ ^(ok|okay|ack)([^[:alnum:]]|$) ]] || [ -z "${reply// /}" ]; then
    echo "answer: an overturn needs its own text; to acknowledge $label, answer ok" >&2; exit 3
  fi
  [ "$queued" -eq 0 ] || queue_decision
  if dirty "$doc"; then
    echo "answer: $doc has uncommitted changes; commit or discard them first" >&2; exit 3
  fi
  dentry "$doc" "$label"; rc=$?
  if [ -n "$shown" ] && case $rc in 1|2) true ;; 0) [ "$(bash "$HERE/fold-answers.sh" --hash "$label" "$doc" | head -n1)" != "$shown" ] ;; *) false ;; esac; then
    echo "$label on $slug changed since it was shown, so nothing was recorded."; exit 7
  fi
  [ "$rc" -eq 0 ] || { [ -z "$why" ] || echo "$why"; exit $(( rc == 3 ? 3 : 1 )); }
  bash "$HERE/fold-answers.sh" --instance "$inst" --keys decisions acknowledged_decisions --answer-only "$entry" "$reply" "$doc" >/dev/null || exit 3
  verb=overturn; [ "$forced" -eq 1 ] || verb=acknowledge
  echo "${verb%e}ed $label on $slug: $reply"
  publish "docs: $verb $label on $slug" "$doc"
fi

if [ "$nbset" -eq 1 ]; then
  [ "$reply" = none ] || [[ "$reply" =~ $NB_DATE ]] ||
    refuse "$reply is not a YYYY-MM-DD date or none, so not_before was not set on $task."
  fmk() { awk -v k="$2:" 'NR == 1 && $0 == "---" { fm = 1; next } fm && $0 == "---" { exit }
    fm && index($0, k) == 1 { sub(/^[a-z_]+:[[:space:]]*/, ""); sub(/[[:space:]]+#.*$/, ""); gsub(/["\047[:space:]]/, ""); print; exit }' "$1" 2>/dev/null; }
  kind="$(fmk "$doc" kind)"; [ -n "$kind" ] || kind="$(fmk "$(dirname "$(dirname "$doc")")/project.md" kind)"
  [ "$kind" = research ] || refuse "$task is not a research task, so not_before was not set."
  ! dirty "$doc" || { echo "$task has uncommitted changes, so not_before was not set."; exit 3; }
  python3 - "$doc" "$reply" <<'PY'; rc=$?
import sys
doc, nb = sys.argv[1:3]
lines = open(doc, encoding="utf-8").read().split("\n")
if lines[0] != "---" or "---" not in lines[1:]:
    sys.exit(1)
end = lines.index("---", 1)
keep = [l for l in lines[1:end] if not l.startswith("not_before:")]
if nb != "none":
    keep.append("not_before: " + nb)
out = "\n".join([lines[0]] + keep + lines[end:])
if out == "\n".join(lines):
    sys.exit(4)
open(doc, "w", encoding="utf-8").write(out)
PY
  case $rc in
    0) ;;
    4) echo "not_before on $task is already ${reply/none/unset}"; exit 0 ;;
    *) refuse "$task has no frontmatter, so not_before was not set." ;;
  esac
  [ "$reply" != none ] || publish "docs: clear not_before on $task" "$doc"
  publish "docs: set not_before $reply on $task" "$doc"
fi

if [ "$grant$note" != 00 ]; then
  [ "$first" -eq 0 ] || usage
  reply="${label:+$label${reply:+ }}$reply"
  [ -n "${reply// /}" ] || usage
  if [ "$note" -eq 1 ]; then unblocked --note "$reply"; else unblocked --grant "$reply"; fi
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
qstate "$doc" "$entry" "$qlabel"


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
if [ -n "$shown" ]; then
  snap "$doc" "$qlabel" || refuse "$qlabel is not an open question on $task."
  if [ "$(head -n1 <<<"$snap")" != "$shown" ]; then
    { tail -n +2 <<<"$snap"; echo "shown: $(head -n1 <<<"$snap")"; } >&2
    echo "$qlabel on $task changed since it was shown, so nothing was recorded; ask it again from the block above."; exit 7
  fi
  entry="$(sed -n 2p <<<"$snap")"; export ANSWER_SNAP="$(tail -n +3 <<<"$snap")"
fi
if [ "$forced" -eq 0 ] && [[ "$reply" =~ ^[0-9]+$ ]]; then
  [ -n "$qlabel" ] || refuse "This question has no options; to record the number itself, use --text $reply."
  out="$(block option "$reply")"
  have="$(head -n1 <<<"$out")"
  [ "$reply" -ge 1 ] && [ "$reply" -le "$have" ] ||
    refuse "$qlabel has no option $reply (it has $have); to record the number itself, use --text $reply."
  answer="$(tail -n +2 <<<"$out")"
fi

if dirty "$doc"; then
  echo "answer: $doc has uncommitted changes; commit or discard them first" >&2; exit 3
fi
bash "$HERE/fold-answers.sh" --instance "$inst" --answer "$entry" "$answer" "$doc" >/dev/null || exit 3
rm -f "$depth_file"
unlater 2>/dev/null
echo "answered ${qlabel:-the question} on $task: $answer"
slice_build "$doc" "$entry" "$answer"
publish "docs: answer ${qlabel:-a question} on $task" "$doc"
