#!/usr/bin/env bash
#
# yolo-keep-guards.test.sh — `yoloKeepGuards`, the per-bundle opt-out under yolo:
# plugin/scripts/yolo-keep-guards.sh is its one reader (tracked file, committed HEAD, never
# instance.config.local.json; an unknown value keeps everything), plugin/scripts/commit-as.sh
# refuses every role but `human` a change to its parsed value, and the key is in
# plugin/core/config.schema.json. Fixtures under mktemp; no gh, no network.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
S="$REPO/plugin/scripts"
KG="$S/yolo-keep-guards.sh"
CA="$S/commit-as.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/yolo-keep-guards.XXXXXX")" || { echo "mktemp -d failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export CLAUDE_CONFIG_DIR="$TMP/config" AWAITING_GH_READ=off
mkdir -p "$CLAUDE_CONFIG_DIR"

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
GIT() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }

B="$TMP/bundle"
setup() { # [<instance.config.json content>] — a bundle whose HEAD carries that config; none: no commit yet
  rm -rf "${B:?}"; mkdir -p "$B/projects/p/tasks"
  GIT -C "$B" init -q; GIT -C "$B" config user.email t@example.com; GIT -C "$B" config user.name "Test Human"
  printf 'type: Task\nstatus: draft\n' > "$B/projects/p/tasks/t1.md"
  [ $# -eq 0 ] && return 0
  printf '%s\n' "$1" > "$B/instance.config.json"
  GIT -C "$B" add -A >/dev/null; GIT -C "$B" commit -qm init
}
cfg() { printf '{"authorEmail": "t@example.com"%s}' "${1:+, \"yoloKeepGuards\": $1}"; }
q() { local o rc; o="$(bash "$KG" --instance "$B" "$@" 2>/dev/null)"; rc=$?; printf '%s rc=%s' "$(printf '%s' "$o" | tr '\n' ' ')" "$rc"; }

CLASSES="$(bash "$S/concern-class.sh" --list | tr '\n' ' ')"
LEGAL="${CLASSES}unclassed pre-mortem paraphrase qa-disagreement"

echo "== the reader: every legal value is kept when listed, taken when not =="
ok "the classes are concern-class.sh's list"              "$CLASSES" "gate spend credential deletion overturn ask-human none "
for v in $LEGAL; do
  setup "$(cfg "[\"$v\"]")"
  ok "$v listed"                                          "$(q "$v")" "keep $v rc=1"
  other=gate; [ "$v" = gate ] && other=spend
  ok "…$other is not"                                     "$(q "$other")" "take rc=0"
done
setup "$(cfg '["gate", "pre-mortem"]')"
ok "the first listed guard of several asked"              "$(q spend pre-mortem gate)" "keep pre-mortem rc=1"
ok "none of several asked"                                "$(q spend paraphrase)" "take rc=0"
ok "no guard: the list"                                   "$(q)" "gate pre-mortem rc=0"
ok "a non-empty list keeps unclassed"                     "$(q unclassed)" "keep unclassed rc=1"
ok "a guard that is no legal value is a usage error"      "$(q promotion)" " rc=2"

echo "== absent or empty: nothing kept =="
setup "$(cfg)"
ok "no key"                                               "$(q gate)" "take rc=0"
ok "…unclassed is taken too"                              "$(q unclassed)" "take rc=0"
ok "…and the list is empty"                               "$(q)" " rc=0"
setup "$(cfg '[]')"
ok "an empty list"                                        "$(q gate unclassed qa-disagreement)" "take rc=0"
setup "$(cfg 'null')"
ok "null is absence"                                      "$(q gate)" "take rc=0"

echo "== an unknown value keeps everything =="
for bad in '["gate", "everything"]' '["Gate"]' '"gate"' '{"gate": true}' '[1]' 'true'; do
  setup "$(cfg "$bad")"
  ok "yoloKeepGuards: $bad"                               "$(q spend)" "keep unknown rc=3"
done
setup "$(cfg '["everything"]')"
for v in $LEGAL; do ok "…$v is kept under it"             "$(q "$v")" "keep unknown rc=3"; done
ok "…and no list is printed"                              "$(q)" "keep unknown rc=3"
setup 'not json'
ok "a tracked file that is not JSON"                      "$(q gate)" "keep unknown rc=3"
setup '[]'
ok "a tracked file that is not an object"                 "$(q gate)" "keep unknown rc=3"
setup
ok "a bundle with no commit"                              "$(q gate)" "keep unknown rc=3"
setup "$(cfg)"; GIT -C "$B" rm -q --cached instance.config.json; GIT -C "$B" commit -qm untrack
ok "a config HEAD does not track"                         "$(q gate)" "keep unknown rc=3"

echo "== the tracked file at HEAD, never the local file or the working tree =="
setup "$(cfg)"; printf '{"yoloKeepGuards": ["gate"]}\n' > "$B/instance.config.local.json"
ok "a local override adding a guard is not read"          "$(q gate)" "take rc=0"
setup "$(cfg '["gate"]')"; printf '{"yoloKeepGuards": []}\n' > "$B/instance.config.local.json"
ok "a local override emptying the list is not read"       "$(q gate)" "keep gate rc=1"
printf '{"yoloKeepGuards": null}\n' > "$B/instance.config.local.json"
ok "…nor a local null"                                    "$(q gate)" "keep gate rc=1"
setup "$(cfg '["gate"]')"; cfg > "$B/instance.config.json"
ok "an uncommitted removal is not read"                   "$(q gate)" "keep gate rc=1"
GIT -C "$B" add instance.config.json
ok "…nor a staged one"                                    "$(q gate)" "keep gate rc=1"
ok "--index reads the staged file"                        "$(q --index gate)" "take rc=0"
ok "--parsed: the committed value"                        "$(q --parsed)" '["gate"] rc=0'
ok "--parsed --index: the staged one"                     "$(q --index --parsed)" "absent rc=0"
setup 'not json'
ok "--parsed: a file that does not parse"                 "$(q --parsed)" "unreadable rc=0"
setup
ok "--parsed: no commit"                                  "$(q --parsed)" "absent rc=0"

echo "== commit-as.sh: only a human commits a change to the parsed value =="
try() { # <role> <new config> <commit-as.sh arguments...> -> allow|block, then the value HEAD ends with
  local role="$1" rc; printf '%s\n' "$2" > "$B/instance.config.json"; shift 2
  ( cd "$B" && git add instance.config.json >/dev/null && "$CA" "$role" "test: config" "$@" >/dev/null 2>&1 ); rc=$?
  printf '%s %s' "$([ "$rc" -eq 0 ] && echo allow || echo "block rc=$rc")" "$(bash "$KG" --instance "$B" --parsed)"
}
pm() { try project-manager "$1" -- instance.config.json; }
setup "$(cfg)"
ok "an agent adds the key"                                "$(pm "$(cfg '["gate"]')")" "block rc=3 absent"
setup "$(cfg)"
ok "…even as an empty list"                               "$(pm "$(cfg '[]')")" "block rc=3 absent"
setup "$(cfg '["gate"]')"
ok "an agent adds a value"                                "$(pm "$(cfg '["gate", "spend"]')")" 'block rc=3 ["gate"]'
setup "$(cfg '["gate", "spend"]')"
ok "an agent removes a value"                             "$(pm "$(cfg '["gate"]')")" 'block rc=3 ["gate", "spend"]'
setup "$(cfg '["gate"]')"
ok "an agent empties the list"                            "$(pm "$(cfg '[]')")" 'block rc=3 ["gate"]'
setup "$(cfg '["gate"]')"
ok "an agent deletes the key"                             "$(pm "$(cfg)")" 'block rc=3 ["gate"]'
setup "$(cfg '["gate"]')"
ok "an agent replaces the file with one that does not parse" "$(pm 'not json')" 'block rc=3 ["gate"]'
setup "$(cfg '["gate"]')"
ok "another agent role is refused the same"               "$(try software-engineer "$(cfg)" -- instance.config.json)" 'block rc=3 ["gate"]'
setup "$(cfg '["gate"]')"
ok "…and so is the whole index"                           "$(try project-manager "$(cfg)" --all-staged)" 'block rc=3 ["gate"]'
setup
ok "an agent's first commit may not carry the key"        "$(pm "$(cfg '["gate"]')")" "block rc=3 absent"

echo "== …and every other commit goes through =="
setup "$(cfg '["gate"]')"
ok "an agent edits another key, the list unchanged"       "$(pm '{"authorEmail": "t@example.com", "maxPrLoc": 900, "yoloKeepGuards": ["gate"]}')" 'allow ["gate"]'
setup "$(cfg '["gate", "spend"]')"
ok "an agent reformats the list, the value unchanged"     "$(pm "$(printf '{"authorEmail": "t@example.com",\n  "yoloKeepGuards": [ "gate",\n    "spend" ]}')")" 'allow ["gate", "spend"]'
setup "$(cfg)"
ok "an agent edits a config with no key"                  "$(pm '{"authorEmail": "t@example.com", "maxPrLoc": 900}')" "allow absent"
setup
ok "an agent's first commit of a config with no key"      "$(pm "$(cfg)")" "allow absent"
setup "$(cfg)"
ok "a human adds the key"                                 "$(try human "$(cfg '["gate"]')" -- instance.config.json)" 'allow ["gate"]'
setup "$(cfg '["gate", "spend"]')"
ok "a human removes a value"                              "$(try human "$(cfg '["gate"]')" -- instance.config.json)" 'allow ["gate"]'
setup "$(cfg '["gate"]')"
ok "a human deletes the key"                              "$(try human "$(cfg)" -- instance.config.json)" "allow absent"
setup "$(cfg '["gate"]')"; cfg > "$B/instance.config.json"; printf 'type: Task\nstatus: blocked\n' > "$B/projects/p/tasks/t1.md"
( cd "$B" && git add -A >/dev/null && "$CA" project-manager "test: task" -- projects/p/tasks/t1.md >/dev/null 2>&1 ); rc=$?
ok "a sibling's staged change is not judged on a named path" "$rc $(q --parsed) $(q --index --parsed)" '0 ["gate"] rc=0 absent rc=0'
setup "$(cfg '["gate"]')"; cfg > "$B/instance.config.json"
( cd "$B/projects/p" && git add ../../instance.config.json >/dev/null && "$CA" project-manager "test: sub" --all-staged >/dev/null 2>&1 ); rc=$?
ok "run from a subdirectory: still refused"               "$rc $(q --parsed)" '3 ["gate"] rc=0'
setup "$(cfg '["gate"]')"; cfg > "$B/instance.config.json"
err="$( cd "$B" && git add instance.config.json && "$CA" project-manager "test: msg" -- instance.config.json 2>&1 >/dev/null )"
ok "the refusal names the key and both values"            "$(grep -c "may not change yoloKeepGuards\|committed: \[\"gate\"\], staged: absent" <<<"$err" | tr -d ' ')" 2

echo "== the key is declared where config keys are =="
SCHEMA="$REPO/plugin/core/config.schema.json"
ok "config.schema.json: a tracked array, not seeded"      "$(jq -c '.keys.yoloKeepGuards | [.type, .file, .seeded]' "$SCHEMA" 2>/dev/null)" '[["array"],"tracked",false]'
ok "docs/reference.md's generated table carries its row"  "$(grep -c '^| `yoloKeepGuards` |' "$REPO/docs/reference.md" | tr -d ' ')" 1
ok "no other script, hook or core module names the key"   "$(cd "$REPO/plugin" && grep -rl yoloKeepGuards scripts hooks core --include='*.sh' --include='*.py' --include='*.ts' | LC_ALL=C sort | tr '\n' ' ')" "scripts/commit-as.sh scripts/promote-permit.sh scripts/yolo-keep-guards.sh "

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
