#!/usr/bin/env bash
#
# tick-delta.test.sh — the idle-tick fast-path probe: `plugin/scripts/tick-delta.sh`, part one of
# three (with tests/tick-delta-digest.test.sh and tests/tick-delta-steps.test.sh): the fingerprint
# directions on one fixture, from no record to a half-read PR. The fixture is
# tests/tick-delta.lib.sh.
#
# THE ONE PROPERTY THAT MATTERS, asserted from both sides everywhere: a false DELTA
# costs one full tick — the price that was always paid — but a false IDLE skips owed
# work, so ONLY a byte-for-byte fingerprint match may print IDLE, and every doubt
# (no record, no `gh`, a poisoned PR read, a live dispatch, a dirty tree) must resolve
# to a full tick (exit 1 or 2), never to 0. "It detects the delta" alone would pass a
# probe that says DELTA always, so the idle direction is pinned first and re-pinned
# after every delta case is healed.
#
# `gh` IS A PATH STUB reading canned per-URL answers from a control directory — no
# network, nothing real is fetched, and the stub can be made to fail on demand, which
# is how the poisoned-fingerprint direction is exercised. Fixtures live under mktemp;
# no real instance is touched. ok() compares actual to expected, this directory's
# convention.
set -uo pipefail

# shellcheck source=tick-delta.lib.sh
. "$(dirname "$0")/tick-delta.lib.sh"

echo "== no record yet: doubt resolves to the full tick, never to IDLE =="
ok "check before any record is exit 2"          "$(run check)" "rc:2 CANNOT ANSWE"
WITH record; ok "record writes the state file"  "$([ -f "$INST/$AB_STATE_DIR" ] && echo yes || echo no)" yes

echo "== the idle direction: only a byte-for-byte match says IDLE =="
ok "record then check is IDLE (exit 0)"          "$(run check)" "rc:0 IDLE: finger"
ok "…and idle twice in a row stays idle"        "$(run check)" "rc:0 IDLE: finger"

echo "== every delta class flips it — and healing each restores IDLE =="
first() { local out; out="$(WITH check 2>&1)"; printf '%s\n' "${out%%$'\n'*}"; }
GIT -C "$INST" commit -q --allow-empty -m tick
ok "a new bundle commit is a DELTA"              "$(run check)" "rc:1 DELTA: the f"
ok "…its first line names the moved kind"       "$(first)" "DELTA: the fingerprint moved — head"
mkdir -p "$INST/projects/proj-k/tasks"; cp "$INST/projects/proj-a/project.md" "$INST/projects/proj-k/project.md"
task "$INST/projects/proj-k/tasks/t3.md" done; GIT -C "$INST" add -A; GIT -C "$INST" commit -qm kinds
ok "…each distinct kind once, no paths"         "$(first)" "DELTA: the fingerprint moved — head,task"
mkdir -p "$(dirname "$INST/$AB_SNAPSHOT")"; : > "$INST/$AB_AWAITING"; : > "$INST/$AB_SNAPSHOT"
GIT -C "$INST" add -A; GIT -C "$INST" commit -qm more
ok "…capped at three, the rest counted"         "$(first)" "DELTA: the fingerprint moved — head,queue,snapshot,+1"
GIT -C "$INST" rm -rq projects/proj-k "$AB_AWAITING"; rm -f "$INST/$AB_SNAPSHOT"; GIT -C "$INST" add -A; GIT -C "$INST" commit -qm unkinds
WITH record; ok "…healed by re-record"          "$(run check)" "rc:0 IDLE: finger"

printf 'edited\n' >> "$INST/projects/proj-a/tasks/t1.md"
ok "a dirty tracked file is a DELTA"             "$(run check)" "rc:1 DELTA: track"
GIT -C "$INST" checkout -q -- .
ok "…healed by a clean tree"                    "$(run check)" "rc:0 IDLE: finger"

echo "== a dirty tree that has not moved since the record is idle; any move is a DELTA =="
printf 'readme\n' > "$INST/README.md"; printf 'v1\n' > "$INST/VERSION.txt"; printf 'old\n' > "$INST/old.txt"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm extras; WITH record
rcof() { WITH check >/dev/null 2>&1; echo "rc:$?"; }
printf 'edit\n' >> "$INST/README.md"
ok "new dirt outside projects/ against a clean record is a DELTA" "$(run check)" "rc:1 DELTA: the t"
ok "…naming the path"                           "$(first | grep -c '(README.md)\.$')" 1
WITH record
ok "record keeps the dirty path with its index and working-copy blobs" \
   "$(grep -cE '^dirty 100644:[0-9a-f]{40} 100644:[0-9a-f]{40} README.md$' "$INST/$AB_STATE_DIR")" 1
ok "unchanged dirt outside projects/ is IDLE"   "$(run check)" "rc:0 IDLE: finger"
printf 'more\n' >> "$INST/README.md"
ok "a dirty path whose content changed is a DELTA" "$(run check)" "rc:1 DELTA: the t"
ok "…naming it"                                 "$(first | grep -c '(README.md)\.$')" 1
GIT -C "$INST" checkout -q -- README.md; printf 'edit\n' >> "$INST/README.md"; chmod +x "$INST/README.md"
ok "a dirty path whose mode changed, content not, is a DELTA" "$(run check)" "rc:1 DELTA: the t"
chmod -x "$INST/README.md"
GIT -C "$INST" checkout -q -- README.md
ok "a dirty path cleaned is a DELTA"            "$(run check)" "rc:1 DELTA: the t"
ok "…naming it"                                 "$(first | grep -c '(README.md)\.$')" 1
printf 'edit\n' >> "$INST/README.md"; WITH record
printf 'v2\n' > "$INST/VERSION.txt"
ok "a new dirty path is a DELTA naming it alone" "$(first | grep -c '(VERSION.txt)\.$')" 1
GIT -C "$INST" checkout -q -- VERSION.txt
ok "…and the recorded dirt restores IDLE"       "$(run check)" "rc:0 IDLE: finger"
for i in 1 2 3 4 5 6 7; do printf 'x\n' > "$INST/f$i.txt"; done
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm seven; WITH record
for i in 1 2 3 4 5 6 7; do printf 'y\n' >> "$INST/f$i.txt"; done
ok "the DELTA names at most five paths, then a count" "$(first | grep -c '(f1.txt, f2.txt, f3.txt, f4.txt, f5.txt (+2 more))\.$')" 1
GIT -C "$INST" checkout -q -- 'f*.txt'

echo "== dirt under projects/ is a DELTA, deferred an hour once a full tick saw and recorded it (D2, D4) =="
printf 'answer\n' >> "$INST/projects/proj-a/tasks/t1.md"; WITH record
ok "dirt no first read saw is not recorded: still a DELTA" "$(run check)" "rc:1 DELTA: track"
ok "…keeping the literal text and naming the path" \
   "$(first | grep -c '^DELTA: tracked files are dirty under projects/ (projects/proj-a/tasks/t1.md)')" 1
rm -rf "${INST:?}/$AB_TICK_START"; RAW check >/dev/null; RAW digest >/dev/null; RAW record
ok "the same dirt a full tick saw and recorded defers"  "$(run check)" "rc:0 IDLE: finger"
ok "…the IDLE line naming it and its retry time" "$(first | grep -c 'tracked files dirty under projects/ (projects/proj-a/tasks/t1.md), retried at ')" 1
ok "…and 3600 s on, it wakes"                    "$(TICK_DELTA_NOW="$(( $(date +%s) + 3600 ))" run check)" "rc:1 DELTA: track"
printf 'more\n' >> "$INST/projects/proj-a/tasks/t1.md"
ok "an edit to the deferred dirt wakes at once"  "$(run check)" "rc:1 DELTA: track"
GIT -C "$INST" checkout -q -- projects; WITH record
ok "control: README.md's recorded dirt alone is IDLE" "$(run check)" "rc:0 IDLE: finger"

echo "== with the same dirt, every other input is still a DELTA =="
prj 7 MERGED abc1234 NONE
ok "a merged PR is a DELTA"                     "$(run check)" "rc:1 DELTA: the f"
prj 7 OPEN fff0000 NONE
ok "a new head is a DELTA"                      "$(run check)" "rc:1 DELTA: the f"
prj 7 OPEN abc1234 NONE "" '[{"__typename":"CheckRun","name":"suite","status":"COMPLETED","conclusion":"FAILURE"}]'
ok "a CI state change is a DELTA"               "$(run check)" "rc:1 DELTA: the f"
prj 7 OPEN abc1234 NONE
task "$INST/projects/proj-a/tasks/t5.md" done; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm t5
ok "a new task is a DELTA"                      "$(rcof)" rc:1
GIT -C "$INST" rm -q projects/proj-a/tasks/t5.md && GIT -C "$INST" commit -qm rm-t5; WITH record
sed -i.bak 's/^status: ready/status: blocked/' "$INST/projects/proj-a/tasks/t1.md"
rm -f "${INST:?}/projects/proj-a/tasks/t1.md.bak"
GIT -C "$INST" commit -qam move
ok "a status move is a DELTA"                   "$(rcof)" rc:1
GIT -C "$INST" checkout -q HEAD~1 -- projects && GIT -C "$INST" commit -qm unmove; WITH record
printf 'open_questions:\n  - "Q1 which way? --- left"\n' >> "$INST/projects/proj-a/tasks/t1.md"
ok "a new open_questions answer, uncommitted, is a DELTA" "$(run check)" "rc:1 DELTA: track"
GIT -C "$INST" commit -qam answer
ok "…and committed, too"                        "$(rcof)" rc:1
GIT -C "$INST" checkout -q HEAD~1 -- projects && GIT -C "$INST" commit -qm unanswer; WITH record
ok "control: the healed inputs restore IDLE"    "$(run check)" "rc:0 IDLE: finger"

echo "== the observed state: unmoved dirt plus the last tick's own finished session =="
CLB="$TMP/clb"; mkdir -p "$CLB"; printf '#!/usr/bin/env bash\ncat "$CLLIST"\n' > "$CLB/claude"; chmod +x "$CLB/claude"
SR=33333333-aaaa-bbbb-cccc-000000000003; SP=44444444-aaaa-bbbb-cccc-000000000004
SN=55555555-aaaa-bbbb-cccc-000000000005; SX=66666666-aaaa-bbbb-cccc-000000000006
INSTR="$(cd "$INST" && pwd -P)"
row() { printf '{"id":"x","sessionId":"%s","state":"%s","status":"%s","kind":"background","pid":%s,"cwd":"%s","startedAt":%s000}' \
          "$1" "$2" "$3" "$$" "$INSTR" "$(( $(date +%s) - 7200 ))"; }
OBS() { local me="$1"; shift; PATH="$CLB:$BIN:$PATH" GHDIR="$GHDIR" CLLIST="$TMP/cllist" CLAUDE_CODE_SESSION_ID="$me" TD "$@"; }
printf 'session: %s\n' "$SR" >> "$INST/projects/proj-a/tasks/t2.md"; GIT -C "$INST" commit -qam session-r
printf '[%s,%s]\n' "$(row "$SR" working busy)" "$(row "$SP" working busy)" > "$TMP/cllist"
OBS "$SP" record
ok "record keeps the tick's own session as self:" "$(grep -c "^self: $SP" "$INST/$AB_STATE_DIR")" 1
printf '[%s,%s]\n' "$(row "$SR" working busy)" "$(row "$SP" done idle)" > "$TMP/cllist"
ok "control: stop-ids lists the last tick's finished session" \
   "$(PATH="$CLB:$PATH" CLLIST="$TMP/cllist" CLAUDE_CODE_SESSION_ID="$SN" bash "$INST/scripts/agent-sessions.sh" stop-ids "$INST" 2>/dev/null | awk '{ print $1, $4 }')" "$SP finished"
ok "unmoved dirt plus the last tick's own finished session is IDLE" "$(OBS "$SN" check 2>&1 | cut -c1-5)" "IDLE:"
printf '[%s,%s,%s]\n' "$(row "$SR" working busy)" "$(row "$SP" done idle)" "$(row "$SX" done idle)" > "$TMP/cllist"
ok "another finished session is still a DELTA"  "$(OBS "$SN" check 2>&1 | grep -c "now:  due $SX finished")" 1
printf -- '---\ntype: Task\nkind: build\nstatus: blocked\nsession: %s\npr: []\n---\n' "$SP" > "$INST/projects/proj-a/tasks/t6.md"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm t6
printf '[%s,%s]\n' "$(row "$SR" working busy)" "$(row "$SP" working busy)" > "$TMP/cllist"; OBS "$SP" record
printf '[%s,%s]\n' "$(row "$SR" working busy)" "$(row "$SP" done idle)" > "$TMP/cllist"
ok "the recorded self that a task still records stays a DELTA" "$(OBS "$SN" check 2>&1 | grep -c "now:  session $SP done")" 1
GIT -C "$INST" rm -q projects/proj-a/tasks/t6.md && GIT -C "$INST" checkout -q HEAD~2 -- projects/proj-a/tasks/t2.md
GIT -C "$INST" commit -qam unsession; WITH record

echo "== the remote: a deferred pull is a DELTA, an unreadable remote no answer =="
ORIG="$TMP/origin.git"; GIT init -q --bare "$ORIG"; GIT -C "$ORIG" symbolic-ref HEAD refs/heads/main
GIT -C "$INST" remote add origin "$ORIG"; GIT -C "$INST" push -q origin HEAD:refs/heads/main 2>/dev/null
ok "a remote at HEAD is IDLE"                   "$(run check)" "rc:0 IDLE: finger"
GIT clone -q "$ORIG" "$TMP/other" 2>/dev/null; GIT -C "$TMP/other" commit -q --allow-empty -m other
GIT -C "$TMP/other" push -q origin HEAD:main 2>/dev/null
ok "a remote ahead (a deferred pull) is a DELTA" "$(run check)" "rc:1 DELTA: origi"
GIT -C "$INST" fetch -q origin && GIT -C "$INST" merge -q --ff-only origin/main; WITH record
GIT -C "$INST" commit -q --allow-empty -m local; WITH record
ok "a HEAD ahead of the remote is IDLE"         "$(run check)" "rc:0 IDLE: finger"
GIT -C "$INST" remote set-url origin "$TMP/no-such.git"
ok "an unreadable remote is exit 2"             "$(run check)" "rc:2 CANNOT ANSWE"
GIT -C "$INST" remote remove origin
ok "no remote skips the read: IDLE"             "$(run check)" "rc:0 IDLE: finger"

echo "== the dirty set's edges: deletes, renames, staged changes, failures =="
rm -f "${INST:?}/old.txt"; WITH record
ok "a deleted path records deleted"             "$(grep -cE '^dirty 100644:[0-9a-f]{40} deleted old.txt$' "$INST/$AB_STATE_DIR")" 1
ok "…and stays IDLE while it stays deleted"     "$(run check)" "rc:0 IDLE: finger"
GIT -C "$INST" checkout -q -- old.txt; GIT -C "$INST" mv old.txt new.txt; WITH record
ok "a rename records both paths" \
   "$(grep -cE '^dirty (100644:[0-9a-f]{40} 100644:[0-9a-f]{40} new.txt|deleted deleted old.txt)$' "$INST/$AB_STATE_DIR")" 2
ok "…and stays IDLE"                            "$(run check)" "rc:0 IDLE: finger"
GIT -C "$INST" mv new.txt old.txt
printf 'v9\n' > "$INST/VERSION.txt"; GIT -C "$INST" add VERSION.txt; WITH record
ok "a staged-only change is IDLE while it holds" "$(run check)" "rc:0 IDLE: finger"
GIT -C "$INST" reset -q -- VERSION.txt
ok "…and unstaging it, the working copy unchanged, is a DELTA" "$(first | grep -c '(VERSION.txt)\.$')" 1
GIT -C "$INST" checkout -q -- VERSION.txt
rm -f "${INST:?}/old.txt"; mkdir "$INST/old.txt"; printf 'x\n' > "$INST/old.txt/inner"
ok "a failed git hash-object is exit 2"         "$(run check)" "rc:2 CANNOT ANSWE"
rm -f "${INST:?}/old.txt/inner"; rmdir "$INST/old.txt"; GIT -C "$INST" checkout -q -- old.txt
GW="$TMP/gw"; mkdir -p "$GW"; REALGIT="$(command -v git)"
printf '#!/usr/bin/env bash\ncase " $* " in *" --porcelain=v1 -z "*) printf "XX bogus\\0"; exit 0 ;; esac\nexec "%s" "$@"\n' "$REALGIT" > "$GW/git"; chmod +x "$GW/git"
ok "an unparseable status row is exit 2" \
   "$(PATH="$GW:$BIN:$PATH" GHDIR="$GHDIR" "$SH" check --instance "$INST" >/dev/null 2>&1; echo $?)" 2
WITH record
ok "control: README.md's dirt alone is IDLE again" "$(run check)" "rc:0 IDLE: finger"

echo "== step 7's two cadences feed check: due is a DELTA =="
mkdir -p "$INST/knowledge"
printf '# Papercuts\n\n## Entries\n\n- 2026-11-01 · task-x · script:x.sh · a rough edge worth grouping later\n' > "$INST/knowledge/papercuts.md"
ok "papercuts.sh due is a DELTA"                "$(run check)" "rc:1 DELTA: paper"
rm -f "${INST:?}/knowledge/papercuts.md"; rmdir "$INST/knowledge"
mkdir -p "$INST/$(dirname "$AB_KB_STAMP")"
printf '2026-01-01T00:00:00Z 1767225600\nerrors=2 warnings=0\n' > "$INST/$AB_KB_STAMP"
ok "a KB stamp with errors past its interval is a DELTA" "$(run check)" "rc:1 DELTA: kb-sw"
printf '%s %s\nerrors=2 warnings=0\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(date -u +%s)" > "$INST/$AB_KB_STAMP"
ok "…inside the interval it is IDLE"            "$(run check)" "rc:0 IDLE: finger"
printf '2026-01-01T00:00:00Z 1767225600\nerrors=0 warnings=0\n' > "$INST/$AB_KB_STAMP"
ok "…and a clean stamp is IDLE"                 "$(run check)" "rc:0 IDLE: finger"
ok "…and so is a script run by a relative path" \
   "$(cd "$TMP" && PATH="$BIN:$PATH" GHDIR="$GHDIR" bash inst/scripts/tick-delta.sh check --instance "$INST" 2>&1 | cut -c1-5)" "IDLE:"
rm -f "${INST:?}/${AB_KB_STAMP:?}"
GIT -C "$INST" checkout -q -- README.md; WITH record

printf 'draft\n' > "$INST/projects/proj-a/tasks/new-draft.md"
ok "an untracked file under projects/ is a DELTA" "$(run check)" "rc:1 DELTA: untra"
rm -f "$INST/projects/proj-a/tasks/new-draft.md"

echo "== untracked files under projects/: fingerprinted per file by path and content =="
DV="$INST/projects/proj-a/deliverables"; mkdir -p "$DV"; printf 'kept\n' > "$DV/kept.md"
printf -- '---\ntype: Task\nkind: build\nstatus: draft\nopen_questions:\n  - "Q1 which way?"\n---\n' > "$INST/projects/proj-a/tasks/t7.md"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm live-shape
printf 'png1\n' > "$DV/shot.png"; mkdir -p "$DV/run-2"; printf 'png2\n' > "$DV/run-2/a.png"
mkdir -p "$INST/$(dirname "$AB_AWAITING")"; printf '## 🔴 Awaiting you\n\n* 🔀 merge example-repo#7\n' > "$INST/$AB_AWAITING"
printf '[%s,%s]\n' "$(row "$SR" working busy)" "$(row "$SP" working busy)" > "$TMP/cllist"; OBS "$SP" record
ok "record fingerprints each untracked file, never the folder" "$(grep -cE '^untracked [0-9a-f]{40} projects/proj-a/deliverables/(shot\.png|run-2/a\.png)$' "$INST/$AB_STATE_DIR")" 2
printf '[%s,%s]\n' "$(row "$SR" working busy)" "$(row "$SP" done idle)" > "$TMP/cllist"
ok "the live shape (standing untracked, merge row, held draft, predecessor swept) is IDLE" "$(OBS "$SN" check 2>&1 | cut -c1-5)" "IDLE:"
ok "…and IDLE again on the next tick"           "$(run check)" "rc:0 IDLE: finger"
printf 'draft\n' > "$INST/projects/proj-a/tasks/new-draft.md"
ok "a new untracked task .md is a DELTA"        "$(run check)" "rc:1 DELTA: untra"
ok "…counted, never named"                      "$(first | grep -c 'new-draft')" 0
rm -f "$INST/projects/proj-a/tasks/new-draft.md"
printf 'png3\n' > "$DV/run-2/b.png"
ok "a second file in an untracked folder is a DELTA" "$(run check)" "rc:1 DELTA: untra"
rm -f "$DV/run-2/b.png"; printf 'png9\n' > "$DV/shot.png"
ok "an untracked file rewritten in place is a DELTA" "$(run check)" "rc:1 DELTA: untra"
printf 'png1\n' > "$DV/shot.png"; rm -f "$DV/run-2/a.png"
ok "a removed untracked file is a DELTA"        "$(run check)" "rc:1 DELTA: untra"
printf 'png2\n' > "$DV/run-2/a.png"
ok "control: the same set restores IDLE"        "$(run check)" "rc:0 IDLE: finger"
printf '  - "Q2 why? --- because"\n' >> "$INST/projects/proj-a/tasks/t7.md"
ok "a tracked file dirty under projects/ is a DELTA" "$(run check)" "rc:1 DELTA: track"
GIT -C "$INST" checkout -q -- projects/proj-a/tasks/t7.md
sed -i.bak 's/^status: draft/status: cancelled/' "$INST/projects/proj-a/tasks/t7.md"; rm -f "$INST/projects/proj-a/tasks/t7.md.bak"
GIT -C "$INST" commit -qam t7-move
ok "a task status change is a DELTA"            "$(rcof)" rc:1
GIT -C "$INST" checkout -q HEAD~1 -- projects && GIT -C "$INST" commit -qm t7-unmove; WITH record
ORIG2="$TMP/origin2.git"; GIT init -q --bare "$ORIG2"; GIT -C "$ORIG2" symbolic-ref HEAD refs/heads/main
GIT -C "$INST" remote add origin "$ORIG2"; GIT -C "$INST" push -q origin HEAD:refs/heads/main 2>/dev/null
GIT clone -q "$ORIG2" "$TMP/other2" 2>/dev/null; GIT -C "$TMP/other2" commit -q --allow-empty -m merge
GIT -C "$TMP/other2" push -q origin HEAD:main 2>/dev/null
ok "a remote HEAD the local HEAD lacks is a DELTA" "$(run check)" "rc:1 DELTA: origi"
GIT -C "$INST" remote remove origin
RAW check >/dev/null; printf 'late\n' > "$DV/late.png"; RAW record
ok "a file landing mid-tick is the next check's DELTA" "$(run check)" "rc:1 DELTA: untra"
WITH record; ok "…and the next full tick's record heals it" "$(run check)" "rc:0 IDLE: finger"
rm -rf "${INST:?}/$AB_TICK_START"; RAW record
ok "a record with no first read and a standing set is unread" "$(grep -cx 'untracked unread' "$INST/$AB_STATE_DIR"):$(run check)" "1:rc:1 DELTA: untra"
ln -s kept.md "$DV/link.png"; printf 'secret\n' > "$DV/locked.png"; chmod 000 "$DV/locked.png"; WITH record
ok "a symlink and an unreadable file are fingerprinted by path" "$(grep -cE '^untracked unhashed projects/proj-a/deliverables/(link|locked)\.png$' "$INST/$AB_STATE_DIR")" 2
ok "…and read IDLE, never exit 2"               "$(run check)" "rc:0 IDLE: finger"
chmod 600 "$DV/locked.png"; rm -rf "$DV" "${INST:?}/$AB_AWAITING"
rm -f "$INST/projects/proj-a/tasks/t7.md"; GIT -C "$INST" add -A projects; GIT -C "$INST" commit -qm rm-live-shape; WITH record

[ -f "$INST/instance.config.json" ] || printf '{}\n' > "$INST/instance.config.json"   # untracked, outside projects/
mkdir -p "$INST/$(dirname "$AB_QUEUE")"; printf '*\n' > "$INST/$(dirname "$AB_QUEUE")/.gitignore"
printf '{"type":"more","id":"webq0001","task":"proj-a/t1","q":"Q1","ts":"2026-01-01T00:00:00Z","from":"x"}\n' > "$INST/$AB_QUEUE"
ok "an unconsumed web board entry is a DELTA"   "$(run check)" "rc:1 DELTA: 1 web"
printf '{"id":"webq0001","verdict":"expired","at":"x"}\n' > "$INST/$AB_QUEUE_LEDGER"
ok "…healed once the ledger holds its id"       "$(run check)" "rc:0 IDLE: finger"
rm -rf "$INST/$(dirname "$AB_QUEUE")"

task "$INST/projects/proj-a/tasks/t1.md" in-progress
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm dispatch
ok "a new in-progress task with no session: is a DELTA (loopd#480)" "$(run check)" "rc:1 DELTA: proje"
WITH record
ok "…repeated against its own record, it defers (D2)" "$(run check)" "rc:0 IDLE: finger"
ok "…and 3600 s on, it is a DELTA naming it again" "$(TICK_DELTA_NOW="$(( $(date +%s) + 3600 ))" WITH check 2>&1 | grep -c 't1.md is in-progress with no live session')" 1
S9=99999999-aaaa-bbbb-cccc-000000000009
printf '#!/usr/bin/env bash\necho %s\n' "'[{\"id\":\"x\",\"sessionId\":\"$S9\",\"state\":\"working\",\"status\":\"busy\",\"pid\":$$}]'" > "$BIN/claude"
chmod +x "$BIN/claude"; printf 'session: %s\n' "$S9" >> "$INST/projects/proj-a/tasks/t1.md"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm session; WITH record
ok "an in-progress task with an unchanged busy session is IDLE" "$(run check)" "rc:0 IDLE: finger"
rm -f "$BIN/claude"
task "$INST/projects/proj-a/tasks/t1.md" ready "" "$T1DEP"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm undo
WITH record; ok "…and clears when nothing is in flight"        "$(run check)" "rc:0 IDLE: finger"

T3="$INST/projects/proj-a/tasks/t3.md"; WT3="$TMP/wt3"; mkdir -p "$WT3"
printf -- '---\ntype: Task\nkind: build\nstatus: done\nworktree: %s\npr: []\n---\n' "$WT3" > "$T3"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm done
WITH record
ok "a done task whose worktree is still on disk is a DELTA"   "$(run check)" "rc:1 DELTA: a don"
ok "…and its digest names step 5"  "$(WITH digest | grep '^steps:' | grep -c 'step-5-reflect-merges.md')" 1
printf '\n# Notes\n\n- worktree retained: dirty tree\n' >> "$T3"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm retained
WITH record; ok "…a 'worktree retained:' note ends the retry"  "$(run check)" "rc:0 IDLE: finger"
GIT -C "$INST" checkout -q HEAD~1 -- "$T3"; GIT -C "$INST" commit -qm unretain
rm -rf "$WT3"
WITH record; ok "…and so does the worktree being gone"        "$(run check)" "rc:0 IDLE: finger"
rm -f "$T3"; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm rm-t3
WITH record

prj 7 OPEN def5678 NONE
ok "a moved PR head is a DELTA"                  "$(run check)" "rc:1 DELTA: the f"
prj 7 MERGED def5678 NONE
ok "…so is a state change"                      "$(run check)" "rc:1 DELTA: the f"
prj 7 OPEN abc1234 CHANGES_REQUESTED
ok "…so is a review decision"                   "$(run check)" "rc:1 DELTA: the f"
prj 7 OPEN abc1234 NONE
ok "…and the original PR facts restore IDLE"    "$(run check)" "rc:0 IDLE: finger"

echo "== a merge the record holds but no tick reflected: never IDLE =="
# Its own task and PR: nothing depends on t9, so its `done` makes nothing dispatchable.
T9="$INST/projects/proj-a/tasks/t9.md"; PR9=https://github.com/example-org/example-repo/pull/9
task "$T9" in-review "$PR9"; prj 9 MERGED aaa9999 NONE
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm t9; WITH record
ok "a recorded MERGED pr on an in-review task is a DELTA" "$(run check)" "rc:1 DELTA: proje"
ok "…naming it unreflected"  "$(WITH check 2>&1 | grep -c "^DELTA: projects/proj-a/tasks/t9.md pr MERGED unreflected")" 1
prj 9 CLOSED aaa9999 NONE; WITH record
ok "…so is a recorded CLOSED one"  "$(WITH check 2>&1 | grep -c 'pr CLOSED unreflected')" 1
held() { # <answer suffix>
  printf -- '---\ntype: Task\nkind: build\nstatus: in-review\npr: ["%s"]\nopen_caveats: ["a caveat"]\nopen_questions:\n  - "Q1: do: check the ✗ criteria of %s, which criteria-owners could not read (x); answer done%s"\n---\n' \
    "$PR9" "$PR9" "$1" > "$T9"; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm held; WITH record
}
prj 9 MERGED aaa9999 NONE; held ""
ok "an open criteria-owners do entry holds it out of the unreflected scan" "$(run check)" "rc:0 IDLE: finger"
held " --- done"
ok "…and its answer makes it unreflected again" "$(WITH check 2>&1 | grep -c 'pr MERGED unreflected')" 1
printf -- '---\ntype: Task\nkind: build\nstatus: in-review\npr: ["%s"]\nopen_questions:\n  - "Q1: do: check the ✗ criteria of %s: 1 name no owner (b); answer done to accept them, or set status: ready by hand to build the next PR, then answer done"\n---\n' \
  "$PR9" "$PR9" > "$T9"; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm ownerless-held; WITH record
ok "an open ownerless-✗ do entry holds it out too" "$(run check)" "rc:0 IDLE: finger"
printf -- '---\ntype: Task\nkind: build\nstatus: in-review\npr: ["%s · slice 1"]\npr_criteria: ["1 · 1", "2 · 2"]\nopen_questions:\n  - "Q1: do: slice 2 of task-071 has no PR, and no tick dispatches an in-review task; answer done"\n---\n' \
  "$PR9" > "$T9"; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm slice-held; WITH record
ok "an open slice-without-a-PR do entry holds it out too" "$(run check)" "rc:0 IDLE: finger"
printf -- '---\ntype: Task\nkind: build\nstatus: in-review\npr: ["%s"]\nopen_caveats: ["a caveat"]\n---\n' "$PR9" > "$T9"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm caveat; WITH record
ok "…and open_caveats alone never holds it (D125)" "$(WITH check 2>&1 | grep -c 'pr MERGED unreflected')" 1
task "$T9" in-review "$PR9"; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm unheld; WITH record
task "$T9" done "$PR9"; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm reflect; WITH record
ok "…and the task reflected done is IDLE"       "$(run check)" "rc:0 IDLE: finger"
printf -- '---\ntype: Task\nkind: build\nstatus: in-review\npr:\n  - %s\n---\n' "$PR9" > "$T9"
prj 9 MERGED aaa9999 NONE; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm block-pr; WITH record
ok "a block-list pr: is read: the digest reports its MERGED PR" \
   "$(WITH digest | grep -c "^pr $PR9 MERGED aaa9999")" 1
ok "…and check calls it unreflected"            "$(WITH check 2>&1 | grep -c 'pr MERGED unreflected')" 1
rm -f "$T9" "$GHDIR/9"; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm rm-t9; WITH record
ok "…and with it gone, IDLE again"              "$(run check)" "rc:0 IDLE: finger"

echo "== review activity the decision never shows: a COMMENTED review, a reviewer's status =="
REV1='{"totalCount":1,"nodes":[{"id":"PRR_one","state":"COMMENTED"}]}'
REV2='{"totalCount":2,"nodes":[{"id":"PRR_two","state":"COMMENTED"}]}'
st() { printf '[{"__typename":"StatusContext","context":"CodeRabbit","state":"%s","description":"%s"}]' "$1" "$2"; }
DONE_ST="$(st SUCCESS 'Review completed')"
prj 7 OPEN abc1234 NONE "$REV1" "$DONE_ST"; WITH record
ok "a recorded review and status are IDLE"      "$(run check)" "rc:0 IDLE: finger"
prj 7 OPEN abc1234 NONE "$REV2" "$DONE_ST"
ok "a new COMMENTED review, decision unchanged, is a DELTA" "$(run check)" "rc:1 DELTA: the f"
prj 7 OPEN abc1234 NONE "$REV1" "$(st SUCCESS 'Review rate limited')"
ok "a SUCCESS status saying 'rate limited' is a DELTA" "$(run check)" "rc:1 DELTA: the f"
prj 7 OPEN abc1234 NONE "$REV1" "$(st SUCCESS 'Review skipped')"
ok "…and so is one saying 'skipped'"            "$(run check)" "rc:1 DELTA: the f"
prj 7 OPEN abc1234 NONE "$REV1" "$DONE_ST"
ok "…and the recorded facts restore IDLE"       "$(run check)" "rc:0 IDLE: finger"
: > "$GHDIR/calls"; run check >/dev/null
ok "the probe makes ONE gh call per open PR"    "$(wc -l < "$GHDIR/calls" | tr -d ' ')" 1
ok "…to the host and repo the pr: URL names"    "$(grep -c '^api graphql --hostname github.com -f o=example-org -f r=example-repo -F n=7$' "$GHDIR/calls")" 1

echo "== a reviewer's issue comment (the rate-limit reply's kind) is a DELTA =="
com() { printf '{"nodes":[{"id":"%s","author":{"login":"%s"}}]}' "$1" "$2"; }
prj 7 OPEN abc1234 NONE "" "" "$(com IC_one coderabbitai)"; WITH record
ok "a recorded latest comment is IDLE"          "$(run check)" "rc:0 IDLE: finger"
ok "…recorded as id and login, never its body"  "$(grep -c ' comments=IC_one:coderabbitai status=' "$INST/$AB_STATE_DIR")" 1
prj 7 OPEN abc1234 NONE "" "" "$(com IC_two coderabbitai)"
ok "a new issue comment, nothing else moved, is a DELTA" "$(run check)" "rc:1 DELTA: the f"
prj 7 OPEN abc1234 NONE "" "" "$(com IC_one coderabbitai)"
ok "…a placeholder created then deleted leaves it IDLE" "$(run check)" "rc:0 IDLE: finger"
prj 7 OPEN abc1234 NONE "" "" "$(com IC_tick cbmono)"; WITH record
ok "a comment posted BEFORE the tick's read is not a DELTA next check" "$(run check)" "rc:0 IDLE: finger"
prj 7 OPEN abc1234 NONE "" "" '{"nodes":[{"author":{"login":"x"}}]}'
ok "a comment with no id makes check exit 2"    "$(run check)" "rc:2 CANNOT ANSWE"
prj 7 OPEN abc1234 NONE; WITH record

echo "== a recorded role session's state, from ONE claude agents listing =="
claude_stub
S1=11111111-aaaa-bbbb-cccc-000000000001; S2=22222222-aaaa-bbbb-cccc-000000000002; S0=00000000-aaaa-bbbb-cccc-000000000000
printf '%s working\n%s working\n%s working\n' "$S1" "$S2" "$S0" > "$CLDIR/states"
printf 'session: %s\n' "$S1" >> "$INST/projects/proj-a/tasks/t2.md"
printf 'session: %s\n' "$S0" >> "$INST/projects/proj-a/tasks/t1.md"
printf -- '---\ntype: Task\nkind: build\nstatus: blocked\nsession: "%s"\r\npr: []\n---\n' "$S2" > "$INST/projects/proj-a/tasks/t4.md"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm sessions
CLW record
ok "a working session on in-review and blocked tasks is recorded" "$(grep -cx "session $S1 working\|session $S2 working" "$INST/$AB_STATE_DIR")" 2
ok "…a ready task's session is not"             "$(grep -c "$S0" "$INST/$AB_STATE_DIR")" 0
: > "$CLDIR/calls"
ok "…and check against it is IDLE"              "$(crun check)" "rc:0 IDLE: finger"
ok "…from ONE claude agents call for two sessions" "$(grep -cx 'agents --json --all' "$CLDIR/calls")" 1
printf '%s done\n%s working\n' "$S1" "$S2" > "$CLDIR/states"
ok "a session going working -> done is a DELTA" "$(crun check)" "rc:1 DELTA: the f"
printf '%s working\n' "$S1" > "$CLDIR/states"
ok "…and one gone from the listing is a DELTA"  "$(crun check)" "rc:1 DELTA: the f"
printf '%s working\n%s working\n' "$S1" "$S2" > "$CLDIR/states"
ok "…the recorded states restore IDLE"          "$(crun check)" "rc:0 IDLE: finger"
before3="$(cat "$INST/$AB_STATE_DIR")"
for bad in fail junk; do
  touch "$CLDIR/$bad"
  ok "an unreadable claude agents ($bad) makes check exit 2" "$(crun check)" "rc:2 CANNOT ANSWE"
  CLW record 2>/dev/null; ok "…and record refuses, record untouched" "$?:$([ "$(cat "$INST/$AB_STATE_DIR")" = "$before3" ] && echo same)" "2:same"
  rm -f "$CLDIR/$bad"
done
for raw in '[1,2]' "[{\"session_id\":\"$S1\",\"state\":\"done\"}]" "[{\"sessionId\":\"$S1\",\"sessionState\":\"done\"}]" \
           "[{\"sessionId\":\"$S2\",\"state\":\"working\"},{\"sessionId\":\"$S1\",\"sessionState\":\"done\"}]"; do
  printf '%s\n' "$raw" > "$CLDIR/raw"
  ok "malformed listing rows ($raw) make check exit 2" "$(crun check)" "rc:2 CANNOT ANSWE"
done
rm -f "$CLDIR/raw"
ok "…and a well-formed listing is IDLE again"   "$(crun check)" "rc:0 IDLE: finger"
touch "$CLDIR/hang"
ok "a claude agents listing past its bound is exit 2" \
   "$(PATH="$BIN:$PATH" CLDIR="$CLDIR" bash "$INST/scripts/agent-sessions.sh" states --timeout 1 "$S1" >/dev/null 2>&1; echo $?)" 2
rm -f "$CLDIR/hang"
NOCL="$TMP/nocl"; mkdir -p "$NOCL"
for t in bash sh git sed grep sort date mv rm diff head cut env tr awk cat dirname basename jq wc gh mktemp mkdir; do
  tp="$(PATH="$BIN:$PATH" command -v "$t" 2>/dev/null)" && ln -s "$tp" "$NOCL/$t"
done
rm -rf "$INST/$AB_TICK_START"; PATH="$NOCL" GHDIR="$GHDIR" "$SH" check --instance "$INST" >/dev/null 2>&1
PATH="$NOCL" GHDIR="$GHDIR" "$SH" record --instance "$INST"
ok "no claude on PATH records one 'sessions unavailable' line" "$(grep -cx 'sessions unavailable' "$INST/$AB_STATE_DIR")" 1
ok "…and keeps the fast path: check is IDLE" \
   "$(PATH="$NOCL" GHDIR="$GHDIR" "$SH" check --instance "$INST" 2>&1 | cut -c1-5)" "IDLE:"
GIT -C "$INST" checkout -q HEAD~1 -- projects; rm -f "$INST/projects/proj-a/tasks/t4.md"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm unsessions
WITH record

echo "== a task step 4 parks is set blocked, and blocked is quiet =="
SG=77777777-aaaa-bbbb-cccc-000000000007; T7="$INST/projects/proj-a/tasks/t7.md"
t7() { printf -- '---\ntype: Task\nkind: build\nstatus: %s\n%spr: []\n---\n' "$1" "${2:+session: $2
}" > "$T7"; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm "t7 $1"; }
why7() { "$@" 2>&1 | sed -n 's#^DELTA: projects/proj-a/tasks/t7.md is in-progress with no live session to watch (\(.*\)).*#\1#p'; }
printf '%s working\n' "$S1" > "$CLDIR/states"
later() { echo $(( $(date +%s) + 3600 )); }
t7 in-progress "$SG"
ok "a new gone line is a DELTA (loopd#480, narrowed by D2)" "$(crun check)" "rc:1 DELTA: proje"
ok "…naming the gone session"                   "$(why7 CLW check)" gone
CLW record
ok "…repeated against its own record, it defers: IDLE" "$(crun check)" "rc:0 IDLE: finger"
ok "…and 3600 s on, it wakes again"             "$(TICK_DELTA_NOW="$(later)" why7 CLW check)" gone
t7 blocked "$SG"; CLW record
ok "…set blocked and re-recorded, check is IDLE" "$(crun check)" "rc:0 IDLE: finger"
t7 in-progress
ok "a new no-session line gives exit 1"         "$(why7 CLW check; echo "rc:${PIPESTATUS[0]}")" "no-session
rc:1"
CLW record
ok "…repeated, it defers: IDLE"                 "$(crun check)" "rc:0 IDLE: finger"
ok "…and 3600 s on, exit 1 again"               "$(TICK_DELTA_NOW="$(later)" why7 CLW check; echo "rc:${PIPESTATUS[0]}")" "no-session
rc:1"
t7 in-progress "$SG"; rm -rf "$INST/$AB_TICK_START"
ok "a new sessions-unavailable line gives exit 1" "$(why7 env PATH="$NOCL" GHDIR="$GHDIR" "$SH" check --instance "$INST"; echo "rc:${PIPESTATUS[0]}")" "sessions-unavailable
rc:1"
PATH="$NOCL" GHDIR="$GHDIR" "$SH" record --instance "$INST" >/dev/null 2>&1
ok "…repeated, it defers: IDLE"                 "$(PATH="$NOCL" GHDIR="$GHDIR" "$SH" check --instance "$INST" 2>&1 | cut -c1-5)" "IDLE:"
ok "…and 3600 s on, exit 1 again"               "$(why7 env TICK_DELTA_NOW="$(later)" PATH="$NOCL" GHDIR="$GHDIR" "$SH" check --instance "$INST"; echo "rc:${PIPESTATUS[0]}")" "sessions-unavailable
rc:1"
rm -f "$T7"; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm unt7
WITH record

echo "== an unreadable new value is no answer: exit 2, and the record is never a match =="
T100="$(jq -nc '{totalCount: 100, nodes: [range(100) | {isResolved: true}]}')"
prj 7 OPEN abc1234 NONE "" "" "" "" "$T100"
ok "100 threads, all fetched, are readable (control)" "$(WITH digest | grep -c '^pr .* threads=0 ')" 1
why() { WITH check 2>&1 | sed -n 's#^CANNOT ANSWER: could not complete the fingerprint: gh PR query for https://github.com/example-org/example-repo/pull/7: ##p' | sed 's/ — run the full tick\.$//'; }
for bad in 'reviews missing|null|'"$DONE_ST"'||no review count' \
           'a counted review with no node|{"totalCount":1,"nodes":[]}|'"$DONE_ST"'||a counted review with no id or state' \
           'a review with no state|{"totalCount":1,"nodes":[{"id":"PRR_one"}]}|'"$DONE_ST"'||a counted review with no id or state' \
           'a status context with no state|'"$REV1"'|[{"__typename":"StatusContext","context":"CodeRabbit","description":"x"}]||a status context with no name or state' \
           'a head with no commit object|'"$REV1"'|null||no head commit object' \
           'reviewThreads missing|'"$REV1"'|'"$DONE_ST"'|null|no review thread count' \
           'a thread with no isResolved|'"$REV1"'|'"$DONE_ST"'|{"totalCount":1,"nodes":[{}]}|a review thread with no isResolved' \
           '101 threads, 100 on the only page|'"$REV1"'|'"$DONE_ST"'|'"$(jq -c '.totalCount = 101' <<<"$T100")"'|101 review threads, 100 read (no next page)'; do
  IFS='|' read -r what revs stat thr want <<<"$bad"
  prj 7 OPEN abc1234 NONE "$revs" "$stat" "" "" "$thr"
  [ "$what" = 'a head with no commit object' ] && sed -i.bak 's/{"commit":{"statusCheckRollup":[^}]*}}}*/{}/' "$GHDIR/7"
  ok "$what makes check exit 2"                 "$(run check)" "rc:2 CANNOT ANSWE"
  ok "…naming the first failed guard"           "$(why)" "$want"
  WITH record 2>/dev/null; ok "…and a tick that never read it records it unread" "$?:$(grep -c '^pr .*/pull/7 unread$' "$INST/$AB_STATE_DIR")" "0:1"
done
prj 7 OPEN abc1234 NONE '{"totalCount":"x"}' "$DONE_ST" "" "" '{"totalCount":"x"}'
ok "two failed guards: the first in order is the one named" "$(why)" "no review count"

echo "== past 100: every page is read, up to the D3 bound of ten =="
ctx() { jq -nc --argjson a "$1" --argjson b "$2" '[range($a; $b) | {__typename: "CheckRun", name: "c\(.)",
  status: (if . == 204 then "IN_PROGRESS" else "COMPLETED" end), conclusion: "SUCCESS", isRequired: true}]'; }
conn() { # <totalCount> <next-cursor|-> <nodes>
  jq -nc --argjson t "$1" --arg c "$2" --argjson n "$3" \
    '{totalCount: $t, pageInfo: {hasNextPage: ($c != "-"), endCursor: (if $c == "-" then null else $c end)}, nodes: $n}'; }
ctxpage() { # <cursor> <totalCount> <next-cursor|-> <nodes>
  jq -nc --argjson x "$(conn "$2" "$3" "$4")" \
    '{data: {repository: {pullRequest: {headRefOid: "abc1234", commits: {nodes: [{commit: {statusCheckRollup: {contexts: $x}}}]}}}}}' > "$GHDIR/7.$1"; }
thrpage() { # <cursor> <totalCount> <next-cursor|-> <nodes>
  jq -nc --argjson x "$(conn "$2" "$3" "$4")" '{data: {repository: {pullRequest: {headRefOid: "abc1234", reviewThreads: $x}}}}' > "$GHDIR/7.$1"; }
paged() { # <contexts totalCount> <threads-json> — page 1 of 205 (or more) contexts, cursor p2
  prj 7 OPEN abc1234 NONE "$REV1" "$(ctx 0 100)" "" "" "$2"
  jq -c --argjson x "$(conn "$1" p2 "$(ctx 0 100)")" '.data.repository.pullRequest.commits.nodes[0].commit.statusCheckRollup.contexts = $x' \
    "$GHDIR/7" > "$GHDIR/7.t" && mv "$GHDIR/7.t" "$GHDIR/7"; }
rm -f "$GHDIR"/7.*
paged 205 "$NOREV"; ctxpage p2 205 p3 "$(ctx 100 200)"; ctxpage p3 205 - "$(ctx 200 205)"
: > "$GHDIR/calls"; out="$(WITH digest 2>&1)"; rc=$?
ok "205 status contexts, three pages: digest exit 0" "$rc" 0
ok "…every context is in the status line" "$(grep '^pr .*/pull/7 ' <<<"$out" | grep -o '\["c[0-9]*"' | sort -u | wc -l | tr -d ' ')" 205
ok "…the required pending count is taken over every page" "$(awk '$1 ~ /pull\/7$/ { print $NF }' "$INST/$AB_TICK_START/heads")" 1
ok "…in three gh calls" "$(wc -l < "$GHDIR/calls" | tr -d ' ')" 3
OPEN1='{"isResolved":false}'
paged 205 "$(conn 101 t2 "$(jq -c '.nodes' <<<"$T100")")"
ctxpage p2 205 p3 "$(ctx 100 200)"; ctxpage p3 205 - "$(ctx 200 205)"; thrpage t2 101 - "[$OPEN1]"
ok "101 review threads, two pages: the open one on page 2 is counted" "$(WITH digest 2>&1 | grep -c '^pr .*/pull/7 .* threads=1 ')" 1
rm -f "$GHDIR/7.p3"
ok "page 3 failing: exit 2" "$(run check)" "rc:2 CANNOT ANSWE"
ok "…naming the count read, the total and why" "$(why)" "205 status contexts at the head, 200 read (page 3 unreadable)"
paged 205 "$NOREV"; jq -c '.data.repository.pullRequest.headRefOid = "def5678"' <<<"$(cat "$GHDIR/7.p2")" > "$GHDIR/7.p2.t" && mv "$GHDIR/7.p2.t" "$GHDIR/7.p2"
ok "a page read at another head is unreadable" "$(why)" "205 status contexts at the head, 100 read (page 2 unreadable)"
paged 1001 "$NOREV"; for i in 2 3 4 5 6 7 8 9 10; do ctxpage "p$i" 1001 "p$((i + 1))" "$(ctx 0 100)"; done
ok "1001 contexts, an eleventh page owed: exit 2 at the bound" "$(run check)" "rc:2 CANNOT ANSWE"
ok "…naming it" "$(why)" "1001 status contexts at the head, 1000 read (page bound 10 reached)"
rm -f "$GHDIR"/7.*
prj 7 OPEN abc1234 NONE "$REV1" "$(ctx 0 99)" "" "" "$T100"
: > "$GHDIR/calls"; WITH digest >/dev/null 2>&1
ok "guard: under 100 contexts and threads, one gh call per digest" "$(wc -l < "$GHDIR/calls" | tr -d ' ')" 1
prj 7 OPEN abc1234 NONE
ok "…which no readable answer matches: DELTA"   "$(run check)" "rc:1 DELTA: the f"
WITH record

touch "$INST/$AB_AWAITING"
ok "a touched AWAITING.md (queue re-enable) is a DELTA" "$(run check)" "rc:1 DELTA: the f"
rm -f "$INST/$AB_AWAITING"

# rm + a stamp that recreates AWAITING.md must not read IDLE: the fingerprint only records
# that the queue exists, so the stamp drops the record and the next tick runs in full.
# The first stamp seeds tracked files (a DELTA of its own), so it is committed first and
# the second stamp's recreation is the only thing that moves.
R="$TMP/restamp"; rm -rf "$R"; cp -R "$INST" "$R"
bash "$(dirname "$SRC")/init-bundle.sh" "$R" >/dev/null 2>&1
GIT -C "$R" add -A >/dev/null 2>&1; GIT -C "$R" commit -qm stamped >/dev/null 2>&1
INST="$R" WITH record >/dev/null 2>&1
ok "a recorded, present queue is IDLE (precondition)" "$(INST="$R" run check)" "rc:0 IDLE: finger"
rm -f "$R/$AB_AWAITING"
bash "$(dirname "$SRC")/init-bundle.sh" "$R" >/dev/null 2>&1
ok "rm + a stamp that recreates AWAITING.md is NOT IDLE" \
   "$([ -f "$R/$AB_AWAITING" ] && echo recreated) $(INST="$R" run check)" "recreated rc:2 CANNOT ANSWE"


echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
