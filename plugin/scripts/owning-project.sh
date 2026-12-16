#!/usr/bin/env bash
#
# owning-project.sh — which project owns this pull request, and in which autonomy mode?
# The ONE resolver merge-permit.sh and gate-file-grant.sh share.
#
#   owning-project.sh --bundle DIR --repo O/R --pr N [--committed]
#   owning-project.sh --bundle DIR --modes [--committed]
#   owning-project.sh --bundle DIR --repo O/R --pr N --tasks [--committed]
#
# `--tasks` prints the bundle-relative path of each task document whose `pr:` names the PR.
# Prints `<mode><TAB><owning project slugs>`; `--modes` prints `<mode><TAB><slug>` per project.
# Only a task's frontmatter `pr:` owns a PR, and only project.md's frontmatter `autonomy:` sets
# the mode (absent: `gated`). `--committed` lists and reads every task and project.md at the
# bundle's committed HEAD instead of its working tree; an unreadable project.md is `gated`.
# Exit: 0 one mode · 1 no owner, or owners in different modes, one line saying why · 2 usage.
# Reasoning: loopd-orchestration-cost-and-consistency/task-013. Verified by tests/subagent-merge-yolo.test.sh.
set -uo pipefail
unset CDPATH

bundle=""; repo=""; pr=""; committed=""; all=""; tasks=""
while [ $# -gt 0 ]; do
  case "$1" in
    --committed) committed=yes; shift ;;
    --modes) all=yes; shift ;;
    --tasks) tasks=yes; shift ;;
    --bundle|--repo|--pr)
      [ $# -ge 2 ] || { echo "owning-project: $1 needs a value" >&2; exit 2; }
      case "$1" in --bundle) bundle="$2" ;; --repo) repo="$2" ;; --pr) pr="$2" ;; esac
      shift 2 ;;
    *) echo "owning-project: unexpected argument $1" >&2; exit 2 ;;
  esac
done
[ -n "$bundle" ] && [ -f "$bundle/instance.config.json" ] || {
  echo "owning-project: --bundle must name a bundle root" >&2; exit 2; }
if [ -z "$all" ]; then
  case "$repo" in */*) ;; *) echo "owning-project: --repo must be <owner>/<name>" >&2; exit 2 ;; esac
  case "$pr" in ''|*[!0-9]*) echo "owning-project: --pr must be a number" >&2; exit 2 ;; esac
fi

repo_re="$(printf '%s' "$repo" | sed 's/[.+*?^$|]/\\&/g')"
names_pr() { # <task doc> — 0 when its `pr:` field carries this PR's URL
  doc "$1" | awk '/^---[[:space:]]*$/ { fm++; if (fm == 2) exit; next }
       fm == 1 && /^[A-Za-z_][A-Za-z0-9_-]*:/ { inpr = ($0 ~ /^pr:/) }
       fm == 1 && inpr { print }' 2>/dev/null \
    | grep -Eq "/$repo_re/pull/$pr([^0-9]|$)"
}
mode_of() { # stdin: a project.md -> its frontmatter `autonomy:`, lower-cased
  awk 'NR == 1 { if ($0 !~ /^---[[:space:]]*$/) exit; next }
       /^---[[:space:]]*$/ { exit }
       /^autonomy:/ { print; exit }' \
    | sed -n 's/^autonomy:[[:space:]]*["'"'"']*\([A-Za-z0-9_-]*\).*/\1/p' \
    | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz'
}

doc() { # <bundle-relative path> -> its content, from HEAD under --committed
  if [ -n "$committed" ]; then git -C "$bundle" show "HEAD:./$1" 2>/dev/null
  else cat "$bundle/$1" 2>/dev/null; fi
}
docs() { # project|task -> each projects/<slug>/project.md or projects/<slug>/tasks/<name>.md, from HEAD under --committed
  { if [ -n "$committed" ]; then git -C "$bundle" ls-tree -r --name-only HEAD -- projects 2>/dev/null
    else (cd "$bundle" && find projects -mindepth 2 -maxdepth 3 \( -type f -o -type l \) 2>/dev/null); fi; } \
    | awk -F/ -v k="$1" 'k == "project" ? (NF == 3 && $3 == "project.md") : (NF == 4 && $3 == "tasks" && $4 ~ /\.md$/)' \
    | LC_ALL=C sort
}
project_mode() { # <slug> -> its mode, `gated` when it names none
  local m
  m="$(doc "projects/$1/project.md" | mode_of)"
  printf '%s' "${m:-gated}"
}

if [ -n "$all" ]; then
  while IFS= read -r proj; do
    slug="${proj%/project.md}"; slug="${slug##*/}"
    printf '%s\t%s\n' "$(project_mode "$slug")" "$slug"
  done < <(docs project)
  exit 0
fi

modes=""; owners=""
while IFS= read -r task; do
  names_pr "$task" || continue
  [ -z "$tasks" ] || { printf '%s\n' "$task"; owners=yes; continue; }
  proj="${task%/tasks/*}"; slug="${proj##*/}"
  case " $owners " in *" $slug "*) continue ;; esac
  owners="${owners:+$owners }$slug"
  mode="$(project_mode "$slug")"
  case " $modes " in *" $mode "*) ;; *) modes="${modes:+$modes }$mode" ;; esac
done < <(docs task)

[ -z "$tasks" ] || { [ -n "$owners" ]; exit $?; }
[ -n "$owners" ] || {
  echo "no task document in this bundle names $repo#$pr, so no owning project resolves"; exit 1; }
case "$modes" in
  *" "*) echo "$repo#$pr is named by projects in different autonomy modes ($owners: $modes) — refusing rather than taking the first match"; exit 1 ;;
esac
printf '%s\t%s\n' "$modes" "$owners"
