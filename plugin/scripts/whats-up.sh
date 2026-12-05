#!/usr/bin/env bash
#
# whats-up.sh — reprint AWAITING.md's rows as a `Needs you:` block under their stored ids
# (`- #7`; a page without ids by position), each ending with its reply as inline code
# (`prom 7`; a reply two rows share gets one combined line), then AWAITING.md's all-at-once
# line, from the instance root, and end every output with one `working:` line. Reads that file,
# `tick-lock.sh status`, `agent-sessions.sh working` (the owner's ask, 2026-11-02: which agents
# are working, on which task) and, under each 🔀 merge row with a token, `merge-line.sh`'s one
# bounded `gh pr view` of that row's PR, nothing else: no task document, no `git`, so it never
# becomes a second status view (docs/conventions.md #3).
#
# Exit: 0 printed (`awaiting: false` or an absent file is off; never created here) · 2 not an
# instance root · 3 AWAITING.md unreadable or not a file. Backs /<plugin>:whats-up; verified by
# tests/whats-up.test.sh.
set -uo pipefail
unset CDPATH
here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$here/bundle-paths.sh" || exit 2
. "$here/counts.sh" || exit 2

# On EXIT, so no path that prints can end without it. Unknown is never `none`.
working_line() {
  local w
  if [ -z "${bundle:-}" ]; then echo "working: unknown — not an instance root"; return; fi
  w="$(bash "$here/agent-sessions.sh" working . </dev/null 2>/dev/null)" \
    || { echo "working: unknown — the session list could not be read"; return; }
  if [ -z "$w" ]; then echo "working: none"
  else echo "working: $(printf '%s\n' "$w" | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 }')"; fi
}
trap working_line EXIT

bundle=""
ab_is_bundle . || { echo "whats-up: run from a control-panel instance root (instance.config.json)."; exit 2; }
bundle=1
f="$AB_AWAITING"

if ! ab_awaiting_on .; then
  echo "The Needs-you queue is off: \"awaiting\": false in instance.config.json. Remove the key (or set it true) and run /${PLUGIN_NAME}:init to turn it back on."
  exit 0
fi
if [ ! -e "$f" ]; then
  echo "The Needs-you queue is off until the next stamp: no $f. /${PLUGIN_NAME}:init recreates it; the next dispatch tick that changes something fills it."
  exit 0
fi
[ -f "$f" ] || { echo "whats-up: $f exists but is not a regular file — remove it, then run /${PLUGIN_NAME}:init."; exit 3; }
[ -r "$f" ] || { echo "whats-up: $f exists but cannot be read — chmod +r $f."; exit 3; }

if ! grep -qE '^##[[:space:]].*Awaiting you' "$f"; then
  echo "The Needs-you queue is on, and not yet filled: the next dispatch tick that changes something writes it."
  exit 0
fi

# The banner's extraction, so the two cannot disagree about which lines are rows.
items="$(awk '/^##[[:space:]].*Awaiting you/ { inblk=1; next }
              inblk && /^##[[:space:]]/       { exit }
              inblk && /^[[:space:]]*\* /     { if (r != "") print r; r = $0; sub(/^[[:space:]]*\* /, "", r); next }
              inblk && r != "" && /^[[:space:]]+[^[:space:]]/ { r = r "\036" $0 }
              END { if (r != "") print r }' "$f")"
deferred="$(awk '/^##[[:space:]].*Awaiting you/ { inblk=1; next }
                 inblk && /^##[[:space:]]/       { exit }
                 inblk && /^[[:space:]]*\* /     { r++ }
                 inblk && r && index($0, " · deferred by grant · grant: ") { d[r] = 1 }
                 END { printf " "; for (i = 1; i <= r; i++) if (i in d) printf "%d ", i }' "$f")"

# The seed writes `Last refreshed: never (…)` mid-line; build-awaiting.sh writes an ISO line.
stamp="$(sed -n 's/.*Last refreshed:[[:space:]]*\([^[:space:]]*\).*/\1/p' "$f" | head -1)"
stamp="${stamp%.}"
case "$stamp" in
  never)
    fresh="Never refreshed: no dispatch tick has changed anything since this file was created." ;;
  *)
    age="age unknown"
    e="$(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$stamp" +%s 2>/dev/null || date -u -d "$stamp" +%s 2>/dev/null)"
    case "$e" in
      ''|*[!0-9]*) ;;
      *) d=$(( $(date -u +%s) - e ))
         if [ "$d" -lt 0 ]; then age="dated in the future — check the clock"; else age="$(( d / 60 )) min ago"; fi ;;
    esac
    fresh="Last refreshed ${stamp:-at an unknown time} ($age) — the last tick that changed something; an idle tick does not restamp it, so this age is not staleness." ;;
esac

if [ -z "$items" ]; then
  echo "Nothing needs you. $fresh"
  exit 0
fi

lock="$(bash "$here/tick-lock.sh" status --instance . 2>&1)"; rc=$?
case "$rc" in
  0) tick="No tick is in flight." ;;
  1) tick="A tick is in flight — this list may be about to change." ;;
  2) tick="No tick is known to be in flight; the lock needs a look: $(printf '%s\n' "$lock" | head -1)" ;;
  5) tick="No tick is in flight: the last one closed, and its lock waits for the reaper —$(printf '%s\n' "$lock" | sed -n 's/^ *Reap it with:/ run/p' | head -1)" ;;
  *) tick="Whether a tick is in flight is unknown: tick-lock.sh status could not answer (exit $rc): $(printf '%s\n' "$lock" | head -1)" ;;
esac

# AWAITING.md links documents bundle-root-relative (`[title](/projects/…)`, SCHEMA.md), which a
# terminal renders as file:///projects/… and opens nothing. Printed here, every such target
# that names a file under this instance becomes its ABSOLUTE path, so the link opens the
# local file the owner edits; URLs and targets that resolve to nothing are left as they are.
inst="$(pwd -P)"
items="$(printf '%s\n' "$items" | awk -v inst="$inst" '
  { line = $0; out = ""
    while (match(line, /\]\(\/[^)]*\)/)) {
      pre = substr(line, 1, RSTART + 1); tgt = substr(line, RSTART + 2, RLENGTH - 3); line = substr(line, RSTART + RLENGTH)
      path = inst tgt
      if ((getline _ < path) >= 0) { close(path); tgt = path }
      out = out pre tgt ")"
    }
    print out line }')"

echo "ℹ️ **Needs you:**"
# Each row under its stored id (`- #7 …`, never an ordered-list number a renderer renumbers)
# when every row has one, else under its position; its reply token, one line per shared
# token (a `deferred by grant` row keeps its own and joins none), then AWAITING.md's all-at-once line.
printf '%s\n' "$items" | awk -v deferred="$deferred" "$(cat "$here/lib/reply-ranges.awk" "$here/lib/row-id.awk" "$here/lib/merge-row.awk")"'
  function tok(v) {
    if (v == "prom" || v == "approve") return "prom"
    if (v == "merge") return "mrg"
    if (v == "close") return "cls"
    if (v == "answer" || v == "unblock" || v == "grant") return "ans"
    if (v == "review") return "ok"
    return ""
  }
  { c = index($0, "\036"); note[NR] = c ? substr($0, c + 1) : ""; gsub(/\036/, "\n", note[NR])
    if (c) $0 = substr($0, 1, c - 1)
    line[NR] = $0; id[NR] = rowid("* " $0); if (id[NR] == "") noid = 1 }
  END {
    for (r = 1; r <= NR; r++) {
      $0 = line[r]; t = ""; m = noid ? r : id[r]
      if ($2 ~ /^\*\*[a-z]+\*\*$/) t = tok(substr($2, 3, length($2) - 4))
      head = noid ? r "." : "- #" m; row = unhead(noid ? $0 : substr(unid("* " $0), 3))
      if (t == "") { printf "%s %s\n", head, row; continue }
      printf "%s %s `%s %d`\n", head, row, t, m
      if ((mk = mergemark("* " line[r], note[r])) != "") print mk
      if (index(deferred, " " r " ")) continue
      if (!(t in n)) order[++k] = t
      nums[t, ++n[t]] = m
    }
    for (i = 1; i <= k; i++) {
      t = order[i]; if (n[t] < 2) continue
      printf "`%s`\n", ranged(t)
    }
  }' | bash "$here/merge-line.sh" --filter
all="$(ab_all_at_once .)"
[ -z "$all" ] || echo "$AB_ALL_AT_ONCE\`$all\`"
echo
echo "$fresh"
echo "$tick"
echo "In-flight work and progress: /${PLUGIN_NAME}:board"
