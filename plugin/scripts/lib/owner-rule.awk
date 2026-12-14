# owner-rule.awk — the owner rule's reads, loaded by task-owner.sh and counts.sh so the two
# cannot drift (task-owner.sh's header states the four steps; tests/status-line.test.sh §15).
#   owner_valid(u)  u is a GitHub login: 1-39 alphanumerics, single hyphens between them
#   owner_fm(file)  the FIRST `owner:` of the file's frontmatter, empty or not, unquoted, with
#                   no trailing comment; "" when absent. Sets owner_bad when the file cannot be
#                   read, does not open with `---` or never closes it: an `owner:` in the body
#                   is never read, and the caller refuses rather than calls it unowned.
function owner_valid(u) { return length(u) >= 1 && length(u) <= 39 && u ~ /^[A-Za-z0-9]+(-[A-Za-z0-9]+)*$/ }
function owner_fm(file,   l, n, v, got) {
  owner_bad = 1; v = ""; n = 0; got = 0
  while ((getline l < file) > 0) {
    if (++n == 1) { if (l != "---") break; continue }
    if (l == "---") { owner_bad = 0; break }
    if (!got && l ~ /^owner:[[:space:]]*/) {
      got = 1; v = l
      sub(/^owner:[[:space:]]*/, "", v); sub(/[[:space:]]*#.*$/, "", v)
      sub(/^["\047]/, "", v); sub(/["\047]$/, "", v); sub(/[[:space:]]+$/, "", v)
    }
  }
  close(file)
  return owner_bad ? "" : v
}
