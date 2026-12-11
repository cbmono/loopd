# review-lock.sh — sourced, never run: the review chain's one lock, a directory holding its runner's pid.
# Shared by review-harvest.sh and review-label.sh, so the labeller runs under the harvest's lock or takes it itself.

# <lock> -> 0 taken, pid written (a dead pid, or no pid after 10 minutes, is taken over) · 1 held by a live process
rl_take() {
  local lock="$1" pid
  if ! mkdir "$lock" 2>/dev/null; then
    pid="$(cat "$lock/pid" 2>/dev/null)"
    if { [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; } || { [ -z "$pid" ] && [ -n "$(find "$lock" -maxdepth 0 -mmin +10 2>/dev/null)" ]; }; then
      rl_release "$lock"
    fi
    mkdir "$lock" 2>/dev/null || return 1
  fi
  printf '*\n' > "$lock/.gitignore"; echo $$ > "$lock/pid"
}

rl_release() { rm -f "$1/pid" "$1/.gitignore"; rmdir "$1" 2>/dev/null; }
