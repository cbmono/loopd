# closed-tasks.sh — sourced, never run: the task docs of projects whose folder a closing commit
# removed, copied from that commit's parent into <outdir>/<slug>/tasks/. A closing commit is one
# that deletes projects/<slug>/project.md (close-project-folder.sh's `git rm -r`); no ledger SHA.
# Keyed <slug>/<task id>: the newest removal wins, and a doc in the tree wins over every copy.
# Cost: one `git log` and one `git cat-file --batch`, over the newest CLOSED_TASKS_MAX closing
# commits (200 when unset). Prints `read <commits> <tasks> <capped>`, or `unknown <why>` on a root
# outside a git work tree or in a shallow clone. Returns 0, 2 when <outdir> cannot be written.
# Reasoning: loopd-usage-metrics/task-011.

closed_tasks() { # <root> <outdir>
  local root="$1" out="$2" pre sel d
  git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "unknown not a git work tree"; return 0; }
  [ "$(git -C "$root" rev-parse --is-shallow-repository 2>/dev/null)" = false ] || { echo "unknown shallow clone"; return 0; }
  mkdir -p "$out" && rm -f "$out/.status" || return 2
  git -C "$root" rev-parse -q --verify HEAD >/dev/null || { echo "read 0 0 false"; return 0; }
  pre="$(git -C "$root" rev-parse --show-prefix)" || return 2
  sel="$out/.select"
  for d in "$root"/projects/*/tasks/*.md; do [ -e "$d" ] && printf '%s\n' "${d#"$root"/}"; done > "$out/.tree" || return 2
  git -C "$root" log --no-renames --relative --diff-filter=D --name-only --format='C %H' \
      -- 'projects/*/project.md' 'projects/*/tasks/*.md' 2>/dev/null \
    | LC_ALL=C awk -v max="${CLOSED_TASKS_MAX:-200}" -v pre="$pre" -v tree="$out/.tree" -v stat="$out/.status" '
      function key(p,   s, id) {
        split(p, s, "/"); id = s[4]; sub(/\.md$/, "", id)
        if (match(id, /^task-[0-9]+/)) id = substr(id, 1, RLENGTH)
        return s[2] "/" id
      }
      function flush(   i, s, k, any) {
        if (sha == "") return
        for (i = 1; i <= nt; i++) { split(t[i], s, "/"); if (s[2] in closing) any = 1 }
        if (any && nc >= max + 0) { capped = "true"; done = 1; return }
        if (any) nc++
        for (i = 1; i <= nt; i++) {
          split(t[i], s, "/"); k = key(t[i])
          if (!(s[2] in closing) || (k in seen)) continue
          seen[k] = 1; nk++; printf "%s^:%s%s\t%s/tasks/%s\n", sha, pre, t[i], s[2], s[4]
        }
        sha = ""; nt = 0; split("", closing); split("", t)
      }
      BEGIN { capped = "false"; while ((getline l < tree) > 0) seen[key(l)] = 1 }
      /^C [0-9a-f]+$/ { flush(); if (done) exit; sha = $2; next }
      /^projects\/[A-Za-z0-9][A-Za-z0-9._-]*\/project\.md$/ { split($0, s, "/"); closing[s[2]] = 1; next }
      /^projects\/[A-Za-z0-9][A-Za-z0-9._-]*\/tasks\/[A-Za-z0-9][A-Za-z0-9._-]*\.md$/ { t[++nt] = $0 }
      END { if (!done) flush(); printf "read %d %d %s\n", nc, nk, capped > stat }' > "$sel"
  [ -s "$out/.status" ] || return 2
  cut -f2 "$sel" | sed 's#/[^/]*$##' | sort -u | while read -r d; do mkdir -p "$out/$d" || exit 2; done || return 2
  cut -f1 "$sel" | git -C "$root" cat-file --batch 2>/dev/null | LC_ALL=C awk -v sel="$sel" -v out="$out" '
    BEGIN { while ((getline l < sel) > 0) { sub(/^[^\t]*\t/, "", l); dest[++n] = l } }
    sep { sep = 0; next }
    need > 0 { print > f; need -= length($0) + 1; if (need <= 0) { close(f); sep = (need == 0); need = 0 } ; next }
    { i++; if ($2 == "blob") { f = out "/" dest[i]; printf "" > f; need = $3 + 0; if (need == 0) { close(f); sep = 1 } } }' \
    || return 2
  cat "$out/.status"
}
