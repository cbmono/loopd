# bash-targets.awk — the paths a Bash command writes, read by deny-destructive.sh's
# credential_write rule and by session-store-write.sh. stdin: the command. ENVIRON: D the cwd,
# H the home, C the Claude config directory, NAMES=1 also prints every word as a path, NEST=1
# also reads quoted text holding a separator as a command and a path up to its first
# substitution, RAW=1 reads only text (see raw). One line per path,
# `<kind> TAB <verb> TAB <absolute path>`: `w` a target (`>` is a redirect), `f` an mv source,
# `i` the name a cp or mv source takes if its destination is a directory, `n` a named word.
# An unresolved expansion stays in the path as `$_`, a substitution as `$(_`. Read twice, the second time with every `cd`
# and every change to HOME, PWD or CLAUDE_CONFIG_DIR ignored, since either may not run: a caller
# refuses on both readings. Run under LC_ALL=C.
# Tests: tests/deny-baseline.test.sh (rule 7b), tests/session-store-write.test.sh.
function path(p) { if (p ~ /^~\//) p = ENVIRON["H"] substr(p, 2); return p ~ /^\// ? p : D "/" p }
function put(kind, verb, p,   j) {
  if (p == "" || p ~ /\n/) return
  if (ENVIRON["NEST"] && (j = index(p, "$(")) > 1) print kind "\t" verb "\t" path(substr(p, 1, j - 1))
  print kind "\t" verb "\t" path(p)
}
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
    if (c == "`") { ticks(); continue }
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
    else if (c == "`") ticks(inq)
    else I++
  }
  I = at + 2; return "$_"
}
function dollar(inq,   v) {
  if (substr(S, I + 1, 2) == "((") { I++; if (arithmetic()) return "$(_"; I-- }
  if (substr(S, I + 1, 1) == "(") { I += 2; inner(); return "$(_" }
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
    if (c == "`") { ticks(1); o = o "$(_"; continue }
    if (c == "\\" && index("\"\\$`\n", substr(S, I + 1, 1))) { I++; c = substr(S, I, 1); if (c == "\n") c = "" }
    o = o c; I++
  }
  return o
}
# Its newlines do not start the body of a heredoc opened outside it.
function inner(   b) { b = HB; HB = HN; run(")"); HN = HB; HB = b }
# The first unescaped backtick ends it, inside quotes and comments too.
function ticks(inq,   c, t) {
  for (I++; I <= N && (c = substr(S, I, 1)) != "`"; I++) {
    if (c == "\\" && index(inq ? "\"\\$`" : "\\$`", substr(S, I + 1, 1))) c = substr(S, ++I, 1)
    t = t c
  }
  I++; apart(t, 1)
}
# A body is data, but an unquoted delimiter joins `\`-newline and runs its substitutions, which
# end with it. A body a shell reads is code, and so is one with no terminator.
function bodies(   k, b, last, p, e, line, t, found) {
  b = HB; last = HN; HB = HN
  for (k = b + 1; k <= last; k++) {
    t = ""; found = 0
    for (p = I; p <= N && !found;) {
      line = ""
      do {
        e = index(substr(S, p), "\n"); if (!e) e = N - p + 2
        line = line substr(S, p, e - 1); p += e
      } while (!HQ[k] && p <= N && match(line, /\\+$/) && RLENGTH % 2 && sub(/\\$/, "", line))
      if (HT[k]) sub(/^\t+/, "", line)
      if (line == HD[k]) found = 1
      else t = t line "\n"
    }
    if (!found) break
    I = p
    if (HS[k]) apart(t, 1)
    else if (!HQ[k] && t ~ /[$`]/) apart(t, 0)
  }
  HN = HB = b
}
function apart(t, code,   s, n, i, d, o, b, c) {
  s = S; n = N; i = I; d = D; o = OLD; b = HB
  HB = HN; S = t; N = length(t); I = 1
  while (I <= N)
    if (code) run("")
    else if ((c = substr(S, I, 1)) == "\\") I += 2
    else if (c == "$") dollar(1)
    else if (c == "`") ticks()
    else I++
  HN = HB; HB = b; S = s; N = n; I = i; D = d; OLD = o
}
function nested(t) { if (DEPTH > 4) return; DEPTH++; apart(t, 1); DEPTH-- }
function assign(w,   v, add) {
  if (!match(w, /^[A-Za-z_][A-Za-z0-9_]*\+?=/)) return
  v = substr(w, 1, RLENGTH - 1); w = substr(w, RLENGTH + 1); add = sub(/\+$/, "", v)
  if (!(FIXED && v in GIVEN)) V[v] = (add ? V[v] : "") w
}
# 1 when it is a shell that reads its commands from stdin.
function cmd(W, n,   i, c, w, j, m, O, dest, inplace, script, only, base, runner, env) {
  for (j = 1; j <= n; j++) name(W[j])
  for (i = 1; i <= n; i++) {
    if (W[i] == "timeout") i++
    else if (W[i] ~ /^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=/ || (env && W[i] ~ /=/)) continue
    else if (W[i] ~ /^(time|command|builtin|exec|env|sudo|nohup|nice|ionice|stdbuf|xargs)$/) { runner = 1; if (W[i] ~ /^(env|sudo)$/) env = 1 }
    else if (W[i] !~ /^(-.*|if|then|elif|else|while|until|do|!|\{|export|local|declare|readonly)$/) break
  }
  if (i > n) { if (!runner) for (j = 1; j <= n; j++) assign(W[j]); return }
  c = W[i]; sub(/.*\//, "", c)
  if (c == "for") { if (n >= i + 3) V[W[i + 1]] = W[i + 3]; return }
  if (c == "eval") { for (j = i + 1; j <= n; j++) w = w " " W[j]; nested(w); return }
  if (c ~ /^(ba|z|da|k)?sh$/) {
    for (j = i + 1; j <= n; j++) {
      if (W[j] ~ /^-[a-z]*c$/) { nested(W[j + 1]); return }
      if (W[j] ~ /^-[a-z]*s$/) return 1
      if (W[j] !~ /^[-+]/) return W[j] ~ /^\/dev\/(stdin|fd\/0)$/
      if (W[j] ~ /^([-+][a-z]*[oO]|--(rcfile|init-file))$/) j++
    }
    return 1
  }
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
  if (c == "cd") {
    if (FIXED) return
    w = D; D = !m ? ENVIRON["H"] : O[1] == "-" ? OLD : path(O[1]); OLD = w; return
  }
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
function run(end,   c, W, n, w, has, red, was, old, list, j, quoted, glued, first) {
  was = list = D; old = OLD; n = 0; first = HN
  while (I <= N + 1) {
    c = I > N ? "\n" : substr(S, I, 1)
    if (c == end || index(" \t\n;&|<>()", c)) {
      glued = has && c == "(" && substr(S, I + 1, 1) != ")"
      if (has) {
        if (red == "<<") { HD[++HN] = w; HT[HN] = HDASH; HQ[HN] = quoted; HS[HN] = 0 }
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
      if (c == "(" && red != "") { inner(); w = "$(_"; has = 1; red = ""; continue }
      if (c == "(" && substr(S, I, 1) == "(") { I--; if (arithmetic()) continue; I++ }
      if (cmd(W, n)) for (j = first + 1; j <= HN; j++) HS[j] = 1
      n = 0; red = ""
      if (c == end) { D = was; OLD = old; return }
      if (c == "&" && substr(S, I, 1) == "&") { I++; continue }
      if (c == "&") D = list
      if (index(";&\n", c)) list = D
      if (c == "|" && substr(S, I, 1) == "&") I++
      else if (c != "|" || substr(S, I, 1) == "|") first = HN
      if (c == "(") { run(")"); if (glued && substr(S, I, 1) == "#") has = 1 }
      else if (c == "\n") { bodies(); first = HN }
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
    else if (c == "`") { ticks(); w = w "$(_" }
    else if (c == "\\") { w = w substr(S, I + 1, 1); I += 2; quoted = 1 }
    else { w = w c; I++ }
  }
}
function scan() {
  split("", V); V["PWD"] = OLD = D = ENVIRON["D"]; V["HOME"] = ENVIRON["H"]; V["CLAUDE_CONFIG_DIR"] = ENVIRON["C"]
  S = TEXT; N = length(S); HN = HB = DEPTH = 0; I = 1
  while (I <= N) run("")
}
# Text: every separator, parenthesis and substitution starts a command, first with quotes ignored,
# then with the separators inside them blanked. It finds one inside another language's string.
function blanked(t,   i, n, c, q, o) {
  n = length(t)
  for (i = 1; i <= n; i++) {
    c = substr(t, i, 1)
    if (q != "") { if (c == q) q = ""; else if (index(";|& \t\n()<>`", c)) c = "_" }
    else if (c == "\047" || c == "\"") q = c
    o = o c
  }
  return o
}
function raw(t,   n, L, j, w) {
  gsub(/>\|/, ">", t); w = t; gsub(/\$\([^)]*\)|`[^`]*`/, "$_", w)
  t = w "\n" t; gsub(/&&|\$\(|[;|()`]/, "\n", t)
  n = split(t, L, "\n")
  for (j = 1; j <= n; j++) stage(L[j])
}
function stage(s,   rest, pre, op, w, n, i, W, X, c) {
  gsub(/["\047]/, "", s)
  while (match(s, /&?[<>][<>&]*/)) {
    pre = substr(s, 1, RSTART - 1); op = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
    if (pre ~ /(^|[ \t])[0-9]+$/) sub(/[0-9]+$/, "", pre)
    rest = rest pre " "
    sub(/^[ \t]+/, "", s); match(s, /^[^ \t<>&]*/); w = substr(s, 1, RLENGTH); s = substr(s, RLENGTH + 1)
    if (op ~ />/ && !(op ~ /&$/ && w ~ /^(-|[0-9]+)$/)) put("w", ">", home(w))
  }
  n = split(rest s, W, /[ \t]+/)
  for (i = 1; i <= n; i++)
    if (W[i] != "" && W[i] !~ /^([A-Za-z_].*=.*|-.*|env|sudo|nohup|time|command|exec|nice|ionice|stdbuf|xargs)$/) break
  c = W[i]; sub(/.*\//, "", c)
  if (i > n || c !~ /^(rm|truncate|chmod|chown|tee|cp|mv|sed)$/) return
  for (c = 0; i <= n; i++) if (W[i] != "") X[++c] = home(W[i])
  cmd(X, c)
}
function home(w,   o) {
  while (match(w, /\$HOME|\$\{HOME\}/)) { o = o substr(w, 1, RSTART - 1) ENVIRON["H"]; w = substr(w, RSTART + RLENGTH) }
  return o w
}
BEGIN { RS = "\001"; GIVEN["PWD"]; GIVEN["HOME"]; GIVEN["CLAUDE_CONFIG_DIR"] }
{ TEXT = TEXT (NR > 1 ? "\001" : "") $0 }
END {
  if (ENVIRON["RAW"]) { D = ENVIRON["D"]; raw(TEXT); if (TEXT ~ /["\047]/) raw(blanked(TEXT)); exit }
  scan(); FIXED = 1; scan()
}
