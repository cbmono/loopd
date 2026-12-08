#!/usr/bin/env bash
#
# ledger-close.sh — closes one tick's ledger entry: `* TICK <ts> <by> close: TEXT` beside its `open:` line.
#
#   Usage: ledger-close.sh TEXT [--instance DIR] [--tick ISO] [--tokens N] [--tools N] [--duration-ms N]
#
# The contract and its reasoning are tick-delta.sh's `record --close`, which forwards here. Offline
# and reads no PR: tick-reap.sh closes a dead tick's entry from reply.sh's gate walk (tests/core.test.sh).
# Prints `closed: <ts> — commit <file>`. Exit 0 closed · 1 refused · 2 cannot answer · 3 usage.
# GENERIC PLUGIN FILE — verified by tests/ledger-close.test.sh and tests/tick-delta.test.sh.
set -uo pipefail
unset CDPATH
. "$(dirname "${BASH_SOURCE[0]:-$0}")/bundle-paths.sh" || exit 2
. "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/tick-ledger.sh" || exit 2

usage() {
  echo "Usage: $(basename "$0") TEXT [--instance DIR] [--tick ISO] [--tokens N] [--tools N] [--duration-ms N]" >&2
  exit 3
}

[ "$#" -gt 0 ] || usage
close="$1"; shift
inst="."; tick=""; tokens=""; tools=""; ms=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance|--tick|--tokens|--tools|--duration-ms)
      [ $# -ge 2 ] || { echo "ledger-close: $1 needs a value" >&2; exit 3; }
      case "$1" in
        --instance)    inst="$2" ;;
        --tick)        tick="$2" ;;
        --tokens)      tokens="$2" ;;
        --tools)       tools="$2" ;;
        --duration-ms) ms="$2" ;;
      esac
      shift 2 ;;
    *) usage ;;
  esac
done
[ -d "$inst" ] || { echo "ledger-close: no such instance directory: $inst" >&2; exit 2; }

REASON="$inst/$AB_TICK_START/digest-stderr"
FACTS="$inst/$AB_TICK_START/facts"
fail2() { printf 'CANNOT ANSWER: %s — run the full tick.\n' "$1" >&2; exit 2; }
oneline() { printf '%s' "$1" | tr '\n\t' '  ' | sed -e 's/  */ /g' -e 's/^ //' -e 's/ $//'; }

files="$(tick_ledger_files "$inst")" || fail2 "could not read the tick ledger under $inst"
[ -n "$files" ] || fail2 "no tick ledger under $inst ($AB_LEDGER, $AB_LEDGER_DIR/)"
LEDGER=(); while IFS= read -r f; do LEDGER+=("$f"); done <<<"$files"
close="$(printf '%s' "$close" | tr '\n\t' '  ' | sed -e 's/  */ /g' -e 's/^ //' -e 's/ $//')"
case "$close" in
  '') echo "ledger-close: a close needs a summary" >&2; exit 3 ;;
  *"~/"*) echo "REFUSED: a ledger line carries no path under \`~\` — rewrite the summary." >&2; exit 1 ;;
  # tick-reap.sh reads a close's first token as a tick id, so a summary never forges one.
  *"* TICK"*|*"open:"*|*"close:"*|*"idle — fingerprint"*|*" · facts:"*|tick-[0-9]*)
    echo "REFUSED: the summary carries ledger grammar or opens with a tick id — rewrite the summary." >&2; exit 1 ;;
esac
# Whichever marker comes FIRST decides the line. A summary is free prose and may quote
# the other word, so a plain substring test misfiles the entry it is reading.
found="$(WANT="$tick" awk '
  /^\* TICK / {
    o = index($0, " open: "); c = index($0, " close: ")
    if (c > 0 && (o == 0 || c < o)) { closed[$3] = 1; next }
    if (o > 0) { n++; ts[n] = $3; at[n] = FNR; fl[n] = FILENAME }
  }
  END {
    want = ENVIRON["WANT"]
    for (i = n; i >= 1; i--) {
      if (ts[i] in closed) continue
      if (want != "" && ts[i] != want) continue
      if (++open_n == 1) hit = at[i] " " ts[i] " " fl[i]
    }
    if (open_n > 1)  { print "AMBIGUOUS"; exit }
    if (open_n == 1) { print hit; exit }
    print (n > 0 ? (want != "" ? "NOMATCH" : "CLOSED") : "NOOPEN")
  }
' "${LEDGER[@]}")" || fail2 "could not read the tick ledger under $inst"
case "$found" in
  NOOPEN) echo "REFUSED: no \`open:\` TICK entry in the tick ledger." >&2; exit 1 ;;
  CLOSED) echo "REFUSED: every open TICK entry already carries a close — not double-writing." >&2; exit 1 ;;
  NOMATCH) echo "REFUSED: no open TICK entry at \`$tick\` in the tick ledger — it is already closed, or was never opened." >&2; exit 1 ;;
  AMBIGUOUS) echo "REFUSED: the tick ledger has more than one open TICK entry — pass \`--tick <the timestamp of the open line you wrote>\`; closing the newest could close another tick's entry." >&2; exit 1 ;;
esac
at="${found%% *}"; ts="${found#* }"; LOG="${ts#* }"; ts="${ts%% *}"
[ -w "$LOG" ] || fail2 "no writable $LOG"
by="$(sed -n "${at}p" "$LOG")"; by="${by#\* TICK "$ts"}"; by="${by%% open:*}"
FMT="$(dirname "$0")/agent-usage.sh"
[ -x "$FMT" ] || { echo "ledger-close: $FMT is missing — the one usage form lives there." >&2; exit 2; }
suffix="$("$FMT" fmt --tokens "$tokens" --tools "$tools" --duration-ms "$ms")" \
  || { echo "ledger-close: $FMT could not format the usage numbers." >&2; exit 2; }
line="* TICK $ts$by close: $close"
# A note, never a refusal, and one tick late: step 8 renders AWAITING.md after this close,
# so it is the PREVIOUS full tick (an open and a close at one timestamp; IDLE and reaped
# lines have no pair) that an AWAITING.md older than its open line says skipped the render.
prev="$(CUR="$ts" awk '
  /^\* TICK / {
    o = index($0, " open: "); c = index($0, " close: ")
    if (c > 0 && (o == 0 || c < o)) closed[$3] = 1; else if (o > 0) opened[$3] = 1
  }
  END { for (t in closed) if ((t in opened) && t < ENVIRON["CUR"] && t > best) best = t; print best }
' "${LEDGER[@]}")"
if [ -n "$prev" ] && [ -f "$inst/$AB_AWAITING" ] && ! perl -MTime::Local -e '
     my @s = stat $ARGV[0] or exit 0;
     $ARGV[1] =~ /^(\d+)-(\d+)-(\d+)T(\d+):(\d+):(\d+)Z$/ or exit 0;
     exit($s[9] >= timegm($6, $5, $4, $3, $2 - 1, $1) ? 0 : 1)' "$inst/$AB_AWAITING" "$prev" 2>/dev/null; then
  line="$line; awaiting not rendered by $prev"
fi
if [ "$(sed -n 1p "$FACTS" 2>/dev/null)" = "tick $ts" ]; then
  fx="$(sed -n 2p "$FACTS")"
  n_ids='(=[0-9]+( \[[A-Za-z0-9._/,-]+\])?|=unknown)'
  grep -qE "^ · facts: dispatched$n_ids done$n_ids cancelled=([0-9]+|unknown) merged=([0-9]+( \(tick [0-9]+, attribution unknown [0-9]+\))?|unknown) refined$n_ids\$" <<<"$fx" \
    && line="$line$fx"
fi
[ "$suffix" = "usage UNKNOWN" ] || line="$line · $suffix"
# After the usage suffix, so agent-usage.sh's first `tokens=` match is still the real one.
# Only a reason file written since this tick's open line is this tick's.
if [ -s "$REASON" ] && perl -MTime::Local -e '
     my @s = stat $ARGV[0] or exit 1;
     $ARGV[1] =~ /^(\d+)-(\d+)-(\d+)T(\d+):(\d+):(\d+)Z$/ or exit 1;
     exit($s[9] >= timegm($6, $5, $4, $3, $2 - 1, $1) ? 0 : 1)' "$REASON" "$ts" 2>/dev/null; then
  ia="$(cd "$inst" && pwd)/"; ip="$(cd "$inst" && pwd -P)/"
  case "$inst" in /*) ig="${inst%/}/" ;; *) ig="/" ;; esac
  # Longest prefix first: /tmp/x/ stripped out of /private/tmp/x/ would leave /private.
  rs="$(printf '%s\n' "$ip" "$ia" "$ig" | awk '{ print length($0) "\t" $0 }' | sort -rn | cut -f2- \
    | awk 'NR == FNR { if ($0 != "/") p[++np] = $0; next }
      function strip(s,   i, k) { for (k = 1; k <= np; k++) while ((i = index(s, p[k])) > 0) s = substr(s, 1, i - 1) substr(s, i + length(p[k])); return s }
      NF { out = out (n++ ? "; " : "") strip($0) }
      END { printf "%s", out }' - "$REASON" 2>/dev/null)"
  rs="$(oneline "$rs" | perl -CS -ne 'print substr($_, 0, 300)')"
  [ -n "$rs" ] && line="$line · digest: $rs"
fi
tmp="$LOG.close.$$"
AT="$at" LINE="$line" awk 'NR == ENVIRON["AT"] + 0 { print; print ENVIRON["LINE"]; next } { print }' \
  "$LOG" > "$tmp" || { rm -f "$tmp"; fail2 "cannot write beside $LOG"; }
[ -s "$tmp" ] || { rm -f "$tmp"; fail2 "refusing to replace $LOG with an empty file"; }
grep -qxF -- "$line" "$tmp" || { rm -f "$tmp"; fail2 "line $at of $LOG moved — nothing written"; }
mv "$tmp" "$LOG" || { rm -f "$tmp"; fail2 "cannot replace $LOG"; }
[ "$(sed -n 1p "$FACTS" 2>/dev/null)" = "tick $ts" ] && rm -f "$FACTS"
echo "closed: $ts — commit ${LOG#"$inst/"}"
exit 0
