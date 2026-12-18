#!/usr/bin/env bash
#
# needs-you-carve-out.test.sh — plugin/seed/CLAUDE.md's `Needs you:` reply vocabulary
# carries the rule that promote and merge are never inferred from a glyph, and that a lone
# merge or close carries no Recommend: while a choice keeps one; a typed id-list reply is a reply.sh call,
# a grant is answer.sh --grant, and the answer skill cannot Edit a task doc.
#
# Pins the CARVE-OUT and the superseded- and done-list rules,
# never the verb list: a glossary that cannot grow without a red harness is one nobody
# extends. Matching is on a flattened copy so a re-wrap does not turn this red. ok()
# compares actual to expected.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SEED="$REPO/plugin/seed/CLAUDE.md"
[ -f "$SEED" ] || { echo "needs-you-carve-out.test: $SEED not found" >&2; exit 2; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/needs-you-carve-out.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

flatten() { tr '\n' ' ' | tr -s ' '; }
saw() { grep -qF -- "$2" <<<"$1" && echo yes || echo no; }
section() { # <file> — the `## Reporting progress` body, flattened
  awk '/^## Reporting progress/ { insec=1; next } insec && /^## / { insec=0 } insec' "$1" | flatten
}

CARVE='**Promote and merge are never inferred: act on either only when the reply types `prom` or `mrg`; a bare number whose glyph is promote or merge gets a one-line confirmation and no action**'
RESOLVE='**Run a `- #7` list'"'"'s ids through `scripts/row-ids.sh resolve` first; confirm each `stale` id in one line, acting on none.**'
STALE='Exit 2 or a list by position: reprint it if replaced'
CONFIRM='confirm a number fitting an earlier, finished list, before acting.'
RECOMMEND='one line per item, ending `Recommend: <answer> — <reason>`'
REPLYSH='**A `- #N` list'"'"'s reply opening with `ok appr ans q prom prm mrg cncl del done` goes to `scripts/reply.sh --text-file <f>`**, the line written to the file, never an argument.'
EXIT3='3 relay the applied table, then the `fallback:` groups by the rules above; '
ANSWERSH='Exit 0 relay its table (`queued`: the next tick applies that `ok`); 1 relay it, never redo a refused row by hand; 2 report and stop; '"$EXIT3"'4 committed, push failed: relay and stop. **Record any other answer with its own `answer.sh` call**, never by hand-editing a task doc (perl, sed or Edit).'
STYLE="$REPO/plugin/seed/.claude/output-styles/brief.md"
STYLERELAY='A reply `reply.sh` applied is answered with its result table, relayed unchanged.'
SKILLREPLY='A typed reply line (`ok 3; prom 7`) goes to `reply.sh` from the main thread, never from this skill; `--batch-file` stays the way to record many answers here.'
GRANT='**A conditional grant** ("wait, then promote") **is `answer.sh --grant <task> <text>`**, never auto-memory'
SKILL="$REPO/plugin/skills/answer/SKILL.md"
tools() { sed -n 's/^allowed-tools: //p' "$1" | tr ',' '\n' | sed 's/^ *//' | grep -cx Edit; }
ALLLINE='**The all-at-once line takes each named row'"'"'s recommendation.** A reply that is its span as printed (`prom 1 2; ok 3`) acts on every row it names, an `ans N` in it included'
TYPED='`prom` and `mrg` act from it only because the reply types them.'
MAPFIRST='**Map every number to its document path before acting.**'
RELAYALL='Copy `needs-you-block.sh`'"'"'s all-at-once line unchanged; never compose one for a relayed queue.'
ANSEXC='**never answered on the owner'"'"'s behalf** but by the typed all-at-once line.'
EXEMPT='A lone merge or close whose verb is the advice carries none; a choice, or advice other than the verb (wait), keeps it.'

S="$(section "$SEED")"
ok "the vocabulary is in § Reporting progress"   "$(saw "$S" 'Replies to a `Needs you:` list are shorthand.')" yes
ok "promote and merge are never inferred"        "$(saw "$S" "$CARVE")" yes
ok "stored ids are resolved first, a stale one confirmed" "$(saw "$S" "$RESOLVE")" yes
ok "exit 2 or a position list: a superseded list is reprinted first" "$(saw "$S" "$STALE")" yes
ok "a reply fitting a done list is confirmed"    "$(saw "$S" "$CONFIRM")" yes
ok "each decision line ends in its Recommend:"   "$(saw "$S" "$RECOMMEND")" yes
ok "a lone merge or close carries none; a choice keeps it" "$(saw "$S" "$EXEMPT")" yes
ok "a typed id-list reply goes to reply.sh through a text file" "$(saw "$S" "$REPLYSH")" yes
ok "…each exit named, exit 3 handing back; others one answer.sh call" "$(saw "$S" "$ANSWERSH")" yes
ok "the Brief style relays reply.sh's table unchanged" "$(saw "$(flatten < "$STYLE")" "$STYLERELAY")" yes
ok "the answer skill names reply.sh and keeps --batch-file" "$(saw "$(flatten < "$SKILL")" "$SKILLREPLY")" yes
ok "a conditional grant is answer.sh --grant, never memory" "$(saw "$S" "$GRANT")" yes
ok "the all-at-once line takes each row's recommendation, ans included" "$(saw "$S" "$ALLLINE")" yes
ok "…prom and mrg act from it only because they are typed" "$(saw "$S" "$TYPED")" yes
ok "…every number is mapped to its task or project document before acting" "$(saw "$S" "$MAPFIRST")" yes
ok "…a relayed queue's line is needs-you-block.sh's, never composed" "$(saw "$S" "$RELAYALL")" yes
ok "…and its ans N is the named exception to answering for the owner" "$(saw "$S" "$ANSEXC")" yes
ok "the PM never relays the line into a tick report" \
   "$(saw "$(flatten < "$REPO/plugin/agents/project-manager.md")" '**never `AWAITING.md`'"'"'s all-at-once line**')" yes
ok "the answer skill may not Edit"               "$(tools "$SKILL")" 0

grep -vF '**Promote and merge are never inferred' "$SEED" > "$TMP/mutant.md"
ok "mutant: carve-out deleted -> check FAILS"    "$(saw "$(section "$TMP/mutant.md")" "$CARVE")" no

grep -vF 'Record any other answer' "$SEED" > "$TMP/mutant3.md"
ok "mutant: answer.sh rule deleted -> check FAILS" "$(saw "$(section "$TMP/mutant3.md")" "$ANSWERSH")" no
grep -vF 'reply opening with `ok appr' "$SEED" > "$TMP/mutant5.md"
ok "mutant: reply.sh rule deleted -> check FAILS" "$(saw "$(section "$TMP/mutant5.md")" "$REPLYSH")" no
ok "mutant: its exit 3 clause dropped -> check FAILS" "$(saw "${S//"$EXIT3"/}" "$ANSWERSH")" no
sed 's/never auto-memory/in auto-memory/' "$SEED" > "$TMP/mutant4.md"
ok "mutant: grant sent to memory -> check FAILS"  "$(saw "$(section "$TMP/mutant4.md")" "$GRANT")" no
sed 's/^allowed-tools: \(.*\), Read, /allowed-tools: \1, Read, Edit, /' "$SKILL" > "$TMP/skill-mutant.md"
ok "mutant: Edit back in allowed-tools -> check FAILS" "$(tools "$TMP/skill-mutant.md")" 1

ok "mutant: exemption deleted -> check FAILS"    "$(saw "${S//"$EXEMPT"/}" "$EXEMPT")" no

# reply.sh at HEAD, and the exit the seed names for `fallback:` is the one the script takes
ok "plugin/scripts/reply.sh exists at HEAD" "$(git -C "$REPO" cat-file -e HEAD:plugin/scripts/reply.sh 2>/dev/null && echo yes || echo no)" yes
named="$(grep -oE '[0-9] relay the applied table, then the `fallback:`' <<<"$S" | cut -c1)"
mkdir -p "$TMP/b" && git -C "$TMP/b" init -q && echo '{}' > "$TMP/b/instance.config.json" && echo go > "$TMP/line"
out="$(bash "$REPO/plugin/scripts/reply.sh" --instance "$TMP/b" --text-file "$TMP/line" 2>&1)"; rc=$?
ok "an unowned line is handed back on fallback:" "$(grep -cx 'fallback: go' <<<"$out")" 1
ok "…under the exit the seed names (${named:-none})" "$rc" "${named:-none}"

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
