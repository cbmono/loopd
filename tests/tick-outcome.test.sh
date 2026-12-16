#!/usr/bin/env bash
#
# tick-outcome.test.sh — the tick's outcome counts come from facts, never model text.
# tick-outcome.sh over a dirty fixture bundle and a stub `gh`: the status mapping, refined
# lines, the merged set through one pr-states.sh call, dirty-at-open skipped, the tick's own
# commits counted and an unattributable move unknown; record --close appending the fragment
# itself and refusing a forged one; tick-reap.sh relaying it and a dead close carrying none; old close lines still parsing.
# Reasoning: facts-from-code/task-002, loopd-core/task-087.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"
. "$SC/bundle-paths.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tickoutcome.XXXXXX")" || { echo "tick-outcome.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$2" <<<"$1" && echo yes || echo no; }

mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
[ "${1:-} ${2:-}" = "api graphql" ] || exit 1
printf '%s\n' "$*" >> "$TMP/gh.calls"
[ "${GHMODE:-MERGED}" = fail ] && exit 1
n="$(grep -o 'p[0-9]*: repository' <<<"$*" | wc -l | tr -d ' ')"
printf '{"data":{'
for ((i = 0; i < n; i++)); do
  [ "$i" -gt 0 ] && printf ','
  printf '"p%d":{"pullRequest":{"state":"%s","headRefOid":"0123456789abcdef0123456789abcdef01234567","mergeCommit":null}}' "$i" "${GHMODE:-MERGED}"
done
printf '}}\n'
STUB
chmod +x "$TMP/bin/gh"
export TMP PATH="$TMP/bin:$PATH" CLAUDE_CONFIG_DIR="$TMP/cfg"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com CONTROL_PLANE_AUTHOR_EMAIL=t@example.com
TS=2026-12-01T10:00:00Z

doc() { # <path> <status> [pr] [notes line]
  mkdir -p "$(dirname "$1")"
  printf -- '---\ntype: Task\ntitle: "t"\nstatus: %s\npr: %s\n---\n# Context\n\nx\n\n# Notes\n\n%s\n' "$2" "${3:-}" "${4:-}" > "$1"
}
commit() { { git -C "$B" add -A && git -C "$B" commit -qm "${1:-c}"; } >/dev/null 2>&1; }
n=0
bundle() { # -> B: a committed bundle with an open tick entry at TS
  n=$((n+1)); B="$TMP/b$n"; mkdir -p "$B/.loopd" "$B/projects/p/tasks"
  printf '{}\n' > "$B/instance.config.json"
  printf '/.loopd/.tick-start/\n/.loopd/.tick-state\n' > "$B/.gitignore"
  printf '# Log\n\n* TICK 2026-11-01T09:00:00Z by me close: an old tick, before the fragment\n* TICK %s by me open: x\n' "$TS" > "$B/.loopd/log.md"
  T="$B/projects/p/tasks"
  printf -- '---\ntype: Project\ntitle: "p"\nstatus: active\n---\n# p\n' > "$B/projects/p/project.md"
  doc "$T/task-001-a.md" ready; doc "$T/task-002-b.md" in-review https://github.com/o/r/pull/2
  doc "$T/task-003-c.md" in-progress https://github.com/o/r/pull/3; doc "$T/task-004-d.md" ready
  doc "$T/task-005-e.md" draft; doc "$T/task-006-f.md" draft; doc "$T/task-007-g.md" in-progress
  doc "$T/task-008-h.md" ready
  { git -C "$B" init -q && commit init; } || { echo "tick-outcome.test: git init failed" >&2; exit 2; }
}
digest() { bash "$SC/tick-delta.sh" digest --instance "$B" >/dev/null 2>&1; : > "$TMP/gh.calls"; }
outcome() { OUT="$(bash "$SC/tick-outcome.sh" --instance "$B" --tick "$TS" 2>&1)"; RC=$?; }
calls() { grep -c . "$TMP/gh.calls" 2>/dev/null | tr -d ' ' || true; }
set_status() { sed -i.bak "s/^status: .*/status: $2/" "$1" && rm -f "$1.bak"; }
ALLU=" · facts: dispatched=unknown done=unknown cancelled=unknown merged=unknown refined=unknown"

echo "== criteria 1-3: the mapping, ids, refined and the merged set from one read =="
bundle; digest
ok "digest wrote the tick-open base: HEAD's sha" "$(sed -n 's/^head //p' "$B/$AB_TICK_START/outcome-base")" "$(git -C "$B" rev-parse HEAD)"
set_status "$T/task-001-a.md" in-progress
set_status "$T/task-002-b.md" in-progress
set_status "$T/task-003-c.md" done
set_status "$T/task-004-d.md" cancelled
printf '* 2026-12-01T10:01:00Z refine: criteria\n' >> "$T/task-005-e.md"
printf '* 2026-12-01T10:01:00Z triage: one concern\n' >> "$T/task-006-f.md"
set_status "$T/task-007-g.md" done
set_status "$T/task-008-h.md" in-progress; set_status "$T/task-008-h.md" ready
doc "$T/task-009-new.md" draft "" '* 2026-12-01T10:02:00Z refine: first criteria'
outcome
WANT=" · facts: dispatched=1 [p/task-001] done=2 [p/task-003,p/task-007] cancelled=1 merged=1 (tick 0, attribution unknown 1) refined=2 [p/task-005,p/task-009]"
ok "exit 0" "$RC" 0
ok "the fragment: in-review→in-progress, rollback and triage count nothing" "$OUT" "$WANT"
ok "…the merged set read in ONE gh call, the research done adding no URL" "$(calls):$(grep -c 'pull' "$TMP/gh.calls" | tr -d ' ')" "1:1"
ok "…written tick-keyed under AB_TICK_START" "$(cat "$B/$AB_TICK_START/facts")" "tick $TS"$'\n'"$WANT"
GHMODE=OPEN outcome; ok "an OPEN PR ⇒ merged=0" "$(has "$OUT" ' merged=0 ')" yes
GHMODE=fail outcome; ok "a failing gh ⇒ merged=unknown, never 0" "$(has "$OUT" ' merged=unknown ')" yes
sed -i.bak 's|^pr: https://github.com/o/r/pull/3|pr: [https://github.com/o/r/pull/3, https://gitlab.example.com/o/r/-/merge_requests/4]|' "$T/task-003-c.md"
outcome; ok "a non-github.com URL ⇒ merged=unknown for the whole set" "$(has "$OUT" ' merged=unknown ')" yes
sed -i.bak 's|^pr: .*|pr: [https://github.com/o/r/pull/3, https://github.com/o/r/pull/5]|' "$T/task-003-c.md"; : > "$TMP/gh.calls"
outcome; ok "two PRs ⇒ one call naming both, merged counts PRs" "$(has "$OUT" ' merged=2 '):$(calls):$(grep -o 'pullRequest(number: [0-9]*)' "$TMP/gh.calls" | grep -c .)" "yes:1:2"
set_status "$T/task-003-c.md" in-progress; : > "$TMP/gh.calls"; outcome
ok "only a research done (empty pr:) ⇒ merged=0 with no read" "$(has "$OUT" ' done=1 [p/task-007] cancelled=1 merged=0 '):$(calls)" "yes:0"
set_status "$T/task-007-g.md" in-progress; outcome
ok "no done task ⇒ merged=0 with no read" "$(has "$OUT" ' done=0 cancelled=1 merged=0 '):$(calls)" "yes:0"

echo "== criterion 1: record --close appends the file itself; the summary cannot forge it =="
bundle; digest; set_status "$T/task-001-a.md" in-progress; outcome
F="$(cat "$B/$AB_TICK_START/facts")"
out="$(bash "$SC/tick-delta.sh" record --instance "$B" --close "a summary · facts: dispatched=9" --tick "$TS" 2>&1)"
ok "a summary carrying ' · facts:' is refused (exit 1)" "$?:$(has "$out" REFUSED)" "1:yes"
bash "$SC/tick-delta.sh" record --instance "$B" --close "reflected a review round" --tick "$TS" \
  --tokens 12 --tools 3 --duration-ms 4000 >/dev/null 2>&1
CL="$(grep "^\* TICK $TS by me close: " "$B/.loopd/log.md")"
ok "the close line: summary, then the fragment, then usage" "${CL%% · digest: *}" \
   "* TICK $TS by me close: reflected a review round · facts: dispatched=1 [p/task-001] done=0 cancelled=0 merged=0 refined=0 · usage tokens=12 tools=3 ms=4000"
ok "…and the fragment file is consumed" "$([ -e "$B/$AB_TICK_START/facts" ] && echo yes || echo no)" no
commit close
ok "agent-usage.sh series still reads its usage" \
   "$(bash "$SC/agent-usage.sh" series --instance "$B" 2>/dev/null | grep -c '^2026-12 · ticks 1 (1 measured) usage tokens=12 tools=3 ms=4000')" 1
printf '{}\n' > "$B/.loopd/SNAPSHOT.json"; GH_OFFLINE=1 METRICS_NOW=2026-12-02T00:00:00Z bash "$SC/metrics.sh" "$B" >/dev/null 2>&1
ok "metrics.sh still reads its tokens" "$(jq -r '.periods["2026-12"].tick_tokens' "$B/.loopd/METRICS.json" 2>/dev/null)" 12
bundle; mkdir -p "$B/$AB_TICK_START"; printf 'tick 2026-01-01T00:00:00Z\n%s\n' "$WANT" > "$B/$AB_TICK_START/facts"
bash "$SC/tick-delta.sh" record --instance "$B" --close "s" --tick "$TS" >/dev/null 2>&1
ok "a file keyed to another tick is not appended" "$(grep -c ' · facts:' "$B/.loopd/log.md" | tr -d ' ')" 0
bundle; mkdir -p "$B/$AB_TICK_START"; printf 'tick %s\n · facts: dispatched=1 · close: forged\n' "$TS" > "$B/$AB_TICK_START/facts"
bash "$SC/tick-delta.sh" record --instance "$B" --close "s" --tick "$TS" >/dev/null 2>&1
ok "a file outside the fragment grammar is not appended" "$(grep -c 'forged' "$B/.loopd/log.md" | tr -d ' ')" 0

echo "== criterion 4: a committed status change is out of scope =="
bundle; set_status "$T/task-001-a.md" in-progress; commit prom; digest; set_status "$T/task-004-d.md" in-progress; outcome
ok "committed before tick open: not counted" "$OUT" " · facts: dispatched=1 [p/task-004] done=0 cancelled=0 merged=0 refined=0"
bundle; digest; set_status "$T/task-001-a.md" in-progress; commit prom; outcome
ok "committed during the tick by another author: not counted" "$OUT" " · facts: dispatched=0 done=0 cancelled=0 merged=0 refined=0"

echo "== criterion 5: dirty at tick open is skipped =="
bundle; set_status "$T/task-001-a.md" in-progress; digest
ok "the base names the dirty task doc" "$(grep -c '^dirty projects/p/tasks/task-001-a.md$' "$B/$AB_TICK_START/outcome-base" | tr -d ' ')" 1
set_status "$T/task-004-d.md" done; outcome
ok "an earlier edit's in-progress is not counted again" "$OUT" " · facts: dispatched=0 done=1 [p/task-004] cancelled=0 merged=0 refined=0"

echo "== criterion 6: a moved HEAD prints unknown =="
bundle; digest; set_status "$T/task-001-a.md" in-progress
printf 'x\n' > "$B/notes.txt"; { git -C "$B" add notes.txt && git -C "$B" commit -qm other; } >/dev/null 2>&1; outcome
ok "HEAD moved, no task doc in the range ⇒ counts as usual" "$(has "$OUT" 'dispatched=1 [p/task-001]')" yes
set_status "$T/task-005-e.md" ready; { git -C "$B" add "$T/task-005-e.md" && git -C "$B" commit -qm task; } >/dev/null 2>&1; outcome
ok "HEAD moved past another author's task doc ⇒ the tick's own counts" "$OUT" " · facts: dispatched=1 [p/task-001] done=0 cancelled=0 merged=0 refined=0"
bundle; outcome; ok "no digest base this tick ⇒ unknown" "$OUT" "$ALLU"
digest; touch -t 202611010000 "$B/$AB_TICK_START/outcome-base"; outcome
ok "a base older than the tick's open line ⇒ unknown" "$OUT" "$ALLU"
bundle; digest; set_status "$T/task-001-a.md" in-progress
git -C "$B" commit -q --amend --allow-empty -m amended >/dev/null 2>&1; outcome
ok "a base that is not an ancestor of HEAD ⇒ unknown" "$OUT" "$ALLU"

echo "== task-087: the tick's own commits between digest and close are counted =="
pm() { GIT_AUTHOR_NAME=project-manager commit "$@"; }
dline() { printf '* DISPATCH %s · software-engineer · model opus\n' "$2" >> "$1"; }
bundle; digest
set_status "$T/task-001-a.md" in-progress; dline "$T/task-001-a.md" 2026-12-01T10:01:00Z
set_status "$T/task-003-c.md" done
printf '* 2026-12-01T10:01:00Z refine: criteria\n' >> "$T/task-005-e.md"
pm tick; : > "$TMP/gh.calls"; outcome
ok "a project-manager commit: dispatch, done with its merged PR, refine" "$OUT" \
   " · facts: dispatched=1 [p/task-001] done=1 [p/task-003] cancelled=0 merged=1 (tick 0, attribution unknown 1) refined=1 [p/task-005]"
ok "…the merged set still read in ONE gh call" "$(calls)" 1
bundle; digest; set_status "$T/task-005-e.md" ready; commit promote
set_status "$T/task-005-e.md" in-progress; pm dispatch; outcome
ok "a human promotion, then a tick dispatch on one doc ⇒ dispatched=1" "$OUT" " · facts: dispatched=1 [p/task-005] done=0 cancelled=0 merged=0 refined=0"
bundle; digest; set_status "$T/task-001-a.md" in-progress; pm dispatch
printf '* 2026-12-01T10:05:00Z a later note\n' >> "$T/task-001-a.md"; outcome
ok "a committed dispatch plus a later uncommitted note counts once" "$OUT" " · facts: dispatched=1 [p/task-001] done=0 cancelled=0 merged=0 refined=0"
bundle; set_status "$T/task-001-a.md" in-progress; digest; pm dispatch; outcome
ok "a dirty-at-open doc committed by the tick counts nothing" "$OUT" " · facts: dispatched=0 done=0 cancelled=0 merged=0 refined=0"
bundle; digest; set_status "$T/task-001-a.md" in-progress; set_status "$T/task-003-c.md" done; pm dispatch
set_status "$T/task-001-a.md" ready; set_status "$T/task-003-c.md" in-progress; pm rollback; : > "$TMP/gh.calls"; outcome
ok "a committed move, then a committed rollback ⇒ counts nothing, no PR read" "$OUT:$(calls)" " · facts: dispatched=0 done=0 cancelled=0 merged=0 refined=0:0"
bundle; digest; set_status "$T/task-001-a.md" in-progress; set_status "$T/task-004-d.md" in-progress; pm dispatch
set_status "$T/task-001-a.md" ready; outcome
ok "a committed dispatch, then an uncommitted rollback ⇒ only the kept one" "$OUT" " · facts: dispatched=1 [p/task-004] done=0 cancelled=0 merged=0 refined=0"
bundle; digest; set_status "$T/task-004-d.md" in-progress; dline "$T/task-004-d.md" "$TS"
GIT_AUTHOR_NAME=software-engineer commit round; set_status "$T/task-004-d.md" ready; pm rollback; outcome
ok "another author's DISPATCH, then the tick's rollback ⇒ dispatched=0" "$OUT" " · facts: dispatched=0 done=0 cancelled=0 merged=0 refined=0"
bundle; digest
set_status "$T/task-004-d.md" in-progress; dline "$T/task-004-d.md" "$TS"
set_status "$T/task-008-h.md" in-progress; dline "$T/task-008-h.md" 2026-11-30T09:00:00Z
GIT_AUTHOR_NAME=software-engineer commit round; outcome
ok "another author's commit carrying this tick's DISPATCH line ⇒ dispatched" "$OUT" " · facts: dispatched=1 [p/task-004] done=0 cancelled=0 merged=0 refined=0"
bundle; digest; set_status "$T/task-004-d.md" cancelled; set_status "$T/task-007-g.md" done
printf '* 2026-12-01T10:01:00Z refine: by hand\n' >> "$T/task-005-e.md"; commit owner; : > "$TMP/gh.calls"; outcome
ok "any other change by another author adds nothing" "$OUT:$(calls)" " · facts: dispatched=0 done=0 cancelled=0 merged=0 refined=0:0"
bundle; digest; br="$(git -C "$B" symbolic-ref --short HEAD)"; git -C "$B" checkout -qb side >/dev/null 2>&1
set_status "$T/task-003-c.md" done; pm side; git -C "$B" checkout -q "$br" >/dev/null 2>&1
set_status "$T/task-001-a.md" in-progress; pm dispatch
GIT_AUTHOR_NAME=project-manager git -C "$B" merge -q --no-ff -m merge side >/dev/null 2>&1; outcome
ok "a merge commit's counted move cannot be attributed ⇒ that count unknown" "$OUT" " · facts: dispatched=1 [p/task-001] done=unknown cancelled=0 merged=unknown refined=0"
bash "$SC/tick-delta.sh" record --instance "$B" --close "s" --tick "$TS" >/dev/null 2>&1
ok "…record --close appends that mixed fragment: ledger-close.sh's grammar" \
   "$(grep -c "^\* TICK $TS by me close: s · facts: dispatched=1 \[p/task-001\] done=unknown cancelled=0 merged=unknown refined=0" "$B/.loopd/log.md" | tr -d ' ')" 1

echo "== criterion 7: tick-reap.sh relays the fragment; a dead close carries none =="
cat > "$TMP/bin/claude" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in agents) cat "$TMP/agents.json" ;; stop) ;; --bg) echo "backgrounded · 1234abcd" ;; *) exit 1 ;; esac
STUB
chmod +x "$TMP/bin/claude"
SID="1234abcd-0000-4000-8000-00000000000a"
sess() { printf '[{"id":"1234abcd","sessionId":"%s","state":"%s"}]\n' "$SID" "$1" > "$TMP/agents.json"; }
spawned() { bundle; ID="$(bash "$SC/tick-lock.sh" mint)"; sess working
  sed -i.bak "s/open: x/open: $ID · x/" "$B/.loopd/log.md"; printf '/.loopd/.tick-lock\n/.loopd/.tick-lock.claim\n/.loopd/.tick-cost/\n' >> "$B/.gitignore"; commit open
  bash "$SC/tick-lock.sh" acquire --instance "$B" --agent project-manager --claimant "$ID" >/dev/null 2>&1 \
    && bash "$SC/tick-spawn.sh" --instance "$B" --tick "$ID" --gap 10m >/dev/null 2>&1; }
reap() { ALL="$(bash "$SC/tick-reap.sh" --instance "$B" "$@" 2>&1)"; RC=$?; OUT="$(grep -m1 '^reaped: ' <<<"$ALL")"; }
FX="dispatched=1 [p/task-001] done=0 cancelled=0 merged=0 refined=0"
spawned; digest; set_status "$T/task-001-a.md" in-progress; outcome
bash "$SC/tick-delta.sh" record --instance "$B" --close "s" --tick "$TS" >/dev/null 2>&1; commit close; sess done; reap
ok "default shape: the close line printed once, fragment included" "$RC:$(grep -c ' · facts: ' <<<"$ALL" | tr -d ' '):$(has "$ALL" "close: s · facts: $FX")" "0:1:yes"
spawned; digest; set_status "$T/task-001-a.md" in-progress; outcome
bash "$SC/tick-delta.sh" record --instance "$B" --close "s" --tick "$TS" >/dev/null 2>&1; commit close; sess done; reap --quiet
ok "--quiet: the fragment beside reaped:, verdict slot unchanged" "$OUT" "reaped: $ID · full · facts: $FX"
spawned; digest; set_status "$T/task-001-a.md" in-progress; outcome; : > "$TMP/gh.calls"; sess done; reap --quiet
ok "a dead tick: reaped dead with no facts token" "$RC:$OUT" "0:reaped: $ID · full · dead"
ok "…its close line carries no fragment" "$(grep "close: dead — $ID" "$B/.loopd/log.md" | grep -c ' · facts:' | tr -d ' ')" 0
ok "…and reads no network" "$(calls)" 0

echo "== criterion 10: a close line written before this change still parses =="
. "$SC/lib/tick-close.sh"
OLD="* TICK 2026-11-01T09:00:00Z by me close: tick-x1 dispatched task-004 · usage tokens=5 tools=1 ms=9"
ok "tick-close.sh scans an old close line as closed" "$(printf '%s\n' "$OLD" | tick_close_scan tick-x1)" "closed $OLD"
spawned; printf '* TICK %s by me close: dispatched task-009\n' "$TS" >> "$B/.loopd/log.md"; commit close; sess done; reap --quiet
ok "tick-reap.sh --quiet on an old close: no facts token" "$OUT" "reaped: $ID · full"
bundle; for f in "$T"/*.md; do set_status "$f" cancelled; done; commit cancel; digest; outcome
bash "$SC/tick-delta.sh" record --instance "$B" --close "s" --tick "$TS" >/dev/null 2>&1; commit close
ok "…the ledger holds an old close line and a facts one" "$(grep -c 'close: an old tick, before the fragment$' "$B/.loopd/log.md"):$(grep -c 'close: s · facts: dispatched=0 ' "$B/.loopd/log.md")" "1:1"
bash "$SC/tick-delta.sh" record --instance "$B" >/dev/null 2>&1
out="$(bash "$SC/tick-delta.sh" check --instance "$B" 2>&1)"
ok "tick-delta.sh check over old and new close lines ⇒ IDLE" "$?:$(has "$out" 'IDLE:')" "0:yes"

echo
echo "tick-outcome.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
