#!/usr/bin/env bash
# validate-baseline.sh — the standing-error baseline: rows, comparison and trust. Sourced, never run.
#
# `.loopd/validate-baseline.txt` holds one row per standing error, `<section>\t<path>\t<message>`:
# section `validate` (validate-bundle.sh) or `knowledge` (build-kb-index.sh --check). A repeated
# row is a repeated error; `#` lines are comments. Only `validate-bundle.sh --write-baseline` writes it.
# A row's key is path plus message with any `one of:` / `known:` list dropped, so a release that
# changes an enum neither adds nor fixes one. A file is trusted only when its content is HEAD's,
# no index flag hides an edit, and the last commit to it (replace refs ignored) names no plugin
# agent; otherwise it is read as absent. An agent committing under the clone's own identity is
# indistinguishable here: deny-destructive.sh `baseline_write` is the layer that refuses it.
# Verified by tests/validate-bundle.test.sh and tests/kb-sweep-trigger.test.sh.

VB_HEAD='# validate-bundle baseline — written by validate-bundle.sh --write-baseline, never by hand.'

VB_KEY='function vbkey(p, m) {
  gsub(/\(one of: [^)]*\)/, "(one of: ...)", m); gsub(/\(known: [^)]*\)/, "(known: ...)", m)
  gsub(/one of: [A-Za-z][A-Za-z -]*[A-Za-z]/, "one of: ...", m)
  return p "\t" m }'

vb_rows_from_report() {
  awk '/^  ERROR  / { p = substr($0, 10); m = ""
    if ((getline m) > 0) sub(/^ +/, "", m)
    gsub(/\t/, " ", m); print p "\t" m }'
}

vb_section() { # <file> <section>
  awk -F'\t' -v s="$2" '$1 == s && NF >= 3 { m = $3; for (i = 4; i <= NF; i++) m = m " " $i; print $2 "\t" m }' "$1"
}

vb_compare() { # <current rows> <baseline rows> [<checked paths>] -> NEW\t<path>\t<msg>..., COUNT\t<b>\t<n>\t<f>
  awk -F'\t' -v scoped="${3:+1}" "$VB_KEY"'
    FILENAME == ARGV[1] && scoped { checked[$0] = 1; next }
    FILENAME == ARGV[2] { if (!scoped || ($1 in checked)) b[vbkey($1, $2)]++; next }
    { k = vbkey($1, $2); if (b[k] > 0) { b[k]--; base++ } else { new++; print "NEW\t" $1 "\t" $2 } }
    END { for (k in b) fixed += b[k]; printf "COUNT\t%d\t%d\t%d\n", base, new, fixed }
  ' "${3:-/dev/null}" "$2" "$1"
}

vb_trusted() { # <bundle root> <file relative to it> -> 0, or 1 with the reason on stdout
  local roles who d t f flag blob
  [ -f "$1/$2" ] || { echo "there is no $2"; return 1; }
  git -C "$1" rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "$2 is not in a git work tree"; return 1; }
  [ -z "$(git -C "$1" status --porcelain -- "$2" 2>/dev/null)" ] || { echo "$2 has uncommitted changes"; return 1; }
  flag="$(git -C "$1" ls-files -v -- "$2" 2>/dev/null)"
  [ "${flag%% *}" = H ] || { echo "$2 carries an index flag (skip-worktree or assume-unchanged) or is untracked"; return 1; }
  blob="$(git -C "$1" rev-parse -q --verify "HEAD:$2" 2>/dev/null)" || blob=""
  [ -n "$blob" ] && [ "$(git -C "$1" hash-object -- "$2" 2>/dev/null)" = "$blob" ] \
    || { echo "$2 differs from its committed content"; return 1; }
  who="$(git --no-replace-objects -C "$1" log -1 --format=%an -- "$2" 2>/dev/null)"
  [ -n "$who" ] || { echo "$2 was never committed"; return 1; }
  f="${BASH_SOURCE[0]:-$0}"
  if [ -L "$f" ]; then t="$(readlink "$f")"; case "$t" in /*) f="$t" ;; *) f="$(dirname "$f")/$t" ;; esac; fi
  d="$(dirname "$f")"
  if [ -L "$d" ]; then t="$(readlink "$d")"; case "$t" in /*) d="$t" ;; *) d="$(dirname "$d")/$t" ;; esac; fi
  [ -f "$d/../.claude-plugin/plugin.json" ] || { echo "the plugin's agent list is unreadable"; return 1; }
  roles="$(for f in "$d"/../agents/*.md; do if [ -f "$f" ]; then basename "$f" .md; fi; done)"
  [ -n "$roles" ] || { echo "the plugin's agent list is unreadable"; return 1; }
  if grep -qxF -- "$who" <<<"$roles"; then echo "$2 was last committed by $who, not a human"; return 1; fi
  return 0
}
