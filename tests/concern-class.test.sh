#!/usr/bin/env bash
#
# concern-class.test.sh — plugin/scripts/concern-class.sh, the validator of a critique
# concern's ` [class: <tag>]`: a class outside the closed list exits non-zero, --untag
# records it as `untagged`, plugin/agents/plan-architect.md keeps severity (the leading
# word) apart from class (the trailing tag) with that same list, and
# plugin/tick-steps/step-2-refine-drafts.md runs the validator, re-asks once, then records.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
CC="$REPO/plugin/scripts/concern-class.sh"
CRITIC="$REPO/plugin/agents/plan-architect.md"
STEP2="$REPO/plugin/tick-steps/step-2-refine-drafts.md"

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
cc() { local o rc; o="$(bash "$CC" "$@" 2>/dev/null)"; rc=$?; printf '%s rc=%s' "$o" "$rc"; }

Q='BLOCKER does the cache survive a restart? Recommend: persist it.'
LIST="gate spend credential deletion overturn ask-human none"

echo "== the closed list =="
ok "--list prints the seven classes"                      "$(bash "$CC" --list | tr '\n' ' ' | sed 's/ $//')" "$LIST"
for c in $LIST; do
  ok "class $c passes"                                    "$(cc "$Q [class: $c]")" " rc=0"
done

echo "== a class outside the list exits non-zero =="
for c in blocker major minor behaviour BLOCKER 'gate spend' 'blocker|major|minor|none' ''; do
  ok "[class: $c]"                                        "$(cc "$Q [class: $c]")" "bad-class ${c:-missing}: $Q [class: $c] rc=1"
done
ok "no tag at all"                                        "$(cc "$Q")" "bad-class missing: $Q rc=1"
ok "a tag that is not the last thing on the line"         "$(cc "$Q [class: none] and more")" "bad-class missing: $Q [class: none] and more rc=1"
ok "only the bad ones are named"                          "$(cc "$Q [class: gate]" "$Q [class: major]" "$Q [class: none]")" "bad-class major: $Q [class: major] rc=1"
ok "no concern is a usage error"                          "$(cc)" " rc=2"
ok "…and so is an unknown flag"                           "$(cc --fix "$Q")" " rc=2"

echo "== after the one re-ask: record what --untag prints =="
ok "a good tag is printed unchanged"                      "$(cc --untag "$Q [class: gate]")" "$Q [class: gate] rc=0"
ok "a severity written as the class becomes untagged"     "$(cc --untag "$Q [class: major]")" "$Q [class: untagged] rc=0"
ok "a missing tag becomes untagged"                       "$(cc --untag "$Q")" "$Q [class: untagged] rc=0"
ok "one line per concern, in order"                       "$(bash "$CC" --untag "a? [class: none]" "b? [class: minor]" "c?" | tr '\n' '|')" "a? [class: none]|b? [class: untagged]|c? [class: untagged]|"
ok "what it records is itself outside the list"           "$(cc "$Q [class: untagged]")" "bad-class untagged: $Q [class: untagged] rc=1"

echo "== plan-architect.md: severity is the prefix, class the suffix =="
classes="$(grep '^\*\*Class is the trailing' "$CRITIC" | sed 's/.*would touch://; s/In doubt.*//' | grep -oE '`[a-z-]+`' | tr -d '`' | tr '\n' ' ' | sed 's/ $//')"
ok "its class list is concern-class.sh's, in order"       "$classes" "$LIST"
ok "the finding format task-001 names"                    "$(grep -cF '`[<task ids>: ]<SEVERITY> [pre-mortem: |paraphrase: ]<concern as a question> Recommend: <answer>. [class: <tag>]`' "$CRITIC")" 1
ok "the three severities are the leading word"            "$(grep -cE '^- \*\*(BLOCKER|WARNING|SUGGESTION)\*\* — ' "$CRITIC")$(grep -c '^\*\*Severity is the leading word\*\*' "$CRITIC")" 31
ok "a severity is never a class"                          "$(grep -c '\*\*A severity is never a class\*\*' "$CRITIC")" 1
ok "no brief changes either vocabulary"                   "$(grep -c 'No brief changes either vocabulary' "$CRITIC")" 1

echo "== step 2 runs the validator, re-asks once, then records untagged =="
flat="$(tr '\n' ' ' < "$STEP2" | tr -s ' ')"
ok "the validator runs before the receipt is written"     "$(grep -c 'Before you record, run `${CLAUDE_PLUGIN_ROOT}/scripts/concern-class.sh "<concern>"...` on the findings' <<<"$flat")" 1
ok "one re-ask, then --untag"                             "$(grep -c 're-ask the critic once for those classes alone, then record what `${CLAUDE_PLUGIN_ROOT}/scripts/concern-class.sh --untag "<concern>"...` prints' <<<"$flat")" 1
ok "the project critique takes the same rule"             "$(grep -c 'its ` \[class: <tag>\]` checked by the approach critique.s `concern-class.sh` rule below' <<<"$flat")" 1
ok "a brief names no tag vocabulary of its own"           "$(grep -c 'A brief names no tag vocabulary of its own' <<<"$flat")" 1

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
