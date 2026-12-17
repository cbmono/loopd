# dep-resolve.awk — the ONE rule for a `depends_on` entry, loaded by dep-resolve.sh,
# dispatchable-ready.sh and build-awaiting.sh so they cannot drift (tests/dep-resolve.test.sh).
#   dep_resolve(e, slug, known)  -> `/projects/<slug>/tasks/<file>.md`, or `unresolvable <reason>`
# known[] holds every task file, keyed by its bundle path. A full path, with or without its leading
# slash and `.md`, must be a key. A bare id (`task-060`, `task-060.md`) is `<id>.md` in <slug>'s tasks when
# that is a key, else the one key there starting `<id>-`, compared literally.
# Reasons: `no task` · `ambiguous: <files>` · `not a task path` (`..`, another project's bare id,
# a path outside tasks/).
function dep_resolve(e, slug, known,   dir, k, n, i, j, x, hit, f) {
  sub(/[ \t]+#.*$/, "", e); sub(/^[ \t]+/, "", e); sub(/[ \t]+$/, "", e)
  if (e == "" || index(e, "..")) return "unresolvable not a task path"
  if (index(e, "/")) {
    if (e !~ /^\/?projects\/[^\/]+\/tasks\/[^\/]+$/) return "unresolvable not a task path"
    if (substr(e, 1, 1) != "/") e = "/" e
    if (e !~ /\.md$/) e = e ".md"
    return (e in known) ? e : "unresolvable no task"
  }
  if (e !~ /^[A-Za-z0-9._-]+$/ || slug == "") return "unresolvable not a task path"
  sub(/\.md$/, "", e)
  if (e == "") return "unresolvable not a task path"
  dir = "/projects/" slug "/tasks/"
  if ((dir e ".md") in known) return dir e ".md"
  n = 0
  for (k in known) {
    if (index(k, dir e "-") != 1 || substr(k, length(k) - 2) != ".md") continue
    x = substr(k, length(dir) + 1)
    if (index(x, "/")) continue
    for (i = ++n; i > 1 && f[i - 1] > x; i--) f[i] = f[i - 1]
    f[i] = x; hit = k
  }
  if (n == 0) return "unresolvable no task"
  if (n == 1) return hit
  x = f[1]; for (j = 2; j <= n; j++) x = x " " f[j]
  return "unresolvable ambiguous: " x
}
