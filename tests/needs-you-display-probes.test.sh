#!/usr/bin/env bash
#
# needs-you-display-probes.test.sh — the pass rules of the two owner-run spikes in docs/spikes/
# (loopd-core task-011): spike A passes on the rows after the Stop hook's `says:` label with ANSI, markdown and
# whitespace stripped; spike B fails on a reply mismatch. Synthetic captures; no claude runs.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
A="$REPO/docs/spikes/needs-you-display-a.sh"
B="$REPO/docs/spikes/needs-you-display-b.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/needs-you-display-probes.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
       else printf '  FAIL  %s (got %s, want %s)\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

D="$TMP/d"; bash "$A" scratch "$D" || { echo "scratch failed" >&2; exit 2; }
ok "scratch writes the fixture block with three rows" "$(grep -c '^- #' "$D/block.md")" 3
r() { sed -n "$1p" "$D/block.md"; }

echo "== spike A: the rows after the label, markdown and ANSI stripped =="
{ printf '\033[2J⏺ ok\r\n\033[1mStop says:\033[0m '; r 2 | sed 's/· refined/·\n    refined/'; r 3
  r 4 | cut -c1-30; printf '\033[8G'; r 4 | cut -c31-; } > "$TMP/a-pass.raw"
ok "a wrapped, escaped, literal-markdown capture passes" "$(bash "$A" check "$TMP/a-pass.raw" "$D/block.md" >/dev/null; echo $?)" 0
head -n 3 "$TMP/a-pass.raw" > "$TMP/a-short.raw"
ok "a capture missing a row fails" "$(bash "$A" check "$TMP/a-short.raw" "$D/block.md" | tail -n 1)" "FAIL: 1/3 rows after the label"
{ printf 'Stop says: '; sed -n 2,4p "$D/block.md" | sed 's/\[\([A-C]\)\]([^)]*)/\1/'; } > "$TMP/a-rendered.raw"
ok "rows whose links rendered (target hidden) pass" "$(bash "$A" check "$TMP/a-rendered.raw" "$D/block.md" >/dev/null; echo $?)" 0
{ printf 'Stop hook: '; sed -n 2,4p "$D/block.md"; } > "$TMP/a-nolabel.raw"
ok "rows with no says: label fail" "$(bash "$A" check "$TMP/a-nolabel.raw" "$D/block.md" >/dev/null; echo $?)" 1
{ printf 'Model says: '; sed -n 2,4p "$D/block.md"; } > "$TMP/a-model.raw"
ok "rows after another speaker's says: label fail" "$(bash "$A" check "$TMP/a-model.raw" "$D/block.md" >/dev/null; echo $?)" 1
{ sed -n 2,4p "$D/block.md"; printf 'Stop says: ok\n'; } > "$TMP/a-before.raw"
ok "rows only before the label fail" "$(bash "$A" check "$TMP/a-before.raw" "$D/block.md" >/dev/null; echo $?)" 1

echo "== spike B: the screen, the hook and the model's context =="
cp "$TMP/a-pass.raw" "$D/capture.raw"
printf '{"content":"x","session_id":"s"}\n' > "$D/display.jsonl"
jq -cn --arg m $'ℹ️ **Needs you:**\n- #1 ✅ **prom** — DECOY-ROW `prom 1`' '{last_assistant_message: $m}' > "$D/stop.jsonl"
jq -cn --rawfile m "$D/block.md" '{last_assistant_message: $m}' >> "$D/stop.jsonl"
out="$(bash "$B" check "$D")"; rc=$?
ok "screen and quote agree: PASS" "$rc:$(sed -n 1p <<<"$out")" "0:verdict: PASS"
ok "…records the payload keys and that the context kept the decoy" \
   "$(grep -c '^hook fired: yes · payload keys: content,session_id · displayContent returned: 0$' <<<"$out")$(grep -c '^model context keeps the unreplaced list: yes$' <<<"$out")" 11
ok "…and an older client as not run" "$(grep -c '^older client with the key: not run' <<<"$out")" 1
sed -n 1p "$D/stop.jsonl" > "$TMP/s1"; cat "$TMP/s1" "$TMP/s1" > "$D/stop.jsonl"
out="$(bash "$B" check "$D")"; rc=$?
ok "a reply mismatch (the model quotes the decoy): FAIL" "$rc:$(grep -c 'reply mismatch' <<<"$out")" "1:1"
jq -cn --rawfile m "$D/block.md" '{last_assistant_message: $m}' >> "$TMP/s2"; cat "$TMP/s1" "$TMP/s2" > "$D/stop.jsonl"
: > "$D/display.jsonl"
out="$(bash "$B" check "$D")"; rc=$?
ok "a hook that never fired: FAIL" "$rc:$(grep -c 'the hook never fired' <<<"$out")" "1:1"
printf '{}\n' > "$D/display.jsonl"; cp "$TMP/a-short.raw" "$D/capture.raw"
ok "rows missing from the screen: FAIL" "$(bash "$B" check "$D" | grep -c '1/3 rows on screen')" 1

echo "== spike B's hook: one flush at a time, the shape 2.1.340 sends =="
disp() { printf '%s' "$1" | bash "$B" display "$D/block.md"; }
got="$(disp '{"delta":"ℹ️ **Needs you:**\n","final":false,"index":0}' | jq -r '.hookSpecificOutput.displayContent')"
ok "the heading flush becomes the whole block" "$([ "$got" = "$(cat "$D/block.md")" ] && echo same || echo differ)" same
ok "a decoy row flush is replaced by nothing" \
   "$(disp '{"delta":"- #1 ✅ **prom** — DECOY-ROW `prom 1`","final":true,"index":1}' | jq -r '.hookSpecificOutput | "\(.hookEventName):\(.displayContent | length)"')" "MessageDisplay:0"
ok "a prose flush gets no output at all" "$(disp '{"delta":"Plain prose.\n","final":true,"index":0}' | wc -c | tr -d ' ')" 0

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
