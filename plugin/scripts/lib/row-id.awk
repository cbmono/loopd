# row-id.awk — THE place of a row's stable id in AWAITING.md: `* <glyph> **<verb>** #<id> — …`,
# written by build-awaiting.sh's row() alone. rowid(s) is the id or ""; unid(s) drops the token.
# Read by counts.sh, whats-up.sh, tick-reap.sh, write-snapshot.sh and row-ids.sh; the one
# Python reader, build-awaiting.sh's --carry regex, spells the same `(?: #\d+)?` after the verb.
function rowid(s) {
  if (!match(s, /\*\*[a-z]+\*\* #[0-9]+ — /)) return ""
  s = substr(s, RSTART, RLENGTH); sub(/^\*\*[a-z]+\*\* #/, "", s); sub(/ — $/, "", s)
  return s
}
function unid(s,   id) {
  id = rowid(s); if (id == "") return s
  sub(/\*\* #[0-9]+ — /, "** — ", s)
  return s
}
