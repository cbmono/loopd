#!/usr/bin/env bash
#
# in-session-agents.test.sh — `agent-sessions.sh in-session` and what shows it: counts.sh's
# counts.json and the status line's `N working`.
#
# THE PROPERTIES:
#   * AN IN-SESSION SUBAGENT IS SEEN BY ITS TRANSCRIPT'S NEWEST ENTRY. `claude agents` never
#     lists an Agent-tool subagent, so one whose <project dir>/<session>/subagents/agent-<id>.jsonl
#     tail holds a `timestamp` inside the window (120 s) is listed `<agentType> TAB <description>`,
#     the description on one line; an older one is not, even with its file touched now.
#   * THE TAIL IS BOUNDED AND TOLERANT: 256 KiB doubling to 4 MiB, a torn last line or a
#     malformed sibling costs nothing, no timestamp is no row.
#   * ABSENCE IS NOTHING: no project dir, no subagents dir, no meta, a broken meta — no line,
#     exit 0.
#   * DISPLAY ONLY. The status band and counts.json count it as working; `in-flight` and
#     `view --summary`, which the tick and the cap read, do not move.
# Every session here is a fixture under a fake CLAUDE_CONFIG_DIR; nothing real is read.
# Exit 0 pass, 1 fail, 2 setup.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SESS="$REPO/plugin/scripts/agent-sessions.sh"
SL="$REPO/plugin/scripts/status-line.sh"
for f in "$SESS" "$SL"; do [ -f "$f" ] || { echo "in-session-agents.test: $f not found" >&2; exit 2; }; done
command -v python3 >/dev/null 2>&1 || { echo "in-session-agents.test: python3 required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/in-session.XXXXXX")" || { echo "in-session-agents.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export XDG_CACHE_HOME="$TMP/cache" CLAUDE_CONFIG_DIR="$TMP/cfg"

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

# A bundle with an underscore and a dot in its path: Claude Code's key turns both into `-`.
B="$TMP/_my.bundle"
mkdir -p "$B/.loopd" "$B/projects/p/tasks"
printf '{}\n' > "$B/instance.config.json"
# One open task recording a session the listing says is working: in-flight is 1, by it alone.
printf -- '---\ntype: Task\nstatus: in-progress\nsession: aaaa0001\n---\n' > "$B/projects/p/tasks/task-001.md"
printf '[{"sessionId":"aaaa0001-0000-0000-0000-000000000000","state":"working","status":"busy","pid":%s,"cwd":"%s"}]\n' "$$" "$B" \
  > "$TMP/listing.json"
export AB_SESSIONS_LISTING="$TMP/listing.json"

KEY="$(printf '%s' "$B" | LC_ALL=C sed 's/[^A-Za-z0-9]/-/g')"
case "$KEY" in *_*|*.*) echo "in-session-agents.test: key $KEY kept a _ or ." >&2; exit 2 ;; esac
SUB="$CLAUDE_CONFIG_DIR/projects/$KEY/11111111-2222-3333-4444-555555555555/subagents"

ins() { bash "$SESS" in-session "$B" "$@" </dev/null 2>/dev/null; }
rc()  { bash "$SESS" in-session "$B" "$@" </dev/null >/dev/null 2>&1; echo $?; }
flight() { bash "$SESS" in-flight "$B" </dev/null 2>/dev/null; }
summary() { bash "$SESS" view "$B" --summary </dev/null 2>/dev/null; }
sl() { rm -rf "$XDG_CACHE_HOME"; bash "$SL" --instance "$B" --color never </dev/null 2>/dev/null; }
band() { grep -oE '[0-9?]+ working · [0-9?]+ idle · [0-9?]+ dead' <<<"$1"; }
iso() { python3 -c 'import sys, time; t = time.time() + float(sys.argv[1]); print(time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(t)) + ".123Z")' "$1"; }
entry() { printf '{"type":"%s","timestamp":"%s"}\n' "$1" "$2"; }
NOW="$(iso 0)"; OLD="2020-01-01T00:00:00.000Z"
jget() { python3 -c 'import json, sys; d = json.load(open(sys.argv[1])); print(eval(sys.argv[2], {"d": d}))' "$B/.loopd/counts.json" "$1" 2>&1; }

echo "== 1. absence is nothing, exit 0 =="
ok "no project dir: nothing"                 "$(ins)" ""
ok "…exit 0"                                 "$(rc)" 0
mkdir -p "$CLAUDE_CONFIG_DIR/projects/$KEY/11111111-2222-3333-4444-555555555555"
ok "a session with no subagents dir: nothing" "$(ins)" ""
mkdir -p "$SUB"
entry user "$NOW" > "$SUB/agent-a1.jsonl"
ok "a fresh transcript with no meta: nothing" "$(ins)" ""
printf 'not json' > "$SUB/agent-a1.meta.json"
ok "…a broken meta: nothing"                 "$(ins)" ""
ok "…exit 0"                                 "$(rc)" 0

BASE_FLIGHT="$(flight)"; BASE_SUMMARY="$(summary)"
rm -f "$SUB/agent-a1.meta.json" "$SUB/agent-a1.jsonl"
ok "baseline: in-flight counts the recorded session" "$BASE_FLIGHT" 1
ok "baseline: the band, with no subagent"    "$(band "$(sl)")" "1 working · 0 idle · 0 dead"
ok "baseline: counts.json in_session is 0"   "$(jget 'd["sessions"]["in_session"], d["in_session_agents"]')" "(0, [])"

echo "== 2. a fresh transcript is listed; a stale one is not =="
printf '{"agentType":"general-purpose","description":"Design owed line,\\n\\tDELTA and \\"approve\\" mark \\\\ x","toolUseId":"t"}\n' \
  > "$SUB/agent-fresh.meta.json"
entry assistant "$NOW" > "$SUB/agent-fresh.jsonl"
printf '{"agentType":"loopd:qa-reviewer","description":"Old review"}\n' > "$SUB/agent-stale.meta.json"
entry assistant "$OLD" > "$SUB/agent-stale.jsonl"
touch -t 202001010000 "$SUB/agent-stale.jsonl"
want="$(printf 'general-purpose\tDesign owed line, DELTA and "approve" mark \\ x')"
ok "fresh: listed, its description on one line" "$(ins)" "$want"
ok "stale: past the window, not listed"      "$(ins | grep -c qa-reviewer)" 0
ok "--window wide enough lists the stale one too" "$(ins --window 999999999 | grep -c 'qa-reviewer	Old review')" 1
ok "--window takes digits only"              "$(rc --window soon)" 2

echo "== 3. display only: the band counts it, the tick's numbers do not =="
ok "the band counts it as working"           "$(band "$(sl)")" "2 working · 0 idle · 0 dead"
ok "counts.json: sessions.working stays background-only" "$(jget 'd["sessions"]["working"]')" 1
ok "counts.json: sessions.in_session"        "$(jget 'd["sessions"]["in_session"]')" 1
ok "counts.json: the agent, escaped as JSON" "$(jget 'd["in_session_agents"]')" \
   "[{'type': 'general-purpose', 'description': 'Design owed line, DELTA and \"approve\" mark \\\\ x'}]"
ok "in-flight is unchanged by it"            "$(flight)" "$BASE_FLIGHT"
ok "view --summary is unchanged by it"       "$(summary)" "$BASE_SUMMARY"
# A failing listing stays `?`: an in-session agent never turns unknown into a number.
ok "an unknown listing stays ? on the band"  "$(band "$(AB_SESSIONS_LISTING="$TMP/missing.json" sl)")" "? working · ? idle · ? dead"

echo "== 4. the newest entry's timestamp decides, never the mtime =="
rm -f "$SUB"/agent-*
meta() { printf '{"agentType":"t","description":"%s"}\n' "$1" > "$SUB/agent-$1.meta.json"; }
has() { ins | grep -c "	$1\$"; }
meta old13; { entry user "$(iso -1123200)"; entry assistant "$(iso -1123200)"; } > "$SUB/agent-old13.jsonl"
touch "$SUB/agent-old13.jsonl"
ok "a 13-day-old transcript touched now: no row" "$(ins)" ""
ok "…counts.sh CNT_IN_SESSION is 0"          "$(CNT_FRESH=1 bash -c '. "$1/bundle-paths.sh"; . "$1/counts.sh"; ab_counts "$2"; echo "$CNT_IN_SESSION"' _ "$REPO/plugin/scripts" "$B")" 0
ok "…the band shows no in-session working"  "$(band "$(sl)")" "1 working · 0 idle · 0 dead"
ok "…counts.json reads (0, [])"              "$(jget 'd["sessions"]["in_session"], d["in_session_agents"]')" "(0, [])"
ok "…in-flight is unchanged"                 "$(flight)" "$BASE_FLIGHT"
ok "…view --summary is unchanged"            "$(summary)" "$BASE_SUMMARY"
meta recent; entry assistant "$(iso -30)" > "$SUB/agent-recent.jsonl"; touch -t 202001010000 "$SUB/agent-recent.jsonl"
ok "a last entry inside the window: listed"  "$(ins --window 999999999 | grep -c '	recent$')" 1
touch "$SUB/agent-recent.jsonl"
ok "…and with its mtime now"                 "$(has recent)" 1
ok "…under TZ=Asia/Tokyo too"                "$(TZ=Asia/Tokyo ins | grep -c '	recent$')" 1
meta future; entry assistant "$(iso 3600)" > "$SUB/agent-future.jsonl"
ok "a future timestamp is listed"            "$(has future)" 1
meta maxts; { entry assistant "$NOW"; entry attachment "$(iso -600)"; } > "$SUB/agent-maxts.jsonl"
ok "the largest timestamp wins, not the last line" "$(has maxts)" 1
meta big; { entry user "$OLD"
  python3 -c 'import sys; print("{\"type\":\"assistant\",\"timestamp\":\"%s\",\"pad\":\"%s\"}" % (sys.argv[1], "x" * 300000))' "$NOW"; } \
  > "$SUB/agent-big.jsonl"
ok "a fresh final entry over 256 KiB: listed" "$(has big)" 1
meta torn; { entry assistant "$NOW"; printf '{"type":"assistant","timestamp":"20'; } > "$SUB/agent-torn.jsonl"
ok "a torn last line after a fresh entry: listed" "$(has torn)" 1
meta nots; printf '{"type":"user"}\n{"type":"assistant","message":{"timestamp":"%s"}}\n' "$NOW" > "$SUB/agent-nots.jsonl"
ok "no timestamped entry: no row"            "$(has nots)" 0
meta deep; { python3 -c 'print("[" * 100000 + "]" * 100000)'; entry assistant "$NOW"; } > "$SUB/agent-deep.jsonl"
ok "a line too deep to parse is no timestamp: listed" "$(has deep)" 1
meta frag; { entry user "$OLD"; python3 -c 'import sys
o = "{\"type\":\"assistant\",\"timestamp\":\"%s\",\"pad\":\"\"}" % sys.argv[1]
o = o[:-2] + "x" * (262143 - len(o)) + o[-2:]
print("x" * 1000 + o)' "$NOW"; } > "$SUB/agent-frag.jsonl"
ok "a leading fragment that parses is dropped: no row" "$(has frag)" 0
meta 0bad; { printf 'not json\n[1]\n\377\376\n'; printf '{"timestamp":12345}\n{"timestamp":null}\n{"timestamp":"soon"}\n'; } > "$SUB/agent-0bad.jsonl"
python3 -c 'print("[" * 100000 + "]" * 100000)' > "$SUB/agent-0deep.meta.json"; entry assistant "$NOW" > "$SUB/agent-0deep.jsonl"
meta 1good; entry assistant "$NOW" > "$SUB/agent-1good.jsonl"
ok "a malformed transcript or meta: no row, exit 0" "$(has 0bad):$(ins | grep -c 0deep):$(rc)" 0:0:0
ok "…its later sibling is still listed"      "$(has 1good)" 1

echo
echo "in-session-agents: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
