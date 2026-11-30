#!/usr/bin/env bash
#
# cdpath-guard.test.sh — every *.sh under plugin/ and scripts/ that runs `cd` carries one
# bare `unset CDPATH` line, directly after its first `set -` line, before its first `cd` and
# its first `.`/`source`. With CDPATH exported, `$(cd x && pwd)` captures the path twice.
# PENDING names the gate files not guarded yet; each must still hold a `cd` and lack the line.
# Usage: cdpath-guard.test.sh — exit 1 on any gap.
set -uo pipefail
unset CDPATH

REPO="$(cd "$(dirname "$0")/.." && pwd)" || exit 2
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cdpath-guard.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi }

PENDING="
plugin/hooks/deny-destructive.sh
plugin/scripts/bundle-paths.sh
plugin/scripts/check-dispatch.sh
plugin/scripts/decision-stamp.sh
plugin/scripts/dependent-prs.sh
plugin/scripts/fold-answers.sh
plugin/scripts/merge-hold.sh
plugin/scripts/merge-permit.sh
plugin/scripts/plugin-name.sh
plugin/scripts/required-checks.sh
plugin/scripts/resolve-autonomy.sh
plugin/scripts/resolve-review-config.sh
plugin/scripts/review-next.sh
plugin/scripts/review-rounds.sh
plugin/scripts/session-handoff.sh
plugin/scripts/yolo-default.sh
"

first() { grep -nE "$1" "$2" | awk -F: 'NR == 1 { print $1 }'; }
first_cd() { grep -nE '(^|[^A-Za-z0-9_./-])cd([[:space:]]|$)' "$1" | grep -vE '^[0-9]+:[[:space:]]*#' | awk -F: 'NR == 1 { print $1 }'; }
holds_cd() { [ -n "$(first_cd "$1")" ]; }

gap() { # <file> — prints why the file is not guarded, nothing when it is
  local n u c s t
  n="$(grep -cxF 'unset CDPATH' "$1")"
  [ "$n" -eq 0 ] && { echo "no unset CDPATH"; return; }
  [ "$n" -gt 1 ] && { echo "unset CDPATH $n times"; return; }
  u="$(first '^unset CDPATH$' "$1")"; c="$(first_cd "$1")"
  s="$(first '^[[:space:]]*(\.|source)[[:space:]]' "$1")"; t="$(first '^set -[a-zA-Z]' "$1")"
  [ -n "$c" ] && [ "$u" -gt "$c" ] && { echo "unset after the first cd (:$c)"; return; }
  [ -n "$s" ] && [ "$u" -gt "$s" ] && { echo "unset after the first source (:$s)"; return; }
  [ -n "$t" ] && [ "$u" -ne $((t + 1)) ] && { echo "unset not directly after set (:$t)"; return; }
  return 0
}

echo "== FIXTURES: the lint refuses an unguarded capture and passes the guarded one =="
mkdir -p "$TMP/sub"
printf '#!/usr/bin/env bash\nset -uo pipefail\nd="$(cd "$1" && pwd -P)"\necho "$d"\n' > "$TMP/bare.sh"
printf '#!/usr/bin/env bash\nset -uo pipefail\nunset CDPATH\nd="$(cd "$1" && pwd -P)"\necho "$d"\n' > "$TMP/guarded.sh"
printf '#!/usr/bin/env bash\nset -uo pipefail\nd="$(cd "$1" && pwd -P)"\nunset CDPATH\n' > "$TMP/late.sh"
printf '#!/usr/bin/env bash\nset -uo pipefail\n. "$1/lib.sh"\nunset CDPATH\nd="$(cd "$1" && pwd -P)"\n' > "$TMP/sourced.sh"
printf '#!/usr/bin/env bash\nset -uo pipefail\n# cd "$1"\necho hi\n' > "$TMP/nocd.sh"
ok "an unguarded capture is refused"         "$(gap "$TMP/bare.sh")" "no unset CDPATH"
ok "the guarded capture passes"              "$(gap "$TMP/guarded.sh")" ""
ok "an unset after the cd is refused"        "$(gap "$TMP/late.sh")" "unset after the first cd (:3)"
ok "an unset after a source is refused"      "$(gap "$TMP/sourced.sh")" "unset after the first source (:3)"
ok "a commented cd needs no guard"           "$(holds_cd "$TMP/nocd.sh" && echo yes || echo no)" no
ok "under CDPATH=. the bare capture is two lines" "$(cd "$TMP" && CDPATH=. bash bare.sh sub | wc -l | tr -d ' ')" 2
ok "…and the guarded one is one"             "$(cd "$TMP" && CDPATH=. bash guarded.sh sub | wc -l | tr -d ' ')" 1

echo
echo "== SCAN: every plugin/ and scripts/ file that runs cd is guarded, PENDING aside =="
held=0; unguarded=""
while IFS= read -r f; do
  holds_cd "$REPO/$f" || continue
  held=$((held + 1))
  case "$PENDING" in *"
$f
"*) continue ;; esac
  why="$(gap "$REPO/$f")"
  [ -z "$why" ] || unguarded="$unguarded $f($why)"
done <<EOF
$(cd "$REPO" && find plugin scripts -name '*.sh' -type f | LC_ALL=C sort)
EOF
ok "the scan found files to check (not vacuous)" "$([ "$held" -ge 50 ] && echo yes || echo no)" yes
ok "unguarded outside PENDING"               "${unguarded:-0}" 0

echo
echo "== PENDING: each entry is a gate file that still holds a cd and still lacks the line =="
gates="$(sed -n '/^GATE_FILES="/,/^"/p' "$REPO/plugin/scripts/required-checks.sh")"
stale=""
for f in $PENDING; do
  case "$gates" in *"
$f
"*) ;; *) stale="$stale $f(not in GATE_FILES)"; continue ;; esac
  [ -f "$REPO/$f" ] || { stale="$stale $f(missing)"; continue; }
  holds_cd "$REPO/$f" || { stale="$stale $f(holds no cd)"; continue; }
  ! grep -qxF 'unset CDPATH' "$REPO/$f" || stale="$stale $f(already guarded)"
done
ok "PENDING entries to remove"               "${stale:-0}" 0

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
