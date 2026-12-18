# dep-list.awk — the frontmatter list grammar, loaded by metrics.sh and dispatchable-ready.sh (tests/metrics.test.sh).
#   dl_open(v)    after a list key (`depends_on:`, `open_questions:`), v the rest of the line
#   dl_line(s)    each later frontmatter line; 1 when it belonged to the list
# Each entry, trimmed and unquoted, goes to the caller's dl_add(v). Inline `[a, "b, c"]` over one or
# more lines, or a block of `- x` lines; a `,` or `]` inside quotes neither splits nor ends the list.
# One copy: a loader resets dl_state at each file's first line and switches on its key in dl_add.
function dl_open(v) {
  dl_state = 0; dl_buf = ""; dl_qt = ""
  if (substr(v, 1, 1) == "[") { dl_state = 1; dl_scan(substr(v, 2)) }
  else if (v == "" || substr(v, 1, 1) == "#") dl_state = 2
  else dl_put(v)
}
function dl_line(s,   v) {
  if (dl_state == 1) { dl_scan(s); return 1 }
  if (dl_state != 2) return 0
  if (s ~ /^[[:space:]]*-([[:space:]]|$)/) { v = s; sub(/^[[:space:]]*-/, "", v); sub(/[[:space:]]+#.*$/, "", v); dl_put(v); return 1 }
  if (s ~ /^[[:space:]]*(#.*)?$/) return 1
  dl_state = 0; return 0
}
function dl_put(v) {
  sub(/^[[:space:]]+/, "", v); sub(/[[:space:]]+$/, "", v)
  if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v = substr(v, 2, length(v) - 2)
  if (v != "") dl_add(v)
}
function dl_scan(s,   i, c) {
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (dl_qt != "") { if (c == dl_qt) dl_qt = ""; dl_buf = dl_buf c; continue }
    if (c == "\"" || c == "\047") { dl_qt = c; dl_buf = dl_buf c }
    else if (c == "]") { dl_put(dl_buf); dl_buf = ""; dl_state = 0; return }
    else if (c == ",") { dl_put(dl_buf); dl_buf = "" }
    else if (c == "#" && dl_buf ~ /(^|[[:space:]])$/) return
    else dl_buf = dl_buf c
  }
}
