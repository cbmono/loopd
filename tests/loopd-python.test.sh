#!/usr/bin/env bash
# loopd-python.test.sh — plugin/scripts/loopd-python: one fixture per rung, the invalid
# LOOPD_PYTHON, the cache, exit 3 and 2, the welcome.sh row, the /loopd:init pass, and the
# guard that keeps every per-tool-call hook off the resolver.
# PATH, HOME, XDG_CACHE_HOME and the python, brew and uv stubs all live under the test's temp
# dir, so an installed 3.15 (this machine's, the nightly macOS runner's) cannot decide a case.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
R="$REPO/plugin/scripts/loopd-python"
WELCOME="$REPO/plugin/scripts/welcome.sh"
[ -f "$R" ] || { echo "loopd-python.test: missing $R" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "loopd-python.test: jq is required for the hook walk" >&2; exit 2; }
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$REPO/plugin/scripts/bundle-paths.sh"
# shellcheck source=gate-files-complete.test.sh
. "$HERE/gate-files-complete.test.sh"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/loopd-python.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-66s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
lines() { if [ -z "$1" ]; then echo 0; else printf '%s\n' "$1" | grep -c .; fi; }
saw() { case "$1" in *"$2"*) echo yes ;; *) echo no ;; esac; }

LOG="$TMP/spawn.log"; CALLS="$TMP/calls.log"; : > "$LOG"; : > "$CALLS"
TOOLS="$TMP/tools"; mkdir -p "$TOOLS"
for t in stat mkdir mktemp mv rm sort head; do ln -s "$(command -v "$t")" "$TOOLS/$t"; done

mkpy() { # <path> <True|False> [<version>] — a stub interpreter that logs every spawn
  mkdir -p "${1%/*}"
  printf '#!/bin/sh\necho "$0" >> "%s"\ncase "$3" in *">= (3, 15)"*) echo %s ;; *) echo %s ;; esac\n' \
    "$LOG" "$2" "${3:-3.15.2}" > "$1"
  chmod +x "$1"
}
mkuv() { # <dir> <answer> — `uv python find --system '>=3.15'` prints <answer>
  mkdir -p "$1"
  printf '#!/bin/sh\necho "uv $*" >> "%s"\n[ "$*" = "python find --system >=3.15" ] && echo "%s"\nexit 0\n' "$CALLS" "$2" > "$1/uv"
  chmod +x "$1/uv"
}
mkbrew() { # <dir> <prefix>
  mkdir -p "$1"
  printf '#!/bin/sh\necho "brew $*" >> "%s"\n[ "$1" = --prefix ] && echo "%s"\nexit 0\n' "$CALLS" "$2" > "$1/brew"
  chmod +x "$1/brew"
}

FRESH="$TMP/xc-fresh"; XC="$FRESH"
rr() { # <PATH> [NAME=value …] — runs the resolver with $ARGS; sets out, err, rc. $FRESH starts empty.
  local p="$1"; shift
  [ "$XC" = "$FRESH" ] && rm -rf "$FRESH"
  out="$(env -i HOME="$TMP/home" XDG_CACHE_HOME="$XC" PATH="$p" "$@" "$BASH" "$R" ${ARGS:-} 2>"$TMP/err")"; rc=$?
  err="$(cat "$TMP/err")"
}

echo "== 1. each rung, in order =="
mkpy "$TMP/env/py" True
mkpy "$TMP/a/python3.15" True
rr "$TMP/a:$TOOLS" LOOPD_PYTHON="$TMP/env/py"
ok "LOOPD_PYTHON that qualifies wins over PATH" "$rc $out" "0 $TMP/env/py"
mkpy "$TMP/named/mypy3" True
rr "$TMP/named:$TOOLS" LOOPD_PYTHON=mypy3
ok "…and a bare name is resolved on PATH to an absolute path" "$rc $out" "0 $TMP/named/mypy3"

mkpy "$TMP/decoy/python3.15" False 3.14.4
mkpy "$TMP/decoy/python3.14" False 3.14.4
mkpy "$TMP/hi/python3.16" True 3.16.0
mkpy "$TMP/b/python3.15" True
rr "$TMP/decoy:$TMP/hi:$TMP/b:$TOOLS"
ok "python3.15 on PATH, past a 3.14 decoy earlier on PATH" "$rc $out" "0 $TMP/b/python3.15"
ok "…the lowest qualifying minor, not the first on PATH" "$(saw "$out" python3.16)" no
ok "…and the decoy was asked and skipped" "$(grep -c "^$TMP/decoy/python3.15$" "$LOG")" 1
ok "…and python3.14 was never asked" "$(grep -c 'python3.14' "$LOG")" 0
rr "$TMP/decoy:$TMP/hi:$TOOLS"
ok "python3.16 when no 3.15 qualifies" "$rc $out" "0 $TMP/hi/python3.16"

mkpy "$TMP/c/python3" True
rr "$TMP/decoy:$TMP/c:$TOOLS"
ok "a bare python3 at 3.15 or newer" "$rc $out" "0 $TMP/c/python3"

mkpy "$TMP/old/python3" False 3.9.6
mkpy "$TMP/uvpy/python" True
mkuv "$TMP/uvbin" "$TMP/uvpy/python"
rr "$TMP/old:$TMP/uvbin:$TOOLS"
ok "uv python find --system '>=3.15', past a 3.9 python3" "$rc $out" "0 $TMP/uvpy/python"
ok "…asked with --system and the floor" "$(grep -c '^uv python find --system >=3.15$' "$CALLS")" 1

mkpy "$TMP/brew/bin/python3.16" True 3.16.0
mkbrew "$TMP/brewbin" "$TMP/brew"
mkuv "$TMP/uvnone" ""
rr "$TMP/old:$TMP/uvnone:$TMP/brewbin:$TOOLS"
ok "\$(brew --prefix)/bin/python3.1[5-9] through the brew on PATH" "$rc $out" "0 $TMP/brew/bin/python3.16"

echo "== 2. a set LOOPD_PYTHON that does not qualify never falls through =="
rr "$TMP/b:$TOOLS" LOOPD_PYTHON="$TMP/decoy/python3.15"
ok "exit 3" "$rc" 3
ok "…empty stdout, though python3.15 qualifies on PATH" "$out" ""
ok "…one stderr line naming it" "$(lines "$err") $(saw "$err" "LOOPD_PYTHON=$TMP/decoy/python3.15")" "1 yes"
rr "$TMP/b:$TOOLS" LOOPD_PYTHON=no-such-python
ok "a name that is not on PATH: exit 3, one line" "$rc $(lines "$err") $out" "3 1 "

echo "== 3. the cache =="
XC="$TMP/xc"; CF="$XC/loopd/python"
rr "$TMP/b:$TOOLS"
ok "a miss writes path, version and mtime" "$(sed -n 1,2p "$CF" | tr '\n' ' ')$(sed -n 3p "$CF" | grep -cE '^[0-9]+$')" "$TMP/b/python3.15 3.15.2 1"
ok "…through a temp file that is renamed away" "$(find "$XC/loopd" -type f | grep -c .)" 1
: > "$LOG"; rr "$TMP/b:$TOOLS"
ok "a hit prints the cached path" "$rc $out" "0 $TMP/b/python3.15"
ok "…without spawning an interpreter" "$(grep -c . "$LOG")" 0
touch -t 200001010000 "$TMP/b/python3.15"
: > "$LOG"; rr "$TMP/b:$TOOLS"
ok "a changed mtime re-resolves" "$(grep -c "^$TMP/b/python3.15$" "$LOG") $out" "2 $TMP/b/python3.15"
ok "…and rewrites the cached mtime" "$(sed -n 3p "$CF")" "$(stat -c %Y "$TMP/b/python3.15" 2>/dev/null || stat -f %m "$TMP/b/python3.15")"
before="$(cat "$CF")"; : > "$LOG"
rr "$TMP/b:$TOOLS" LOOPD_PYTHON="$TMP/env/py"
ok "a set LOOPD_PYTHON is used over a cache hit" "$rc $out" "0 $TMP/env/py"
ok "…and leaves the cache as it was" "$(cat "$CF")" "$before"
printf 'a file\n' > "$TMP/notadir"
XC="$TMP/notadir"; rr "$TMP/b:$TOOLS"
ok "an unwritable cache still prints the path and exits 0" "$rc $out" "0 $TMP/b/python3.15"
XC="$TMP/xc-nowrite"; ARGS=--no-write; rr "$TMP/b:$TOOLS"; ARGS=""
ok "--no-write resolves and writes nothing" "$rc $([ -e "$XC" ] && echo wrote || echo none)" "0 none"
XC="$FRESH"

echo "== 4. nothing qualifies: exit 3 with one install line; an internal error exits 2 =="
mkbrew "$TMP/brewempty" "$TMP/no-prefix"
: > "$CALLS"; rr "$TMP/old:$TMP/uvnone:$TMP/brewempty:$TOOLS"
ok "brew on PATH: exit 3, empty stdout" "$rc|$out" "3|"
ok "…exactly one stderr line, brew install python@3.15" "$(lines "$err") $(saw "$err" 'brew install python@3.15')" "1 yes"
rr "$TMP/old:$TMP/uvnone:$TOOLS"
ok "no brew: exit 3, one line, uv python install 3.15" "$rc $(lines "$err") $(saw "$err" 'uv python install 3.15')" "3 1 yes"
ok "…and neither stub was ever asked to install" "$(grep -c install "$CALLS")" 0
ARGS=--bogus; rr "$TMP/b:$TOOLS"; ARGS=""
ok "an unknown argument is an internal error, exit 2" "$rc" 2

echo "== 5. /loopd:welcome check — a note row off the banner, and it never writes the cache =="
SYS="$TMP/sys"; mkdir -p "$SYS"
IFS=: read -r -a _dirs <<<"$PATH"
for d in "${_dirs[@]}"; do [ -d "$d" ] && ln -s "$d"/* "$SYS"/ 2>/dev/null; done
py3=""
if [ -e "$SYS/python3" ] && [ "$("$SYS/python3" -I -c 'import sys; print(sys.version_info >= (3, 15))' 2>/dev/null)" != True ]; then
  py3="$(readlink "$SYS/python3")"
fi
rm -f "$SYS"/python* "$SYS/uv" "$SYS/uvx" "$SYS/brew"
[ -n "$py3" ] && ln -s "$py3" "$SYS/python3"
B="$TMP/bundle"; mkdir -p "$B/$AB_DIR"
printf '{\n  "org": "example-org"\n}\n' > "$B/instance.config.json"
printf 'stub\n' > "$B/$AB_SCHEMA"
wcheck() { # <PATH> [flags…]
  local p="$1"; shift
  env -u LOOPD_PYTHON HOME="$TMP/home" CLAUDE_CONFIG_DIR="$TMP/home/.claude" XDG_CACHE_HOME="$TMP/xc-welcome" PATH="$p" \
    bash "$WELCOME" check --instance "$B" --style plain "$@" 2>/dev/null
}
ok "the row is python-core|note|no" "$(bash "$WELCOME" check --list | grep -c "^python-core	note	no$")" 1
out="$(wcheck "$TMP/b:$SYS")"
ok "resolved: the row prints the path" "$(grep -c "^✓ python 3.15+: $TMP/b/python3.15$" <<<"$out")" 1
out="$(wcheck "$TMP/brewempty:$SYS")"
ok "exit 3: the row prints the install line" "$(grep -A1 '^✓ python 3.15+: none found$' <<<"$out" | grep -c 'brew install python@3.15')" 1
ok "…and check wrote no cache" "$([ -e "$TMP/xc-welcome" ] && echo wrote || echo none)" none
ok "…and the row stays off --only-problems" "$(wcheck "$TMP/brewempty:$SYS" --only-problems | grep -c 'python 3.15+')" 0

echo "== 6. /loopd:init shows the line once, through its welcome.sh fix pass =="
TPL="$TMP/tpl"
( cd "$REPO" && git ls-files . ) | while IFS= read -r f; do
  mkdir -p "$TPL/$(dirname "$f")"; cp "$REPO/$f" "$TPL/$f" 2>/dev/null || true
done
cp "$R" "$TPL/plugin/scripts/loopd-python"
I="$TMP/inst"; mkdir -p "$I" "$TMP/home"
stamp() {
  env -u LOOPD_PYTHON -u CLAUDE_PLUGIN_ROOT -u CLAUDE_PROJECT_DIR PATH="$TMP/uvnone:$TMP/brewempty:$SYS" \
    HOME="$TMP/home" CLAUDE_CONFIG_DIR="$TMP/home/.claude" XDG_CONFIG_HOME="$TMP/home" XDG_CACHE_HOME="$TMP/xc-init" \
    GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$TMP/home/none" \
    bash "$TPL/plugin/scripts/init-bundle.sh" --verbose "$I" </dev/null 2>&1
}
stamp >/dev/null
: > "$CALLS"; out="$(stamp)"
ok "a re-stamp runs the fix pass" "$(grep -c '^── python-core \[note\]$' <<<"$out")" 1
ok "…which shows the install line once" "$(grep -c 'brew install python@3.15' <<<"$out")" 1
ok "…and the stub brew and uv record no install call" "$(grep -c install "$CALLS")" 0
ok "init-bundle.sh prints no second copy" "$(grep -c 'python' "$TPL/plugin/scripts/init-bundle.sh" | tr -d ' ') $(grep -cE '(loopd|PLUGIN_NAME\}?)-python' "$TPL/plugin/scripts/init-bundle.sh")" "$(grep -c 'python' "$REPO/plugin/scripts/init-bundle.sh" | tr -d ' ') 0"

echo "== 7. no per-tool-call hook reaches the resolver =="
PAT='(loopd|PLUGIN_NAME\}?)-python'
hook_roots() { # <tree> — every script a PreToolUse, PostToolUse or PostToolUseFailure hook runs
  jq -r '.hooks | (.PreToolUse, .PostToolUse, .PostToolUseFailure) // [] | .[].hooks[].command' "$1/plugin/hooks/hooks.json" \
    | sed -n 's#.*/hooks/\([A-Za-z0-9_.-]*\)".*#plugin/hooks/\1#p' | LC_ALL=C sort -u
}
hook_reach() { # <tree> — the roots and every file they source, exec or read, walked as gate-files-complete does
  local tree="$1" seen=$'\n' f r i=0
  local -a q
  while IFS= read -r f; do [ -n "$f" ] && q+=("$f"); done <<<"$(hook_roots "$tree")"
  while [ "$i" -lt "${#q[@]}" ]; do
    f="${q[$i]}"; i=$((i+1))
    case "$seen" in *$'\n'"$f"$'\n'*) continue ;; esac
    seen="$seen$f"$'\n'; printf '%s\n' "$f"
    case "$f" in *.sh) ;; */*.*) continue ;; esac
    while IFS= read -r r; do [ -n "$r" ] && q+=("$r"); done <<<"$(refs "$tree" "$f")"
  done
}
hook_hits() { # <tree> — each reached file, or register.ts, that names the resolver; a plugin/data/ file is read, never run
  local f
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in plugin/data/*) continue ;; esac
    [ -n "$(grep -v '^[[:space:]]*#' "$1/$f" | grep -E "$PAT")" ] && printf '%s\n' "$f"
  done <<<"$(hook_reach "$1")"
  grep -qE "$PAT" "$1/plugin/hooks/register.ts" && echo plugin/hooks/register.ts
  return 0
}
ok "the roots are read from hooks.json" "$(hook_roots "$REPO" | grep -c 'plugin/hooks/deny-destructive.sh')" 1
ok "…and the walk goes past them, into what they source" "$(hook_reach "$REPO" | grep -c '^plugin/scripts/merge-permit.sh$')" 1
ok "no hook, nothing it reaches, and not register.ts invokes the resolver" "$(hook_hits "$REPO" | tr '\n' ' ')" ""
G="$TMP/guard"; mkdir -p "$G"; cp -R "$REPO/plugin" "$G/plugin"
printf '%s\n' '"$(dirname "${BASH_SOURCE[0]:-$0}")/loopd-python" >/dev/null' >> "$G/plugin/scripts/merge-permit.sh"
ok "a call planted two hops from a PreToolUse hook fails the guard, and reaches the resolver" "$(hook_hits "$G" | tr '\n' ' ')" "plugin/scripts/merge-permit.sh plugin/scripts/loopd-python "
cp "$REPO/plugin/scripts/merge-permit.sh" "$G/plugin/scripts/merge-permit.sh"
printf '%s\n' 'const py = "loopd-python";' >> "$G/plugin/hooks/register.ts"
ok "…and so does one planted in register.ts" "$(hook_hits "$G" | tr '\n' ' ')" "plugin/hooks/register.ts "

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
