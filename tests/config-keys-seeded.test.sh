#!/usr/bin/env bash
#
# config-keys-seeded.test.sh — plugin/core/config.schema.json is the one config key list.
# Every key read under plugin/ (through resolve-config.sh, a `--dump` reader, or a direct
# jq / python / TypeScript / grep read of a config file) is in it; the seed ships exactly its
# seeded keys; its per-machine set matches SCHEMA.md → "Per-machine config overrides"; and
# `welcome.sh check` knows every key it lists. #397 and #399 each added a read key nothing
# listed, and check then called that key one "nothing reads". Exit 0 = all pass.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
TPL="$(cd "$HERE/.." && pwd)"
SH="$TPL/plugin/scripts/welcome.sh"
SEED="$TPL/plugin/seed/instance.config.json"
SCHEMA="$TPL/plugin/core/config.schema.json"
command -v jq >/dev/null 2>&1 || { echo "config-keys-seeded.test: jq is required" >&2; exit 2; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/config-keys-seeded.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-64s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-64s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
GIT() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git \
  -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }

# read_keys <tree> — `<file> TAB <key>` for every config key a reader under <tree>/plugin
# names, by five shapes: A a resolve-config.sh call or `cfg` wrapper (the key is the first
# lowerCamel word after `--instance <dir>` and `--json|--source`) or a `KEYS="…"` list it
# loops over; B a `--dump` reader's `leaf`/`lookup <key>` or `$2 == "<key>"`; C the first
# path of a jq program on a line naming a config file; D `cfg.get("<key>")`, `cfg["<key>"]` or `cfg.<key>`;
# E a quoted key in a grep, sed or RegExp `.test(` on a line naming a config file.
read_keys() {
  local f rel K='[a-z][A-Za-z0-9]*' cf='instance\.config|\$CONFIG|\bCONFIG\b'
  grep -rlE 'resolve-config\.sh|instance\.config(\.local)?\.json|\bCONFIG\b' "$1/plugin" \
      --include='*.sh' --include='*.ts' --include='*.py' 2>/dev/null | LC_ALL=C sort | while IFS= read -r f; do
    [ "${f##*/}" = resolve-config.sh ] && continue
    rel="${f#"$1"/}"
    awk '/\\$/ { sub(/\\$/, ""); buf = buf $0; next } { print buf $0; buf = "" }' "$f" \
      | grep -vE '^[[:space:]]*(#|//)' > "$TMP/lines"
    {
      grep -oE "(resolve-config\.sh\"|\"\\\$(RC|RESOLVER|resolver)\"|\\\$\(cfg|^[[:space:]]*cfg)( +--instance +(\"[^\"]*\"|[^ \"]+))?( +--(json|source))? +\"?$K\b" "$TMP/lines" \
        | awk '{ k = $NF; gsub(/"/, "", k); print k }'
      grep -q 'resolve-config\.sh' "$TMP/lines" && grep -E '^[[:space:]]*KEYS="' "$TMP/lines" | sed 's/^[^"]*"//; s/".*//' | tr ' ' '\n'
      if grep -q -- '--dump' "$TMP/lines"; then
        grep -oE "\b(leaf|lookup) +\"?$K\b" "$TMP/lines" | awk '{ k = $NF; gsub(/"/, "", k); print k }'
        grep -oE "\\\$2 *[!=]= *\"$K\"" "$TMP/lines" | grep -oE "\"$K\"" | tr -d '"'
      fi
      grep -E "$cf" "$TMP/lines" | grep -E '\bjq\b' | grep -oE "'[^']*'" | sed -nE "s/^[^.]*\.($K)([^A-Za-z0-9_].*)?\$/\1/p"
      grep -oE "\bcfg(\.get\(|\[)[\"']$K[\"']" "$TMP/lines" | grep -oE "[\"']$K[\"']" | tr -d "\"'"
      grep -oE "\bcfg\??\.$K\b" "$TMP/lines" | sed 's/.*\.//' | grep -vx get
      grep -E "$cf" "$TMP/lines" | grep -E '\b(grep|sed)\b|\.test\(' | grep -oE "\\\\?\"$K\\\\?\"" | tr -d '"\\'
    } | LC_ALL=C sort -u | sed "s#^#$rel	#"
  done
  rm -f "$TMP/lines"
}
missing() { # <tree> <schema> — `<file>:<key>` for each read key the schema does not list
  read_keys "$1" | while IFS="$(printf '\t')" read -r f k; do
    jq -e --arg k "$k" '.keys | has($k)' "$2" >/dev/null || echo "$f:$k"
  done | LC_ALL=C sort -u | tr '\n' ' '
}
READ="$(read_keys "$TPL")"
KEYS="$(cut -f2 <<<"$READ" | LC_ALL=C sort -u)"

echo "== the extractor sees each shape's real readers (else every assertion below is vacuous) =="
for fk in scripts/pr-size.sh:maxPrLoc hooks/agent-control.sh:roleMinutes \
          scripts/resolve-review-config.sh:qaRounds scripts/decision-stamp.sh:people \
          hooks/session-banner.sh:boardArtifactUrl scripts/metrics.sh:ownerGithubUser scripts/lib/board-switch.sh:board scripts/build-board.sh:group \
          hooks/register.ts:board scripts/continue-checkpoint.sh:defaultOwner scripts/index-kb.sh:codegraphSkip; do
  ok "read key found: $fk" "$(grep -cxF "plugin/${fk%%:*}	${fk#*:}" <<<"$READ" | tr -d ' ')" 1
done

echo "== every key read under plugin/ is in the schema =="
ok "no read key is missing from config.schema.json" "$(missing "$TPL" "$SCHEMA")" ""
P="$TMP/planted"; mkdir -p "$P/plugin/scripts"
cat > "$P/plugin/scripts/planted.sh" <<'EOF'
a="$(bash "$D/resolve-config.sh" --instance "$inst" --json plantedA)"
KEYS="plantedB1 plantedB2"
dump="$(bash "$D/resolve-config.sh" --dump)"; x="$(leaf plantedC)"; awk -F'\t' '$2 == "plantedD"'
b="$(jq -r '.plantedE // empty' "$root/instance.config.json")"
c="$(grep -o '"plantedF"[^,]*' "$root/instance.config.json")"
EOF
printf 'cfg = json.loads(open("instance.config.json").read())\nv = cfg.get("plantedG")\n' > "$P/plugin/scripts/planted.py"
printf "const CONFIG = 'instance.config.json'\nif (cfg.plantedH) {}\n" > "$P/plugin/scripts/planted.ts"
ok "…and a key planted in each shape is named missing" "$(missing "$P" "$SCHEMA")" \
  "plugin/scripts/planted.py:plantedG plugin/scripts/planted.sh:plantedA plugin/scripts/planted.sh:plantedB1 plugin/scripts/planted.sh:plantedB2 plugin/scripts/planted.sh:plantedC plugin/scripts/planted.sh:plantedD plugin/scripts/planted.sh:plantedE plugin/scripts/planted.sh:plantedF plugin/scripts/planted.ts:plantedH "

echo "== the schema: a type, an absent-means value and a file for every key =="
ok "every entry is well formed" "$(jq -r '.keys | to_entries[] | select(
    (.value.type | type) != "array" or (.value.type | length) == 0
    or any(.value.type[]; IN("string", "integer", "number", "boolean", "object", "array") | not)
    or (.value | has("absent") | not)
    or (.value.file | IN("tracked", "either", "local") | not)) | .key' "$SCHEMA" | tr '\n' ' ')" ""
ok "maxPrLoc: absent means 500, the callers' fallback, not the seed's 2000" "$(jq -c '[.keys.maxPrLoc.absent, .keys.maxPrLoc.type]' "$SCHEMA")" '[500,["integer"]]'
ok "an absent value has a type the key allows" "$(jq -r '.keys | to_entries[] | .value as $v | select($v.absent != null)
    | select(($v.absent | type) as $t | any($v.type[]; . == $t or (. == "integer" and $t == "number")) | not) | .key' "$SCHEMA" | tr '\n' ' ')" ""

echo "== the seed ships exactly the schema's seeded keys =="
ok "every seed key is in the schema" "$(jq -r --slurpfile s "$SCHEMA" 'keys[] | select(startswith("$") | not) | select(. as $k | $s[0].keys | has($k) | not)' "$SEED" | tr '\n' ' ')" ""
ok "every seeded schema key is in the seed" "$(jq -r --slurpfile c "$SEED" '.keys | to_entries[] | select(.value.seeded != false) | .key | select(. as $k | $c[0] | has($k) | not)' "$SCHEMA" | tr '\n' ' ')" ""
ok "no unseeded schema key is in the seed" "$(jq -r --slurpfile c "$SEED" '.keys | to_entries[] | select(.value.seeded == false) | .key | select(. as $k | $c[0] | has($k))' "$SCHEMA" | tr '\n' ' ')" ""
ok "reclaimIgnoreOk seeded [] with its \$-doc line" "$(jq -c '[.reclaimIgnoreOk, (.["$reclaimIgnoreOk"] | type)]' "$SEED")" '[[],"string"]'
ok "mergeAtReviewCap (retired) is in neither" "$(jq -r 'has("mergeAtReviewCap") or has("$mergeAtReviewCap")' "$SEED")|$(jq -r '.keys | has("mergeAtReviewCap")' "$SCHEMA")" "false|false"

echo "== the per-machine set is SCHEMA.md's =="
schema_md() { awk '/^## Per-machine config overrides/ { f = 1; next } f && /^## / { exit } f' "$TPL/plugin/seed/SCHEMA.md" \
  | sed -n 's/^| `\([A-Za-z]*\)` | \*\*\([^*]*\)\*\*.*/\1 \2/p' | awk '$2 != "no," && $2 != "no" { print $1 }' | LC_ALL=C sort | tr '\n' ' '; }
ok "keys with file either or local are SCHEMA.md's overridable rows" \
  "$(jq -r '.keys | to_entries[] | select(.value.file != "tracked") | .key' "$SCHEMA" | LC_ALL=C sort | tr '\n' ' ')" "$(schema_md)"

# Every read key goes in the LOCAL file, where welcome.sh knows every key the schema lists.
INST="$TMP/inst"; mkdir -p "$INST"
printf '{\n  "org": "example-org"\n}\n' > "$INST/instance.config.json"
printf '%s\n' "$KEYS" | jq -R . | jq -s 'map({(.): null}) | add' > "$INST/instance.config.local.json"
GIT -C "$INST" init -q; GIT -C "$INST" add -A; GIT -C "$INST" commit -qm instance

echo "== NO FALSE WARNING: welcome.sh check knows every key read under plugin/ =="
OUT="$(env -u CLAUDE_PLUGIN_ROOT bash "$SH" check --instance "$INST" --template "$TMP/no-checkout" 2>&1)"
ok "no read key is called one nothing reads" "$(printf '%s\n' "$OUT" | grep -c 'nothing reads' | tr -d ' ')" 0
ok "…and the row reports healthy" \
  "$(printf '%s\n' "$OUT" | grep -c 'every top-level key is one the machinery knows' | tr -d ' ')" 1

echo "== RETIRED: a bundle that still sets mergeAtReviewCap is told nothing reads it =="
jq '. + {mergeAtReviewCap: true}' "$INST/instance.config.json" > "$INST/c" && mv "$INST/c" "$INST/instance.config.json"
GIT -C "$INST" commit -qam retired
OUT="$(env -u CLAUDE_PLUGIN_ROOT bash "$SH" check --instance "$INST" --template "$TMP/no-checkout" 2>&1)"
ok "a tracked mergeAtReviewCap is named as a key nothing reads" \
  "$(printf '%s\n' "$OUT" | grep 'nothing reads' | grep -c 'instance\.config\.json:mergeAtReviewCap' | tr -d ' ')" 1
jq 'del(.mergeAtReviewCap)' "$INST/instance.config.json" > "$INST/c" && mv "$INST/c" "$INST/instance.config.json"
GIT -C "$INST" commit -qam unretired

echo "== PINNED: welcome.sh reads the schema — a key missing from it is named =="
mkdir -p "$TMP/plugin/core"
jq 'del(.keys.reclaimIgnoreOk)' "$SCHEMA" > "$TMP/plugin/core/config.schema.json"
OUT="$(CLAUDE_PLUGIN_ROOT="$TMP/plugin" bash "$SH" check --instance "$INST" --template "$TMP/no-checkout" 2>&1)"
ok "reclaimIgnoreOk, gone from the schema, is named as a key nothing reads" \
  "$(printf '%s\n' "$OUT" | grep 'nothing reads' | grep -c 'instance\.config\.local\.json:reclaimIgnoreOk' | tr -d ' ')" 1

printf '\npass=%s fail=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
