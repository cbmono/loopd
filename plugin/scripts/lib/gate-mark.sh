# gate-mark.sh — sourced, never run: the one reader and writer of an AB_GATE_MERGES mark.
# A mark is one line of tab fields: url, head, version, class, signed. Class is never empty:
# `-` no critical class, `unknown` an unread one, else critical-class.sh's comma list. A mark
# with no fourth field (an older writer) reads `unknown`. Signed is empty until reply.sh's `ok`.
# Callers: hooks/tick-merge-mark.sh, build-awaiting.sh, reply.sh. Verified by tests/tick-merge-mark.test.sh.

gm_read() { # <mark> -> GM_URL GM_HEAD GM_VER GM_CLASS GM_SIGNED; 1 when it is no readable mark
  local l
  GM_URL=""; GM_HEAD=""; GM_VER=""; GM_CLASS=""; GM_SIGNED=""
  [ -f "$1" ] && IFS= read -r l < "$1" 2>/dev/null || return 1
  IFS=$'\t' read -r GM_URL GM_HEAD GM_VER GM_CLASS GM_SIGNED <<<"$l"
  [[ "$GM_CLASS" =~ ^(-|unknown|[a-z][a-z0-9-]*(,[a-z][a-z0-9-]*)*)$ ]] || GM_CLASS=unknown
  [ -n "$GM_URL" ]
}

gm_write() { # <mark> <url> <head> <version> <class> [<signed>] — temp + mv; 1 when not written
  local c="${5:-unknown}"
  [[ "$c" =~ ^(-|unknown|[a-z][a-z0-9-]*(,[a-z][a-z0-9-]*)*)$ ]] || c=unknown
  printf '%s\t%s\t%s\t%s%s\n' "$2" "$3" "$4" "$c" "${6:+	$6}" > "${1%/*}/.mark.$$" 2>/dev/null \
    && mv -f "${1%/*}/.mark.$$" "$1" 2>/dev/null || { rm -f "${1%/*}/.mark.$$"; return 1; }
}

gm_find() { # <dir> <url> -> the mark naming that PR; 1 none
  local m
  for m in "$1"/*; do
    gm_read "$m" && [ "$GM_URL" = "$2" ] && { printf '%s' "$m"; return 0; }
  done
  return 1
}
