#!/usr/bin/env bash
#
# ledger-close.test.sh — `plugin/scripts/ledger-close.sh`, the tick ledger's close writer moved out
# of `tick-delta.sh record --close` (loopd-core task-016): the close cases run against the new script,
# the forwarder answers byte-for-byte the same, the close is offline with `gh` and `git` as traps,
# and its own lines name no PR reader, so `tick-reap.sh` reaches none from `reply.sh`'s gate walk.
# Fixtures live under mktemp. ok() compares actual to expected.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$REPO/plugin/scripts/bundle-paths.sh"
LC="$REPO/plugin/scripts/ledger-close.sh"
TD="$REPO/plugin/scripts/tick-delta.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/ledgerclose.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
ledger() { mkdir -p "$1/$AB_DIR"; printf '* TICK 2026-09-01T00:00:00Z by me open: go\n' > "$1/$AB_LEDGER"; }

echo "== usage, and the cross-flag refusals tick-delta.sh keeps =="
ledger "$TMP/u"
ok "no TEXT is usage (3)"                       "$(bash "$LC" >/dev/null 2>&1; echo $?)" 3
ok "an unknown flag is usage (3)"               "$(bash "$LC" x --instance "$TMP/u" --idle >/dev/null 2>&1; echo $?)" 3
ok "a flag with no value is usage (3)"          "$(bash "$LC" x --instance "$TMP/u" --tick >/dev/null 2>&1; echo $?)" 3
ok "an empty summary is usage (3), nothing written" "$(bash "$LC" "" --instance "$TMP/u" >/dev/null 2>&1; echo $?):$(grep -c 'close:' "$TMP/u/$AB_LEDGER")" 3:0
ok "…named with the ledger-close: prefix"       "$(bash "$LC" "" --instance "$TMP/u" 2>&1 | grep -c '^ledger-close: ')" 1
ok "no such instance is exit 2"                 "$(bash "$LC" x --instance "$TMP/none" >/dev/null 2>&1; echo $?)" 2
mkdir -p "$TMP/nol"
ok "no ledger is exit 2, and none is created"   "$(bash "$LC" x --instance "$TMP/nol" >/dev/null 2>&1; echo $?):$(ls -A "$TMP/nol" | wc -l | tr -d ' ')" 2:0
ok "tick-delta.sh: --idle with --close is still usage (3)" "$("$TD" record --instance "$TMP/u" --idle --close x >/dev/null 2>&1; echo $?)" 3
ok "tick-delta.sh: a usage flag without --close is still usage (3)" "$("$TD" record --instance "$TMP/u" --tokens 5 >/dev/null 2>&1; echo $?)" 3
ok "…and neither wrote a close"                 "$(grep -c 'close:' "$TMP/u/$AB_LEDGER")" 0

echo "== refusals: ledger grammar, a home path, nothing open =="
ledger "$TMP/fc"
for bad in 'tick-20261113T084450Z-d9ad ended' 'x idle — fingerprint unchanged (tick-delta) · y' 'x open: y' 'x close: y' 'x * TICK y' 'x · facts: dispatched=1' 'see ~/x'; do
  ok "a summary is refused: ${bad:0:22}…"       "$(bash "$LC" "$bad" --instance "$TMP/fc" >/dev/null 2>&1; echo $?):$(grep -c 'close:' "$TMP/fc/$AB_LEDGER")" 1:0
done
bash "$LC" "first" --instance "$TMP/fc" >/dev/null 2>&1
ok "a second close of the one entry is refused" "$(bash "$LC" again --instance "$TMP/fc" 2>&1 | grep -c 'already carries a close')" 1
ok "a --tick naming no open entry is refused (1)" "$(bash "$LC" x --instance "$TMP/fc" --tick 2026-01-01T00:00:00Z >/dev/null 2>&1; echo $?)" 1

echo "== beside its open line, in whichever file holds it (D3) =="
SH2="$TMP/shard2"; mkdir -p "$SH2/$AB_LEDGER_DIR"
printf '* TICK 2026-11-20T08:00:00Z by me open: a full tick\n* TICK 2026-11-20T08:00:00Z by me close: done\n* TICK 2026-11-30T23:59:00Z by me open: go\n* TICK 2026-11-30T23:59:30Z by me idle — fingerprint unchanged (tick-delta)\n' > "$SH2/$AB_LEDGER_DIR/2026-11.md"
printf '# Awaiting\n' > "$SH2/$AB_AWAITING"; touch -t 202611010000 "$SH2/$AB_AWAITING"
out="$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z bash "$LC" "closed after the month turned" --instance "$SH2")"
ok "a close at 2026-12-01 finds the 2026-11 open line, and names that shard" "$out" "closed: 2026-11-30T23:59:00Z — commit $AB_LEDGER_DIR/2026-11.md"
ok "…right after its open line, with the skipped-render note" \
   "$(awk '/open: go/{o=NR} /close: closed after the month turned; awaiting not rendered by 2026-11-20T08:00:00Z/{c=NR} END{print c-o}' "$SH2/$AB_LEDGER_DIR/2026-11.md")" 1
printf '* TICK 2026-11-30T23:50:00Z by me open: one\n' >> "$SH2/$AB_LEDGER_DIR/2026-11.md"
printf '* TICK 2026-12-01T00:00:01Z by me open: two\n' > "$SH2/$AB_LEDGER_DIR/2026-12.md"
cp -R "$SH2/$AB_LEDGER_DIR" "$TMP/shard2.before"
ok "two open entries are AMBIGUOUS, nothing written" \
   "$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z bash "$LC" x --instance "$SH2" 2>&1 | grep -c 'more than one open'):$(diff -r "$SH2/$AB_LEDGER_DIR" "$TMP/shard2.before" >/dev/null && echo same || echo changed)" 1:same
ok "…--tick picks the one it names" \
   "$(TICK_LEDGER_NOW=2026-12-01T00:00:05Z bash "$LC" x --instance "$SH2" --tick 2026-12-01T00:00:01Z)" "closed: 2026-12-01T00:00:01Z — commit $AB_LEDGER_DIR/2026-12.md"
ok "…the other shard untouched" "$(diff -q "$SH2/$AB_LEDGER_DIR/2026-11.md" "$TMP/shard2.before/2026-11.md" >/dev/null && echo same || echo changed)" same

echo "== the facts fragment and the usage suffix =="
F="$TMP/facts"; ledger "$F"; mkdir -p "$F/$AB_TICK_START"
printf 'tick 2026-09-01T00:00:00Z\n · facts: dispatched=1 done=0 cancelled=0 merged=0 refined=0\n' > "$F/$AB_TICK_START/facts"
bash "$LC" "s" --instance "$F" --tokens 1200 --tools 3 --duration-ms 60000 >/dev/null 2>&1
ok "the facts fragment precedes the usage suffix" "$(grep -c '^\* TICK 2026-09-01T00:00:00Z by me close: s · facts: dispatched=1 done=0 cancelled=0 merged=0 refined=0 · usage tokens=1200 tools=3 ms=60000$' "$F/$AB_LEDGER")" 1
ok "…and the facts file is deleted"             "$([ -e "$F/$AB_TICK_START/facts" ] && echo kept || echo gone)" gone

echo "== the forwarder: tick-delta.sh record --close answers as ledger-close.sh does =="
mkdir -p "$TMP/p1" "$TMP/p2"
for d in p1 p2; do ledger "$TMP/$d"; printf '* TICK 2026-09-02T00:00:00Z by you open: two\n' >> "$TMP/$d/$AB_LEDGER"; done
a="$("$TD" record --instance "$TMP/p1" --close "same words" --tick 2026-09-02T00:00:00Z --tokens 5 --tools 1 --duration-ms 900 2>&1; echo "rc=$?")"
b="$(bash "$LC" "same words" --instance "$TMP/p2" --tick 2026-09-02T00:00:00Z --tokens 5 --tools 1 --duration-ms 900 2>&1; echo "rc=$?")"
ok "same stdout and exit"                       "$a" "$b"
ok "…and the same ledger bytes"                 "$(cmp -s "$TMP/p1/$AB_LEDGER" "$TMP/p2/$AB_LEDGER" && echo same || echo differs)" same
ok "…a refusal exits the same too"              "$("$TD" record --instance "$TMP/p1" --close "x open: y" >/dev/null 2>&1; echo $?):$(bash "$LC" "x open: y" --instance "$TMP/p2" >/dev/null 2>&1; echo $?)" 1:1

echo "== offline: gh and git are traps =="
BIN="$TMP/bin"; mkdir -p "$BIN"; SENTINEL="$TMP/touched"
for t in gh git; do printf '#!/usr/bin/env bash\necho "$0" >> "%s"; exit 99\n' "$SENTINEL" > "$BIN/$t"; chmod +x "$BIN/$t"; done
ledger "$TMP/off"
ok "it closes with gh and git trapped"          "$(PATH="$BIN:$PATH" bash "$LC" "offline" --instance "$TMP/off" --tokens 9 --tools 9 --duration-ms 9 >/dev/null 2>&1; echo $?)" 0
ok "…and neither was called"                    "$([ -f "$SENTINEL" ] && echo called || echo no)" no

echo "== its own lines name no PR reader (comments stripped) =="
code() { sed -e 's/^[[:space:]]*#.*$//' -e 's/[[:space:]]#[^"'\'']*$//' "$1"; }
ok "no tick-delta.sh, core-shim.sh, forge-pr.sh, git or gh" \
   "$(code "$LC" | grep -cwE 'tick-delta\.sh|core-shim\.sh|forge-pr\.sh|git|gh')" 0
printf '%s\n' '#!/usr/bin/env bash' '# git and gh in a comment are fine' 'x="$(gh api x)"' > "$TMP/mutant.sh"
ok "…and the check catches one on a code line"  "$(code "$TMP/mutant.sh" | grep -cwE 'tick-delta\.sh|core-shim\.sh|forge-pr\.sh|git|gh')" 1
ok "tick-reap.sh closes through ledger-close.sh, not tick-delta.sh" \
   "$(code "$REPO/plugin/scripts/tick-reap.sh" | grep -c 'ledger-close\.sh'):$(code "$REPO/plugin/scripts/tick-reap.sh" | grep -c 'tick-delta\.sh')" 1:0

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
