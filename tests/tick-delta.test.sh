#!/usr/bin/env bash
#
# tick-delta.test.sh — the idle-tick fast-path probe: `plugin/scripts/tick-delta.sh`.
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

REPO="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$(dirname "$0")/../plugin/scripts/bundle-paths.sh"

SRC="$REPO/plugin/scripts/tick-delta.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tickdelta.XXXXXX")" || {
  echo "tick-delta.test: mktemp -d failed under TMPDIR=${TMPDIR:-/tmp} — create that directory first." >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

GIT() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git \
          -c user.email=t@example.com -c user.name=Test -c commit.gpgsign=false \
          -c core.hooksPath=/dev/null "$@"; }

# ------------------------------------------------------------------- the fixture
INST="$TMP/inst"
mkdir -p "$INST/projects/proj-a/tasks" "$INST/scripts"
cp "$SRC" "$INST/scripts/tick-delta.sh"; chmod +x "$INST/scripts/tick-delta.sh"
# tick-delta.sh sources its sibling resolver (ai-bridge-v3/task-031), so the staged copy
# has to carry it too — and since task-024 the digest also reads its sibling
# `fold-answers.sh` and the `../tick-steps` directory, both of which it REFUSES to guess
# around. A stage missing either is a stage that no longer resembles an install.
cp "$(dirname "$SRC")/bundle-paths.sh" "$INST/scripts/bundle-paths.sh"
cp "$(dirname "$SRC")/fold-answers.sh" "$INST/scripts/fold-answers.sh"
cp "$(dirname "$SRC")/web-queue.sh" "$INST/scripts/web-queue.sh"
cp "$(dirname "$SRC")/agent-sessions.sh" "$(dirname "$SRC")"/*.py "$INST/scripts/"; cp -R "$(dirname "$SRC")/lib" "$INST/scripts/lib"
for f in dispatchable-ready.sh resolve-max-agents.sh resolve-config.sh close-delay.sh papercuts.sh kb-sweep-due.sh core-shim.sh forge-pr.sh forge-cache.sh owner-gate.sh task-owner.sh; do cp "$(dirname "$SRC")/$f" "$INST/scripts/$f"; done
# The two gates log each call to $GATELOG, so the cost order can be asserted.
GATELOG="$TMP/gates"; export GATELOG; : > "$GATELOG"
for g in task-owner project-paused; do
  cp "$(dirname "$SRC")/$g.sh" "$INST/scripts/$g.real.sh"
  printf '#!/usr/bin/env bash\necho "%s $*" >> "$GATELOG"\nexec bash "$(dirname "$0")/%s.real.sh" "$@"\n' "$g" "$g" > "$INST/scripts/$g.sh"
done
cp -R "$REPO/plugin/tick-steps" "$INST/tick-steps"
SH="$INST/scripts/tick-delta.sh"

# Delimited frontmatter, not just the keys: the digest reads `open_questions` through
# fold-answers.sh's parser, which refuses a document it cannot bound.
task() { # <file> <status> [pr-url] [depends_on]
  { printf -- '---\ntype: Task\nkind: build\nstatus: %s\n' "$2"
    [ -n "${3:-}" ] && printf 'pr: ["%s"]\n' "$3" || printf 'pr: []\n'
    [ -n "${4:-}" ] && printf 'depends_on: [ %s ]\n' "$4"
    printf -- '---\n'
  } > "$1"
}
printf -- '---\ntype: Project\nstatus: active\nautonomy: gated\n---\n' > "$INST/projects/proj-a/project.md"
# t1 is `ready` but NOT dispatchable — it depends on the in-review t2 — so every IDLE below
# holds because the dependency gate stops it, before task-owner.sh or project-paused.sh
# (which answer 2 in this SCHEMA-less fixture, and 2 counts as dispatchable) are asked.
T1DEP=/projects/proj-a/tasks/t2.md
task "$INST/projects/proj-a/tasks/t1.md" ready "" "$T1DEP"
task "$INST/projects/proj-a/tasks/t2.md" in-review "https://github.com/example-org/example-repo/pull/7"
# The real instance gitignores the fingerprint (install.sh's guard block); without this,
# `git add -A` below would COMMIT .tick-state and every later record would dirty the tree.
printf '/%s\n' "$AB_STATE_DIR" > "$INST/.gitignore"
GIT -C "$INST" init -q
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm init

# The gh stub: `gh api graphql ... -F n=<n> ... --jq <filter>` runs the script's OWN filter
# over the canned GraphQL answer in $GHDIR/<n>, or fails when $GHDIR/<n>.fail exists. A
# page request `-f c=<cursor>` is answered from $GHDIR/<n>.<cursor>. Each call's leading
# arguments are logged to $GHDIR/calls.
command -v jq >/dev/null 2>&1 || { echo "tick-delta.test: jq is required to run the stub's --jq" >&2; exit 2; }
GHDIR="$TMP/gh"; mkdir -p "$GHDIR"
BIN="$TMP/bin"; mkdir -p "$BIN"
cat > "$BIN/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "${*:1:10}" >> "$GHDIR/calls"
n=""; filter="."
while [ $# -gt 0 ]; do
  case "$1" in
    -F) case "$2" in n=*) n="${2#n=}" ;; esac; shift 2 ;;
    -f) case "$2" in c=*) n="$n.${2#c=}" ;; esac; shift 2 ;;
    --jq) filter="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[ -e "$GHDIR/$n.fail" ] && exit 1
[ -f "$GHDIR/$n" ] || exit 1
jq -r "$filter" "$GHDIR/$n"
EOS
chmod +x "$BIN/gh"
NOREV='{"totalCount":0,"nodes":[]}'; NOCOM='{"nodes":[]}'
prj() { # <n> <state> <head> <decision|NONE> [reviews-json] [rollup-nodes-json] [comments-json] [mergeStateStatus] [reviewThreads-json]
  local dec=null roll=null; [ "$4" = NONE ] || dec="\"$4\""
  [ -n "${6:-}" ] && roll="{\"contexts\":{\"totalCount\":$(jq length <<<"$6"),\"nodes\":$6}}"
  printf '{"data":{"repository":{"pullRequest":{"state":"%s","headRefOid":"%s","reviewDecision":%s,"mergeable":"MERGEABLE","mergeStateStatus":"%s","reviewThreads":%s,"reviews":%s,"comments":%s,"commits":{"nodes":[{"commit":{"statusCheckRollup":%s}}]}}}}}\n' \
    "$2" "$3" "$dec" "${8:-CLEAN}" "${9:-$NOREV}" "${5:-$NOREV}" "${7:-$NOCOM}" "$roll" > "$GHDIR/$1"
}
prj 7 OPEN abc1234 NONE
# A bare `record` here stands for a whole tick: its first read (a digest), then the record.
# RAW runs exactly the one command, for the fixtures about what lands between the two.
TD() {
  [ "$*" = record ] && { rm -rf "$INST/$AB_TICK_START"; "$SH" digest --instance "$INST" >/dev/null 2>&1; }
  "$SH" "$@" --instance "$INST"
}
WITH() { PATH="$BIN:$PATH" GHDIR="$GHDIR" TD "$@"; }
RAW() { PATH="$BIN:$PATH" GHDIR="$GHDIR" "$SH" "$@" --instance "$INST"; }

run() { # <check|record> -> "rc:<n> first-line"
  local out rc
  out="$(WITH "$1" 2>&1)"; rc=$?
  printf 'rc:%s %s' "$rc" "$(head -1 <<<"$out" | cut -c1-12)"
}

echo "== no record yet: doubt resolves to the full tick, never to IDLE =="
ok "check before any record is exit 2"          "$(run check)" "rc:2 CANNOT ANSWE"
WITH record; ok "record writes the state file"  "$([ -f "$INST/$AB_STATE_DIR" ] && echo yes || echo no)" yes

echo "== the idle direction: only a byte-for-byte match says IDLE =="
ok "record then check is IDLE (exit 0)"          "$(run check)" "rc:0 IDLE: finger"
ok "…and idle twice in a row stays idle"        "$(run check)" "rc:0 IDLE: finger"

echo "== every delta class flips it — and healing each restores IDLE =="
GIT -C "$INST" commit -q --allow-empty -m tick
ok "a new bundle commit is a DELTA"              "$(run check)" "rc:1 DELTA: the f"
WITH record; ok "…healed by re-record"          "$(run check)" "rc:0 IDLE: finger"

printf 'edited\n' >> "$INST/projects/proj-a/tasks/t1.md"
ok "a dirty tracked file is a DELTA"             "$(run check)" "rc:1 DELTA: track"
GIT -C "$INST" checkout -q -- .
ok "…healed by a clean tree"                    "$(run check)" "rc:0 IDLE: finger"

echo "== a dirty tree that has not moved since the record is idle; any move is a DELTA =="
printf 'readme\n' > "$INST/README.md"; printf 'v1\n' > "$INST/VERSION.txt"; printf 'old\n' > "$INST/old.txt"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm extras; WITH record
first() { local out; out="$(WITH check 2>&1)"; printf '%s\n' "${out%%$'\n'*}"; }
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

echo "== dirt under projects/ stays an immediate DELTA, whatever the record holds =="
printf 'answer\n' >> "$INST/projects/proj-a/tasks/t1.md"; WITH record
ok "a recorded dirty path under projects/ is still a DELTA" "$(run check)" "rc:1 DELTA: track"
ok "…keeping the literal text and naming the path" \
   "$(first | grep -c '^DELTA: tracked files are dirty under projects/ (projects/proj-a/tasks/t1.md)')" 1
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
WITH record
ok "an in-progress task with no session: is a DELTA against its own record" "$(run check)" "rc:1 DELTA: proje"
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
# The `claude` stub answers from $CLDIR/states (`<sessionId> <state>` lines); `fail` makes it
# exit 1, `junk` print non-JSON, `raw` print its own contents, `hang` outlive the bound. Each call is logged to $CLDIR/calls.
CLDIR="$TMP/claude"; mkdir -p "$CLDIR"; export LIVEPID=$$
cat > "$BIN/claude" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CLDIR/calls"
[ -e "$CLDIR/fail" ] && exit 1
[ -e "$CLDIR/junk" ] && { echo 'not json'; exit 0; }
[ -e "$CLDIR/raw" ] && { cat "$CLDIR/raw"; exit 0; }
[ -e "$CLDIR/hang" ] && exec sleep 30
awk 'BEGIN{printf "["} {printf "%s{\"id\":\"x%d\",\"sessionId\":\"%s\",\"state\":\"%s\",\"pid\":%d}", (NR>1?",":""), NR, $1, $2, ENVIRON["LIVEPID"]} END{print "]"}' "$CLDIR/states"
EOS
chmod +x "$BIN/claude"
S1=11111111-aaaa-bbbb-cccc-000000000001; S2=22222222-aaaa-bbbb-cccc-000000000002; S0=00000000-aaaa-bbbb-cccc-000000000000
printf '%s working\n%s working\n%s working\n' "$S1" "$S2" "$S0" > "$CLDIR/states"
printf 'session: %s\n' "$S1" >> "$INST/projects/proj-a/tasks/t2.md"
printf 'session: %s\n' "$S0" >> "$INST/projects/proj-a/tasks/t1.md"
printf -- '---\ntype: Task\nkind: build\nstatus: blocked\nsession: "%s"\r\npr: []\n---\n' "$S2" > "$INST/projects/proj-a/tasks/t4.md"
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm sessions
CLW() { PATH="$BIN:$PATH" GHDIR="$GHDIR" CLDIR="$CLDIR" TD "$@"; }
crun() { local out rc; out="$(CLW "$1" 2>&1)"; rc=$?; printf 'rc:%s %s' "$rc" "$(head -1 <<<"$out" | cut -c1-12)"; }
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
t7 in-progress "$SG"; CLW record
ok "an in-progress task whose session is gone is a DELTA" "$(crun check)" "rc:1 DELTA: proje"
ok "…naming the gone session"                   "$(why7 CLW check)" gone
t7 blocked "$SG"; CLW record
ok "…set blocked and re-recorded, check is IDLE" "$(crun check)" "rc:0 IDLE: finger"
t7 in-progress; CLW record
ok "no-session still gives exit 1"              "$(why7 CLW check; echo "rc:${PIPESTATUS[0]}")" "no-session
rc:1"
t7 in-progress "$SG"
rm -rf "$INST/$AB_TICK_START"; PATH="$NOCL" GHDIR="$GHDIR" "$SH" record --instance "$INST" >/dev/null 2>&1
ok "sessions-unavailable still gives exit 1"    "$(why7 env PATH="$NOCL" GHDIR="$GHDIR" "$SH" check --instance "$INST"; echo "rc:${PIPESTATUS[0]}")" "sessions-unavailable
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

echo "== a poisoned fingerprint is no answer at all — and its record is never a match =="
touch "$GHDIR/7.fail"
ok "an unreadable PR makes check exit 2"         "$(run check)" "rc:2 CANNOT ANSWE"
WITH record 2>/dev/null
ok "…and the tick that could not read it records it unread" "$(grep -c '^pr .*/pull/7 unread$' "$INST/$AB_STATE_DIR")" 1
rm -f "$GHDIR/7.fail"
ok "…so the next check is a DELTA, never IDLE"  "$(run check)" "rc:1 DELTA: the f"
WITH record

echo "== a thread resolved with no new head, and what lands between a tick's read and its record =="
THR1='{"totalCount":1,"nodes":[{"isResolved":false}]}'; THR0='{"totalCount":1,"nodes":[{"isResolved":true}]}'
prj 7 OPEN abc1234 NONE "" "" "" "" "$THR1"; WITH record
ok "a recorded open thread is IDLE"             "$(run check)" "rc:0 IDLE: finger"
ok "…recorded as a count"                       "$(grep -c '^pr .* OPEN abc1234 NONE merge=MERGEABLE/CLEAN threads=1 ' "$INST/$AB_STATE_DIR")" 1
prj 7 OPEN abc1234 NONE "" "" "" "" "$THR0"
ok "the thread resolved, same head and decision, is a DELTA" "$(run check)" "rc:1 DELTA: the f"
ok "…naming the count that moved"               "$(WITH check | grep -c '^  now: *pr .* threads=0 ')" 1
WITH record; ok "…healed by the next tick's record" "$(run check)" "rc:0 IDLE: finger"

prj 7 OPEN abc1234 NONE "" "" "" "" "$THR1"; WITH record
RAW check >/dev/null
prj 7 OPEN abc1234 NONE "" "" "" "" "$THR0"
: > "$GHDIR/calls"; RAW record
ok "record makes no gh call"                    "$(wc -l < "$GHDIR/calls" | tr -d ' ')" 0
ok "…and baselines what the tick read, not the host now" "$(grep -c '^pr .* threads=1 ' "$INST/$AB_STATE_DIR")" 1
ok "a thread resolved after check, before record, is the next DELTA" "$(run check)" "rc:1 DELTA: the f"
RAW record
ok "…and that tick's record heals it: IDLE, not DELTA forever" "$(run check)" "rc:0 IDLE: finger"
prj 7 OPEN abc1234 NONE "" "" "" "" "$THR1"
RAW digest >/dev/null; RAW record
ok "a later read in one tick never replaces its first" "$(grep -c '^pr .* threads=0 ' "$INST/$AB_STATE_DIR")" 1
prj 7 OPEN abc1234 NONE; WITH record
ok "…and a record with no read of its own is unread, never a host read" \
   "$(: > "$GHDIR/calls"; RAW record; grep -c '^pr .*/pull/7 unread$' "$INST/$AB_STATE_DIR"):$(wc -l < "$GHDIR/calls" | tr -d ' ')" "1:0"
ok "the start-of-tick read ignores itself"      "$(cat "$INST/$AB_TICK_START/.gitignore")" '*'
WITH record

# HERMETIC: a bin dir holding every tool the script needs and NOTHING else — a bare
# system PATH could still carry a real gh (and would let this test touch the network).
NOGH="$TMP/nogh"; mkdir -p "$NOGH"
for t in bash sh git sed grep sort date mv rm diff head cut env; do
  tp="$(command -v "$t" 2>/dev/null)" && ln -s "$tp" "$NOGH/$t"
done
ok "no gh on PATH is exit 2, never IDLE"         "$(PATH="$NOGH" "$SH" check --instance "$INST" >/dev/null 2>&1; echo "rc:$? ")" "rc:2 "

# In `check`, an unreadable tracked file trips the dirty branch first (git reports it
# modified) — fail-closed either way. The load-bearing path is RECORD, which has no dirty
# pre-check: a record built over the unreadable file would be the hole a later check
# "matches".
chmod 000 "$INST/projects/proj-a/tasks/t1.md"
before2="$(cat "$INST/$AB_STATE_DIR")"
WITH record 2>/dev/null; rc2=$?
ok "record over an unreadable task file refuses (exit 2)"       "$rc2" 2
ok "…leaving the record untouched"              "$([ "$(cat "$INST/$AB_STATE_DIR")" = "$before2" ] && echo yes || echo no)" yes
chmod 644 "$INST/projects/proj-a/tasks/t1.md"
ok "…and readable again restores IDLE"          "$(run check)" "rc:0 IDLE: finger"

echo "== the digest: the same walk, enriched, for the tick that must orient =="
D="$(WITH digest)"; drc=$?
ok "digest exits 0 and prints the enumeration"   "$drc" 0
ok "…a project line with status and autonomy"   "$(printf '%s\n' "$D" | grep -c 'project proj-a status=active autonomy=gated')" 1
ok "…a task line with the orienting fields"     "$(printf '%s\n' "$D" | grep -c 'tasks/t2.md status=in-review kind=build assignee=- deps=0 q=0 crit=no wt=no')" 1
ok "…and the PR facts fetched once"             "$(printf '%s\n' "$D" | grep -c 'pr https://github.com/example-org/example-repo/pull/7 OPEN abc1234 NONE')" 1

mkdir -p "$INST/projects/done-proj/tasks"
printf 'type: Project\nstatus: done\n' > "$INST/projects/done-proj/project.md"
task "$INST/projects/done-proj/tasks/old.md" done
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm done-proj
ok "a done project is skipped at its frontmatter in the digest" \
   "$(WITH digest | grep -c 'done-proj/tasks')" 0
ok "…and in the probe walk too"                 "$(WITH record; grep -c 'done-proj/tasks' "$INST/$AB_STATE_DIR")" 0
ok "…while its project line still shows in the digest" "$(WITH digest | grep -c 'project done-proj status=done')" 1

echo "== a paused project is still walked: in-flight work and its PRs stay monitored =="
# tick-delta.sh is deliberately untouched by the pause gate: it skips `done` alone, so an
# agent running inside a paused project and a PR finishing there both still reach the tick.
mkdir -p "$INST/projects/held/tasks"
printf -- '---\ntype: Project\nstatus: paused\n---\n' > "$INST/projects/held/project.md"
printf -- '---\ntype: Task\nkind: build\nstatus: in-progress\nsession: s-1\npr: []\n---\n' \
  > "$INST/projects/held/tasks/run.md"
task "$INST/projects/held/tasks/rev.md" in-review "https://github.com/example-org/example-repo/pull/8"
prj 8 OPEN fed4321 NONE
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm held
D="$(CLW digest)"
ok "the paused project is enumerated"            "$(printf '%s\n' "$D" | grep -c '^project held status=paused')" 1
ok "…its in-progress task, status unchanged"     "$(printf '%s\n' "$D" | grep -c 'held/tasks/run.md status=in-progress')" 1
ok "…its in-review task, status unchanged"       "$(printf '%s\n' "$D" | grep -c 'held/tasks/rev.md status=in-review')" 1
ok "…and the digest calls its gone session unmonitored" "$(printf '%s\n' "$D" | grep -cx 'unmonitored projects/held/tasks/run.md gone')" 1
ok "…and its PR is still read from the host"     "$(printf '%s\n' "$D" | grep -c 'pr https://github.com/example-org/example-repo/pull/8 OPEN fed4321 NONE')" 1
CLW record
ok "check is DELTA, never IDLE, while an agent runs in a paused project" "$(crun check)" "rc:1 DELTA: proje"
rm -rf "$INST/projects/held" "$GHDIR/8"; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm unheld
WITH record

mkdir -p "$INST/projects/broken/tasks"
task "$INST/projects/broken/tasks/orphan.md" ready
ok "a tasks/ dir with no project.md poisons the walk (exit 2, not a silent hole)" \
   "$(WITH digest >/dev/null 2>&1; echo $?)" 2
rm -rf "$INST/projects/broken"; GIT -C "$INST" checkout -q -- . 2>/dev/null

echo "== the digest counts list ELEMENTS, and a one-line list ends on its own line =="
# A sed range /A/,/B/ never tests B on A's line, so `key: [ ]` used to run on to the NEXT
# `]`. The fixture keeps a real task's key ORDER, because the order decided the wrong number.
QD="$INST/projects/proj-q/tasks"; mkdir -p "$QD"
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$INST/projects/proj-q/project.md"
cat > "$QD/empty.md" <<'EOF'
---
type: Task
title: "an empty-list fixture"
kind: build
status: ready
assignee: software-engineer
depends_on: [ ]
acceptance_criteria: [ "one", "two" ]
open_questions: [ ]
answered_questions: [ "2026-01-01T00:00:00Z by example-user-007 · Q1: which? --- this one" ]
worktree: /tmp/wt
branch: b
pr: [ "https://github.com/example-org/example-repo/pull/9" ]
open_caveats: [ ]
---
EOF
cat > "$QD/filled.md" <<'EOF'
---
type: Task
status: ready
depends_on: [ task-006 ]
acceptance_criteria: [ "x" ]
open_questions: [ "Q1: a comma, and a ] inside quotes?", "Q2: b" ]
worktree: /tmp/wt
pr: [ ]
---
EOF
cat > "$QD/multi.md" <<'EOF'
---
type: Task
status: ready
depends_on:
  - task-001
  - task-002
open_questions: [
  "Q1: one",
  "Q2: two",
  "Q3: three"
]
acceptance_criteria: [ "x" ]
---
EOF
cat > "$QD/prose.md" <<'EOF'
---
type: Task
status: ready
open_questions: [ ]
---

A body line carrying the delimiter --- which is prose, not an answer.
EOF
GIT -C "$INST" add -A && GIT -C "$INST" commit -qm counts
D="$(WITH digest)"
ok 'an empty one-line list counts 0, in a real task'"'"'s key order' \
   "$(printf '%s\n' "$D" | grep -c 'proj-q/tasks/empty.md .* deps=0 q=0 crit=yes wt=yes$')" 1
ok 'a filled one-line list counts its elements (1 dep, 2 quoted questions)' \
   "$(printf '%s\n' "$D" | grep -c 'proj-q/tasks/filled.md .* deps=1 q=2 crit=yes wt=yes$')" 1
ok '...and a list across several lines still counts its elements' \
   "$(printf '%s\n' "$D" | grep -c 'proj-q/tasks/multi.md .* deps=2 q=3 crit=yes wt=no$')" 1
ok 'an empty open_questions with --- in the body and a later list does not name step 2' \
   "$(printf '%s\n' "$D" | grep '^steps:' | grep -c 'step-2')" 0
ok '...while the steps line keeps its shape' \
   "$(printf '%s\n' "$D" | grep -c '^steps: .*step-3-dispatch.md')" 1
rm -rf "$INST/projects/proj-q"; GIT -C "$INST" add -A && GIT -C "$INST" commit -qm uncounts

echo "== owed work the fingerprint cannot see: a dispatchable ready task, an untriaged critique =="
# Both sit unchanged in the fingerprint, so `check` short-circuits on them. The fixture is
# a stamped instance here — SCHEMA.md present — so the pause and owner gates answer 0 or 1.
printf '/instance.config.local.json\n/%s\n' "$AB_SCHEMA" >> "$INST/.gitignore"
mkdir -p "$INST/$AB_DIR" "$INST/projects/proj-d/tasks"; printf 'stub\n' > "$INST/$AB_SCHEMA"
printf '{}\n' > "$INST/instance.config.json"
DP="$INST/projects/proj-d/project.md"; D1="$INST/projects/proj-d/tasks/d1.md"
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$DP"
printf -- '---\ntype: Task\nstatus: done\npr: []\n---\n' > "$INST/projects/proj-d/tasks/d0.md"
d1() { printf -- '---\ntype: Task\n%bstatus: ready\npr: []\n---\n' "${1:-}" > "$D1"; }
: > "$CLDIR/states"; rm -f "$CLDIR/raw" "$CLDIR/fail" "$CLDIR/junk"
cr() { GIT -C "$INST" add -A && GIT -C "$INST" commit -qm "$1" && CLW record; }
crun1() { local out rc; out="$(CLW check 2>&1)"; rc=$?; printf 'rc:%s %s' "$rc" "$(head -1 <<<"$out")"; }
DREADY_MSG="rc:1 DELTA: projects/proj-d/tasks/d1.md is ready to dispatch (0 of 4 agents in flight) — step 3 owes it."

d1 "kind: build\n"; cr dispatchable
ok "a dispatchable ready task, fingerprint unchanged, is a DELTA naming it" "$(crun1)" "$DREADY_MSG"
d1; cr no-kind
ok "…and so is one with no kind (build by default)" "$(crun1)" "$DREADY_MSG"
d1 'depends_on: [ d0 ]\n'; cr bare-id
ok "…and one whose bare-id depends_on is done" "$(crun1)" "$DREADY_MSG"
sed -i.bak 's/^status: done/status: cancelled/' "$INST/projects/proj-d/tasks/d0.md"; rm -f "$INST/projects/proj-d/tasks/d0.md.bak"; cr cancelled-dep
ok "…or cancelled (terminal, as step 3 reads it)" "$(crun1)" "$DREADY_MSG"
ok "…while record wrote no owed-work line: every line is a fingerprint key" \
   "$(grep -v '^#' "$INST/$AB_STATE_DIR" | grep -cvE '^(recorded:|self:|dirty|head|queue|snapshot|task|unmonitored|pr|session|sessions|due|checkpoint|reclaim|close-due)( |$)')" 0

: > "$GATELOG"; : > "$CLDIR/calls"
for c in "unmet depends_on|depends_on: [ /projects/proj-a/tasks/t2.md ]\n" \
         "unresolvable depends_on|depends_on: [ /projects/proj-d/tasks/nope.md ]\n" \
         "unresolvable bare id|depends_on:\n  - task-006\n" \
         "non-empty open_questions|open_questions: [ \"Q1: which?\" ]\n" \
         "kind: research|kind: research\n"; do
  d1 "${c#*|}"; cr "${c%%|*}"
  ok "${c%%|*} stays IDLE" "$(crun check)" "rc:0 IDLE: finger"
done
ok "…and the file gates forked neither task-owner.sh nor project-paused.sh for it" "$(grep -cE '^project-paused |tasks/d1\.md' "$GATELOG" | tr -d ' ')" 0
ok "…nor the claude agents listing"         "$(grep -c 'agents' "$CLDIR/calls")" 0

d1; cr reset
printf '{"ownerGithubUser":"example-user-007"}\n' > "$INST/instance.config.local.json"
d1 'owner: example-user-008\n'; cr owner
ok "another human's ready task (task-owner.sh exit 1) stays IDLE" "$(crun check)" "rc:0 IDLE: finger"
ok "…and that fork is one the gate log names by task" "$(grep -c '^task-owner .*tasks/d1\.md' "$GATELOG" | tr -d ' ' | sed 's/^[1-9][0-9]*$/yes/')" yes
printf '{"ownerGithubUser":"bad--name"}\n' > "$INST/instance.config.local.json"
ok "…but task-owner.sh exit 2 is a DELTA, never IDLE" "$(crun check)" "rc:1 DELTA: proje"
rm -f "$INST/instance.config.local.json"; d1; cr unowned
printf -- '---\ntype: Project\nstatus: paused\n---\n' > "$DP"; cr paused
ok "a paused project's ready task (project-paused.sh exit 1) stays IDLE" "$(crun check)" "rc:0 IDLE: finger"
rm -f "$INST/$AB_SCHEMA"
ok "…but project-paused.sh exit 2 (no SCHEMA.md) is a DELTA" "$(crun check)" "rc:1 DELTA: proje"
printf 'stub\n' > "$INST/$AB_SCHEMA"
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$DP"; cr active

echo "== the cap is counted as step 3 counts it: sessions, through resolve-max-agents.sh =="
SC=33333333-aaaa-bbbb-cccc-000000000003
printf -- '---\ntype: Task\nkind: build\nstatus: in-review\nsession: %s\npr: []\n---\n' "$SC" > "$INST/projects/proj-d/tasks/d9.md"
printf '%s working\n' "$SC" > "$CLDIR/states"
printf '{"maxAgentsInFlight": 1}\n' > "$INST/instance.config.local.json"; cr at-cap
at_cap="$(grep -v '^recorded:' "$INST/$AB_STATE_DIR")"
ok "at the cap (1 of 1 in flight) a dispatchable task stays IDLE" "$(crun check)" "rc:0 IDLE: finger"
printf '{"maxAgentsInFlight": 2}\n' > "$INST/instance.config.local.json"
ok "…and under it (1 of 2) it is a DELTA" "$(crun1)" "rc:1 DELTA: projects/proj-d/tasks/d1.md is ready to dispatch (1 of 2 agents in flight) — step 3 owes it."
CLW record
ok "…while record writes the same state either side of the cap" \
   "$([ "$(grep -v '^recorded:' "$INST/$AB_STATE_DIR")" = "$at_cap" ] && echo same)" same
rm -f "$INST/instance.config.local.json" "$INST/projects/proj-d/tasks/d9.md"; cr no-d9
touch "$CLDIR/fail"
ok "an unreadable session listing is a DELTA, never a full cap" "$(crun1)" "rc:1 DELTA: projects/proj-d/tasks/d1.md is ready and in-flight is unknown — unknown is not a full cap."
rm -f "$CLDIR/fail"
d1 'depends_on: [ /projects/proj-a/tasks/t2.md ]\n'; cr blocked-again

echo "== a draft whose approach critique awaits triage =="
D2="$INST/projects/proj-d/tasks/d2.md"
# Criteria filled: a critiqued draft was refined first, or it would be `refine owed` instead.
# Its design drawn and critiqued: with every draft refined and none, it would be `design owed`.
printf -- '---\ntype: Project\nstatus: active\nadvisor_notes: [ "2026-10-25T15:00:00Z · advisor: project critique — no concerns · saw: " ]\n---\n' > "$DP"
: > "$INST/projects/proj-d/design.md"
d2() { { printf -- '---\ntype: Task\nstatus: draft\nacceptance_criteria: [ "x" ]\nadvisor_notes: [ %s ]\n---\n\n# Notes\n\n' "$1"; printf '%b' "${2:-}"; } > "$D2"; }
d2 '"2026-10-25T15:45:00Z · a concern?"'; cr critique
ok "a concern with no triage line is a DELTA naming the draft" "$(crun1)" "rc:1 DELTA: projects/proj-d/tasks/d2.md has an untriaged approach critique — step 2 owes it a triage."
d2 '"2026-10-25T15:45:00Z · a concern?"' '* 2026-10-25T15:00:00Z triage: an older one\n'; cr old-triage
ok "…and so is one dated after the newest triage line" "$(crun check)" "rc:1 DELTA: proje"
d2 '"2026-10-25T15:45:00Z · a concern?"' '* 2026-10-25T16:16:00Z triage: folded\n'; cr triaged
ok "a later triage line makes it IDLE" "$(crun check)" "rc:0 IDLE: finger"
d2 '"2026-10-25T15:45:00Z · advisor: approach critique — no concerns"'; cr receipt
ok "the no-concerns receipt alone is IDLE" "$(crun check)" "rc:0 IDLE: finger"
d2 '"2026-10-25T15:45:00Z · does \"2026-01-01T00:00:00Z · advisor: approach critique — no concerns\" hold?"'; cr quotes-receipt
ok "…but a concern that quotes the receipt is a DELTA" "$(crun check)" "rc:1 DELTA: proje"
sed -i.bak 's/^status: draft/status: done/' "$D2"; rm -f "$D2.bak"; d2x="$(cat "$D2")"
printf '%s\n' "$d2x" | sed 's/no concerns/a concern?/' > "$D2"; cr done-keeps-notes
ok "advisor_notes kept through done are never read" "$(crun check)" "rc:0 IDLE: finger"
printf -- '---\ntype: Project\nstatus: done\n---\n' > "$DP"; d1
ok "a ready task in a done project is not dispatchable (the walk skips it too)" \
   "$(bash "$INST/scripts/dispatchable-ready.sh" --instance "$INST" | grep -c proj-d)" 0
rm -rf "${INST:?}/projects/proj-d" "${INST:?}/$AB_SCHEMA"; cr unproj-d

echo "== record --idle: the idle tick's one line, written to the ledger by the script =="
IDL="$TMP/idle"; mkdir -p "$IDL/$AB_DIR"; printf '# Log\n' > "$IDL/$AB_LEDGER"
printf 'session: x\nclaimant: tick-1\n' > "$IDL/$AB_LOCK"
idle_rc="$(cd "$IDL" && "$SRC" record --idle --tick-id tick-1 --swept $'stopped a\nstopped b' >/dev/null 2>&1; echo $?)"
ok "record --idle, run from the bundle root, exits 0" "$idle_rc" 0
ok "…the line lands in $AB_LEDGER, swept text on one line" \
   "$(grep -cE '^\* TICK [0-9T:Z-]+ by [^ ]+ idle — fingerprint unchanged \(tick-delta\) · tick-1 · swept: stopped a stopped b$' "$IDL/$AB_LEDGER")" 1
ok "…and no root log.md exists"                  "$([ -e "$IDL/log.md" ] && echo yes || echo no)" no
ok "…nor a fingerprint"                          "$([ -e "$IDL/$AB_STATE_DIR" ] && echo yes || echo no)" no
ok "a second line for the same id is refused (1)" "$("$SRC" record --idle --instance "$IDL" --tick-id tick-1 >/dev/null 2>&1; echo $?)" 1
ok "--swept without --idle is usage (3)"          "$("$SRC" record --instance "$IDL" --swept x >/dev/null 2>&1; echo $?)" 3
ok "--idle with --close is usage (3)"             "$("$SRC" record --instance "$IDL" --idle --close x >/dev/null 2>&1; echo $?)" 3
cp "$IDL/$AB_LEDGER" "$TMP/idle.before"
refused() { "$SRC" record --idle --instance "$IDL" "$@" >/dev/null 2>&1; echo "$?:$(cmp -s "$IDL/$AB_LEDGER" "$TMP/idle.before" && echo same || echo changed)"; }
printf 'session: x\nclaimant: tick-2\n' > "$IDL/$AB_LOCK"
ok "swept text carrying ' close: ' is refused, ledger untouched" "$(refused --tick-id tick-2 --swept 'stopped a · close: tick-9 done')" 1:same
ok "…and so is an embedded '* TICK'"            "$(refused --tick-id tick-2 --swept 'x * TICK 2026 by me open: y')" 1:same
ok "a home path in swept text is refused"         "$(refused --tick-id tick-2 --swept "read $HOME/x")" 1:same
ok "…and /Users/, /home/, \$HOME and bare ~"     "$(refused --swept 'a /Users/b'):$(refused --swept 'a /home/b'):$(refused --swept 'a $HOME'):$(refused --swept 'a ~ b')" 1:same:1:same:1:same:1:same
ok "an id with ledger punctuation is usage (3)"   "$(refused --tick-id 'tick-2·x')" 3:same
ok "--tick-id that is not the lock's claimant is refused" "$(refused --tick-id tick-3)" 1:same
rm -f "$IDL/$AB_LOCK"
ok "…and so is any --tick-id with no lock"       "$(refused --tick-id tick-2)" 1:same
FC="$TMP/forge"; mkdir -p "$FC/$AB_DIR"; printf '* TICK 2026-09-01T00:00:00Z by me open: go\n' > "$FC/$AB_LEDGER"
for bad in 'tick-20261113T084450Z-d9ad ended' 'x idle — fingerprint unchanged (tick-delta) · y' 'x open: y' 'x close: y' 'x * TICK y'; do
  ok "a --close summary forging grammar is refused: ${bad:0:22}…" "$("$SRC" record --instance "$FC" --close "$bad" >/dev/null 2>&1; echo $?):$(grep -c 'close:' "$FC/$AB_LEDGER")" 1:0
done
mkdir -p "$TMP/noledger"
ok "no ledger ⇒ exit 2, never a new file"         "$("$SRC" record --idle --instance "$TMP/noledger" >/dev/null 2>&1; echo $?):$(ls "$TMP/noledger" "$TMP/noledger/$AB_DIR" | grep -c 'log.md')" 2:0
ok "…nor a .loopd/ or a shard"                   "$("$SRC" ledger-target --instance "$TMP/noledger" >/dev/null 2>&1; echo $?):$(ls -A "$TMP/noledger" | wc -l | tr -d ' ')" 2:0

echo "== the write target: the flat ledger while it exists, else the month's shard (D9) =="
SH1="$TMP/shard1"; mkdir -p "$SH1/$AB_DIR"; printf '# Log\n' > "$SH1/$AB_LEDGER"
ok "ledger-target names the flat ledger while it exists" "$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z "$SRC" ledger-target --instance "$SH1")" "$AB_LEDGER"
ok "record --idle appends there and says so" "$("$SRC" record --idle --instance "$SH1" | sed 's/^idle: [^ ]* //'):$(grep -c 'idle — fingerprint' "$SH1/$AB_LEDGER"):$([ -d "$SH1/$AB_LEDGER_DIR" ] && echo dir || echo nodir)" "— commit $AB_LEDGER:1:nodir"
rm "$SH1/$AB_LEDGER"
ok "no flat ledger: ledger-target creates the month's shard bare" \
   "$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z "$SRC" ledger-target --instance "$SH1"):$(wc -c < "$SH1/$AB_LEDGER_DIR/2026-12.md" | tr -d ' ')" "$AB_LEDGER_DIR/2026-12.md:0"
NOWM="$AB_LEDGER_DIR/$(date -u +%Y-%m).md"
ok "record --idle writes this month's shard, and names it" "$("$SRC" record --idle --instance "$SH1" | sed 's/^idle: [^ ]* //'):$(grep -c 'idle — fingerprint' "$SH1/$NOWM")" "— commit $NOWM:1"
ok "…never re-creating the flat ledger" "$([ -e "$SH1/$AB_LEDGER" ] && echo yes || echo no)" no
printf '* TICK 2026-11-30T23:00:00Z by me idle — fingerprint unchanged (tick-delta) · tick-9\n' > "$SH1/$AB_LEDGER_DIR/2026-11.md"
printf 'session: x\nclaimant: tick-9\n' > "$SH1/$AB_LOCK"; cp -R "$SH1/$AB_LEDGER_DIR" "$TMP/shard1.before"
ok "the idle guard reads last month's shard: no double write" \
   "$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z "$SRC" record --idle --instance "$SH1" --tick-id tick-9 >/dev/null 2>&1; echo $?):$(diff -r "$SH1/$AB_LEDGER_DIR" "$TMP/shard1.before" >/dev/null && echo same || echo changed)" 1:same

echo "== record --close: beside its open line, in whichever file holds it (D3) =="
SH2="$TMP/shard2"; mkdir -p "$SH2/$AB_LEDGER_DIR"
printf '* TICK 2026-11-20T08:00:00Z by me open: a full tick\n* TICK 2026-11-20T08:00:00Z by me close: done\n* TICK 2026-11-30T23:59:00Z by me open: go\n* TICK 2026-11-30T23:59:30Z by me idle — fingerprint unchanged (tick-delta)\n' > "$SH2/$AB_LEDGER_DIR/2026-11.md"
printf '# Awaiting\n' > "$SH2/$AB_AWAITING"; touch -t 202611010000 "$SH2/$AB_AWAITING"
out="$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z "$SRC" record --instance "$SH2" --close "closed after the month turned")"
ok "a close at 2026-12-01 finds the 2026-11 open line, and names that shard" "$out" "closed: 2026-11-30T23:59:00Z — commit $AB_LEDGER_DIR/2026-11.md"
ok "…the close sits right after its open line" \
   "$(awk '/open: go/{o=NR} /close: closed after/{c=NR} END{print c-o}' "$SH2/$AB_LEDGER_DIR/2026-11.md")" 1
ok "…no current-month shard, no flat ledger" "$(ls "$SH2/$AB_LEDGER_DIR"):$([ -e "$SH2/$AB_LEDGER" ] && echo yes || echo no)" "2026-11.md:no"
ok "…and the previous full tick was found in last month's shard" \
   "$(grep -c 'close: closed after the month turned; awaiting not rendered by 2026-11-20T08:00:00Z' "$SH2/$AB_LEDGER_DIR/2026-11.md")" 1
printf '* TICK 2026-11-30T23:50:00Z by me open: one\n' >> "$SH2/$AB_LEDGER_DIR/2026-11.md"
printf '* TICK 2026-12-01T00:00:01Z by me open: two\n' > "$SH2/$AB_LEDGER_DIR/2026-12.md"
cp -R "$SH2/$AB_LEDGER_DIR" "$TMP/shard2.before"
ok "two open entries across the window are AMBIGUOUS, nothing written" \
   "$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z "$SRC" record --instance "$SH2" --close x 2>&1 | grep -c 'more than one open'):$(diff -r "$SH2/$AB_LEDGER_DIR" "$TMP/shard2.before" >/dev/null && echo same || echo changed)" 1:same
ok "…--tick picks the one in the current shard" \
   "$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z "$SRC" record --instance "$SH2" --close x --tick 2026-12-01T00:00:01Z)" "closed: 2026-12-01T00:00:01Z — commit $AB_LEDGER_DIR/2026-12.md"
ok "…inserted right after its open line in that shard, the other untouched" \
   "$(awk '/open: two/{o=NR} /close: x/{c=NR} END{print c-o}' "$SH2/$AB_LEDGER_DIR/2026-12.md"):$(diff -q "$SH2/$AB_LEDGER_DIR/2026-11.md" "$TMP/shard2.before/2026-11.md" >/dev/null && echo same || echo changed)" 1:same
ok "…while two months on the old one is out of the window" \
   "$(TICK_LEDGER_NOW=2027-01-15 "$SRC" record --instance "$SH2" --close x --tick 2026-11-30T23:50:00Z >/dev/null 2>&1; echo $?)" 1

echo "== no merge driver: two clones appending to one month's shard conflict as on the flat file =="
parity() { # <flat|shard|first> -> the rebase's exit code and whether a rebase was left in progress
  local o="$TMP/par-$1" rc
  GIT init -q --bare "$o.git"; GIT clone -q "$o.git" "$o-a" 2>/dev/null
  mkdir -p "$o-a/$AB_DIR"; printf '# Log\n' > "$o-a/$AB_DIR/keep"
  case "$1" in flat) printf '# Log\n' > "$o-a/$AB_LEDGER" ;; shard) mkdir -p "$o-a/$AB_LEDGER_DIR"; printf '* TICK x\n' > "$o-a/$AB_LEDGER_DIR/$(date -u +%Y-%m).md" ;; esac
  GIT -C "$o-a" add -A; GIT -C "$o-a" commit -qm init; GIT -C "$o-a" push -q origin HEAD:main 2>/dev/null
  GIT clone -q -b main "$o.git" "$o-b" 2>/dev/null
  for c in a b; do
    "$SRC" record --idle --instance "$o-$c" --swept "clone $c" >/dev/null 2>&1
    GIT -C "$o-$c" add -A; GIT -C "$o-$c" commit -qm "idle $c"
  done
  GIT -C "$o-a" push -q origin HEAD:main 2>/dev/null
  GIT -C "$o-b" pull -q --rebase origin main >/dev/null 2>&1; rc=$?
  printf '%s:%s' "$rc" "$([ -d "$o-b/.git/rebase-merge" ] || [ -d "$o-b/.git/rebase-apply" ] && echo stopped || echo clean)"
}
FLATP="$(parity flat)"
ok "two appends to the flat ledger: the rebase stops on a conflict" "$FLATP" 1:stopped
ok "…two appends to one shard: the same stop"                       "$(parity shard)" "$FLATP"
ok "…two clones each creating the month's first shard: the same stop" "$(parity first)" "$FLATP"

echo "== closeAfterDays: a close coming due with time alone moves the fingerprint =="
CD="$TMP/closedue"; mkdir -p "$CD/projects/fin/tasks" "$CD/projects/run/tasks" "$CD/$AB_DIR"
printf '{ "org": "demo" }\n' > "$CD/instance.config.json"; printf '/%s/\n' "$AB_DIR" > "$CD/.gitignore"
for pj in fin run; do printf -- '---\ntype: Project\nstatus: active\n---\n' > "$CD/projects/$pj/project.md"; done
task "$CD/projects/run/tasks/t1.md" blocked
task "$CD/projects/fin/tasks/t1.md" in-review
GIT -C "$CD" init -q; GIT -C "$CD" add -A; GIT_COMMITTER_DATE='2026-11-01T12:00:00Z' GIT -C "$CD" commit -qm a
task "$CD/projects/fin/tasks/t1.md" done; GIT -C "$CD" add -A; GIT_COMMITTER_DATE='2026-11-10T12:00:00Z' GIT -C "$CD" commit -qm b
cdr() { CHECKPOINT_TODAY="$1" "$SRC" "$2" --instance "$CD" 2>"$TMP/cd.err"; }
ok "check's fingerprint carries close-due with no AWAITING.md, even when empty" \
   "$(CHECKPOINT_TODAY=2026-11-12 "$SRC" record --instance "$CD" >/dev/null 2>&1; grep -c '^close-due$' "$CD/$AB_STATE_DIR")" 1
ok "…so a record without the line (an upgrade) is a DELTA" \
   "$(sed -i.bak '/^close-due/d' "$CD/$AB_STATE_DIR"; cdr 2026-11-12 check >/dev/null; echo $?)" 1
cdr 2026-11-12 record >/dev/null
ok "inside the delay: IDLE"                        "$(cdr 2026-11-14 check | cut -c1-5)" IDLE:
ok "the day it ends: DELTA naming the project"     "$(cdr 2026-11-15 check | grep -c '^  now:  close-due projects/fin/project.md$')" 1
ok "the digest: one close due line, for fin only"  "$(cdr 2026-11-15 digest | grep '^close due ')" "close due projects/fin/project.md"
ok "…and step 6 named only then"                   "$(cdr 2026-11-14 digest | grep '^steps:' | grep -c step-6):$(cdr 2026-11-15 digest | grep '^steps:' | grep -c step-6)" 0:1
mkdir -p "$TMP/cdbroken"; cp -R "$REPO/plugin/scripts/." "$TMP/cdbroken/"; cp -R "$REPO/plugin/tick-steps" "$TMP/tick-steps"
printf '#!/usr/bin/env bash\necho boom >&2; exit 3\n' > "$TMP/cdbroken/close-delay.sh"
CHECKPOINT_TODAY=2026-11-12 bash "$TMP/cdbroken/tick-delta.sh" digest --instance "$CD" > "$TMP/cd.out" 2>"$TMP/cd.err"; rc=$?
ok "a failing helper: exit 0, the project counted due" "$rc:$(grep -c '^close due projects/fin/project.md$' "$TMP/cd.out")" 0:1
ok "…and a named cause on stderr"                  "$(grep -c 'close-delay.sh failed for projects/fin: boom' "$TMP/cd.err")" 1

echo "== replay: a held bundle idles, and each real change still runs the full tick =="
# A stamped instance: a paused build project owing an unlaunched critique, a PR on an in-review
# task of a second project (merge mark `human`), an unanswered `do` hand-off, unmoved dirt.
H="$TMP/held"; HG="$TMP/heldgh"; HC="$TMP/heldcl"; HP=projects/held/project.md
mkdir -p "$H/$AB_MERGE_HOLDS" "$H/projects/held/tasks" "$H/projects/live/tasks" "$HG" "$HC"; : > "$HC/states"
printf 'stub\n' > "$H/$AB_SCHEMA"; printf '{}\n' > "$H/instance.config.json"; printf 'notes\n' > "$H/README.md"
printf '/%s\n/%s\n' "$AB_STATE_DIR" "$AB_SCHEMA" > "$H/.gitignore"
hp() { printf -- '---\ntype: Project\nkind: build\nstatus: %s\n%b---\n\n# Notes\n' "$1" "${2:-}" > "$H/$HP"; }
hd() { # <slug>: a design.md mapping two tasks, one done and one blocked
  mkdir -p "$H/projects/$1/tasks"
  printf -- '---\ntype: Design\ntasks:\n  - "api → task-001"\n  - "store → task-002"\n---\n' > "$H/projects/$1/design.md"
  task "$H/projects/$1/tasks/task-001.md" "done"; task "$H/projects/$1/tasks/task-002.md" blocked
}
ht() { printf -- '---\ntype: Task\nkind: build\nstatus: in-review\npr: ["https://github.com/example-org/example-repo/pull/7"]\nopen_questions:\n  - "Q2: do: rotate the staging key, hand-off 0a1b2c3d-4e5f6a7b%s"\n---\n\n# Notes\n\n* 2026-11-30T23:00:00Z needs handed off %s · hand-off 0a1b2c3d-4e5f6a7b · Q2\n' \
         "${1:-}" "$S1" > "$H/projects/live/tasks/task-001.md"; }
hp paused; hd held; ht
printf -- '---\ntype: Project\nkind: build\nstatus: active\n---\n' > "$H/projects/live/project.md"
printf '*\n' > "$H/$AB_MERGE_HOLDS/.gitignore"
printf 'abc1234\t2\thuman\texample-org/example-repo\t7\tits push trigger cannot be read\n' > "$H/$AB_MERGE_HOLDS/example-org_example-repo_7"
GIT -C "$H" init -q; GIT -C "$H" add -A; GIT -C "$H" commit -qm held
GIT init -q --bare "$TMP/held.git"; GIT -C "$TMP/held.git" symbolic-ref HEAD refs/heads/main
GIT -C "$H" remote add origin "$TMP/held.git"; GIT -C "$H" push -q origin HEAD:refs/heads/main 2>/dev/null
printf 'local edit\n' >> "$H/README.md"
HOK='[{"__typename":"CheckRun","name":"suite","status":"COMPLETED","conclusion":"SUCCESS"}]'
hpr() { GHDIR="$HG" prj 7 "${1:-OPEN}" "${2:-abc1234}" NONE "${3:-}" "${4:-$HOK}"; }
HW() { PATH="$BIN:$PATH" GHDIR="$HG" CLDIR="$HC" "$SRC" "$@" --instance "$H"; }
htick() { rm -rf "$H/$AB_TICK_START"; HW digest >/dev/null 2>&1; HW record; }
hrun() { local out rc; out="$(HW check 2>&1)"; rc=$?; printf 'rc:%s %s' "$rc" "$(head -1 <<<"$out")"; }
hcommit() { GIT -C "$H" add -A projects && GIT -C "$H" commit -qm "$1" && htick; }
hidle() { hrun | cut -c1-10; }
UNL() { printf 'rc:1 DELTA: projects/%s/project.md has a design.md task no project critique saw — step 2 owes one.' "$1"; }
MOVED="rc:1 DELTA: the fingerprint moved —"
hpr
ok "the first check has no record: exit 2"           "$(hrun | cut -c1-4)" "rc:2"
HW record
ok "check, record, check: the second check is IDLE"  "$(hidle)" "rc:0 IDLE:"
ok "…and stays IDLE on the next identical tick"     "$(hidle)" "rc:0 IDLE:"
ok "…with no critique owed line in the digest"      "$(HW digest 2>/dev/null | grep -c '^critique owed')" 0

hpr OPEN def5678
ok "a new PR head is a DELTA"                        "$(hrun)" "$MOVED"
hpr OPEN abc1234 "$REV1"
ok "a new review is a DELTA"                         "$(hrun)" "$MOVED"
hpr OPEN abc1234 "" '[{"__typename":"CheckRun","name":"suite","status":"COMPLETED","conclusion":"FAILURE"}]'
ok "a changed required-check result is a DELTA"      "$(hrun)" "$MOVED"
hpr MERGED
ok "a merge is a DELTA"                              "$(hrun)" "$MOVED"
hpr
ok "…and the unchanged PR is IDLE again"            "$(hidle)" "rc:0 IDLE:"
ht ' --- rotated'
ok "an answered hand-off is a DELTA before its commit" "$(hrun | cut -c1-10)" "rc:1 DELTA"
GIT -C "$H" add -A projects && GIT -C "$H" commit -qm answered
ok "…and after it"                                  "$(hrun)" "$MOVED"
ht; hcommit unanswered
ok "…and the unanswered one is IDLE again"          "$(hidle)" "rc:0 IDLE:"

hd open; printf -- '---\ntype: Project\nkind: build\nstatus: active\n---\n' > "$H/projects/open/project.md"; hcommit never-paused
ok "a critique owed on a never-paused project is its DELTA line" "$(hrun)" "$(UNL open)"
rm -rf "$H/projects/open"; hcommit rm-open
ok "…and without that project: IDLE"                "$(hidle)" "rc:0 IDLE:"
hp active; hcommit un-paused
ok "the paused project un-paused, recorded: its critique owed line" "$(hrun)" "$(UNL held)"
hp paused; hcommit re-paused
mv "$H/$AB_SCHEMA" "$TMP/held.schema"
ok "a pause that cannot be read (exit 2) defers nothing" "$(hrun)" "$(UNL held)"
mv "$TMP/held.schema" "$H/$AB_SCHEMA"
ok "…and read again it is IDLE"                     "$(hidle)" "rc:0 IDLE:"
HNR='2026-11-17T10:00:00Z · advisor: project critique — not run (error) · saw: task-001 task-002'
hp paused "advisor_notes:\n  - \"$HNR\"\n"; hcommit not-run
ok "a paused project's lone not-run receipt is deferred too" "$(hidle)" "rc:0 IDLE:"
hp active "advisor_notes:\n  - \"$HNR\"\n"; hcommit not-run-active
ok "…and un-paused its re-dispatch is owed"         "$(hrun)" "rc:1 DELTA: $HP project critique not run — re-dispatch owed"
hp paused "advisor_notes:\n  - \"2026-11-17T10:00:00Z · do 001 and 002 conflict? · saw: task-001 task-002\"\n"; hcommit untriaged
ok "a paused project's untriaged critique stays a DELTA" "$(hrun)" "rc:1 DELTA: $HP has an untriaged project critique — step 2 owes it a triage."

echo "== the steps line: step 3 for what it can act on, step 4 for what moved since the record =="
G="$TMP/gate"; GG="$TMP/gategh"; GC="$TMP/gatecl"; GT="$G/projects/g/tasks"; GU=https://github.com/example-org/example-repo/pull/3
mkdir -p "$GT" "$G/$AB_MERGE_HOLDS" "$GG" "$GC"; : > "$GC/states"
printf 'stub\n' > "$G/$AB_SCHEMA"; printf '/%s/\n/%s\n/%s\n' "$AB_DIR" "$AB_STATE_DIR" "$AB_SCHEMA" > "$G/.gitignore"
printf '{ "reviewers": { "example-org/example-repo": { "login": "dave-bot", "trigger": "@dave-bot review" } } }\n' > "$G/instance.config.json"
printf -- '---\ntype: Project\nkind: build\nstatus: active\n---\n' > "$G/projects/g/project.md"
gtask() { printf -- '---\ntype: Task\n%bstatus: %s\npr: [%s]\n---\n%b' "$3" "$2" "${4:+\"$4\"}" "${5:-}" > "$GT/$1.md"; }
gtask t in-review "kind: build\n" "$GU"
GIT -C "$G" init -q && GIT -C "$G" add -A && GIT -C "$G" commit -qm init
E0="$(jq -n '"2026-12-05T10:00:00Z" | fromdateiso8601')"; GNOW="$E0"
gpr() { GHDIR="$GG" prj 3 OPEN "${1:-abc1234}" NONE "" "" '{"nodes":[{"id":"C1","author":{"login":"alice","__typename":"User"},"body":"x","createdAt":"2026-12-05T10:00:00Z"}]}'; }
gpr
GW() { PATH="$BIN:$PATH" GHDIR="$GG" CLDIR="$GC" TICK_DELTA_NOW="$GNOW" "$SRC" "$@" --instance "$G"; }
gc() { GIT -C "$G" add -A && GIT -C "$G" commit -qm "$1" >/dev/null; }
gdig() { rm -rf "$G/$AB_TICK_START"; GW digest 2>/dev/null; }
gtick() { gdig >/dev/null; GW record >/dev/null 2>&1; }
gs() { gdig | grep '^steps:' | grep -c "step-$1"; }

gr() { gtask r ready "$1"; gc "$2"; gs 3; }
ok "step 3: a research ready task does not name it"         "$(gr 'kind: research\n' research)" 0
ok "…nor a dependency-blocked one"                          "$(gr 'kind: build\ndepends_on: [ t ]\n' dep)" 0
ok "…a dispatchable one does"                               "$(gr 'kind: build\n' dispatchable)" 1
REF='Q1: dispatch refused: the classifier. The host denied this tick permission to spawn an agent. Remedy: x. Cleared by the next spawn that succeeds.'
ok "…and one held only by a dispatch refused: entry"        "$(gr "kind: build\nopen_questions: [ \"$REF\" ]\n" refused)" 1
ok "…and one whose open questions are all answered"         "$(gr 'kind: build\nopen_questions: [ "Q1: which? --- this one" ]\n' answered)" 1
ok "…but not one with an unanswered question beside them"   "$(gr "kind: build\nopen_questions: [ \"$REF\", \"Q2: which?\" ]\n" mixed)" 0
ok "…nor a research task held by a dispatch refused: entry" "$(gr "kind: research\nopen_questions: [ \"$REF\" ]\n" research-refused)" 0
gtask r ready 'kind: build\n'; gc dispatchable-again
mkdir -p "$TMP/gbroken"; cp -R "$REPO/plugin/scripts/." "$TMP/gbroken/"; cp -R "$REPO/plugin/tick-steps" "$TMP/tick-steps" 2>/dev/null
printf '#!/usr/bin/env bash\nexit 2\n' > "$TMP/gbroken/dispatchable-ready.sh"
rm -rf "$G/$AB_TICK_START"
gbr="$(PATH="$BIN:$PATH" GHDIR="$GG" CLDIR="$GC" bash "$TMP/gbroken/tick-delta.sh" digest --instance "$G" 2>/dev/null)"; rc=$?
ok "dispatchable-ready.sh exit 2 fails the digest, never an empty step 3" "$rc:$(grep -c '^steps:' <<<"$gbr")" 2:0
rm -f "$GT/r.md"; gc no-ready

rm -f "$G/$AB_STATE_DIR"
ok "step 4: no record owes it"                              "$(gs 4)" 1
gtick
ok "…an unchanged PR does not"                              "$(gs 4)" 0
gpr def5678
ok "…a moved PR does"                                       "$(gs 4)" 1
gpr; sed -i.bak "s|^pr $GU .*|pr $GU unread|" "$G/$AB_STATE_DIR"
ok "…a pr unread line in the record does"                   "$(gs 4)" 1
sed -i.bak "/^pr /d" "$G/$AB_STATE_DIR"
ok "…a PR URL the record lacks does"                        "$(gs 4)" 1
: > "$G/$AB_STATE_DIR"
ok "…an empty record does"                                  "$(gs 4)" 1
gtick; GNOW=$((E0 + 61 * 60))
ok "…a wait-expired crossing since the record does"         "$(gs 4)" 1
gtick
ok "…and once recorded, the same wait-expired line does not" "$(gdig | grep -c '^wait-expired '):$(gs 4)" 1:0
printf 'abc1234\t2\thold\texample-org/example-repo\t3\tits run is pending\n' > "$G/$AB_MERGE_HOLDS/example-org_example-repo_3"
ok "…a non-human merge hold on its PR does"                 "$(gs 4)" 1
printf 'abc1234\t2\thuman\texample-org/example-repo\t3\tits run is pending\n' > "$G/$AB_MERGE_HOLDS/example-org_example-repo_3"
ok "…a human one does not"                                  "$(gs 4)" 0
rm -f "$G/$AB_MERGE_HOLDS/example-org_example-repo_3"

echo "== step4-hold.sh marks: check wakes on a live, due one, and owes4 owes step 4 for it =="
S4D="$G/$AB_STEP4_HOLDS"; mkdir -p "$S4D"; GE="projects/g/tasks/t.md@0a1b2c3d-4e5f6a7b"
s4() { printf '%s\t%s\t%s\t1\t%s\n' "$1" "$2" "$3" "${4:-live}" > "$S4D/$1_$(printf '%s' "$2" | tr -c 'A-Za-z0-9._-' '_')"; }
s4n() { GW check 2>&1 | grep -c "^DELTA: step4-hold.sh marks a $1 hold on $2 — step 4 retries it.$"; }
gtick
for k in unread quota evidence; do
  key='example-org/example-repo#3'; [ "$k" = evidence ] && key="$GE"
  rm -f "$S4D"/*; s4 "$k" "$key" $((GNOW - 1))
  ok "$k: a live, due mark -> its DELTA"                    "$(s4n "$k" "$key")" 1
  ok "…and owes4 owes step 4"                              "$(gs 4)" 1
  s4 "$k" "$key" $((GNOW + 60))
  ok "$k: before its not-before time -> no DELTA"           "$(s4n "$k" "$key")" 0
  ok "…and no step 4"                                      "$(gs 4)" 0
  s4 "$k" "$key" $((GNOW - 1)) human
  ok "$k: at the bound (human) -> no DELTA"                 "$(s4n "$k" "$key")" 0
  s4 "$k" "$key" $((GNOW - 1)); bash "$REPO/plugin/scripts/step4-hold.sh" clear "$k" "$key" --instance "$G"
  ok "$k: a cleared hold -> no DELTA"                       "$(s4n "$k" "$key")" 0
done
s4 quota 'example-org/example-repo#3' $((GNOW - 1))
GHDIR="$GG" prj 3 MERGED abc1234 NONE "" "" '{"nodes":[]}'
ok "a mark for a merged PR -> no DELTA"                    "$(s4n quota 'example-org/example-repo#3')" 0
gpr; rm -f "$S4D"/*
s4 quota 'example-org/other-repo#9' $((GNOW - 1)); s4 evidence "projects/g/tasks/gone.md@0a1b2c3d-4e5f6a7b" $((GNOW - 1))
ok "marks on no in-flight task: no DELTA"                  "$(GW check 2>&1 | grep -c '^DELTA: step4-hold.sh')" 0
ok "…and check deletes them"                               "$(ls "$S4D" | wc -l | tr -d ' ')" 0
s4 unread 'example-org/example-repo#3' $((GNOW - 1))
ok "a bad TICK_DELTA_NOW with a mark -> exit 2"            "$(TICK_DELTA_NOW=x PATH="$BIN:$PATH" GHDIR="$GG" CLDIR="$GC" "$SRC" check --instance "$G" >/dev/null 2>&1; echo $?)" 2
rm -f "$S4D"/*

SG=44444444-aaaa-bbbb-cccc-000000000004
gs4() { printf '%s %s\n' "$SG" "$1" > "$GC/states"; gtask t "$2" "kind: build\nsession: $SG\n" "$GU" "${3:-}"; gc "$1-$2"; gtick; gs 4; }
ok "…an in-review task's working session, unchanged, does not" "$(gs4 working in-review)" 0
ok "…its blocked session does, even once recorded"          "$(gs4 blocked in-review)" 1
ok "…and so on a blocked task"                              "$(gs4 blocked blocked)" 1
ok "…a blocked task's stopped session, unchanged, does not"  "$(gs4 stopped blocked)" 0
ok "…unless its newest note is a stalled stop"              "$(gs4 stopped blocked "\n# Notes\n\n* 2026-12-05T10:00:00Z stalled stop $SG · pr head still abc1234\n")" 1
ok "…or a woke naming its session"                          "$(gs4 stopped in-review "\n# Notes\n\n* 2026-12-05T10:00:00Z stalled stop $SG · x\n* 2026-12-05T11:00:00Z woke $SG\n")" 1
ok "an in-progress task's working session does not"         "$(gs4 working in-progress)" 0
ok "…its blocked session does"                              "$(gs4 blocked in-progress)" 1
ok "…and so does its done one"                              "$(gs4 done in-progress)" 1

echo "== an answered hand-off owes step 4 its round, folded or not, until a tagged note delivers it =="
SH4=55555555-aaaa-bbbb-cccc-000000000005; SR=66666666-aaaa-bbbb-cccc-000000000006; HID=0a1b2c3d-4e5f6a7b
HQ="Q2: do: rotate the staging key, hand-off $HID"; HA="2026-12-05T10:30:00Z by example-user-007 · $HQ --- rotated"
RO="DELTA: resume owed projects/g/tasks/t.md — an answered hand-off; step 4 owes its round."
hof() { # <status> <answered entry> <open entry> [notes after the hand-off] [role, `-` none] [session]
  local role="${5:-software-engineer}" dl=""
  [ "$role" = - ] || dl="* DISPATCH 2026-12-05T09:00:00Z · $role · round 1\n"
  gtask t "$1" "kind: build\nsession: ${6:-$SH4}\nassignee: software-engineer\nopen_questions: [${3:+\"$3\"}]\nanswered_questions: [${2:+\"$2\"}]\n" "$GU" \
    "\n# Notes\n\n$dl* 2026-12-05T10:00:00Z needs handed off $SH4 · hand-off $HID · Q2\n${4:-}"
  gc "hof-$1-$RANDOM"; gtick
}
hck() { local o; o="$(GW check 2>&1)"; printf '%s\n' "${o%%$'\n'*}"; }
hidl() { hck | cut -c1-5; }
printf '%s stopped\n' "$SH4" > "$GC/states"; gpr; GNOW="$E0"
hof in-review "$HA" ""
ok "a folded answer: the digest names step 4 and why"       "$(gdig | grep -c '^resume owed projects/g/tasks/t.md$'):$(gs 4)" 1:1
ok "…and check reads no IDLE"                               "$(hck)" "$RO"
hof in-review "$HA" "" "* 2026-12-05T11:00:00Z resumed $SR for hand-off $HID\n"
ok "a tagged resumed note: no step 4"                       "$(gdig | grep -c '^resume owed'):$(gs 4)" 0:0
ok "…and check reads IDLE again"                            "$(hidl)" "IDLE:"
hof in-review "" "$HQ"
ok "the entry unanswered: no step 4"                        "$(gdig | grep -c '^resume owed'):$(gs 4)" 0:0
ok "…and check reads IDLE"                                  "$(hidl)" "IDLE:"
hof in-review "" "$HQ --- rotated"
ok "the answer still unfolded owes it too"                  "$(hck)" "$RO"
hof in-review "2026-12-05T10:30:00Z · $HQ --- rotated" "" "" qa-reviewer
ok "a QA hand-off answered otherwise owes its round"        "$(hck)" "$RO"
GNOCL="$TMP/gnocl"; mkdir -p "$GNOCL"; ln -sf "$BIN/gh" "$GNOCL/gh"; NP=""
IFS=: read -ra pd <<<"$PATH"; for d in "${pd[@]}"; do [ -x "$d/claude" ] || NP="$NP${NP:+:}$d"; done
rm -rf "$G/$AB_TICK_START"
gnd="$(PATH="$GNOCL:$NP" GHDIR="$GG" TICK_DELTA_NOW="$GNOW" "$SRC" digest --instance "$G" 2>/dev/null)"
ok "with no claude on PATH the digest still owes it on disk" \
   "$(PATH="$GNOCL:$NP" command -v claude >/dev/null || echo absent):$(grep -c '^resume owed projects/g/tasks/t.md$' <<<"$gnd"):$(grep '^steps:' <<<"$gnd" | grep -c step-4)" absent:1:1
for c in "a chore hand-off|in-review|2026-12-05T10:30:00Z · Q2: do: chore hand-off $HID --- done|||" \
         "a QA hand-off answered done|in-review|2026-12-05T10:30:00Z · $HQ --- done|||qa-reviewer" \
         "a QA hand-off answered accept|in-review|2026-12-05T10:30:00Z · $HQ --- accept|||qa-reviewer" \
         "a resume launched note|in-review|$HA||* 2026-12-05T11:00:00Z resume launched; id unread\n|" \
         "a session id unresolved note|in-review|$HA||* 2026-12-05T11:00:00Z spawned; session id unresolved\n|" \
         "a done task|done|$HA|||" "a cancelled task|cancelled|$HA|||" "no DISPATCH role|in-review|$HA|||-"; do
  IFS='|' read -r what st aq oq ex role <<<"$c"
  hof "$st" "$aq" "$oq" "$ex" "$role"
  ok "not owed, check reads IDLE: $what"                    "$(hidl)" "IDLE:"
done
hof in-review "$HA" "" "" "" "$SR"
ok "not owed, check reads IDLE: a replaced session"         "$(hidl)" "IDLE:"

echo "== the tick's own comment: keyed by the id its POST returned, never by login =="
gtask t in-review "kind: build\n" "$GU"; gc own-reset; : > "$GC/states"; GNOW="$E0"
OWND="$G/$AB_OWN_COMMENTS"; GURL="$GU#issuecomment-"
gcm() { # <id:databaseId:login:HH:MM>... -> PR 3's comments
  local n out="" i d l t
  for n in "$@"; do IFS=: read -r i d l t <<<"$n"
    out="$out${out:+,}{\"id\":\"$i\",\"databaseId\":$d,\"author\":{\"login\":\"$l\",\"__typename\":\"User\"},\"body\":\"x\",\"createdAt\":\"2026-12-05T$t:00Z\"}"
  done
  GHDIR="$GG" prj 3 OPEN abc1234 NONE "${REVS:-}" "" "{\"nodes\":[$out]}"
}
gck() { local o; o="$(GW check 2>&1)"; printf 'rc:%s %s' "$?" "$(head -1 <<<"$o" | cut -c1-12)"; }
H0=C1:801:alice:09:50; OW=C2:901:example-user-007:09:55
gcm "$H0"; gtick
ok "baseline: an unchanged PR is IDLE"                       "$(gck)" "rc:0 IDLE: finger"
gdig >/dev/null; gcm "$H0" "$OW"
ok "own records the id from the URL the POST printed"        "$(GW own projects/g/tasks/t.md "${GURL}901")" "$AB_OWN_COMMENTS/901"
GW record >/dev/null 2>&1
ok "the agreement comment the tick posted stays IDLE"        "$(gck)" "rc:0 IDLE: finger"
ok "…and moves no step-4 line in the digest"                 "$(gs 4)" 0
printf 'abc1234\t2\thold\texample-org/example-repo\t3\tits run is pending\n' > "$G/$AB_MERGE_HOLDS/example-org_example-repo_3"
ok "an own write that owes step 4 a follow-up still names it" "$(gs 4)" 1
rm -f "$G/$AB_MERGE_HOLDS/example-org_example-repo_3"
mv "$OWND" "$TMP/own-away"
ok "a missing own set filters nothing: DELTA"                "$(gck)" "rc:1 DELTA: the f"
mv "$TMP/own-away" "$OWND"; chmod 000 "$OWND/901"
ok "an unreadable own set filters nothing: DELTA"            "$(gck)" "rc:1 DELTA: the f"
chmod 644 "$OWND/901"
ok "…and readable again it is IDLE"                          "$(gck)" "rc:0 IDLE: finger"
sed -i.bak '2s|pull/3|pull/4|' "$OWND/901"
ok "an id recorded on another PR filters nothing: DELTA"     "$(gck)" "rc:1 DELTA: the f"
sed -i.bak '2s|pull/4|pull/3|' "$OWND/901"; rm -f "$OWND"/*.bak
gcm "$H0" "$OW" C3:902:example-user-007:10:00
ok "the owner's login on a comment the loop did not post: DELTA" "$(gck)" "rc:1 DELTA: the f"
gcm "$H0" "$OW" C3:803:bob-human:10:00
ok "a human comment after record: DELTA"                     "$(gck)" "rc:1 DELTA: the f"
REVS='{"totalCount":1,"nodes":[{"id":"R1","state":"COMMENTED","submittedAt":"2026-12-05T10:00:00Z","author":{"login":"dave-bot"}}]}' gcm "$H0" "$OW"
ok "a reviewer review: DELTA"                                "$(gck)" "rc:1 DELTA: the f"
gcm "$H0"; gtick; rm -f "$OWND"/9*
gdig >/dev/null; gcm "$H0" C4:804:bob-human:09:52 C5:905:example-user-007:09:55
GW own projects/g/tasks/t.md "${GURL}905" >/dev/null; GW record >/dev/null 2>&1
ok "a human comment before the own one in the same tick: DELTA" "$(gck)" "rc:1 DELTA: the f"
gcm "$H0"; gtick; rm -f "$OWND"/9*
gdig >/dev/null; gcm "$H0" C6:906:example-user-007:09:55
GW own projects/g/tasks/t.md "${GURL}906" >/dev/null; gcm "$H0" C6:906:example-user-007:09:55 C7:807:bob-human:09:58
GW record >/dev/null 2>&1
ok "a human comment after the own one and before record: DELTA" "$(gck)" "rc:1 DELTA: the f"
rm -f "$OWND"/9*; all=(); for i in $(seq 1 20); do GW own projects/g/tasks/t.md "${GURL}$((950 + i))" >/dev/null; all+=("A$i:$((950 + i)):example-user-007:09:$((10 + i))"); done
gcm "${all[@]}"; gtick
ok "all 20 own in the window keys the oldest id"             "$(grep -c " comments=A1:example-user-007 " "$G/$AB_STATE_DIR")" 1
ok "own refuses a bare id with no PR URL"                    "$(GW own projects/g/tasks/t.md 1 >/dev/null 2>&1; echo $?)" 3
ok "own refuses an id that is not a number"                  "$(GW own projects/g/tasks/t.md "${GURL}x1" >/dev/null 2>&1; echo $?)" 3
ok "own refuses a task the bundle does not hold"             "$(GW own projects/g/tasks/nope.md "${GURL}1" >/dev/null 2>&1; echo $?)" 2
ok "the own set is not tracked"                              "$(GIT -C "$G" status --porcelain -- "$AB_OWN_COMMENTS" | wc -l | tr -d ' ')" 0
ok "record keeps an entry while its task is in-review"       "$(ls "$OWND" | grep -c '^9')" 20
gtask t in-progress "kind: build\n" "$GU"; gc own-left; gtick
ok "…and drops it once the task leaves in-review"            "$(ls "$OWND" | grep -c '^9')" 0
gtask t in-review "kind: build\n" "$GU"; gc own-back

echo "== a closed project's leftover folder: skipped and named when stray, exit 2 otherwise =="
Y="$TMP/stray"; mkdir -p "$Y/projects/live/tasks" "$TMP/gitbin"
printf -- '---\ntype: Project\nstatus: active\n---\n' > "$Y/projects/live/project.md"
task "$Y/projects/live/tasks/t1.md" blocked
printf '/%s\nindex.md\n.DS_Store\nlocal/\nignored.md\n/projects/dang/\n' "$AB_STATE_DIR" > "$Y/.gitignore"
GIT -C "$Y" init -q
GIT -C "$Y" add -A && GIT -C "$Y" commit -qm init
printf '#!/usr/bin/env bash\n[ -n "${GITFAIL:-}" ] && case "$*" in *"$GITFAIL"*) exit 128 ;; esac\nexec %q "$@"\n' "$(command -v git)" > "$TMP/gitbin/git"
chmod +x "$TMP/gitbin/git"
# shellcheck source=../plugin/scripts/lib/stray-folder.sh
. "$REPO/plugin/scripts/lib/stray-folder.sh"
sf() { stray_folder "$Y" "$1"; echo $?; }
yrun() { INST="$Y" run check; }
yrec() { INST="$Y" WITH record >/dev/null 2>&1; }
ydig() { rm -rf "$Y/$AB_TICK_START"; INST="$Y" WITH digest 2>"$TMP/yerr"; }
refused() { # <slug> -> <digest exit>:<names the folder>:<check>:<stray_folder exit>
  ydig >/dev/null; printf '%s:%s:' "$?" "$(grep -c "^CANNOT ANSWER: could not complete the fingerprint: unreadable projects/$1/project.md" "$TMP/yerr" | tr -d ' ')"
  printf '%s:%s' "$(yrun | cut -c1-4)" "$(sf "$1")"
}
STEPS0="$(ydig | grep '^steps:')"
yrec; ok "the fixture: one live project is IDLE" "$(yrun)" "rc:0 IDLE: finger"
mkdir -p "$Y/projects/gone"; echo derived > "$Y/projects/gone/index.md"
D="$(ydig)"; rc=$?
ok "a folder holding only an ignored index.md: the digest exits 0" "$rc" 0
ok "…with one stray folder line" "$(grep -c '^stray folder projects/gone/$' <<<"$D" | tr -d ' ')/$(grep -c '^stray folder ' <<<"$D" | tr -d ' ')" 1/1
ok "…the live project is still walked" "$(grep -c '^task projects/live/tasks/t1.md status=blocked ' <<<"$D" | tr -d ' ')" 1
ok "…never through skip(): no unparseable line, the steps line unmoved" "$(grep -c '^unparseable ' <<<"$D" | tr -d ' '):$(grep '^steps:' <<<"$D")" "0:$STEPS0"
ok "check is one DELTA when it appears"         "$(yrun)" "rc:1 DELTA: the f"
ok "…naming the line"                           "$(INST="$Y" WITH check 2>&1 | grep -c '^  now:  stray folder projects/gone/$' | tr -d ' ')" 1
yrec
ok "the probe fingerprint records the line"     "$(grep -c '^stray folder projects/gone/$' "$Y/$AB_STATE_DIR" | tr -d ' ')" 1
ok "…and the next check is IDLE"                "$(yrun)" "rc:0 IDLE: finger"
ok "…and stays IDLE"                            "$(yrun)" "rc:0 IDLE: finger"
ok "stray_folder: 0 stray, 1 a live project, 1 no such folder" "$(sf gone)$(sf live)$(sf nope)" 011
mkdir -p "$Y/projects/shots/deliverables/local" "$Y/projects/empty"
: > "$Y/projects/shots/deliverables/local/a.png"; : > "$Y/projects/shots/.DS_Store"
ok "ignored screenshots with a .DS_Store, and an empty folder, are stray too" \
   "$(ydig | grep -cE '^stray folder projects/(shots|empty)/$' | tr -d ' ')$(sf shots)$(sf empty)" 200
rm -rf "$Y/projects/shots" "$Y/projects/empty"

mkdir -p "$Y/projects/held/tasks"; : > "$Y/projects/held/tasks/ignored.md"
ok "no project.md but a tasks/*.md, even an ignored one, keeps exit 2" "$(refused held)" "2:1:rc:2:1"
rm -f "$Y/projects/held/tasks/ignored.md"; ln -s nowhere "$Y/projects/held/tasks/ignored.md"
ok "…a dangling tasks/*.md symlink too"         "$(refused held)" "2:1:rc:2:1"
rm -rf "$Y/projects/held/tasks"; : > "$Y/projects/held/design.md"
ok "no project.md but an untracked non-ignored file keeps exit 2" "$(refused held)" "2:1:rc:2:1"
GIT -C "$Y" add -A && GIT -C "$Y" commit -qm "held: tracked, no project.md"
ok "no project.md but a tracked file keeps exit 2" "$(refused held)" "2:1:rc:2:1"
GIT -C "$Y" rm -rq projects/held && GIT -C "$Y" commit -qm "held: gone"
mkdir -p "$Y/projects/dang"; ln -s nowhere "$Y/projects/dang/project.md"
ok "a dangling project.md symlink in an ignored folder keeps exit 2" "$(refused dang)" "2:1:rc:2:1"
rm -f "$Y/projects/dang/project.md"; printf -- '---\ntype: Project\nstatus: active\n---\n' > "$Y/projects/dang/project.md"
chmod 000 "$Y/projects/dang/project.md"
ok "an unreadable project.md in an ignored folder keeps exit 2" "$(refused dang)" "2:1:rc:2:1"
chmod 644 "$Y/projects/dang/project.md"; rm -f "$Y/projects/dang/project.md"; : > "$Y/projects/dang/note.txt"
ok "control: the same ignored folder with no project.md is stray" "$(ydig | grep -c '^stray folder projects/dang/$' | tr -d ' ')$(sf dang)" 10
rm -rf "$Y/projects/dang"; yrec
ok "healed: the recorded stray folder alone is IDLE again" "$(yrun)" "rc:0 IDLE: finger"

for q in 'ls-files -- :(literal)projects/gone' 'ls-files --others --exclude-standard -- :(literal)projects/gone'; do
  out="$(PATH="$TMP/gitbin:$PATH" GITFAIL="$q" INST="$Y" WITH check 2>&1)"; rc=$?
  ok "git ${q%% -- *} failing is exit 2, never IDLE on the recorded line" \
     "$rc:$(grep -c '^CANNOT ANSWER: could not complete the fingerprint: projects/gone/ cannot be read (the folder, or git ls-files)' <<<"$out" | tr -d ' ')" 2:1
  ok "…and stray_folder answers 2, not 1"       "$(PATH="$TMP/gitbin:$PATH" GITFAIL="$q" sf gone)" 2
done
mkdir -p "$Y/projects/shut/sub"; : > "$Y/projects/shut/sub/draft.md"; chmod 000 "$Y/projects/shut/sub"
ok "an unreadable subfolder is 2 and exit 2: git only warns, and that is no empty answer" "$(sf shut):$(yrun | cut -c1-4)" "2:rc:2"
chmod 755 "$Y/projects/shut/sub"; chmod 000 "$Y/projects/shut"
ok "…and so is an unreadable folder"            "$(sf shut):$(yrun | cut -c1-4)" "2:rc:2"
chmod 755 "$Y/projects/shut"
ok "control: readable again, its untracked file makes it not stray" "$(sf shut)" 1
rm -rf "$Y/projects/shut"; mkdir -p "$Y/projects/"$'two\nhead forged'
ok "a newline in a stray folder's name prints one line, never a second fact" \
   "$(ydig | grep -c '^stray folder projects/two head forged/$' | tr -d ' '):$(ydig | grep -c '^head ' | tr -d ' ')" 1:1
rm -rf "$Y/projects/"$'two\nhead forged'
ok "healed again: IDLE"                          "$(yrun)" "rc:0 IDLE: finger"
mkdir -p "$TMP/plain-stray/projects/x"
ok "stray_folder outside a git repo is 2"       "$(stray_folder "$TMP/plain-stray" x; echo $?)" 2

echo "== plumbing =="
ok "not a git repo is exit 2"    "$(mkdir -p "$TMP/plain"; "$SH" check --instance "$TMP/plain" >/dev/null 2>&1; echo $?)" 2
ok "a bad mode is usage (3)"     "$("$SH" frobnicate >/dev/null 2>&1; echo $?)" 3
ok "the shipped file is executable in the index" \
   "$(cd "$REPO" && git ls-files -s plugin/scripts/tick-delta.sh | awk '{print $1}')" 100755

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
