#!/usr/bin/env bash
#
# session-store-write.sh — PreToolUse hook (Bash|Write|Edit). Refuses a write whose target,
# symlinks resolved, is under a Claude config directory's projects/ (transcripts and spilled
# tool results), except projects/<slug>/memory/: the permission prompt it raises leaves a
# headless session blocked. Reads pass. Bash targets are redirects, `sed -i`, `perl -i` and the
# verbs in cmd() below; a path built at run time is not seen. Silent, exit 0, outside a bundle
# session or a worktree link-repos.sh marked, and on any plumbing failure.
# Test: tests/session-store-write.test.sh.
set -u
unset CDPATH

root="$(cd "${CLAUDE_PROJECT_DIR:-$PWD}" 2>/dev/null && pwd -P)" || exit 0
if [ ! -f "$root/instance.config.json" ]; then
  [ -f "$root/.git" ] || exit 0
  gd=""; IFS= read -r gd < "$root/.git" 2>/dev/null || exit 0
  gd="${gd#gitdir:}"; gd="${gd# }"
  case "$gd" in "") exit 0 ;; /*) ;; *) gd="$root/$gd" ;; esac
  common="$gd"; c=""
  [ -f "$gd/commondir" ] && IFS= read -r c < "$gd/commondir" 2>/dev/null
  case "$c" in "") ;; /*) common="$c" ;; *) common="$gd/$c" ;; esac
  b=""; IFS= read -r b 2>/dev/null < "$common/loopd-bundle" || exit 0
  [ -n "$b" ] && [ -f "$b/instance.config.json" ] || exit 0
  root="$(cd "$b" 2>/dev/null && pwd -P)" || exit 0
fi

command -v jq >/dev/null 2>&1 || exit 0
fields="$(jq -r '(.tool_name // ""), (.cwd // ""), (.tool_input.file_path // ""), (.tool_input.command // "")' 2>/dev/null)" || exit 0
{ IFS= read -r tool; IFS= read -r cwd; IFS= read -r file; } <<<"$fields"
[ -n "$cwd" ] || cwd="$PWD"
config="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"

# Shell words only, so a quoted path with spaces is one target and a heredoc body is none.
bash_targets() {
  LC_ALL=C H="$HOME" C="$config" D="$cwd" awk '
    function dollar(   j, d, t, name) {
      if (substr(S, I + 1, 1) == "(") { I += 2; run(")"); return "$_" }
      if (substr(S, I + 1, 1) == "{") {
        for (j = I + 2; j <= N; j++) {
          t = substr(S, j, 1)
          if (t == "{") d++
          else if (t == "}" && d-- == 0) break
        }
        t = substr(S, I + 2, j - I - 2); I = j + 1
        if (!match(t, /^[A-Za-z_][A-Za-z0-9_]*/)) return "$_"
        name = substr(t, 1, RLENGTH); t = substr(t, RLENGTH + 1)
        if (t != "" && t !~ /^:?-/) return "$_"
        if (V[name] != "") return V[name]
        if (t == "") return "$_"
        sub(/^:?-/, "", t)
        return sub(/^(~|\$HOME|\$\{HOME\})/, "", t) ? ENVIRON["H"] t : t
      }
      if (!match(substr(S, I + 1, 80), /^[A-Za-z_][A-Za-z0-9_]*/)) { I++; return "$" }
      name = substr(S, I + 1, RLENGTH); I += RLENGTH + 1
      return V[name] != "" ? V[name] : "$_"
    }
    function dquoted(   c, o) {
      for (I++; I <= N;) {
        c = substr(S, I, 1)
        if (c == "\"") { I++; break }
        if (c == "$") { o = o dollar(); continue }
        if (c == "`") { I++; run("`"); o = o "$_"; continue }
        if (c == "\\" && index("\"\\$`\n", substr(S, I + 1, 1))) { I++; c = substr(S, I, 1); if (c == "\n") c = "" }
        o = o c; I++
      }
      return o
    }
    function bodies(   k, e, line) {
      for (k = 1; k <= HN; k++)
        while (I <= N) {
          e = index(substr(S, I), "\n"); if (!e) e = N - I + 2
          line = substr(S, I, e - 1); I += e
          if (HT[k]) sub(/^\t+/, "", line)
          if (line == HD[k]) break
        }
      HN = 0
    }
    function path(p) { return p ~ /^\// ? p : D "/" p }
    function target(p) { if (p != "" && path(p) ~ /^\// && p !~ /\n/) print path(p) }
    function cmd(W, n,   i, c, w, j, inplace, script, dest, O, m) {
      for (i = 1; i <= n; i++) {
        if (W[i] == "timeout") i++
        else if (match(W[i], /^[A-Za-z_][A-Za-z0-9_]*=/)) V[substr(W[i], 1, RLENGTH - 1)] = substr(W[i], RLENGTH + 1)
        else if (W[i] !~ /^(-.*|if|then|elif|else|while|until|do|!|\{|time|command|builtin|exec|env|sudo|nohup|nice|xargs|export|local|declare|readonly)$/) break
      }
      c = W[i]; sub(/.*\//, "", c)
      if (i > n) return
      if (c == "for") { if (n >= i + 3) V[W[i + 1]] = W[i + 3]; return }
      if (c !~ /^(cd|rm|rmdir|unlink|mv|cp|ln|install|rsync|tee|truncate|touch|mkdir|chmod|chown|dd|sed|perl)$/) return
      for (j = i + 1; j <= n; j++) {
        w = W[j]
        if (c == "sed" || c == "perl") {
          if (w ~ /^(-[nErsuzpla0]*i|--in-place)/) { inplace = 1; continue }
          if (w ~ /^(-[nErsuzpla0]*[ef]|--expression|--file)$/) { script = 1; j++; continue }
          if (w ~ /^(-[nErsuzpla0]*[ef]|--expression=|--file=)/) { script = 1; continue }
        } else if (c ~ /^(mv|cp|ln|install)$/) {
          if (w == "-t" || w == "--target-directory") { dest = W[++j]; continue }
          if (sub(/^--target-directory=/, "", w)) { dest = w; continue }
        } else if (c == "dd") { if (sub(/^of=/, "", w)) target(w); continue }
        if (w ~ /^-/ || w == "") continue
        if ((c == "sed" || c == "perl") && !script) { script = 1; continue }
        O[++m] = w
      }
      if (c == "cd") { D = m ? path(O[1]) : ENVIRON["H"]; return }
      if ((c == "sed" || c == "perl") && !inplace) return
      if (c ~ /^(cp|ln|install|rsync)$/) { if (dest == "" && m > 1) dest = O[m]; m = 0 }
      target(dest)
      for (j = 1; j <= m; j++) target(O[j])
    }
    function run(end,   c, W, n, w, has, red, was, j) {
      was = D; n = 0
      while (I <= N) {
        c = substr(S, I, 1)
        if (c == end || index(" \t\n;&|<>()", c)) {
          if (has) {
            if (red == "<<") { HD[++HN] = w; HT[HN] = HDASH }
            else if (red == ">") target(w)
            else if (red == "" && !(c ~ /[<>]/ && w ~ /^[0-9]+$/)) W[++n] = w
            w = ""; has = 0; red = ""
          }
          I++
          if (c == " " || c == "\t") continue
          if (c == "&" && substr(S, I, 1) == ">") { I++; c = ">" }
          if (c == ">") {
            red = ">"
            if (substr(S, I, 2) ~ /^&[0-9-]/) red = "<"
            while (I <= N && index(">|&", substr(S, I, 1))) I++
            continue
          }
          if (c == "<") {
            red = "<"
            if (substr(S, I, 2) == "<<") I += 2
            else if (substr(S, I, 1) == "<") { red = "<<"; I++; HDASH = (substr(S, I, 1) == "-"); I += HDASH }
            else if (substr(S, I, 1) == ">") { red = ">"; I++ }
            else if (substr(S, I, 1) == "&") I++
            continue
          }
          if (c == "(" && red != "" && c != end) { run(")"); W[++n] = "$_"; red = ""; continue }
          cmd(W, n); n = 0; red = ""
          if (c == end) { if (end == ")") D = was; return }
          if (c == "(") run(")")
          else if (c == "\n") bodies()
          continue
        }
        if (c == "#" && !has) { while (I <= N && substr(S, I, 1) != "\n") I++; continue }
        if (c == "~" && (!has || w ~ /^[A-Za-z_][A-Za-z0-9_]*=$/)) { w = w ENVIRON["H"]; I++ }
        else if (c == "\047") {
          j = index(substr(S, I + 1), "\047"); if (!j) j = N
          w = w substr(S, I + 1, j - 1); I += j + 1
        }
        else if (c == "\"") w = w dquoted()
        else if (c == "$") w = w dollar()
        else if (c == "`") { I++; run("`"); w = w "$_" }
        else if (c == "\\") { c = substr(S, I + 1, 1); I += 2; if (c == "\n") continue; w = w c }
        else { w = w c; I++ }
        has = 1
      }
      if (has && red == ">") target(w)
      else if (has && red == "") W[++n] = w
      cmd(W, n)
    }
    BEGIN { RS = "\001"; D = ENVIRON["D"]; V["PWD"] = D; V["HOME"] = ENVIRON["H"]; V["CLAUDE_CONFIG_DIR"] = ENVIRON["C"] }
    NR == 1 { S = $0; N = length(S); I = 1; while (I <= N) run("") }'
}

# The kernel resolves `..` after a symlink, so each component is resolved in turn.
real() { # <absolute path, existing or not>
  local rest="$1" out="" seg link hops=0
  while [ -n "$rest" ]; do
    seg="${rest%%/*}"
    case "$rest" in */*) rest="${rest#*/}" ;; *) rest="" ;; esac
    case "$seg" in ""|.) continue ;; ..) out="${out%/*}"; continue ;; esac
    if [ -L "$out/$seg" ] && [ "$hops" -lt 40 ] && link="$(readlink "$out/$seg")"; then
      hops=$((hops + 1)); case "$link" in /*) out="" ;; esac
      rest="$link/$rest"
    else out="$out/$seg"; fi
  done
  printf '%s' "${out:-/}"
}

case "$tool" in
  Write|Edit)
    case "$file" in "") exit 0 ;; /*) ;; "~/"*) file="$HOME/${file#\~/}" ;; *) file="$cwd/$file" ;; esac
    targets="$file" ;;
  Bash) targets="$(printf '%s\n' "$fields" | sed 1,3d | bash_targets 2>/dev/null)" ;;
  *) exit 0 ;;
esac
[ -n "$targets" ] || exit 0

own="$(real "$config/projects")"; default="$(real "$HOME/.claude/projects")"
hit=""
while IFS= read -r t; do
  p="$(real "$t")"
  for s in "$own" "$default"; do
    case "$p/" in "$s"/*) ;; *) continue ;; esac
    rel="${p#"$s"}"; rel="${rel#/}"
    case "${rel#*/}/" in memory/*) case "$rel" in */*) continue ;; esac ;; esac
    hit="$p"; break 2
  done
done <<<"$targets"
[ -n "$hit" ] || exit 0

shown="$(printf '%s' "$hit" | tr -d '\000-\037')"
jq -cn --arg r "loopd session-store-write: \`$shown\` is under a Claude config directory's \`projects/\`, which the harness owns (transcripts, spilled tool results). Changing it raises a permission prompt nobody answers in a headless session. Copy what you need to \`$root/tmp/\` and work on that copy. Never run a second command over a spilled tool-result file: narrow the first command, or use the Read tool. \`projects/<slug>/memory/\` stays writable." \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
exit 0
