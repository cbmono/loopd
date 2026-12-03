#!/usr/bin/env bash
#
# review-rounds.test.sh — the per-reviewer round caps, at their boundary.
#
# The legacy matrix runs at coderabbitRounds 2 / qaRounds 2 (CAPS2) so its counts and exits
# read as they did under the old shared cap of two; the defaults (1/1) have their own cases.
#
# `CONVENTIONS.md` → "TWO ROUNDS, THEN THE HUMAN DECIDES" is the rule that answers this
# bundle's most expensive recorded failure (one pull request, eight review rounds, closed
# unmerged, ~70% of a week's account budget with its siblings). Until `review-rounds.sh`
# it lived in two markdown paragraphs and no code. So what this file has to pin is not
# "the script runs" — it is the ONE transition the cap is:
#
#   0 rounds -> dispatch      1 round -> dispatch      2 rounds -> REFUSE
#
# THE TWO-ROUND CASE WAS RED BEFORE THE GUARD EXISTED, AND THAT IS RECORDED ON PURPOSE.
# A counter that has never refused anything is not known to refuse: this harness was
# committed and run first against no script at all, and then against a counting-only
# script with the cap comparison removed, which counted 2 and exited 0 — this file's
# `2 rounds REFUSES` assertion is the one that failed, alone, while the two counting
# assertions passed. That is the evidence the refusal is what turned it green. This
# repository has shipped tests that passed for the wrong reason; showing red first is
# how this one is not another.
#
# THE FIXTURES ARE THE RECORDED CORPUS, NOT HAND-WRITTEN LOOKALIKES. Both artifact bodies
# come verbatim from tests/fixtures/reviewer/ — the clean review from ai-bridge#29 and the
# rate-limit refusal from #30, the two real bodies that a status check could not tell
# apart. That matters most for the counter: THE REFUSAL NAMES A COMMIT SHA IN ITS OWN
# BODY, at what was its PR's head. A round counter that counts what the artifacts say
# would count it. The `refusal` cases below build a PR whose commit list CONTAINS the
# commit the refusal names, so "count the commits somebody mentioned" and "count the
# commits somebody reviewed" give different answers here, and only the second passes.
#
# WHAT IS ASSERTED, BEYOND THE THREE BOUNDARY CASES:
#   * a refusal, alone, is ZERO rounds — not one (criterion 4's forgery direction);
#   * a refusal alongside a real review of another commit is ONE round, not two;
#   * an EMPTY `COMMENTED` review object is not a round (the host mints one for any
#     inline reply, so counting them would count typing);
#   * an `okf-verdict` trailer inside a FENCED BLOCK is not a round — this repository's
#     own diffs contain that marker and reviewers quote diffs, so a quotation must not be
#     able to spend somebody's rounds;
#   * a real `okf-verdict` trailer from THE PR'S OWN AUTHOR IS a round when it matches a
#     recorded qa-reviewer dispatch (nonce, commit, posted after) — in a single-login
#     instance the fallback verifier posts under the account that opened the PR — and a
#     forged one with no record, a wrong nonce or an earlier date is not;
#   * every unreadable input refuses (exit 2), including a missing or non-running
#     `review-clearance.sh` — a sibling that fails every call would otherwise report every
#     PR as zero rounds, which reads as "dispatch another" forever.
#
# `gh` is replaced by a stub on PATH, so the matrix runs offline. `review-rounds.sh` puts
# its own replay shim in front of that stub, which is the point: the stub is the network,
# the shim is the snapshot, and the sibling under both is unmodified.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/plugin/scripts/review-rounds.sh"
FIXTURES="$REPO/tests/fixtures/reviewer"
CLEAN_BODY="$FIXTURES/clean-review.pr29.md"
REFUSAL_BODY="$FIXTURES/rate-limit-refusal.pr30.md"
SKIP_BODY="$FIXTURES/skip-notice.pr229.md"
ACK_BODY="$FIXTURES/ack-invocation.pr227.md"

# The two commits the recorded bodies name as the head they concern, and a third that
# neither mentions. The base SHA the two bodies also name (6fca618…) is deliberately NOT a
# commit of the fixture PR — a base is not something anybody reviewed.
CLEAN_HEAD="8f40f2ed565a31e141f5ae54a6935ad0810314c4"
REFUSAL_HEAD="88c106a8dd2b9ae14e001918022d4909e5357460"
THIRD="1f2e3d4c5b6a798877665544332211aabbccddee"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/review-rounds.XXXXXX")" || {
  echo "review-rounds.test: mktemp -d failed under TMPDIR=${TMPDIR:-/tmp} — create that directory first." >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0

command -v jq >/dev/null 2>&1 || { echo "jq is required to run this test"; exit 2; }
REAL_JQ="$(command -v jq)"
export FIX="$TMP/fix"
mkdir -p "$TMP/bin"

ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-62s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-62s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}

# --- the network -------------------------------------------------------------
# One stub for the four reads the pair makes: the PR record, the PR's commits, the review
# objects and the issue comments. `--jq` is honoured with the real jq, exactly as
# tests/review-clearance.lib.sh does it, so the filters under test are the real ones.
cat > "$TMP/bin/gh" <<STUB
#!/usr/bin/env bash
REAL_JQ="$REAL_JQ"
STUB
cat >> "$TMP/bin/gh" <<'STUB'
case "${1:-} ${2:-}" in
  "pr view")
    [ -f "$FIX/pr_broken" ] && { echo "could not resolve to a PullRequest" >&2; exit 1; }
    cat "$FIX/pr_json"; exit 0 ;;
esac
# THE FIFTH READ: review THREADS, which the sibling asks for over GraphQL because
# `isResolved` exists on no REST endpoint. Routed FIRST — `gh api graphql …` also matches
# the `api` arm below, which would answer it with the COMMITS list and make the sibling
# refuse every commit at exit 2. Default is no threads and no further page, so every case
# written before clause 9 existed keeps asking exactly the question it was written to ask.
if [ "${1:-} ${2:-}" = "api graphql" ]; then
  [ -f "$FIX/threads_json" ] || {
    printf '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}}\n'
    exit 0; }
  cat "$FIX/threads_json"; exit 0
fi
if [ "${1:-}" = "api" ]; then
  case "${2:-}" in
    */pulls/*/commits*)   src="$FIX/commits_json"; broken="$FIX/commits_broken" ;;
    */pulls/*/reviews*)   src="$FIX/reviews_json"; broken="$FIX/reviews_broken" ;;
    */issues/*/comments*) src="$FIX/comments_json"; broken="$FIX/comments_broken" ;;
    *) echo "stub: unhandled endpoint $2" >&2; exit 99 ;;
  esac
  [ -f "$broken" ] && { echo "gh: Bad gateway (HTTP 502)" >&2; exit 1; }
  filter=""; prev=""
  for a in "$@"; do
    [ "$prev" = "--jq" ] && { filter="$a"; break; }
    prev="$a"
  done
  if [ -n "$filter" ]; then "$REAL_JQ" -r "$filter" "$src"; else cat "$src"; fi
  exit 0
fi
echo "stub: unhandled gh $*" >&2; exit 99
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"

# --- fixture builders ---------------------------------------------------------
COMMITS=""; REVIEWS=""; COMMENTS=""

setup() { # a readable PR 7 in octo/demo, authored by "dev", with no artifacts
  rm -rf "$FIX" "$CAPS2/.loopd" "$DEF/.loopd"; mkdir -p "$FIX"
  COMMITS='[]'; REVIEWS='[]'; COMMENTS='[]'
  printf '%s\n' '{"url":"https://github.com/octo/demo/pull/7","number":7,
                  "headRefOid":"'"$CLEAN_HEAD"'","author":{"login":"dev"}}' \
    > "$FIX/pr_json"
}

comment_at() { # <login> <created_at> <body-file>
  COMMENTS="$("$REAL_JQ" --arg l "$1" --arg t "$2" --rawfile b "$3" \
              '. + [{user:{login:$l}, body:$b, created_at:$t}]' <<<"$COMMENTS")"
}

# The project-manager's qa-reviewer dispatch record at <sha>; prints the nonce.
mint_qa() { "$REPO/plugin/scripts/qa-dispatch.sh" mint --repo octo/demo --pr 7 --head "$2" --instance "$1"; }
LATER="2099-01-01T00:00:00Z"

commit() { COMMITS="$("$REAL_JQ" --arg s "$1" '. + [{sha:$s}]' <<<"$COMMITS")"; }

comment() { # <login> <body-file>
  COMMENTS="$("$REAL_JQ" --arg l "$1" --rawfile b "$2" \
              '. + [{user:{login:$l}, body:$b}]' <<<"$COMMENTS")"
}

review() { # <login> <state> <commit> <body-file>
  REVIEWS="$("$REAL_JQ" --arg l "$1" --arg s "$2" --arg c "$3" --rawfile b "$4" \
             '. + [{user:{login:$l}, state:$s, commit_id:$c, body:$b}]' <<<"$REVIEWS")"
}

body() { local f; f="$(mktemp "$TMP/body.XXXXXX")"; printf '%s\n' "$@" > "$f"; printf '%s' "$f"; }

commit_fixtures() {
  printf '%s\n' "$COMMITS"  > "$FIX/commits_json"
  printf '%s\n' "$REVIEWS"  > "$FIX/reviews_json"
  printf '%s\n' "$COMMENTS" > "$FIX/comments_json"
}

CAPS2="$TMP/caps2"; NOCFG="$TMP/nocfg"; DEF="$TMP/def"; mkdir -p "$CAPS2" "$NOCFG" "$DEF"
printf '{"coderabbitRounds": 2, "qaRounds": 2}\n' > "$CAPS2/instance.config.json"
printf '{}\n' > "$DEF/instance.config.json"

# run [coderabbit|qa] [instance] [extra...] — echoes "<exit> <stdout>".
run() {
  commit_fixtures
  local out rc for="${1:-coderabbit}" inst="${2:-$CAPS2}"
  shift 2 2>/dev/null || shift $#
  out="$("$SCRIPT" 7 --for "$for" --repo octo/demo --instance "$inst" "$@" 2>"$TMP/err")"; rc=$?
  printf '%s %s' "$rc" "${out:-<none>}"
}

# A well-formed okf-verdict trailer for <sha>, per SCHEMA.md; a third argument is the
# dispatch nonce a same-login verdict must carry.
verdict_body() { # <sha> [fenced|-] [nonce]
  if [ -n "${3:-}" ]; then
    body 'Verified.' '' '<!-- okf-verdict v1' "verdict: ${VERDICT:-pass}" "head_sha: $1" \
         'reviewer: qa-reviewer' 'lenses: correctness=done security=done repro=done' \
         'unverified_criteria: none' 'caveats: none' "dispatch: $3" '-->'
  elif [ "${2:-}" = "fenced" ]; then
    body 'Quoting the block this repo ships, in a fenced diff:' \
         '```' \
         '<!-- okf-verdict v1' \
         'verdict: pass' \
         "head_sha: $1" \
         'reviewer: qa-reviewer' \
         'lenses: correctness=done security=done repro=done' \
         'unverified_criteria: none' \
         'caveats: none' \
         '-->' \
         '```'
  else
    body 'Verified against the acceptance criteria; all three lenses ran.' \
         '' \
         '<!-- okf-verdict v1' \
         'verdict: pass' \
         "head_sha: $1" \
         'reviewer: qa-reviewer' \
         'lenses: correctness=done security=done repro=done' \
         'unverified_criteria: none' \
         'caveats: none' \
         '-->'
  fi
}

echo "== the boundary: 0 dispatches, 1 dispatches, 2 REFUSES =="

# 0 — nothing on the PR at all.
setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"
ok "0 rounds: an unreviewed PR counts 0 and dispatches" "$(run)" "0 0"

# 0 — a rate-limit REFUSAL, verbatim, on a PR whose commit list contains the very commit
# the refusal's own body names. Counting what artifacts MENTION would say 1 here.
setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"
comment "coderabbitai[bot]" "$REFUSAL_BODY"
ok "0 rounds: a recorded refusal is not a round, at the head it names" "$(run)" "0 0"

# 0 — the recorded SKIP NOTICE, which the sibling answers with its new exit 8. Listed
# beside its other refusals there and here: unlisted, 8 lands in the fatal `*` arm and this
# would be "2 <error>" — the round count unreadable and the cap unenforceable on every PR
# of a repo with auto reviews disabled, which is every PR of this one.
setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"
comment "coderabbitai[bot]" "$SKIP_BODY"
ok "0 rounds: a skip notice is a refusal, not a round (exit 8)" "$(run)" "0 0"

# 0 — AND THE REMEDY FOR AN 8 IS NOT A ROUND EITHER. `@coderabbitai review` leaves an
# acknowledgement, and a quota-closed window answers it with the rate-limit notice; both
# were on #230 and #232 at 2026-09-15T00:13Z with the count still 0. Asserted here against
# the recorded bodies rather than by re-running that measurement.
setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"
comment "coderabbitai[bot]" "$SKIP_BODY"
comment "coderabbitai[bot]" "$ACK_BODY"
comment "coderabbitai[bot]" "$REFUSAL_BODY"
ok "0 rounds: asking, and being rate limited, costs no round" "$(run)" "0 0"

# 1 — the recorded clean review of CLEAN_HEAD, with that same refusal still present.
setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"
comment "coderabbitai[bot]" "$REFUSAL_BODY"
comment "coderabbitai[bot]" "$CLEAN_BODY"
ok "1 round: a real review + a refusal of another commit counts 1" "$(run)" "0 1"

# 2 — two reviews the HOST itself pinned, against two different commits, with that same
# refusal still present. Two distinct commits verified ⇒ the cap is reached.
#
# BOTH ROUNDS ARE REVIEW OBJECTS, deliberately: the sibling consults a comment marker only
# for an account with no review object at all, so a route-C round here would be counted or
# not depending on the OTHER round's channel. The cap's own assertion must not turn on that.
setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"; commit "$THIRD"
comment "coderabbitai[bot]" "$REFUSAL_BODY"
review "coderabbitai[bot]" "COMMENTED" "$CLEAN_HEAD" \
  "$(body 'One nit on the helper.')"
review "coderabbitai[bot]" "CHANGES_REQUESTED" "$THIRD" \
  "$(body 'Two findings on the new guard; see the inline comments.')"
ok "2 rounds REFUSES — the cap, and the whole point of this file" "$(run)" "1 2"

# THE FLOOR, NAMED. The same two rounds where the newer one arrived as the vendor's edited
# summary comment count ONE, because that account has a review object and the sibling then
# decides from the structured channel alone. One low, one extra dispatch — the direction
# the header commits to, pinned here so it cannot drift to one HIGH unnoticed.
setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"; commit "$THIRD"
comment "coderabbitai[bot]" "$CLEAN_BODY"
review "coderabbitai[bot]" "CHANGES_REQUESTED" "$THIRD" \
  "$(body 'Two findings on the new guard; see the inline comments.')"
ok "a route-C round is invisible once that account has a review object" "$(run)" "0 1"

echo
echo "== what may not become a round =="

# One review, two artifacts. A single review run routinely leaves a summary comment AND a
# review object; counting artifacts would refuse the second dispatch after the first
# review. Rounds are distinct COMMITS.
setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"
comment "coderabbitai[bot]" "$CLEAN_BODY"
review "coderabbitai[bot]" "COMMENTED" "$CLEAN_HEAD" \
  "$(body 'No actionable comments; details in the summary above.')"
ok "two artifacts for ONE commit are one round, not two" "$(run)" "0 1"

# An empty COMMENTED object is what the host mints for any inline reply. The round it must
# not become a second of is a review object too, for the reason given at the cap above.
setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"; commit "$THIRD"
review "coderabbitai[bot]" "COMMENTED" "$CLEAN_HEAD" "$(body 'One nit on the helper.')"
review "coderabbitai[bot]" "COMMENTED" "$THIRD" "$(body '')"
ok "an empty COMMENTED review object is not a round" "$(run)" "0 1"

# A stale review of a commit that is no longer the head is still a round that HAPPENED.
setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"
comment "coderabbitai[bot]" "$CLEAN_BODY"
ok "a round at an older commit still counts (the head has moved on)" "$(run)" "0 1"

# THE FLOOR, PINNED IN BOTH DIRECTIONS. A round evidenced only by an issue comment is
# attributed through the commit its body names, so a force-push that orphans that commit
# loses it — the count reads one LOW. That is a stated limit, not an oversight: the REST
# timeline publishes no record of the orphaned commit (measured on ai-bridge#34), and the
# one workaround available — treating body-mentioned SHAs as candidates — would also admit
# the BASE commit that every review comment names in its `between <base> and <head>` line.
# The second case here is the one that makes that concrete: it is the recorded clean
# review, and if body-mentioned SHAs ever became candidates it would count TWO.
setup; commit "$REFUSAL_HEAD"   # CLEAN_HEAD force-pushed away; the comment survives
comment "coderabbitai[bot]" "$CLEAN_BODY"
ok "a comment-only round at an orphaned commit reads one LOW (stated floor)" "$(run)" "0 0"

setup; commit "$CLEAN_HEAD"
comment "coderabbitai[bot]" "$CLEAN_BODY"
ok "…and the base SHA that same body names is never a second round" "$(run)" "0 1"

echo
echo "== the fallback verifier, and its trailer =="

# The qa-reviewer posts under the account that opened the PR in a single-login instance.
# SCHEMA.md clause 8 makes that invisible to a CLEARANCE check, correctly; a round counter
# that inherited it would miss the rounds the cap is mostly about.
# Counted only through the dispatch record (SCHEMA.md clause 8): the trailer carries the
# nonce the project-manager minted at that commit, and was posted after the record.
setup; commit "$CLEAN_HEAD"; commit "$THIRD"
comment_at "dev" "$LATER" "$(verdict_body "$THIRD" - "$(mint_qa "$CAPS2" "$THIRD")")"
ok "an okf-verdict trailer from the PR author IS a qa round" "$(run qa)" "0 1"
ok "…and no coderabbit round" "$(run coderabbit)" "0 0"

# review-rounds.sh's author branch: qa-dispatch.sh check answers 1 for "no bundle" as for
# "no record", so an --instance with no bundle must not read as 0 QA rounds.
setup; commit "$CLEAN_HEAD"; commit "$THIRD"
comment_at "dev" "$LATER" "$(verdict_body "$THIRD" - "$(mint_qa "$CAPS2" "$THIRD")")"
ok "an author trailer with --instance resolving no bundle: exit 2, never 0 rounds" \
  "$(run qa "$NOCFG")" "2 <none>"
ok "…and it says why" "$(grep -c 'no bundle at' "$TMP/err")" 1

setup; commit "$CLEAN_HEAD"; commit "$THIRD"
comment_at "dev" "$LATER" "$(verdict_body "$THIRD" - 0123456789abcdef0123456789abcdef)"
ok "a forged author trailer, no dispatch record: NOT a qa round" "$(run qa)" "0 0"
mint_qa "$CAPS2" "$THIRD" >/dev/null
ok "…a record, but the trailer's nonce is wrong: NOT a qa round" "$(run qa)" "0 0"

setup; commit "$CLEAN_HEAD"; commit "$THIRD"
comment_at "dev" "2000-01-01T00:00:00Z" "$(verdict_body "$THIRD" - "$(mint_qa "$CAPS2" "$THIRD")")"
ok "an author trailer posted BEFORE the record: NOT a qa round" "$(run qa)" "0 0"

# Counted per reviewer now: an external round and a fallback verdict are one round EACH.
setup; commit "$CLEAN_HEAD"; commit "$THIRD"
comment "coderabbitai[bot]" "$CLEAN_BODY"
comment_at "dev" "$LATER" "$(verdict_body "$THIRD" - "$(mint_qa "$CAPS2" "$THIRD")")"
ok "external round + fallback verdict: 1 coderabbit round" "$(run coderabbit)" "0 1"
ok "…and 1 qa round" "$(run qa)" "0 1"

# The marker is in this repository's own diffs, and reviewers quote diffs. A quotation
# must not be able to spend somebody's rounds — the sibling parses the STRICT rendering,
# with fenced blocks removed, which is what stops this.
setup; commit "$CLEAN_HEAD"; commit "$THIRD"
comment "dev" "$(verdict_body "$THIRD" fenced)"
ok "a trailer quoted inside a fenced block is not a round" "$(run qa)" "0 0"

# A trailer naming a commit that is not on this PR pins nothing the host vouched for.
setup; commit "$CLEAN_HEAD"; commit "$THIRD"
comment "dev" "$(verdict_body "0000000000000000000000000000000000000000")"
ok "a trailer naming a commit not on the PR is not a round" "$(run qa)" "0 0"

echo
echo "== unknown never reads as 'go ahead' =="

setup; commit "$CLEAN_HEAD"; commit_fixtures; : > "$FIX/pr_broken"
out="$("$SCRIPT" 7 --for coderabbit --repo octo/demo --instance "$CAPS2" 2>/dev/null)"; rc=$?
ok "an unreadable PR refuses (exit 2)" "$rc" "2"

setup; commit "$CLEAN_HEAD"; commit_fixtures; : > "$FIX/commits_broken"
out="$("$SCRIPT" 7 --for coderabbit --repo octo/demo --instance "$CAPS2" 2>/dev/null)"; rc=$?
ok "an unreadable commit list refuses (exit 2)" "$rc" "2"

setup; commit "$CLEAN_HEAD"; commit_fixtures; : > "$FIX/comments_broken"
out="$("$SCRIPT" 7 --for coderabbit --repo octo/demo --instance "$CAPS2" 2>/dev/null)"; rc=$?
ok "an unreadable comment list refuses (exit 2)" "$rc" "2"

out="$("$SCRIPT" --for coderabbit 2>/dev/null)"; rc=$?
ok "no PR argument refuses (exit 2)" "$rc" "2"

# A sibling that is absent, and one that is present but does not run. Both would otherwise
# answer 'not a review' to every candidate — every PR zero rounds, the cap gone rather
# than failing.
ALONE="$TMP/alone"; mkdir -p "$ALONE"
for f in review-rounds.sh bundle-paths.sh resolve-config.sh resolve-review-config.sh; do
  cp "$REPO/plugin/scripts/$f" "$ALONE/$f" 2>/dev/null
done
setup; commit "$CLEAN_HEAD"; commit_fixtures
if [ -f "$ALONE/review-rounds.sh" ]; then
  out="$("$ALONE/review-rounds.sh" 7 --for qa --repo octo/demo --instance "$CAPS2" 2>"$TMP/err2")"; rc=$?
else rc="no-script"; fi
ok "a missing review-clearance.sh refuses (exit 2)" "$rc" "2"
ok "…for that reason, not an earlier one" "$(grep -c 'review-clearance.sh not found' "$TMP/err2")" "1"

printf '#!/usr/bin/env bash\nexit 1\n' > "$ALONE/review-clearance.sh"
chmod +x "$ALONE/review-clearance.sh"
if [ -f "$ALONE/review-rounds.sh" ]; then
  out="$("$ALONE/review-rounds.sh" 7 --for qa --repo octo/demo --instance "$CAPS2" 2>"$TMP/err2")"; rc=$?
else rc="no-script"; fi
ok "a review-clearance.sh that does not run refuses (exit 2)" "$rc" "2"

echo
echo "== the sibling's exit 6 is a ROUND, and this is the arm that would have been fatal =="
# ADDING AN EXIT CODE TO THE SIBLING IS A THREE-PART CHANGE AND THIS IS THE THIRD PART.
# `review-clearance.sh` answers 6 when a review DID complete at that commit and SCHEMA.md
# clause 9 then refused it — a reviewer-authored thread is still unresolved. Two things had
# to be got right here and both fail silently:
#
#   * 6 MUST BE ON THE LIST AT ALL. The `case` below it ends in a FATAL `*`, so an
#     unlisted code turns "there is an open thread" into "the number of rounds is unknown"
#     and refuses on every PR that has one.
#   * 6 MUST COUNT AS A ROUND, not be listed beside the refusals. A round happened; what is
#     outstanding is the implementer's reply. Counting it 0 reports "no review yet" for a
#     PR that has one, and this file's callers answer that by dispatching a verifier — the
#     deep-tier session the two-round cap exists to stop.
#
# Same fixture as the "1 round" case above, so the ONLY difference is the open thread.
threads() { # <isResolved>
  "$REAL_JQ" -n --argjson r "$1" \
    '{data:{repository:{pullRequest:{reviewThreads:{pageInfo:{hasNextPage:false},
       nodes:[{isResolved:$r, path:"a.sh", line:1,
               comments:{nodes:[{author:{login:"coderabbitai"},
                                 url:"https://example.invalid/t/1", body:"open"}]}}]}}}}}' \
    > "$FIX/threads_json"
}
setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"
comment "coderabbitai[bot]" "$REFUSAL_BODY"
comment "coderabbitai[bot]" "$CLEAN_BODY"
commit_fixtures; threads false
ok "a completed review with an UNRESOLVED thread still counts as 1 round" "$(run)" "0 1"
# The control: the identical fixture with the thread resolved counts the same 1. Without
# this the assertion above would also pass on a file that ignored thread state entirely.
setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"
comment "coderabbitai[bot]" "$REFUSAL_BODY"
comment "coderabbitai[bot]" "$CLEAN_BODY"
commit_fixtures; threads true
ok "...and the same fixture with it RESOLVED counts the same 1" "$(run)" "0 1"

echo
echo "== per-reviewer caps, at the defaults (no instance.config.json: 1 / 1) =="

setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"
comment "coderabbitai[bot]" "$CLEAN_BODY"
ok "one CodeRabbit round, no QA round: coderabbit reads 1, at its cap" "$(run coderabbit "$NOCFG")" "1 1"
ok "…and qa reads 0, under its cap" "$(run qa "$NOCFG")" "0 0"

setup; commit "$CLEAN_HEAD"; commit "$THIRD"
review "coderabbitai[bot]" "COMMENTED" "$THIRD" "$(body 'One nit on the helper.')"
comment_at "dev" "$LATER" "$(verdict_body "$THIRD" - "$(mint_qa "$DEF" "$THIRD")")"
ok "BOTH AT ONE COMMIT: CodeRabbit + a qa trailer at one commit = 1 coderabbit" "$(run coderabbit "$DEF")" "1 1"
ok "…and 1 qa" "$(run qa "$DEF")" "1 1"

# A vendor review that QUOTES the marker is still the vendor's round, never a QA one.
setup; commit "$CLEAN_HEAD"; commit "$THIRD"
review "coderabbitai[bot]" "COMMENTED" "$THIRD" \
  "$(body 'One nit: the new okf-verdict parser drops a trailing blank line.')"
ok "a CodeRabbit review quoting okf-verdict: 1 coderabbit round" "$(run coderabbit "$NOCFG")" "1 1"
ok "…and 0 qa rounds (the vendor login is never replayed as QA)" "$(run qa "$NOCFG")" "0 0"

ZERO="$TMP/zero"; mkdir -p "$ZERO"; printf '{"coderabbitRounds": 0}\n' > "$ZERO/instance.config.json"
setup; commit "$CLEAN_HEAD"
ok "coderabbitRounds 0: no rounds is already at the cap" "$(run coderabbit "$ZERO")" "1 0"
ok "…while qa keeps its default 1" "$(run qa "$ZERO")" "0 0"

setup; commit "$CLEAN_HEAD"; commit_fixtures
"$SCRIPT" 7 --repo octo/demo --instance "$NOCFG" >/dev/null 2>&1; rc=$?
ok "no --for refuses (exit 2), so an old caller fails loudly" "$rc" "2"
"$SCRIPT" 7 --for vendor --repo octo/demo --instance "$NOCFG" >/dev/null 2>&1; rc=$?
ok "an unknown --for refuses (exit 2)" "$rc" "2"
for bad in true '"1"' -1 1.0; do
  printf '{"coderabbitRounds": %s}\n' "$bad" > "$ZERO/instance.config.json"
  ok "coderabbitRounds $bad: unreadable config refuses (exit 2)" "$(run coderabbit "$ZERO")" "2 <none>"
done

echo
echo "== --last: that reviewer's last reviewed commit, in the host's commit order =="
# THIRD sorts BEFORE CLEAN_HEAD, so a sorted candidate list would answer CLEAN_HEAD here.
setup; commit "$CLEAN_HEAD"; commit "$REFUSAL_HEAD"; commit "$THIRD"
review "coderabbitai[bot]" "COMMENTED" "$CLEAN_HEAD" "$(body 'One nit on the helper.')"
review "coderabbitai[bot]" "CHANGES_REQUESTED" "$THIRD" "$(body 'Two findings on the new guard.')"
comment_at "dev" "$LATER" "$(verdict_body "$CLEAN_HEAD" - "$(mint_qa "$CAPS2" "$CLEAN_HEAD")")"
ok "--for coderabbit --last prints the newest reviewed commit" "$(run coderabbit "$CAPS2" --last)" "1 $THIRD"
ok "--for qa --last prints the trailer's commit" "$(run qa "$CAPS2" --last)" "0 $CLEAN_HEAD"
ok "--for qa --verdicts prints <sha> <verdict>" "$(run qa "$CAPS2" --verdicts)" "0 $CLEAN_HEAD pass"
ok "--commits prints every counted commit, oldest first" \
   "$(run coderabbit "$CAPS2" --commits | tr '\n' ' ')" "1 $CLEAN_HEAD $THIRD"
setup; commit "$CLEAN_HEAD"
comment "coderabbitai[bot]" "$REFUSAL_BODY"
ok "--last with no round prints nothing (the refusal's named SHA is not one)" "$(run coderabbit "$CAPS2" --last)" "0 <none>"

echo
echo "== the wiring, so refusing is mechanical rather than remembered =="

# The cap is prose in CONVENTIONS.md and in two agent documents. What this pins is that
# the two dispatch paths NAME the script: an agent that is merely told a rule follows it
# when it remembers to, which is the failure this whole task exists to close.
has() { grep -q "review-rounds.sh" "$1" && echo 0 || echo 1; }
ok "CONVENTIONS.md names the script"  "$(has "$REPO/plugin/seed/CONVENTIONS.md")" "0"
ok "qa-reviewer.md names the script"  "$(has "$REPO/plugin/agents/qa-reviewer.md")" "0"
ok "the tick's step 4 names it"       "$(has "$REPO/plugin/tick-steps/step-4-advance.md")" "0"
# Every caller passes --for: a call line naming the script without it is an old caller.
ok "every review-rounds.sh call passes --for" \
   "$(cd "$REPO" && git grep -hE 'review-rounds\.sh"? +(<pr>|"\$pr_number")' -- plugin plugin-yolo docs | grep -vc -- '--for' | tr -d ' ')" "0"

# The cap is bundle config, never a flag: a flag is how a hard cap becomes a per-call
# default. If someone adds one, this fails and they have to argue for it in review. Comment
# lines are excluded — the script's header discusses the flag it deliberately does not have,
# and a scanner that could not tell prose from code would forbid saying so.
ok "the cap is not configurable from the command line" \
   "$(grep -qE -- '--cap' <<<"$(grep -vE '^[[:space:]]*#' "$SCRIPT")" && echo 1 || echo 0)" "0"
ok "the retired mergeAtReviewCap is gone from the header" \
   "$(grep -c 'mergeAtReviewCap' "$SCRIPT")" "0"
ok "no hardcoded CAP=<n> is left" "$(grep -cE '^CAP=[0-9]' "$SCRIPT")" "0"
ok "…the cap comes from resolve-review-config.sh" "$(grep -c 'resolve-review-config.sh"' "$SCRIPT")" "1"


# A ROUND COUNT IS A QUESTION ABOUT THE PAST, so the sibling's mergeability check is
# suppressed here. The guard is the FIXTURE above, which reports no `mergeable` at all:
# drop `--no-merge-check` from either call site and the sibling answers exit 2 (unknown
# state) for every candidate, which is its fatal `*` arm — so every counting case in this
# file goes red rather than one assertion. This pins the call sites as well, because the
# reason is not visible from a passing count.
ok "both call sites suppress the sibling's merge check" \
   "$(grep -vE '^[[:space:]]*#' "$SCRIPT" | grep -c -- '--no-merge-check')" "2"
ok "…and the fixture PR reports no mergeability, so it is the guard" \
   "$(grep -c 'mergeable' "$FIX/pr_json")" "0"

echo
echo "== a configured reviewers login: --for coderabbit counts it alone, --for qa drops it =="
CFG="$TMP/cfg"; mkdir -p "$CFG"
printf '{"coderabbitRounds": 2, "qaRounds": 2, "reviewers": {"octo/demo": {"login": "example-user-007", "trigger": "@example-user-007 review"}}}\n' > "$CFG/instance.config.json"
both() { # a CodeRabbit round at THIRD, the configured login's review quoting a verdict at CLEAN_HEAD
  setup; commit "$THIRD"; commit "$CLEAN_HEAD"
  review "coderabbitai[bot]" "COMMENTED" "$THIRD" "$(body 'Two findings.')"
  review "example-user-007" "COMMENTED" "$CLEAN_HEAD" "$(verdict_body "$CLEAN_HEAD")"
}
both
ok "--for coderabbit counts the configured login's round only" "$(run coderabbit "$CFG")" "0 1"
ok "…--last is the commit it reviewed" "$(run coderabbit "$CFG" --last)" "0 $CLEAN_HEAD"
ok "--for qa: its quoted okf-verdict adds no QA round" "$(run qa "$CFG")" "0 0"
both
ok "guard: no entry, --for coderabbit counts the table vendor" "$(run coderabbit "$CAPS2")" "0 1"
ok "guard: no entry, the same login's trailer is a QA round" "$(run qa "$CAPS2")" "0 1"
printf '{"reviewers": {"octo/demo": {"login": "a b"}}}\n' > "$TMP/bad.json"; mkdir -p "$TMP/bad"; mv "$TMP/bad.json" "$TMP/bad/instance.config.json"
both
ok "a malformed entry refuses (exit 2), never counts every vendor" "$(run coderabbit "$TMP/bad" | cut -d' ' -f1)" 2

echo
echo "== --cache: a closed PR's count is frozen, an open PR's is read every time =="
C="$TMP/cache"; mkdir -p "$C"
setup; commit "$CLEAN_HEAD"; commit "$THIRD"
review "coderabbitai[bot]" "COMMENTED" "$CLEAN_HEAD" "$(body 'One nit on the helper.')"
review "coderabbitai[bot]" "CHANGES_REQUESTED" "$THIRD" "$(body 'Two findings.')"
ok "an open PR is counted" "$(run coderabbit "$CAPS2" --cache "$C")" "1 2"
ok "…and nothing is stored" "$([ -e "$C/octo__demo__7.json" ] && echo stored || echo none)" none
jq '. + {state: "CLOSED"}' "$FIX/pr_json" > "$FIX/pr_json.c"; cp "$FIX/pr_json.c" "$FIX/pr_json"
ok "a closed, unmerged PR is counted" "$(run coderabbit "$CAPS2" --cache "$C")" "1 2"
ok "…and nothing is stored (it can be reopened)" "$([ -e "$C/octo__demo__7.json" ] && echo stored || echo none)" none
jq '. + {state: "MERGED"}' "$FIX/pr_json" > "$FIX/pr_json.m" && mv "$FIX/pr_json.m" "$FIX/pr_json"
ok "a merged PR is counted" "$(run coderabbit "$CAPS2" --cache "$C")" "1 2"
ok "…and stored with its provenance" "$(jq -c '[.rounds, .rounds_state]' "$C/octo__demo__7.json")" '[{"coderabbit":2},"MERGED"]'
touch "$FIX/pr_broken" "$FIX/commits_broken"
printf '{"rounds":{"coderabbit":0}}\n' > "$C/octo__demo__8.json"
ok "an entry without merged provenance is never trusted" "$("$SCRIPT" 8 --for coderabbit --repo octo/demo --instance "$CAPS2" --cache "$C" >/dev/null 2>&1; echo $?)" 2
ok "a cached PR answers with no gh read" "$(run coderabbit "$CAPS2" --cache "$C")" "1 2"
ok "…under the default cap too" "$(run coderabbit "$DEF" --cache "$C")" "1 2"
ok "--last never reads the cache" "$(run coderabbit "$CAPS2" --cache "$C" --last | cut -d' ' -f1)" 2
ok "--cache on a missing directory is usage" "$(run coderabbit "$CAPS2" --cache "$TMP/nodir" | cut -d' ' -f1)" 2

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
