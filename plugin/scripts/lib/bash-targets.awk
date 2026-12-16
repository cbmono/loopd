# bash-targets.awk — the paths a Bash command writes, read by deny-destructive.sh's
# credential_write rule and by session-store-write.sh. stdin: the command. ENVIRON: D the cwd,
# H the home, C the Claude config directory, NAMES=1 also prints every word as a path, NEST=1
# also reads quoted text holding a separator as a command. One line per path,
# `<kind> TAB <verb> TAB <absolute path>`: `w` a target (`>` is a redirect), `f` an mv source,
# `i` the name a cp or mv source takes if its destination is a directory, `n` a named word.
# An unresolved expansion stays in the path as `$_`. Read twice, the second time with every `cd`
# and every change to HOME, PWD or CLAUDE_CONFIG_DIR ignored, since either may not run: a caller
# refuses on both readings. Run under LC_ALL=C.
# Tests: tests/deny-baseline.test.sh (rule 7b), tests/session-store-write.test.sh.
function path(p) { if (p ~ /^~\//) p = ENVIRON["H"] substr(p, 2); return p ~ /^\// ? p : D "/" p }
function put(kind, verb, p) { if (p != "" && p !~ /\n/) print kind "\t" verb "\t" path(p) }
function name(w) {
  if (!ENVIRON["NAMES"] || length(w) > 4096) return
  put("n", "-", w)
  if (w ~ /^[^\/ ]*[=@][~\/]/) { sub(/^[^\/~]*[=@]/, "", w); put("n", "-", w) }
}
function abbr(w, long, least) { sub(/=.*/, "", w); return length(w) >= least && index(long, w) == 1 }
function arithmetic(   at, d, c) {
  at = I; d = 2; I += 2
  while (I <= N) {
    c = substr(S, I, 1)
    if (c == "$") { dollar(); continue }
    if (c == "`") { I++; run("`"); continue }
    I++
    if (c == "(") d++
    else if (c == ")" && --d == 1) {
      if (substr(S, I, 1) == ")") { I++; return 1 }
      break
    }
  }
  I = at; return 0
}
# `${` nests, `{` does not; quotes, escapes and substitutions hide a `}`. With no closing brace
# the rest is read as code.
function brace(inq,   at, c, t, v, quoting, j) {
  at = I; t = substr(S, I + 2)
  match(t, /^[#!]?[A-Za-z0-9_@*?-]*(\[[^]]*\])?/)
  quoting = !inq || substr(t, RLENGTH + 1, 1) ~ /[#%\/^,]/
  I += 2
  while (I <= N) {
    c = substr(S, I, 1)
    if (c == "}") {
      t = substr(S, at + 2, I - at - 2); I++
      if (!match(t, /^[A-Za-z_][A-Za-z0-9_]*/)) return "$_"
      v = substr(t, 1, RLENGTH); t = substr(t, RLENGTH + 1)
      if (t != "" && t !~ /^:?-/) return "$_"
      if (V[v] != "") return V[v]
      if (t == "") return "$_"
      sub(/^:?-/, "", t)
      return sub(/^(~|\$HOME|\$\{HOME\})/, "", t) ? ENVIRON["H"] t : t
    }
    if (c == "\\") I += 2
    else if (c == "\047" && quoting) {
      j = index(substr(S, I + 1), "\047"); if (!j) break
      I += j + 1
    }
    else if (c == "\"") dquoted()
    else if (c == "$") dollar(inq)
    else if (c == "`") { I++; run("`") }
    else I++
  }
  I = at + 2; return "$_"
}
function dollar(inq,   v) {
  if (substr(S, I + 1, 2) == "((") { I++; if (arithmetic()) return "$_"; I-- }
  if (substr(S, I + 1, 1) == "(") { I += 2; run(")"); return "$_" }
  if (substr(S, I + 1, 1) == "{") return brace(inq)
  if (!match(substr(S, I + 1, 80), /^[A-Za-z_][A-Za-z0-9_]*/)) {
    I++; if (index("@*#?!$-0123456789", substr(S, I, 1)) && I <= N) { I++; return "$_" }
    return "$"
  }
  v = substr(S, I + 1, RLENGTH); I += RLENGTH + 1
  return V[v] != "" ? V[v] : "$_"
}
function dquoted(   c, o) {
  for (I++; I <= N;) {
    c = substr(S, I, 1)
    if (c == "\"") { I++; break }
    if (c == "$") { o = o dollar(1); continue }
    if (c == "`") { I++; run("`"); o = o "$_"; continue }
    if (c == "\\" && index("\"\\$`\n", substr(S, I + 1, 1))) { I++; c = substr(S, I, 1); if (c == "\n") c = "" }
    o = o c; I++
  }
  return o
}
# A body is data, but an unquoted delimiter runs its substitutions and joins `\`-newline
# first. A body with no terminator is read as code.
function bodies(   k, t, e, line, c) {
  for (k = HB + 1; k <= HN; k++) {
    t = substr(S, I)
    if (!HQ[k]) {
      gsub(/\\\\/, "\002", t); gsub(/\\\n/, "", t); gsub(/\002/, "\\\\", t)
      S = substr(S, 1, I - 1) t; N = length(S)
    }
    if (!ends(t, HD[k], HT[k])) break
    while (I <= N) {
      e = index(substr(S, I), "\n"); if (!e) e = N - I + 2
      line = substr(S, I, e - 1); if (HT[k]) sub(/^\t+/, "", line)
      if (line == HD[k]) { I += e; break }
      if (HQ[k] || line !~ /[$`]/) { I += e; continue }
      while (I <= N && (c = substr(S, I, 1)) != "\n")
        if (c == "\\") I += 2
        else if (c == "$") dollar(1)
        else if (c == "`") { I++; run("`") }
        else I++
      I++
    }
  }
  HN = HB
}
function ends(t, word, tabs,   n, L, j) {
  n = split(t, L, "\n")
  for (j = 1; j <= n; j++) { if (tabs) sub(/^\t+/, "", L[j]); if (L[j] == word) return 1 }
  return 0
}
function nested(t,   s, n, i, d, b) {
  if (DEPTH > 4) return
  s = S; n = N; i = I; d = D; b = HB
  DEPTH++; HB = HN; S = t; N = length(t); I = 1
  while (I <= N) run("")
  DEPTH--; HN = HB; HB = b; S = s; N = n; I = i; D = d
}
function assign(w,   v, add) {
  if (!match(w, /^[A-Za-z_][A-Za-z0-9_]*\+?=/)) return
  v = substr(w, 1, RLENGTH - 1); w = substr(w, RLENGTH + 1); add = sub(/\+$/, "", v)
  if (!(FIXED && v in GIVEN)) V[v] = (add ? V[v] : "") w
}
function cmd(W, n,   i, c, w, j, m, O, dest, inplace, script, only, base, runner) {
  for (j = 1; j <= n; j++) name(W[j])
  for (i = 1; i <= n; i++) {
    if (W[i] == "timeout") i++
    else if (W[i] ~ /^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=/) continue
    else if (W[i] ~ /^(time|command|builtin|exec|env|sudo|nohup|nice|ionice|stdbuf|xargs)$/) runner = 1
    else if (W[i] !~ /^(-.*|if|then|elif|else|while|until|do|!|\{|export|local|declare|readonly)$/) break
  }
  if (i > n) { if (!runner) for (j = 1; j <= n; j++) assign(W[j]); return }
  c = W[i]; sub(/.*\//, "", c)
  if (c == "for") { if (n >= i + 3) V[W[i + 1]] = W[i + 3]; return }
  if (c == "eval") { for (j = i + 1; j <= n; j++) w = w " " W[j]; nested(w); return }
  if (c ~ /^(ba|z|da|k)?sh$/) { for (j = i + 1; j < n; j++) if (W[j] ~ /^-[a-z]*c$/) { nested(W[j + 1]); return }; return }
  if (c !~ /^(cd|rm|rmdir|unlink|mv|cp|ln|install|rsync|tee|truncate|touch|mkdir|chmod|chown|dd|sed|perl)$/) return
  for (j = i + 1; j <= n; j++) {
    w = W[j]
    if (w == "--" && !only) { only = 1; continue }
    if (w ~ /^-./ && !only) {
      if (c ~ /^(sed|perl)$/) {
        if (w ~ /^-[^efliMI-]*i/ || abbr(w, "--in-place", 3)) inplace = 1
        else if (w ~ /^-[^efliMI-]*[ef]/) { script = 1; if (w ~ /^-[^efliMI-]*[ef]$/) j++ }
        else if (abbr(w, "--expression", 3) || abbr(w, "--file", 3)) { script = 1; if (w !~ /=/) j++ }
        else if (w ~ /^-[^efliMI-]*l$/ || (w !~ /=/ && abbr(w, "--line-length", 3))) { if (c == "sed") j++ }
      } else if (c ~ /^(mv|cp|ln|install)$/) {
        if (abbr(w, "--target-directory", 3)) dest = sub(/^[^=]*=/, "", w) ? w : W[++j]
        else if (sub(/^-[A-RT-Za-su-z]*t/, "", w)) dest = w != "" ? w : W[++j]
        else if (w ~ /^-[A-RT-Za-su-z]*S$/ || (w !~ /=/ && abbr(w, "--suffix", 4))) j++
      } else if (c == "truncate" && (w ~ /^-[co]*[sr]$/ || w == "--size" || w == "--reference")) j++
      continue
    }
    if (w == "") continue
    if (c == "dd") { if (sub(/^of=/, "", w)) put("w", c, w); continue }
    if (c ~ /^(sed|perl)$/ && !script) { script = 1; continue }
    O[++m] = w
  }
  if (c == "cd") { if (!FIXED) D = m ? path(O[1]) : ENVIRON["H"]; return }
  if (c ~ /^(sed|perl)$/ && !inplace) return
  if (c ~ /^(mv|cp|ln|install|rsync)$/) {
    if (dest == "" && (m > 1 || c ~ /^(mv|cp)$/)) dest = O[m--]
    put("w", c, dest)
    for (j = 1; j <= m && dest != ""; j++) {
      base = O[j]; sub(/\/+$/, "", base); sub(/.*\//, "", base)
      if (dest ~ /\/$/) put("w", c, dest base)
      else put("i", c, dest "/" base)
      if (c == "mv") put("f", c, O[j])
    }
    return
  }
  for (j = 1; j <= m; j++) put("w", c, O[j])
}
function run(end,   c, W, n, w, has, red, was, j, quoted) {
  was = D; n = 0
  while (I <= N + 1) {
    c = I > N ? "\n" : substr(S, I, 1)
    if (c == end || index(" \t\n;&|<>()", c)) {
      if (has) {
        if (red == "<<") { HD[++HN] = w; HT[HN] = HDASH; HQ[HN] = quoted }
        else {
          if (quoted && ENVIRON["NEST"] && w ~ /[;|&<>\n]/) nested(w)
          if (red == ">") { put("w", ">", w); name(w) }
          else if (red != "") name(w)
          else if (!(c ~ /[<>]/ && w ~ /^[0-9]+$/)) W[++n] = w
        }
        w = ""; has = 0; red = ""; quoted = 0
      }
      I++
      if (c == " " || c == "\t") continue
      if (c == "&" && substr(S, I, 1) == ">") { I++; c = ">" }
      if (c == ">") {
        red = substr(S, I, 2) ~ /^&[0-9-]/ ? "<&" : ">"
        while (I <= N && index(">|&", substr(S, I, 1))) I++
        continue
      }
      if (c == "<") {
        red = "<"
        if (substr(S, I, 2) == "<<") { I += 2; red = "<<<" }
        else if (substr(S, I, 1) == "<") { red = "<<"; I++; HDASH = (substr(S, I, 1) == "-"); I += HDASH }
        else if (substr(S, I, 1) == ">") { red = ">"; I++ }
        else if (substr(S, I, 1) == "&") I++
        continue
      }
      if (c == "(" && red != "") { run(")"); W[++n] = "$_"; red = ""; continue }
      if (c == "(" && substr(S, I, 1) == "(") { I--; if (arithmetic()) continue; I++ }
      cmd(W, n); n = 0; red = ""
      if (c == end) { if (end == ")") D = was; return }
      if (c == "(") run(")")
      else if (c == "\n") bodies()
      continue
    }
    if (c == "#" && !has) { while (I <= N && substr(S, I, 1) != "\n") I++; continue }
    if (c == "\\" && substr(S, I + 1, 1) == "\n") { I += 2; continue }
    has = 1
    if (c == "~" && (w == "" || w ~ /^[A-Za-z_][A-Za-z0-9_]*=$/)) { w = w ENVIRON["H"]; I++ }
    else if (c == "\047") {
      j = index(substr(S, I + 1), "\047"); if (!j) j = N
      w = w substr(S, I + 1, j - 1); I += j + 1; quoted = 1
    }
    else if (c == "\"") { w = w dquoted(); quoted = 1 }
    else if (c == "$" && substr(S, I + 1, 1) == "\047") {
      for (I += 2; I <= N && (c = substr(S, I, 1)) != "\047"; I++) { if (c == "\\") c = substr(S, ++I, 1); w = w c }
      I++; quoted = 1
    }
    else if (c == "$") w = w dollar()
    else if (c == "`") { I++; run("`"); w = w "$_" }
    else if (c == "\\") { w = w substr(S, I + 1, 1); I += 2; quoted = 1 }
    else { w = w c; I++ }
  }
}
function scan() {
  split("", V); V["PWD"] = D = ENVIRON["D"]; V["HOME"] = ENVIRON["H"]; V["CLAUDE_CONFIG_DIR"] = ENVIRON["C"]
  S = TEXT; N = length(S); HN = HB = DEPTH = 0; I = 1
  while (I <= N) run("")
}
BEGIN { RS = "\001"; GIVEN["PWD"]; GIVEN["HOME"]; GIVEN["CLAUDE_CONFIG_DIR"] }
{ TEXT = TEXT (NR > 1 ? "\001" : "") $0 }
END { scan(); FIXED = 1; scan() }
