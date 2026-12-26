#!/usr/bin/env bash
#
# needs-you-block.sh — THE Needs-you block, printed by whats-up.sh and tick-reap.sh unchanged:
# AWAITING.md's rows under their stored ids, one line each (needs-you-rows.py), each 🔀 merge row's
# merge-line.sh line, every other row's `  > ` notes (a merge or held row's fold to `⚠ N warnings`),
# the all-at-once line less a row hiding a recommendation. Out: a row whose every Q<n> left open_questions, no
# unlabelled one open, and every `## Hidden` row. A `  > step: ` note prints as its row's command line (an unblock
# row's `/loopd:answer` line: it has no token); a do row a Q<n> backs takes `done <id>` (reply.sh). Last, `Optional (n):` and the `## Optional` rows. --extra <file>:
# `<verb> | <target> | <ask> | <recommendation>` lines join under ids row-ids.sh maps, less a queued answer.
# --rows-only: counted rows and every note (a state line otherwise), no gh read, for tick-reap.sh's hash.
# --verbose: every folded note under its row, never the stored `rendered`, never recorded as `shown`;
# it combines with any flag, and changes nothing under --rows-only or --all-line.
# Exit and text: 0 `ℹ️ **Needs you:**` (every row optional too) · 1 `Nothing needs you.` (no row, `_None._`) · 2 `… not an
# instance root` · 3 `… is not a regular file` / `… cannot be read` · 4 `… queue is off: …`
# (`awaiting: false`), `… off until the next stamp …` (no file), `… not yet filled …` · 5 usage
# · `--quiet` with unchanged rows: tick-reap.sh prints nothing (exit 0), with 0 gh reads.
# core.render `on` with no row left out or hiding a recommendation and no --extra: AWAITING.json's `rendered` (awaiting-core.sh).
# A full print lands in a current AWAITING.json as `shown`, which the pane draws; a print that is `rendered` drops the key.
#   needs-you-block.sh [--instance DIR] [--verbose] [--rows-only | --all-line | --extra FILE]   tests/needs-you-block.test.sh
set -uo pipefail
unset CDPATH
here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$here/bundle-paths.sh" || exit 2
. "$here/counts.sh" || exit 2

inst=.; rows_only=no; extra=""; all_only=no; verbose=no
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || { sed -n '18p' "$0" >&2; exit 5; }; inst="$2"; shift 2 ;;
    --rows-only) rows_only=yes; shift ;;
    --all-line) all_only=yes; shift ;;
    --verbose) verbose=yes; shift ;;
    --extra) [ $# -ge 2 ] && [ -f "$2" ] && [ -r "$2" ] || { sed -n '18p' "$0" >&2; exit 5; }; extra="$(cd "$(dirname "$2")" && pwd -P)/$(basename "$2")"; shift 2 ;;
    *) sed -n '18p' "$0" >&2; exit 5 ;;
  esac
done
[ "$(printf '%s' "$rows_only$all_only${extra:+yes}" | grep -o yes | wc -l)" -le 1 ] || { sed -n '18p' "$0" >&2; exit 5; }
cd "$inst" 2>/dev/null && ab_is_bundle . || { echo "needs-you-block: $inst is not an instance root (instance.config.json)."; exit 2; }
f="$AB_AWAITING"

if ! ab_awaiting_on .; then
  echo "The Needs-you queue is off: \"awaiting\": false in instance.config.json. Remove the key (or set it true) and run /${PLUGIN_NAME}:init to turn it back on."
  exit 4
fi
if [ ! -e "$f" ]; then
  echo "The Needs-you queue is off until the next stamp: no $f. /${PLUGIN_NAME}:init recreates it; the next dispatch tick that changes something fills it."
  exit 4
fi
[ -f "$f" ] || { echo "needs-you-block: $f exists but is not a regular file — remove it, then run /${PLUGIN_NAME}:init."; exit 3; }
[ -r "$f" ] || { echo "needs-you-block: $f exists but cannot be read — chmod +r $f."; exit 3; }
if ! grep -qE '^##[[:space:]].*Awaiting you' "$f"; then
  echo "The Needs-you queue is on, and not yet filled: the next dispatch tick that changes something writes it."
  exit 4
fi

section() { # <heading pattern> -> that section's rows, one line each, notes joined by \036
  awk -v pat="$1" '/^##[[:space:]]/ && inblk { exit }
              /^##[[:space:]]/ && $0 ~ pat    { inblk=1; next }
              inblk && /^[[:space:]]*\* /     { if (r != "") print r; r = $0; sub(/^[[:space:]]*\* /, "", r); next }
              inblk && r != "" && /^[[:space:]]+[^[:space:]]/ { r = r "\036" $0 }
              END { if (r != "") print r }' "$f" | awk -v inst="$(pwd -P)" '
  { line = $0; out = ""
    while (match(line, /\]\(\/[^)]*\)/)) {
      pre = substr(line, 1, RSTART + 1); tgt = substr(line, RSTART + 2, RLENGTH - 3); line = substr(line, RSTART + RLENGTH)
      path = inst tgt
      if ((getline _ < path) >= 0) { close(path); tgt = path }
      out = out pre tgt ")"
    }
    print out line }'
}
items="$(section 'Awaiting you')"
oitems="$(section '^## Optional [(]')"

# Answered since the last rebuild
open_qs() { # <task doc> -> the Q<n> labels still unanswered in its open_questions, `-` for an unlabelled one
  bash "$here/fold-answers.sh" --list "$1" open_questions 2>/dev/null \
    | awk '{ t = $0; if (index(t, " --- ")) { sub(/.* --- /, "", t); if (t ~ /[^ ]/) next } }
           { if (match($0, /^Q[0-9]+:/)) print substr($0, 1, RLENGTH - 1); else print "-" }'
}
gone=" "; kept=""; queued=""; qrow='^[^ ]+ [*][*](answer|grant|do)[*][*] (#([0-9]+) )?— [[][^]]*[]][(](/[^)]*)[)]'
while IFS= read -r it; do
  [ -n "$it" ] || continue
  head="${it%%$'\036'*}"
  if [[ "$head" =~ $qrow ]] && [ -f "${BASH_REMATCH[4]}" ]; then
    rid="${BASH_REMATCH[3]}"; doc="${BASH_REMATCH[4]}"
    named="$(grep -oE '(^|[^[:alnum:]])Q[0-9]+([^[:alnum:]]|$)' <<<"${head#*) · }" | grep -oE 'Q[0-9]+' | sort -u)"
    if [ -n "$named" ] && open="$(open_qs "$doc")" && ! grep -qx -- - <<<"$open" \
      && [ -z "$(comm -12 <(printf '%s\n' "$named") <(printf '%s\n' "$open" | sort -u))" ]; then
      gone="$gone${rid:-x} "; continue
    fi
    [ "${BASH_REMATCH[1]}" != answer ] || queued="$queued$(grep -oE '(^|; |[(])Q[0-9]+(:| recommended: | no recommendation)' <<<"${head#*) · }" \
      | grep -oE 'Q[0-9]+' | awk -v d="$doc" '{ print d "\t" $0 }')"$'\n'
  fi
  kept="$kept$it"$'\n'
done <<<"$items"
items="${kept%$'\n'}"
hidden=" $(printf '%s\n' "$items" | python3 "$here/needs-you-rows.py" --hidden | tr '\n' ' ')"
skip="$gone${hidden# }"

all_line() { # the page's all-at-once tokens less every row left out or hiding a recommendation, or nothing under two ids
  local a; a="$(ab_all_at_once .)"
  [ "$skip" != " " ] || { printf '%s' "$a"; return; }
  [ -n "$a" ] || return 0
  awk -v line="$a" -v gone="$skip" "$(cat "$here/lib/reply-ranges.awk")"'BEGIN {
    g = split(line, grp, "; ")
    for (i = 1; i <= g; i++) {
      w = split(grp[i], t, " "); v = t[1]
      for (j = 2; j <= w; j++) {
        lo = t[j]; hi = t[j]; if (index(t[j], "-")) { split(t[j], r, "-"); lo = r[1]; hi = r[2] }
        for (x = lo + 0; x <= hi + 0; x++) if (!index(gone, " " x " ")) { nums[v, ++n[v]] = x; c++ } else cut = 1
      }
      if (n[v]) out = out (out == "" ? "" : "; ") ranged(v)
    }
    if (c >= 2) printf "%s", (cut ? out : line) }'
}
if [ "$all_only" = yes ]; then all_line; exit 0; fi

# The session's own items
xrows=""; xset=" "; xkeys=""
if [ -n "$extra" ]; then
  xbad() { echo "needs-you-block: --extra line $1: $2" >&2; exit 5; }
  mkdir -p "$AB_ROW_IDS" 2>/dev/null && { [ -e "$AB_ROW_IDS/.gitignore" ] || printf '*\n' > "$AB_ROW_IDS/.gitignore"; } \
    || { echo "needs-you-block: cannot create $AB_ROW_IDS" >&2; exit 3; }
  xn=0; xtext=""
  while IFS= read -r l || [ -n "$l" ]; do
    xn=$((xn + 1)); l="$(tr '\t' ' ' <<<"$l")"; [ -n "${l// /}" ] || continue
    IFS='|' read -r v tg ask rec <<<"$l"
    v="$(xargs <<<"$v")"; tg="$(xargs <<<"$tg" 2>/dev/null)"; ask="$(sed -e 's/^ *//' -e 's/ *$//' <<<"$ask")"; rec="$(sed -e 's/^ *//' -e 's/ *$//' <<<"$rec")"
    [ -n "$ask" ] || xbad "$xn" "no ask"
    p="${tg%% *}"; lb=""; [ "$p" = "$tg" ] || lb="${tg#* }"
    case "$v" in
      answer) g="❓"; [[ "$lb" =~ ^Q[0-9]+$ ]] || xbad "$xn" "answer takes <task path> Q<n>" ;;
      review) g="👀"; [[ "$lb" =~ ^D[0-9]+$ ]] || xbad "$xn" "review takes <project.md> D<n>" ;;
      prom) g="✅"; [ -z "$lb" ] || xbad "$xn" "prom takes <task path> alone" ;;
      do) g="👉" ;;
      *) xbad "$xn" "verb is one of answer, review, prom, do" ;;
    esac
    rel="-"; link=""
    if [ "$p" != "-" ] && [ -n "$p" ]; then
      case "$p" in "$(pwd -P)"/*) p="${p#"$(pwd -P)"}" ;; /*) ;; *) p="/$p" ;; esac
      case "$p" in /projects/*.md) ;; *) xbad "$xn" "a target is a document under projects/" ;; esac
      case "/$p/" in */../*|*/./*) xbad "$xn" "a target has no . or .. segment" ;; esac
      [ -f ".$p" ] && [ ! -L ".$p" ] || xbad "$xn" "no document at $p"
      t="$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } /^title:/ { sub(/^title:[ ]*/, ""); gsub(/^["'\'']|["'\'']$/, ""); print; exit }' ".$p")"
      t="$(tr '[]' '()' <<<"${t:-$(basename "$p" .md)}")"; rel="$p"; link="[$t]($(pwd -P)$p) · "
    elif [ "$v" != do ]; then xbad "$xn" "$v needs a document"
    fi
    [ "$v" = do ] && [ "$rel" = - ] && lb="$ask"
    [ "$v" != answer ] || ! grep -qxF "$(pwd -P)$rel"$'\t'"$lb" <<<"$queued" || continue
    case "$rec" in
      "") r="no recommendation" ;;
      [Nn]one|[Nn]one\ *) r="${rec#[Nn]one}"; r="${r# }"; r="${r#— }"; r="no recommendation${r:+ — $r}" ;;
      *) r="recommended: $rec" ;;
    esac
    xkeys="$xkeys$v"$'\t'"$rel"$'\t'"$(printf '%s' "$lb" | tr '\n' ' ')"$'\n'
    xtext="$xtext$g"$'\t'"$v"$'\t'"$link${lb:+$([ "$v" = do ] && [ "$rel" = - ] || printf '%s: ' "$lb")}${ask//\(/\\(}"$'\t'"${r//\)/}"$'\n'
  done < "$extra"
fi
if [ -n "$xkeys" ]; then
  lockd="$AB_ROW_IDS/lock"; locked=""
  for _w in $(seq 1 50); do mkdir "$lockd" 2>/dev/null && { locked=1; break; }; sleep 0.1; done
  [ -n "$locked" ] || { echo "needs-you-block: the row-id map is locked: $lockd" >&2; exit 3; }
  map="$AB_ROW_IDS/map"; [ -e "$map" ] || : > "$map"
  xids="$(printf '%s' "$xkeys" | awk -F'\t' -v map="$map" -v page="$f" -v tmp="$map.tmp.$$" "$(cat "$here/lib/row-id.awk")"'
    BEGIN {
      nx = 1
      while ((getline l < map) > 0) {
        split(l, m, "\t")
        if (m[1] == "next") { if (m[2] + 0 > nx) nx = m[2] + 0; continue }
        keep[++nk] = l; if (m[1] ~ /^[0-9]+$/) { id[m[2] "\t" m[3] "\t" m[4]] = m[1]; if (m[1] + 1 > nx) nx = m[1] + 1 }
      }
      close(map)
      while ((getline l < page) > 0) { x = rowid(l); if (x != "" && x + 1 > nx) nx = x + 1 }
      close(page)
    }
    { k = $1 "\t" $2 "\t" $3; if (!(k in id)) { id[k] = nx++; keep[++nk] = id[k] "\t" k }; print id[k] }
    END { printf "next\t%d\n", nx > tmp; for (i = 1; i <= nk; i++) print keep[i] > tmp; if (close(tmp) != 0) exit 3 }')" \
    && mv "$map.tmp.$$" "$map" || { rm -f "$map.tmp.$$"; rmdir "$lockd"; echo "needs-you-block: cannot write the row-id map" >&2; exit 3; }
  rmdir "$lockd"
  qids=" $(printf '%s\n' "$items" | awk "$(cat "$here/lib/row-id.awk")"'{ printf "%s ", rowid("* " $0) }')"
  xrows="$(paste -d'\t' <(printf '%s\n' "$xids") <(printf '%s' "$xtext") | awk -F'\t' -v q="$qids" '!index(q, " " $1 " ") && !s[$1]++ { printf "%s **%s** #%s — %s (%s)\n", $2, $3, $1, $4, $5 }')"
  xset=" $(printf '%s\n' "$xrows" | awk "$(cat "$here/lib/row-id.awk")"'{ printf "%s ", rowid("* " $0) }')"
fi

json="${f%.md}.json"
shown() { # <block>: the pane's copy of what was just printed
  [ "$rows_only$verbose" = nono ] && [ -f "$json" ] && [ ! "$f" -nt "$json" ] || return 0
  python3 - "$json" "$1" <<'PY' 2>/dev/null
import json, os, sys
page, said = sys.argv[1], sys.argv[2] + "\n"
text = open(page, encoding="utf-8").read()
doc = json.loads(text)
if not isinstance(doc, dict) or not isinstance(doc.get("rendered"), str): sys.exit(0)
now = None if said == doc["rendered"] else said
if now == doc.pop("shown", None): sys.exit(0)
if now is not None: doc["shown"] = now
if open(page, encoding="utf-8").read() == text:
    with open("%s.tmp.%d" % (page, os.getpid()), "w", encoding="utf-8") as f:
        json.dump(doc, f, ensure_ascii=False, indent=1); f.write("\n")
    os.replace(f.name, page)
PY
  return 0
}
[ -n "$items$xrows" ] || { [ "$rows_only" = no ] && [ -n "$oitems" ]; } || { echo "Nothing needs you."; shown "Nothing needs you."; exit 1; }

if [ "$rows_only$verbose" = nono ] && [ "$skip" = " " ] && [ -z "$extra" ] && [ -f "$json" ] && [ ! "$f" -nt "$json" ] && grep -q '"renderer": "core"' "$json"; then
  core="$(python3 -c '
import json, sys
try: d = json.load(open(sys.argv[1], encoding="utf-8"))
except (OSError, ValueError): sys.exit(9)
if d.get("renderer") != "core" or not isinstance(d.get("rendered"), str) or not d["rendered"]: sys.exit(9)
sys.stdout.write(d["rendered"]); sys.exit(0 if d.get("rows") else 1)' "$json" 2>/dev/null)"; rc=$?
  case "$rc" in
    0|1) [ "$(bash "$here/resolve-config.sh" --instance . --json core render 2>/dev/null)" != '"on"' ] || { printf '%s\n' "$core"; shown "$core"; exit "$rc"; } ;;
  esac
fi

items="$(printf '%s\n%s' "$items" "$xrows" | sed '/^$/d')"
noid="$(printf '%s\n%s\n' "$items" "$oitems" | sed '/^$/d' | awk "$(cat "$here/lib/row-id.awk")"'
  { c = index($0, "\036"); if (rowid("* " (c ? substr($0, 1, c - 1) : $0)) == "") { print "yes"; exit } }')"

render() { # [optional]: the Optional group's rows, no heading or token
  local opt=no rs="$items"; [ "${1:-}" != optional ] || { opt=yes; rs="$oitems"; }
  [ -n "$rs" ] || { [ "$rows_only$opt" != nono ] || echo "ℹ️ **Needs you:**"; return 0; }
  printf '%s\n' "$rs" | awk -v ro="$rows_only" -v opt="$opt" -v noid="$noid" -v xset="$xset" "$(cat "$here/lib/row-id.awk" "$here/lib/merge-row.awk")"'
  function tok(v, i) {
    if (v == "prom" || v == "approve") return "prom"
    if (v == "merge") return "mrg"
    if (v == "close") return "cls"
    if (v == "answer" || v == "grant") return "ans"
    if (v == "review") return "ok"
    if (v == "do" && index(xset, " " i " ")) return "go"
    if (v == "do" && ($0 ~ / · Q[0-9]+: do: / || $0 ~ /then answer Q[0-9]+ `done`$/)) return "done"
    return ""
  }
  { c = index($0, "\036"); note[NR] = c ? substr($0, c + 1) : ""; gsub(/\036/, "\n", note[NR])
    if (c) $0 = substr($0, 1, c - 1)
    line[NR] = $0; id[NR] = rowid("* " $0) }
  END {
    if (ro != "yes" && opt != "yes") print "ℹ️ **Needs you:**"
    for (r = 1; r <= NR; r++) {
      $0 = line[r]; t = ""
      if ($2 ~ /^\*\*[a-z]+\*\*$/ && opt != "yes") t = tok(substr($2, 3, length($2) - 4), id[r])
      if (t == "ok" && $0 !~ / · D[0-9]+:/) t = ""
      if (noid == "yes") printf "- %s\n", unhead($0)
      else if (t == "") printf "- #%s %s\n", id[r], unhead(substr(unid("* " $0), 3))
      else printf "- #%s %s `%s %d`\n", id[r], unhead(substr(unid("* " $0), 3)), t, id[r]
      if (t != "" && ro != "yes" && (mk = mergemark("* " line[r], note[r])) != "") print mk
      if (note[r] == "") continue
      k = split(note[r], nl, "\n")
      for (j = 1; j <= k; j++) if (index(nl[j], "  > step: ") == 1) { st = substr(nl[j], 11); print (st ~ /^https?:\/\// ? st : "`" st "`") }
      for (j = 1; j <= k; j++) if (index(nl[j], "  > step: ") != 1) print nl[j]
    }
  }' | python3 "$here/needs-you-rows.py" $([ "$rows_only$verbose" = nono ] || echo --verbose)
}

if [ "$rows_only" = yes ]; then render; exit 0; fi
blk="$(render | bash "$here/merge-line.sh" --filter)"
if [ -z "$noid" ]; then all="$(all_line)"; [ -z "$all" ] || blk="$blk"$'\n'"$AB_ALL_AT_ONCE\`$all\`"; fi
[ -z "$oitems" ] || blk="$blk"$'\n'"Optional ($(printf '%s\n' "$oitems" | grep -c .)):"$'\n'"$(render optional)"
printf '%s\n' "$blk"
shown "$blk"
exit 0
