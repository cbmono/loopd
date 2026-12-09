# union-merge.sh — sourced: the append-only logs every clone appends to merge as a union of lines.
#   union_lines [<kb prefix>]       the `merge=union` lines: the bundle's own, or a knowledge mount's (prefix "" or "knowledge/")
#   UNION_NOTE                       the comment a created .gitattributes opens with
#   union_attrs <file> [<kb prefix>] those lines after the global attributes file, for `git -c core.attributesFile=<file>`
#   union_only <attrs file>          stdin paths -> the ones git does NOT union-merge here
#   union_set_aside <commit> <list> [<pathspec>]  removes each untracked .gitattributes <commit> adds byte-identical,
#                                    appending `<blob>\t<path>` to <list>
#   union_put_back <list>            restores each one still absent
# Reasoning: shared-bundle-two-clone-defects/task-003 (D13, D14), task-009.
UNION_NOTE="# merge=union keeps every clone's lines; safe only for append-only files."
union_lines() {
  if [ $# -eq 0 ]; then
    printf '%s merge=union\n' "$AB_LEDGER_DIR/*.md" "$AB_LEDGER" "knowledge/log/*.md" "knowledge/log.md" "projects/*/log.md"
  else
    printf '%s merge=union\n' "/${1}log/*.md" "/${1}log.md"
  fi
}

union_attrs() {
  local f="$1" g
  shift
  g="$(git config --type=path core.attributesFile 2>/dev/null)" || g="${XDG_CONFIG_HOME:-$HOME/.config}/git/attributes"
  { [ ! -f "$g" ] || cat "$g"; union_lines "$@"; } >"$f"
}

union_only() {
  git -c core.attributesFile="$1" check-attr merge --stdin 2>/dev/null |
    awk '{ v = $NF; sub(/: merge: [^:]*$/, ""); if (v != "union") print }'
}

union_set_aside() {
  local p b
  git diff --name-only --no-renames --diff-filter=A "HEAD...$1" -- "${3:-.}" 2>/dev/null | while IFS= read -r p; do
    case "/$p" in */.gitattributes) ;; *) continue ;; esac
    [ -f "$p" ] && ! git ls-files --error-unmatch -- "$p" >/dev/null 2>&1 || continue
    b="$(git rev-parse --verify --quiet "$1:$p")" && [ "$(git hash-object -- "$p")" = "$b" ] || continue
    printf '%s\t%s\n' "$b" "$p" >>"$2" && rm -f -- "$p"
  done
}

union_put_back() {
  local b p
  [ -s "$1" ] || return 0
  while IFS=$'\t' read -r b p; do [ -e "$p" ] || git cat-file blob "$b" >"$p"; done <"$1"
}
