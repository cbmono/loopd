#!/usr/bin/env bash
# core-state.test.sh — core.state: plugin/core/state.py reads tests/fixtures/state/ as the bash readers do, and
# each ported reader's adapter (plugin/scripts/lib/state-adapters.sh) over that one parse answers as the reader,
# counted through the real shadow path (plugin/scripts/lib/core-state.sh, plugin/scripts/core-shadow.sh batch):
# one batch per script run, off the caller's path, and nothing at all when loopd-python exits 3.
# Needs a Python 3.15 (plugin/scripts/loopd-python): without one it prints a SKIP line locally and fails in CI.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPTS="$REPO/plugin/scripts"
CORPUS="$REPO/tests/fixtures/state"
command -v jq >/dev/null 2>&1 || { echo "core-state.test: jq is required" >&2; exit 2; }

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s — got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
done_() { echo "pass=$pass fail=$fail"; [ "$fail" -eq 0 ]; exit; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/core-state-test.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export XDG_CACHE_HOME="$TMP/xdg" TMPDIR="$TMP/t"
mkdir -p "$TMPDIR"
DAY="$(date -u +%Y-%m-%d)"

if ! PY="$("$SCRIPTS/loopd-python" --no-write 2>/dev/null)"; then
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "  FAIL  no Python 3.15 or newer — required in CI"; fail=1
  else echo "  SKIP  no Python 3.15 or newer (plugin/scripts/loopd-python exit 3)"; fi
  done_
fi
core() { "$PY" -I -X "pycache_prefix=$XDG_CACHE_HOME/loopd/pycache" "$REPO/plugin/core" "$@"; }
fn() { # <script> <name>... — each named definition as written there: the shortest run of lines bash parses
  local s="$1" n text line; shift
  for n in "$@"; do
    text=""
    while IFS= read -r line; do
      text="$text$line"$'\n'
      bash -n <<<"$text" 2>/dev/null && break
    done < <(sed -n "/^$n() {/,\$p" "$SCRIPTS/$s")
    printf '%s' "$text"
  done
}
left() { local n=0 f; for f in "$TMPDIR"/loopd-core-state.*/*; do [ ! -e "$f" ] || n=$((n+1)); done; echo "$n"; }
gone() { local i=0; while [ "$i" -lt 50 ] && [ "$(left)" != 0 ]; do sleep 0.1; i=$((i+1)); done; left; }
keys() { sed -n 's/^\([a-z_][a-z0-9_]*\):.*/\1/p' "$1" | sort -u; echo absent_key; }
record() { cat "$1/.loopd/.core-diff/$DAY.jsonl" 2>/dev/null; }
settle() { # <bundle> <jq filter> [<tenths>] — waits for a record line the filter selects
  local i=0
  while [ "$i" -lt "${3:-100}" ]; do
    record "$1" | jq -e -s "any(.[]; $2)" >/dev/null 2>&1 && { echo yes; return 0; }
    sleep 0.1; i=$((i+1))
  done
  echo no
}

echo "== 1. the corpus covers every frontmatter key SCHEMA.md defines =="
missing=""
for k in $(awk '/^```/{inb=!inb; next} inb && /^[a-z_]+:/{sub(/:.*/,""); print}' "$REPO/plugin/seed/SCHEMA.md" | sort -u); do
  grep -qh "^$k:" "$CORPUS"/*.md || missing="$missing $k"
done
ok "every key in a SCHEMA.md frontmatter block appears in tests/fixtures/state/" "$missing" ""
ok "…and the corpus quotes backticks, commas and ' --- ' inside list entries" \
  "$(grep -hcE '^ *- ".*`.*,.* --- ' "$CORPUS"/*.md | paste -sd+ - | bc)" 1

echo "== 2. core values agree with the bash readers on every key of every document =="
eval "$(fn dispatch-brief.sh bash_block field)"
eval "$(fn do-not-repeat.sh read_entries)"
eval "$(fn tick-delta.sh fmlist fmcount)"
value=0; items=0; counts=0; bad=""
for d in "$CORPUS"/*.md; do
  dump="$(core state "file:$d")"
  fmb="$(bash_block "$d")"; shape="$(sed -n 's/^s //p' <<<"$dump")"
  for k in $(keys "$d"); do
    c="$(awk -v k="$k" 'index($0, "f " k "\t")==1 { v = substr($0, length(k)+4); sub(/[ \t]+$/, "", v); print v; exit }' <<<"$dump")"
    [ "$c" = "$(field "$k" "$fmb")" ] && value=$((value+1)) || bad="$bad value:${d##*/}:$k"
    ci="$(awk -v k="$k" 'index($0, "i " k "\t")==1 { print substr($0, length(k)+4) }' <<<"$dump")"
    if b="$(FIELD="$k" read_entries "$fmb")"; then
      [ "$ci" = "$b" ] && items=$((items+1)) || bad="$bad items:${d##*/}:$k"
    fi
    if [ "$shape" = ok ] && { grep -q "^f $k	" <<<"$dump" || ! grep -q "^$k:" "$d"; }; then
      n="$(grep -c "^i $k	" <<<"$dump")"
      case "$c" in ''|'['*|'#'*) ;; *) n=1 ;; esac
      [ "$n" = "$(fmcount "$d" "$k")" ] && counts=$((counts+1)) || bad="$bad count:${d##*/}:$k"
    fi
  done
done
ok "no value, list or count differs" "$bad" ""
echo "        agreed: $value first values (dispatch-brief.sh field), $items lists (do-not-repeat.sh read_entries), $counts counts (tick-delta.sh fmcount)"

echo "== 3. every ported reader's adapter over the core parse answers as the reader, through the shadow path =="
B="$TMP/b"; mkdir -p "$B/.loopd"; echo '{}' > "$B/instance.config.json"
run_site() { # <script> — calls its wrapped readers over the corpus in one script run; prints the call count
  ( . "$SCRIPTS/lib/core-state.sh"
    case "$1" in
      dispatch-brief.sh|do-not-repeat.sh|stall-counter.sh) eval "$(fn "$1" fm_block bash_block)" ;;
      reclaim-worktree.sh) eval "$(fn "$1" fm_block bash_block fm_scalar bash_scalar fm_list_urls bash_list_urls)" ;;
      kb-apply.sh) eval "$(fn "$1" fm bash_head fmfield bash_field)" ;;
      ledger.sh) eval "$(fn "$1" frontmatter bash_head)" ;;
      question-sweep.sh) eval "$(fn "$1" fm bash_value)" ;;
      session-handoff.sh) eval "$(fn "$1" fmval bash_val)" ;;
    esac
    cs_begin "scripts/$1" "$B"
    n=0
    for d in "$CORPUS"/*.md; do
      case "$1" in
        dispatch-brief.sh|do-not-repeat.sh|stall-counter.sh) fm_block "$d"; n=$((n+1)) ;;
        ledger.sh) frontmatter "$d"; n=$((n+1)) ;;
        kb-apply.sh) fm "$d"; n=$((n+1)); for k in $(keys "$d"); do fmfield "$d" "$k"; n=$((n+1)); done ;;
        question-sweep.sh) for k in $(keys "$d"); do fm "$d" "$k"; n=$((n+1)); done ;;
        reclaim-worktree.sh)
          f="$(fm_block "$d")"; n=$((n+1))
          for k in $(keys "$d"); do fm_scalar "$f" "$k"; fm_list_urls "$f" "$k"; n=$((n+2)); done ;;
        session-handoff.sh)
          fm="$(awk 'NR==1 && $0!="---" {exit} /^---$/ {n++; if (n==2) exit; next} n==1' "$d")"
          for k in $(keys "$d"); do fmval "$k"; n=$((n+1)); done ;;
      esac
    done >/dev/null 2>&1
    echo "$n" )
}
total=0
for s in dispatch-brief.sh do-not-repeat.sh stall-counter.sh reclaim-worktree.sh kb-apply.sh ledger.sh \
         question-sweep.sh session-handoff.sh; do
  total=$((total + $(run_site "$s")))
done
ok "every call of the eight ported scripts' readers is counted, and none diverges" \
  "$(settle "$B" ".k == \"run\" and .verb == \"state\" and .runs == $total" 300)|$(record "$B" | jq -s '[.[] | select(.k != "run")] | length')" "yes|0"
echo "        compared: $total calls, $(record "$B" | jq -s '[.[] | select(.k == "run")] | last | .div') divergences"
record "$B" | jq -s -c '[.[] | select(.k == "div") | [.script, .key, .bash, .core]] | .[:5][]' | sed 's/^/        /'
ok "…in eight batches, one per script run" "$(record "$B" | jq -s '[.[] | select(.k == "run")] | length')" 8
ok "…and the captures are removed" "$(gone)" 0
got="$( . "$SCRIPTS/lib/core-state.sh"; cs_begin scripts/question-sweep.sh "$B"; trap - EXIT; SECONDS=0
  for i in $(seq 1100); do [ "$(cs_read value text "a: $i" -- printf '%s' "$i")" = "$i" ] || echo "bad $i"; done
  t=$SECONDS; set -- "$CS_RUN".c.??????; echo "$#|$(sed -n 3p "$CS_RUN.c.001100")|$([ "$t" -le 30 ] && echo bounded || echo "${t}s")"
  rm -f "$CS_RUN".c.* )"
ok "1,100 reader calls in \$(…), one run: each claims the next capture, none lost past 1,000, no rescan" \
  "$got" "1100|0|bounded"

echo "== 4. a real script run: the bash answers, the shadow is one detached batch =="
R="$TMP/r"; mkdir -p "$R/.loopd" "$R/projects/demo/tasks"; echo '{}' > "$R/instance.config.json"
cp "$CORPUS/project.md" "$R/projects/demo/project.md"
for i in 1 2 3; do cp "$CORPUS/task-quoting.md" "$R/projects/demo/tasks/task-00$i.md"; done
sweep() { (cd "$R" && bash "$SCRIPTS/question-sweep.sh" 2>&1); echo "rc=$?"; }
echo '{"core":{"state":"off"}}' > "$R/instance.config.json"; want="$(sweep)"; sleep 1
ok "flag off: nothing is recorded" "$([ -e "$R/.loopd/.core-diff" ] && echo yes || echo no)" no
echo '{}' > "$R/instance.config.json"
ok "shadow: question-sweep.sh prints what it prints with the flag off" "$(sweep)" "$want"
ok "…and its run is one batch with no divergence" "$(settle "$R" '.k == "run" and .verb == "state" and .div == 0')" yes
ok "…recorded once" "$(record "$R" | jq -s '[.[] | select(.k == "run")] | length')" 1

echo "== 5. never on the caller's path, and resolver exit 3 is the bash alone, silently =="
P="$TMP/plugin"; mkdir -p "$P"; cp -R "$REPO/plugin/scripts" "$REPO/plugin/core" "$P/"
printf '#!/bin/sh\nexec sleep 30\n' > "$TMP/py-hang"; chmod +x "$TMP/py-hang"
printf '#!/bin/sh\necho "%s"\n' "$TMP/py-hang" > "$P/scripts/loopd-python"
rm -rf "$R/.loopd/.core-diff"; SECONDS=0
got="$(cd "$R" && bash "$P/scripts/question-sweep.sh" 2>&1; echo "rc=$?")"
ok "a core that hangs leaves the script's answer and time untouched" "$got|$([ "$SECONDS" -le 2 ] && echo fast)" "$want|fast"
ok "…and is killed and named in the record" "$(settle "$R" '.k == "error" and .verb == "state" and .exit == 137')" yes
printf '#!/bin/sh\necho "install line" >&2\nexit 3\n' > "$P/scripts/loopd-python"
rm -rf "$R/.loopd/.core-diff"
got="$(cd "$R" && bash "$P/scripts/question-sweep.sh" 2>&1; echo "rc=$?")"
ok "resolver exit 3 behind a cached interpreter: the bash's answer" "$got" "$want"
ok "…its captures are dropped and nothing is recorded" \
  "$(gone)|$(sleep 1; [ -e "$R/.loopd/.core-diff" ] && echo yes || echo no)" "0|no"
rm -f "$XDG_CACHE_HOME/loopd/python"
got="$(cd "$R" && bash "$P/scripts/question-sweep.sh" 2>&1; echo "rc=$?")"; sleep 1
ok "resolver exit 3: stdout, stderr and exit code are the bash's" "$got" "$want"
ok "…nothing is captured and nothing recorded, not even a resolver failure" \
  "$(left)|$([ -e "$R/.loopd/.core-diff" ] && echo yes || echo no)" "0|no"
printf '#!/bin/sh\nexit 2\n' > "$P/scripts/loopd-python"
got="$(cd "$R" && bash "$P/scripts/question-sweep.sh" 2>&1; echo "rc=$?")"
ok "resolver exit 2: the bash still answers" "$got" "$want"
ok "…and the record names the resolver failure" "$(settle "$R" '.k == "resolver" and .exit == 2 and .script == "scripts/question-sweep.sh"')" yes

done_
