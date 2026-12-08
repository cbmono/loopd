#!/usr/bin/env bash
# core-config.test.sh — core.config in shadow: every call in tests/fixtures/config/ through
# resolve-config.sh and through `plugin/core shadow config`, counted as the shadow counts
# (divergences: N, or UNKNOWN with no Python 3.15); four cfg() wrappers through
# core-shim.sh; and a wrapper's stdout and exit code byte-identical when loopd-python exits 3,
# the core crashes or the core hangs, with the core.config flag read never shadowed.
# No Python 3.15: a SKIP line by name locally, a failure under GITHUB_ACTIONS.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPTS="$REPO/plugin/scripts"
FIX="$REPO/tests/fixtures/config"
command -v jq >/dev/null 2>&1 || { echo "core-config.test: jq is required" >&2; exit 2; }

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s — got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
need() { # <what is missing> — a named skip locally, a failure in CI
  if [ -n "${GITHUB_ACTIONS:-}" ]; then printf '  FAIL  %s — required in CI\n' "$1"; fail=$((fail+1))
  else printf '  SKIP  %s\n' "$1"; fi
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/core-config-test.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export XDG_CACHE_HOME="$TMP/xdg" TMPDIR="$TMP/t"
mkdir -p "$TMPDIR"
DAY="$(date -u +%Y-%m-%d)"
PYC="$XDG_CACHE_HOME/loopd/pycache"
py="$("$SCRIPTS/loopd-python" --no-write 2>/dev/null)" || py=""

echo "== 1. the fixtures cover every mode and case =="
cases="$(cd "$FIX" && ls -d */ | tr -d / | tr '\n' ' ')"
ok "eight fixture cases" "$cases" "dict-merge dump-and-modes local-null-masking malformed-local malformed-tracked tab-folding usage-and-absence wrong-typed-and-unknown "
calls="$(cat "$FIX"/*/calls)"
for m in '^--dump$' '^--json ' '^--source ' '^[a-z][A-Za-z]* [a-z-]+$' '^\(none\)$' '^--help$'; do
  ok "a call matches $m" "$(grep -cE -- "$m" <<<"$calls" | awk '{print ($1 > 0)}')" 1
done
ok "a local null masks a tracked value" "$(jq -c '[.maxAgentsInFlight, .models.deep]' "$FIX/local-null-masking/instance.config.local.json")" "[null,null]"
ok "a malformed layer, and a layer that is not an object" \
  "$(jq . "$FIX/malformed-local/instance.config.local.json" >/dev/null 2>&1 || echo bad)|$(jq -r type "$FIX/malformed-tracked/instance.config.json")" "bad|array"
ok "a value carrying a tab and a newline" "$(jq -r '.codegraphSkip | test("\t") and test("\n")' "$FIX/tab-folding/instance.config.json")" true

echo "== 2. divergences over the fixtures: bash resolve-config.sh against plugin/core shadow config =="
if [ -z "$py" ]; then
  echo "        divergences: UNKNOWN (no Python 3.15 or newer: plugin/scripts/loopd-python exit 3)"
  need "section 2: no Python 3.15 or newer"
else
  LOG="$TMP/log"; mkdir -p "$LOG"; n=0
  for dir in "$FIX"/*/; do
    dir="${dir%/}"
    while IFS= read -r line; do
      [ "$line" = "(none)" ] && line=""
      # shellcheck disable=SC2086
      set -- $line
      bash "$SCRIPTS/resolve-config.sh" --instance "$dir" "$@" > "$TMP/bash.out" 2>/dev/null; rc=$?
      "$py" -I -X "pycache_prefix=$PYC" "$REPO/plugin/core" shadow --instance "$dir" \
        --script "fixtures/${dir##*/}" --log-dir "$LOG" --bash-out "$TMP/bash.out" --bash-rc "$rc" config "$@" </dev/null
      n=$((n+1))
    done < "$dir/calls"
  done
  rec="$(cat "$LOG/$DAY.jsonl")"
  runs="$(jq -s '[.[] | select(.k == "run" and .verb == "config")] | last | .runs' <<<"$rec")"
  div="$(jq -s '[.[] | select(.k == "run" and .verb == "config")] | last | .div' <<<"$rec")"
  echo "        divergences: $div over $runs calls"
  jq -c 'select(.k == "div") | {script, key, bash, core}' <<<"$rec" | sed 's/^/        /'
  ok "every fixture call ran in shadow" "$runs" "$n"
  ok "zero divergences" "$div" 0
  mkdir -p "$TMP/planted" "$TMP/plog"; printf '{"org":"x"}\n' > "$TMP/planted/instance.config.json"
  printf 'y\n' > "$TMP/bash.out"
  "$py" -I -X "pycache_prefix=$PYC" "$REPO/plugin/core" shadow --instance "$TMP/planted" --script planted \
    --log-dir "$TMP/plog" --bash-out "$TMP/bash.out" --bash-rc 0 config org
  ok "a planted difference is counted by the same comparison" "$(jq -s '[.[] | select(.k == "run")] | last | .div' "$TMP/plog/$DAY.jsonl")" 1
fi

echo "== 3. four cfg() wrappers shadow core.config through the shim; a gate-script callee or read-only script stays bash =="
for w in hooks/worktree-create.sh scripts/dispatch-brief.sh scripts/kb-migrate.sh scripts/kb-sync.sh; do
  ok "$w calls the shim as itself, verb config, then resolve-config.sh" \
    "$(awk '/^cfg\(\) *\{/,/^ *\}|; *\}$/' "$REPO/plugin/$w" | tr -d '\\\n' | grep -cE "core-shim\.sh\" --instance \"[^\"]+\" --script $w config [^-]+ +-- bash \"[^\"]+/resolve-config\.sh\"")" 1
done
for w in decision-stamp continue-checkpoint pr-size; do
  ok "$w.sh does not name the shim" "$(grep -c 'core-shim' "$SCRIPTS/$w.sh")" 0
done

echo "== 4. a failing core leaves the wrapper's stdout, stderr and exit code byte-identical =="
P="$TMP/plugin"; mkdir -p "$P"; cp -R "$SCRIPTS" "$REPO/plugin/core" "$REPO/plugin/data" "$P/"
sed -i.bak 's#^set -uo pipefail$#&; echo call >> "$SHIM_CALLS"#' "$P/scripts/core-shim.sh"
export SHIM_CALLS="$TMP/shim.calls"
B="$TMP/b"; mkdir -p "$B/.loopd"; git -C "$B" init -q
wrapper() { # <flag> — kb-migrate.sh from the fixture tree; sets out (stdout, stderr, exit code) and secs
  printf '{"org":"x","knowledge":{"repo":"example.com/o/kb.git","path":"kb"},"core":{"config":"%s"}}\n' "$1" > "$B/instance.config.json"
  rm -rf "$B/.loopd/.core-diff" "$SHIM_CALLS"; SECONDS=0
  out="$(bash "$P/scripts/kb-migrate.sh" --instance "$B" 2>&1; printf 'rc=%s' "$?")"; secs=$SECONDS
}
resolver() { printf '#!/bin/sh\n%s\n' "$1" > "$P/scripts/loopd-python"; chmod +x "$P/scripts/loopd-python"; }
settle() { # <jq filter> — waits up to 6 s for a record line the filter selects
  local i=0
  while [ "$i" -lt 60 ]; do
    cat "$B/.loopd/.core-diff/$DAY.jsonl" 2>/dev/null | jq -e -s "any(.[]; $1)" >/dev/null 2>&1 && { echo yes; return 0; }
    sleep 0.1; i=$((i+1))
  done
  echo no
}
wrapper off; want="$out"
ok "the bash-only answer names the refusal and exits 1" "$(grep -c "cannot be mounted" <<<"$want")|${want##*rc=}" "1|1"
resolver 'echo "install line" >&2; exit 3'; wrapper shadow
ok "loopd-python exit 3: output and exit code identical" "$out" "$want"
sleep 0.5; ok "…and nothing is recorded" "$([ -e "$B/.loopd/.core-diff" ] && echo recorded || echo none)" none
if [ -z "$py" ]; then
  need "section 4, crash and hang: no Python 3.15 or newer"
else
  resolver "echo $py"
  printf 'raise RuntimeError("planted crash")\n' > "$P/core/__main__.py"; wrapper shadow
  ok "a crashing core: output and exit code identical" "$out" "$want"
  ok "…and the crash is recorded as an error" "$(settle '.k == "error" and .verb == "config" and .script == "scripts/kb-migrate.sh"')" yes
  printf 'import time\ntime.sleep(30)\n' > "$P/core/__main__.py"; wrapper shadow
  ok "a core hanging 30 s: output and exit code identical, back within 1 s" "$out|$([ "$secs" -le 1 ] && echo fast)" "$want|fast"
  ok "…and the hang is killed at 2 s and recorded" "$(settle '.k == "error" and .exit == 137')" yes
  cp "$REPO/plugin/core/__main__.py" "$P/core/__main__.py"; wrapper shadow
  ok "a working core: output and exit code identical" "$out" "$want"
  calls="$(grep -c . "$SHIM_CALLS")"
  ok "…one shadow run per cfg() call and no divergence: the flag reads were not shadowed" \
    "$(settle ".k == \"run\" and .runs == $calls and .div == 0")|$(sleep 1; jq -s '[.[] | select(.k == "run")] | length' "$B/.loopd/.core-diff/$DAY.jsonl")|$calls" "yes|3|3"
fi
ok "the shim reads core.config from resolve-config.sh, never through itself" \
  "$(sed -n '/^flag() {/,/^}/p' "$SCRIPTS/core-shim.sh" | grep -c 'resolve-config\.sh')|$(sed -n '/^flag() {/,/^}/p' "$SCRIPTS/core-shim.sh" | grep -cE 'core-(shim|shadow)\.sh|\$CORE')" "2|0"

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
