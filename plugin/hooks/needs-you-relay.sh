#!/usr/bin/env bash
#
# needs-you-relay.sh — Stop hook (loopd PLUGIN), the owner's main session only. When the reply
# carries a `ℹ️ **Needs you:**` block, compares its row lines with `needs-you-block.sh --rows-only`
# over AWAITING.md read now, `- #N` --extra rows after them allowed; on a difference appends one line to .loopd/needs-you-relay.log
# (ignored by the seed's `*.log`, pruned to the last 200 lines). Notes only: no output, no
# refusal, no gh, no Python; always exit 0. Silent outside a bundle root, for a tick or role
# session (`agent_id` or `agent_type` set), and without jq.
# Reasoning: loopd-core task-011 Q6.
set -uo pipefail
unset CDPATH

payload="$(cat 2>/dev/null)" || exit 0
command -v jq >/dev/null 2>&1 || exit 0
dir="$(cd -P -- "${CLAUDE_PROJECT_DIR:-$PWD}" 2>/dev/null && pwd -P)" || exit 0
[ -f "$dir/instance.config.json" ] || exit 0
meta="$(printf '%s' "$payload" | jq -r '[(.hook_event_name // ""), (.agent_id // ""), (.agent_type // ""), (.session_id // "")] | map(tostring) | join("\u001f")' 2>/dev/null)" || exit 0
IFS=$'\037' read -r ev aid atype sid <<<"$meta"
[ "$ev" = Stop ] && [ -z "$aid" ] && [ -z "$atype" ] || exit 0
reply="$(printf '%s' "$payload" | jq -r '.last_assistant_message // ""' 2>/dev/null)" || exit 0

rows() { awk '{ sub(/[ \t\r]+$/, "") } /^- / || /^[0-9]+\. /' ; }
printf '%s\n' "$reply" | tr -d '\r' | grep -qxF 'ℹ️ **Needs you:**' || exit 0
got="$(printf '%s\n' "$reply" | awk '
  { sub(/[ \t\r]+$/, "") }
  $0 == "ℹ️ **Needs you:**" { on = 1; next }
  on && (/^ℹ️ \*\*/ || /^#/) { on = 0 }
  on' | rows)"

page="$(bash "$(dirname "$0")/../scripts/needs-you-block.sh" --instance "$dir" --rows-only 2>/dev/null)"; rc=$?
case "$rc" in 0) want="$(printf '%s\n' "$page" | rows)" ;; 1) want="" ;; *) exit 0 ;; esac
[ "$got" = "$want" ] && exit 0
n="$(printf '%s' "$want" | grep -c '^')"
[ "$(printf '%s\n' "$got" | head -n "$n")" = "$want" ] && ! printf '%s\n' "$got" | tail -n "+$((n + 1))" | grep -qvE '^- #[0-9]+ ' && exit 0

kind=rows
printf '%s\n' "$got" | grep -qE '^[0-9]+\. ' && kind=composed
ng=0; nw=0; [ -z "$got" ] || ng="$(printf '%s\n' "$got" | wc -l | tr -d ' ')"
[ -z "$want" ] || nw="$(printf '%s\n' "$want" | wc -l | tr -d ' ')"
first="$(awk 'NR == FNR { w[FNR] = $0; n = FNR; next } { g[FNR] = $0; m = FNR }
  END { k = (n > m ? n : m); for (i = 1; i <= k; i++) if (w[i] != g[i]) { print i; exit } }' \
  <(printf '%s\n' "$want") <(printf '%s\n' "$got"))"

. "$(dirname "$0")/../scripts/bundle-paths.sh" 2>/dev/null || exit 0
log="$dir/$AB_DIR/needs-you-relay.log"
[ -d "$dir/$AB_DIR" ] || exit 0
printf '%s session=%s deviation: %s · page %s rows · reply %s rows · first difference at row %s\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(printf '%s' "$sid" | tr -cd 'A-Za-z0-9_-')" "$kind" "$nw" "$ng" "${first:-?}" >> "$log" 2>/dev/null || exit 0
if [ "$(wc -l < "$log" | tr -d ' ')" -gt 200 ]; then
  tail -n 200 "$log" > "$log.$$" 2>/dev/null && mv -f "$log.$$" "$log" 2>/dev/null
  rm -f "$log.$$" 2>/dev/null
fi
exit 0
