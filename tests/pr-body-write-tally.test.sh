#!/usr/bin/env bash
#
# pr-body-write-tally.test.sh — `pr-body-clearance.sh --write-tally <body-file>` writes the
# criteria heading's `N ✓ / M ✗` from the table's rows, keeps the ✗ reason byte for byte,
# rewrites only the real heading, and writes nothing on any state it refuses.
#
# ok() compares actual to expected, in that argument order — this directory's convention.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)" || exit 2
REPO="$(cd "$HERE/.." && pwd)" || exit 2
CLEAR="$REPO/plugin/scripts/pr-body-clearance.sh"
GEN="$REPO/plugin/scripts/pr-body-from-criteria.sh"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/pr-body-write-tally.XXXXXX")" || exit 2
trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-64s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-64s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
wt() { bash "$CLEAR" --write-tally "$@" >/dev/null 2>&1; echo $?; }
same() { cmp -s "$1" "$2" && echo same || echo changed; }
body() { # <file> <heading> <row>... — a body with a TL;DR, the heading and a table
  local f="$1" h="$2"; shift 2
  { printf '## Description\n\nIt does the thing.\n\n%s\n\n| Criterion | ✓ | Verified by |\n|---|---|---|\n' "$h"
    printf '%s\n' "$@"; } > "$f"
}
Y='| it works | ✓ | `a.test.sh` 40/0 |'
N='| it ships | ✗ | needs the merge |'

echo "== a wrong hand tally is rewritten; the reason and every other byte survive =="
REASON='— the two ✗ rows run on the merge of this branch into main, after review'
printf '%s\r\n' '## Description' '' 'It does the thing.' '' '```md' \
  "### Criteria (5 ✓ / 0 ✗ $REASON)" '```' '' "### Criteria (5 ✓ / 0 ✗ $REASON)" '' \
  '| Criterion | ✓ | Verified by |' '|---|---|---|' "$Y" "$N" "$N" > "$TMP/crlf.md"
sed 's/^### Criteria (5 ✓ \/ 0 ✗ \(.*\))\r$/### Criteria (1 ✓ \/ 2 ✗ \1)\r/' "$TMP/crlf.md" \
  | awk 'BEGIN { n = 0 } /^### Criteria/ { n++; if (n == 1) { sub(/\(1 ✓ \/ 2 ✗/, "(5 ✓ / 0 ✗") } } 1' \
  > "$TMP/crlf.want"
ok "the expected file differs from the input in one line" \
   "$(diff "$TMP/crlf.md" "$TMP/crlf.want" | grep -c '^[<>]')" 2
ok "exit 0" "$(wt "$TMP/crlf.md")" 0
ok "only the real heading changed, CRLF and reason byte for byte" "$(same "$TMP/crlf.md" "$TMP/crlf.want")" same
ok "--tally reads the written heading back with its reason" \
   "$(bash "$CLEAR" --body-file "$TMP/crlf.md" --tally 2>/dev/null | grep -c '^2 ✗ criteria: the two ')" 1
ok "a second run is a no-op" "$(wt "$TMP/crlf.md"; same "$TMP/crlf.md" "$TMP/crlf.want")" "0
same"

echo "== the states it rewrites =="
body "$TMP/nt.md" '### Criteria' "$Y" "$Y"
ok "no tally, all ✓ -> exit 0" "$(wt "$TMP/nt.md")" 0
ok "…the tally is appended" "$(sed -n 5p "$TMP/nt.md")" '### Criteria (2 ✓ / 0 ✗)'
body "$TMP/drop.md" '### Criteria (0 ✓ / 2 ✗ — not yet verified)' "$Y" "$Y"
ino="$(ls -i "$TMP/drop.md" | awk '{ print $1 }')"
ok "M ✗ to 0 ✗ -> exit 0" "$(wt "$TMP/drop.md")" 0
ok "…written to a temp file and renamed over it, never in place" \
   "$([ "$(ls -i "$TMP/drop.md" | awk '{ print $1 }')" != "$ino" ] && echo renamed || echo in-place)" renamed
ok "…the reason is dropped at 0 ✗" "$(sed -n 5p "$TMP/drop.md")" '### Criteria (2 ✓ / 0 ✗)'
body "$TMP/cjk.md" '### Criteria (0 ✓ / 1 ✗ — 検証待ち)' "$Y"
ok "a non-ASCII-only reason is dropped at 0 ✗" "$(wt "$TMP/cjk.md"; sed -n 5p "$TMP/cjk.md")" "0
### Criteria (1 ✓ / 0 ✗)"
body "$TMP/cjk0.md" '### Criteria (1 ✓ / 0 ✗ — 検証待ち)' "$Y"
ok "…and when the counts already matched" "$(wt "$TMP/cjk0.md"; sed -n 5p "$TMP/cjk0.md")" "0
### Criteria (1 ✓ / 0 ✗)"
body "$TMP/close.md" '### Criteria (0 ✓ / 1 ✗ — later) ###' "$Y"
ok "a closing ATX sequence survives" "$(wt "$TMP/close.md"; sed -n 5p "$TMP/close.md")" "0
### Criteria (1 ✓ / 0 ✗) ###"
printf '## Description\n\nIt does.\n\n### Criteria (0 ✓ / 1 ✗ — later)\n\n| C | ✓ | V |\n|---|---|---|\n%s' "$Y" > "$TMP/nonl.md"
ok "no trailing newline stays none" "$(wt "$TMP/nonl.md"; tail -c1 "$TMP/nonl.md" | od -An -c | tr -d ' ')" "0
|"

echo "== every state it refuses writes nothing =="
refused() { # <name> <file> <want-exit>
  cp "$2" "$2.before"
  ok "$1 -> exit $3" "$(wt "$2")" "$3"
  ok "…and the file is untouched" "$(same "$2" "$2.before")" same
}
body "$TMP/ntx.md" '### Criteria' "$Y" "$N"; refused "no tally over ✗ rows (no reason to keep)" "$TMP/ntx.md" 1
body "$TMP/zero.md" '### Criteria (2 ✓ / 0 ✗)' "$Y" "$N"; refused "0 ✗ to 1 ✗ with no reason" "$TMP/zero.md" 1
body "$TMP/amb.md" '### Criteria (1 ✓ / 0 ✗)' "$Y" '| ✓ or ✗ | fine ✓ ✗ | `a.test.sh` 40/0 |'
refused "a row carrying both glyphs" "$TMP/amb.md" 1
body "$TMP/blank.md" '### Criteria (2 ✓ / 0 ✗)' "$Y" '| it ships |  | `b.test.sh` 12/0 |'
refused "a criteria row with a blank status cell" "$TMP/blank.md" 1
ok "…which the body gate would clear once tallied by hand" \
   "$(sed -i.bak '5s/2 ✓/1 ✓/' "$TMP/blank.md"; bash "$CLEAR" --body-file "$TMP/blank.md" >/dev/null 2>&1; echo $?)" 1
printf '| Criterion | ✓ | Verified by |\n|---|---|---|\n%s\n' "$Y" > "$TMP/nohead.md"; refused "no heading above the table" "$TMP/nohead.md" 1
body "$TMP/unex.md" '### Criteria (1 ✓ / 1 ✗)' "$Y" "$N"; refused "an unexplained tally" "$TMP/unex.md" 1
printf '## Description\n\nIt does the thing.\n' > "$TMP/notable.md"; refused "no criteria table" "$TMP/notable.md" 1
printf '## Description\n\nIt does.\n\n| Criterion | ✓ | Verified by |\n|---|---|---|\n%s\n' "$Y" > "$TMP/desc.md"
refused "## Description is the nearest heading" "$TMP/desc.md" 1
body "$TMP/ro.md" '### Criteria (9 ✓ / 0 ✗)' "$Y"; chmod 444 "$TMP/ro.md"
refused "an unwritable file" "$TMP/ro.md" 2
mkdir "$TMP/ro-dir"; body "$TMP/ro-dir/b.md" '### Criteria (9 ✓ / 0 ✗)' "$Y"; cp "$TMP/ro-dir/b.md" "$TMP/ro.before"
chmod 555 "$TMP/ro-dir"
ok "a file whose directory takes no temp file -> exit 2" "$(wt "$TMP/ro-dir/b.md")" 2
ok "…the file is untouched, not truncated" "$(same "$TMP/ro-dir/b.md" "$TMP/ro.before")" same
ok "…and nothing is left beside it" "$(ls -A "$TMP/ro-dir")" b.md
ok "a missing file -> exit 2" "$(wt "$TMP/absent.md")" 2

echo "== --write-tally takes one body file and nothing else =="
body "$TMP/flags.md" '### Criteria' "$Y"; cp "$TMP/flags.md" "$TMP/flags.before"
ok "with --body-file -> exit 2" "$(wt "$TMP/flags.md" --body-file "$TMP/flags.md")" 2
ok "with --tally -> exit 2"     "$(wt "$TMP/flags.md" --tally)" 2
ok "with --ui -> exit 2"        "$(wt "$TMP/flags.md" --ui)" 2
ok "with a PR number -> exit 2" "$(wt "$TMP/flags.md" 12)" 2
ok "with no file -> exit 2"     "$(bash "$CLEAR" --write-tally >/dev/null 2>&1; echo $?)" 2
ok "…and none of them wrote"    "$(same "$TMP/flags.md" "$TMP/flags.before")" same

echo "== the generator's placeholder goes through it =="
mkdir -p "$TMP/b/projects/p/tasks"
printf -- '---\ntype: Task\ntitle: "Retry"\nstatus: in-progress\ntarget_repo: acme/widgets\nbranch: feat/retry\nacceptance_criteria:\n  - "retries on 429"\n  - "gives up after 3"\n---\n' \
  > "$TMP/b/projects/p/tasks/task-001.md"
bash "$GEN" "$TMP/b/projects/p/tasks/task-001.md" > "$TMP/gen.md" 2>/dev/null
sed -i.bak 's/| ✗ | not yet verified |$/| ✓ | `retry.test.sh` 12\/0 |/' "$TMP/gen.md"
ok "every row verified -> exit 0" "$(wt "$TMP/gen.md")" 0
ok "…the heading reads the rows, the placeholder reason gone" \
   "$(grep '^### Criteria' "$TMP/gen.md")" '### Criteria (2 ✓ / 0 ✗)'

echo "== the agents are told to run it =="
for f in plugin/seed/CONVENTIONS.md plugin/agents/software-engineer.md plugin/agents/devops-engineer.md; do
  ok "$f names --write-tally" "$(grep -qF 'pr-body-clearance.sh --write-tally' "$REPO/$f" && echo yes || echo no)" yes
done

echo
ok "exactly 48 assertions ran" "$((pass+fail))" 48
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
