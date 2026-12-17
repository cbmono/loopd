# yaml-uncomment.awk — a frontmatter line without its trailing YAML comment, loaded by
# validate-bundle.sh and migrate-bundle.sh so a `depends_on` reason is never read as a reference.
#   uncomment(s)  -> s up to the first `#` outside quotes that opens s or follows whitespace;
#                    the comment's text after the `#` lands in REASON, empty when there is none.
function uncomment(s,   i, n, ch, q) {
  n = length(s); q = ""
  for (i = 1; i <= n; i++) {
    ch = substr(s, i, 1)
    if (q != "") { if (ch == q) q = ""; continue }
    if (ch == "\"" || ch == "\047") q = ch
    else if (ch == "#" && (i == 1 || substr(s, i - 1, 1) ~ /[[:space:]]/)) { REASON = substr(s, i + 1); return substr(s, 1, i - 1) }
  }
  REASON = ""; return s
}
