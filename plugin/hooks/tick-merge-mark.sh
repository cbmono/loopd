#!/usr/bin/env bash
# tick-merge-mark.sh — PostToolUse (Bash). After a delegated `gh pr merge --squash
# --match-head-commit <sha>` in the session `.tick-lock` records, posts the one marker comment
# `merge-marker.sh line <claimant>` once its read says MERGED at the pinned head, retrying a failed
# post once; only for a PR a task's `pr:` names. `--auto`, a read not MERGED, failed or at another
# head, or a second failed post appends `merge marker failed <pr> <tick-id>` to the `# Notes` of
# each task naming the PR, and exits 1. A marker already there, another session, no tick id, no
# bundle, or gh saying `was already merged` (a merge before the tick's): nothing, exit 0. Reads
# the merge command and its output only; never decides or blocks it. A merge confirmed at a head
# whose receipt marks a GATE_FILES hit also appends `loop merged gate-file PR <url> at <head>` to
# those `# Notes` and writes its AB_GATE_MERGES mark (lib/gate-mark.sh), its class from critical-class.sh.
# Either merge note ends with the receipt's `verdict=review:<id> by=<login>` pairs (clearance-receipt.sh
# verdicts); a merge with no gate-file hit gets `loop merged PR <url> at <head> …` only when it has one.
# Reasoning: facts-from-code/task-007.
# Verified by tests/tick-merge-mark.test.sh.
set -uo pipefail
unset CDPATH

payload="$(cat 2>/dev/null)" || exit 0
case "$payload" in *merge*) ;; *) exit 0 ;; esac
root="$(cd -P -- "${CLAUDE_PROJECT_DIR:-$PWD}" 2>/dev/null && pwd -P)" || exit 0
[ -f "$root/instance.config.json" ] || exit 0
command -v jq >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 || exit 0
SC="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../scripts" 2>/dev/null && pwd)" || exit 0
. "$SC/bundle-paths.sh" 2>/dev/null || exit 0
. "$SC/lib/gate-mark.sh" 2>/dev/null || exit 0

lock_field() { awk -v k="$1:" '!/^#/ && index($0, k) == 1 { sub(/^[^:]*:[[:space:]]*/, ""); print; exit }' "$root/$AB_LOCK" 2>/dev/null; }
sid="$(jq -r '.session_id // ""' <<<"$payload" 2>/dev/null)"
held="$(lock_field session)"
[ -n "$sid" ] && [ -n "$held" ] || exit 0
[ "$sid" = "$held" ] || exit 0
tick="$(lock_field claimant | grep -xE 'tick-[0-9]{8}T[0-9]{6}Z-[0-9a-z]+')" || exit 0

cmd="$(jq -r '.tool_input.command // ""' <<<"$payload" 2>/dev/null)"
cwd="$(jq -r '.cwd // ""' <<<"$payload" 2>/dev/null)"
earlier="$(jq -r '.tool_response // "" | tostring | test("was already merged")' <<<"$payload" 2>/dev/null)"
merges="$(python3 - "$cmd" <<'PY' 2>/dev/null
import re, shlex, sys
VALUE = {"--match-head-commit", "--body", "--body-file", "--subject", "--author-email", "-R", "--repo"}
lex = shlex.shlex(sys.argv[1], posix=True, punctuation_chars=";&|()\n")
lex.whitespace = " \t\r"
lex.whitespace_split = True
try:
    toks = list(lex)
except ValueError:
    sys.exit(0)
segs, cur = [], []
for t in toks:
    if t and set(t) <= set(";&|()\n"):
        segs.append(cur); cur = []
    else:
        cur.append(t)
segs.append(cur)
for s in segs:
    for i in range(len(s) - 2):
        if s[i].rsplit("/", 1)[-1] != "gh" or s[i + 1:i + 3] != ["pr", "merge"]:
            continue
        f = {"--squash": "0", "--auto": "0", "--match-head-commit": "-", "--repo": "-"}
        op, rest, j = "-", s[i + 3:], 0
        while j < len(rest):
            w = rest[j]; j += 1
            k, eq, v = w.partition("=")
            if w in ("--squash", "--auto"):
                f[w] = "1"
            elif k in VALUE and eq:
                f["--repo" if k == "-R" else k] = v
            elif w in VALUE:
                v = rest[j] if j < len(rest) else ""; j += 1
                f["--repo" if w == "-R" else w] = v
            elif not w.startswith("-"):
                op = w
        if not re.fullmatch(r"\d+|https://github\.com/[\w.-]+/[\w.-]+/pull/\d+", op):
            continue
        if not re.fullmatch(r"[\w.-]+/[\w.-]+|-", f["--repo"] or "-"):
            continue
        print(f["--squash"], f["--auto"], f["--match-head-commit"] or "-", f["--repo"] or "-", op)
PY
)" || exit 0
[ -n "$merges" ] || exit 0

origin_nwo() {
  local u o n
  u="$(git -C "${cwd:-.}" remote get-url origin 2>/dev/null)" || return 0
  u="${u%.git}"; u="${u%/}"; o="${u%/*}"; o="${o##*/}"; o="${o##*:}"; n="${u##*/}"
  [ "$o" != "$u" ] && [[ "$o/$n" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] && printf '%s/%s' "$o" "$n"
}
names_pr() { # <task doc> <owner/repo> <number> — 0 when its frontmatter `pr:` names that PR (merge-permit.sh's lookup)
  local re; re="$(printf '%s' "$2" | sed 's/[.+*?^$|]/\\&/g')"
  awk '/^---[[:space:]]*$/ { fm++; if (fm == 2) exit; next }
       fm == 1 && /^[A-Za-z_][A-Za-z0-9_-]*:/ { inpr = ($0 ~ /^pr:/) }
       fm == 1 && inpr { print }' "$1" 2>/dev/null \
    | grep -Eq "/$re/pull/$3([^0-9]|$)"
}
rc=0
N=0
note() { # <owner/repo> <number> <line> — once on the `# Notes` of each task naming the PR; N counts them
  local t; N=0
  for t in "$root"/projects/*/tasks/*.md; do
    [ -f "$t" ] && names_pr "$t" "$1" "$2" || continue
    N=$((N + 1))
    grep -qF -- "$3" "$t" && continue
    NOTE="* $(date -u +%Y-%m-%dT%H:%M:%SZ) $3" awk '
      BEGIN { l = ENVIRON["NOTE"] }
      { L[NR] = $0 }
      END {
        s = 0; for (i = 1; i <= NR; i++) if (L[i] ~ /^# Notes[[:space:]]*$/) s = i
        if (!s) { for (i = 1; i <= NR; i++) print L[i]; print ""; print "# Notes"; print ""; print l; exit }
        e = NR; for (i = s + 1; i <= NR; i++) if (L[i] ~ /^# /) { e = i - 1; break }
        while (e > s && L[e] ~ /^[[:space:]]*$/) e--
        for (i = 1; i <= e; i++) print L[i]
        if (e == s) print ""
        print l
        for (i = e + 1; i <= NR; i++) print L[i]
      }' "$t" > "$t.$$" && mv "$t.$$" "$t" || rm -f "$t.$$"
  done
}
failed() { # <url> <owner/repo> <number> <why>
  local line="merge marker failed $1 $tick"
  note "$2" "$3" "$line"
  echo "tick-merge-mark: $line — $4 (task docs: $N)" >&2
  rc=1
}
gate_merged() { # <url> <owner/repo> <number> <head> [verdicts] — the tick merged a PR whose receipt marks a GATE_FILES hit
  local dir="$root/$AB_GATE_MERGES" v m c
  note "$2" "$3" "loop merged gate-file PR $1 at $4${5:+ $5}"
  v="$(head -n1 "$SC/../VERSION" 2>/dev/null | tr -cd '0-9A-Za-z.-')"; v="${v:-unknown}"
  c="$(bash "$SC/critical-class.sh" --bundle "$root" --repo "$2" --pr "$3" --head "$4" 2>/dev/null | head -n1)"
  mkdir -p "$dir" 2>/dev/null && { [ -e "$dir/.gitignore" ] || printf '*\n' > "$dir/.gitignore"; } || return 0
  for m in "$dir"/*; do [ -f "$m" ] && { ! gm_read "$m" || [ "$GM_VER" != "$v" ]; } && rm -f "$m"; done
  gm_write "$dir/$(printf '%s' "$2" | tr -c 'A-Za-z0-9._-' '_')_$3" "$1" "$4" "$v" "${c:-unknown}"
}

while read -r squash auto sha repo op; do
  [ "$squash" = 1 ] && [[ "$sha" =~ ^[0-9a-fA-F]{7,}$ ]] || continue
  case "$op" in
    https://*) num="${op##*/}"; repo="${op#https://github.com/}"; repo="${repo%/pull/*}" ;;
    *) num="$op"; [ "$repo" != - ] || repo="$(origin_nwo)" ;;
  esac
  [ -n "$repo" ] && [ "$repo" != - ] || { echo "tick-merge-mark: cannot resolve the repository of PR $num ($tick)" >&2; rc=1; continue; }
  url="https://github.com/$repo/pull/$num"
  bash "$SC/forge-cache.sh" drop --instance "$root" "$url" 2>/dev/null
  owned=""; for t in "$root"/projects/*/tasks/*.md; do [ -f "$t" ] && names_pr "$t" "$repo" "$num" && { owned=1; break; }; done
  [ -n "$owned" ] || { echo "tick-merge-mark: no task names $url ($tick) — no marker" >&2; rc=1; continue; }
  [ "$earlier" != true ] || { echo "tick-merge-mark: $url was already merged before this command ($tick) — no marker" >&2; continue; }
  [ "$auto" = 0 ] || { failed "$url" "$repo" "$num" "an --auto merge is queued, not merged"; continue; }
  row="$(bash "$SC/merge-marker.sh" read "$url" 2>/dev/null)" || { failed "$url" "$repo" "$num" "the post-merge read failed"; continue; }
  read -r _ state head mark <<<"$row"
  [ "$state" = MERGED ] || { failed "$url" "$repo" "$num" "the post-merge read says $state"; continue; }
  sha="$(tr 'A-F' 'a-f' <<<"$sha")"
  [ "${head#"$sha"}" != "$head" ] || { failed "$url" "$repo" "$num" "the merged head $head is not the pinned $sha"; continue; }
  vs="$(bash "$SC/clearance-receipt.sh" verdicts --bundle "$root" --repo "$repo" --pr "$num" --head "$head" 2>/dev/null | tr '\n' ' ')"
  vs="${vs% }"
  if bash "$SC/clearance-receipt.sh" gate-files --bundle "$root" --repo "$repo" --pr "$num" --head "$head" >/dev/null 2>&1; then
    gate_merged "$url" "$repo" "$num" "$head" "$vs"
  elif [ -n "$vs" ]; then
    note "$repo" "$num" "loop merged PR $url at $head $vs"
  fi
  [ "$mark" = - ] || continue
  text="$(bash "$SC/merge-marker.sh" line "$tick")" || { failed "$url" "$repo" "$num" "no marker text"; continue; }
  gh pr comment "$url" --body "$text" >/dev/null 2>&1 </dev/null \
    || gh pr comment "$url" --body "$text" >/dev/null 2>&1 </dev/null \
    || failed "$url" "$repo" "$num" "posting the marker failed twice"
done <<<"$merges"
exit "$rc"
