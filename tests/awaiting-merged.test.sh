#!/usr/bin/env bash
# A merged PR's merge row leaves AWAITING.md between ticks (session-friction/task-008): the
# out-of-tick render reads every in-review task's PRs in one stubbed `gh api graphql` call, drops
# only a task whose every PR reads MERGED, keeps every row on any failure or at the cap, reads at
# most once per 5 minutes per clone, never with AWAITING_GH_READ=off, and re-checks the tick lock
# after the read; refresh-state.sh starts the read detached and serves a pane Refresh once (task-067).
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
. "$S/bundle-paths.sh"
command -v python3 >/dev/null 2>&1 || { echo "awaiting-merged.test: python3 required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/awaiting-merged.XXXXXX")" || exit 2
[ -n "$TMP" ] && [ -d "$TMP" ] || exit 2
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd -P "$TMP" && pwd -P)" || exit 2
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

STUB="$TMP/stub"; mkdir -p "$STUB/bin"
cat > "$STUB/bin/gh" <<'GH'
#!/usr/bin/env bash
d="$(cd "$(dirname "$0")/.." && pwd)"
echo call >> "$d/gh.log"
mode="$(cat "$d/mode" 2>/dev/null)"
case "$mode" in
  fail) exit 1 ;;
  noauth) echo "To get started with GitHub CLI, please run:  gh auth login" >&2; exit 4 ;;
  sleep) exec sleep 30 ;;
  lock) bash "$d/take-lock" ;;
esac
q=""; for a in "$@"; do case "$a" in query=*) q="${a#query=}" ;; esac; done
python3 - "$mode" "$q" "$(cat "$d/states" 2>/dev/null)" <<'PY'
import json, re, sys
mode, q, states = sys.argv[1], sys.argv[2], sys.argv[3].split()
n = len(re.findall(r"\bp\d+:", q))
data = {"p%d" % i: {"pullRequest": {"state": (states[i] if i < len(states) else "OPEN"), "headRefOid": "a" * 40,
        "mergeCommit": {"oid": "b" * 40} if i < len(states) and states[i] == "MERGED" else None}} for i in range(n)}
out = {"data": data}
if mode == "partial":
    out["errors"] = [{"message": "Could not resolve to a PullRequest"}]
    data["p%d" % (n - 1)] = {"pullRequest": None}
print(json.dumps(out))
PY
GH
chmod +x "$STUB/bin/gh"
export PATH="$STUB/bin:$PATH" XDG_CACHE_HOME="$TMP/cache" REFRESH_STATE_DEBOUNCE=0 CLAUDE_CONFIG_DIR="$TMP/config"
unset AWAITING_GH_READ CLAUDE_PLUGIN_ROOT
calls() { [ -f "$STUB/gh.log" ] && grep -c . "$STUB/gh.log" | tr -d ' ' || echo 0; }
stub() { printf '%s\n' "$1" > "$STUB/mode"; printf '%s\n' "${2:-}" > "$STUB/states"; rm -f "$STUB/gh.log"; }

C=projects/calendar/tasks
base() { # calendar task-003/004/005 in review, one PR each, each with a merge row
  local b="$TMP/base" n
  bash "$REPO/tests/fixtures/simple-board/mk.sh" "$b" >/dev/null 2>&1 || { echo "fixture failed" >&2; exit 2; }
  b="$(cd "$b" && pwd -P)"
  for n in 3 4 5; do
    printf -- '---\ntype: Task\ntitle: Sync %s\nkind: build\nstatus: in-review\npr: [ "https://github.com/o/r/pull/%s" ]\n---\n' "$n" "$n" > "$b/$C/task-00$n.md"
  done
  printf '/%s\n/%s\n/%s\n/%s/\n' "$AB_SNAPSHOT" "$AB_AWAITING" "${AB_AWAITING%.md}.json" "$AB_ROW_IDS" > "$b/.gitignore"
  ( cd "$b" && git init -q -b main && git config user.name "Example Human" && git config user.email t@example.com && git add -A && git commit -qm fx ) >/dev/null
  : > "$b/$AB_AWAITING"
  ( cd "$b" && AWAITING_GH_READ=off bash "$S/build-awaiting.sh" \
      --merge $C/task-003.md='[r#3](https://github.com/o/r/pull/3)' --merge $C/task-004.md='[r#4](https://github.com/o/r/pull/4)' \
      --merge $C/task-005.md='[r#5](https://github.com/o/r/pull/5)' && bash "$S/write-snapshot.sh" --quiet ) >/dev/null
}
base
fix() { cp -R "$TMP/base" "$TMP/$1" && echo "$TMP/$1"; }
merges() { sed -n '/^## 🔴/,$p' "$1/$AB_AWAITING" | grep -oE '\*\*merge\*\* #[0-9]+ — \[Sync [0-9]' | sed -E 's/.*#([0-9]+) — \[Sync /\1:/' | tr '\n' ' ' | sed 's/ $//'; }
inst() { bash -c '. "$1/lib/rerender-awaiting.sh"; rerender_awaiting_instance "$2"' _ "$S" "$1"; }

echo "== one batched read drops the merge row of a task whose every PR is MERGED =="
B="$(fix merged)"; ALL="$(merges "$B")"; read -r I3 I4 I5 <<<"$(printf '%s' "$ALL" | sed -E 's/:[0-9]//g')"
ok "before: three merge rows with stored ids"           "$ALL" "$I3:3 $I4:4 $I5:5"
stub ok "MERGED OPEN MERGED"
inst "$B"
ok "one gh call for three tasks"                         "$(calls)" 1
ok "task-003 and task-005 dropped, task-004 (OPEN) kept under its id" "$(merges "$B")" "$I4:4"
ok "row-ids.sh resolve: the dropped ids are stale, the kept one live" \
   "$(bash "$S/row-ids.sh" resolve --instance "$B" "$I3" "$I4" "$I5" 2>/dev/null | cut -f1,2 | tr '\t\n' ': ' | sed 's/ $//')" "stale $I3 $I4:merge stale $I5"
ok "…the snapshot follows"                               "$(python3 -c 'import json,sys; print(sum(i["verb"] == "merge" for i in json.load(open(sys.argv[1]))["awaiting_items"]))' "$B/$AB_SNAPSHOT")" 1
ok "the stamp is per clone and ignores itself"           "$(git -C "$B" status --porcelain -- "$AB_MERGED_READ" | grep -c .)" 0

echo "== the middle row of three drops, the other two keep their ids (Q11) =="
B="$(fix middle)"; stub ok "OPEN MERGED OPEN"; inst "$B"
ok "the first and last keep their ids"                  "$(merges "$B")" "$I3:3 $I5:5"
ok "…the middle id resolves stale"                       "$(bash "$S/row-ids.sh" resolve --instance "$B" "$I4"; echo "rc=$?")" "$(printf 'stale %s\nrc=1' "$I4")"

echo "== an entry pr-states.sh cannot read keeps only its own task's rows =="
B="$(fix unread)"
sed -i.bak 's#^pr: .*#pr: [ "https://github.com/o/r/pull/3", "http://github.com/o/r/pull/9" ]#' "$B/$C/task-003.md"
sed -i.bak 's#^pr: .*#pr: [ "https://github.com/o/r/pull/4", "https://github.com/o/r/pull/4/files", "git@github.com:o/r.git" ]#' "$B/$C/task-004.md"
sed -i.bak 's#^pr: .*#pr: [ "https://github.com/o/r/pull/5", "https://github.com/o/r/pull/6" ]#' "$B/$C/task-005.md"
stub ok "MERGED MERGED MERGED MERGED"
ok "one --drop-merged for task-005's two MERGED PRs, none for the unreadable" \
   "$(bash -c '. "$1/lib/rerender-awaiting.sh"; rr_read_merged "$2" "$1"; printf "%s " "${RR_DROP[@]}"' _ "$S" "$B")" "--drop-merged $C/task-005.md "
rm -f "$B/$AB_MERGED_READ/stamp"; stub ok "MERGED MERGED MERGED MERGED"; inst "$B"
ok "one call; task-003 (http) and task-004 (/files, git@) kept, task-005 dropped" "$(calls)|$(merges "$B")" "1|$I3:3 $I4:4"
ok "the snapshot is backdated to the read's stamp" \
   "$([ "$B/$AB_SNAPSHOT" -nt "$B/$AB_MERGED_READ/stamp" ] || [ "$B/$AB_MERGED_READ/stamp" -nt "$B/$AB_SNAPSHOT" ] && echo differs || echo same)" same

echo "== slice-bound entries \"<url> · slice <n>\" read as their URL (loopd-core/task-071) =="
B="$(fix sliced)"
sed -i.bak 's#^pr: .*#pr: [ "https://github.com/o/r/pull/5 · slice 1", "https://github.com/o/r/pull/6 · slice 2" ]#' "$B/$C/task-005.md"
stub ok "OPEN OPEN MERGED MERGED"
ok "both slice PRs MERGED: task-005 dropped" \
   "$(bash -c '. "$1/lib/rerender-awaiting.sh"; rr_read_merged "$2" "$1"; printf "%s " "${RR_DROP[@]}"' _ "$S" "$B")" "--drop-merged $C/task-005.md "
rm -f "$B/$AB_MERGED_READ/stamp"; stub ok "OPEN OPEN MERGED OPEN"
ok "…and one still OPEN: kept" \
   "$(bash -c '. "$1/lib/rerender-awaiting.sh"; rr_read_merged "$2" "$1"; echo "${#RR_DROP[@]}"' _ "$S" "$B")" 0

echo "== any failure keeps every row =="
for m in "ok:OPEN OPEN OPEN" "ok:CLOSED CLOSED CLOSED" "partial:MERGED MERGED MERGED" "fail:" "noauth:"; do
  B="$(fix "keep-${m%%:*}-${#m}")"; cp "$B/$AB_AWAITING" "$TMP/aw.before"; stub "${m%%:*}" "${m#*:}"; inst "$B"
  ok "${m%%:*} ${m#*:}: one call, AWAITING.md unchanged" "$(calls)|$(cmp -s "$B/$AB_AWAITING" "$TMP/aw.before" && echo same || echo changed)" "1|same"
done
B="$(fix cap)"; cp "$B/$AB_AWAITING" "$TMP/aw.before"; stub sleep
t0=$(date +%s); PR_STATES_CAP=2 inst "$B"; t1=$(date +%s)
ok "a read that sleeps past the cap is killed: back in under 8 s" "$([ $((t1 - t0)) -lt 8 ] && echo yes || echo "no ($((t1 - t0)) s)")" yes
ok "…every row kept"                                     "$(cmp -s "$B/$AB_AWAITING" "$TMP/aw.before" && echo same || echo changed)" same
ok "the cap is a background job and kill, never timeout(1)" "$(grep -cE '(^|[^_[:alnum:]])timeout ' "$S/pr-states.sh" "$S/lib/rerender-awaiting.sh" | awk -F: '{ n += $2 } END { print n }')" 0

echo "== rate limit and off switch =="
B="$(fix rate)"; stub ok "MERGED MERGED MERGED"
AWAITING_GH_READ=off inst "$B"
ok "AWAITING_GH_READ=off: no gh call"                    "$(calls)" 0
bash "$S/refresh-merged.sh" "$B"; bash "$S/refresh-merged.sh" "$B"
ok "two triggers of refresh-merged.sh inside 5 min: one gh call" "$(calls)" 1
B="$(fix off)"; stub ok "MERGED MERGED MERGED"
python3 - "$B/instance.config.json" <<'PY2'
import json, sys
c = json.load(open(sys.argv[1])); c["awaiting"] = False; json.dump(c, open(sys.argv[1], "w"))
PY2
bash "$S/refresh-merged.sh" "$B"
ok "awaiting: false: refresh-merged.sh makes no gh call"  "$(calls)" 0
B="$(fix answer)"; stub ok "MERGED MERGED MERGED"
mkdir -p "$B/$AB_MERGED_READ"; date +%s > "$B/$AB_MERGED_READ/stamp"
OUT="$(cd "$TMP" && bash "$S/answer.sh" "$B/projects/invoices/tasks/task-003.md" Q14 --text Monday 2>&1)"; RC=$?
ok "answer.sh inside the window: exit 0, no gh call, rows kept" "$RC|$(calls)|$(merges "$B")" "0|0|$ALL"
echo $(( $(date +%s) - 301 )) > "$B/$AB_MERGED_READ/stamp"
OUT="$(cd "$TMP" && bash "$S/answer.sh" "$B/projects/news/tasks/task-004.md" Q13 2 2>&1)"; RC=$?
ok "answer.sh past the window: one gh call, the merged rows drop" "$RC|$(calls)|$(merges "$B")" "0|1|"
B="$(fix none)"; for n in 3 4 5; do sed -i.bak 's/^status: in-review/status: ready/' "$B/$C/task-00$n.md"; done; stub ok "MERGED"
inst "$B"
ok "no in-review PR: no gh call, no stamp"               "$(calls)|$([ -e "$B/$AB_MERGED_READ/stamp" ] && echo stamp || echo none)" "0|none"

echo "== the background refresh: refresh-state.sh starts it detached =="
B="$(fix bg)"; stub ok "MERGED OPEN OPEN"
bash "$S/refresh-state.sh" "$B"
i=0; while [ "$(merges "$B")" != "$I4:4 $I5:5" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
ok "the first trigger reads once and drops the merged row" "$(calls)|$(merges "$B")" "1|$I4:4 $I5:5"
bash "$S/refresh-state.sh" "$B"; sleep 1
ok "a second trigger inside 5 min makes no second call"  "$(calls)" 1
B="$(fix busy)"; stub ok "MERGED OPEN OPEN"; mkdir -p "$B/$AB_MERGED_READ/lock"; cp "$B/$AB_AWAITING" "$TMP/aw.before"
RR_LOCK_WAIT=0 bash "$S/refresh-merged.sh" "$B"
ok "refresh-merged.sh with the render lock held: AWAITING.md unchanged" "$(cmp -s "$B/$AB_AWAITING" "$TMP/aw.before" && echo same || echo changed)" same
ok "…the read's drops unrendered, so its stamp is rewound"  "$(calls)|$([ -e "$B/$AB_MERGED_READ/stamp" ] && echo stamp || echo none)" "1|none"
rmdir "$B/$AB_MERGED_READ/lock"; RR_LOCK_WAIT=0 bash "$S/refresh-merged.sh" "$B"
ok "…so the next run reads again and drops the merged row" "$(calls)|$(merges "$B")" "2|$I4:4 $I5:5"

echo "== every carry render holds the per-root lock (D363) =="
B="$(fix carry-lock)"; cp "$B/$AB_AWAITING" "$TMP/aw.before"; mkdir -p "$B/$AB_MERGED_READ"; date +%s > "$B/$AB_MERGED_READ/stamp"
mkdir "$B/$AB_MERGED_READ/lock"
ERR="$(RR_LOCK_WAIT=0 bash -c '. "$1/lib/rerender-awaiting.sh"; rerender_awaiting "$2"' _ "$S" "$B/$C/task-004.md" 2>&1 >/dev/null)"
ok "rerender_awaiting under a held lock: AWAITING.md unchanged" "$(cmp -s "$B/$AB_AWAITING" "$TMP/aw.before" && echo same || echo changed)" same
ok "…and one stderr line names the lock"                 "$(printf '%s' "$ERR" | grep -c 'another render holds .*lock')" 1
( sleep 1; rmdir "$B/$AB_MERGED_READ/lock" ) &
RR_LOCK_WAIT=30 bash -c '. "$1/lib/rerender-awaiting.sh"; rerender_awaiting "$2"' _ "$S" "$B/$C/task-004.md" 2>/dev/null; wait
ok "a lock released within RR_LOCK_WAIT: it waits, then renders" "$(grep -c '^Updated: ' "$B/$AB_AWAITING")|$([ -d "$B/$AB_MERGED_READ/lock" ] && echo held || echo free)" "1|free"
B="$(fix carry-stale)"; mkdir -p "$B/$AB_MERGED_READ/lock"; touch -t 202001010000 "$B/$AB_MERGED_READ/lock"; date +%s > "$B/$AB_MERGED_READ/stamp"
RR_LOCK_WAIT=0 bash -c '. "$1/lib/rerender-awaiting.sh"; rerender_awaiting "$2"' _ "$S" "$B/$C/task-004.md" 2>/dev/null
ok "a lock older than 2 min is taken over"               "$(grep -c '^Updated: ' "$B/$AB_AWAITING")" 1
B="$(fix carry-dead)"; mkdir -p "$B/$AB_MERGED_READ/lock"; date +%s > "$B/$AB_MERGED_READ/stamp"
sh -c 'exit 0' & dead=$!; wait "$dead"; echo "$dead" > "$B/$AB_MERGED_READ/lock/pid"
RR_LOCK_WAIT=1 bash -c '. "$1/lib/rerender-awaiting.sh"; rerender_awaiting "$2"' _ "$S" "$B/$C/task-004.md" 2>/dev/null
ok "a fresh lock whose holder pid is dead is taken over at once" "$(grep -c '^Updated: ' "$B/$AB_AWAITING")|$([ -d "$B/$AB_MERGED_READ/lock" ] && echo held || echo free)" "1|free"

echo "== a board-mode pane Refresh: refresh-state.sh serves the store record once (loopd-core/task-067) =="
STORE="$CLAUDE_CONFIG_DIR/plugins/store"; mkdir -p "$STORE"
press() { printf '{"loopd.awaiting.refresh.%s": {"sessionId": "s", "at": "%s"}}\n' "$1" "$2" > "$STORE/loopd_loopd-x.json"; }
fresh() { mkdir -p "$1/$AB_MERGED_READ" && date +%s > "$1/$AB_MERGED_READ/stamp"; }
waitfor() { local i=0; while [ ! -e "$1" ] && [ $i -lt 600 ]; do sleep 0.1; i=$((i + 1)); done; }
AT1=2026-12-16T10:00:00Z
B="$(fix press)"; stub ok "OPEN OPEN OPEN"; fresh "$B"
press "$B" "$AT1"
bash "$S/refresh-state.sh" "$B"; waitfor "$B/$AB_MERGED_READ/served"
ok "served names the press"                              "$(cat "$B/$AB_MERGED_READ/served" 2>/dev/null)" "$AT1"
ok "…a forced carry render: Updated: added, every row kept, no gh call" "$(grep -c '^Updated: ' "$B/$AB_AWAITING")|$(merges "$B")|$(calls)" "1|$ALL|0"
ok "…AWAITING.json rewritten after the press"            "$(find "$B/${AB_AWAITING%.md}.json" -newer "$B/$AB_MERGED_READ/press" | grep -c .)" 1
ok "…and the snapshot carries the Updated: stamp"        "$(python3 -c 'import json,sys; print("awaiting_updated_at" in json.load(open(sys.argv[1])))' "$B/$AB_SNAPSHOT")" True
touch -t 202001010000 "$B/$AB_AWAITING"
bash "$S/refresh-state.sh" "$B"; sleep 1.5
ok "a second turn serves it no second time"              "$(find "$B/$AB_AWAITING" -newermt 2021-01-01 | grep -c .)" 0
ok "status-line's due check reads .merged-read/looked"   "$([ -e "$B/$AB_MERGED_READ/looked" ] && echo yes || echo no)" yes

echo "== status-line.sh wakes the worker only for a store write newer than .merged-read/looked =="
B="$(fix sline)"; fresh "$B"
sl() { bash "$S/status-line.sh" --instance "$1" --color never </dev/null >/dev/null 2>&1; }
bash "$S/refresh-state.sh" "$B"; sleep 2
press "$B" 2026-12-16T11:00:00Z; sleep 1.1; touch "$B/$AB_MERGED_READ/looked"; sleep 1.1
sl "$B"; sleep 2
ok "store older than looked: no worker, nothing served"   "$([ -e "$B/$AB_MERGED_READ/served" ] && echo served || echo none)" none
press "$B" 2026-12-16T11:00:05Z; sl "$B"; waitfor "$B/$AB_MERGED_READ/served"
ok "a newer store write: the worker serves that press"    "$(cat "$B/$AB_MERGED_READ/served" 2>/dev/null)" 2026-12-16T11:00:05Z

echo "== the forced render is refused while a tick holds the lock, and nothing runs (D302) =="
B="$(fix press-tick)"; cp "$B/$AB_AWAITING" "$TMP/aw.before"
bash "$S/tick-lock.sh" acquire --instance "$B" >/dev/null 2>&1
bash "$S/refresh-merged.sh" "$B" --force "$AT1"
ok "failed reads '<at> tick', AWAITING.md unchanged"     "$(cat "$B/$AB_MERGED_READ/failed" 2>/dev/null)|$(cmp -s "$B/$AB_AWAITING" "$TMP/aw.before" && echo same || echo changed)" "$AT1 tick|same"
ok "…and nothing served"                                 "$([ -e "$B/$AB_MERGED_READ/served" ] && echo yes || echo no)" no
bash "$S/tick-lock.sh" release --instance "$B" >/dev/null 2>&1

echo "== a busy render lock leaves the request for the next run (D362) =="
B="$(fix press-busy)"; fresh "$B"; mkdir "$B/$AB_MERGED_READ/lock"
bash "$S/refresh-merged.sh" "$B" --force "$AT1"
ok "busy: neither marker written"                        "$([ -e "$B/$AB_MERGED_READ/served" ] || [ -e "$B/$AB_MERGED_READ/failed" ] && echo marker || echo none)" none
rmdir "$B/$AB_MERGED_READ/lock"; bash "$S/refresh-merged.sh" "$B" --force "$AT1"
ok "…the next run serves it"                             "$(cat "$B/$AB_MERGED_READ/served" 2>/dev/null)" "$AT1"

echo "== a failed rebuild or the queue off leaves a failed marker =="
B="$(fix press-fail)"; fresh "$B"
chmod 000 "$B/$AB_AWAITING"
bash "$S/refresh-merged.sh" "$B" --force "$AT1"; chmod 644 "$B/$AB_AWAITING"
ok "an unreadable AWAITING.md: failed names the build's exit" "$(cut -d' ' -f1-2 "$B/$AB_MERGED_READ/failed" 2>/dev/null)" "$AT1 build-awaiting.sh"
B="$(fix press-nojson)"; fresh "$B"
sed -i.bak '/AWAITING.json/d' "$B/.gitignore"
bash "$S/refresh-merged.sh" "$B" --force "$AT1"
ok "no newer AWAITING.json: failed, never served"        "$(cat "$B/$AB_MERGED_READ/failed" 2>/dev/null)|$([ -e "$B/$AB_MERGED_READ/served" ] && echo yes || echo no)" "$AT1 no AWAITING.json written|no"
B="$(fix press-off)"
python3 - "$B/instance.config.json" <<'PY3'
import json, sys
c = json.load(open(sys.argv[1])); c["awaiting"] = False; json.dump(c, open(sys.argv[1], "w"))
PY3
bash "$S/refresh-merged.sh" "$B" --force "$AT1"
ok "awaiting: false: failed says the queue is off"       "$(cat "$B/$AB_MERGED_READ/failed" 2>/dev/null)" "$AT1 the queue is off"

echo "== the tick lock: checked again after the read (D46) =="
B="$(fix race)"; cp "$B/$AB_AWAITING" "$TMP/aw.before"; stub lock "MERGED MERGED MERGED"
printf '#!/usr/bin/env bash\nbash "%s/tick-lock.sh" acquire --instance "%s" >/dev/null 2>&1\n' "$S" "$B" > "$STUB/take-lock"
ERR="$(bash -c '. "$1/lib/rerender-awaiting.sh"; rerender_awaiting "$2"' _ "$S" "$B/$C/task-004.md" 2>&1 >/dev/null)"
ok "a lock taken during the read: one gh call, AWAITING.md unchanged" "$(calls)|$(cmp -s "$B/$AB_AWAITING" "$TMP/aw.before" && echo same || echo changed)" "1|same"
ok "…and one stderr line names the lock"                 "$(printf '%s\n' "$ERR" | grep -c .)|$(printf '%s' "$ERR" | grep -c '^awaiting: AWAITING.md not rebuilt: ')" "1|1"
ok "…the refused doc is owed to the tick's end (task-079 b)" "$(cat "$B/$AB_MERGED_READ/owed" 2>/dev/null)" "$C/task-004.md"

echo "== a done or cancelled task's merge row leaves with no PR read (task-079 d) =="
B="$(fix done)"; ALL="$(merges "$B")"; cp "$B/$AB_AWAITING" "$TMP/aw.before"; stub ok "OPEN OPEN OPEN"
AWAITING_GH_READ=off bash "$S/refresh-merged.sh" "$B"
ok "no task done: no gh call, AWAITING.md unchanged"     "$(calls)|$(cmp -s "$B/$AB_AWAITING" "$TMP/aw.before" && echo same || echo changed)" "0|same"
sed -i.bak 's/^status: in-review/status: done/' "$B/$C/task-004.md"
sed -i.bak 's/^status: in-review/status: cancelled/' "$B/$C/task-005.md"
AWAITING_GH_READ=off bash "$S/refresh-merged.sh" "$B"
ok "task-004 done, task-005 cancelled: both rows gone, no gh call" "$(calls)|$(merges "$B")" "0|$(cut -d' ' -f1 <<<"$ALL")"

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
