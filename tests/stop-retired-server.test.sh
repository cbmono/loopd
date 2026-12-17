#!/usr/bin/env bash
#
# stop-retired-server.test.sh — the stamp's stop of a retired board server, against stub
# processes shaped like one (`python3 -`, never the deleted board-serve.sh): it stops this
# bundle's, and leaves a stale record, a reused pid, another command line, another bundle's
# record and a symlinked board dir alone. Each stub exits at 120 s, and a watchdog kills it at 130.
#
# ok() follows this directory's convention: it compares actual to expected.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
STOP="$REPO/plugin/scripts/stop-retired-server.sh"
INIT="$REPO/plugin/scripts/init-bundle.sh"
[ -f "$STOP" ] || { echo "stop-retired-server.test: missing $STOP" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "stop-retired-server.test: needs python3" >&2; exit 2; }
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$REPO/plugin/scripts/bundle-paths.sh"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/stop-retired-server.XXXXXX")" \
  || { echo "stop-retired-server.test: mktemp -d failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
PIDS=""
cleanup() { local p; for p in $PIDS; do kill -9 "$p" 2>/dev/null; done; rm -rf "$TMP"; }
trap cleanup EXIT

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}

started() { ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//'; }
alive() {
  kill -0 "$1" 2>/dev/null || { echo gone; return; }
  case "$(ps -o stat= -p "$1" 2>/dev/null)" in *Z*) echo gone ;; *) echo alive ;; esac
}
bundle() { mkdir -p "$TMP/$1/$AB_DIR"; printf '{ "org": "x" }\n' > "$TMP/$1/instance.config.json"; echo "$TMP/$1"; }
# A detached `python3 -` that exits on SIGTERM, as the server does; prints its pid.
STUB='import signal, sys, time; signal.signal(signal.SIGTERM, lambda *_a: sys.exit(0)); time.sleep(120)'
stub() {
  ( python3 - <<<"$STUB" >/dev/null 2>&1 &
    p=$!; ( sleep 130; kill -9 "$p" 2>/dev/null ) >/dev/null 2>&1 &
    echo "$p" )
}
other() { ( sleep 120 >/dev/null 2>&1 & echo $! ); }
record() { # <board dir> <pid> <root> [lstart]
  mkdir -p "$1"
  printf '4%04d\n%s\n%s\nauto\n%s\n' "$2" "$2" "$3" "${4-$(started "$2")}" > "$1/.serve"
}
waitstart() { local i=0; while [ -z "$(started "$1")" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done; sleep 0.3; }

echo "== this bundle's server stops; a second bundle's keeps running =="
A="$(bundle a)"; B="$(bundle b)"
PA="$(stub)"; PB="$(stub)"; PIDS="$PIDS $PA $PB"; waitstart "$PA"; waitstart "$PB"
ok "the stub's command line is the server's shape" "$(ps -o args= -p "$PA" | awk '{print ($2 == "-" && NF == 2) ? "python -" : $0}')" "python -"
record "$A/$AB_BOARD_DIR" "$PA" "$A"; record "$B/$AB_BOARD_DIR" "$PB" "$B"
OUT="$(bash "$STOP" "$A")"; RC=$?
ok "exit 0"                                   "$RC" 0
ok "the matched server is gone"               "$(alive "$PA")" gone
ok "…and the stop says so"                    "$(grep -c "stopped  the retired board server for this bundle (pid $PA" <<<"$OUT")" 1
ok "the second bundle's server keeps running" "$(alive "$PB")" alive
OUT="$(bash "$STOP" "$A")"; RC=$?
ok "a second run: exit 0 and silent"          "$RC:$OUT" "0:"
OUT="$(cd "$B" && bash "$STOP")"
ok "run from the bundle root it stops that one" "$(alive "$PB")" gone

echo "== a stale record is left alone =="
S="$(bundle stale)"; PD="$(other)"; kill "$PD"; wait "$PD" 2>/dev/null
record "$S/$AB_BOARD_DIR" "$PD" "$S" "Mon Jan  1 00:00:00 2024"
OUT="$(bash "$STOP" "$S")"; RC=$?
ok "a dead pid: exit 0, nothing printed"      "$RC:$OUT" "0:"
ok "…and the record is not removed here"      "$([ -f "$S/$AB_BOARD_DIR/.serve" ] && echo kept || echo gone)" kept

echo "== a reused pid is left alone =="
R="$(bundle reused)"; PR="$(stub)"; PIDS="$PIDS $PR"; waitstart "$PR"
record "$R/$AB_BOARD_DIR" "$PR" "$R" "Mon Jan  1 00:00:00 2024"
OUT="$(bash "$STOP" "$R")"; RC=$?
ok "a live pid with another start time: exit 0" "$RC:$OUT" "0:"
ok "…and it keeps running"                    "$(alive "$PR")" alive

echo "== another command line is left alone =="
C="$(bundle cmdline)"; PC="$(other)"; PIDS="$PIDS $PC"; waitstart "$PC"
record "$C/$AB_BOARD_DIR" "$PC" "$C"
OUT="$(bash "$STOP" "$C")"; RC=$?
ok "a matching root and start time, not python3 -" "$RC:$OUT" "0:"
ok "…and it keeps running"                    "$(alive "$PC")" alive

echo "== a record naming another bundle's root is left alone =="
O="$(bundle owner)"; PO="$(stub)"; PIDS="$PIDS $PO"; waitstart "$PO"
record "$O/$AB_BOARD_DIR" "$PO" "$TMP/elsewhere"
OUT="$(bash "$STOP" "$O")"; RC=$?
ok "a copied or committed .serve: exit 0"     "$RC:$OUT" "0:"
ok "…and its process keeps running"           "$(alive "$PO")" alive

echo "== a symlinked board dir is refused =="
L="$(bundle link)"; PL="$(stub)"; PIDS="$PIDS $PL"; waitstart "$PL"
record "$TMP/linked-target" "$PL" "$L"
ln -s "$TMP/linked-target" "$L/$AB_BOARD_DIR"
OUT="$(bash "$STOP" "$L")"; RC=$?
ok "exit 3"                                   "$RC" 3
ok "…naming the refusal"                      "$(grep -c "refuse  $AB_BOARD_DIR is a symlink" <<<"$OUT")" 1
ok "…and the process it names keeps running"  "$(alive "$PL")" alive
rm "$L/$AB_BOARD_DIR"; mkdir -p "$L/$AB_BOARD_DIR"
ln -s "$TMP/linked-target/.serve" "$L/$AB_BOARD_DIR/.serve"
OUT="$(bash "$STOP" "$L")"; RC=$?
ok "a symlinked .serve: exit 3"               "$RC" 3
ok "…and the process keeps running"           "$(alive "$PL")" alive

echo "== outside a bundle: silent =="
mkdir -p "$TMP/plain"
OUT="$(bash "$STOP" "$TMP/plain")"; RC=$?
ok "no instance.config.json: exit 0, nothing printed" "$RC:$OUT" "0:"

echo "== the stamp /loopd:update runs stops it =="
U="$(bundle stamp)"; V="$(bundle stamp-other)"
PU="$(stub)"; PV="$(stub)"; PIDS="$PIDS $PU $PV"; waitstart "$PU"; waitstart "$PV"
record "$U/$AB_BOARD_DIR" "$PU" "$U"; record "$V/$AB_BOARD_DIR" "$PV" "$V"
OUT="$(bash "$INIT" --verbose "$U" </dev/null 2>&1)"
ok "init-bundle.sh stops this bundle's server" "$(alive "$PU")" gone
ok "…and reports it"                          "$(grep -c 'stopped  the retired board server' <<<"$OUT")" 1
ok "…while the second bundle's keeps running" "$(alive "$PV")" alive

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
