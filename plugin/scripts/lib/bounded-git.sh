# bounded-git.sh — sourced: bounded_git <seconds> <git args…> runs git in $inst and kills it at the bound.
bounded_git() {
  local secs="$1"; shift
  if command -v timeout >/dev/null 2>&1; then GIT_TERMINAL_PROMPT=0 timeout "$secs" git -C "$inst" "$@"; return; fi
  GIT_TERMINAL_PROMPT=0 git -C "$inst" "$@" & local child=$! rc=0
  ( sleep "$secs"; kill "$child" ) >/dev/null 2>&1 & local dog=$!
  wait "$child" || rc=$?
  kill "$dog" >/dev/null 2>&1; wait "$dog" 2>/dev/null
  return $rc
}
