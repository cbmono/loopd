#!/usr/bin/env bash
#
# close-project-folder.sh — the folder half of closeout: REMOVE a finished project's
# folder, or, when the project is RETAINED, freeze it and KEEP it.
#
#   Usage: close-project-folder.sh <slug>            # report only
#          close-project-folder.sh <slug> --apply    # do it
#          close-project-folder.sh <slug> --stray [--apply]
#                                  # move a stray folder's ignored files to tmp/closed-projects/
#
# WHY THIS IS A SCRIPT AND NOT A PARAGRAPH IN /close-project. Every other closeout step
# is prose an agent executes, and that is fine for editing a log entry. This step
# DELETES FILES, and the difference matters twice over: a deletion improvised from prose
# has no fixed scope (`find … -name '*.png' -delete` one line off is the whole bundle),
# and prose cannot be tested. Here the scope is four explicit paths, the refusals are
# executable, and tests/close-project-folder.test.sh drives the real thing.
#
# THE TWO OUTCOMES.
#
#   retain absent/false  ⇒  `git rm -r` the folder, AND append the project's entry to
#                           `projects/CLOSED.md` — the tracked index back into git, one
#                           GitHub permalink per declared deliverable, pinned at HEAD
#                           (the parent of the closing commit, because a `blob/main`
#                           link 404s the moment the folder goes). Written here, in the
#                           closing commit: a list maintained by hand rots.
#   retain: true         ⇒  the folder STAYS. It is frozen first:
#                             · `deliverable_paths:` is stamped into project.md,
#                             · its `projects/CLOSED.md` entry is written, or rewritten
#                               in place when the stamp changed, pinned at HEAD (only
#                               deliverables committed there), and
#                             · working files are pruned (below).
#
# WHY RETENTION IS SAFE NOW. Removal never was about disk — it was about the /<plugin>:dispatch
# tick paying context for finished work on every run. write-snapshot.sh (and the PM's own
# project loop) now skip a `status: done` project at its frontmatter, before `tasks/` is
# ever opened, so a retained project costs one frontmatter parse. That is what buys the
# folder its place; see SCHEMA.md, "Project & objective completion".
#
# WHAT THE PRUNE TOUCHES — FOUR EXPLICIT PATHS, NEVER AN EXTENSION SWEEP:
#
#   · `<project>/**/tmp/` and `<project>/**/temp/`  (directory name, case-insensitive)
#   · `<project>/**/.DS_Store`
#   · NON-MARKDOWN files under `<project>/sources/`  (`sources/**/*.md` are KEPT)
#   · nothing else. Ever. (Outside the folder, in both outcomes: the per-clone, ignored
#     hand-off texts `$AB_HANDOFFS/<id>.{txt,by,closed}` that this project's task docs NAME — never others.)
#
# and what it must never touch:
#
#   · `deliverables/` — it legitimately holds .pdf/.html/.png, which is precisely what an
#     extension rule would eat. The whole subtree is pruned OUT of the walk, so not even
#     a `.DS_Store` inside it is removed. One stray 6 KB file is a much better outcome
#     than a rule with an exception in it.
#   · `tasks/`, `log.md`, `index.md`, `project.md` — kept in full. `index.md` links every
#     task AND arrows to its deliverable; delete `tasks/` and half of it dangles, and it
#     is the file that makes a retained project findable.
#   · anything named in `deliverable_paths:`. The stamp is computed BEFORE the prune and
#     used as a keep-set, so a task that declared an artifact somewhere unusual cannot
#     have it deleted by the sources rule two steps later.
#
# WHY `sources/` KEEPS ONLY MARKDOWN. Measured on two real research projects: 23 .jpg vs
# 16 .md, `sources/` 2.0M/3.6M against 104K/40K for `tasks/`. The markdown extracts are
# what `index.md` cites by number ("evidence captured in sources/ 02/03/05"), so they
# stay and the citations keep resolving; the screenshots they were extracted FROM do not.
#
# WHY tmp/ IS REPORTED BY DIRECTORY AND NEVER BY FILENAME. On the project this rule came
# from, `tmp/` held roster and seat exports — employee records. This bundle carries strict
# no-PII rules, and a filename is content: printing `tmp/roster-<person>.csv` puts it in a
# terminal, a transcript, and possibly a log entry. So tmp/ and temp/ are reported as a
# path and an entry COUNT. Their contents are never read, printed, or logged — only
# removed. Files under `sources/` are named, because they are the project's own cited
# evidence and the report has to be checkable.
#
# GIT, AND WHY THE TWO PATHS DIFFER. Removal uses `git rm -r` so the deletion is staged
# and the record survives in history — that is the whole reason removal is acceptable.
# The prune uses a plain `rm`, because the retained folder is being COMMITTED, not
# deleted: /close-project stages the whole project path afterwards, and the pruned
# deletions ride along with the `status: done` roll-up in one commit.
#
# Deterministic, no `jq`, no `python3` — bash + awk, like every other script under `scripts/`,
# so it ships into every instance unchanged. Its one network read is the open-PR pre-flight.
#
# Verified by tests/close-project-folder.test.sh.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]:-$0}")/bundle-paths.sh" || exit 2

APPLY=0
STRAY=0
SLUG=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --stray) STRAY=1 ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed 's/^# \{0,1\}//; $d'; exit 0 ;;
    -*) echo "usage: $0 <slug> [--stray] [--apply]" >&2; exit 2 ;;
    *) [[ -z "$SLUG" ]] || { echo "usage: $0 <slug> [--stray] [--apply]" >&2; exit 2; }; SLUG="$1" ;;
  esac
  shift
done

ab_is_bundle . || {
  echo "close-project-folder: run from a control-panel instance root (instance.config.json)." >&2
  exit 2
}
[[ -n "$SLUG" ]] || { echo "usage: $0 <slug> [--stray] [--apply]" >&2; exit 2; }

# The slug becomes an argument to `rm -rf` and `git rm -r`, so it is validated as a
# single directory NAME rather than trusted as a path: no separators, no `..`, no
# leading dash. A closeout run from a stale note is the realistic way a wrong string
# gets here, and this is the one refusal that has to hold unconditionally.
case "$SLUG" in
  *[!A-Za-z0-9._-]*|.|..|-*|"")
    echo "close-project-folder: '$SLUG' is not a project slug (a single directory name: letters, digits, . _ -)." >&2
    exit 2 ;;
esac

PROJ="projects/$SLUG"
CP_ROOT="tmp/closed-projects"
note() { printf '  %-6s %s\n' "$1" "$2"; }

# ---------------------------------------------------------------- leftovers
leftovers() {
  local idx=""
  if [[ -f "$PROJ/index.md" && ! -L "$PROJ/index.md" ]]; then idx="$PROJ/index.md"; fi
  { git -c core.quotePath=false ls-files --others -- ":(literal)$PROJ" 2>/dev/null || true; } | { grep -vxF -- "${idx:-/}" || true; } | sort
}

move_lines() { # <label> — paths on stdin
  awk -v p="$PROJ/" -v label="$1" '
    { r = substr($0, length(p) + 1); k = "" }
    r ~ /^deliverables\/local\// { k = p "deliverables/local/" }
    k == "" {
      n = split(r, c, "/"); s = p
      for (i = 1; i < n; i++) { s = s c[i] "/"; if (tolower(c[i]) == "tmp" || tolower(c[i]) == "temp") { k = s; break } }
    }
    k == "" { printf "  %-6s %s\n", label, $0; next }
    !(k in cnt) { order[++m] = k }
    { cnt[k]++ }
    END {
      for (i = 1; i <= m; i++)
        printf "  %-6s %s (%d file%s, contents not listed)\n", label, order[i], cnt[order[i]], (cnt[order[i]] == 1 ? "" : "s")
    }
  '
}

closed_count_line() {
  local n
  n="$(find "$CP_ROOT" -mindepth 2 -maxdepth 2 -type d 2>/dev/null | grep -c . || true)"
  echo "close-project-folder: $CP_ROOT/ holds $n moved folder(s) — nothing prunes it; remove one by hand once you have checked it."
}

# ---------------------------------------------------------------- --stray
if [[ $STRAY -eq 1 ]]; then
  . "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/stray-folder.sh" || exit 2
  if [[ ! -e "$PROJ" && ! -L "$PROJ" ]]; then
    echo "close-project-folder: no $PROJ/ — nothing to move."
    exit 0
  fi
  [[ ! -L "$PROJ" ]] || { echo "close-project-folder: $PROJ is a symlink — refusing; nothing moved." >&2; exit 1; }
  rc=0; stray_folder . "$SLUG" || rc=$?
  case $rc in
    0) ;;
    1) echo "close-project-folder: $PROJ/ is not a stray folder — it holds a project.md, a tracked file, a tasks/*.md or an untracked file that is not ignored. Commit it or restore its project.md; loopd never moves it." >&2
       exit 1 ;;
    *) echo "close-project-folder: $PROJ/ cannot be read (the folder, or git ls-files) — refusing; nothing moved." >&2
       exit 2 ;;
  esac
  IDX=""
  if [[ -f "$PROJ/index.md" && ! -L "$PROJ/index.md" ]]; then IDX="$PROJ/index.md"; fi
  echo "close-project-folder: $SLUG — a stray folder (no project.md, ignored files only)."
  if [[ -z "$(find "$PROJ" -mindepth 1 ! -path "${IDX:-/}" -print 2>/dev/null | head -n1)" ]]; then
    if [[ $APPLY -eq 1 ]]; then
      if [[ -n "$IDX" ]]; then rm -f -- "$IDX"; note "PRUNE" "$IDX (derived — the tick regenerates it)"; fi
      rmdir -- "$PROJ" || { echo "close-project-folder: could not remove $PROJ/." >&2; exit 1; }
      note "REMOVE" "$PROJ/ (nothing left to move)"
      closed_count_line
    else
      if [[ -n "$IDX" ]]; then note "PRUNE" "would remove $IDX (derived — the tick regenerates it)"; fi
      note "REMOVE" "would remove $PROJ/ (nothing left to move)"
      closed_count_line
      ab_say_run "Apply it with:" close-project-folder.sh "$SLUG" --stray --apply
    fi
    exit 0
  fi
  STAMP="${LOOPD_CLOSE_STAMP:-$(date -u +%Y%m%dT%H%M%SZ)}"
  case "$STAMP" in *[!A-Za-z0-9]*|"") echo "close-project-folder: '$STAMP' is not a stamp." >&2; exit 2 ;; esac
  dest_for() {
    local d="$CP_ROOT/$SLUG/$STAMP" n=1
    while [[ -e "$d" || -L "$d" ]]; do n=$((n+1)); d="$CP_ROOT/$SLUG/$STAMP-$n"; done
    printf '%s' "$d"
  }
  LEFT="$(leftovers)"
  if [[ $APPLY -eq 0 ]]; then
    printf '%s\n' "$LEFT" | { grep . || true; } | move_lines "would MOVE"
    note "INTO" "$(dest_for)/"
    if [[ -n "$IDX" ]]; then note "PRUNE" "would remove $IDX (derived — the tick regenerates it)"; fi
    closed_count_line
    ab_say_run "Apply it with:" close-project-folder.sh "$SLUG" --stray --apply
    exit 0
  fi
  refuse() { echo "close-project-folder: refusing to move $PROJ/ — $1; nothing moved." >&2; exit 1; }
  for d in tmp "$CP_ROOT" "$CP_ROOT/$SLUG"; do
    [[ ! -L "$d" ]] || refuse "$d is a symlink"
  done
  mkdir -p -- "$CP_ROOT" 2>/dev/null || refuse "cannot create $CP_ROOT/"
  if [[ ! -e "$CP_ROOT/.gitignore" && ! -L "$CP_ROOT/.gitignore" ]]; then
    printf '*\n' > "$CP_ROOT/.gitignore" 2>/dev/null || refuse "cannot write $CP_ROOT/.gitignore"
  fi
  DEST="$(dest_for)"
  git check-ignore -q -- "$DEST" 2>/dev/null || refuse "git does not ignore $DEST/, so a moved .env could be committed"
  [[ -w projects && -w "$PROJ" ]] || refuse "projects/ or $PROJ/ is not writable"
  mkdir -p -- "$CP_ROOT/$SLUG" 2>/dev/null || refuse "cannot create $CP_ROOT/$SLUG/"
  [[ -w "$CP_ROOT/$SLUG" ]] || refuse "$CP_ROOT/$SLUG/ is not writable"
  mv -- "$PROJ" "$DEST" || refuse "the rename to $DEST/ failed"
  printf '%s\n' "$LEFT" | { grep . || true; } | move_lines "MOVED"
  note "INTO" "$DEST/"
  if [[ -n "$IDX" ]]; then
    rm -f -- "$DEST/index.md"
    note "PRUNE" "$IDX (derived — the tick regenerates it)"
  fi
  closed_count_line
  exit 0
fi

[[ -f "$PROJ/project.md" ]] || {
  echo "close-project-folder: no $PROJ/project.md — nothing to close." >&2
  exit 2
}

# ---------------------------------------------------------------- open PRs
# Every PR project.md, design.md or a task links, frontmatter or body: one pr-states.sh read, before
# either outcome. An OPEN one refuses (1) and is named; a state it cannot read refuses (2).
DOC_PRS="$(cat "$PROJ/project.md" "$PROJ/design.md" "$PROJ"/tasks/*.md 2>/dev/null |
  grep -oE 'https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/pull/[0-9]+' | sort -u || true)"
if [[ -n "$DOC_PRS" ]]; then
  PR_ROWS="$(bash "$(dirname "${BASH_SOURCE[0]:-$0}")/pr-states.sh" $DOC_PRS 2>/dev/null)" || {
    echo "close-project-folder: refusing to close $SLUG — the state of the PRs its documents link cannot be read; nothing written." >&2
    exit 2; }
  OPEN_PRS="$(awk '$2 == "OPEN" { print $1 }' <<<"$PR_ROWS")"
  if [[ -n "$OPEN_PRS" ]]; then
    while IFS= read -r u; do
      echo "close-project-folder: refusing to close $SLUG — $u is still OPEN (linked from $(grep -lF -- "$u" "$PROJ/project.md" "$PROJ/design.md" "$PROJ"/tasks/*.md 2>/dev/null | tr '\n' ' ' | sed 's/ $//')); merge or close it first. Nothing written." >&2
    done <<<"$OPEN_PRS"
    exit 1
  fi
fi

# ---------------------------------------------------------------- frontmatter
# Same contract as validate-bundle.sh and write-snapshot.sh: read only the block
# between the first two `---` lines, and never guess at a malformed document.
field() { # <file> <key>
  awk -v key="$2" '
    NR==1 && $0!="---" { exit }
    /^---$/ { n++; if (n==2) exit; next }
    n==1 && $0 ~ "^" key ":" { sub("^" key ":[[:space:]]*", ""); sub(/[[:space:]]*#.*/, ""); print; exit }
  ' "$1" | sed -e 's/[[:space:]]*$//' -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'\$//"
}

# The path references in a list field, in BOTH YAML forms (inline `k: [ a, b ]` and a
# block sequence of `- ` lines) — the shape validate-bundle.sh's refs_for uses, for the
# same reason: no instance writes block style today and nothing forbids it. The regex
# carries no `[.]md` anchor, because a deliverable is legitimately a .pdf/.html/.pptx.
refs_for() { # <file> <key>
  awk -v key="$2" '
    NR==1 && $0!="---" { exit }
    /^---$/ { n++; if (n==2) exit; next }
    n==1 && $0 ~ "^" key ":" { inblock=1; rest=$0; sub(/^[^:]*:/, "", rest); print rest; next }
    n==1 && inblock && /^[[:space:]]+-[[:space:]]*/ { print; next }
    n==1 && inblock && /^[[:space:]]*$/ { next }
    n==1 && /^[^[:space:]]/ { inblock=0 }
  ' "$1" | grep -oE '/projects/[A-Za-z0-9._/-]+' || true
}

# A temp file BESIDE the target, carrying the target's mode — migrate-bundle.sh's
# reasoning, unchanged: `mktemp` creates 0600 and renaming that over a document would
# silently re-mode it, and a cross-filesystem `mv` degrades to copy-and-remove, where an
# interruption leaves half a document.
temp_beside() { # <file>
  local f="$1" d t m
  d="$(dirname "$f")"
  t="$(mktemp "$d/.close-project-folder.XXXXXX" 2>/dev/null)" || return 1
  # GNU first, BSD second, validated — GNU `stat -f` is --file-system and the BSD-first
  # spelling made every rewritten file 0600 on Linux. Same fix as migrate-bundle.sh's
  # temp_beside, which says why in full.
  m="$(stat -c '%a' "$f" 2>/dev/null || stat -f '%Lp' "$f" 2>/dev/null || true)"
  case "$m" in [0-7][0-7][0-7]|[0-7][0-7][0-7][0-7]) ;; *) m=644 ;; esac
  chmod "$m" "$t" 2>/dev/null || true
  printf '%s\n' "$t"
}

# Replace (or insert) a frontmatter LIST field, dropping any block-sequence lines the
# old value carried. Only inside the frontmatter, and only the first occurrence — a
# `deliverable_paths:` in the body is prose about the key, not the key.
set_list_field() { # <file> <key> <value, with its leading space or newline>
  local f="$1" k="$2" v="$3" tmp
  tmp="$(temp_beside "$f")" || return 1
  awk -v key="$k" -v val="$v" '
    BEGIN { n=0; written=0; drop=0 }
    /^---$/ {
      n++
      if (n==2 && !written) { print key ":" val; written=1 }
      drop=0; print; next
    }
    n==1 && drop && /^[[:space:]]+-[[:space:]]*/ { next }
    n==1 && drop && /^[[:space:]]*$/ { next }
    n==1 && !written && $0 ~ "^" key ":" { print key ":" val; written=1; drop=1; next }
    n==1 && /^[^[:space:]]/ { drop=0 }
    { print }
  ' "$f" > "$tmp" && mv "$tmp" "$f"
}

# ---------------------------------------------------------------- closed index
CLOSED_MD="projects/CLOSED.md"

# `<org>/<repo>` of THIS BUNDLE's own GitHub remote, or nothing. Not `org` from
# instance.config.json: that names the TARGET repos, and these links point here.
gh_slug() {
  local u
  u="$(git config --get remote.origin.url 2>/dev/null)" || return 1
  u="${u%.git}"
  case "$u" in *github.com[:/]*) u="${u##*github.com}"; u="${u#[:/]}" ;; *) return 1 ;; esac
  case "$u" in */*/*|/*|*[!A-Za-z0-9._/-]*) return 1 ;; esac
  case "$u" in */?*) printf '%s' "$u" ;; *) return 1 ;; esac
}

# Every deliverable this project DECLARED that still exists on disk, first-seen order.
# The same two sources the retained branch stamps from, so removal and retention report
# one set and not two.
declared_deliverables() {
  local seen="" ref
  while IFS= read -r ref; do
    [[ -n "$ref" ]] || continue
    case "$seen" in *"[$ref]"*) continue ;; esac
    seen="${seen}[$ref]"
    # An `if`, not a `&&`: a declared-but-missing LAST entry would otherwise make the
    # loop — and this function, and the caller's assignment — exit non-zero under `set -e`.
    if [[ -e ".$ref" ]]; then printf '%s\n' "$ref"; fi
  done <<EOF
$(find "$PROJ/tasks" -maxdepth 1 -name '*.md' 2>/dev/null | grep -vE '/(index|log)\.md$' | sort \
   | while IFS= read -r t; do [[ -n "$t" ]] && refs_for "$t" artifacts; done
  refs_for "$PROJ/project.md" deliverable_paths)
EOF
}

# One stanza. The key prefixes are the parse contract write-snapshot.sh reads;
# the restore command is there because GitHub renders an HTML deliverable as source and
# raw.githubusercontent.com 404s unauthenticated on a private repo.
closed_stanza() { # <sha> <org/repo>  — deliverable refs on stdin
  local sha="$1" nwo="$2" outcome ref file
  outcome="$(field "$PROJ/project.md" description)"
  [[ -n "$outcome" ]] || outcome="$(field "$PROJ/project.md" title)"
  printf '## %s\n\n' "$SLUG"
  printf -- '- closed: %s\n' "$(date -u +%Y-%m-%d)"
  printf -- '- pinned: %s\n' "$sha"
  printf -- '- outcome: %s\n' "$outcome"
  while IFS= read -r ref; do
    [[ -n "$ref" ]] || continue
    file="${ref##*/}"
    if [[ -n "$nwo" ]]; then
      printf -- '- deliverable: `%s` — https://github.com/%s/blob/%s%s\n' "$ref" "$nwo" "$sha" "$ref"
      printf -- '  - restore: `gh api repos/%s/contents/%s?ref=%s --jq .content | base64 -d > /tmp/%s`\n' \
        "$nwo" "${ref#/}" "$sha" "$file"
    else
      printf -- '- deliverable: `%s`\n' "$ref"
      printf -- '  - restore: `git show %s:%s > /tmp/%s`\n' "$sha" "${ref#/}" "$file"
    fi
  done
}

append_closed_entry() { # <sha> <org/repo>  — deliverable refs on stdin
  [[ -f "$CLOSED_MD" ]] || cat > "$CLOSED_MD" <<'HDR'
# Closed projects

A closed project's folder is removed at closeout, unless `retain: true` keeps it; either
way this file is the index back into git. Every link is a GitHub **permalink at a commit
sha** — a `blob/main` link 404s the moment a folder goes. `pinned:` is HEAD when closeout
ran, i.e. the parent of the closing commit: for a removed project, the last commit that
still carried the files.

Written by `close-project-folder.sh`, in the closing commit. **Do not hand-edit** — a
list maintained by hand rots, which is the failure this file exists to end.
HDR
  { printf '\n'; closed_stanza "$@"; } >> "$CLOSED_MD"
}

closed_refs() {
  awk -v h="## $SLUG" '
    $0 == h { f = 1; next }
    f && /^## / { exit }
    f && /^- deliverable: `/ { s = $0; sub(/^- deliverable: `/, "", s); sub(/`.*/, "", s); print s }
  ' "$CLOSED_MD"
}

rewrite_closed_entry() { # <stanza, or empty to remove it>
  local tmp
  tmp="$(temp_beside "$CLOSED_MD")" || return 1
  BODY="$1" awk -v h="## $SLUG" '
    function flush() { while (blanks > 0) { print ""; blanks-- } }
    $0 == h { if (!w && ENVIRON["BODY"] != "") { flush(); print ENVIRON["BODY"] } else blanks = 0; w = 1; skip = 1; next }
    skip && /^## / { skip = 0; print "" }
    skip { next }
    /^$/ { blanks++; next }
    { flush(); print }
    END { flush() }
  ' "$CLOSED_MD" > "$tmp" && mv "$tmp" "$CLOSED_MD"
}

# ---------------------------------------------------------------- report helpers
stamped=0; missing=0; pruned_files=0; pruned_dirs=0
LOG_BITS=""
logbit() { LOG_BITS="$LOG_BITS${LOG_BITS:+, }$1"; }

RETAIN="$(field "$PROJ/project.md" retain | tr '[:upper:]' '[:lower:]')"

# A stopped role session's `needs` text (session-handoff.sh) is per clone and ignored, so
# git takes none of it with the folder. ONLY the ids this project's task docs name are
# removed — never the store as a class. Read before anything is deleted.
HANDOFFS="$(grep -ohE 'hand-off [0-9a-f]{8}-[0-9a-f]{8}' "$PROJ"/tasks/*.md 2>/dev/null | cut -d' ' -f2 | sort -u || true)"
prune_handoffs() {
  local id f
  for id in $HANDOFFS; do
    for f in "$AB_HANDOFFS/$id".{txt,by,closed}; do
      [[ -f "$f" && ! -L "$f" ]] || continue
      note "PRUNE" "$f (hand-off text — per clone, ignored)"
      if [[ $APPLY -eq 1 ]]; then rm -f -- "$f"; fi
    done
  done
  return 0
}

# ---------------------------------------------------------------- removal (no retain)
if [[ "$RETAIN" != "true" ]]; then
  echo "close-project-folder: $SLUG — not retained (no \`retain: true\` on project.md)."
  note "REMOVE" "$PROJ/ (git rm -r)"

  # Resolved BEFORE anything is deleted: afterwards the paths no longer resolve and the
  # sha is archaeology.
  DLV="$(declared_deliverables)"
  SHA=""; NWO=""
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    SHA="$(git rev-parse --verify HEAD 2>/dev/null || true)"
    NWO="$(gh_slug || true)"
  fi
  if [[ -n "$DLV" && -n "$SHA" ]]; then
    n_dlv="$(printf '%s\n' "$DLV" | grep -c . || true)"
    note "INDEX" "$CLOSED_MD += ## $SLUG — $n_dlv deliverable(s) pinned at ${SHA:0:7}"
    # An unpushed sha 404s exactly like a branch path does, so it is worth saying now.
    if [[ -z "$(git branch -r --contains "$SHA" 2>/dev/null)" ]]; then
      note "WARN" "${SHA:0:7} is on no remote branch yet — push before these links resolve."
    fi
    [[ -n "$NWO" ]] || note "WARN" "no github remote on this clone — recording \`git show\` restores, not permalinks."
  else
    # An index of things to come back to, not a second changelog: log.md already
    # records every close.
    note "INDEX" "no entry — $SLUG declared no deliverable that exists on disk."
  fi

  if [[ $APPLY -eq 1 ]]; then
    git rev-parse --is-inside-work-tree >/dev/null 2>&1 || {
      echo "close-project-folder: not inside a git work tree — refusing to delete $PROJ/ unversioned." >&2
      exit 2
    }
    # No HEAD (an unborn branch) means no sha to pin, so there is no honest entry to
    # write. The removal still proceeds; the index is what is skipped.
    if [[ -n "$DLV" && -n "$SHA" ]]; then
      if grep -qxF "## $SLUG" "$CLOSED_MD" 2>/dev/null; then
        note "WARN" "$CLOSED_MD already carries \`## $SLUG\` — not appending a second entry."
      else
        printf '%s\n' "$DLV" | append_closed_entry "$SHA" "$NWO"
        git add -- "$CLOSED_MD"
      fi
    fi
    # -f because closeout has just written `status: done` into a file that is about to
    # stop existing; that edit is deliberately discarded with the folder. Ignored files
    # stay until `close-batch.sh commit` moves them with `--stray`, so a refused batch
    # restores the project with them.
    git rm -r -q -f -- "$PROJ"
    prune_handoffs
    # The ONE deletion, by name: the tick regenerates index.md and the bundle ignores it.
    # Never widen this to a class — "all ignored files" includes a closed project's .env.
    if [[ -f "$PROJ/index.md" && ! -L "$PROJ/index.md" ]]; then
      rm -f -- "$PROJ/index.md"
      note "PRUNE" "$PROJ/index.md (derived — the tick regenerates it)"
    fi
    rmdir -- "$PROJ" 2>/dev/null || true
    if [[ -e "$PROJ" ]]; then
      note "LEFT" "$PROJ/ keeps these until close-batch.sh commit moves them to $CP_ROOT/$SLUG/<UTC stamp>/:"
      leftovers | move_lines "would MOVE"
    fi
    echo "---"
    echo "close-project-folder: $SLUG removed (staged). Commit it with the roll-up edits."
    if [[ -n "$DLV" && -n "$SHA" ]]; then
      echo "Name $CLOSED_MD in the commit's paths — the entry must land in THIS commit."
    fi
  else
    prune_handoffs
    if [[ -f "$PROJ/index.md" ]] && ! git ls-files --error-unmatch -- "$PROJ/index.md" >/dev/null 2>&1; then
      note "PRUNE" "would remove $PROJ/index.md (derived — the tick regenerates it)"
    fi
    leftovers | move_lines "would MOVE"
    echo "---"
    echo "close-project-folder: report only — nothing changed."
    ab_say_run "Apply it with:" close-project-folder.sh "$SLUG" --apply
  fi
  exit 0
fi

# ---------------------------------------------------------------- retained
echo "close-project-folder: $SLUG — RETAINED (retain: true). The folder stays."

# ---- 1. stamp deliverable_paths, from each task's `artifacts:`, verified on disk.
#
# Resolved ONCE, here, rather than at render time: the board must be able to list a
# retained project's deliverables without walking `tasks/`, which is exactly what the
# done-project skip removed. Verification happens now, while a human is watching.
KEEP=""
STAMP=""
DLV=""
while IFS= read -r ref; do
  [[ -n "$ref" ]] || continue
  case "$STAMP" in *"[$ref]"*) continue ;; esac   # first-seen order, no duplicates
  if [[ -e ".$ref" ]]; then
    STAMP="$STAMP[$ref]"
    # Stored in `find`'s output form (no leading `./`), because that is what the prune
    # loops below compare against. A keep-set spelled differently from the candidates
    # it protects protects nothing, and does so silently.
    KEEP="$KEEP${KEEP:+$'\n'}${ref#/}"
    DLV="$DLV${DLV:+$'\n'}$ref"
    stamped=$((stamped+1))
  else
    # Same call validate-bundle.sh makes for `artifacts:`: a declared deliverable that
    # was never written is a WARNING, not a refusal. It is left out of the stamp — a
    # stamped path that resolves to nothing would put a dead button on the board.
    note "WARN" "declared artifact does not exist, not stamped: $ref"
    missing=$((missing+1))
  fi
done <<EOF
$(find "$PROJ/tasks" -maxdepth 1 -name '*.md' 2>/dev/null | grep -vE '/(index|log)\.md$' | sort \
  | while IFS= read -r t; do [[ -n "$t" ]] && refs_for "$t" artifacts; done)
EOF

# SCHEMA.md's list form: one quoted path per line, `[ ]` when empty. `\n` is expanded by
# set_list_field's `awk -v`. Bundle-relative, always: an absolute path would leak the
# publisher's directory layout onto a published board.
LIST="$(printf '%s' "$STAMP" | sed -e 's/\]\[/"\\n  - "/g' -e 's/^\[/\\n  - "/' -e 's/\]$/"/')"
if [[ -n "$LIST" ]]; then VALUE="$LIST"; else VALUE=" [ ]"; fi
note "STAMP" "deliverable_paths: $stamped path(s) verified on disk${missing:+, $missing missing}"
if [[ $APPLY -eq 1 ]]; then
  set_list_field "$PROJ/project.md" deliverable_paths "$VALUE" || {
    echo "close-project-folder: could not write deliverable_paths into $PROJ/project.md." >&2
    exit 1
  }
  grep -q '^deliverable_paths:' "$PROJ/project.md" || {
    echo "close-project-folder: FAILED — deliverable_paths is not in $PROJ/project.md after the write." >&2
    exit 1
  }
fi

# ---- 2. the closed index
SHA=""; NWO=""; INDEX_ACT=""; PINNED=""; HAS=0
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  SHA="$(git rev-parse --verify HEAD 2>/dev/null || true)"
  NWO="$(gh_slug || true)"
fi
if [[ -n "$SHA" ]]; then
  while IFS= read -r ref; do
    [[ -n "$ref" ]] || continue
    if git cat-file -e "$SHA:${ref#/}" 2>/dev/null; then
      PINNED="$PINNED${PINNED:+$'\n'}$ref"
    else
      note "WARN" "not committed at ${SHA:0:7}, left out of $CLOSED_MD: $ref — commit it, then re-close."
    fi
  done <<<"$DLV"
  if grep -qxF "## $SLUG" "$CLOSED_MD" 2>/dev/null; then HAS=1; fi
fi
if [[ -n "$PINNED" ]]; then
  n_dlv="$(printf '%s\n' "$PINNED" | grep -c . || true)"
  if [[ $HAS -eq 0 ]]; then
    INDEX_ACT=append
    note "INDEX" "$CLOSED_MD += ## $SLUG — $n_dlv deliverable(s) pinned at ${SHA:0:7}"
  elif [[ "$(closed_refs)" != "$PINNED" ]]; then
    INDEX_ACT=refresh
    note "INDEX" "$CLOSED_MD ## $SLUG refreshed — $n_dlv deliverable(s) pinned at ${SHA:0:7}"
  else
    note "INDEX" "$CLOSED_MD ## $SLUG unchanged — $n_dlv deliverable(s)"
  fi
  if [[ -n "$INDEX_ACT" && -z "$(git branch -r --contains "$SHA" 2>/dev/null)" ]]; then
    note "WARN" "${SHA:0:7} is on no remote branch yet — push before these links resolve."
  fi
  [[ -z "$INDEX_ACT" || -n "$NWO" ]] || note "WARN" "no github remote on this clone — recording \`git show\` restores, not permalinks."
elif [[ $HAS -eq 1 ]]; then
  INDEX_ACT=remove
  note "INDEX" "$CLOSED_MD -= ## $SLUG — no deliverable left to index."
elif [[ -n "$DLV" && -z "$SHA" ]]; then
  note "INDEX" "no entry — no git HEAD to pin $SLUG's deliverables at."
elif [[ -n "$DLV" ]]; then
  note "INDEX" "no entry — none of $SLUG's deliverables is committed at ${SHA:0:7}."
else
  note "INDEX" "no entry — $SLUG declared no deliverable that exists on disk."
fi
if [[ -z "$INDEX_ACT" && $HAS -eq 1 ]] && { ! git diff --quiet -- "$CLOSED_MD" \
     || ! git ls-files --error-unmatch -- "$CLOSED_MD" >/dev/null 2>&1; }; then
  INDEX_ACT=stage
  note "INDEX" "$CLOSED_MD carries an unstaged change — staging it."
fi
if [[ $APPLY -eq 1 && -n "$INDEX_ACT" ]]; then
  case "$INDEX_ACT" in
    append) printf '%s\n' "$PINNED" | append_closed_entry "$SHA" "$NWO" ;;
    refresh) rewrite_closed_entry "$(printf '%s\n' "$PINNED" | closed_stanza "$SHA" "$NWO")" ;;
    remove) rewrite_closed_entry "" ;;
  esac || {
    echo "close-project-folder: could not write ## $SLUG into $CLOSED_MD." >&2
    exit 1
  }
  git add -- "$CLOSED_MD"
fi

# ---- 3. prune. Every candidate is produced by an explicit expression below; nothing
# else in the folder is even enumerated.
protected() { # <path> — is this a declared deliverable?
  [[ -n "$KEEP" ]] && grep -qxF -- "$1" <<<"$KEEP"
}

# tmp/ and temp/, any depth, case-insensitive, `deliverables/` pruned out of the walk.
while IFS= read -r d; do
  [[ -n "$d" ]] || continue
  # Belt and braces on a path that is about to be an argument to `rm -rf`: it must be
  # inside this project. The slug is already validated; this catches a `find`
  # expression edited into something wider by a later hand.
  case "$d" in "$PROJ"/*) ;; *) continue ;; esac
  n="$(find "$d" -mindepth 1 2>/dev/null | grep -c . || true)"
  # The path and the COUNT. Never a filename from inside — see the header.
  if [[ "$n" == 1 ]]; then unit="entry"; else unit="entries"; fi
  note "PRUNE" "$d/ ($n $unit, contents not listed)"
  if [[ $APPLY -eq 1 ]]; then rm -rf -- "$d"; fi
  pruned_dirs=$((pruned_dirs+1))
  logbit "$d/"
done <<EOF
$(find "$PROJ" -path "$PROJ/deliverables" -prune -o -type d \( -iname 'tmp' -o -iname 'temp' \) -print 2>/dev/null | sort || true)
EOF

# Non-markdown evidence under sources/. The .md extracts stay: index.md cites them.
src_pruned=0
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  case "$f" in "$PROJ"/sources/*) ;; *) continue ;; esac
  if protected "$f"; then note "KEEP" "$f (declared deliverable)"; continue; fi
  note "PRUNE" "$f"
  if [[ $APPLY -eq 1 ]]; then rm -f -- "$f"; fi
  src_pruned=$((src_pruned+1)); pruned_files=$((pruned_files+1))
done <<EOF
$(find "$PROJ/sources" -type f ! -iname '*.md' -print 2>/dev/null | sort || true)
EOF
if [[ $src_pruned -gt 0 ]]; then logbit "$src_pruned non-markdown file(s) from $PROJ/sources/"; fi

# .DS_Store, any depth, `deliverables/` pruned out of the walk.
ds=0
while IFS= read -r f; do
  [[ -n "$f" ]] || continue
  case "$f" in "$PROJ"/*) ;; *) continue ;; esac
  if protected "$f"; then continue; fi
  if [[ $APPLY -eq 1 ]]; then rm -f -- "$f"; fi
  ds=$((ds+1)); pruned_files=$((pruned_files+1))
done <<EOF
$(find "$PROJ" -path "$PROJ/deliverables" -prune -o -type f -name '.DS_Store' -print 2>/dev/null | sort || true)
EOF
if [[ $ds -gt 0 ]]; then note "PRUNE" "$ds .DS_Store file(s)"; logbit "$ds .DS_Store"; fi

prune_handoffs
note "KEEP" "tasks/  deliverables/  sources/**/*.md  index.md  log.md  project.md"

echo "---"
# The line the closeout entry in log.md is built from. A retained folder is DELIBERATELY
# partial, and a reader six months from now has no way to tell that from damage unless
# the log says which directories went.
if [[ -n "$LOG_BITS" ]]; then
  echo "log.md fragment — pruned $LOG_BITS; kept tasks/, deliverables/, sources/*.md, index.md, log.md."
else
  echo "log.md fragment — nothing to prune; the folder is retained in full."
fi
if [[ $APPLY -eq 1 ]]; then
  printf 'close-project-folder: %s retained — %d deliverable path(s) stamped, %d directory/ies and %d file(s) pruned.\n' \
    "$SLUG" "$stamped" "$pruned_dirs" "$pruned_files"
  echo "Now stage the folder: git add -A -- $PROJ"
  if [[ -n "$INDEX_ACT" ]]; then
    echo "Name $CLOSED_MD in the commit's paths — the entry must land in THIS commit."
  fi
else
  printf 'close-project-folder: report only — nothing changed. %d path(s) would be stamped, %d directory/ies and %d file(s) would be pruned.\n' \
    "$stamped" "$pruned_dirs" "$pruned_files"
  ab_say_run "Apply it with:" close-project-folder.sh "$SLUG" --apply
fi
exit 0
