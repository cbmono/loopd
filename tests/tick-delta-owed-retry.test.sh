#!/usr/bin/env bash
#
# tick-delta-owed-retry.test.sh — `tick-delta.sh check` defers the two owed-work lines D14 names
# (a project critique `unlaunched`, tracked dirt under projects/) to one wake per 3600 s once a
# full tick's first read saw them and its record holds them: the first fire wakes, the retry
# wakes, a line new since the first read wakes, a fold owed wakes every fire, and six idle
# passes through tick-idle.sh keep `recorded:`. Fixture: tests/tick-delta.lib.sh.
# Reasoning: tick-cost-reduction/task-004 (D2, D4, D14, D15, D24). Exit 0 pass, 1 fail, 2 setup.
set -uo pipefail

# shellcheck source=tick-delta.lib.sh
. "$(dirname "$0")/tick-delta.lib.sh"
SC="$REPO/plugin/scripts"
claude_stub; : > "$CLDIR/states"
commit() { GIT -C "$INST" add -A && GIT -C "$INST" commit -qm "$1" >/dev/null; }
R() { env PATH="$BIN:$PATH" GHDIR="$GHDIR" CLDIR="$CLDIR" "$SH" "$@" --instance "$INST"; }
full() { rm -rf "${INST:?}/$AB_TICK_START"; R check >/dev/null 2>&1; R digest >/dev/null 2>&1; R record >/dev/null 2>&1; }
chk() { local out rc; out="$(env "$@" PATH="$BIN:$PATH" GHDIR="$GHDIR" CLDIR="$CLDIR" "$SH" check --instance "$INST" 2>&1)"; rc=$?
        printf 'rc:%s %s' "$rc" "$(head -1 <<<"$out")"; }
later() { echo "TICK_DELTA_NOW=$(( $(date +%s) + 3600 ))"; }
says() { grep -qF -- "$2" <<<"$1" && echo yes || echo no; }
UNL="rc:1 DELTA: projects/crit/project.md has a design.md task no project critique saw — step 2 owes one."
DIRT="rc:1 DELTA: tracked files are dirty under projects/ (projects/proj-a/tasks/t1.md)"
printf '{}\n' > "$INST/instance.config.json"; commit config
full
ok "control: the fixture idles"                            "$(chk | cut -c1-10)" "rc:0 IDLE:"

echo "== a project critique owed and unlaunched =="
crit() {
  mkdir -p "$INST/projects/crit/tasks"
  printf -- '---\ntype: Project\nkind: build\nstatus: active\n---\n' > "$INST/projects/crit/project.md"
  printf -- '---\ntype: Design\ntasks:\n  - "api → task-001"\n  - "store → task-002"\n---\n' > "$INST/projects/crit/design.md"
  task "$INST/projects/crit/tasks/task-001.md" done; task "$INST/projects/crit/tasks/task-002.md" blocked
  commit crit
}
crit
ok "the first fire on a new critique line wakes"           "$(chk)" "$UNL"
full; out="$(chk)"
ok "the same line after a full tick recorded it defers"    "${out:0:10}" "rc:0 IDLE:"
ok "…the IDLE line naming it and its retry time"          "$(says "$out" 'projects/crit/project.md has a design.md task no project critique saw, retried at ')" yes
ok "…and 3600 s on, it wakes"                             "$(chk "$(later)")" "$UNL"
rm -rf "$INST/projects/crit"; commit rm-crit; full
R check >/dev/null 2>&1; crit; R record >/dev/null 2>&1
ok "a line new since the tick's first read is not recorded" "$(grep -c '^critique owed projects/crit/' "$INST/$AB_STATE_DIR")" 0
ok "…so the next check wakes on it"                       "$(chk)" "$UNL"
rm -rf "$INST/projects/crit"; commit rm-crit; full

echo "== every other owed class is never deferred: a fold owed wakes each fire =="
printf -- '---\ntype: Task\nkind: build\nstatus: draft\nopen_questions:\n  - "Q1: which way? --- left"\n---\n' > "$INST/projects/proj-a/tasks/t9.md"; commit t9
ok "a fold owed wakes"                                     "$(chk | cut -c1-28)" "rc:1 DELTA: fold owed projec"
full
ok "…and wakes again after a full tick recorded it"       "$(chk | cut -c1-28)" "rc:1 DELTA: fold owed projec"
full
ok "…and again"                                           "$(chk | cut -c1-28)" "rc:1 DELTA: fold owed projec"
rm -f "$INST/projects/proj-a/tasks/t9.md"; commit rm-t9; full

echo "== tracked dirt under projects/ =="
printf 'answer\n' >> "$INST/projects/proj-a/tasks/t1.md"
ok "the first fire on new dirt wakes"                      "$(chk | cut -c1-${#DIRT})" "$DIRT"
GIT -C "$INST" checkout -q -- projects; full
R check >/dev/null 2>&1; printf 'answer\n' >> "$INST/projects/proj-a/tasks/t1.md"; R digest >/dev/null 2>&1; R record >/dev/null 2>&1
ok "dirt landing mid-tick is not recorded"                 "$(grep -c '^dirty .* projects/proj-a/tasks/t1.md$' "$INST/$AB_STATE_DIR")" 0
ok "…so the next check wakes on it"                       "$(chk | cut -c1-${#DIRT})" "$DIRT"

echo "== six idle passes through tick-idle.sh keep recorded:, then 3600 s on it wakes =="
GIT -C "$INST" checkout -q -- projects
cp "$SC/tick-idle.sh" "$INST/scripts/"
printf '#!/usr/bin/env bash\n' > "$INST/scripts/session-sweep.sh"
printf '#!/usr/bin/env bash\n' > "$INST/scripts/prune-state.sh"
printf '#!/usr/bin/env bash\np="${!#}"; git add -- "$p" && git commit -qm "$2" -- "$p"\n' > "$INST/scripts/commit-as.sh"
chmod +x "$INST/scripts/"{tick-idle,session-sweep,prune-state,commit-as}.sh; commit idle-stage
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
printf 'answer\n' >> "$INST/projects/proj-a/tasks/t1.md"; full
sleep 1; rec0="$(sed -n 's/^recorded: //p' "$INST/$AB_STATE_DIR")"; h0="$(GIT -C "$INST" rev-parse HEAD)"; idles=0
for i in 1 2 3 4 5 6; do
  c="$(chk)"; case "$c" in "rc:0 IDLE:"*) ;; *) echo "  pass $i: $c"; break ;; esac
  PATH="$BIN:$PATH" GHDIR="$GHDIR" CLDIR="$CLDIR" bash "$INST/scripts/tick-idle.sh" --instance "$INST" >"$TMP/idle.out" 2>&1 && idles=$((idles + 1)) || cat "$TMP/idle.out"
done
ok "six IDLE checks, six idle passes recorded"             "$idles" 6
ok "…each committed, so HEAD moved"                       "$([ "$(GIT -C "$INST" rev-parse HEAD)" != "$h0" ] && echo yes || echo no)" yes
ok "…the dirt still uncommitted"                          "$(GIT -C "$INST" status --porcelain -- projects | grep -c 't1.md')" 1
ok "…and recorded: is still the full tick's"              "$(sed -n 's/^recorded: //p' "$INST/$AB_STATE_DIR")" "$rec0"
ok "…so 3600 s after the full tick, it wakes"             "$(chk "$(later)" | cut -c1-${#DIRT})" "$DIRT"

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
