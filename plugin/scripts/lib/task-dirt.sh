# task-dirt.sh — sourced, never run: the task docs whose working tree differs from HEAD.
# One listing for `tick-delta.sh digest` (dirty at tick open) and tick-outcome.sh (this tick's edits).
TASK_DOCS=':(glob)projects/*/tasks/*.md'

# <instance> -> instance-relative paths, staged, unstaged and untracked, sorted; 1 when git cannot answer
task_dirt() {
  local d u
  d="$(git -C "$1" -c core.quotePath=false diff --name-only HEAD -- "$TASK_DOCS" 2>/dev/null)" || return 1
  u="$(git -C "$1" -c core.quotePath=false ls-files --others --exclude-standard -- "$TASK_DOCS" 2>/dev/null)" || return 1
  printf '%s\n%s\n' "$d" "$u" | grep . | sort -u
  return 0
}
