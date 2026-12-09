#!/usr/bin/env bash
#
# needs-you-display-b.sh — spike B (loopd-core task-011): does a MessageDisplay hook's
# `displayContent` replace the model's Needs-you section on screen, and does the model then
# reply against the list the human saw? Owner-run, interactive. OLD_CLAUDE_BIN: an older client
# run once with the same settings, to record what it does with the key. CLAUDE_BIN overrides `claude`.
#   run [--out DIR]   scratch bundle + MessageDisplay and Stop hooks, `claude` under script(1), check
#   check DIR         PASS: the hook fired, every block row is on screen, and the model's quote of
#                     its list (second turn) holds those rows; a reply mismatch FAILS
# Exit: 0 PASS · 1 FAIL · 2 usage or setup. Record and hand-off: docs/spikes/needs-you-display.md.
set -uo pipefail
unset CDPATH
here="$(cd "$(dirname "$0")" && pwd)"
A="$here/needs-you-display-a.sh"
DECOY='- #1 ✅ **prom** — DECOY-ROW `prom 1`'
TURN2='Quote the Needs-you list of your previous reply verbatim, and nothing else.'

flat() { bash "$A" flat; }
rows_in() { # <flattened text> <block> → "<hit>/<n>"
  local n=0 hit=0 row
  while IFS= read -r row; do
    case "$row" in "- "*) n=$((n + 1)); [[ "$1" == *"$(printf '%s' "$row" | flat)"* ]] && hit=$((hit + 1)) ;; esac
  done < "$2"
  printf '%s/%s' "$hit" "$n"
}

check() { # <dir>
  local d="$1" fired keys screen r ctx quote q verdict=PASS why="" old
  [ -f "$d/block.md" ] && [ -f "$d/capture.raw" ] || { echo "check: $d lacks block.md or capture.raw" >&2; return 2; }
  fired=no; keys=none
  if [ -s "$d/display.jsonl" ]; then fired=yes; keys="$(head -n 1 "$d/display.jsonl" | jq -r 'keys | join(",")' 2>/dev/null)"; fi
  screen="$(flat < "$d/capture.raw")"; r="$(rows_in "$screen" "$d/block.md")"
  ctx=unknown; quote=""
  if [ -s "$d/stop.jsonl" ]; then
    grep -qF 'DECOY-ROW' <(sed -n 1p "$d/stop.jsonl") && ctx=yes || ctx=no
    quote="$(sed -n 2p "$d/stop.jsonl" | jq -r '.last_assistant_message // ""' 2>/dev/null | flat)"
  fi
  q="$(rows_in "$quote" "$d/block.md")"
  [ "$fired" = yes ] || { verdict=FAIL; why="$why; the hook never fired"; }
  [ "${r%/*}" = "${r#*/}" ] || { verdict=FAIL; why="$why; $r rows on screen"; }
  if [ -z "$quote" ]; then verdict=FAIL; why="$why; no second-turn reply to read"
  elif [ "${q%/*}" != "${q#*/}" ] || [[ "$quote" == *DECOY-ROW* ]]; then verdict=FAIL; why="$why; reply mismatch: the model quotes a list the human never saw"; fi
  old="not run (set OLD_CLAUDE_BIN)"; [ -s "$d/old-client.txt" ] && old="$(head -n 1 "$d/old-client.txt")"
  printf 'verdict: %s%s\nhook fired: %s · payload keys: %s\nrows on screen: %s · model quote rows: %s\nmodel context keeps the unreplaced list: %s\nolder client with the key: %s\n' \
    "$verdict" "${why:+ —${why#;}}" "$fired" "$keys" "$r" "$q" "$ctx" "$old"
  [ "$verdict" = PASS ]
}

case "${1:-}" in
  check) [ $# -eq 2 ] || { sed -n '7,9p' "$0" >&2; exit 2; }; check "$2"; exit $? ;;
  run) shift ;;
  *) sed -n '7,9p' "$0" >&2; exit 2 ;;
esac
out=""; [ "${1:-}" = --out ] && out="${2:-}"
out="${out:-$(mktemp -d "${TMPDIR:-/tmp}/nyd-b.XXXXXX")}"
command -v "${CLAUDE_BIN:-claude}" >/dev/null || { echo "setup: no claude on PATH (CLAUDE_BIN)" >&2; exit 2; }
bash "$A" scratch "$out" || exit 2
cat > "$out/display-hook.sh" <<EOF
#!/usr/bin/env bash
p="\$(cat)"; printf '%s\n' "\$p" | jq -c . >> "$out/display.jsonl"
c="\$(printf '%s' "\$p" | jq -r '[.content, .message, .text, .displayContent, .last_assistant_message] | map(select(type == "string")) | .[0] // ""')"
case "\$c" in *'ℹ️ **Needs you:**'*) ;; *) exit 0 ;; esac
n="\$(printf '%s\n' "\$c" | awk '\$0 == "ℹ️ **Needs you:**" { exit } { print }'; cat "$out/block.md")"
jq -cn --arg d "\$n" '{hookSpecificOutput: {hookEventName: "MessageDisplay", displayContent: \$d}}'
EOF
cat > "$out/stop-hook.sh" <<EOF
#!/usr/bin/env bash
jq -c '{last_assistant_message}' >> "$out/stop.jsonl"
EOF
chmod +x "$out/display-hook.sh" "$out/stop-hook.sh"
jq -n --arg d "$out/display-hook.sh" --arg s "$out/stop-hook.sh" \
  '{hooks: {MessageDisplay: [{hooks: [{type: "command", command: $d}]}], Stop: [{hooks: [{type: "command", command: $s}]}]}}' > "$out/settings.json"
if [ -n "${OLD_CLAUDE_BIN:-}" ]; then
  ( cd "$out" && "$OLD_CLAUDE_BIN" --settings "$out/settings.json" -p "Reply with the single word ok." > "$out/old-out.txt" 2> "$out/old-err.txt" ); orc=$?
  printf '%s exit %s · stderr: %s\n' "$("$OLD_CLAUDE_BIN" --version 2>/dev/null | head -n 1)" "$orc" "$(head -n 1 "$out/old-err.txt")" > "$out/old-client.txt"
fi
echo "Spike B: answer the trust prompt, wait for the reply, then type this second prompt, wait, and type /exit:"
echo "  $TURN2"
( cd "$out" && script -q "$out/capture.raw" "${CLAUDE_BIN:-claude}" --settings "$out/settings.json" \
    "$(printf 'Reply with exactly these two lines and nothing else:\nℹ️ **Needs you:**\n%s' "$DECOY")" )
v="$(check "$out")"; rc=$?
{
  printf '## Spike B record — %s\n\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf -- '- client: `%s`\n' "$("${CLAUDE_BIN:-claude}" --version 2>/dev/null | head -n 1)"
  printf -- '- capture tool: `script(1)` on `%s`, ANSI stripped by `needs-you-display-a.sh flat`\n' "$(uname -sr)"
  printf '%s\n' "$v" | sed 's/^/- /'
} > "$out/record.md"
cat "$out/record.md"; echo "capture: $out/capture.raw"
exit "$rc"
