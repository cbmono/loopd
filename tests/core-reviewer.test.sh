#!/usr/bin/env bash
# core-reviewer.test.sh — core.reviewer: the flag is seeded off and the verb registered; only
# plugin/scripts/tick-delta.sh and plugin/scripts/metrics.sh shadow it, through core-shim.sh;
# metrics.sh asks once for every due repo; and with loopd-python exit 3, a crashing core or a
# hanging core both callers' answers are the bash's. The config cases are the inline ones of
# tests/resolve-reviewer.test.sh, which compares each with the core. The change that adds this
# file touches no GATE_FILES entry but plugin/core/ and plugin/data/verbs.tsv (task-010 Q17).
# No Python 3.15: a SKIP line by name locally, a failure under GITHUB_ACTIONS.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPTS="$REPO/plugin/scripts"
command -v jq >/dev/null 2>&1 || { echo "core-reviewer.test: jq is required" >&2; exit 2; }

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s — got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
need() { # <what is missing> — a named skip locally, a failure in CI
  if [ -n "${GITHUB_ACTIONS:-}" ]; then printf '  FAIL  %s — required in CI\n' "$1"; fail=$((fail+1))
  else printf '  SKIP  %s\n' "$1"; fi
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/core-reviewer-test.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export XDG_CACHE_HOME="$TMP/xdg" TMPDIR="$TMP/t" CLAUDE_CONFIG_DIR="$TMP/config" METRICS_NOW=2026-11-01T00:00:00Z
mkdir -p "$TMPDIR"
DAY="$(date -u +%Y-%m-%d)"
TAB="$(printf '\t')"
py="$("$SCRIPTS/loopd-python" --no-write 2>/dev/null)" || py=""

echo "== 1. the flag is seeded off and the verb is registered =="
mkdir -p "$TMP/seeded"
jq '{core}' "$REPO/plugin/seed/instance.config.json" > "$TMP/seeded/instance.config.json"
ok "the seed's core map turns core.reviewer off" "$(bash "$SCRIPTS/core-shim.sh" --instance "$TMP/seeded" --flag reviewer 2>&1)" off
ok "…and leaves another verb at shadow" "$(bash "$SCRIPTS/core-shim.sh" --instance "$TMP/seeded" --flag config 2>&1)" shadow
ok "reviewer is an agent verb in the registry" "$(grep -c "^reviewer${TAB}agent${TAB}-\$" "$REPO/plugin/data/verbs.tsv")" 1

echo "== 2. only the two non-gate callers shadow it =="
ok "tick-delta.sh and metrics.sh alone call the shim with the reviewer verb" \
  "$(cd "$REPO" && grep -rlE 'core-shim\.sh|\$SHIM' plugin | xargs grep -lE '(core-shim\.sh"|"\$SHIM") --instance "[^"]+" --script [a-z/.-]+ reviewer ' | LC_ALL=C sort | tr '\n' ' ')" \
  "plugin/scripts/metrics.sh plugin/scripts/tick-delta.sh "
for f in scripts/tick-delta.sh scripts/metrics.sh; do
  ok "$f names itself as the caller" "$(grep -cE -- "--script $f reviewer " "$REPO/plugin/$f")" 1
done
ok "scripts/resolve-reviewer.sh asks the core directly for the CodeRabbit keys, never through the shim" \
  "$(grep -cE 'core-(shim|shadow)\.sh' "$REPO/plugin/scripts/resolve-reviewer.sh")/$(grep -cE '"\$here/loopd-python"|"\$here/\.\./core"' "$REPO/plugin/scripts/resolve-reviewer.sh")" 0/2
for f in scripts/review-next.sh scripts/review-clearance.sh scripts/review-rounds.sh hooks/review-request.sh; do
  ok "$f names no shim, resolver or core" "$(grep -cE 'core-(shim|shadow)\.sh|loopd-python|plugin/core|/\.\./core' "$REPO/plugin/$f")" 0
done
ok "required-checks.sh names them only as gate files" \
  "$(grep -E 'core-(shim|shadow)\.sh|loopd-python|plugin/core' "$SCRIPTS/required-checks.sh" | grep -cv '^plugin/')" 0
ok "review-next.sh resolves the reviewer through resolve-reviewer.sh" "$(grep -c 'rv="$(bash "$D/resolve-reviewer.sh" --instance "$inst" "$nwo"' "$SCRIPTS/review-next.sh")" 1

echo "== 3. metrics.sh asks once for every due repo, and the bash answer is the one used =="
P="$TMP/plugin"; mkdir -p "$P"; cp -R "$SCRIPTS" "$REPO/plugin/core" "$REPO/plugin/data" "$P/"
export SHIM_CALLS="$TMP/shim.calls" QUALITY="$TMP/quality.calls"
sed -i.bak 's#^set -uo pipefail$#&; printf "%s\\n" "$*" >> "$SHIM_CALLS"#' "$P/scripts/core-shim.sh"
for s in pr-quality review-rounds; do printf '#!/bin/sh\necho "%s $*" >> "$QUALITY"\n' "$s" > "$P/scripts/$s.sh"; done
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/bin/sh
[ "$1 $2" = "pr view" ] || exit 99
echo '{"state":"MERGED","createdAt":"2026-10-01T03:00:00Z","mergedAt":"2026-10-01T09:00:00Z","closedAt":"2026-10-01T09:00:00Z","mergedBy":{"login":"example-user-007"},"author":{"login":"example-user-007"},"commits":[],"reviews":[]}'
STUB
chmod +x "$TMP/bin/gh"; export PATH="$TMP/bin:$PATH"
B="$TMP/b"; U=https://github.com/example-user-007
mkdir -p "$B/.loopd" "$B/projects/alpha/tasks"; echo '{}' > "$B/.loopd/SNAPSHOT.json"; : > "$B/.loopd/log.md"
printf -- '---\ntype: Project\n---\n' > "$B/projects/alpha/project.md"
printf -- '---\ntype: Task\nstatus: done\ntimestamp: 2026-10-01T00:00:00Z\npr: [ %s/widget/pull/1, %s/widget/pull/2, %s/gadget/pull/3, %s/gizmo/pull/4 ]\n---\n' "$U" "$U" "$U" "$U" \
  > "$B/projects/alpha/tasks/task-001-done.md"
metrics() { # <flag> — metrics.sh from the fixture tree on a cold PR cache; sets out and secs
  jq -n --arg f "$1" '{core: {reviewer: $f}, reviewers: {"Example-User-007/Widget": {login: "example-user-008[bot]", trigger: "@example-user-008 review"},
    "example-user-007/gadget": "qa", "example-user-007/gizmo": 42}}' > "$B/instance.config.json"
  rm -rf "$B/.loopd/.pr-cache" "$B/.loopd/.core-diff" "$B/.loopd/METRICS.json" "$SHIM_CALLS" "$QUALITY"; SECONDS=0
  bash "$P/scripts/metrics.sh" "$B" > "$TMP/m.out" 2>&1; out="rc=$?"; secs=$SECONDS
  out="$out|$(cat "$TMP/m.out")|$(grep '^pr-quality' "$QUALITY" | LC_ALL=C sort | tr '\n' ';')|$(jq -c 'del(.generated_at)' "$B/.loopd/METRICS.json" | cksum)"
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
recorded() { [ -e "$B/.loopd/.core-diff" ] && echo recorded || echo none; }
metrics off; want="$out"
ok "four merged PRs in three repos: one shim call" "$(grep -c . "$SHIM_CALLS")" 1
ok "…naming every due repo once" "$(sed 's/ -- .*//; s/.* reviewer //' "$SHIM_CALLS")" "--each example-user-007/gadget example-user-007/gizmo example-user-007/widget"
ok "the configured login reaches pr-quality.sh for its repo's PRs, and no other" \
  "$(grep '^pr-quality' "$QUALITY" | sed 's/ --cache [^ ]*//' | LC_ALL=C sort | tr '\n' ';')" \
  "pr-quality --repo example-user-007/gadget --pr 3;pr-quality --repo example-user-007/gizmo --pr 4;pr-quality --repo example-user-007/widget --pr 1 --reviewer example-user-008;pr-quality --repo example-user-007/widget --pr 2 --reviewer example-user-008;"
ok "metrics.sh exits 0 and prints nothing" "${want%%|*}|$(cat "$TMP/m.out")" "rc=0|"
sleep 0.5; ok "flag off: nothing is recorded" "$(recorded)" none

echo "== 4. a failing core leaves both callers' answers the bash's =="
single() { # <repo> — tick-delta.sh's call; prints stdout, stderr and the exit code
  bash "$P/scripts/core-shim.sh" --instance "$B" --script scripts/tick-delta.sh reviewer --configured "$1" -- \
    bash "$P/scripts/resolve-reviewer.sh" --instance "$B" --configured "$1" 2>&1; printf 'rc=%s' "$?"
}
singles() { local r; for r in example-user-007/widget example-user-007/gadget example-user-007/none example-user-007/gizmo; do single "$r"; echo; done; }
ok "tick-delta.sh makes the call the cases below make" \
  "$(tr -d '\\\n' < "$SCRIPTS/tick-delta.sh" | grep -c 'bash "$SHIM" --instance "$inst" --script scripts/tick-delta.sh reviewer --configured "$1" -- *bash "$RESOLVE_REVIEWER" --instance "$inst" --configured "$1"')" 1
swant="$(singles)"
ok "bash alone: an entry, qa, none (exit 1) and a malformed entry (exit 2)" "$(grep -o 'rc=[0-9]*' <<<"$swant" | tr '\n' ' ')" "rc=0 rc=0 rc=1 rc=2 "
resolver 'echo "install line" >&2; exit 3'; metrics shadow
ok "loopd-python exit 3: metrics.sh's output, exit code and pr-quality.sh calls identical" "$out" "$want"
ok "…and the single call's stdout, stderr and exit codes" "$(singles)" "$swant"
sleep 0.5; ok "…and nothing is recorded" "$(recorded)" none
if [ -z "$py" ]; then
  echo "        divergences: UNKNOWN (no Python 3.15 or newer: plugin/scripts/loopd-python exit 3)"
  need "section 4, crash, hang and a working core: no Python 3.15 or newer"
else
  resolver "echo $py"
  printf 'raise RuntimeError("planted crash")\n' > "$P/core/__main__.py"; metrics shadow
  ok "a crashing core: metrics.sh identical" "$out" "$want"
  ok "…and the crash is recorded as an error" "$(settle '.k == "error" and .verb == "reviewer" and .script == "scripts/metrics.sh"')" yes
  ok "…the single call identical" "$(singles)" "$swant"
  printf 'import time\ntime.sleep(30)\n' > "$P/core/__main__.py"; metrics off; base=$secs; metrics shadow
  ok "a core hanging 30 s: metrics.sh identical, back within 1 s of the bash alone" "$out|$([ "$secs" -le $((base + 1)) ] && echo fast)" "$want|fast"
  ok "…and the hang is killed at 2 s and recorded" "$(settle '.k == "error" and .exit == 137 and .script == "scripts/metrics.sh"')" yes
  SECONDS=0; got="$(singles)"
  ok "…the single call identical, four of them within 2 s" "$got|$([ "$SECONDS" -le 2 ] && echo fast)" "$swant|fast"
  cp "$REPO/plugin/core/__main__.py" "$P/core/__main__.py"; metrics shadow
  ok "a working core: metrics.sh identical" "$out" "$want"
  ok "…one shadow run for the whole loop, no divergence" "$(settle '.k == "run" and .verb == "reviewer" and .runs == 1 and .div == 0')" yes
  rm -rf "$B/.loopd/.core-diff"; got="$(singles)"
  ok "…the single call identical" "$got" "$swant"
  ok "…four runs, no divergence" "$(settle '.k == "run" and .verb == "reviewer" and .runs == 4 and .div == 0')" yes
  echo "        divergences: $(jq -s '[.[] | select(.k == "run")] | last | .div' "$B/.loopd/.core-diff/$DAY.jsonl") over $(jq -s '[.[] | select(.k == "run")] | last | .runs' "$B/.loopd/.core-diff/$DAY.jsonl") single calls"
  metrics on
  ok "flag on: the core answers alone, and metrics.sh's result is the same" "$out|$(recorded)" "$want|none"
fi

echo "== 5. the change that adds this harness touches no gate file but plugin/core/ and plugin/data/verbs.tsv =="
sed -n '/^GATE_FILES="$/,/^"$/p' "$SCRIPTS/required-checks.sh" | grep -v '"' > "$TMP/gate"
gate_hits() { # <file list on stdin> — the GATE_FILES entries it touches, by required-checks.sh's match
  awk 'NR == FNR { if ($0 ~ /\/$/) pre[$0]; else if ($0 != "") exact[$0]; next }
       $0 in exact { print; next }
       { for (p in pre) if (index($0, p) == 1) { print p; next } }' "$TMP/gate" - | LC_ALL=C sort -u | tr '\n' ' '
}
ok "the list read from required-checks.sh holds the resolver, the shim and the core prefix" \
  "$(grep -cxE 'plugin/scripts/(resolve-reviewer|core-shim)\.sh|plugin/core/' "$TMP/gate")" 3
ok "a file list of the core and the registry names those two entries" \
  "$(printf '%s\n' plugin/core/config.py plugin/core/verbs.py plugin/data/verbs.tsv plugin/scripts/metrics.sh tests/x.test.sh | gate_hits)" \
  "plugin/core/ plugin/data/verbs.tsv "
ok "a file list with a gate script names it" \
  "$(printf '%s\n' plugin/core/config.py plugin/scripts/resolve-reviewer.sh plugin/scripts/review-next.sh | gate_hits)" \
  "plugin/core/ plugin/scripts/resolve-reviewer.sh plugin/scripts/review-next.sh "
base="origin/${GITHUB_BASE_REF:-}"
[ -n "${GITHUB_BASE_REF:-}" ] || base="$(git -C "$REPO" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || echo origin/main)"
added="$(git -C "$REPO" diff --name-only --diff-filter=A "$base...HEAD" 2>/dev/null)"
if grep -qx 'tests/core-reviewer.test.sh' <<<"$added"; then
  ok "the diff against $base touches those two entries and no other" \
    "$(git -C "$REPO" diff --name-only "$base...HEAD" | gate_hits)" "plugin/core/ plugin/data/verbs.tsv "
else
  printf '  SKIP  the diff against %s does not add this harness: nothing to compare\n' "$base"
fi

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
