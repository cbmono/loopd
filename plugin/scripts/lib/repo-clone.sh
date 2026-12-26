# repo-clone.sh — sourced after kb-words.sh by reclaim-worktree.sh and sync-clone.sh: which directory
# is a repo's clone, and which repo a clone is. Both answers come from here, so they stay in step.

clone_dir() { # <reposRoot> <owner/repo> — an exact name first, else the one directory matching ignoring case; the exact path when neither exists
  local d hit="" n=0 name="${2##*/}"
  if [ ! -e "$1/$name/.git" ]; then
    for d in "$1"/*; do
      [ -e "$d/.git" ] && [ "$(kb_repo_norm "${d##*/}")" = "$(kb_repo_norm "$name")" ] && { hit="$d"; n=$((n + 1)); }
    done
  fi
  if [ "$n" -eq 1 ]; then printf '%s' "$hit"; else printf '%s' "$1/$name"; fi
}

# The clone's own identity, not its directory name. `config --get`, not `remote get-url`:
# the latter expands `insteadOf`, so a mirror rewrite would hide which repo this is.
clone_repo() { # <clone> — its origin as a normalised <owner>/<repo>, nothing when the URL names no owner
  local u o
  u="$(git -C "$1" config --get remote.origin.url 2>/dev/null)"
  u="${u%/}"; u="${u%.git}"; o="${u%/*}"; o="${o##*/}"; o="${o##*:}"
  [ -n "$o" ] && [ "$o" != "$u" ] && kb_repo_norm "$o/${u##*/}"
}
