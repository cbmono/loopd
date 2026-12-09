#!/usr/bin/env bash
#
# needs-you-display-a.sh — spike A (loopd-core task-011): does a Stop hook's `systemMessage` put
# needs-you-block.sh's block on screen with no model in the path? Owner-run, interactive.
#   run [--out DIR]          scratch bundle + Stop hook, `claude` under script(1), then check
#   check <capture> <block>  PASS when every `- ` row of <block> appears after the `Stop… says:` label,
#                            ANSI, link targets, markdown and all whitespace stripped on both sides
#   flat < text · scratch DIR  the normaliser and the scratch bundle, for needs-you-display-b.sh
# Exit: 0 PASS · 1 FAIL · 2 usage or setup. CLAUDE_BIN overrides `claude`.
# Record and hand-off: docs/spikes/needs-you-display.md.
set -uo pipefail
unset CDPATH
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"

flat() { LC_ALL=C sed -e $'s#\x1b\\[[0-9;?]*[ -/]*[@-~]##g' -e $'s/\x1b\\][^\x07]*\x07//g' -e $'s/\x1b[()][A-Z0-9]//g' | tr -d '\r\n\t ' | LC_ALL=C sed -e 's/\]([^)]*)/]/g' | tr -d '*`[]()' ; }

check() { # <capture> <block>
  [ -f "$1" ] && [ -f "$2" ] || { echo "check: need <capture> <block> files" >&2; return 2; }
  local screen n=0 hit=0 row
  screen="$(LC_ALL=C sed -e $'s#\x1b\\[[0-9;?]*[ -/]*[@-~]##g' "$1" | awk 'f { print; next } /(^|[^A-Za-z])Stop[A-Za-z:]* says:/ { f = 1; sub(/^.*Stop[A-Za-z:]* says:/, ""); print }' | flat)"
  [ -n "$screen" ] || { echo "FAIL: no \`Stop… says:\` label in the capture"; return 1; }
  while IFS= read -r row; do
    case "$row" in "- "*) ;; *) continue ;; esac
    n=$((n + 1))
    if [[ "$screen" == *"$(printf '%s' "$row" | flat)"* ]]; then hit=$((hit + 1)); else echo "missing: $row"; fi
  done < "$2"
  [ "$n" -gt 0 ] || { echo "FAIL: <block> holds no row"; return 1; }
  if [ "$hit" -eq "$n" ]; then echo "PASS: $hit/$n rows after the label"; return 0; fi
  echo "FAIL: $hit/$n rows after the label"; return 1
}

scratch() { # <dir> — a bundle with the deferred fixture page, its block in <dir>/block.md
  mkdir -p "$1/.loopd" && printf '{}\n' > "$1/instance.config.json" \
    && cp "$repo/tests/fixtures/needs-you-block/deferred.md" "$1/.loopd/AWAITING.md" || return 2
  bash "$repo/plugin/scripts/needs-you-block.sh" --instance "$1" > "$1/block.md"
  [ -s "$1/block.md" ] || { echo "setup: needs-you-block.sh printed nothing" >&2; return 2; }
}

record() { # <dir> <spike> <verdict line>
  {
    printf '## Spike %s record — %s\n\n' "$2" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf -- '- client: `%s`\n' "$("${CLAUDE_BIN:-claude}" --version 2>/dev/null | head -n 1)"
    printf -- '- capture tool: `script(1)` on `%s`, ANSI stripped by `%s check`\n' "$(uname -sr)" "$(basename "$0")"
    printf -- '- verdict: %s\n' "$3"
  } > "$1/record.md"
  cat "$1/record.md"
}

case "${1:-}" in
  check) shift; [ $# -eq 2 ] || { sed -n '4,8p' "$0" >&2; exit 2; }; check "$1" "$2"; exit $? ;;
  flat) flat; exit 0 ;;
  scratch) scratch "${2:?}"; exit $? ;;
  run) shift ;;
  *) sed -n '4,8p' "$0" >&2; exit 2 ;;
esac
out=""; [ "${1:-}" = --out ] && out="${2:-}"
out="${out:-$(mktemp -d "${TMPDIR:-/tmp}/nyd-a.XXXXXX")}"
command -v "${CLAUDE_BIN:-claude}" >/dev/null || { echo "setup: no claude on PATH (CLAUDE_BIN)" >&2; exit 2; }
scratch "$out" || exit 2
cat > "$out/stop-hook.sh" <<EOF
#!/usr/bin/env bash
cat >/dev/null
jq -cn --rawfile m "$out/block.md" '{systemMessage: \$m}'
EOF
chmod +x "$out/stop-hook.sh"
jq -n --arg c "$out/stop-hook.sh" '{hooks: {Stop: [{hooks: [{type: "command", command: $c}]}]}}' > "$out/settings.json"
echo "Spike A: answer the trust prompt, wait for the Stop hook's message under the reply, then type /exit."
( cd "$out" && script -q "$out/capture.raw" "${CLAUDE_BIN:-claude}" --settings "$out/settings.json" "Reply with the single word ok." )
v="$(check "$out/capture.raw" "$out/block.md")"; rc=$?
record "$out" A "$v"
echo "capture: $out/capture.raw"
exit "$rc"
