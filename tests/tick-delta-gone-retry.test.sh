#!/usr/bin/env bash
#
# tick-delta-gone-retry.test.sh — `tick-delta.sh check` defers a repeated no-live-session line to one
# wake per 3600 s after the last full tick's `recorded:`, and every other change still wakes: a moved
# fingerprint, a new unmonitored task, a changed why, no record, a bad or future `recorded:`, a due
# step-4 hold, a line new since the tick's first read, a why an idle pass's sweep changes. A task step 4 leaves standing (gone session, `pr:` recorded, park refused) defers, and six
# idle passes through tick-idle.sh keep `recorded:`, so the 3600 s wake still lands. Fixture:
# tests/tick-delta.lib.sh. Reasoning: tick-cost-reduction/task-003 (D2, D15). Exit 0 pass, 1 fail, 2 setup.
set -uo pipefail

# shellcheck source=tick-delta.lib.sh
. "$(dirname "$0")/tick-delta.lib.sh"
SC="$REPO/plugin/scripts"
claude_stub
SG=77777777-aaaa-bbbb-cccc-000000000007
T7="$INST/projects/proj-a/tasks/t7.md"; T8="$INST/projects/proj-a/tasks/t8.md"
PR7="https://github.com/example-org/example-repo/pull/7"
commit() { GIT -C "$INST" add -A && GIT -C "$INST" commit -qm "$1" >/dev/null; }
printf '{}\n' > "$INST/instance.config.json"; commit config
t7() { # <session|""> [pr-url]
  printf -- '---\ntype: Task\nkind: build\nstatus: in-progress\n%spr: [%s]\n---\n' "${1:+session: $1
}" "${2:+\"$2\"}" > "$T7"; commit t7
}
NOCL="$TMP/nocl"; mkdir -p "$NOCL"
for t in bash sh git sed grep sort date mv rm diff head cut env tr awk cat dirname basename jq wc gh mktemp mkdir python3; do
  tp="$(PATH="$BIN:$PATH" command -v "$t" 2>/dev/null)" && ln -s "$tp" "$NOCL/$t"
done
chk() { # [env...] -> "rc:<n> <first line>"
  local out rc; out="$(env "$@" PATH="$BIN:$PATH" GHDIR="$GHDIR" CLDIR="$CLDIR" "$SH" check --instance "$INST" 2>&1)"; rc=$?
  printf 'rc:%s %s' "$rc" "$(head -1 <<<"$out")"
}
nocl() { env PATH="$NOCL" GHDIR="$GHDIR" "$SH" "$@" --instance "$INST" 2>&1; }
nchk() { local out rc; out="$(nocl check)"; rc=$?; printf 'rc:%s %s' "$rc" "$(head -1 <<<"$out")"; }
later() { echo "TICK_DELTA_NOW=$(( $(date +%s) + ${1:-3600} ))"; }
gone() { printf '%s working\n' "$S1" > "$CLDIR/states"; }
S1=11111111-aaaa-bbbb-cccc-000000000001
says() { grep -qF -- "$2" <<<"$1" && echo yes || echo no; }
deferred() { # a gone t7 recorded by a full tick
  gone; t7 "$SG"; CLW record >/dev/null 2>&1
}

echo "== a repeat defers, and the IDLE line names it and its retry time =="
deferred
out="$(chk)"
ok "a recorded gone line repeated within 3600 s is IDLE"  "${out:0:24}" "rc:0 IDLE: fingerprint u"
ok "…naming the deferred task and its why"               "$(says "$out" 'projects/proj-a/tasks/t7.md (gone) has no live session')" yes
rec="$(sed -n 's/^recorded: //p' "$INST/$AB_STATE_DIR")"
at="$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$rec" +%s 2>/dev/null || date -u -d "$rec" +%s)"
want="$(date -u -r $((at + 3600)) +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$((at + 3600))" +%Y-%m-%dT%H:%M:%SZ)"
ok "…and its retry time, recorded: + 3600 s"              "$(says "$out" "retried at $want;")" yes
ok "no new state file: .loopd holds only what it held"    "$(find "$INST" -name '*gone*' -o -name '*retry*' | grep -c .)" 0

echo "== every other change still wakes =="
ok "the 3600 s retry wakes"                               "$(chk "$(later)" | cut -c1-60)" "rc:1 DELTA: projects/proj-a/tasks/t7.md is in-progress with "
ok "…3599 s on, still deferred"                           "$(chk "TICK_DELTA_NOW=$((at + 3599))" | cut -c1-10)" "rc:0 IDLE:"
GIT -C "$INST" commit -q --allow-empty -m moved
ok "a moved fingerprint wakes"                            "$(chk | cut -c1-34)" "rc:1 DELTA: the fingerprint moved "
deferred
printf -- '---\ntype: Task\nkind: build\nstatus: in-progress\npr: []\n---\n' > "$T8"; commit t8
ok "a newly unmonitored task wakes, naming it"            "$(chk | cut -c1-60)" "rc:1 DELTA: projects/proj-a/tasks/t8.md is in-progress with "
rm -f "$T8"; commit unt8
deferred; chk >/dev/null
printf -- '---\ntype: Task\nkind: build\nstatus: in-progress\npr: []\n---\n' > "$T8"; commit t8
env PATH="$BIN:$PATH" GHDIR="$GHDIR" CLDIR="$CLDIR" "$SH" record --instance "$INST" >/dev/null 2>&1
ok "a line new since the tick's first read is not recorded" "$(grep -c '^unmonitored .*t8\.md' "$INST/$AB_STATE_DIR")" 0
ok "…so the next check wakes, naming it"                 "$(chk | cut -c1-60)" "rc:1 DELTA: projects/proj-a/tasks/t8.md is in-progress with "
rm -f "$T8"; commit unt8
deferred; rm -f "$INST/$AB_STATE_DIR"
ok "no STATE wakes (exit 1, never a deferral)"            "$(chk | cut -c1-60)" "rc:1 DELTA: projects/proj-a/tasks/t7.md is in-progress with "
deferred; sed -i.bak 's/^recorded: .*/recorded: yesterday/' "$INST/$AB_STATE_DIR"; rm -f "$INST/$AB_STATE_DIR.bak"
ok "an unparsable recorded: wakes"                        "$(chk | cut -c1-60)" "rc:1 DELTA: projects/proj-a/tasks/t7.md is in-progress with "
deferred
ok "a future recorded: wakes"                             "$(chk "TICK_DELTA_NOW=$(( $(date +%s) - 600 ))" | cut -c1-60)" "rc:1 DELTA: projects/proj-a/tasks/t7.md is in-progress with "
deferred; sed -i.bak '/^recorded: /d' "$INST/$AB_STATE_DIR"; rm -f "$INST/$AB_STATE_DIR.bak"
ok "a missing recorded: wakes"                            "$(chk | cut -c1-60)" "rc:1 DELTA: projects/proj-a/tasks/t7.md is in-progress with "

echo "== a changed why at the same task wakes, naming the new why =="
why() { sed -n 's#^rc:1 DELTA: projects/proj-a/tasks/t7.md is in-progress with no live session to watch (\(.*\)).*#\1#p'; }
deferred
printf '%s done\n' "$SG" > "$CLDIR/states"
ok "gone -> done wakes"                                   "$(chk | why)" done
CLW record >/dev/null 2>&1; printf '%s stopped\n' "$SG" > "$CLDIR/states"
ok "done -> stopped wakes"                                "$(chk | why)" stopped
CLW record >/dev/null 2>&1; t7 ""
ok "stopped -> no-session wakes"                          "$(chk | why)" no-session
CLW record >/dev/null 2>&1; t7 "$SG"
rm -rf "$INST/$AB_TICK_START"; nocl digest >/dev/null; nocl record >/dev/null
ok "…a sessions-unavailable record defers"                "$(nocl check | cut -c1-5)" "IDLE:"
gone
ok "sessions-unavailable -> gone wakes"                   "$(chk | why)" gone
CLW record >/dev/null 2>&1; t7 ""; nocl digest >/dev/null; nocl record >/dev/null
ok "…a no-session record defers"                          "$(nocl check | cut -c1-5)" "IDLE:"
t7 "$SG"
ok "no-session -> sessions-unavailable wakes"             "$(nchk | why)" sessions-unavailable

echo "== a deferred line beside a due step-4 hold is a DELTA naming the hold =="
gone; t7 "$SG" "$PR7"; CLW record >/dev/null 2>&1
ok "a gone task with pr: recorded defers"                 "$(chk | cut -c1-10)" "rc:0 IDLE:"
bash "$SC/step4-hold.sh" set unread example-org/example-repo#7 --instance "$INST" >/dev/null 2>&1
ok "…beside a due step-4 hold, the hold wakes it"         "$(chk | cut -c1-41)" "rc:1 DELTA: step4-hold.sh marks a unread "
bash "$SC/step4-hold.sh" clear unread example-org/example-repo#7 --instance "$INST" >/dev/null 2>&1

echo "== the state step 4 leaves standing: gone session, pr: recorded, park refused =="
ok "park-session.sh refuses the task (exit 1)"            "$(bash "$SC/park-session.sh" park "$T7" 2 "$SG" >/dev/null 2>&1; echo $?)" 1
ok "…the task is left in-progress"                        "$(sed -n 's/^status: //p' "$T7")" in-progress
ok "…and check defers it"                                 "$(chk | cut -c1-10)" "rc:0 IDLE:"

echo "== six idle passes through tick-idle.sh keep recorded:, then 3600 s on it wakes =="
cp "$SC/tick-idle.sh" "$INST/scripts/"
printf '#!/usr/bin/env bash\n' > "$INST/scripts/session-sweep.sh"
printf '#!/usr/bin/env bash\n' > "$INST/scripts/prune-state.sh"
printf '#!/usr/bin/env bash\np="${!#}"; git add -- "$p" && git commit -qm "$2" -- "$p"\n' > "$INST/scripts/commit-as.sh"
chmod +x "$INST/scripts/"{tick-idle,session-sweep,prune-state,commit-as}.sh; commit idle-stage; CLW record >/dev/null 2>&1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
sleep 1; rec0="$(sed -n 's/^recorded: //p' "$INST/$AB_STATE_DIR")"; h0="$(GIT -C "$INST" rev-parse HEAD)"; idles=0
for i in 1 2 3 4 5 6; do
  c="$(chk)"; case "$c" in "rc:0 IDLE:"*) ;; *) echo "  pass $i: $c"; break ;; esac
  PATH="$BIN:$PATH" GHDIR="$GHDIR" CLDIR="$CLDIR" bash "$INST/scripts/tick-idle.sh" --instance "$INST" >"$TMP/idle.out" 2>&1 && idles=$((idles + 1)) || cat "$TMP/idle.out"
done
ok "six IDLE checks, six idle passes recorded"            "$idles" 6
ok "…each committed, so HEAD moved"                       "$([ "$(GIT -C "$INST" rev-parse HEAD)" != "$h0" ] && echo yes || echo no)" yes
ok "…and recorded: is still the full tick's"              "$(sed -n 's/^recorded: //p' "$INST/$AB_STATE_DIR")" "$rec0"
ok "…so 3600 s after the full tick, it wakes"             "$(chk "$(later)" | cut -c1-60)" "rc:1 DELTA: projects/proj-a/tasks/t7.md is in-progress with "
printf '#!/usr/bin/env bash\nprintf "%%s done\\n" %s > "$CLDIR/states"\n' "$SG" > "$INST/scripts/session-sweep.sh"; commit sweep-stub; CLW record >/dev/null 2>&1
ok "an idle pass whose sweep changes the why starts IDLE" "$(chk | cut -c1-10)" "rc:0 IDLE:"
PATH="$BIN:$PATH" GHDIR="$GHDIR" CLDIR="$CLDIR" bash "$INST/scripts/tick-idle.sh" --instance "$INST" >/dev/null 2>&1
ok "…and the next check wakes on the new why"             "$(chk | why)" done
sleep 1; CLW record >/dev/null 2>&1
ok "a full tick's record moves recorded: (no --keep-recorded)" "$([ "$(sed -n 's/^recorded: //p' "$INST/$AB_STATE_DIR")" != "$rec0" ] && echo yes || echo no)" yes

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
