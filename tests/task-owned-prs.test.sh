#!/usr/bin/env bash
# task-owned-prs.test.sh — a task owns every PR in its `pr:`, `gh` stubbed (loopd-core/task-096): criteria-close.sh
# holds a two-PR task in-review while one is OPEN; pr-state-check.sh --append adds a stacked follow-up to `pr:`;
# build-awaiting.sh renders one held row for a done task's OPEN `pr:` URL, within closeAfterDays, in one read.
# Exit: 0 all pass · 1 one failed · 2 no fixture.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
. "$S/bundle-paths.sh"
command -v jq >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 || { echo "task-owned-prs.test: jq and python3 are required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/task-owned-prs.XXXXXX")" || exit 2
[ -n "$TMP" ] && [ -d "$TMP" ] || exit 2
trap 'rm -rf "$TMP"' EXIT
TMP="$(cd -P "$TMP" && pwd -P)" || exit 2
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 XDG_CACHE_HOME="$TMP/xdg" CLAUDE_CONFIG_DIR="$TMP/config"
unset AWAITING_GH_READ CLAUDE_PLUGIN_ROOT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
       else printf '  FAIL  %s — got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

GH="$TMP/gh"; mkdir -p "$TMP/bin" "$GH"
cat > "$TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo call >> "$GH_FIX/calls"
q="${@: -1}"; i=0; out='{}'
for n in $(printf '%s' "$q" | grep -oE 'number: ?[0-9]+' | tr -dc '0-9\n'); do
  if [ -f "$GH_FIX/$n" ]; then
    out="$(jq -c --arg k "p$i" --arg s "$(cat "$GH_FIX/$n")" '.[$k] = {pullRequest: {state: $s, isDraft: false, headRefOid: "0123456789abcdef0123456789abcdef01234567"}}' <<<"$out")"
  else out="$(jq -c --arg k "p$i" '.[$k] = {pullRequest: null}' <<<"$out")"; fi
  i=$((i+1))
done
jq -c '{data: .}' <<<"$out"
EOF
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH" GH_FIX="$GH"
state() { printf '%s\n' "$2" > "$GH/$1"; }
calls() { grep -c . "$GH/calls" 2>/dev/null || echo 0; }
U=https://github.com/example-user-007/app/pull

B="$TMP/b"; T="$B/projects/calendar/tasks"
bash "$REPO/tests/fixtures/simple-board/mk.sh" "$B" >/dev/null 2>&1 || { echo "fixture failed"; exit 2; }
jq '.core = {"criteria-owners": "off"} | .closeAfterDays = 0' "$B/instance.config.json" > "$TMP/cfg" && mv "$TMP/cfg" "$B/instance.config.json"
task() { # <file> <status> <pr: value> [<body>]
  printf -- '---\ntype: Task\ntitle: "Calendar sync"\nkind: build\nstatus: %s\nopen_questions: []\npr: %s\ntimestamp: 2026-12-01T00:00:00Z\n---\n\n# Notes\n%s' \
    "$2" "$3" "${4:-}" > "$T/$1"
}
commit() { ( cd "$B" && git add -A && git -c user.name=fixture -c user.email=t@example.com commit -qm "${1:-fixture}" ) >/dev/null 2>&1; }
printf '# Awaiting\n' > "$B/$AB_AWAITING"
( cd "$B" && git init -q -b main ) && commit

echo "== 1. two PRs in pr:, only the first MERGED: criteria-close.sh holds it in-review =="
task task-003.md in-review "[ \"$U/1\", \"$U/2\" ]"
state 1 MERGED; state 2 OPEN; commit two
out="$(bash "$S/criteria-close.sh" "$T/task-003.md" 2>"$TMP/err")"
ok "the second PR OPEN: in-review, named on stderr" "$out|$(grep -c "$U/2 in pr: is still open" "$TMP/err")" "in-review|1"
ok "…and the task document is not written" "$(git -C "$B" status --porcelain | grep -c .)" 0
rm -f "$GH/2"; out="$(bash "$S/criteria-close.sh" "$T/task-003.md" 2>"$TMP/err")"
ok "the second PR's state unread: in-review" "$out|$(grep -c 'gh cannot read' "$TMP/err")" "in-review|1"
state 2 MERGED; out="$(bash "$S/criteria-close.sh" "$T/task-003.md" 2>/dev/null)"
ok "both MERGED: past the hold (flag off prints done)" "$out" done
state 2 CLOSED; out="$(bash "$S/criteria-close.sh" "$T/task-003.md" 2>/dev/null)"
ok "the second CLOSED unmerged: past the hold" "$out" done
task task-003.md in-review "[ \"$U/1\" ]"; rm -f "$GH/calls"; out="$(bash "$S/criteria-close.sh" "$T/task-003.md" 2>/dev/null)"
ok "one PR: no host read, as before" "$out|$(calls)" "done|0"
ok "step 5 writes the status criteria-close.sh prints, a multi-PR task in-review until all merge" \
  "$(grep -c 'write the status it' "$REPO/plugin/tick-steps/step-5-reflect-merges.md")|$(grep -c 'A multi-PR task stays' "$REPO/plugin/tick-steps/step-5-reflect-merges.md")" "1|1"

echo "== 2. a stacked follow-up is appended to pr: by pr-state-check.sh --append =="
task task-003.md in-review "[ \"$U/1\" ]"; state 1 OPEN; state 2 OPEN
bash "$S/pr-state-check.sh" "$T/task-003.md" "$U/2" --append >/dev/null; rc=$?
ok "a second OPEN URL: exit 0, pr: lists both in order" "$rc|$(bash "$S/fold-answers.sh" --list "$T/task-003.md" pr | tr '\n' ' ')" "0|$U/1 $U/2 "
bash "$S/pr-state-check.sh" "$T/task-003.md" "$U/2" --append >/dev/null
ok "…a re-run adds nothing" "$(bash "$S/fold-answers.sh" --list "$T/task-003.md" pr | grep -c .)" 2
state 3 CLOSED; bash "$S/pr-state-check.sh" "$T/task-003.md" "$U/3" --append >/dev/null; rc=$?
ok "a CLOSED follow-up: exit 1, pr: unchanged" "$rc|$(bash "$S/fold-answers.sh" --list "$T/task-003.md" pr | grep -c .)" "1|2"
task task-003.md in-review "$U/1"; bash "$S/pr-state-check.sh" "$T/task-003.md" "$U/2" --append >/dev/null; rc=$?
ok "a scalar pr: becomes a two-entry list" "$rc|$(bash "$S/fold-answers.sh" --list "$T/task-003.md" pr | tr '\n' ' ')" "0|$U/1 $U/2 "
ok "the role docs name the append" \
  "$(grep -l 'pr-state-check.sh <task-doc> <url> --append' "$REPO/plugin/agents/software-engineer.md" "$REPO/plugin/seed/conventions/rounds.md" | grep -c .)" 2

echo "== 3. a done task whose pr: names an OPEN PR: one held row naming it =="
task task-003.md done "[ \"$U/1\", \"$U/2\" ]" "* stacked follow-up $U/4"$'\n'
state 1 MERGED; state 2 OPEN; state 4 OPEN; commit done; rm -f "$GH/calls"
bash "$S/build-awaiting.sh" --instance "$B" >/dev/null 2>&1
A="$B/$AB_AWAITING"
ok "exactly one row names $U/2, as merge held" "$(grep -c "pull/2" "$A")|$(grep -c "\*\*held\*\*.*app#2\]($U/2) merge held: the task is done" "$A")" "1|1"
ok "…none for the MERGED one or the # Notes link (D544: pr: only)" "$(grep -c "pull/1)" "$A")|$(grep -c "pull/4" "$A")" "0|0"
ok "…in one host read" "$(calls)" 1
ok "…and the all-terminal project shows no close row" "$(grep -c '\*\*close\*\*.*calendar' "$A")" 0
state 2 MERGED; bash "$S/build-awaiting.sh" --instance "$B" >/dev/null 2>&1
ok "the PR merged: the row is gone, the close row back" "$(grep -c 'pull/2' "$A")|$(grep -c '\*\*close\*\*.*calendar' "$A")" "0|1"
state 2 OPEN; AWAITING_GH_READ=off bash "$S/build-awaiting.sh" --instance "$B" >/dev/null 2>&1
ok "AWAITING_GH_READ=off: no read, no row" "$(grep -c 'pull/2' "$A")" 0
rm -f "$GH/2"; bash "$S/build-awaiting.sh" --instance "$B" >/dev/null 2>&1
ok "a state gh cannot read: no row" "$(grep -c 'pull/2' "$A")" 0
state 2 OPEN; old="$(date -u -v-30d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '30 days ago' +%Y-%m-%dT%H:%M:%SZ)"
task task-003.md done "[ \"$U/2\" ]"
( cd "$B" && git add -A && GIT_AUTHOR_DATE="$old" GIT_COMMITTER_DATE="$old" git -c user.name=fixture -c user.email=t@example.com commit -qm old ) >/dev/null 2>&1
( cd "$B" && git add -A && git -c user.name=fixture -c user.email=t@example.com commit -qm "render" --allow-empty ) >/dev/null 2>&1
rm -f "$GH/calls"; bash "$S/build-awaiting.sh" --instance "$B" >/dev/null 2>&1
ok "done 30 days ago, closeAfterDays 0 read as 1 day: not read, no row" "$(calls)|$(grep -c 'pull/2' "$A")" "0|0"

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
