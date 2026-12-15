#!/usr/bin/env bash
# core.test.sh — plugin/core and its bash seam: the core.<verb> flag and the fallback
# (plugin/scripts/core-shim.sh), the detached shadow run and its day record
# (plugin/scripts/core-shadow.sh), who may call the shim, `--version`, the bytecode prefix, the
# start time, and ruff, mypy and pytest over plugin/core (tests/core/).
# Sections 6 and 7 need a Python 3.15 (plugin/scripts/loopd-python) and the tools pinned in
# tests/core/requirements-dev.txt: without them each prints a SKIP line by name locally and
# fails under GITHUB_ACTIONS.
# Usage: core.test.sh [--need] — --need runs that skip-or-fail rule alone.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=gate-files-complete.test.sh
. "$REPO/tests/gate-files-complete.test.sh"
SCRIPTS="$REPO/plugin/scripts"
SHIM="$SCRIPTS/core-shim.sh"
CFG="$REPO/tests/core/pyproject.toml"
command -v jq >/dev/null 2>&1 || { echo "core.test: jq is required" >&2; exit 2; }

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s — got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
need() { # <what is missing> — a named skip locally, a failure in CI
  if [ -n "${GITHUB_ACTIONS:-}" ]; then printf '  FAIL  %s — required in CI\n' "$1"; fail=$((fail+1))
  else printf '  SKIP  %s\n' "$1"; fi
}
if [ "${1:-}" = --need ]; then need "probe"; [ "$fail" -eq 0 ]; exit; fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/core-test.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export XDG_CACHE_HOME="$TMP/xdg" TMPDIR="$TMP/t"
mkdir -p "$TMPDIR"
DAY="$(date -u +%Y-%m-%d)"

bundle() { # <dir> <tracked config> [<local config>]
  rm -rf "$1"; mkdir -p "$1/.loopd"
  printf '%s\n' "$2" > "$1/instance.config.json"
  [ $# -lt 3 ] || printf '%s\n' "$3" > "$1/instance.config.local.json"
}
record() { cat "$1/.loopd/.core-diff/$DAY.jsonl" 2>/dev/null; }
settle() { # <bundle> <jq filter> — waits up to 6 s for a record line the filter selects
  local i=0
  while [ "$i" -lt 60 ]; do
    record "$1" | jq -e -s "any(.[]; $2)" >/dev/null 2>&1 && { echo yes; return 0; }
    sleep 0.1; i=$((i+1))
  done
  echo no
}

echo "== 1. the flag core.<verb>: off, shadow or on, shadow when absent, off when unparseable =="
B="$TMP/b"
flag() { bundle "$B" "$@"; out="$(bash "$SHIM" --instance "$B" --flag config 2>"$TMP/err")"; rc=$?; err="$(cat "$TMP/err")"; }
flag '{"org":"x"}';                          ok "no core key reads shadow" "$out|$err" "shadow|"
flag '{"core":{}}';                          ok "the seeded empty map reads shadow" "$out|$err" "shadow|"
flag '{"core":{"state":"on"}}';              ok "another verb's entry leaves this one shadow" "$out|$err" "shadow|"
for v in off shadow on; do
  flag "{\"core\":{\"config\":\"$v\"}}";     ok "$v reads $v, silently" "$out|$err|$rc" "$v||0"
done
flag '{"core":{"config":null}}';             ok "a null entry reads shadow" "$out|$err" "shadow|"
for v in '"maybe"' '3' 'true' '["on"]' '"ON"' '""'; do
  flag "{\"core\":{\"config\":$v}}"
  ok "the unparseable value $v reads off" "$out|$rc" "off|0"
  ok "…with one stderr line naming the flag" "$(grep -c 'core\.config' <<<"$err")|$(grep -c . <<<"$err")" "1|1"
done
for c in '"off"' 'false' '["on"]' '"on"' '0'; do
  flag "{\"core\":$c}"
  ok "a core that is not an object ($c) reads off" "$out|$rc" "off|0"
  ok "…with one stderr line naming the flag" "$(grep -c 'core\.config' <<<"$err")|$(grep -c . <<<"$err")" "1|1"
done
flag '{"core":null}';                        ok "a null core reads shadow" "$out|$err" "shadow|"
flag '{"core":{"config":"on"}}' '{"core":{"config":"off"}}'
ok "the per-machine file wins, per verb" "$out" "off"
bash "$SHIM" --instance "$B" --flag >/dev/null 2>&1;  ok "no verb is a usage error" "$?" 2
bash "$SHIM" --instance "$B" config -- true >/dev/null 2>&1; ok "a command with no --script is a usage error" "$?" 2
ok "the seed config carries the key, with core.reviewer off" "$(jq -c .core "$SCRIPTS/../seed/instance.config.json")" '{"reviewer":"off"}'
bundle "$TMP/w" '{"org":"example-org","core":{"config":"off"},"coreProbe":1}'
warn="$(bash "$SCRIPTS/welcome.sh" check --instance "$TMP/w" --template "$REPO" 2>&1 | grep 'nothing reads')"
ok "welcome.sh check knows core and still names an unknown key" \
  "$(grep -c 'instance\.config\.json:core\([^P]\|$\)' <<<"$warn")|$(grep -c 'instance\.config\.json:coreProbe' <<<"$warn")" "0|1"

echo "== 2. the shim owns the fallback: no interpreter, or no core, is the bash alone =="
P="$TMP/plugin"
mkdir -p "$P/scripts" "$P/core"
cp "$SHIM" "$SCRIPTS/core-shadow.sh" "$SCRIPTS/resolve-config.sh" "$SCRIPTS/bundle-paths.sh" \
   "$SCRIPTS/required-checks.sh" "$P/scripts/"
: > "$P/core/__main__.py"
printf '#!/bin/sh\nexit 0\n' > "$TMP/py-ok"
printf '#!/bin/sh\nexit 5\n' > "$TMP/py-five"
printf '#!/bin/sh\necho $$ > "%s"\nexec sleep 30\n' "$TMP/hang.pid" > "$TMP/py-hang"
chmod +x "$TMP/py-ok" "$TMP/py-five" "$TMP/py-hang"
resolver() { # <exit> [<path it prints>]
  printf '#!/bin/sh\n[ %s -eq 3 ] && echo "install line" >&2\n[ -z "%s" ] || echo "%s"\nexit %s\n' "$1" "${2:-}" "${2:-}" "$1" > "$P/scripts/loopd-python"
  chmod +x "$P/scripts/loopd-python"
}
CMD='printf "a\n\nb"; printf "e1\n" >&2; exit 7'
sh -c "$CMD" > "$TMP/want.out" 2> "$TMP/want.err"
shim() { # <caller> — runs CMD through the fixture shim; sets rc, same (stdout and stderr untouched)
  bash "$P/scripts/core-shim.sh" --instance "$B" --script "$1" config maxPrLoc -- sh -c "$CMD" > "$TMP/got.out" 2> "$TMP/got.err"; rc=$?
  same=no; cmp -s "$TMP/want.out" "$TMP/got.out" && cmp -s "$TMP/want.err" "$TMP/got.err" && same=yes
}
started() { [ -e "$B/.loopd/.core-diff" ] && echo yes || echo no; }

for v in shadow on; do
  bundle "$B" "{\"core\":{\"config\":\"$v\"}}"; resolver 3
  shim scripts/kb-sync.sh; sleep 1
  ok "resolver exit 3, flag $v: stdout, stderr and exit code are the bash's, nothing added" "$same|$rc" "yes|7"
  ok "…and no failure is recorded" "$(started)" no
done
bundle "$B" '{"core":{"config":"shadow"}}'; resolver 0 "$TMP/py-ok"
mv "$P/core" "$P/core.gone"; shim scripts/kb-sync.sh; sleep 1; mv "$P/core.gone" "$P/core"
ok "no plugin/core: the bash alone, nothing recorded" "$same|$rc|$(started)" "yes|7|no"
bundle "$B" '{"core":{"config":"off"}}'; shim scripts/kb-sync.sh; sleep 1
ok "flag off: the bash alone, nothing started" "$same|$rc|$(started)" "yes|7|no"
bundle "$B" '{"core":{"config":"shadow"}}'; resolver 2
shim scripts/kb-sync.sh
ok "resolver exit 2: the bash still answers" "$same|$rc" "yes|7"
ok "…and the day's record names it, off a gate path" \
  "$(settle "$B" '.k == "resolver" and .exit == 2 and .gate == false and .script == "scripts/kb-sync.sh"')" yes
shim scripts/resolve-config.sh
ok "…and on a gate path for a GATE_FILES caller" \
  "$(settle "$B" '.k == "resolver" and .exit == 2 and .gate == true and .script == "scripts/resolve-config.sh"')" yes

echo "== 3. shadow: the bash passes through, the core runs detached and is killed after 2 s =="
bundle "$B" '{"org":"x"}'; resolver 0 "$TMP/py-hang"; rm -f "$TMPDIR"/core-shim.*
SECONDS=0
got="$(bash "$P/scripts/core-shim.sh" --instance "$B" --script scripts/kb-sync.sh config maxPrLoc -- echo answer)"
ok "a command substitution gets the bash answer while the core still hangs" "$got|$([ "$SECONDS" -le 1 ] && echo fast)" "answer|fast"
ok "the hung core is killed and named in the record" \
  "$(settle "$B" '.k == "error" and .verb == "config" and .exit == 137 and .script == "scripts/kb-sync.sh"')" yes
sleep 0.3
ok "…its process is gone" "$(kill -0 "$(cat "$TMP/hang.pid")" 2>/dev/null && echo alive || echo gone)" gone
ok "…and the captured bash output is removed" "$(ls "$TMPDIR" | grep -c '^core-shim\.')" 0
ok "the record's directory ignores itself" "$(cat "$B/.loopd/.core-diff/.gitignore")" "*"
bundle "$B" '{"org":"x"}'; resolver 0 "$TMP/py-five"; shim scripts/kb-sync.sh
ok "a core that exits non-zero is named too" "$same|$(settle "$B" '.k == "error" and .exit == 5')" "yes|yes"
bundle "$B" '{"org":"x"}'; resolver 0 "$TMP/py-ok"; shim scripts/kb-sync.sh; sleep 1
ok "a core that exits 0 adds no line of the runner's own" "$(started)|$(record "$B" | grep -c .)" "yes|0"
rm -rf "$B"; mkdir -p "$B/.loopd"; shim scripts/kb-sync.sh; sleep 1
ok "outside a bundle the bash answers and nothing is written" "$same|$(started)" "yes|no"
bundle "$B" '{"org":"x"}'; rmdir "$B/.loopd"; mkdir "$TMP/elsewhere"; ln -s "$TMP/elsewhere" "$B/.loopd"
shim scripts/kb-sync.sh; sleep 1
ok "a symlinked .loopd is never written through" "$same|$(ls -A "$TMP/elsewhere" | grep -c .)" "yes|0"

echo "== 4. who may reach the shim =="
READER="$SCRIPTS/script-classes.sh"
ok "the shim and the runner are classed writing, so no read-only script may reach them" \
  "$("$READER" writing | grep -cxE 'core-(shim|shadow)\.sh')" 2
WRAPPERS=" plugin/hooks/worktree-create.sh plugin/scripts/tick-delta.sh plugin/scripts/dispatch-brief.sh plugin/scripts/kb-migrate.sh
 plugin/scripts/kb-sync.sh plugin/scripts/lib/core-state.sh plugin/scripts/metrics.sh plugin/scripts/awaiting-core.sh plugin/scripts/criteria-close.sh "
WRAPPERS="$(printf '%s' "$WRAPPERS" | tr '\n' ' ')"
strays() { # <tree> — scripts and hooks naming the shim or the runner that are not a cfg() wrapper, the state seam or the render runner
  (cd "$1" && grep -rlE 'core-(shim|shadow)\.sh' plugin/scripts plugin/hooks 2>/dev/null) | LC_ALL=C sort | while IFS= read -r f; do
    case "$f" in plugin/scripts/core-shim.sh|plugin/scripts/core-shadow.sh) continue ;; esac
    case "$f" in plugin/scripts/required-checks.sh|plugin/scripts/critical-class.sh)
      [ -z "$(grep -E 'core-(shim|shadow)\.sh' "$1/$f" | sed "s/^[a-z-]*$(printf '\t')//" | grep -v '^plugin/scripts/')" ] || echo "$f"; continue ;;
    esac
    case "$WRAPPERS" in *" $f "*) ;; *) echo "$f" ;; esac
  done
}
reach() { # <tree> <file> — every script and core file it reaches
  local seen=" $2 " queue="$2" f r
  while [ -n "$queue" ]; do
    f="${queue%% *}"; queue="${queue#"$f"}"; queue="${queue# }"
    for r in $(refs "$1" "$f" | grep -E '\.sh$|^plugin/scripts/[^./]+$|^plugin/core/'); do
      case "$seen" in *" $r "*) continue ;; esac
      seen="$seen$r "; queue="${queue:+$queue }$r"; echo "$r"
    done
  done
}
gated() { # <tree> — what the gate scripts reach of the shim, the resolver or the core
  local s
  for s in promote answer add-task unblock reply; do
    reach "$1" "plugin/scripts/$s.sh" | grep -E 'core-(shim|shadow)\.sh$|/loopd-python$|^plugin/core/' | sed "s#^#$s.sh -> #"
  done
}
ok "nothing but a shadowed cfg() wrapper, tick-delta.sh, metrics.sh, lib/core-state.sh, awaiting-core.sh or criteria-close.sh names the shim" "$(strays "$REPO")" ""
hosts() { # <tree> — the gate scripts that reach the render runner
  local s
  for s in promote answer add-task unblock reply; do
    [ "$(reach "$1" "plugin/scripts/$s.sh" | grep -cx 'plugin/scripts/awaiting-core.sh')" -eq 0 ] || echo "$s.sh"
  done
}
ok "core.render's calls are hosted in awaiting-core.sh, which tick-end.sh reaches" \
  "$(reach "$REPO" plugin/scripts/tick-end.sh | grep -cx 'plugin/scripts/awaiting-core.sh')|$(reach "$REPO" plugin/scripts/awaiting-core.sh | grep -cE 'core-(shim|shadow)\.sh$|/loopd-python$')" "1|3"
ok "…and no gate script reaches it" "$(hosts "$REPO")" ""
ok "…while build-awaiting.sh and needs-you-block.sh, which they do reach, reach no shim, resolver or core file" \
  "$(for s in build-awaiting needs-you-block; do reach "$REPO" "plugin/scripts/$s.sh"; done | grep -cE 'core-(shim|shadow)\.sh$|/loopd-python$|^plugin/core/')|$(reach "$REPO" plugin/scripts/reply.sh | grep -cxE 'plugin/scripts/(build-awaiting|needs-you-block)\.sh')" "0|2"
ok "promote, answer, add-task, unblock and reply reach no shim, resolver or core file" "$(gated "$REPO")" ""
ok "…and the walk from reply.sh reaches the four it drives" \
  "$(reach "$REPO" plugin/scripts/reply.sh | grep -cxE 'plugin/scripts/(promote|answer|unblock|add-task)\.sh')" 3
T="$TMP/tree"; mkdir -p "$T/plugin/scripts" "$T/plugin/hooks" "$T/plugin/core"
: > "$T/plugin/core/__main__.py"
for s in promote answer add-task; do echo '#!/usr/bin/env bash' > "$T/plugin/scripts/$s.sh"; done
printf '%s\n' '#!/usr/bin/env bash' 'HERE="$(cd "$(dirname "$0")" && pwd)"' '"$HERE/kb-sync.sh"' > "$T/plugin/scripts/reply.sh"
printf '%s\n' '#!/usr/bin/env bash' 'HERE="$(cd "$(dirname "$0")" && pwd)"' '"$HERE/decision-stamp.sh"' > "$T/plugin/scripts/unblock.sh"
printf '%s\n' '#!/usr/bin/env bash' 'HERE="$(cd "$(dirname "$0")" && pwd)"' 'cfg() { "$HERE/core-shim.sh" "$@"; }' \
  | tee "$T/plugin/scripts/decision-stamp.sh" "$T/plugin/scripts/kb-sync.sh" > "$T/plugin/scripts/resolve-config.sh"
printf '%s\n' '#!/usr/bin/env bash' 'HERE="$(cd "$(dirname "$0")" && pwd)"' '"$HERE/loopd-python"' > "$T/plugin/scripts/core-shim.sh"
echo '#!/usr/bin/env bash' > "$T/plugin/scripts/loopd-python"
printf '%s\n' '#!/usr/bin/env bash' 'HERE="$(cd "$(dirname "$0")" && pwd)"' '"$HERE/awaiting-core.sh"' > "$T/plugin/scripts/promote.sh"
echo '#!/usr/bin/env bash' > "$T/plugin/scripts/awaiting-core.sh"
ok "a tree where promote.sh calls the runner names it" "$(hosts "$T")" "promote.sh"
echo '#!/usr/bin/env bash' > "$T/plugin/scripts/promote.sh"; rm "$T/plugin/scripts/awaiting-core.sh"
ok "a tree where decision-stamp.sh and resolve-config.sh call the shim names both, not the wrapper" \
  "$(strays "$T" | tr '\n' ' ')" "plugin/scripts/decision-stamp.sh plugin/scripts/resolve-config.sh "
ok "…and unblock.sh and reply.sh are named for reaching the shim and the resolver through it" \
  "$(gated "$T" | tr '\n' ' ')" "unblock.sh -> plugin/scripts/core-shim.sh unblock.sh -> plugin/scripts/loopd-python reply.sh -> plugin/scripts/core-shim.sh reply.sh -> plugin/scripts/loopd-python "
closer() { reach "$1" plugin/scripts/reply.sh | grep -xE 'plugin/scripts/(ledger-close|tick-delta)\.sh' | LC_ALL=C sort | tr '\n' ' '; }
ok "the walk from reply.sh reaches ledger-close.sh and not tick-delta.sh" "$(closer "$REPO")" "plugin/scripts/ledger-close.sh "
T2="$TMP/tree2"; mkdir -p "$T2/plugin/scripts"
for s in reply:tick-reap tick-reap:ledger-close tick-delta:ledger-close; do
  printf '%s\n' '#!/usr/bin/env bash' 'HERE="$(cd "$(dirname "$0")" && pwd)"' "\"\$HERE/${s#*:}.sh\"" > "$T2/plugin/scripts/${s%%:*}.sh"
done
echo '#!/usr/bin/env bash' > "$T2/plugin/scripts/ledger-close.sh"
ok "…a tree where tick-reap.sh names ledger-close.sh passes it" "$(closer "$T2")" "plugin/scripts/ledger-close.sh "
printf '%s\n' '#!/usr/bin/env bash' 'HERE="$(cd "$(dirname "$0")" && pwd)"' '"$HERE/tick-delta.sh"' > "$T2/plugin/scripts/tick-reap.sh"
ok "…and one where it names tick-delta.sh fails it" "$(closer "$T2")" "plugin/scripts/ledger-close.sh plugin/scripts/tick-delta.sh "

echo "== 5. the skip rule: a named SKIP locally, a failure in CI =="
out="$(GITHUB_ACTIONS='' bash "$0" --need)"; ok "locally a missing tool is a SKIP line and exit 0" "$?|$(grep -c '^  SKIP  probe$' <<<"$out")" "0|1"
out="$(GITHUB_ACTIONS=true bash "$0" --need)"; ok "under GITHUB_ACTIONS it fails" "$?|$(grep -c 'FAIL' <<<"$out")" "1|1"

echo "== 6. the real core, through the interpreter loopd-python resolves =="
PYC="$XDG_CACHE_HOME/loopd/pycache"
if ! py="$("$SCRIPTS/loopd-python" --no-write 2>/dev/null)"; then
  need "sections 6 and 7: no Python 3.15 or newer (plugin/scripts/loopd-python exit 3)"
else
  before="$(find "$REPO/plugin/core" "$REPO/tests/core" -name __pycache__ | LC_ALL=C sort)"
  out="$("$py" -I -X "pycache_prefix=$PYC" "$REPO/plugin/core" --version)"; rc=$?
  ok "<interpreter> -I plugin/core --version prints the plugin version and exits 0" "$out|$rc" "$(cat "$REPO/plugin/VERSION")|0"
  "$py" -I -X "pycache_prefix=$PYC" "$REPO/plugin/core" >/dev/null 2>&1;         ok "no verb is a usage error" "$?" 2
  "$py" -I -X "pycache_prefix=$PYC" "$REPO/plugin/core" nope >/dev/null 2>&1;    ok "an unknown verb is a usage error" "$?" 2
  R="$TMP/r"; bundle "$R" '{"core":{}}'; git -C "$R" init -q
  real() { bash "$SHIM" --instance "$R" --script scripts/kb-sync.sh version -- "$@"; }
  ok "shadow: the bash answer is printed" "$(real cat "$REPO/plugin/VERSION")" "$(cat "$REPO/plugin/VERSION")"
  ok "…and an agreeing core counts one run, no divergence" "$(settle "$R" '.k == "run" and .verb == "version" and .runs == 1 and .div == 0')" yes
  ok "a disagreeing bash still wins" "$(real echo 0.0.0)" "0.0.0"
  ok "…and the count moves to two runs, one divergence" "$(settle "$R" '.k == "run" and .runs == 2 and .div == 1')" yes
  ok "…with the verb, time, input hash, script, key and both outputs on the divergence" \
    "$(record "$R" | jq -c --arg v "$(cat "$REPO/plugin/VERSION")" 'select(.k == "div") | [.verb, (.t | test("^20[0-9-]+T[0-9:]+Z$")), (.hash | test("^[0-9a-f]{64}$")), .script, .key, .bash, .core == {rc: 0, out: ($v + "\n")}]')" \
    '["version",true,true,"scripts/kb-sync.sh","",{"rc":0,"out":"0.0.0\n"},true]'
  ok "git ignores the day's record" "$(git -C "$R" check-ignore -q ".loopd/.core-diff/$DAY.jsonl" && echo ignored)" ignored
  bundle "$R" '{"core":{"version":"on"}}'
  ok "on: the core answers and the bash does not run" "$(real echo bash-ran)" "$(cat "$REPO/plugin/VERSION")"
  ok "bytecode goes under the pycache prefix" "$([ -n "$(find "$PYC" -name '*.pyc' -path '*plugin/core*' 2>/dev/null)" ] && echo yes)" yes

  bundle "$R" '{"core":{}}'
  ms="$("$py" -I - "$SCRIPTS" "$R" "$PYC" <<'PY'
import statistics, subprocess, sys, time
scripts, bundle, pyc = sys.argv[1:]
step = (f'py="$("{scripts}/loopd-python")" && bash "{scripts}/core-shim.sh" --instance "{bundle}" --flag version'
        f' && "$py" -I -X "pycache_prefix={pyc}" "{scripts}/../core" --version')
runs = []
for _ in range(10):
    start = time.perf_counter()
    subprocess.run(["bash", "-c", step], check=True, stdout=subprocess.DEVNULL)
    runs.append((time.perf_counter() - start) * 1000)
print(round(statistics.median(runs)))
PY
)"
  ok "the full path (resolver, flag read, --version) ran ten times" "$([[ "$ms" =~ ^[0-9]+$ ]] && echo timed)" timed
  echo "        core start: median ${ms} ms over 10 runs (budget 200 ms)"
  if [[ "$ms" =~ ^[0-9]+$ ]] && [ "$ms" -gt 200 ]; then
    msg="core start took a median of ${ms} ms over 10 runs, over the 200 ms budget (docs/loopd-core-adr.md, 'Start budget'). Nothing fails on this."
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::warning::$msg"; else echo "core.test: warning: $msg"; fi
  fi

  echo "== 7. ruff, mypy strict and pytest over plugin/core =="
  missing=""
  for m in pytest mypy ruff; do "$py" -c "import $m" 2>/dev/null || missing="$missing $m"; done
  if [ -n "$missing" ]; then
    need "section 7: no$missing for $py ($py -m pip install -r tests/core/requirements-dev.txt)"
  else
    tool() { # <name> <expected exit> <command...> — its output is shown when the exit differs
      local name="$1" want="$2" log; shift 2
      log="$("$@" 2>&1)"; rc=$?
      [ "$rc" -eq "$want" ] || printf '%s\n' "$log" | sed 's/^/        /'
      ok "$name" "$rc" "$want"
    }
    tool "pytest passes" 0 env PYTHONPYCACHEPREFIX="$PYC" "$py" -m pytest -c "$CFG"
    tool "mypy --strict passes on plugin/core and tests/core" 0 "$py" -m mypy --config-file "$CFG" --cache-dir "$TMP/mypy" "$REPO/plugin/core" "$REPO/tests/core"
    tool "ruff check passes on both" 0 "$py" -m ruff check --no-cache --config "$CFG" "$REPO/plugin/core" "$REPO/tests/core"
    tool "ruff format finds nothing to change" 0 "$py" -m ruff format --no-cache --check --config "$CFG" "$REPO/plugin/core" "$REPO/tests/core"
    mkdir "$TMP/bad"
    printf 'def untyped(value):\n    return value\n' > "$TMP/bad/untyped.py"
    printf 'import os\n' > "$TMP/bad/unused.py"
    tool "the mypy config refuses an untyped function" 1 "$py" -m mypy --config-file "$CFG" --cache-dir "$TMP/mypy" "$TMP/bad/untyped.py"
    tool "the ruff config refuses an unused import" 1 "$py" -m ruff check --no-cache --config "$CFG" "$TMP/bad/unused.py"
  fi
  ok "none of it wrote bytecode into the checkout" "$(find "$REPO/plugin/core" "$REPO/tests/core" -name __pycache__ | LC_ALL=C sort)" "$before"
fi

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
