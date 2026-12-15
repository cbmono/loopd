#!/usr/bin/env bash
#
# autonomy-downgrades.test.sh — a project asking a mode the installation does not give it prints one
# `autonomy downgraded:` line: with and without the companion, an undefined mode, quoted and
# upper-case modes, a control byte inside and before the mode, the project statuses that count, and
# parity with merge-permit.sh's own mode test. CLAUDE_CONFIG_DIR is pinned per case, as
# companion-plugins.test.sh does. Reasoning: facts-from-code/task-006.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$(dirname "$0")/tools/plugin-name.sh"
SC="$REPO/plugin/scripts"
DG="$SC/autonomy-downgrades.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/autonomy-downgrades.XXXXXX")" || { echo "autonomy-downgrades.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

EMPTY="$TMP/empty-cfg"; mkdir -p "$EMPTY"
CFG="$TMP/cfg"; mkdir -p "$CFG/plugins"
COMP="$TMP/companion"; mkdir -p "$COMP/companion"
cat > "$CFG/plugins/installed_plugins.json" <<JSON
{
  "version": 2,
  "plugins": {
    "loopd-yolo@${PMK}": [
      {
        "scope": "user",
        "installPath": "$COMP",
        "version": "0.1.0"
      }
    ]
  }
}
JSON
printf '# Mode: `yolo`\n\n## Merge under `yolo`\n\n# Mode: `half`\n' > "$COMP/companion/AUTONOMY.md"

B="$TMP/b"; mkdir -p "$B/projects"; printf '{}\n' > "$B/instance.config.json"
project() { # <slug> <status> <autonomy line or empty>
  mkdir -p "$B/projects/$1/tasks"
  { printf -- '---\ntype: Project\ntitle: "%s"\nstatus: %s\n' "$1" "$2"; [ -z "$3" ] || printf '%s\n' "$3"; printf -- '---\n# %s\n' "$1"; } > "$B/projects/$1/project.md"
  printf -- '---\ntype: Task\nstatus: in-review\npr: https://github.com/o/r/pull/%s\n---\n' "${#1}${RANDOM}" > "$B/projects/$1/tasks/task-001.md"
}
reset() { rm -rf "$B/projects"; mkdir -p "$B/projects"; }
run() { OUT="$(CLAUDE_CONFIG_DIR="$1" bash "$DG" --bundle "$B" 2>&1)"; RC=$?; }

echo "== without the companion: every asked mode is a downgrade =="
reset; project p1 active 'autonomy: yolo'; run "$EMPTY"
ok "yolo asked, no AUTONOMY.md ⇒ one line" "$RC:$OUT" "0:autonomy downgraded: p1 asks yolo, gated in force (AUTONOMY.md absent) · next: run \`/plugin install loopd-yolo@loopd\`, or set \`autonomy: gated\` in projects/p1/project.md"
reset; project p1 active 'autonomy: gated'; project p2 active ''; run "$EMPTY"
ok "gated and no autonomy: ⇒ nothing" "$RC:$OUT" "0:"
reset; project p1 paused 'autonomy: yolo'; project p2 done 'autonomy: yolo'; project p3 draft 'autonomy: yolo'; run "$EMPTY"
ok "paused counts, done and any other status are skipped" "$OUT" "autonomy downgraded: p1 asks yolo, gated in force (AUTONOMY.md absent) · next: run \`/plugin install loopd-yolo@loopd\`, or set \`autonomy: gated\` in projects/p1/project.md"

echo "== with the companion: only an undefined mode =="
reset; project p1 active 'autonomy: yolo'; run "$CFG"
ok "yolo defined (Mode + Merge under) ⇒ nothing" "$RC:$OUT" "0:"
reset; project p1 active 'autonomy: "yolo"'; project p2 active 'autonomy: YOLO'; run "$CFG"
ok "\"yolo\" and YOLO read as yolo ⇒ nothing" "$OUT" ""
reset; project p1 active 'autonomy: turbo'; run "$CFG"
ok "an undefined mode ⇒ mode undefined" "$OUT" "autonomy downgraded: p1 asks turbo, gated in force (mode undefined) · next: set \`autonomy:\` in projects/p1/project.md to gated or a mode AUTONOMY.md defines"
reset; project p1 active 'autonomy: half'; run "$CFG"
ok "Mode: with no Merge under ⇒ mode undefined" "$OUT" "autonomy downgraded: p1 asks half, gated in force (mode undefined) · next: set \`autonomy:\` in projects/p1/project.md to gated or a mode AUTONOMY.md defines"
reset; project p1 active "$(printf 'autonomy: yo\033lo')"; run "$CFG"
ok "yo<ESC>lo ⇒ asks yo" "$OUT" "autonomy downgraded: p1 asks yo, gated in force (mode undefined) · next: set \`autonomy:\` in projects/p1/project.md to gated or a mode AUTONOMY.md defines"
reset; project p1 active "$(printf 'autonomy: \001yolo')"; run "$CFG"
ok "a leading control byte ⇒ gated, nothing" "$RC:$OUT" "0:"
reset; project p1 active 'autonomy: yolo'; project p2 active 'autonomy: turbo'; run "$CFG"
ok "one line per downgraded project only" "$(grep -c . <<<"$OUT" | tr -d ' ')" 1

echo "== unknown and usage =="
reset; project p1 active 'autonomy: yolo'
mkdir -p "$TMP/stub"; cp "$SC"/*.sh "$TMP/stub/" 2>/dev/null; printf '#!/bin/sh\nexit 2\n' > "$TMP/stub/resolve-autonomy.sh"
OUT="$(CLAUDE_CONFIG_DIR="$CFG" bash "$TMP/stub/autonomy-downgrades.sh" --bundle "$B" 2>&1)"
ok "resolve-autonomy.sh exit 2 ⇒ unknown" "$OUT" "autonomy downgraded: p1 asks yolo, gated in force (unknown) · next: run \`claude plugin update loopd@loopd\`, then \`/loopd:init .\` from the bundle root"
bash "$DG" >/dev/null 2>&1; ok "no --bundle ⇒ exit 3" "$?" 3
bash "$DG" --bundle "$TMP/nope" >/dev/null 2>&1; ok "a missing bundle ⇒ exit 3" "$?" 3
ok "resolve-autonomy.sh is called, not reimplemented" "$(grep -c 'resolve-autonomy.sh' "$DG" | tr -d ' ')" 2

echo "== parity: a line exactly when merge-permit.sh refuses on the mode =="
mp_mode() { # <cfg> <slug> -> downgrade | passes-mode
  local pr out
  pr="$(sed -n 's#^pr: https://github.com/o/r/pull/##p' "$B/projects/$2/tasks/task-001.md")"
  out="$(CLAUDE_CONFIG_DIR="$1" bash "$SC/merge-permit.sh" --bundle "$B" --repo o/r --pr "$pr" \
    --head 0123456789abcdef0123456789abcdef01234567 --role "$PN:project-manager" 2>&1)"
  case "$out" in *"no AUTONOMY.md"*|*"does not define that mode"*) echo downgrade ;; *) echo passes-mode ;; esac
}
dg_mode() { local o; o="$(CLAUDE_CONFIG_DIR="$1" bash "$DG" --bundle "$B" 2>/dev/null)"; grep -q "downgraded: $2 " <<<"$o" && echo downgrade || echo passes-mode; }
for cfg in "$EMPTY" "$CFG"; do
  for a in 'autonomy: yolo' 'autonomy: "yolo"' 'autonomy: YOLO' 'autonomy: turbo' 'autonomy: half' "$(printf 'autonomy: yo\033lo')"; do
    reset; project px active "$a"
    want="$(mp_mode "$cfg" px)"
    ok "$( [ "$cfg" = "$CFG" ] && echo companion || echo none ) · $(printf '%s' "$a" | tr -c '[:print:]' '?') agrees with merge-permit.sh ($want)" "$(dg_mode "$cfg" px)" "$want"
  done
done

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
