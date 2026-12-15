#!/usr/bin/env bash
#
# tick-delta.lib.sh — the shared fixture of the harnesses that exercise
# plugin/scripts/tick-delta.sh: tests/tick-delta.test.sh, tests/tick-delta-digest.test.sh and
# tests/tick-delta-ledger.test.sh. SOURCED, never run: it is not a `*.test.sh`, so tests/run.sh
# does not execute it, and `$0` below is the harness that sourced it. One file became three
# because one harness ran 492-600 s on CI against the 600 s kill bound
# (loopd-core/task-020).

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
for f in dispatchable-ready.sh dep-resolve.sh resolve-max-agents.sh resolve-config.sh close-delay.sh papercuts.sh kb-sweep-due.sh core-shim.sh forge-pr.sh forge-cache.sh owner-gate.sh task-owner.sh; do cp "$(dirname "$SRC")/$f" "$INST/scripts/$f"; done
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

# The `claude` stub answers from $CLDIR/states (`<sessionId> <state>` lines); `fail` makes it
# exit 1, `junk` print non-JSON, `raw` print its own contents, `hang` outlive the bound. Each call is logged to $CLDIR/calls.
claude_stub() {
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
}
CLW() { PATH="$BIN:$PATH" GHDIR="$GHDIR" CLDIR="$CLDIR" TD "$@"; }
crun() { local out rc; out="$(CLW "$1" 2>&1)"; rc=$?; printf 'rc:%s %s' "$rc" "$(head -1 <<<"$out" | cut -c1-12)"; }
