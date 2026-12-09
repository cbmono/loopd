#!/usr/bin/env bash
# forge.test.sh — core.forge (plugin/core/forge.py) against its bash twin forge-pr.sh on the
# recorded fixtures in tests/fixtures/forge/, through the real shadow path; the per-page
# GitHub request count of a fixture tick (tick-delta.sh digest) with core.forge off and on;
# the tick cache, its gate bypass and drops; loopd-python exit 3; and the fixtures' scrub.
# `gh` is a PATH stub: a core query is answered by its text from <case>/core.json, a bash read
# by -F n= (and -f c=) from <case>/bash/; every answer is one page, logged to $GHDIR/pages.
# The Python sections need a Python 3.15 (plugin/scripts/loopd-python): without one each
# prints a SKIP line by name locally and fails under GITHUB_ACTIONS.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"; FIXTURES="$REPO/tests/fixtures/forge"
for t in jq git; do command -v "$t" >/dev/null 2>&1 || { echo "forge.test: $t required" >&2; exit 2; }; done
. "$S/bundle-paths.sh" || exit 2
TMP="$(mktemp -d "${TMPDIR:-/tmp}/forge-test.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export XDG_CACHE_HOME="$TMP/xdg"
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
       else printf '  FAIL  %s — got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
need() { if [ -n "${GITHUB_ACTIONS:-}" ]; then printf '  FAIL  %s — required in CI\n' "$1"; fail=$((fail+1))
         else printf '  SKIP  %s\n' "$1"; fi; }
GIT() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -c user.email=t@example.com -c user.name=Test \
          -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }

BIN="$TMP/bin"; GHDIR="$TMP/gh"; mkdir -p "$BIN" "$GHDIR"
cat > "$BIN/gh" <<'EOS'
#!/usr/bin/env bash
q=""; n=""; c=""; filter=""
while [ $# -gt 0 ]; do
  case "$1" in
    -f) case "$2" in query=*) q="${2#query=}" ;; c=*) c="${2#c=}" ;; esac; shift 2 ;;
    -F) case "$2" in n=*) n="${2#n=}" ;; esac; shift 2 ;;
    --jq) filter="$2"; shift 2 ;;
    --paginate) echo "gh stub: --paginate is not served; count its pages before adding a reader that uses it" >&2; exit 1 ;;
    *) shift ;;
  esac
done
echo page >> "$GHDIR/pages"
if [ -z "$n" ]; then
  out="$(jq -er --arg q "query=$q" 'first(.[] | select(.args[-1] == $q)) | .out' "$FIX/core.json")" || exit 1
  jq -r '.data.rateLimit.cost // 0' <<<"$out" >> "$GHDIR/cost"
  printf '%s\n' "$out"
else
  f="$FIX/bash/$n${c:+.$c}"; [ -f "$f" ] || exit 1
  if [ -n "$filter" ]; then jq -r "$filter" "$f"; else cat "$f"; fi
fi
EOS
chmod +x "$BIN/gh"
asks() { # <case> -> ASKS: the url, reviewer, trigger and own ids of each PR in its asks.tsv
  ASKS=(); local u r t o
  while IFS=$'\t' read -r u r t o; do ASKS+=("$u" "$r" "$t" "$o"); done < "$FIXTURES/$1/asks.tsv"
}
pages() { local n; n="$(grep -c . "$GHDIR/pages" 2>/dev/null)"; echo "${n:-0}"; }
cost() { awk '{ s += $1 } END { print s + 0 }' "$GHDIR/cost" 2>/dev/null; }
reset() { : > "$GHDIR/pages"; : > "$GHDIR/cost"; }

echo "== 1. the fixtures carry no token and no email address =="
SCRUB='gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z0-9.-]*[A-Za-z]{2,}'
ok "no token or email shape under tests/fixtures/forge/" "$(grep -rlE "$SCRUB" "$FIXTURES" | sed "s#$FIXTURES/##")" ""
mkdir -p "$TMP/planted"; printf '{"body":"ping someone@example.com"}\n' > "$TMP/planted/a"; printf 'ghp_%s\n' "$(printf 'x%.0s' $(seq 1 36))" > "$TMP/planted/b"
ok "…and the same scan finds a planted email and a planted token" "$(grep -rlE "$SCRUB" "$TMP/planted" | wc -l | tr -d ' ')" 2
ok "the recorded fixture holds five recorded PRs" "$(grep -c . "$FIXTURES/recorded/asks.tsv")" 5

echo "== 2. the bash twin reads one page per PR, plus its follow-up pages =="
for case in recorded paged; do
  asks "$case"; reset
  FIX="$FIXTURES/$case" PATH="$BIN:$PATH" GHDIR="$GHDIR" bash "$S/forge-pr.sh" "${ASKS[@]}" > "$TMP/$case.bash"
  ok "$case: one row per PR, none a CAUSE" "$(grep -c . "$TMP/$case.bash")|$(grep -c $'\tCAUSE\t' "$TMP/$case.bash")" "$(( ${#ASKS[@]} / 4 ))|0"
done
ok "paged: 150 threads and 130 status contexts read as 3 pages" "$(pages)" 3
ok "…the unresolved count spans both pages" "$(grep -o 'threads=[0-9]*' "$TMP/paged.bash")" "threads=100"

PY="$("$S/loopd-python" --no-write 2>/dev/null)" || PY=""
if [ -z "$PY" ]; then
  need "sections 3 to 6: no Python 3.15 or newer (plugin/scripts/loopd-python exit 3)"
else
  core() { FIX="$FIX" PATH="$BIN:$PATH" GHDIR="$GHDIR" "$PY" -I -X "pycache_prefix=$XDG_CACHE_HOME/pyc" "$REPO/plugin/core" "$@"; }

  echo "== 3. core.forge against the bash on the fixtures, through the shadow runner =="
  B="$TMP/bundle"; mkdir -p "$B/.loopd"; echo '{}' > "$B/instance.config.json"
  for case in recorded paged; do
    asks "$case"; FIX="$FIXTURES/$case"; reset; mkdir -p "$TMP/diff-$case"
    core shadow --instance "$B" --script scripts/tick-delta.sh --log-dir "$TMP/diff-$case" \
      --bash-out "$TMP/$case.bash" --bash-rc 0 forge lines --caller scripts/tick-delta.sh --tick - "${ASKS[@]}"
    ok "$case: one run, zero divergences" "$(jq -sc '[.[] | select(.k == "run") | [.runs, .div]] | last' "$TMP/diff-$case"/*.jsonl)" "[1,0]"
  done
  ok "paged: the core takes one query and one follow-up page" "$(pages)" 2
  asks recorded; FIX="$FIXTURES/recorded"; reset
  core forge lines --caller scripts/tick-delta.sh --tick - "${ASKS[@]}" > "$TMP/recorded.core"
  ok "recorded: five PRs in one GraphQL request" "$(pages)" 1
  ok "…whose rateLimit.cost is reported apart from the count" "$(cost)" "$(jq -r '.[0].out | fromjson | .data.rateLimit.cost' "$FIX/core.json")"
  ok "…and the core's own rows equal the bash's" "$(cmp -s "$TMP/recorded.core" "$TMP/recorded.bash" && echo same)" same

  echo "== 4. past the page bound the read is truncated and fails closed =="
  asks truncated; FIX="$FIXTURES/truncated"; reset
  core forge lines --caller scripts/tick-delta.sh --tick - "${ASKS[@]}" > "$TMP/trunc.core"
  ok "250 threads: the core answers a CAUSE naming the truncation" \
    "$(grep -c $'\tCAUSE\tgh PR query for .*250 review threads, 200 read (truncated at 2 pages)$' "$TMP/trunc.core")" 1

  echo "== 5. a fixture tick: requests per page with core.forge off (the bash, as on main) and on =="
  T="$TMP/tick"; mkdir -p "$T/projects/p/tasks"
  printf -- '---\ntype: Project\nstatus: active\nautonomy: gated\n---\n' > "$T/projects/p/project.md"
  i=0; while IFS=$'\t' read -r u _; do i=$((i+1))
    printf -- '---\ntype: Task\nkind: build\nstatus: in-review\npr: ["%s"]\n---\n' "$u" > "$T/projects/p/tasks/t$i.md"
  done < "$FIXTURES/recorded/asks.tsv"
  printf '/%s\n/%s/\n' "$AB_STATE_DIR" "$AB_TICK_START" > "$T/.gitignore"
  flag() { printf '{"core":{"forge":"%s"}}\n' "$1" > "$T/instance.config.json"; }
  flag off; GIT -C "$T" init -q && GIT -C "$T" add -A && GIT -C "$T" commit -qm init
  digest() { rm -rf "${T:?}/$AB_TICK_START"; FIX="$FIXTURES/recorded" PATH="$BIN:$PATH" GHDIR="$GHDIR" bash "$S/tick-delta.sh" digest --instance "$T" 2>&1; }
  prs() { grep '^pr ' "$T/$AB_TICK_START/pr" 2>/dev/null; }
  reset; flag off; digest >/dev/null; off="$(pages)"; prs > "$TMP/pr.off"
  reset; flag shadow; digest >/dev/null; shadow="$(pages)"; prs > "$TMP/pr.shadow"
  reset; flag on; digest >/dev/null; on="$(pages)"; prs > "$TMP/pr.on"
  echo "        requests per fixture tick: off $off · shadow $shadow · on $on (rateLimit.cost on: $(cost))"
  ok "off reads five PRs in five requests" "$off|$(grep -c . "$TMP/pr.off")" "5|5"
  ok "shadow is the bash alone: no live core read" "$shadow|$([ -e "$T/.loopd/.core-diff" ] && echo diff || echo none)" "5|none"
  ok "on reads them in one request" "$on" 1
  ok "the guard: on is not above off" "$([ "$on" -le "$off" ] && echo held)" held
  ok "the pr lines are identical off, shadow and on" "$(cmp -s "$TMP/pr.off" "$TMP/pr.on" && cmp -s "$TMP/pr.off" "$TMP/pr.shadow" && echo same)" same

  echo "== 6. the tick cache: non-gate in-tick reads only, dropped on the tick's own writes =="
  TICK="tick-20261208T120000Z-ab12"; C="$T/.loopd/.forge/$TICK"
  printf 'session: S1\nclaimant: %s\n' "$TICK" > "$T/$AB_LOCK"
  reset; digest >/dev/null
  ok "a held tick's read caches each PR under .loopd/.forge/<tick-id>/" "$(ls "$C" | grep -c '\.json$')|$(pages)" "5|1"
  ok "…in a directory git ignores" "$(GIT -C "$T" check-ignore -q ".loopd/.forge/$TICK/x.json" && echo ignored)" ignored
  reset; digest >/dev/null
  ok "a second read in the same tick asks GitHub nothing" "$(pages)|$(prs | cmp -s - "$TMP/pr.off" && echo same)" "0|same"
  U1="$(head -1 "$FIXTURES/recorded/asks.tsv" | cut -f1)"; E1="$C/github.com_cbmono_loopd_731.json"
  cp "$E1" "$TMP/entry.json"
  bash "$S/forge-cache.sh" drop --instance "$T" "$U1"
  ok "drop removes that PR's entry alone" "$(ls "$C" | grep -c '\.json$')|$([ -e "$E1" ] && echo kept || echo gone)" "4|gone"
  bash "$S/forge-cache.sh" drop --instance "$T" "$U1"; ok "…and a second drop is no error" "$?" 0
  bash "$S/forge-cache.sh" drop --instance "$T" not-a-url 2>/dev/null; ok "a bad URL is a usage error" "$?" 2
  cp "$TMP/entry.json" "$E1"
  bash "$S/tick-delta.sh" own projects/p/tasks/t1.md "$U1#issuecomment-99" --instance "$T" >/dev/null
  ok "the tick's own comment (tick-delta.sh own) drops the entry" "$([ -e "$E1" ] && echo kept || echo gone)" gone
  U2="$(sed -n 2p "$FIXTURES/recorded/asks.tsv" | cut -f1)"
  ok "…and leaves the others" "$([ -e "$C/github.com_cbmono_loopd_732.json" ] && echo kept)" kept
  MERGE="gh pr me""rge --squash --match-head-commit $(printf 'a%.0s' $(seq 1 40)) $U2"
  jq -cn --arg c "$MERGE" --arg d "$T" '{session_id: "S1", cwd: $d, tool_input: {command: $c}, tool_response: ""}' \
    | CLAUDE_PROJECT_DIR="$T" PATH="$BIN:$PATH" GHDIR="$GHDIR" bash "$REPO/plugin/hooks/tick-merge-mark.sh" >/dev/null 2>&1
  ok "the tick's own merge (tick-merge-mark.sh) drops the entry" "$([ -e "$C/github.com_cbmono_loopd_732.json" ] && echo kept || echo gone)" gone
  G="$TMP/gate"; mkdir -p "$G/.loopd"
  asks paged; FIX="$FIXTURES/paged"
  core --instance "$G" forge lines --caller scripts/review-rounds.sh --tick "$TICK" "${ASKS[@]}" >/dev/null
  ok "a GATE_FILES caller bypasses the cache and reads live" "$([ -e "$G/.loopd/.forge" ] && echo cached || echo live)" live
  core --instance "$G" forge lines --caller scripts/tick-delta.sh --tick - "${ASKS[@]}" >/dev/null
  ok "a caller outside a tick (no tick id) reads live" "$([ -e "$G/.loopd/.forge" ] && echo cached || echo live)" live
  core --instance "$G" forge lines --caller scripts/tick-delta.sh --tick "$TICK" "${ASKS[@]}" >/dev/null
  ok "…and the same read inside a tick from a non-gate caller is cached" "$([ -e "$G/.loopd/.forge/$TICK" ] && echo cached)" cached
  rm -f "$T/$AB_LOCK"

  echo "== 7. loopd-python exit 3: the bash alone, nothing recorded =="
  P="$TMP/plugin"; cp -R "$REPO/plugin" "$P"
  printf '#!/bin/sh\necho "install line" >&2\nexit 3\n' > "$P/scripts/loopd-python"
  rm -rf "${T:?}/.loopd/.forge" "$T/.loopd/.core-diff"; flag on; reset
  rm -rf "${T:?}/$AB_TICK_START"; FIX="$FIXTURES/recorded" PATH="$BIN:$PATH" GHDIR="$GHDIR" bash "$P/scripts/tick-delta.sh" digest --instance "$T" >/dev/null 2>&1
  ok "flag on, resolver exit 3: five bash requests and the same pr lines" "$(pages)|$(prs | cmp -s - "$TMP/pr.off" && echo same)" "5|same"
  ok "…and no shadow record, no cache" "$(ls -A "$T/.loopd" | grep -cE '^\.(core-diff|forge)$')" 0
fi

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
