# merge-row.awk — which 🔀 merge row gets a merge command, and from what. mergemark(row, notes) is
# the `\037merge\037<pr url>\037<head>` mark merge-line.sh --filter expands, or "" for any other
# verb and wherever build-awaiting.sh's all_tok() withholds the row's token (a warning note, a wait,
# a grant deferral); unhead(s) drops the stored ` · head <sha>` from a printed row. Read by
# whats-up.sh and tick-reap.sh.
function mergemark(row, notes,   t, u, h, rest) {
  if (row !~ /^\* [^ ]+ \*\*merge\*\*( #[0-9]+)? — /) return ""
  t = row
  if (match(t, / — \[[^]]*\]\([^)]*\) · /)) t = substr(t, RSTART + RLENGTH)
  t = tolower(t "\n" notes)
  if (index(t, " · deferred by grant")) return ""
  if (t ~ /(^|\n)  > warning: |recommended: (wait|don.?t|do not)|(^|\n)(unverified|stale|no design yet) /) return ""
  if (t ~ /(^|[^a-z])wait([^a-z]|$)/) return ""
  u = ""; h = ""
  if (match(row, /\]\(https:\/\/github\.com\/[^)]*\)/)) {
    u = substr(row, RSTART + 2, RLENGTH - 3); rest = substr(row, RSTART + RLENGTH)
    if (match(rest, /^ · head [^ ]+/)) { h = substr(rest, RSTART, RLENGTH); sub(/^ · head /, "", h) }
  }
  return "\037merge\037" u "\037" h
}
function unhead(s) { sub(/\) · head [0-9a-f]+/, ")", s); return s }
