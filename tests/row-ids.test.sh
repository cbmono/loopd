#!/usr/bin/env bash
#
# row-ids.test.sh — plugin/scripts/row-ids.sh resolve: a stored id names its live row or
# prints `stale <id>`, a range expands over live ids only, no map is exit 2, and nothing it
# does promotes, merges or writes. A stale id never lands on the row that took its place,
# and a list numbered by position never carries the `- #<id>` form resolve is scoped to.
# ok() compares actual to expected.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SH="$REPO/plugin/scripts/row-ids.sh"
BA="$REPO/plugin/scripts/build-awaiting.sh"
. "$REPO/plugin/scripts/bundle-paths.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/row-ids.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-64s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-64s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

B="$TMP/b"; mkdir -p "$B/projects/demo/tasks" "$B/$AB_DIR"
printf '{ "org": "demo" }\n' > "$B/instance.config.json"
printf -- '---\ntype: Project\ntitle: "Demo"\nstatus: active\n---\n' > "$B/projects/demo/project.md"
task() { printf -- '---\ntype: Task\ntitle: "%s"\nstatus: %s\nacceptance_criteria: [ "x" ]\nopen_questions: [ ]\n---\n' \
  "$2" "$3" > "$B/projects/demo/tasks/$1.md"; }
render() { bash "$BA" --instance "$B" >/dev/null 2>&1; }
res() { (cd "$B" && bash "$SH" resolve "$@" 2>/dev/null); }

echo "== exit 2 is unknown: no page, no map, the queue off, a bad argument =="
ok "no AWAITING.md: exit 2" "$(res 1 >/dev/null; echo $?)" 2
: > "$B/$AB_AWAITING"
ok "AWAITING.md but no map yet: exit 2" "$(res 1 >/dev/null; echo $?)" 2
task task-001-a "Alpha" draft; task task-002-b "Beta" draft; task task-003-c "Gamma" blocked
render
ok "after a render the map exists" "$([ -f "$B/$AB_ROW_IDS/map" ] && echo yes || echo no)" yes
ok "not an id: exit 2" "$(res x >/dev/null; echo $?)" 2
ok "no id at all: exit 2" "$(res >/dev/null; echo $?)" 2
printf '{ "org": "demo", "awaiting": false }\n' > "$B/instance.config.json"
ok "\"awaiting\": false: exit 2" "$(res 1 >/dev/null; echo $?)" 2
printf '{ "org": "demo" }\n' > "$B/instance.config.json"

echo "== a live id prints its row; a stale one is named =="
idof() { awk -F'\t' -v p="/projects/demo/tasks/$1.md" '$3 == p { print $1 }' "$B/$AB_ROW_IDS/map"; }
a="$(idof task-001-a)"; c="$(idof task-003-c)"
ok "every row got an id" "$([ -n "$a" ] && [ -n "$(idof task-002-b)" ] && [ -n "$c" ] && echo yes || echo no)" yes
ok "a live id prints id, verb and path" "$(res "$a" | cut -f1-3 | tr '\t' ' ')" "$a prom /projects/demo/tasks/task-001-a.md"
ok "every id live: exit 0" "$(res "$a" "$c" >/dev/null; echo $?)" 0
ok "an id no row holds: stale, exit 1" "$(res 99; echo "rc=$?")" "stale 99
rc=1"

echo "== guard: a stale id never maps to the row that took its position =="
rm "$B/projects/demo/tasks/task-001-a.md"; task task-004-d "Delta" draft
render
d="$(idof task-004-d)"
ok "the new row took a fresh id" "$([ "$d" != "$a" ] && echo yes || echo no)" yes
ok "the departed row's id is stale, not the new row" "$(res "$a")" "stale $a"
ok "…and resolving it is exit 1" "$(res "$a" >/dev/null; echo $?)" 1

echo "== a range expands over live ids; only an id typed singly is stale =="
lo=1; hi="$d"
got="$(res "$lo-$hi" | cut -f1 | tr '\n' ' ')"
want="$(cut -f1 "$B/$AB_ROW_IDS/map" | grep -E '^[0-9]+$' | sort -n | tr '\n' ' ')"
ok "a-b prints every live id inside it, no stale" "$got" "$want"
ok "…and a range with a pruned id inside is exit 0" "$(res "$lo-$hi" >/dev/null; echo $?)" 0
ok "the same pruned id typed singly is stale" "$(res "$a" "$lo-$hi" | sed -n 1p)" "stale $a"

echo "== gates: resolution never promotes, merges or writes =="
sum() { find "$B" -type f ! -path '*/.row-ids/*' -exec cksum {} + | sort; }
before="$(sum)$(cat "$B/$AB_ROW_IDS/map")"
res "$(idof task-002-b)" "$d" "$a" 1-99 >/dev/null
ok "no file changes, the map included" "$([ "$before" = "$(sum)$(cat "$B/$AB_ROW_IDS/map")" ] && echo same || echo changed)" same
ok "row-ids.sh calls nothing that writes or acts" \
   "$(grep -vE '^[[:space:]]*#' "$SH" | grep -cE '\b(git|gh|commit-as|promote|answer\.sh|merge|mv|rm|tee)\b|[[:space:]][0-9]?>>?[[:space:]]*[^&[:space:]]' | tr -d ' ')" 0

echo "== a list by position never carries the stored-id form =="
P="$TMP/p"; mkdir -p "$P/$AB_DIR"; printf '{}\n' > "$P/instance.config.json"
printf '## 🔴 Awaiting you (2)\n* ✅ **prom** — [A](/x) · a\n* ✅ **prom** — [B](/y) · b\n' > "$P/$AB_AWAITING"
out="$(cd "$P" && bash "$REPO/plugin/scripts/whats-up.sh" 2>/dev/null)"
ok "a page without ids prints its rows with no position, no '- #' and no reply" \
   "$(grep -c '^- ✅' <<<"$out")/$(grep -cE '^[0-9]+\. ' <<<"$out")/$(grep -c '^- #' <<<"$out")/$(grep -c '`prom ' <<<"$out")" 2/0/0/0
out="$(cd "$B" && bash "$REPO/plugin/scripts/whats-up.sh" 2>/dev/null)"
ok "a page with ids prints '- #<id>', no positions" "$(grep -c '^- #[0-9]* ' <<<"$out")/$(grep -cE '^[0-9]+\. ' <<<"$out")" 3/0
RC="$REPO/plugin/scripts/report-clearance.sh"
pos=$'Ticked.\n\nNeeds you:\n1. Merge [r#1](https://example.com/1) \342\200\224 CI is green.\n2. Approve [t](/abs/t.md) \342\200\224 refined.'
ids=$'Ticked.\n\nNeeds you:\n- #7 Merge [r#1](https://example.com/1) \342\200\224 CI is green.\n- #3 Approve [t](/abs/t.md) \342\200\224 refined.'
mix=$'Ticked.\n\nNeeds you:\n- #7 Merge [r#1](https://example.com/1) \342\200\224 CI is green.\n2. Approve [t](/abs/t.md) \342\200\224 refined.'
ok "report-clearance: a position list clears" "$(printf '%s\n' "$pos" | bash "$RC" --body-file - 2>/dev/null)" CLEAR
ok "report-clearance: a stored-id list is refused, row by row" "$(printf '%s\n' "$ids" | bash "$RC" --body-file - 2>/dev/null | grep -c '^REFUSED relayed:')" 2
ok "report-clearance: a list mixing both refuses the relayed row" "$(printf '%s\n' "$mix" | bash "$RC" --body-file - 2>/dev/null | grep -c '^REFUSED relayed:')" 1

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
