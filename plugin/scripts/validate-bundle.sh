#!/usr/bin/env bash
#
# validate-bundle.sh — check that this bundle is machine-readable from frontmatter
# alone: every concept document has a known `type`, a `status` in that type's enum,
# a `timestamp`, and every structural cross-reference resolves.
#
#   Usage: validate-bundle.sh [--strict] [--changed] [--baseline | --against <file>] [<path>...]
#          validate-bundle.sh --skip-mount [--strict] [<path>...]
#          validate-bundle.sh --write-baseline [<file>]
#          --strict   treat warnings as failures too
#          --changed  only the documents git reports as changed or untracked
#                     (exit 2 outside a work tree — "no changes" is not an answer
#                     git could not have given)
#          <path>...  only the documents named (a path that is not a concept
#                     document is reported as SKIP, never as an error)
#          --baseline lists and fails only errors outside $AB_VALIDATE_BASELINE, read
#                     only when a human last committed it clean (validate-baseline.sh)
#          --against  the same comparison against a file --write-baseline <file> wrote
#          --write-baseline  record every error (and build-kb-index.sh --check's) as standing
#          --skip-mount  a run with no paths leaves out a mounted knowledge/ ($AB_DIR/kb.git)
#                     and counts it as SKIPPED, as migrate-bundle.sh does; only init's
#                     schema note passes it, so every other run validates the mount
#
# WHY THIS EXISTS, AND WHAT IT DELIBERATELY DOES NOT CHECK.
# Measured across three live instances (2026-08-21, ~570 documents) BEFORE it was
# written, because a validator that reports problems nobody has is one people learn
# to ignore:
#   · status enums:      23 violations, all in `knowledge/`. The first measurement
#                        reported ZERO and was wrong: it sampled only Objective,
#                        Project, Phase and Task and never looked at Finding or
#                        Service. Findings carry `open` and `active` where the enum
#                        is `current|superseded`, and six Services carry `current`
#                        where theirs is `active|deprecated` — someone applied the
#                        Finding enum to a Service. Enum checking is NOT a
#                        future-typo guard; it is catching live drift, and the drift
#                        is concentrated exactly where nobody was looking.
#   · missing timestamp: 16 documents across two instances.
#   · frontmatter refs:  15 of 115 dangling (13%). This was the motivating rot. `/close-project` removes a project
#                        folder by design, so a surviving `depends_on:` or
#                        `objective:` pointing into it breaks silently.
#   · `Reference`:       the fifth knowledge kind, `knowledge/references/*.md`. It was
#                        ALREADY collected (the location filter is `knowledge/<kind>/`,
#                        not a list of four names) and already checked for type,
#                        timestamp and dangling refs — measured on the one live
#                        instance that has the directory: 7 documents, 0 findings. The
#                        single gap was its `status`, unchecked because `Reference` had
#                        no enum, so the exact drift class this script was built for —
#                        one type's enum applied to another — was invisible there.
#                        `current|superseded` is what all 7 already carry, so adding it
#                        is a no-op on live data and a real check on the next edit.
#                        Root documents typed `Reference` (SCHEMA.md, AUTONOMY.md) are
#                        NOT in a schema-defined location, so no enum reaches them.
#   · `owner`:           deliberately NOT checked. It is neither an enum nor a
#                        structural reference — it names a person outside the bundle,
#                        so nothing here can resolve it, and a warning about a name
#                        this script cannot verify is exactly the noise that buries
#                        real errors. `task-owner.sh` validates the shape at
#                        the one moment it matters: when the loop decides to dispatch.
#   · `id` / `updated`:  NOT required, and not added. No document in any instance
#                        carried either. The file path is already the identifier —
#                        a duplicate `id` can only drift from it — and OKF names the
#                        time field `timestamp`, so renaming it would diverge from
#                        the spec this bundle claims to follow. The v2 plan asked
#                        for both; the data said no.
#
# WHAT COUNTS AS A CONCEPT DOCUMENT. Only the schema-defined locations:
# `objectives/*.md` (OPTIONAL — a bundle with none is valid), `projects/*/project.md`,
# `projects/*/design.md` (OPTIONAL, build projects),
# `projects/*/phases/*.md`, `projects/*/tasks/*.md`, `knowledge/<kind>/*.md` (a
# `knowledge/backlog/` file is a `Backlog`: type and timestamp only). Everything
# else — `index.md`, `log.md`, the `knowledge/{log,papercuts}/` month shards, `sources/`,
# `deliverables/`, a doc a human dropped into a project — is content or navigation. The
# first version of this script validated those
# too and buried 6 real errors under 77 warnings, which is exactly how a validator
# teaches people to ignore it.
#
# BODY PROSE IS NOT CHECKED. A body may cite a closed project's task as history —
# that is the record working as intended. Only FRONTMATTER references, which
# machinery actually follows, must resolve. A `Finding`'s `source:` is provenance no
# machinery follows, so it is NOT checked here: `build-kb-index.sh --check` owns it,
# at WARN (SCHEMA.md, "A `source:` is a durable URL").
#
# `artifacts:` WARNS rather than fails: a research task legitimately declares a
# deliverable before it is written. So does a `not_before:` that is not a YYYY-MM-DD date.
#
# Two task files in one project sharing a `task-NNN` number WARN: `add-task.sh` on two
# clones at once can each take the next number, and renaming one is a human's call.
#
# A `Finding` over 40 lines, or without a one-line `lesson:`, WARNS for the same reason —
# `CONVENTIONS.md` -> "Write less" sets both, and the 133 findings that predate the rule
# average 110 lines. A warning puts them on the cataloguer's list; an error would fail
# every bundle that has one, which is every bundle. So does a `Q<n>:` open question whose
# `### Q<n>` block under `## Question details` is missing, has no options or under 3 depths,
# or has no `Recommendation:` — an ERROR for a question HEAD's copy does not list yet.
#
# EVERY PER-DOCUMENT CHECK RUNS ON EVERY SCOPE — full bundle, `--changed`, or the paths
# you name. The Finding cap reached only a full run while nothing else could name one
# document, so the loop was: write it long, trim it at the next full run. The author now
# gets the warning at the moment of writing.
#
# BUNDLE-LEVEL CHECKS ARE SCOPED OUT WHEN PATHS ARE NAMED: the `knowledge/index.md`
# drift check is the one, and it runs on a named scope only when the index itself is
# named. Otherwise a stale index buried every named document's verdict under its warning.
#
# Run from a control-panel instance root. Generic: no org/repo/path literals.
# Bash + awk only — no jq, no python — so it ships into every instance unchanged.
#
# Verified by tests/validate-bundle.test.sh.
set -euo pipefail
unset CDPATH
. "$(dirname "${BASH_SOURCE[0]:-$0}")/bundle-paths.sh" || exit 2
. "$(dirname "${BASH_SOURCE[0]:-$0}")/kb-words.sh" || exit 2
. "$(dirname "${BASH_SOURCE[0]:-$0}")/validate-baseline.sh" || exit 2
. "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/not-before.sh" || exit 2
DEP_RESOLVE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/dep-resolve.sh"

STRICT=0; CHANGED=0; NAMED=(); NAMED_INDEX=0; BASELINE=""; AGAINST=""; WRITE=""; SKIP_MOUNT=0
usage() { echo "usage: $0 [--strict] [--changed] [--baseline | --against <file>] [<path>...] | --write-baseline [<file>] | --skip-mount [--strict] [<path>...]" >&2; exit 2; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --strict) STRICT=1 ;;
    --changed) CHANGED=1 ;;
    --skip-mount) SKIP_MOUNT=1 ;;
    --baseline) BASELINE=1 ;;
    --against) [[ $# -ge 2 ]] || usage; AGAINST="$2"; shift ;;
    --write-baseline)
      [[ -z "$WRITE" ]] || usage
      WRITE="$AB_VALIDATE_BASELINE"
      if [[ $# -ge 2 && "$2" != -* ]]; then WRITE="$2"; shift; fi ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed 's/^# \{0,1\}//; $d'; exit 0 ;;
    -*) usage ;;
    *) NAMED+=("$1") ;;
  esac
  shift
done
[[ -z "$BASELINE" || -z "$AGAINST" ]] || usage
[[ $SKIP_MOUNT -eq 0 || -z "$WRITE$BASELINE$AGAINST" ]] || usage
if [[ -n "$WRITE" ]]; then
  [[ -z "$BASELINE$AGAINST" ]] || usage
  [[ $CHANGED -eq 0 && ${#NAMED[@]} -eq 0 ]] || {
    echo "validate-bundle: --write-baseline records a full run; it refuses --changed and paths." >&2; exit 2; }
  if [[ -d "$WRITE" ]] || { [[ -s "$WRITE" ]] && [[ "$(head -1 "$WRITE")" != "$VB_HEAD" ]]; }; then
    echo "validate-bundle: --write-baseline: $WRITE is not a baseline file; it overwrites only an empty file or its own." >&2; exit 2
  fi
fi

ab_is_bundle . || {
  echo "validate-bundle: run from a control-panel instance root (instance.config.json)." >&2
  exit 2
}

COMPARE=""
if [[ -n "$AGAINST" ]]; then
  [[ -f "$AGAINST" && -r "$AGAINST" ]] || { echo "validate-bundle: --against: no readable file $AGAINST" >&2; exit 2; }
  COMPARE="$AGAINST"
elif [[ -n "$BASELINE" ]]; then
  if why="$(vb_trusted . "$AB_VALIDATE_BASELINE")"; then
    COMPARE="$AB_VALIDATE_BASELINE"
  else
    echo "validate-bundle: baseline not read — $why; every error counts."
  fi
fi
ERR_ROWS=""

# Closed enums, per type. SCHEMA.md is the contract; this is its enforcement, so
# keep the two in step.
enum_for() {
  case "$1" in
    Objective) echo "active paused achieved dropped" ;;
    Project)   echo "active paused done" ;;
    Phase)     echo "not-started active done" ;;
    Task)      echo "draft ready in-progress in-review blocked cancelled done" ;;
    Finding)   echo "current superseded corrected archived" ;;
    Service)   echo "active deprecated" ;;
    Reference) echo "current superseded" ;;
    *)         echo "" ;;
  esac
}

KNOWN_TYPES="Objective Project Phase Task Design Agent Service Finding Team Runbook Reference Backlog"
# Who wrote a knowledge document — SCHEMA.md, "provenance:". Its own enum, because Team and
# Runbook have no status, so enum_for never reaches them.
KB_TYPES="Service Finding Team Runbook Reference"
PROVENANCE_ENUM="machine mixed human"

# CONVENTIONS.md -> "Write less". Lowering it is free; raising it is a rule change.
FINDING_MAX_LINES=40
# A task's `# Result` counts the lines after its heading up to the next `# ` heading outside a
# fence, or EOF, minus blank lines at either end. Frontmatter is never part of it. A fence
# closes only on its own character, at least as long (CommonMark), so neither heading is fenced.
RESULT_MAX_LINES=15
# conventions/rounds.md -> "A round that ends on a failed check appends ONE line to do_not_repeat". `do-not-repeat.sh append` refuses past it;
# this reports a list already over it, which is the PM's cue to fold the oldest into `# Notes`.
DO_NOT_REPEAT_MAX=10

errors=0; warns=0; checked=0; skipped=0

# Print the frontmatter block. Exit 3 when the file does not open with `---`, and
# exit 4 when it opens but never closes — an unterminated block used to return the
# whole file, so a malformed document with valid-looking fields passed validation.
frontmatter() {
  awk '
    NR==1 && $0!="---" { bad=3; exit }
    /^---$/ { n++; if (n==2) { closed=1; exit } ; next }
    n==1 { print }
    END { if (bad) exit bad; if (!closed) exit 4 }
  ' "$1"
}

# Collect path references from the given frontmatter keys, in BOTH YAML forms:
#   depends_on: [ /a.md, /b.md ]     (inline)
#   depends_on:                       (block)
#     - /a.md
# The line-based first version saw only the inline form, so a valid block sequence
# was silently skipped and the validator could report success while a structural
# reference dangled. No instance uses block style today; nothing forbids it.
# A trailing ` # comment` outside quotes, removed: a `depends_on` reason names paths it is no reference to.
UNCOMMENT_AWK='function uncomment(s,   i, n, ch, q) {
  n = length(s); q = ""
  for (i = 1; i <= n; i++) {
    ch = substr(s, i, 1)
    if (q != "") { if (ch == q) q = ""; continue }
    if (ch == "\"" || ch == "\047") q = ch
    else if (ch == "#" && (i == 1 || substr(s, i - 1, 1) ~ /[[:space:]]/)) { REASON = substr(s, i + 1); return substr(s, 1, i - 1) }
  }
  REASON = ""; return s
}'
refs_for() { # <frontmatter> <key-alternation> <path-regex>
  printf '%s\n' "$1" | awk -v keys="$2" "$UNCOMMENT_AWK"'
    $0 ~ "^(" keys "):" { inblock=1; rest=$0; sub(/^[^:]*:/, "", rest); print uncomment(rest); next }
    inblock && /^[[:space:]]+-[[:space:]]*/ { print uncomment($0); next }
    inblock && /^[[:space:]]*$/ { next }
    /^[^[:space:]]/ { inblock=0 }
  ' | grep -oE "$3" | sort -u || true
}
# Entries of a list-valued key, one per line, in BOTH YAML forms — flow
# (`k: [ a, "b, c" ]`) and block (`k:` then `  - a`), quoted or bare. With `reasons`, a
# trailing comment is dropped and each entry prints as `<0|1><TAB><entry>`: 1 when its line
# carries a non-empty comment and holds no other entry.
list_entries() { # <frontmatter> <key> [reasons]
  printf '%s\n' "$1" | awk -v key="$2" -v reasons="${3:-}" "$UNCOMMENT_AWK"'
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    function emit(s,   q) {
      s = trim(s); q = substr(s, 1, 1)
      if (length(s) > 1 && (q == "\"" || q == SQ) && substr(s, length(s)) == q)
        s = substr(s, 2, length(s) - 2)
      if (s == "") return
      if (reasons == "") print s
      else { out[++no] = s }
    }
    function flush(why,   i) {
      for (i = 1; i <= no; i++) print ((no == 1 && trim(why) != "") ? 1 : 0) "\t" out[i]
      no = 0
    }
    function flow(t,   i, n, ch, inq, q, cur) {
      n = length(t); cur = ""; inq = 0
      for (i = 1; i <= n; i++) {
        ch = substr(t, i, 1)
        if (inq) {
          if (ch == "\\") { cur = cur ch substr(t, i + 1, 1); i++; continue }
          if (ch == q) inq = 0
          cur = cur ch; continue
        }
        if (ch == "\"" || ch == SQ) { inq = 1; q = ch; cur = cur ch; continue }
        if (ch == ",") { emit(cur); cur = ""; continue }
        cur = cur ch
      }
      emit(cur)
    }
    BEGIN { SQ = sprintf("%c", 39) }
    $0 ~ "^" key ":" {
      rest = trim(substr($0, length(key) + 2)); why = ""
      if (reasons != "") { rest = trim(uncomment(rest)); why = REASON }
      # From the LAST `]`, so a trailing `# comment` is not read as an entry.
      if (rest ~ /^\[/) { sub(/^\[/, "", rest); sub(/\][^]]*$/, "", rest); flow(rest); inblock = 0 }
      else if (rest == "" || rest ~ /^#/) inblock = 1
      else { emit(rest); inblock = 0 }
      flush(why)
      next
    }
    inblock && /^[[:space:]]+-[[:space:]]*/ {
      line = $0; sub(/^[[:space:]]+-[[:space:]]*/, "", line); why = ""
      if (reasons != "") { line = uncomment(line); why = REASON }
      emit(line); flush(why); next
    }
    inblock && /^[[:space:]]*$/ { next }
    /^[^[:space:]]/ { inblock = 0 }
  '
}

# How many entries a list-valued key holds. `list_entries` is the one splitter, so flow
# and block form cannot disagree about the same content. It used to count quoted flow
# entries only, and read a block-form list as zero — a shape that let the write it holds
# through in silence.
flow_entries() { # <frontmatter> <key>
  list_entries "$1" "$2" | awk 'END { print NR }'
}

# IS THE FRONTMATTER WELL FORMED? Print one message per structural fault, empty when
# clean. Bash + awk only, like the rest of this file — so this is NOT a YAML parse and
# does not pretend to be one. It is the three fault classes that have actually been
# measured in bundles, each of which made a document unreadable to every YAML consumer
# while sailing past the field checks below:
#
#   1. TWO LIST ENTRIES ON ONE LINE — `- "a"  - "b"`. An agent appending to a block list
#      wrote the new entry on the previous entry's line. Produced by a project-manager
#      tick; committed, pushed, and reported clean by this script for a day. Matched
#      from the start of a structural entry and over escaped quotes, so `\"  - \"`
#      inside one entry's text is content, not a delimiter.
#   2. AN UNESCAPED QUOTE INSIDE A SELF-CONTAINED ENTRY — the scalar ends early and the
#      rest of the line parses as garbage. Seen from prose quotation marks and from a
#      JSON array pasted into a criterion. Only flagged when the line both opens and
#      closes with a quote, so a legal multi-line scalar is not touched.
#   3. AN UNQUOTED VALUE CONTAINING A COLON-SPACE PAIR — `description: a: b` is a YAML
#      mapping error, and a one-line description is where it turns up.
#
# A class is added here when it has been seen, not when it can be imagined: every check
# runs on every document in every bundle, so a speculative one buys false positives on
# somebody's valid prose. Block scalars (`key: |`, `key: >`) are skipped entirely for
# the same reason: their content is text, and all three rules would read it as syntax.
fm_wellformed() { # <frontmatter>
  printf '%s\n' "$1" | awk '
    function unescaped_quotes(t,   i, c, n, prev) {
      n = 0; prev = ""
      for (i = 1; i <= length(t); i++) {
        c = substr(t, i, 1)
        if (c == "\"" && prev != "\\") n++
        prev = (prev == "\\" && c == "\\") ? "" : c
      }
      return n
    }
    # Index of the closing quote of a quoted scalar, escape-aware; 0 when it runs on to
    # the next line, which is a legal multi-line scalar and no business of this rule.
    function close_quote(t,   i, c, prev) {
      prev = substr(t, 1, 1)
      for (i = 2; i <= length(t); i++) {
        c = substr(t, i, 1)
        if (c == "\"" && prev != "\\") return i
        prev = (prev == "\\" && c == "\\") ? "" : c
      }
      return 0
    }
    function indent(t,   p) { p = match(t, /[^ \t]/); return p ? p - 1 : length(t) }
    function block_header(t) {
      return t ~ /^[ \t]*([A-Za-z_][A-Za-z0-9_-]*:|-)[ \t]*[|>][0-9+-]*[ \t]*(#.*)?$/
    }
    # A block scalar is opaque text, so none of the three rules may read it. Skipping it
    # is what keeps prose containing `"  - "` or a colon-space pair from being a fault.
    {
      if (in_block) {
        if ($0 ~ /^[ \t]*$/) next
        if (indent($0) > block_indent) next
        in_block = 0
      }
      if (block_header($0)) { block_indent = indent($0); in_block = 1; next }
    }
    # 1. a second entry opened on this line
    /^[ \t]*-[ \t]+"([^"\\]|\\.)*"[ \t]+-[ \t]+"/ {
      printf "line %d: a list entry is opened on another entry'\''s line (\"  - \") — it belongs on its own line\n", NR
      next
    }
    # 2. a self-contained entry carrying unescaped inner quotes
    /^[ \t]*-[ \t]*"/ {
      body = $0
      sub(/^[ \t]*-[ \t]*/, "", body)
      sub(/[ \t]+$/, "", body)
      # An inline comment is not part of the scalar, and its own quotes are not inner
      # ones — rule 3 already strips one. Only past the closing quote, so a malformed
      # entry that also carries a `#` still counts every quote it opened.
      q = close_quote(body)
      if (q > 0 && substr(body, q + 1) ~ /^[ \t]+#/) body = substr(body, 1, q)
      if (body ~ /^".*"$/ && unescaped_quotes(body) != 2) {
        printf "line %d: %d unescaped double quotes in a quoted entry — escape the inner ones as \\\"\n", NR, unescaped_quotes(body)
      }
      next
    }
    # 3. an unquoted scalar holding a colon-space pair
    /^[A-Za-z_][A-Za-z0-9_]*:[ \t]+[^ \t]/ {
      val = $0
      sub(/^[A-Za-z_][A-Za-z0-9_]*:[ \t]+/, "", val)
      sub(/[ \t]+#.*$/, "", val)
      first = substr(val, 1, 1)
      key = $0; sub(/:.*$/, "", key)
      if (first == "`" || first == "@") {
        printf "line %d: unquoted value for %s opens on %s, which YAML reserves at the start of a plain scalar — quote the value\n", NR, key, first
      } else if (first != "\"" && first != "'\''" && first != "[" && first != "{" \
          && first != "|" && first != ">" && first != "&" && first != "*" \
          && val ~ /: /) {
        printf "line %d: unquoted value for %s contains a colon-space pair — quote the value\n", NR, key
      }
    }
  '
}

question_blocks() { # <file> -> "Q<n> <options> <depths> <recommendation 0|1>" per block under `## Question details`
  awk '
    function flush() { if (q != "") print q, opts, length(d1) + length(d2) + length(d3), rec; q = "" }
    NR == 1 && $0 == "---" { fm = 1; next }
    fm { if ($0 == "---") fm = 0; next }
    /^[[:space:]]*(```|~~~)/ { fence = !fence; next }
    fence { next }
    /^## / { flush(); sec = ($0 ~ /^## Question details[[:space:]]*$/); next }
    !sec { next }
    /^### / { flush(); if ($0 ~ /^### Q[0-9]+[[:space:]]*$/) { q = $2; opts = 0; inopt = 0; d1 = d2 = d3 = ""; rec = 0 }; next }
    q == "" { next }
    /^Recommendation:[[:space:]]*[^[:space:]]/ { rec = 1 }
    /^Options:/ { inopt = 1; next }
    /^[A-Za-z][^:]*:/ { inopt = 0 }
    inopt && /^[0-9]+\.[[:space:]]+[^[:space:]]/ { opts++ }
    /^[-*]?[[:space:]]*Depth 1:[[:space:]]*[^[:space:]]/ { d1 = "x" }
    /^[-*]?[[:space:]]*Depth 2:[[:space:]]*[^[:space:]]/ { d2 = "x" }
    /^[-*]?[[:space:]]*Depth 3:[[:space:]]*[^[:space:]]/ { d3 = "x" }
    END { flush() }
  ' "$1"
}

# HEAD's copy of <file>'s frontmatter; exit 1 when git cannot say. A document missing from
# HEAD is looked up as a staged rename, then by file name (task ids are unique); else, when
# this change deletes any document, it may be a move and is unknown. Only then is it empty:
# everything in it is new.
head_fm() { # <file>
  local p="$1" src
  git rev-parse -q --verify HEAD >/dev/null 2>&1 || return 1
  if ! git cat-file -e "HEAD:$p" 2>/dev/null; then
    p="$(git diff --cached -M --relative --name-status --diff-filter=R HEAD -- . 2>/dev/null \
         | awk -F'\t' -v n="${1#./}" '$3 == n { print $2 }')" || return 1
    [[ -n "$p" ]] || p="$(git ls-tree -r --name-only HEAD -- . 2>/dev/null \
         | awk -v b="/$(basename "$1")" 'substr($0, length($0) - length(b) + 1) == b')" || return 1
    [[ "$(grep -c . <<<"$p")" -le 1 ]] || return 1
    if [[ -z "$p" ]]; then
      [[ -z "$(git diff --relative --name-only --diff-filter=D HEAD -- '*.md' 2>/dev/null)" ]] || return 1
      return 0
    fi
    p="./$p"
  fi
  # Read whole, never piped into frontmatter: it stops at the closing `---`, and the
  # SIGPIPE that sends `git show` on a large document is a failure under pipefail.
  src="$(git show "HEAD:$p" 2>/dev/null)" || return 1
  frontmatter /dev/stdin <<<"$src" || true
}
head_labels() { # <file> -> labels of the open questions HEAD's copy lists; exit 1 when git cannot say
  local hfm
  hfm="$(head_fm "$1")" || return 1
  list_entries "$hfm" open_questions | sed -n 's/^\(Q[0-9][0-9]*\):.*/\1/p'
}
# Whether the uncommitted change adds <text> to $file's frontmatter (as a <key> entry when
# named); never when git cannot say. A check scoped this way errors, else warns (conventions #9).
new_in_change() { # <text> [<key>]
  if [[ -z "$head_state" ]]; then head_state=1; head_text="$(head_fm "$file")" || head_state=unknown; fi
  [[ "$head_state" == 1 ]] || return 1
  if [[ $# -gt 1 ]]; then ! grep -qxF -- "$1" <<<"$(list_entries "$head_text" "$2")"
  else ! grep -qF -- "$1" <<<"$head_text"; fi
}

fail() {
  ERR_ROWS+="$1"$'\t'"${2//$'\t'/ }"$'\n'; errors=$((errors+1))
  [[ -n "$COMPARE" ]] || printf '  ERROR  %s\n         %s\n' "$1" "$2"
}
warn() { printf '  WARN   %s\n         %s\n' "$1" "$2"; warns=$((warns+1)); }

collect_files() {
  find ./objectives -maxdepth 1 -name '*.md' 2>/dev/null || true
  find ./projects -maxdepth 2 -name 'project.md' 2>/dev/null || true
  find ./projects -mindepth 2 -maxdepth 2 -name 'design.md' 2>/dev/null || true
  find ./projects -path '*/phases/*.md' 2>/dev/null || true
  find ./projects -path '*/tasks/*.md' 2>/dev/null || true
  find ./knowledge -mindepth 2 -maxdepth 2 -type f -name '*.md' 2>/dev/null || true
}

FILE_LIST="$(collect_files | grep -vE '/(index|log)\.md$|^\./knowledge/(log|papercuts)/' | sort -u || true)"

if [[ $SKIP_MOUNT -eq 1 && $CHANGED -eq 0 && ${#NAMED[@]} -eq 0 ]] &&
   [[ -d "$AB_DIR/kb.git" || -d "$AB_DIR_BEFORE/kb.git" ]]; then
  mounted="$(grep -c '^\./knowledge/' <<<"$FILE_LIST" || true)"
  if [[ "$mounted" -gt 0 ]]; then
    FILE_LIST="$(grep -v '^\./knowledge/' <<<"$FILE_LIST" || true)"
    printf '  SKIPPED  knowledge/ (%d document(s))\n           lives in a knowledge mount; a run without --skip-mount validates it\n' "$mounted"
    skipped=$((skipped+mounted))
  fi
fi

# A scope narrows the SAME list, so `collect_files` stays the one answer to "is this a
# concept document" and the ignore rules hold on every run.
HERE="$(pwd -P)"
# An absolute path and `$PWD` disagree through a symlinked parent (/tmp on macOS), so the
# form is canonicalised rather than prefix-stripped.
canon() { # <path> -> ./<path> relative to the bundle root, else unchanged
  local d b
  case "$1" in /*) ;; *) printf './%s\n' "${1#./}"; return ;; esac
  d="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)" || { printf '%s\n' "$1"; return; }
  b="$(basename "$1")"
  case "$d" in
    "$HERE")   printf './%s\n' "$b" ;;
    "$HERE"/*) printf './%s\n' "${d#"$HERE"/}/$b" ;;
    *)         printf '%s\n' "$1" ;;
  esac
}

if [[ $CHANGED -eq 1 || ${#NAMED[@]} -gt 0 ]]; then
  scope=()
  if [[ $CHANGED -eq 1 ]]; then
    git rev-parse --is-inside-work-tree >/dev/null 2>&1 || {
      echo "validate-bundle: --changed needs a git work tree; without one 'no changes' and 'could not look' are the same answer." >&2
      exit 2
    }
    while IFS= read -r p; do
      [[ -z "$p" ]] || scope+=("$(canon "$p")")
    done < <({ git diff --name-only --relative HEAD; git ls-files -o --exclude-standard; } 2>/dev/null || true)
  fi
  # A path you NAMED and did not get is worth a line; in --changed every other file is one.
  for p in ${NAMED[@]+"${NAMED[@]}"}; do
    scope+=("$(canon "$p")")
    [[ "${scope[${#scope[@]}-1]}" != ./knowledge/index.md ]] || { NAMED_INDEX=1; continue; }
    # A here-string, never `printf | grep -q`: under pipefail, grep's early exit SIGPIPEs printf.
    grep -qFx -- "${scope[${#scope[@]}-1]}" <<<"$FILE_LIST" && continue
    printf '  SKIP   %s\n         not a concept document — %s names the locations that are\n' "$p" "$AB_SCHEMA"
    skipped=$((skipped+1))
  done
  FILE_LIST="$(printf '%s\n' ${scope[@]+"${scope[@]}"} | sort -u | grep -Fxf <(printf '%s\n' "$FILE_LIST") - || true)"
fi

# --- a credential in the tracked config (SCHEMA.md → "Per-machine config overrides") ---
if [[ ${#NAMED[@]} -eq 0 ]] && grep -Eqs '"slackToken"[[:space:]]*:[[:space:]]*"' instance.config.json; then
  fail "instance.config.json" "slackToken is a credential and is never tracked — move it to instance.config.local.json or LOOPD_SLACK_TOKEN, and rotate it: this file's history keeps the value"
fi

while IFS= read -r file; do
  [[ -n "$file" ]] || continue
  rel="${file#./}"
  fm_rc=0
  fm="$(frontmatter "$file")" || fm_rc=$?
  if [[ $fm_rc -eq 3 ]] || { [[ $fm_rc -eq 0 ]] && [[ -z "$fm" ]]; }; then
    fail "$rel" "no YAML frontmatter, but it sits in a schema-defined location"
    continue
  fi
  if [[ $fm_rc -eq 4 ]]; then
    fail "$rel" "frontmatter opens with --- but is never closed by a second ---"
    continue
  fi
  checked=$((checked+1))

  # STRUCTURE BEFORE FIELDS. A document whose frontmatter does not hold together is
  # unreadable to every YAML consumer, and the field checks below — sed and grep over
  # lines — cannot see that: they happily find `type:` in a block whose next line has
  # already broken the parse. So this runs first, and a fault here stops the document,
  # the way an unterminated block above does.
  fm_faults="$(fm_wellformed "$fm")"
  if [[ -n "$fm_faults" ]]; then
    while IFS= read -r fault; do
      [[ -n "$fault" ]] && fail "$rel" "malformed frontmatter — $fault"
    done <<< "$fm_faults"
    continue
  fi

  type="$(printf '%s\n' "$fm" | sed -n 's/^type:[[:space:]]*//p' | head -1)"
  if [[ -z "$type" ]]; then
    fail "$rel" "missing required field: type — add \`type: <Type>\` to the frontmatter, one of: $KNOWN_TYPES; SCHEMA.md defines each under its \`## type:\` heading"
    continue
  fi
  case " $KNOWN_TYPES " in
    *" $type "*) : ;;
    *) fail "$rel" "unknown type '$type' (known: $KNOWN_TYPES)" ;;
  esac

  allowed="$(enum_for "$type")"
  if [[ -n "$allowed" ]]; then
    status="$(printf '%s\n' "$fm" | sed -n 's/^status:[[:space:]]*//p' | head -1 | sed 's/[[:space:]]*#.*//;s/[[:space:]]*$//')"
    if [[ -z "$status" ]]; then
      fail "$rel" "type $type requires a status (one of: $allowed)"
    else
      case " $allowed " in
        *" $status "*) : ;;
        *) fail "$rel" "status '$status' is not valid for type $type (one of: $allowed)" ;;
      esac
    fi
  fi

  if [[ $type == Service || $type == Task ]] && grep -q '^deploy:' <<<"$fm"; then
    while IFS= read -r dv; do
      case "$dv" in manual|auto) ;; *) fail "$rel" "deploy '$dv' is not valid (one of: manual auto; absent ⇒ auto) — SCHEMA.md → type: $type" ;; esac
    # Unquote BEFORE dropping a comment: `"manual # note"` must be reported whole.
    done <<<"$(sed -n 's/^deploy:[[:space:]]*//p' <<<"$fm" | awk -v q="'" '{ v = $0
      if (v ~ /^"[^"]*"[[:space:]]*(#.*)?$/) { v = substr(v, 2); sub(/"[[:space:]]*(#.*)?$/, "", v) }
      else if (v ~ ("^" q "[^" q "]*" q "[[:space:]]*(#.*)?$")) { v = substr(v, 2); sub(q "[[:space:]]*(#.*)?$", "", v) }
      else { sub(/[[:space:]]#.*$/, "", v); sub(/[[:space:]]+$/, "", v) }
      print v }')"
  fi

  if [[ $type == Task && "$rel" =~ ^projects/[^/]+/tasks/(task-[0-9]+)[.-] ]]; then
    tnum="${BASH_REMATCH[1]}"; twins=""
    for t in "$(dirname "$file")/$tnum".md "$(dirname "$file")/$tnum"-*.md; do
      if [[ -f "$t" && "$t" != "$file" ]]; then twins+=" ${t##*/}"; fi
    done
    [[ -z "$twins" ]] || warn "$rel" "shares $tnum with$twins — two clones added a task at once; rename one to the next free number"
  fi

  if [[ $type == Service ]]; then
    srepo="$(sed -n 's/^repo:[[:space:]]*//p' <<<"$fm" | head -1 | sed 's/[[:space:]]*#.*//;s/[[:space:]]*$//' \
             | sed 's/^"\(.*\)"$/\1/; s/^'"'"'\(.*\)'"'"'$/\1/')"
    if [[ -n "$srepo" ]] && { [[ "$(kb_repo_norm "$srepo")" != "$srepo" ]] || [[ ! "$srepo" =~ ^[^/]+/[^/]+$ ]]; }; then
      warn "$rel" "repo: '$srepo' is not the canonical <org>/<repo> form (lowercase, no .git, no URL) — service-doc.sh matches it as '$(kb_repo_norm "$srepo")' ($AB_SCHEMA, type: Service)"
    fi
  fi

  if ! grep -q '^timestamp:[[:space:]]*[^[:space:]]' <<<"$fm"; then
    fail "$rel" "missing required field: timestamp"
  fi

  if [[ " $KB_TYPES " == *" $type "* ]]; then
    prov="$(printf '%s\n' "$fm" | sed -n 's/^provenance:[[:space:]]*//p' | head -1 | sed 's/[[:space:]]*#.*//;s/[[:space:]]*$//')"
    if [[ -z "$prov" ]]; then
      fail "$rel" "type $type requires provenance (one of: $PROVENANCE_ENUM) — migrate-bundle.sh --apply fills it from git"
    elif [[ " $PROVENANCE_ENUM " != *" $prov "* ]]; then
      fail "$rel" "provenance '$prov' is not one of: $PROVENANCE_ENUM ($AB_SCHEMA, 'provenance:')"
    fi
  fi

  if [[ "$type" == Finding ]]; then
    lines="$(awk 'NR==1 && $0=="---" { fm=1; next } fm && $0=="---" { fm=0; next } !fm { n++ } END { print n+0 }' "$file")"
    if [[ "$lines" -gt $FINDING_MAX_LINES ]]; then
      warn "$rel" "Finding body is $lines lines; $AB_CONVENTIONS → \"Write less\" caps it at $FINDING_MAX_LINES — the history behind it belongs in the task doc"
    fi
    if ! grep -q '^lesson:[[:space:]]*[^[:space:]]' <<<"$fm"; then
      warn "$rel" "Finding has no one-line 'lesson:' — the takeaway the next agent needs, required by $AB_CONVENTIONS → \"Write less\""
    fi
    # `author:` is the GitHub login that filed it. Provenance has to survive a file move,
    # so it is frontmatter and never the path — there are no per-user folders in the KB.
    author="$(printf '%s\n' "$fm" | sed -n 's/^author:[[:space:]]*//p' | head -1 \
              | sed 's/[[:space:]]*$//; s/^"\(.*\)"$/\1/; s/^'"'"'\(.*\)'"'"'$/\1/')"
    if [[ -n "$author" ]] && ! grep -qE '^[A-Za-z0-9]+(-[A-Za-z0-9]+)*$' <<<"$author"; then
      warn "$rel" "author: '$author' is not a GitHub login ($AB_SCHEMA, 'author:')"
    fi
    # The index row, the tags and the supersession edges are build-kb-index.sh's half of
    # the contract; it reads knowledge/index.md, which is not a concept document.
    if grep -q '^superseded_by:[[:space:]]*[^[:space:]]' <<<"$fm" \
       && [[ "$(printf '%s\n' "$fm" | sed -n 's/^status:[[:space:]]*//p' | head -1)" != superseded ]]; then
      fail "$rel" "carries superseded_by: but status is not 'superseded' — $AB_SCHEMA 'Superseding a Finding' sets both"
    fi
  fi

  if [[ "$type" == Task ]]; then
    n="$(flow_entries "$fm" do_not_repeat)"
    if [[ "$n" -gt $DO_NOT_REPEAT_MAX ]]; then
      warn "$rel" "do_not_repeat carries $n entries; $AB_CONVENTIONS_DIR/rounds.md caps it at $DO_NOT_REPEAT_MAX — the project-manager folds the oldest into '# Notes'"
    fi
    n="$(awk 'function run(s, c,   k) { while (substr(s, k + 1, 1) == c) k++; return k }
      NR==1 && $0=="---" { fm=1; next } fm { if ($0=="---") fm=0; next }
      { t = $0; sub(/^ ? ? ?/, "", t); c = substr(t, 1, 1); k = (c == "`" || c == "~") ? run(t, c) : 0
        if (fence) { if (c == fc && k >= fl && substr(t, k + 1) ~ /^[ \t]*$/) fence = 0 }
        else if (k >= 3 && !(c == "`" && index(substr(t, k + 1), "`"))) { fence = 1; fc = c; fl = k }
        else if (/^# /) { if (in_r) exit; in_r = /^# Result[[:space:]]*$/; next } }
      in_r { if ($0 ~ /^[[:space:]]*$/) { if (n) gap++ } else { n += gap + 1; gap = 0 } }
      END { print n+0 }' "$file")"
    if [[ "$n" -gt $RESULT_MAX_LINES ]]; then
      warn "$rel" "# Result is $n lines; $AB_CONVENTIONS → \"Write less\" caps it at $RESULT_MAX_LINES — the reasoning belongs in '# Notes'"
    fi
    nbrc=0; nb="$(not_before "$file")" || nbrc=$?
    [[ $nbrc -ne 2 ]] || warn "$rel" "not_before: '$nb' is not a YYYY-MM-DD date, so the Needs-you row ignores it ($AB_SCHEMA, 'not_before:')"

    # `open_caveats` holds a TERMINAL write only — `done`/`cancelled`. Any other status
    # with a caveat outstanding is the normal working state and stays silent.
    if [[ "$status" == "done" || "$status" == cancelled ]]; then
      while IFS= read -r caveat; do
        [[ -n "$caveat" ]] || continue
        fail "$rel" "status '$status' is held by an open caveat ($AB_SCHEMA 'open_caveats' — clear it with evidence, in its own edit): $caveat"
      done <<< "$(list_entries "$fm" open_caveats)"
    fi

    blocks=""; old_labels=""; old_known=""
    while IFS= read -r question; do
      label="$(sed -n 's/^\(Q[0-9][0-9]*\):.*/\1/p' <<<"$question")"
      [[ -n "$label" ]] || continue
      [[ -n "$blocks" ]] || blocks="$(question_blocks "$file")"
      row="$(awk -v q="$label" '$1 == q { print; exit }' <<<"$blocks")"
      nrec=0; [[ -z "$row" ]] || read -r _ nopt ndepth nrec <<<"$row"
      # Missing on a question the uncommitted change ADDS errors: its author is still here to
      # write one, so nothing accumulates for migrate-bundle.sh to repair (docs/conventions.md #9).
      if [[ "$nrec" == 0 && "${question#"$label": }" != advisor:* ]]; then
        if [[ -z "$old_known" ]]; then
          old_known=1; old_labels="$(head_labels "$file")" || old_known=unknown
        fi
        if [[ "$old_known" == 1 ]] && ! grep -qxF -- "$label" <<<"$old_labels"; then
          if [[ -z "$row" ]]; then
            fail "$rel" "open question $label is new in this change and has no '### $label' block under '## Question details', so no 'Recommendation:' ($AB_SCHEMA, 'Question details')"
            continue
          fi
          fail "$rel" "open question $label is new in this change and '### $label' has no 'Recommendation:' line ($AB_SCHEMA, 'Question details')"
        elif [[ -n "$row" ]]; then
          warn "$rel" "'### $label' has no 'Recommendation:' line ($AB_SCHEMA, 'Question details')"
        fi
      fi
      if [[ -z "$row" ]]; then
        warn "$rel" "open question $label has no '### $label' block under '## Question details' ($AB_SCHEMA, 'Question details')"
        continue
      fi
      [[ "$nopt" -gt 0 ]] || warn "$rel" "'### $label' has an empty 'Options:' list ($AB_SCHEMA, 'Question details')"
      [[ "$ndepth" -ge 3 ]] || warn "$rel" "'### $label' has $ndepth of 3 context depths ($AB_SCHEMA, 'Question details')"
    done <<< "$(list_entries "$fm" open_questions)"
  fi

  if [[ "$type" == Design ]]; then
    while IFS= read -r tid; do
      [[ -n "$tid" ]] || continue
      compgen -G "$(dirname "$file")/tasks/$tid.md" >/dev/null || compgen -G "$(dirname "$file")/tasks/$tid-*.md" >/dev/null \
        || fail "$rel" "tasks: maps $tid, but no $tid file is under $(dirname "$rel")/tasks/ ($AB_SCHEMA, 'type: Design')"
    done <<< "$(list_entries "$fm" tasks | grep -oE 'task-[0-9]+' | sort -u || true)"
  fi

  head_state=""
  structural="$(refs_for "$fm" 'objective|project|phase|depends_on' '/?(objectives|projects|knowledge|agents)/[A-Za-z0-9._/-]+[.]md')"
  while IFS= read -r ref; do
    [[ -n "$ref" && ! -e "./${ref#/}" ]] || continue
    if [[ "$ref" == /* ]] || new_in_change "$ref"; then fail "$rel" "dangling reference: /${ref#/}"
    else warn "$rel" "dangling reference: /${ref#/}"; fi
  done <<< "$structural"

  if [[ "$type" == Task && "$rel" == projects/*/tasks/*.md ]]; then
    while IFS=$'\t' read -r why dep; do
      [[ -n "$dep" ]] || continue
      [[ "$why" == 1 || "$status" == done || "$status" == cancelled ]] \
        || warn "$rel" "depends_on $dep has no reason: end its line with \`# <the artifact it builds on>\` ($AB_SCHEMA, 'type: Task')"
      rc=0; got="$(bash "$DEP_RESOLVE" "$file" "$dep")" || rc=$?
      [[ $rc -eq 1 ]] || continue
      [[ "$dep" == */*.md && "$got" == "unresolvable no task" ]] && continue
      if new_in_change "$dep" depends_on; then fail "$rel" "depends_on $dep unresolvable: ${got#unresolvable }"
      else warn "$rel" "depends_on $dep unresolvable: ${got#unresolvable }"; fi
    done <<< "$(list_entries "$fm" depends_on reasons)"
  fi

  declared="$(refs_for "$fm" 'artifacts' '/projects/[A-Za-z0-9._/-]+[.]md')"
  while IFS= read -r ref; do
    [[ -n "$ref" ]] || continue
    [[ -e ".$ref" ]] || warn "$rel" "declared artifact does not exist yet: $ref"
  done <<< "$declared"
done <<< "$FILE_LIST"

# knowledge/index.md is DERIVED. A row the generator would not produce is a row somebody
# hand-wrote, and a hand-written row is the conflict magnet the generator exists to remove.
kb_gen="$(cd "$(dirname "$0")" 2>/dev/null && pwd || true)/build-kb-index.sh"
if [[ ( ${#NAMED[@]} -eq 0 || $NAMED_INDEX -eq 1 ) && -r knowledge/index.md && -x "$kb_gen" ]]; then
  if ! bash "$kb_gen" --print 2>/dev/null | diff -q - knowledge/index.md >/dev/null 2>&1; then
    warn "knowledge/index.md" "carries rows the generator would not produce — it is derived, never hand-edited."
    ab_say_run "         Regenerate it with:" build-kb-index.sh
    ab_say_run "         Name each row with:" build-kb-index.sh --check
  fi
fi

failed=$errors
if [[ -n "$COMPARE" ]]; then
  scope_file=""
  if [[ $CHANGED -eq 1 || ${#NAMED[@]} -gt 0 ]]; then
    scope_file="$(mktemp)"; sed -n 's|^\./||p' <<<"$FILE_LIST" > "$scope_file"
  fi
  cmp="$(vb_compare <(printf '%s' "$ERR_ROWS") <(vb_section "$COMPARE" validate) ${scope_file:+"$scope_file"})"
  [[ -z "$scope_file" ]] || rm -f "$scope_file"
  while IFS=$'\t' read -r tag p m; do
    if [[ "$tag" == NEW ]]; then printf '  ERROR  %s\n         %s\n' "$p" "$m"; fi
  done <<<"$cmp"
  IFS=$'\t' read -r _ bl failed fixed <<<"$(tail -1 <<<"$cmp")"
fi

echo "---"
# init-bundle.sh step 6 parses this line; tests/init-migrate-hint.test.sh pins the format.
printf 'validate-bundle: checked %d, skipped %d, %d errors, %d warnings.\n' "$checked" "$skipped" "$errors" "$warns"
if [[ -n "$COMPARE" ]]; then
  if [[ -z "$scope_file" ]]; then
    printf 'validate-bundle: baselined %d, new %d, fixed %d.\n' "$bl" "$failed" "$fixed"
  else
    printf 'validate-bundle: baselined %d, new %d.\n' "$bl" "$failed"
  fi
fi
if [[ -n "$WRITE" ]]; then
  mkdir -p "$(dirname "$WRITE")"
  kb_rows=""
  [[ ! -x "$kb_gen" ]] || kb_rows="$(bash "$kb_gen" --check 2>&1 | vb_rows_from_report || true)"
  { echo "$VB_HEAD"
    echo "# <section>	<path>	<message>; a repeated row is a repeated error (validate-baseline.sh)."
    printf '%s' "$ERR_ROWS" | sed 's/^/validate	/'
    [[ -z "$kb_rows" ]] || printf '%s\n' "$kb_rows" | sed 's/^/knowledge	/'
  } > "$WRITE.$$" && mv -f "$WRITE.$$" "$WRITE"
  printf 'validate-bundle: wrote %d validate and %d knowledge row(s) to %s.\n' \
    "$errors" "$(grep -c . <<<"$kb_rows" || true)" "$WRITE"
  exit 0
fi
[[ $failed -eq 0 ]] || exit 1
if [[ $STRICT -eq 1 && $warns -gt 0 ]]; then
  echo "(--strict: warnings are failures)"
  exit 1
fi
exit 0
