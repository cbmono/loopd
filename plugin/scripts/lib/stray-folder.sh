# stray-folder.sh — sourced, never run: is projects/<slug>/ a closed project's leftover folder?
# One predicate for tick-delta.sh's walk and every other reader of a project.md-less folder.

# <instance> <slug> -> 0 stray (no project.md, only ignored files) · 1 not stray · 2 cannot be read
stray_folder() {
  local d="$1/projects/$2" rel="projects/$2" f out
  [ -d "$d" ] || return 1
  [ -r "$d" ] && [ -x "$d" ] || return 2
  if [ -e "$d/project.md" ] || [ -L "$d/project.md" ]; then return 1; fi
  for f in "$d"/tasks/*.md; do
    if [ -e "$f" ] || [ -L "$f" ]; then return 1; fi
  done
  out="$(git -C "$1" ls-files -- ":(literal)$rel" 2>/dev/null)" || return 2
  [ -z "$out" ] || return 1
  out="$(git -C "$1" -c core.quotePath=false ls-files --others --exclude-standard -- ":(literal)$rel" 2>&1)" || return 2
  [ -n "$out" ] || return 0
  printf '%s\n' "$out" | grep -qv "^projects/" && return 2
  return 1
}
