#!/usr/bin/env bash
#
# tick-cost-version.test.sh — lib/tick-cost.sh records the running plugin.json version as the last
# field of every ticks.tsv row (idle and full, with and without why/breakdown), `unknown` when
# plugin.json is missing or unreadable, and tick_cost_version reads it back: a row written before the
# field (7, 8 or 9 columns) reads `unknown`. Reasoning: loopd-core/task-035, D113.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/tickcostver.XXXXXX")" || { echo "tick-cost-version.test: mktemp failed" >&2; exit 2; }
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

P="$TMP/plugin"; mkdir -p "$P/scripts/lib" "$P/.claude-plugin"
cp "$REPO/plugin/scripts/bundle-paths.sh" "$P/scripts/"; cp "$REPO/plugin/scripts/lib/tick-cost.sh" "$P/scripts/lib/"
printf '{\n  "name": "loopd",\n  "version": "9.8.7",\n  "x": { "version": "0.0.1" }\n}\n' > "$P/.claude-plugin/plugin.json"
B="$TMP/bundle"; mkdir -p "$B"
TC="$B/.loopd/.tick-cost/ticks.tsv"
rec() { bash -c '. "$1/scripts/bundle-paths.sh" && . "$1/scripts/lib/tick-cost.sh" && shift && record_cost "$@"' _ "$P" "$B" "$@"; }
ver() { bash -c '. "$1/scripts/bundle-paths.sh" && . "$1/scripts/lib/tick-cost.sh" && tick_cost_version "$2"' _ "$P" "$1"; }
nf() { tail -1 "$TC" | awk -F'\t' '{ print NF }'; }

echo "== record_cost appends the plugin.json version last =="
rec tick-a 0 0 0 idle;                        ok "idle row: 8 fields, version last" "$(nf):$(tail -1 "$TC" | cut -f7,8)" "8:idle	version=9.8.7"
rec tick-b 5 2 9 full "rc=1 · x";             ok "full row with why: 9 fields" "$(nf):$(tail -1 "$TC" | cut -f8,9)" "9:rc=1 · x	version=9.8.7"
rec tick-c 5 2 9 full "" "input=3 turns=2";   ok "full row with breakdown: why -, 10 fields" "$(nf):$(tail -1 "$TC" | cut -f8-10)" "10:-	input=3 turns=2	version=9.8.7"
ok "columns 1-4 and 7 unmoved" "$(tail -1 "$TC" | cut -f1-4,7)" "tick-c	5	2	9	full"
ok "tick_cost_version reads a new row" "$(ver "$(tail -1 "$TC")")" 9.8.7

echo "== an unreadable or missing plugin.json writes unknown =="
chmod 000 "$P/.claude-plugin/plugin.json"
if [ -r "$P/.claude-plugin/plugin.json" ]; then echo "  SKIP  an unreadable plugin.json (running as root)"
else rec tick-d 0 0 0 idle; ok "unreadable: version=unknown, row still written" "$(tail -1 "$TC" | cut -f1,8)" "tick-d	version=unknown"; fi
rm -f "$P/.claude-plugin/plugin.json"; rec tick-e 0 0 0 idle
ok "missing: version=unknown" "$(tail -1 "$TC" | cut -f1,8)" "tick-e	version=unknown"
ok "…and reads back unknown" "$(ver "$(tail -1 "$TC")")" unknown

echo "== a row written before the field reads unknown =="
ok "7 columns"  "$(ver "$(printf 'tick-o\t1\t1\t1\tx\t0\tidle')")" unknown
ok "8 columns"  "$(ver "$(printf 'tick-o\t1\t1\t1\tx\t0\tfull\trc=1')")" unknown
ok "9 columns"  "$(ver "$(printf 'tick-o\t1\t1\t1\tx\t0\tfull\t-\tinput=3 turns=2')")" unknown
ok "an empty row" "$(ver "")" unknown
ok "a bare version= field" "$(ver "$(printf 'tick-o\t1\t1\t1\tx\t0\tidle\tversion=')")" unknown

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
