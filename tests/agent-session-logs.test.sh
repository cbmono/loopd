#!/usr/bin/env bash
#
# agent-session-logs.test.sh — `agent-sessions.sh logs`: control sequences are rendered away,
# the output is a bounded tail (200 lines, 16 KB, `--lines <n>`) closed by one line saying what
# was cut, and the exit codes are the CLI's. `claude` is a PATH stub; offline.
# Reasoning: loopd-core/task-076.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SESS="$REPO/plugin/scripts/agent-sessions.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sesslogs.XXXXXX")" || { echo "agent-session-logs.test: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

mkdir -p "$TMP/bin" "$TMP/cfg" "$TMP/none"
cat > "$TMP/bin/claude" <<'STUB'
#!/usr/bin/env bash
[ "$1" = logs ] || exit 9
printf '%s\n' "$2" > "$ARGS"
cat "$OUT"
[ "$RC" = 0 ] || echo "No session matching '$2'" >&2
exit "$RC"
STUB
chmod +x "$TMP/bin/claude"
export OUT="$TMP/out" ARGS="$TMP/args" RC=0 CLAUDE_CONFIG_DIR="$TMP/cfg"
ID=0000aaaa-0000-4000-8000-000000000000
logs() { (cd "$TMP" && PATH="$TMP/bin:$PATH" bash "$SESS" logs "$@" 2>"$TMP/err"); }
bytes() { wc -c < "$1" | tr -d ' '; }
count() { wc -l < "$1" | tr -d ' '; }

echo "== 5 MB with escape codes: both bounds hold =="
python3 - "$OUT" <<'PY'
import sys
with open(sys.argv[1], "w") as f:
    for i in range(60000):
        f.write("\x1b[38;2;1;2;3mline %d\x1b[0m %s\x1b]0;title\x07\r\n" % (i, "y" * 60))
PY
ok "the fixture is over 5 MB" "$([ "$(bytes "$OUT")" -gt 5000000 ] && echo yes || echo no)" yes
logs "$ID" > "$TMP/r"; rc=$?
ok "exit 0" "$rc" 0
ok "the CLI gets the id's first field" "$(cat "$ARGS")" 0000aaaa
ok "200 lines and the closing one" "$(count "$TMP/r")" 201
ok "within 16 KB" "$([ "$(bytes "$TMP/r")" -le 16384 ] && echo yes || echo no)" yes
ok "no control byte but the newline" "$(LC_ALL=C tr -d '\n' < "$TMP/r" | LC_ALL=C tr -cd '\000-\037\177' | wc -c | tr -d ' ')" 0
ok "it is the tail" "$(tail -n 2 "$TMP/r" | head -n 1 | cut -d' ' -f1-2)" "line 59999"
ok "the last line says how much was cut" "$(tail -n 1 "$TMP/r" | sed -E 's/, [0-9]+ of [0-9]+ bytes$/, B/')" \
   "-- agent-sessions logs: cut 59800 of 60000 lines, B"
logs "$ID" --lines 5 > "$TMP/r"
ok "--lines 5 prints five and the closing one" "$(count "$TMP/r")" 6
logs "$ID" --lines 5000 > "$TMP/r"
ok "--lines never lifts the 16 KB bound" "$(b="$(bytes "$TMP/r")"; [ "$b" -le 16384 ] && [ "$b" -gt 16000 ] && echo yes || echo "$b")" yes
python3 -c 'import sys; sys.stdout.write("\x1b[1m" + "z\x1b[0m" * 1000000 + "END")' > "$OUT"
logs "$ID" > "$TMP/r"
ok "5 MB with no newline is bounded too" "$([ "$(bytes "$TMP/r")" -le 16384 ] && grep -c 'zEND$' "$TMP/r")" 1

echo "== a screen dump reads as the screen =="
printf '\033[2J\033[H\033[1mfirst\033[0m\033[10Gcol\r\033[2Bthird\033[1;1HFIRST\033[3;1H\033[Kdone\033[3Cx\033(B\033]8;;u\033\\\302\233' > "$OUT"
ok "cursor moves, overwrites and erases are applied" "$(logs "$ID" | tr '\n' '|')" \
   "FIRST    col||done   x|-- agent-sessions logs: cut 0 of 3 lines, 0 of 23 bytes|"

echo "== exit codes =="
: > "$OUT"
for c in 1 3; do
  RC=$c logs "$ID" >/dev/null; rc=$?
  ok "the CLI failing with $c exits $c" "$rc" "$c"
done
ok "…and its message still reaches stderr" "$(grep -c 'No session matching' "$TMP/err")" 1
for t in bash dirname python3 sed cat grep head awk tr id find; do p="$(command -v "$t")" && ln -s "$p" "$TMP/none/$t"; done
(cd "$TMP" && PATH="$TMP/none" bash "$SESS" logs "$ID" >/dev/null 2>&1); rc=$?
ok "no claude on PATH exits 2" "$rc" 2
for bad in 0 x -1; do logs "$ID" --lines "$bad" >/dev/null; rc=$?; ok "--lines $bad is usage, exit 2" "$rc" 2; done

echo
echo "agent-session-logs: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
