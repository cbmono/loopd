#!/usr/bin/env bash
#
# critical-class.test.sh — plugin/scripts/critical-class.sh: its default map names every GATE_FILES
# entry and nothing else; a gate path classifies offline, a path in no map line is critical, config
# `criticalClasses` only adds, and an unread diff reads unknown. Reasoning: loopd-core task-062, D285.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SC="$REPO/plugin/scripts"; CC="$SC/critical-class.sh"
. "$SC/bundle-paths.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/criticalclass.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

echo "== the default map and GATE_FILES name the same paths =="
gates() { sed -n '/^GATE_FILES="$/,/^"$/p' "$SC/required-checks.sh" | sed '1d;$d' | grep . | LC_ALL=C sort; }
mapped() { bash "$CC" map | cut -f2 | LC_ALL=C sort; }
ok "every GATE_FILES entry is in the non-critical or a critical list" "$(LC_ALL=C comm -23 <(gates) <(mapped) | tr '\n' ' ')" ""
ok "…and the map names no path that is not a GATE_FILES entry" "$(LC_ALL=C comm -13 <(gates) <(mapped) | tr '\n' ' ')" ""
ok "…one class per path" "$(mapped | uniq -d | tr '\n' ' ')" ""
ok "…every class is - or one of the four" "$(bash "$CC" map | cut -f1 | sort -u | grep -vxE -- '-|personal-data|secrets-auth-gates|spend|availability' | tr '\n' ' ')" ""
ok "critical-class.sh is itself a gate file" "$(gates | grep -cx plugin/scripts/critical-class.sh)" 1

echo "== offline classification =="
ok "a non-critical gate path: -" "$(bash "$CC" paths plugin/data/verbs.tsv)" "-"
ok "a critical one names its class" "$(bash "$CC" paths plugin/scripts/qa-dispatch.sh)" spend
ok "a path under a prefix entry" "$(bash "$CC" paths plugin/core/x.py)" availability
ok "a path no map line names is critical" "$(bash "$CC" paths plugin/scripts/new-gate.sh)" availability
ok "several: sorted, comma-joined, once each" "$(bash "$CC" paths plugin/scripts/fold-answers.sh plugin/scripts/qa-dispatch.sh plugin/scripts/stall-counter.sh plugin/data/verbs.tsv)" "secrets-auth-gates,spend"

echo "== a merge's class: receipt paths offline, config classes added, an unread diff unknown =="
B="$TMP/b"; mkdir -p "$B/.loopd" "$TMP/bin"; printf '{}\n' > "$B/instance.config.json"
H=0123456789abcdef0123456789abcdef01234567
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TMP/gh.calls"
[ "${GHDIFF:-ok}" = fail ] && exit 1
[ "${GHDIFF:-ok}" = hang ] && { trap '' ALRM TERM; while :; do sleep 1; done; }
printf 'docs/a.md\nplugin/data/verbs.tsv\n'
STUB
chmod +x "$TMP/bin/gh"; export TMP PATH="$TMP/bin:$PATH"
cls() { bash "$CC" --bundle "$B" --repo o/r --pr 7 --head "$H"; }
calls() { cat "$TMP/gh.calls" 2>/dev/null | grep -c . | tr -d ' '; }
ok "no receipt: unknown" "$(cls)" unknown
bash "$SC/clearance-receipt.sh" record required-checks.sh --gate-files plugin/data/verbs.tsv --bundle "$B" --repo o/r --pr 7 --head "$H"
: > "$TMP/gh.calls"
ok "a non-critical gate path, no config class: -, and no gh read" "$(cls):$(calls)" "-:0"
printf '{"criticalClasses":{"personal-data":["docs/*.md"],"spend":["plugin/data/verbs.tsv"]}}\n' > "$B/instance.config.json"
ok "config adds a class for a non-gate path and for a non-critical gate path" "$(cls):$(calls)" "personal-data,spend:1"
ok "an unread diff: unknown, never -" "$(GHDIFF=fail cls)" "spend,unknown"
s=$SECONDS; r="$(GHDIFF=hang cls)"
ok "a hung diff read that ignores SIGALRM and SIGTERM is killed at 10 s and reads unknown" "$r:$([ $((SECONDS - s)) -le 15 ] && echo bounded)" "spend,unknown:bounded"
printf '{"criticalClasses":{"-":["plugin/scripts/qa-dispatch.sh"]}}\n' > "$B/instance.config.json"
bash "$SC/clearance-receipt.sh" record required-checks.sh --gate-files plugin/scripts/qa-dispatch.sh --bundle "$B" --repo o/r --pr 8 --head "$H"
ok "config cannot remove a class: a - key is ignored" "$(bash "$CC" --bundle "$B" --repo o/r --pr 8 --head "$H")" spend
ok "usage: exit 2" "$(bash "$CC" --repo o/r >/dev/null 2>&1; echo $?)" 2

echo
echo "critical-class.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
