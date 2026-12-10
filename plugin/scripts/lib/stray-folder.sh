# stray-folder.sh — sourced, never run: is projects/<slug>/ a closed project's leftover folder?
# One predicate for tick-delta.sh's walk and every other reader of a project.md-less folder.

# <instance> <slug> -> 0 stray (no project.md, only ignored files) · 1 not stray · 2 git cannot answer
stray_folder() {
  local d="$1/projects/$2" rel="projects/$2" f out
  [ -d "$d" ] || return 1
  if [ -e "$d/project.md" ] || [ -L "$d/project.md" ]; then return 1; fi
  for f in "$d"/tasks/*.md; do
    if [ -e "$f" ] || [ -L "$f" ]; then return 1; fi
  done
  out="$(git -C "$1" ls-files -- ":(literal)$rel" 2>/dev/null)" || return 2
  [ -z "$out" ] || return 1
  out="$(git -C "$1" ls-files --others --exclude-standard -- ":(literal)$rel" 2>/dev/null)" || return 2
  [ -z "$out" ] || return 1
  return 0
}
