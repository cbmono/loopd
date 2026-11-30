#!/usr/bin/env bash
# papercuts.sh — the cheap end of the knowledge loop: one line per papercut, appended.
#
#   papercuts.sh add --task <ref> --surface <skill|agent|script>:<name> --note <text>
#   papercuts.sh check | report [--all] | due [--every <days>] | pass | classify --surface <s>
#   papercuts.sh propose --surface <s> --edit <text> | dismiss --surface <s> --reason <text> [--proposed <d>]
#   papercuts.sh progress | resolve --surface <s> --ref <r> [--proposed <d>] | proposals
# Entry shape, one line: `DATE | TASK | KIND:NAME | what hurt` (note 15-160 bytes).
# Exit: 0 clean / a pass is due · 1 refused, named on stderr (or: not due) · 2 unknown
# (usage, an unreadable record). Record: knowledge/papercuts.md, appended, never edited;
# plugin rows: .loopd/upstream-proposals.md. Why: CONVENTIONS.md; ai-bridge-next/task-016.
set -uo pipefail
unset CDPATH
. "$(dirname "${BASH_SOURCE[0]:-$0}")/bundle-paths.sh" || exit 2

NOTE_MIN=15
NOTE_MAX=160

CMD="${1:-}"; [ $# -gt 0 ] && shift
usage() { sed -n '2,10p' "$0" >&2; }
need2() { [ "$1" -ge 2 ] || { echo "papercuts: $2 needs a value" >&2; exit 2; }; }

FILE=""; TASK=""; SURFACE=""; NOTE=""; DATE=""; EVERY=7; ALL=0; EDIT=""; REASON=""; REF=""; PROPOSED=""
while [ $# -gt 0 ]; do
  case "$1" in
    --file)    need2 $# "$1"; FILE="$2";    shift 2 ;;
    --task)    need2 $# "$1"; TASK="$2";    shift 2 ;;
    --surface) need2 $# "$1"; SURFACE="$2"; shift 2 ;;
    --note)    need2 $# "$1"; NOTE="$2";    shift 2 ;;
    --edit)    need2 $# "$1"; EDIT="$2";    shift 2 ;;
    --reason)  need2 $# "$1"; REASON="$2";  shift 2 ;;
    --ref)     need2 $# "$1"; REF="$2";     shift 2 ;;
    --proposed) need2 $# "$1"; PROPOSED="$2"; shift 2 ;;
    --date)    need2 $# "$1"; DATE="$2";    shift 2 ;;
    --every)   need2 $# "$1"; EVERY="$2";   shift 2 ;;
    --all)     ALL=1; shift ;;
    -h|--help) usage; exit 2 ;;
    *) echo "papercuts: unknown argument '$1'" >&2; usage; exit 2 ;;
  esac
done
[ -n "$DATE" ] || DATE="$(date -u +%Y-%m-%d)"
# Shared, the record shards per month so a month goes cold on its own; a single-writer
# bundle keeps the flat file. Readers take BOTH, so neither form loses an entry.
DIR="knowledge/papercuts"
GIVEN="$FILE"
[ -n "$FILE" ] || FILE="knowledge/papercuts.md"
if [ -z "$GIVEN" ] && { [ -d "$DIR" ] || [ -d "$AB_DIR/kb.git" ]; }; then
  FILE="$DIR/${DATE%-*}.md"
fi
sources() {
  [ -n "$GIVEN" ] && { printf '%s\n' "$GIVEN"; return; }
  [ -r "knowledge/papercuts.md" ] && printf '%s\n' "knowledge/papercuts.md"
  find "$DIR" -maxdepth 1 -type f -name '*.md' 2>/dev/null | LC_ALL=C sort
}
printf '%s' "$EVERY" | grep -qE '^[0-9]+$' || { echo "papercuts: --every wants days" >&2; exit 2; }
DATE_RE='^[0-9][0-9][0-9][0-9]-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'
printf '%s' "$DATE" | grep -qE "$DATE_RE" || { echo "papercuts: --date wants YYYY-MM-DD" >&2; exit 2; }
[ -z "$PROPOSED" ] || printf '%s' "$PROPOSED" | grep -qE "$DATE_RE" \
  || { echo "papercuts: --proposed wants YYYY-MM-DD" >&2; exit 2; }

# A wrong root calls every surface instance, which silently opens `pass` — so the root is
# where this file physically lives, CLAUDE_PLUGIN_ROOT must agree, and anything else is refused.
_s="${BASH_SOURCE[0]:-$0}"
while [ -L "$_s" ]; do _t="$(readlink "$_s")"; case "$_t" in /*) _s="$_t" ;; *) _s="$(dirname "$_s")/$_t" ;; esac; done
PLUGIN_ROOT="$(cd -P "$(dirname "$_s")" 2>/dev/null && cd .. && pwd -P)"
ROOT_ERR=""
if [ ! -f "$PLUGIN_ROOT/VERSION" ] || [ ! "$PLUGIN_ROOT/scripts/papercuts.sh" -ef "$_s" ]; then
  ROOT_ERR="'$PLUGIN_ROOT' is not a plugin root (no VERSION, or no scripts/papercuts.sh)"
elif [ -n "${CLAUDE_PLUGIN_ROOT:-}" ] && [ ! "$CLAUDE_PLUGIN_ROOT/scripts/papercuts.sh" -ef "$_s" ]; then
  ROOT_ERR="CLAUDE_PLUGIN_ROOT '$CLAUDE_PLUGIN_ROOT' is not the plugin this script runs from ('$PLUGIN_ROOT')"
fi
need_root() { [ -z "$ROOT_ERR" ] || { echo "papercuts: cannot classify — $ROOT_ERR" >&2; exit 2; }; }
UPSTREAM="$AB_UPSTREAM"
SURFACE_RE='^(skill|agent|script):[A-Za-z0-9][A-Za-z0-9._/-]*$'
MARK_RE='[(]proposed [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][)]$'

trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; printf '%s' "${s%"${s##*[![:space:]]}"}"; }
bytes() { printf '%s' "$1" | LC_ALL=C wc -c | tr -d ' '; }

# Empty output means the line is a valid entry; anything else is why it is not.
bad_entry() {
  local l="$1" d t s n rest b
  case "$l" in *'|'*) : ;; *) printf 'not an entry — wants DATE | TASK | KIND:NAME | what hurt'; return ;; esac
  d="${l%%|*}"; rest="${l#*|}"; t="${rest%%|*}"; rest="${rest#*|}"; s="${rest%%|*}"; n="${rest#*|}"
  case "$n" in *'|'*) printf 'more than 4 fields — a "|" in the note breaks the record'; return ;; esac
  d="$(trim "$d")"; t="$(trim "$t")"; s="$(trim "$s")"; n="$(trim "$n")"
  printf '%s' "$d" | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' \
    || { printf 'field 1 is not an ISO date: "%s"' "$d"; return; }
  [ -n "$t" ] || { printf 'field 2 (task) is empty'; return; }
  printf '%s' "$s" | grep -qE "$SURFACE_RE" \
    || { printf 'field 3 is not skill|agent|script:<name>: "%s"' "$s"; return; }
  b="$(bytes "$n")"
  [ "$b" -ge "$NOTE_MIN" ] || { printf 'field 4 is %s bytes, under the %s floor — say what hurt' "$b" "$NOTE_MIN"; return; }
  [ "$b" -le "$NOTE_MAX" ] || { printf 'field 4 is %s bytes, over the %s ceiling — one line, not a paragraph' "$b" "$NOTE_MAX"; return; }
}

# Everything below `## Entries`, across every shard in name order: candidate lines,
# blanks and pass markers dropped.
region() {
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    awk '/^## Entries[[:space:]]*$/ { f=1; next } f' "$s" 2>/dev/null
  done <<EOF
$(sources)
EOF
}
newest() { sources | tail -1; }
have_record() { [ -n "$(sources)" ]; }
candidates() { region | grep -vE '^[[:space:]]*(<!--|$)' || true; }
since_pass() { region | awk '/^[[:space:]]*<!-- pass /{ n=0; next } { a[n++]=$0 } END{ for(i=0;i<n;i++) print a[i] }' \
               | grep -vE '^[[:space:]]*$' || true; }
last_pass() { region | grep -E '^[[:space:]]*<!-- pass ' | tail -1 \
              | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}' | head -1 || true; }

count() { printf '%s' "$1" | grep -c . || true; }
wellformed() {
  local l
  while IFS= read -r l; do
    [ -n "$l" ] && [ -z "$(bad_entry "$l")" ] && printf '%s\n' "$l"
  done <<<"$1"
  return 0
}
field3() { local r="${1#*|}"; r="${r#*|}"; trim "${r%%|*}"; }

# The KIND prefix never decides: only a name that resolves in the installed plugin does.
owner_of() {
  local k="${1%%:*}" n="${1#*:}" p=""
  [ -z "$ROOT_ERR" ] || { echo unknown; return; }
  case "$n" in ''|*/*) echo instance; return ;; esac
  case "$k" in
    script) p="$PLUGIN_ROOT/scripts/$n"; [ -f "$p" ] || p="$PLUGIN_ROOT/hooks/$n" ;;
    agent)  p="$PLUGIN_ROOT/agents/$n.md" ;;
    skill)  p="$PLUGIN_ROOT/skills/$n/SKILL.md" ;;
  esac
  if [ -n "$p" ] && [ -f "$p" ]; then echo plugin; else echo instance; fi
}

# Plugin surfaces among the given entries with no upstream row dated from the entry to the pass.
held_upstream() {
  local l d s
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    d="$(trim "${l%%|*}")"; s="$(field3 "$l")"
    [ "$(owner_of "$s")" = plugin ] || continue
    awk -F'|' -v s="$s" -v d="$d" -v now="$DATE" -v re="$DATE_RE" -v mk="$MARK_RE" '
      function t(x) { gsub(/^[ \t\r]+|[ \t\r]+$/, "", x); return x }
      /^## Entries[ \t\r]*$/ { e = 1; next }
      e && t($1) ~ re && t($1) >= d && t($1) <= now && t($2) == s \
        && (t($3) == "proposal" || (t($3) == "dismissed" && t($4) !~ mk)) && t($4) != "" { f = 1 }
      END { exit !f }' "$UPSTREAM" 2>/dev/null || printf '%s\n' "$s"
  done <<<"$1" | sort -u
}

# Julian day number — `date -d` and `date -v` disagree across GNU and BSD; arithmetic does not.
days() {
  local y="${1%%-*}" r="${1#*-}" m d a yy mm
  m="${r%%-*}"; d="${r#*-}"; y=$((10#$y)); m=$((10#$m)); d=$((10#$d))
  a=$(( (14 - m) / 12 )); yy=$(( y + 4800 - a )); mm=$(( m + 12*a - 3 ))
  echo $(( d + (153*mm + 2)/5 + 365*yy + yy/4 - yy/100 + yy/400 - 32045 ))
}

# Upstream entries, in file order
scan() {
  [ -r "$UPSTREAM" ] || return 0
  awk -F'|' -v now="$1" -v dre="$DATE_RE" -v sre="$SURFACE_RE" -v mk="$MARK_RE" '
    function t(x) { gsub(/^[ \t\r]+|[ \t\r]+$/, "", x); return x }
    /^## Entries[ \t\r]*$/ { e = 1; next }
    !e || /^[ \t\r]*(<!--|$)/ { next }
    {
      d = t($1); s = t($2); k = t($3); x = t($4); p = ""
      if (NF != 4 || d !~ dre || d > now || s !~ sre || x == "") { bad++; next }
      if (k != "proposal" && match(x, mk)) { p = substr(x, RSTART + 10, 10); x = t(substr(x, 1, RSTART - 1)) }
      if (k == "proposal" || (k == "dismissed" && p == "")) {
        n++; su[n] = s; la[n] = d; tx[n] = x
        if (k == "proposal") { st[n] = "pending"; pd[n] = d; last[s, d] = n } else { st[n] = k; pd[n] = "-" }
      } else if ((k == "in-progress" || k == "done" || k == "dismissed") && x != "" && ((s, p) in last)) {
        i = last[s, p]; st[i] = k; la[i] = d; tx[i] = x
      } else bad++
    }
    END { print "#|" bad + 0; for (i = 1; i <= n; i++) print st[i] "|" su[i] "|" pd[i] "|" la[i] "|" tx[i] }' "$UPSTREAM"
}

case "$CMD" in
  add)
    [ -n "$TASK" ] && [ -n "$SURFACE" ] && [ -n "$NOTE" ] \
      || { echo "papercuts: add wants --task, --surface and --note" >&2; usage; exit 2; }
    case "$TASK$SURFACE$NOTE" in *$'\n'*|*$'\r'*) echo "papercuts: an entry is ONE line" >&2; exit 1 ;; esac
    line="$DATE | $TASK | $SURFACE | $NOTE"
    why="$(bad_entry "$line")"
    [ -z "$why" ] || { echo "papercuts: refused — $why" >&2; exit 1; }
    if [ ! -e "$FILE" ]; then
      mkdir -p "$(dirname "$FILE")" || exit 2
      printf '# Papercuts\n\nOne line per papercut: `DATE | TASK | KIND:NAME | what hurt`.\nAppend with `papercuts.sh add`; never edit or delete a line.\n\n## Entries\n\n' > "$FILE" || exit 2
    fi
    [ -w "$FILE" ] || { echo "papercuts: cannot write '$FILE'" >&2; exit 2; }
    grep -qE '^## Entries[[:space:]]*$' "$FILE" || { echo "papercuts: '$FILE' has no '## Entries' heading" >&2; exit 2; }
    [ -z "$(tail -c 1 "$FILE")" ] || printf '\n' >> "$FILE"
    printf '%s\n' "$line" >> "$FILE" || exit 2
    echo "papercuts: appended to $FILE"
    ;;
  check)
    have_record || { echo "papercuts: no record to read (looked at $FILE and $DIR/)" >&2; exit 2; }
    heading=no
    while IFS= read -r s; do
      [ -n "$s" ] || continue
      grep -qE '^## Entries[[:space:]]*$' "$s" 2>/dev/null && { heading=yes; break; }
    done <<EOF
$(sources)
EOF
    [ "$heading" = yes ] \
      || { echo "papercuts: no '## Entries' heading in any record" >&2; exit 2; }
    n=0; bad=0
    while IFS= read -r l; do
      [ -n "$l" ] || continue
      n=$((n + 1)); why="$(bad_entry "$l")"
      [ -z "$why" ] && continue
      bad=$((bad + 1)); printf 'BAD  %s — %s\n' "$l" "$why" >&2
    done < <(candidates)
    echo "papercuts: $n entries, $bad malformed"
    [ "$bad" -eq 0 ] || exit 1
    ;;
  report)
    have_record || { echo "papercuts: no record to read (looked at $FILE and $DIR/)" >&2; exit 2; }
    if [ "$ALL" -eq 1 ]; then
      src="$(candidates)"; scope="all time"
    else
      src="$(since_pass)"; lp="$(last_pass)"
      scope="since the first entry"; [ -n "$lp" ] && scope="since the $lp pass"
    fi
    good="$(wellformed "$src")"; bad=$(( $(count "$src") - $(count "$good") )); src="$good"
    if [ -z "$src" ]; then echo "papercuts: no entries $scope, $bad malformed"; exit 0; fi
    surfaces="$(printf '%s\n' "$src" | awk -F'|' '{ gsub(/[ \t]/, "", $3); print $3 }' | sort | uniq -c | sort -rn | awk '{ print $2 }')"
    printf '== %s entries · %s surfaces · %s malformed · %s\n' \
      "$(count "$src")" "$(count "$surfaces")" "$bad" "$scope"
    while IFS= read -r s; do
      [ -n "$s" ] || continue
      printf '\n%s  (%s)  %s\n' "$s" \
        "$(printf '%s\n' "$src" | awk -F'|' -v s="$s" '{ k=$3; gsub(/[ \t]/, "", k); if (k == s) n++ } END { print n+0 }')" \
        "$(owner_of "$s")"
      printf '%s\n' "$src" | awk -F'|' -v s="$s" '
        function t(x) { gsub(/^[ \t]+|[ \t]+$/, "", x); return x }
        { k = $3; gsub(/[ \t]/, "", k); if (k == s) printf "  %s  %s  %s\n", t($1), t($2), t($4) }'
    done <<EOF
$surfaces
EOF
    ;;
  due)
    have_record || { echo "papercuts: no record at '$FILE' — nothing to group"; exit 1; }
    pending="$(since_pass | grep -c . || true)"
    lp="$(last_pass)"
    if [ "$pending" -eq 0 ]; then echo "papercuts: 0 entries since the last pass — not due"; exit 1; fi
    if [ -n "$lp" ]; then
      age=$(( $(days "$DATE") - $(days "$lp") ))
      if [ "$age" -lt "$EVERY" ]; then
        echo "papercuts: $pending entries, last pass $lp ($age days ago) — not due for $((EVERY - age)) days"; exit 1
      fi
      echo "papercuts: DUE — $pending entries since the $lp pass ($age days)"
    else
      echo "papercuts: DUE — $pending entries, no pass on record"
    fi
    ;;
  pass)
    need_root
    target="$(newest)"; [ -n "$target" ] || target="$FILE"
    [ -w "$target" ] || { echo "papercuts: cannot write '$target'" >&2; exit 2; }
    src="$(since_pass)"; good="$(wellformed "$src")"
    n="$(count "$good")"; bad=$(( $(count "$src") - n ))
    m="$(printf '%s\n' "$good" | grep . | awk -F'|' '{ gsub(/[ \t]/, "", $3); print $3 }' | sort -u | grep -c . || true)"
    held="$(held_upstream "$good")"
    if [ -n "$held" ]; then
      echo "papercuts: pass refused — no upstream proposal or dismissal for: $(printf '%s' "$held" | tr '\n' ' ')" >&2
      echo "papercuts: write each with 'papercuts.sh propose' or 'dismiss' (into $UPSTREAM), then pass again" >&2
      exit 1
    fi
    [ -z "$(tail -c 1 "$target")" ] || printf '\n' >> "$target"
    printf '<!-- pass %s — %s entries, %s surfaces, %s malformed -->\n' "$DATE" "$n" "$m" "$bad" >> "$target"
    echo "papercuts: marked a pass at $DATE over $n entries, $m surfaces, $bad malformed"
    ;;
  classify)
    [ -n "$SURFACE" ] || { echo "papercuts: classify wants --surface" >&2; usage; exit 2; }
    need_root
    owner_of "$SURFACE"
    ;;
  propose|dismiss|progress|resolve)
    [ -n "$SURFACE" ] || { echo "papercuts: $CMD wants --surface" >&2; usage; exit 2; }
    case "$CMD" in
      propose)  kind=proposal;    flag=--edit;   text="$EDIT" ;;
      dismiss)  kind=dismissed;   flag=--reason; text="$REASON" ;;
      progress) kind=in-progress; flag=--ref;    text="$REF" ;;
      resolve)  kind=done;        flag=--ref;    text="$REF" ;;
    esac
    moves=yes
    if [ "$CMD" = propose ] || { [ "$CMD" = dismiss ] && [ -z "$PROPOSED" ]; }; then moves=no; need_root; fi
    text="$(trim "$text")"
    [ -n "$(trim "${text//$'\xc2\xa0'/}")" ] || { echo "papercuts: refused — $CMD needs a non-empty $flag; nothing written" >&2; exit 1; }
    case "$SURFACE$text" in *$'\n'*|*$'\r'*) echo "papercuts: refused — a row is ONE line" >&2; exit 1 ;; esac
    case "$text" in *'|'*) echo "papercuts: refused — a \"|\" in $flag breaks the row" >&2; exit 1 ;; esac
    today="$(date -u +%Y-%m-%d)"
    [ "$(days "$DATE")" -le "$(days "$today")" ] \
      || { echo "papercuts: refused — --date $DATE is in the future; a row is dated when it is written" >&2; exit 1; }
    printf '%s' "$SURFACE" | grep -qE "$SURFACE_RE" \
      || { echo "papercuts: refused — '$SURFACE' is not skill|agent|script:<name>" >&2; exit 1; }
    if [ "$moves" = yes ]; then
      own="$(scan "$today" | awk -F'|' -v s="$SURFACE" '$2 == s && $3 != "-"')"
      [ -n "$own" ] || { echo "papercuts: refused — '$SURFACE' has no proposal row in $UPSTREAM; nothing written" >&2; exit 1; }
      dates="$(printf '%s\n' "$own" | cut -d'|' -f3 | sort -u | paste -sd' ' -)"
      if [ -z "$PROPOSED" ]; then
        [ "$(count "$own")" -eq 1 ] \
          || { echo "papercuts: refused — '$SURFACE' has $(count "$own") proposals; name one with --proposed: $dates" >&2; exit 1; }
        PROPOSED="$dates"
      fi
      state="$(printf '%s\n' "$own" | awk -F'|' -v p="$PROPOSED" '$3 == p { s = $1 } END { print s }')"
      [ -n "$state" ] || { echo "papercuts: refused — '$SURFACE' has no proposal dated $PROPOSED; it has: $dates" >&2; exit 1; }
      case "$state" in done|dismissed)
        echo "papercuts: refused — the $PROPOSED proposal for '$SURFACE' is already $state; nothing written" >&2; exit 1 ;;
      esac
      [ "$(days "$DATE")" -ge "$(days "$PROPOSED")" ] \
        || { echo "papercuts: refused — --date $DATE is before its proposal ($PROPOSED)" >&2; exit 1; }
      text="$text (proposed $PROPOSED)"
    else
      [ "$(owner_of "$SURFACE")" = plugin ] \
        || { echo "papercuts: refused — '$SURFACE' is instance-owned: draft it as a task in its owning project" >&2; exit 1; }
      if [ "$CMD" = dismiss ] && printf '%s' "$text" | grep -qE "$MARK_RE"; then
        echo "papercuts: refused — a reason ending '(proposed <date>)' closes a proposal: pass --proposed <date>" >&2; exit 1
      fi
      if [ ! -e "$UPSTREAM" ]; then
        mkdir -p "$(dirname "$UPSTREAM")" || exit 2
        printf '%s\n' '# Upstream proposals' '' \
          'Papercut proposals for loopd plugin surfaces, for the plugin repo to act on.' \
          'One line: `DATE | KIND:NAME | proposal | <concrete edit>` or `DATE | KIND:NAME | dismissed | <reason>`,' \
          'then `DATE | KIND:NAME | in-progress | <ref> (proposed <YYYY-MM-DD>)` and' \
          '`DATE | KIND:NAME | done | <ref> (proposed <YYYY-MM-DD>)` as the fix moves.' \
          'Append with `papercuts.sh propose` / `dismiss` / `progress` / `resolve`; never edit or delete a line.' \
          'The human or the session that files the fix runs `progress` and `resolve`, and commits this file.' \
          'Status of each proposal, by its latest line: `papercuts.sh proposals`.' '' '## Entries' '' > "$UPSTREAM" || exit 2
      fi
    fi
    [ -w "$UPSTREAM" ] || { echo "papercuts: cannot write '$UPSTREAM'" >&2; exit 2; }
    [ -z "$(tail -c 1 "$UPSTREAM")" ] || printf '\n' >> "$UPSTREAM"
    printf '%s | %s | %s | %s\n' "$DATE" "$SURFACE" "$kind" "$text" >> "$UPSTREAM" || exit 2
    a=a; [ "$kind" = in-progress ] && a=an
    echo "papercuts: appended $a $kind row to $UPSTREAM"
    ;;
  proposals)
    [ -e "$UPSTREAM" ] || { echo "papercuts: no upstream proposals"; exit 0; }
    [ -r "$UPSTREAM" ] || { echo "papercuts: cannot read '$UPSTREAM'" >&2; exit 2; }
    rows="$(scan "$DATE")"; bad="${rows%%$'\n'*}"; bad="${bad#*|}"
    rows="$(printf '%s\n' "$rows" | sed 1d)"
    if [ -z "$rows" ]; then echo "papercuts: no upstream proposals, $bad malformed"; exit 0; fi
    printf '== %s entries · %s surfaces · %s malformed\n' "$(count "$rows")" \
      "$(printf '%s\n' "$rows" | cut -d'|' -f2 | sort -u | grep -c .)" "$bad"
    for g in pending in-progress done dismissed; do
      printf '%s\n' "$rows" | awk -F'|' -v g="$g" '
        $1 == g { n++; l = l sprintf("  %s  proposed %s  latest %s  %s\n", $2, $3, $4, $5) }
        END { if (n) { sub(/-/, " ", g); printf "\n%s  (%s)\n%s", g, n, l } }'
    done
    ;;
  *) usage; exit 2 ;;
esac
