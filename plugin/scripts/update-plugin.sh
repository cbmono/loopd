#!/usr/bin/env bash
#
# update-plugin.sh — behind /<plugin>:update: refresh the marketplace, update every plugin of
# it installed at user scope, stamp the bundle in the cwd with the NEW version's init-bundle.sh
# (read from the registry's user entry), then say to reload. By default it prints the version
# lines, init's summary, warnings and the reload step; --verbose prints every step and every
# install at another scope, and passes --verbose to init.
# Exit: 0 done · 1 a plugin update failed (the rest, and init, still ran) · 2 the marketplace
# update failed, no usable registry entry, or an unknown argument (no init ran) · else
# init-bundle.sh's own exit.
# Never installs, never touches a project/local/managed install, passes init only --verbose.
# Reasoning: loopd-update-command/task-001, decisions D1-D5.
set -uo pipefail
unset CDPATH
verbose=0
case "${1:-}" in
  "") ;;
  --verbose) verbose=1 ;;
  *) echo "update: unknown argument $1 (only --verbose)" >&2; exit 2 ;;
esac
HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
. "$HERE/bundle-paths.sh" || exit 2
MKT="$PLUGIN_MARKETPLACE" CORE="$PLUGIN_NAME"
[ -n "$MKT" ] && [ -n "$CORE" ] || { echo "update: cannot derive this plugin's name" >&2; exit 2; }
REGISTRY="${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}/plugins/installed_plugins.json"
TAB="$(printf '\t')"

finish() { echo "Now run /reload-plugins"; exit "$1"; }
say() { [ "$verbose" = 0 ] || echo "$@"; }

# One line per registry entry: key TAB scope TAB version TAB installPath TAB projectPath.
# The registry is pretty-printed one key per line, the same assumption resolve-autonomy.sh makes.
entries() {
  awk -v OFS="$TAB" '
    function val(l) { sub(/^[^:]*:[[:space:]]*"/, "", l); sub(/".*$/, "", l); return l }
    /^[[:space:]]*"[^"]+@[^"]+"[[:space:]]*:[[:space:]]*\[/ { k = $0; sub(/^[[:space:]]*"/, "", k); sub(/".*$/, "", k); key = k; next }
    key != "" && /^[[:space:]]*\{[[:space:]]*$/ { inobj = 1; sc = ve = ip = pp = ""; next }
    inobj && /"scope"[[:space:]]*:/       { sc = val($0) }
    inobj && /"version"[[:space:]]*:/     { ve = val($0) }
    inobj && /"installPath"[[:space:]]*:/ { ip = val($0) }
    inobj && /"projectPath"[[:space:]]*:/ { pp = val($0) }
    inobj && /^[[:space:]]*\},?[[:space:]]*$/ { print key, sc, ve, ip, pp; inobj = 0; next }
    /^[[:space:]]*\],?[[:space:]]*$/ { key = "" }
  ' "$REGISTRY" 2>/dev/null
}
mine() { awk -F "$TAB" -v m="@$MKT" 'substr($1, length($1) - length(m) + 1) == m'; }
user_field() { # <key> <field#> — from the scope: user entry of <key>
  entries | awk -F "$TAB" -v k="$1" -v f="$2" '$1 == k && $2 == "user" { print $f; exit }'
}
ver_lt() { # <a> <b> — true when a is an older dotted version than b
  awk -v a="$1" -v b="$2" 'BEGIN { na = split(a, x, "."); nb = split(b, y, "."); n = na > nb ? na : nb
    for (i = 1; i <= n; i++) { if (x[i] + 0 < y[i] + 0) exit 0; if (x[i] + 0 > y[i] + 0) exit 1 }; exit 1 }'
}

# The stamp's writes, committed and never pushed (shared-bundle-two-clone-defects/task-009, superseding D13).
dirt() { # "<path>\t<blob>" per changed or untracked path of the bundle
  local e p
  [ "$(git -C "$here" rev-parse --show-toplevel 2>/dev/null)" = "$here" ] || return 0
  git -C "$here" status --porcelain=v1 -z --untracked-files=all --no-renames 2>/dev/null | while IFS= read -r -d '' e; do
    p="${e:3}"; printf '%s\t%s\n' "$p" "$(git -C "$here" hash-object -- "$p" 2>/dev/null || echo -)"
  done | LC_ALL=C sort
}
stamp_commit() {
  local why="" ga=0 msg p h kbg="$here/$AB_DIR/kb.git" f="$here/knowledge/.gitattributes" paths=() kb=1 role=project-manager
  msg="chore: stamp $CORE $(cat "$ip/VERSION" 2>/dev/null)"
  grep -q ' merge=union$' "$here/.gitattributes" 2>/dev/null && ga=1
  dirt >"$WORK/after"
  while IFS= read -r p; do paths+=("$p"); done < <(awk -F '\t' -v sb="$AB_DIR/seed-base/" -v ga="$ga" \
    'FILENAME == ARGV[1] { b[$0]; next } !($0 in b) || index($1, sb) == 1 || ($1 == ".gitattributes" && ga) { print $1 }' \
    "$WORK/before" "$WORK/after")
  if [ -d "$kbg" ] && grep -q ' merge=union$' "$f" 2>/dev/null; then
    h="$(git hash-object -- "$f")"
    for p in .gitattributes knowledge/.gitattributes; do
      [ "$(git --git-dir="$kbg" rev-parse --quiet --verify "HEAD:$p" 2>/dev/null)" != "$h" ] || kb=0
    done
  else kb=0; fi
  [ "${#paths[@]}" -gt 0 ] || [ "$kb" = 1 ] || return 0
  if ! git -C "$here" rev-parse --verify --quiet HEAD >/dev/null; then why="no commit yet"
  elif ! git -C "$here" symbolic-ref --quiet HEAD >/dev/null; then why="HEAD is detached"
  elif [ -d "$(git -C "$here" rev-parse --git-path rebase-merge)" ] || [ -d "$(git -C "$here" rev-parse --git-path rebase-apply)" ]; then
    why="a rebase is in progress"
  elif ! bash "$HERE/tick-lock.sh" status --instance "$here" >/dev/null 2>&1; then why="a tick holds the lock"
  fi
  [ -z "$why" ] || { echo "not committed: $why"; return 0; }
  if [ "${#paths[@]}" -gt 0 ]; then
    if (cd "$here" && bash "$HERE/commit-as.sh" "$role" "$msg" --stage -- "${paths[@]}") >/dev/null 2>&1; then
      echo "committed the stamp: ${#paths[@]} file(s), not pushed"
    else echo "not committed: commit-as.sh refused"; fi
  fi
  [ "$kb" = 0 ] || bash "$HERE/kb-sync.sh" --instance "$here" commit --role "$role" --message "$msg" -- knowledge/.gitattributes >/dev/null 2>&1 \
    || echo "not committed: knowledge/.gitattributes (kb-sync.sh commit refused)"
}

say "marketplace: claude plugin marketplace update $MKT"
if ! command -v claude >/dev/null 2>&1; then
  echo "update: no claude CLI on PATH — nothing was updated" >&2; exit 2
fi
if ! out="$(claude plugin marketplace update "$MKT" 2>&1)"; then
  printf '%s\n' "$out" | sed 's/^/  /' >&2
  echo "update: the marketplace update failed — no plugin was updated and no bundle stamped" >&2
  exit 2
fi

[ -r "$REGISTRY" ] || { echo "update: no plugin registry at $REGISTRY — no init ran" >&2; finish 2; }
before="$(entries | mine)"
[ -n "$before" ] || { echo "update: no $MKT plugin readable in $REGISTRY — no init ran" >&2; finish 2; }

rc=0 failed=""
users="$(printf '%s\n' "$before" | awk -F "$TAB" '$2 == "user" { print $1 }')"
for key in $users; do
  if ! out="$(claude plugin update "$key" -s user 2>&1)"; then
    failed="$failed $key"; rc=1
    echo "${key%@*} update failed: $(printf '%s\n' "$out" | grep . | tail -1)" >&2
  fi
done
after="$(entries | mine)"
for key in $users; do
  case " $failed " in *" $key "*) continue ;; esac
  old="$(printf '%s\n' "$before" | awk -F "$TAB" -v k="$key" '$1 == k && $2 == "user" { print $3; exit }')"
  new="$(printf '%s\n' "$after" | awk -F "$TAB" -v k="$key" '$1 == k && $2 == "user" { print $3; exit }')"
  if [ -n "$new" ] && [ "$new" != "$old" ]; then echo "${key%@*} $old → $new"; else echo "${key%@*} up to date"; fi
done

here="$(pwd -P)" here_l="$(pwd)"
while IFS="$TAB" read -r key sc ve ip pp; do
  [ -n "$key" ] && [ "$sc" != user ] || continue
  if [ -n "$pp" ] && { [ "$pp" = "$here" ] || [ "$pp" = "$here_l" ]; }; then this=1; else this=0; fi
  say "${key%@*} $ve ($sc scope${pp:+, $pp}) — listed, not updated"
  [ "$this" = 1 ] || continue
  uv="$(printf '%s\n' "$after" | awk -F "$TAB" -v k="$key" '$1 == k && $2 == "user" { print $3; exit }')"
  if [ -n "$uv" ] && ver_lt "$ve" "$uv"; then
    echo "  warn  this bundle's $sc-scope ${key%@*} is $ve, older than the user-scope $uv it is stamped from" >&2
  fi
done <<<"$after"

if ! ab_is_bundle "$here"; then
  echo "init: skipped — $here is not a bundle root"
  finish "$rc"
fi
ip="$(user_field "$CORE@$MKT" 4)"
if [ -z "$ip" ] || [ ! -f "$ip/scripts/init-bundle.sh" ]; then
  echo "update: no init-bundle.sh under the user-scope $CORE@$MKT install (${ip:-none recorded}) — no init ran" >&2
  finish 2
fi
say "init: $ip/scripts/init-bundle.sh $here"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/loopd-update.XXXXXX")" || finish 2
trap 'rm -rf "$WORK"' EXIT
dirt >"$WORK/before"
# init's check-and-fix pass reads CLAUDE_PLUGIN_ROOT (welcome.sh), still the old version here.
if [ "$verbose" = 1 ]; then CLAUDE_PLUGIN_ROOT="$ip" bash "$ip/scripts/init-bundle.sh" --verbose "$here"
else CLAUDE_PLUGIN_ROOT="$ip" bash "$ip/scripts/init-bundle.sh" "$here"; fi
irc=$?
[ "$irc" -eq 0 ] || rc="$irc"
[ "$irc" -ne 0 ] || stamp_commit
finish "$rc"
