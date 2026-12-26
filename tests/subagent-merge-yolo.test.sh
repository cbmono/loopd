#!/usr/bin/env bash
#
# subagent-merge-yolo.test.sh — the one merge `AUTONOMY.md` delegates, the ways it is
# still refused, when an external review stands in for the checker table, and the merge after the last round: `plugin/hooks/deny-destructive.sh` rule `subagent_merge`, the policy
# it defers to in `plugin/scripts/merge-permit.sh`, and the clearance record
# `plugin/scripts/clearance-receipt.sh` writes and reads.
#
# EVERY CASE ASSERTS THE HOOK'S MACHINE-READABLE DECISION, NEVER ITS PROSE. The hook's own
# exit status is 0 by design — a refusal is JSON on stdout (see its header) — so the
# decision field IS the code here, and `verdict()` maps it to `allow` / `deny:<rule>` and
# to `bad:…` for anything it cannot classify, so an unrecognised answer can never read as
# a pass.
#
# NOTHING HERE MERGES ANYTHING. The hook is a pure function from a PreToolUse payload to a
# decision plus one host read (merge-permit.sh step 7), served by the ONE `gh` stub below for
# the whole file, which logs every call; fixtures are a bundle and a repo under `mktemp -d`,
# and the review reads of loopd#870, #871 and #875 recorded in tests/fixtures/required-verdict/.
#
# ok() compares actual to expected, in that argument order — this directory's convention.
# Reasoning: ai-bridge-v3/task-044.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="$REPO/plugin/hooks/deny-destructive.sh"
RECEIPT="$REPO/plugin/scripts/clearance-receipt.sh"
PERMIT="$REPO/plugin/scripts/merge-permit.sh"
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$REPO/plugin/scripts/bundle-paths.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/mergeyolo.XXXXXX")" || {
  echo "subagent-merge-yolo.test: mktemp -d failed under TMPDIR=${TMPDIR:-/tmp}" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT
GHF="$TMP/ghf"; mkdir -p "$GHF/bin" "$GHF/data"
{ printf '#!/usr/bin/env bash\nGHF=%q\n' "$GHF"; cat <<'STUB'
printf '%s\n' "$*" >> "$GHF/calls"
case "$(cat "$GHF/mode" 2>/dev/null)" in fail) exit 1 ;; auth) exit 4 ;; hang) exec sleep 30 ;; esac
p="${2-}"; p="${p#repos/cbmono/loopd/pulls/}"
[ "${1-}" = api ] && [ "$p" != "${2-}" ] || { echo "stub: unhandled gh $*" >&2; exit 99; }
case "$p:$*" in
  [0-9]*/reviews\?per_page=100:*--paginate*) f="$GHF/data/${p%%/*}.reviews.json" ;;
  *[!0-9]*:*) echo "stub: unhandled gh $*" >&2; exit 99 ;;
  *) f="$GHF/data/$p.pull.json" ;;
esac
cat "$f"
STUB
} > "$GHF/bin/gh"; chmod +x "$GHF/bin/gh"
export PATH="$GHF/bin:$PATH"

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not installed (the hook requires it)"; exit 0; }
[ -x "$PERMIT" ] && [ -x "$RECEIPT" ] || {
  echo "subagent-merge-yolo.test: merge-permit.sh / clearance-receipt.sh missing or not executable" >&2
  exit 2; }

res() { (cd "$1" 2>/dev/null && pwd -P); }
SHA="a30826d9c0ffee1234567890abcdef0123456789"
OTHER_SHA="cb20f95c11112222333344445555666677778888"
NWO="cbmono/ai-bridge"   # paired with the receipt filename asserted below; a fixture value, not prose
NWO2="example-user-007/widgets"   # a second repo the cwd's origin is NOT, so a URL case can be red
# shellcheck source=tools/plugin-name.sh
. "$REPO/tests/tools/plugin-name.sh"
PM="$PN:project-manager"   # the tick's agent_type, namespaced exactly as Claude Code sends it

# ------------------------------------------------------------------------------ fixtures
# A bundle (the instance root the hook reads from CLAUDE_PROJECT_DIR) and a product-repo
# worktree (the agent's cwd, whose `origin` is what resolves the PR's repository).
mkdir -p "$TMP/home" "$TMP/bundle" "$TMP/work/repo"
FIXHOME="$(res "$TMP/home")"
# resolve-autonomy.sh prefers CLAUDE_CONFIG_DIR over HOME, so a caller's real registry
# would leak in and decide row (e).
export CLAUDE_CONFIG_DIR="$FIXHOME/.claude"
BUNDLE="$(res "$TMP/bundle")"
GITREPO="$(res "$TMP/work/repo")"
printf '{}\n' > "$BUNDLE/instance.config.json"
git -C "$GITREPO" init -q >/dev/null 2>&1
git -C "$GITREPO" symbolic-ref HEAD refs/heads/main
git -C "$GITREPO" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init
git -C "$GITREPO" remote add origin "https://github.com/$NWO.git"

project() { # <slug> <autonomy> <pr-number>
  mkdir -p "$BUNDLE/projects/$1/tasks"
  cat > "$BUNDLE/projects/$1/project.md" <<EOF
---
type: Project
title: "$1"
autonomy: $2
---
EOF
  cat > "$BUNDLE/projects/$1/tasks/task-001.md" <<EOF
---
type: Task
title: "a task"
status: in-review
pr: [ https://github.com/$NWO/pull/$3 ]
---
EOF
}

# The capability file, at the bundle root — resolve-autonomy.sh's "root wins outright"
# branch, so no companion plugin has to be installed for this harness to be about the rule.
autonomy_on() {
  cat > "$BUNDLE/AUTONOMY.md" <<'MD'
# Mode: `yolo`
It delegates both gates.
## Merge under `yolo`
`gh pr merge --squash --match-head-commit <verified-sha> <pr>`
MD
}
autonomy_off() { rm -f "$BUNDLE/AUTONOMY.md"; }

CRIT=0
crit_of() { # <script> — pr-body's line carries $CRIT ✗, required-checks' the $RREV logins (- none)
  case "$1" in pr-body-clearance.sh) [ -z "$CRIT" ] || printf -- '--criteria %s' "$CRIT" ;;
    required-checks.sh) printf -- '--required-reviewers %s --rcfg %s' "${RREV:--}" "$(rsum)" ;; esac; }
rsum() { "$RECEIPT" rcfg --bundle "$BUNDLE" --repo o/r --pr 1 --head 0000000000000000000000000000000000000000; }
record_all() { # <pr> <sha> [script...] — default: all four; pr-body's line carries $CRIT ✗ (empty: none)
  local pr="$1" sha="$2"; shift 2
  local list="$*" s
  [ -n "$list" ] || list="review-clearance.sh required-checks.sh pr-body-clearance.sh pr-verdict-clearance.sh"
  for s in $list; do
    "$RECEIPT" record "$s" $(crit_of "$s") --bundle "$BUNDLE" --repo "$NWO" --pr "$pr" --head "$sha" || return 1
  done
  hold_rec "$pr" "$sha"
}
forget() { rm -rf "${BUNDLE:?}/$AB_RECEIPTS"; }
HOLD="$REPO/plugin/scripts/merge-hold.sh"
hold_rec() { # <pr> <sha> [<nwo>] — the lines the tick's `merge-hold.sh check --record` and `dependent-prs.sh check --record` write
  local t
  "$RECEIPT" record dependent-prs.sh --dependents clear --bundle "$BUNDLE" --repo "${3:-$NWO}" --pr "$1" --head "$2"
  t="$(grep -lE "^pr:.*/${3:-$NWO}/pull/$1( |\])" "$BUNDLE"/projects/*/tasks/*.md 2>/dev/null)"
  t="${t%%$'\n'*}"; [ -n "$t" ] || return 0
  "$HOLD" check "$t" --head "$2" --instance "$BUNDLE" --record --repo "${3:-$NWO}" --pr "$1" >/dev/null 2>&1
  return 0
}

# -------------------------------------------------------------------------------- probes
payload() { # <cwd> <command> <agent_type>
  jq -n --arg d "$1" --arg c "$2" --arg t "$3" '{
    session_id: "sess-1", transcript_path: "/tmp/t.jsonl", cwd: $d,
    permission_mode: "bypassPermissions", hook_event_name: "PreToolUse",
    tool_name: "Bash", tool_use_id: "tu-1", tool_input: { command: $c }
  } + (if $t == "" then {} else { agent_id: "agent-xyz", agent_type: $t } end)'
}

verdict() { # <command> <agent_type> -> "allow" | "deny:<rule>" | "bad:<decision>"
  local out dec rule
  out="$(payload "$GITREPO" "$1" "${2:-}" \
         | HOME="$FIXHOME" CLAUDE_PROJECT_DIR="$BUNDLE" bash "$HOOK" 2>/dev/null)"
  [ -n "$out" ] || { printf 'allow'; return 0; }
  dec="$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecision // "none"' 2>/dev/null)"
  [ "$dec" = deny ] || { printf 'bad:%s' "$dec"; return 0; }
  rule="$(head -1 <<<"$(printf '%s' "$out" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null \
          | sed -n 's/.*rule `\([a-z0-9_]*\)`.*/\1/p')")"
  printf 'deny:%s' "${rule:-UNNAMED}"
}

MERGE="gh pr merge --squash --match-head-commit $SHA 226"

echo "== (a) delegating mode + the four-precondition record at the SAME head ⇒ ALLOWED =="
autonomy_on
project yolo-proj yolo 226
forget; record_all 226 "$SHA"
ok "the tick's own merge command is permitted" "$(verdict "$MERGE" "$PM")" "allow"
# Non-vacuity for the whole file: the permit is the NARROW shape and nothing near it.
ok "…without --match-head-commit it is refused" \
   "$(verdict 'gh pr merge --squash 226' "$PM")" "deny:subagent_merge"
ok "…with --merge instead of --squash"          \
   "$(verdict "gh pr merge --merge --match-head-commit $SHA 226" "$PM")" "deny:subagent_merge"
ok "…a bare gh pr merge"                        "$(verdict 'gh pr merge 226' "$PM")" "deny:subagent_merge"
ok "…and hidden behind an earlier stage it is still read" \
   "$(verdict "gh pr view 226 && $MERGE" "$PM")" "allow"
# The review verbs an agent MUST keep, at the same fixture state.
ok "gh pr create is untouched"        "$(verdict 'gh pr create --fill' software-engineer)" "allow"
ok "gh pr review --request-changes is untouched" \
   "$(verdict 'gh pr review --request-changes -b "needs work" 226' software-engineer)" "allow"

echo
echo "== (b) a gated project is still refused, and the human is still named the merger =="
project gated-proj gated 227
forget; record_all 227 "$SHA"
ok "gated ⇒ refused" "$(verdict "gh pr merge --squash --match-head-commit $SHA 227" "$PM")" "deny:subagent_merge"
REASON="$(payload "$GITREPO" "gh pr merge --squash --match-head-commit $SHA 227" "$PM" \
          | HOME="$FIXHOME" CLAUDE_PROJECT_DIR="$BUNDLE" bash "$HOOK" 2>/dev/null \
          | jq -r '.hookSpecificOutput.permissionDecisionReason // ""')"
ok "…and the refusal names the human as the merger" \
   "$(grep -qF "merge is the human's under \`gated\`" <<<"$REASON" && echo yes || echo no)" yes

echo
echo "== (c) delegating mode, NO receipt ⇒ refused =="
forget
ok "no clearance record ⇒ refused" "$(verdict "$MERGE" "$PM")" "deny:subagent_merge"
echo "== …and a bare review receipt is not a merge permit (g) =="
record_all 226 "$SHA" review-clearance.sh
ok "review-clearance.sh alone ⇒ refused" "$(verdict "$MERGE" "$PM")" "deny:subagent_merge"
record_all 226 "$SHA" required-checks.sh pr-body-clearance.sh
ok "…three of the four ⇒ still refused"  "$(verdict "$MERGE" "$PM")" "deny:subagent_merge"
record_all 226 "$SHA" pr-verdict-clearance.sh
ok "…and the fourth is what permits it"  "$(verdict "$MERGE" "$PM")" "allow"
echo "== …and the role is the tick's, never the worker's (g) =="
ok "a software-engineer with the full record ⇒ refused" \
   "$(verdict "$MERGE" software-engineer)" "deny:subagent_merge"
ok "a qa-reviewer with the full record ⇒ refused" \
   "$(verdict "$MERGE" qa-reviewer)" "deny:subagent_merge"

echo
echo "== (d) the receipt's head must equal --match-head-commit =="
forget; record_all 226 "$OTHER_SHA"
ok "a record at an earlier head ⇒ refused" "$(verdict "$MERGE" "$PM")" "deny:subagent_merge"
ok "…and the merge at THAT head is permitted" \
   "$(verdict "gh pr merge --squash --match-head-commit $OTHER_SHA 226" "$PM")" "allow"
# The file is keyed by head AND says so inside: a rename must not turn one into the other.
mv "$BUNDLE/$AB_RECEIPTS/cbmono-ai-bridge__pr226__$OTHER_SHA" \
   "$BUNDLE/$AB_RECEIPTS/cbmono-ai-bridge__pr226__$SHA" 2>/dev/null
ok "…and a renamed record still names the head it was earned at" \
   "$(verdict "$MERGE" "$PM")" "deny:subagent_merge"

echo
echo "== (e) no AUTONOMY.md ⇒ refused (the companion is not installed) =="
forget; record_all 226 "$SHA"; autonomy_off
ok "capability file absent ⇒ refused" "$(verdict "$MERGE" "$PM")" "deny:subagent_merge"
autonomy_on
ok "…and restoring it is the only thing that changed" "$(verdict "$MERGE" "$PM")" "allow"

echo
echo "== (f) two tasks in differently-moded projects naming the same PR ⇒ refused =="
project gated-twin gated 226
ok "ambiguous PR → project mapping ⇒ refused" "$(verdict "$MERGE" "$PM")" "deny:subagent_merge"
rm -rf "$BUNDLE/projects/gated-twin"
ok "…and it is the ambiguity, not the second project" "$(verdict "$MERGE" "$PM")" "allow"
# A task that merely MENTIONS a PR in its prose owns nothing — only the `pr:` field counts.
mkdir -p "$BUNDLE/projects/gated-twin/tasks"
printf -- '---\ntype: Project\nautonomy: gated\n---\n' > "$BUNDLE/projects/gated-twin/project.md"
printf -- '---\ntype: Task\npr: [ ]\n---\n\n# Context\n\nhttps://github.com/%s/pull/226 merged by hand.\n' \
  "$NWO" > "$BUNDLE/projects/gated-twin/tasks/task-001.md"
ok "…a prose mention is not ownership" "$(verdict "$MERGE" "$PM")" "allow"
rm -rf "$BUNDLE/projects/gated-twin"

echo
echo "== (h) the REST merge endpoint is refused under a delegating mode too =="
ok "gh api PUT pulls/N/merge ⇒ refused" \
   "$(verdict "gh api --method PUT /repos/$NWO/pulls/226/merge -f sha=$SHA" "$PM")" "deny:subagent_merge"
ok "…and from a subagent"                \
   "$(verdict "gh api --method PUT /repos/$NWO/pulls/226/merge" software-engineer)" "deny:subagent_merge"
ok "gh api reading the PR is untouched"  \
   "$(verdict "gh api /repos/$NWO/pulls/226" "$PM")" "allow"

echo
echo "== (i) the role is the namespaced tick, matched exactly =="
ok "the bare project-manager ⇒ refused (a user-level agent of that name is not the tick)" \
   "$(verdict "$MERGE" project-manager)" "deny:subagent_merge"
for r in "evil:project-manager" "$PN:$PN:project-manager" " $PM" "$PM " "$PN: project-manager" \
         "$PN:software-engineer" "$PN:qa-reviewer" "$PN:project-manager-x" "$PN:Project-Manager"; do
  ok "…'$r' ⇒ refused" "$(verdict "$MERGE" "$r")" "deny:subagent_merge"
done
ok "merge-permit.sh itself: --role $PM ⇒ 0" \
   "$("$PERMIT" --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$SHA" --role "$PM" >/dev/null 2>&1; echo $?)" 0
ok "…--role project-manager ⇒ 1" \
   "$("$PERMIT" --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$SHA" --role project-manager >/dev/null 2>&1; echo $?)" 1

echo
echo "== (j) a PR URL names its own repo; a bare number still takes --repo or the cwd =="
# The cwd's origin is $NWO; this PR lives in $NWO2, so the cwd fallback can never permit it.
mkdir -p "$BUNDLE/projects/url-proj/tasks"
printf -- '---\ntype: Project\ntitle: "url-proj"\nautonomy: yolo\n---\n' > "$BUNDLE/projects/url-proj/project.md"
printf -- '---\ntype: Task\ntitle: "a task"\nstatus: in-review\npr: [ https://github.com/%s/pull/321 ]\n---\n' \
  "$NWO2" > "$BUNDLE/projects/url-proj/tasks/task-001.md"
record_nwo2() { # <sha>
  local s
  for s in review-clearance.sh required-checks.sh pr-body-clearance.sh pr-verdict-clearance.sh; do
    "$RECEIPT" record "$s" $(crit_of "$s") --bundle "$BUNDLE" --repo "$NWO2" --pr 321 --head "$1" || return 1
  done
  hold_rec 321 "$1" "$NWO2"
}
URL="https://github.com/$NWO2/pull/321"
UMERGE="gh pr merge --squash --match-head-commit $SHA"
record_nwo2 "$SHA"
ok "a URL operand resolves to the URL's repo, not the cwd's" "$(verdict "$UMERGE $URL" "$PM")" "allow"
ok "…with --repo agreeing"                  "$(verdict "$UMERGE --repo $NWO2 $URL" "$PM")" "allow"
ok "…with --repo disagreeing ⇒ refused"     "$(verdict "$UMERGE --repo $NWO $URL" "$PM")" "deny:subagent_merge"
ok "…with -R disagreeing ⇒ refused"         "$(verdict "$UMERGE -R $NWO $URL" "$PM")" "deny:subagent_merge"
ok "a bare number with --repo takes --repo" "$(verdict "$UMERGE --repo $NWO2 321" "$PM")" "allow"
ok "…and without it, the cwd's origin"      "$(verdict "$UMERGE 321" "$PM")" "deny:subagent_merge"
ok "…which is what clears #226 by number"   "$(verdict "$MERGE" "$PM")" "allow"
# #226 is owned and cleared in $NWO; a URL naming #226 in ANOTHER repo merges that other PR.
ok "a URL to an uncleared repo's #226 is not cleared by \$NWO's #226" \
   "$(verdict "$UMERGE https://github.com/$NWO2/pull/226" "$PM")" "deny:subagent_merge"
for u in "https://example.com/$NWO/pull/226" "http://github.com/$NWO/pull/226" \
         "https://www.github.com/$NWO/pull/226" "github.com/$NWO/pull/226" "$NWO/226" "x/226" \
         "https://github.com/$NWO/pull/226/files" "https://github.com/$NWO/pull/226/" \
         "https://github.com/$NWO/issues/226" "https://github.com/../$NWO/pull/226"; do
  ok "…operand '$u' ⇒ refused" "$(verdict "$UMERGE $u" "$PM")" "deny:subagent_merge"
done
ok "a URL, the wrong role ⇒ refused"        "$(verdict "$UMERGE $URL" "$PN:software-engineer")" "deny:subagent_merge"
ok "a URL, a record at another head ⇒ refused" \
   "$(verdict "gh pr merge --squash --match-head-commit $OTHER_SHA $URL" "$PM")" "deny:subagent_merge"
forget; record_all 226 "$SHA"
ok "a URL, no record ⇒ refused"             "$(verdict "$UMERGE $URL" "$PM")" "deny:subagent_merge"
rm -rf "$BUNDLE/projects/url-proj"

echo
echo "== the check is not subagent-only: the MAIN thread carries no agent_id =="
# task-035's headless tick runs the project-manager in the main thread. A rule keyed on
# `agent_id` would never fire there — no mode check, no receipt, no SHA pin.
ok "main thread, no record ⇒ refused" "$(forget; verdict "$MERGE" '')" "deny:subagent_merge"
record_all 226 "$SHA"
ok "main thread, full record, no role ⇒ still refused" "$(verdict "$MERGE" '')" "deny:subagent_merge"
ok "…while the same command from the tick is permitted" "$(verdict "$MERGE" "$PM")" "allow"
# The approval half stays agent-scoped: an approval is the human's to give in their session.
ok "the human's own session may still approve" "$(verdict 'gh pr review --approve 226' '')" "allow"
ok "…and a dispatched agent may not"           "$(verdict 'gh pr review --approve 226' software-engineer)" "deny:subagent_merge"

echo
echo "== the autonomy field is read from the BUNDLE, never from the target repo =="
# The same yolo project document, planted in the repo the merge is being run from.
mkdir -p "$GITREPO/projects/yolo-proj/tasks"
cp "$BUNDLE/projects/yolo-proj/project.md" "$GITREPO/projects/yolo-proj/project.md"
cp "$BUNDLE/projects/yolo-proj/tasks/task-001.md" "$GITREPO/projects/yolo-proj/tasks/task-001.md"
cp "$BUNDLE/AUTONOMY.md" "$GITREPO/AUTONOMY.md"
printf '{}\n' > "$GITREPO/instance.config.json"
sed -i.bak 's/^autonomy: yolo$/autonomy: gated/' "$BUNDLE/projects/yolo-proj/project.md"
ok "a PR cannot raise its own project's autonomy from the target repo" \
   "$(verdict "$MERGE" "$PM")" "deny:subagent_merge"
sed -i.bak 's/^autonomy: gated$/autonomy: yolo/' "$BUNDLE/projects/yolo-proj/project.md"
ok "…and the bundle's own value is what decides" "$(verdict "$MERGE" "$PM")" "allow"
rm -f "$GITREPO/instance.config.json" "$GITREPO/AUTONOMY.md"

echo
echo "== a live role session or a hand-off open at the head holds the yolo merge (precondition 6) =="
YT="$BUNDLE/projects/yolo-proj/tasks/task-001.md"; YSID=22222222-3333-4444-5555-666666666666
YL="$BUNDLE/$AB_SESSIONS_SAVED"; mkdir -p "$(dirname "$YL")"
ylisting() { printf '[{"sessionId":"%s","state":"%s","pid":%s}]\n' "$YSID" "$1" "$$" > "$YL"
             "$HOLD" marks "$BUNDLE" > "$(dirname "$YL")/marks"; }
hold_line() { awk '$2 == "merge-hold.sh" { print $1 }' "$BUNDLE/$AB_RECEIPTS/cbmono-ai-bridge__pr226__$SHA"; }
reason() { "$PERMIT" --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$SHA" --role "$PM" 2>&1; }
project yolo-proj yolo 226
sed -i.bak "s/^status: in-review$/status: in-review\nsession: $YSID/" "$YT"
forget; ylisting done; record_all 226 "$SHA"
ok "guard: the session done, no hand-off ⇒ a clear line, and the merge is permitted" "$(hold_line)/$(verdict "$MERGE" "$PM")" clear/allow
sed -i.bak '/ merge-hold.sh /d' "$BUNDLE/$AB_RECEIPTS/cbmono-ai-bridge__pr226__$SHA"
ok "no merge-hold.sh line ⇒ refused" "$(verdict "$MERGE" "$PM")" "deny:subagent_merge"
ok "…naming the missing line" "$(reason | grep -c 'no merge-hold.sh line')" 1
for st in working blocked; do
  ylisting "$st"; record_all 226 "$SHA"
  ok "session $st ⇒ a live line, and refused" "$(hold_line)/$(verdict "$MERGE" "$PM")" "live/deny:subagent_merge"
done
rm -f "$YL"; record_all 226 "$SHA"
ok "no saved listing ⇒ an unknown line, and refused" "$(hold_line)/$(verdict "$MERGE" "$PM")" "unknown/deny:subagent_merge"
ylisting done
printf '\n# Notes\n\n* 2026-11-20T10:00:00Z needs handed off %s · hand-off 22222222-aaaabbbb · Q1 · session stopped by the tick · heads %s\n' "$YSID" "$SHA" >> "$YT"
sed -i.bak "s/^session: $YSID$/session: $YSID\nopen_questions: [ \"Q1: do: finish the agent's hand-off 22222222-aaaabbbb — its jobs are in AWAITING.md\" ]/" "$YT"
record_all 226 "$SHA"
ok "a hand-off open at the head ⇒ a hand-off line, and refused" "$(hold_line)/$(verdict "$MERGE" "$PM")" "hand-off/deny:subagent_merge"
sed -i.bak "s/^\* \(.*· heads \)$SHA$/* \1$OTHER_SHA/" "$YT"; record_all 226 "$SHA"
ok "…from an earlier head ⇒ clear, and permitted" "$(hold_line)/$(verdict "$MERGE" "$PM")" "clear/allow"
sed -i.bak 's/^\(clear merge-hold.sh \)[^ ]*/\12000-01-01T00:00:00Z/' "$BUNDLE/$AB_RECEIPTS/cbmono-ai-bridge__pr226__$SHA"
ok "a clear line older than one tick gap ⇒ refused" "$(verdict "$MERGE" "$PM")/$(reason | grep -c 'older than')" "deny:subagent_merge/1"
record_all 226 "$SHA"
ok "…re-written this tick ⇒ permitted" "$(verdict "$MERGE" "$PM")" "allow"
printf '* woke %s\n' "$YSID" >> "$YT"
ok "a resume at the same head after the clear line ⇒ refused" "$(verdict "$MERGE" "$PM")" "deny:subagent_merge"
ok "…naming the moved round" "$(reason | grep -c "round moved since the merge-hold.sh line")" 1
ylisting working; record_all 226 "$SHA"
ok "…and the resumed session re-read this tick is live ⇒ refused" "$(hold_line)/$(verdict "$MERGE" "$PM")" "live/deny:subagent_merge"
ylisting stopped; record_all 226 "$SHA"
ok "…until its round ends ⇒ permitted" "$(hold_line)/$(verdict "$MERGE" "$PM")" "clear/allow"
printf '* woke %s\n' "$YSID" >> "$YT"; record_all 226 "$SHA"
ok "a resume after the listing was saved, recorded after it ⇒ unknown, refused" "$(hold_line)/$(verdict "$MERGE" "$PM")" "unknown/deny:subagent_merge"
ylisting stopped; record_all 226 "$SHA"
ok "…until a later save reads it ⇒ permitted" "$(verdict "$MERGE" "$PM")" allow
cp "$YT" "$YT.keep"
printf '* 2026-11-20T11:00:00Z needs handed off %s · hand-off 22222222-ccccdddd · Q2 · session stopped by the tick · heads %s\n' "$YSID" "$SHA" >> "$YT"
sed -i.bak "s/^open_questions: \[ /open_questions: [ \"Q2: do: finish the agent's hand-off 22222222-ccccdddd — its jobs are in AWAITING.md\", /" "$YT"
ok "a hand-off opened at the head after the clear line ⇒ refused" "$(verdict "$MERGE" "$PM")/$(reason | grep -c 'hand-off is open')" "deny:subagent_merge/1"
mv "$YT.keep" "$YT"
mkdir -p "$BUNDLE/projects/yolo-proj/tasks"
sed 's/^title: .*/title: "a sibling task"/' "$YT" > "$BUNDLE/projects/yolo-proj/tasks/task-002.md"
ylisting stopped; record_all 226 "$SHA"
ok "two tasks naming the PR: record and verify read the same set ⇒ permitted" "$(hold_line)/$(verdict "$MERGE" "$PM")" "clear/allow"
ylisting working; record_all 226 "$SHA"
ok "…and a live session on either holds it" "$(hold_line)/$(verdict "$MERGE" "$PM")" "live/deny:subagent_merge"
rm -f "$BUNDLE/projects/yolo-proj/tasks/task-002.md"
ok "required-checks.sh never reads the session or the hand-off" \
   "$(sed '/^GATE_FILES="$/,/^"$/d' "$REPO/plugin/scripts/required-checks.sh" | grep -cE 'merge-hold|agent-sessions|session-handoff')" 0
project yolo-proj yolo 226; rm -f "$YL"

echo
echo "== an open PR based on the head branch, or an unknown read, holds the yolo merge (precondition 7) =="
DEPS="$REPO/plugin/scripts/dependent-prs.sh"; DF="$TMP/depfix"; mkdir -p "$DF/bin"
printf '{"headRefName":"feat/x","isCrossRepository":false}\n' > "$DF/pr"
printf '{"delete_branch_on_merge":true}\n' > "$DF/repo"; printf '[]\n' > "$DF/deps"
{ printf '#!/usr/bin/env bash\nDF=%q\n' "$DF"; cat <<'STUB'
f=""; p=""; for a in "$@"; do [ "$p" = --jq ] && f="$a"; p="$a"; done
case " $* " in
  " pr view "*) jq -r "$f" "$DF/pr" ;;
  *"/pulls?state=open&"*) [ -f "$DF/fail" ] && exit 1; jq -r "$f" "$DF/deps" ;;
  " api repos/"*) jq -r "$f" "$DF/repo" ;;
  *) exit 99 ;;
esac
STUB
} > "$DF/bin/gh"; chmod +x "$DF/bin/gh"
dep_tick() { # the tick's precondition 7 at this head -> its exit
  PATH="$DF/bin:$PATH" "$DEPS" check 226 --repo "$NWO" --head "$SHA" --record --bundle "$BUNDLE" >/dev/null 2>&1; echo $?; }
dep_line() { awk '$2 == "dependent-prs.sh" { print $1 }' "$BUNDLE/$AB_RECEIPTS/cbmono-ai-bridge__pr226__$SHA"; }
dependent() { printf '[{"number":227,"html_url":"https://github.com/%s/pull/227","base":{"ref":"feat/x","repo":{"full_name":"%s"}}}]\n' "$NWO" "$NWO" > "$DF/deps"; }
project yolo-proj yolo 226; forget; record_all 226 "$SHA"
ok "guard: no PR based on the head ⇒ a clear line, and permitted" "$(dep_tick)/$(dep_line)/$(verdict "$MERGE" "$PM")" "0/clear/allow"
sed -i.bak '/ dependent-prs.sh /d' "$BUNDLE/$AB_RECEIPTS/cbmono-ai-bridge__pr226__$SHA"
ok "no dependent-prs.sh line ⇒ refused, naming it" "$(verdict "$MERGE" "$PM")/$(reason | grep -c 'no dependent-prs.sh line')" "deny:subagent_merge/1"
dependent
ok "a PR based on the head ⇒ a dependent line, and refused" "$(dep_tick)/$(dep_line)/$(verdict "$MERGE" "$PM")" "1/dependent/deny:subagent_merge"
ok "…naming the retarget" "$(reason | grep -c 'would be retargeted')" 1
printf '{"delete_branch_on_merge":false}\n' > "$DF/repo"
ok "auto-delete off ⇒ clear, and permitted" "$(dep_tick)/$(dep_line)/$(verdict "$MERGE" "$PM")" "0/clear/allow"
printf '{}\n' > "$DF/repo"
ok "the setting unreadable ⇒ an unknown line, and refused" "$(dep_tick)/$(dep_line)/$(verdict "$MERGE" "$PM")" "2/unknown/deny:subagent_merge"
printf '{"delete_branch_on_merge":true}\n' > "$DF/repo"; : > "$DF/fail"
ok "the list unreadable ⇒ an unknown line, and refused" "$(dep_tick)/$(dep_line)/$(verdict "$MERGE" "$PM")" "2/unknown/deny:subagent_merge"
rm -f "$DF/fail"; printf '[]\n' > "$DF/deps"
ok "a clear read this tick ⇒ permitted" "$(dep_tick)/$(verdict "$MERGE" "$PM")" "0/allow"
dependent
ok "a dependent PR opened at the same head, re-read next tick ⇒ refused" "$(dep_tick)/$(dep_line)/$(verdict "$MERGE" "$PM")" "1/dependent/deny:subagent_merge"
printf '[]\n' > "$DF/deps"; dep_tick >/dev/null
sed -i.bak 's/^\(clear dependent-prs.sh \)[^ ]*/\12000-01-01T00:00:00Z/' "$BUNDLE/$AB_RECEIPTS/cbmono-ai-bridge__pr226__$SHA"
ok "a clear line older than one tick gap ⇒ refused" "$(verdict "$MERGE" "$PM")/$(reason | grep -c 'dependent-prs.sh line .* older than')" "deny:subagent_merge/1"
ok "…re-written this tick ⇒ permitted" "$(dep_tick)/$(verdict "$MERGE" "$PM")" "0/allow"
dependent; dep_tick >/dev/null
sed -i.bak 's/^autonomy: yolo$/autonomy: gated/' "$BUNDLE/projects/yolo-proj/project.md"
ok "gated: refused as the human's merge, not as a dependent hold" \
   "$(reason | grep -c 'the human merges')/$(reason | grep -c 'retargeted')" "1/0"
ok "record --dependents from another script is a usage error" \
   "$("$RECEIPT" record merge-hold.sh --dependents clear --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$SHA" >/dev/null 2>&1; echo $?)" 2
project yolo-proj yolo 226

echo
echo "== a --head that is not 40 lowercase hex is refused by name, exit 2 =="
QAD="$REPO/plugin/scripts/qa-dispatch.sh"; S7="${SHA:0:7}"
bad40() { printf '%s: --head %s is not a 40-character lowercase hex sha' "$1" "$S7"; }
run_bad() { "$@" 2>"$TMP/bad.err" >"$TMP/bad.out"; printf '%s|%s|%s' "$?" "$(cat "$TMP/bad.out")" "$(cat "$TMP/bad.err")"; }
for sub in mint check; do
  ok "qa-dispatch.sh $sub --head <7 hex> ⇒ 2, the reason on stderr" \
     "$(run_bad "$QAD" "$sub" --repo "$NWO" --pr 226 --head "$S7" --instance "$BUNDLE")" "2||$(bad40 qa-dispatch)"
done
ok "merge-hold.sh check --head <7 hex> ⇒ 2, the reason on stderr" \
   "$(run_bad "$HOLD" check "$YT" --head "$S7" --instance "$BUNDLE")" "2||$(bad40 merge-hold)"
ok "merge-hold.sh verify --head <7 hex> ⇒ 2, the reason on stdout" \
   "$(run_bad "$HOLD" verify --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$S7")" "2|$(bad40 merge-hold)|"
forget
for m in "record review-clearance.sh" "record merge-hold.sh --hold clear --mark x" "verify" "path"; do
  ok "clearance-receipt.sh $m --head <7 hex> ⇒ 2, the reason on stderr" \
     "$(run_bad "$RECEIPT" $m --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$S7")" "2||$(bad40 clearance-receipt)"
done
ok "…and no receipt file is named or written" "$(find "$BUNDLE/$AB_RECEIPTS" -type f 2>/dev/null | grep -c .)" 0

echo
echo "== a criteria ✗ holds the yolo merge (precondition 3), read off the pr-body pass line =="
forget; record_all 226 "$SHA"
ok "guard: criteria=0 on the pr-body pass line ⇒ permitted" "$(verdict "$MERGE" "$PM")" allow
CRIT=2; record_all 226 "$SHA"
ok "criteria=2 ⇒ refused, naming the count" "$(verdict "$MERGE" "$PM")/$(reason | grep -c '2 ✗ criteria')" "deny:subagent_merge/1"
CRIT=; record_all 226 "$SHA"
ok "a pass line with no count (an older receipt) ⇒ refused" "$(verdict "$MERGE" "$PM")/$(reason | grep -c 'older receipt')" "deny:subagent_merge/1"
CRIT=0
ok "record --criteria from another script is a usage error" \
   "$("$RECEIPT" record required-checks.sh --criteria 0 --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$SHA" >/dev/null 2>&1; echo $?)" 2
ok "…and on a fail line too" \
   "$("$RECEIPT" record pr-body-clearance.sh --fail --criteria 0 --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$SHA" >/dev/null 2>&1; echo $?)" 2

echo
echo "== a slice PR merges on its owned rows alone (loopd-core/task-071) =="
# A 3-of-12 slice: slice 1 owns criteria 2, 5 and 9 of twelve, slice 2 the rest. The body and the
# checker's table go through the real pr-body-clearance.sh and pr-verdict-clearance.sh.
KEEP_BUNDLE="$BUNDLE"; BUNDLE="$TMP/slicebundle"; mkdir -p "$BUNDLE/projects/sl/tasks"
printf '{}\n' > "$BUNDLE/instance.config.json"; cp "$KEEP_BUNDLE/AUTONOMY.md" "$BUNDLE/"
printf -- '---\ntype: Project\ntitle: "sl"\nautonomy: yolo\n---\n' > "$BUNDLE/projects/sl/project.md"
SLT="$BUNDLE/projects/sl/tasks/task-001.md"
{ printf -- '---\ntype: Task\ntitle: "split"\nstatus: in-review\nacceptance_criteria:\n'
  for i in $(seq 1 12); do printf '  - "criterion %s holds"\n' "$i"; done
  printf 'pr_criteria:\n  - "1 · 2, 5, 9"\n  - "2 · 1, 3, 4, 6, 7, 8, 10, 11, 12"\npr: [ https://github.com/%s/pull/226 ]\n---\n' "$NWO"; } > "$SLT"
SLB="$TMP/slice-body.md"; SLC="$TMP/slice-checker.md"
{ printf '## Description\n\nSlice 1 of 2.\n\nVerified: `t.test.sh` 4/0 on [run 1](https://example.com/runs/1)\n\n'
  printf '### Criteria (3 ✓ / 0 ✗)\n\n| # | Criterion | ✓ | Verified by |\n|---|---|---|---|\n'
  for i in 2 5 9; do printf '| %s | criterion %s holds | ✓ | `c%s.test.sh` 4/0 |\n' "$i" "$i" "$i"; done
  printf '\nOther criteria: 1, 3, 4, 6, 7, 8, 10, 11, 12 in slice 2.\n\n### Decided without asking\n\nnone — every choice is named by a criterion.\n'; } > "$SLB"
"$REPO/plugin/scripts/slice-bind.sh" "$SLT" "https://github.com/$NWO/pull/226" --body-file "$SLB" >/dev/null
SLH="$("$REPO/plugin/scripts/slice-map.sh" hash "$SLT")"
commit_bundle() { git -C "$BUNDLE" add -A >/dev/null 2>&1; git -C "$BUNDLE" -c user.email=t@example.com -c user.name=t commit -qm fixture >/dev/null 2>&1; }
git -C "$BUNDLE" init -q >/dev/null 2>&1; commit_bundle
{ printf '| # | Criterion | Verdict | Evidence |\n|---|---|---|---|\n'
  for i in 9 2 5; do printf '| %s | criterion %s holds | PASS | `c%s.test.sh` 4/0 |\n' "$i" "$i" "$i"; done; } > "$SLC"
slice_rec() { # <map token or ""> — the receipts the tick writes for slice 1 at $SHA
  forget
  local s; for s in review-clearance.sh required-checks.sh; do "$RECEIPT" record "$s" $(crit_of "$s") --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$SHA"; done
  "$REPO/plugin/scripts/pr-body-clearance.sh" --body-file "$SLB" --task "$SLT" --slice 1 >/dev/null 2>&1 \
    && "$RECEIPT" record pr-body-clearance.sh --criteria 0 ${1:+--map "$1"} --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$SHA"
  "$REPO/plugin/scripts/pr-verdict-clearance.sh" --body-file "$SLB" --checker-file "$SLC" >/dev/null 2>&1 \
    && "$RECEIPT" record pr-verdict-clearance.sh --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$SHA"
  "$RECEIPT" record dependent-prs.sh --dependents clear --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$SHA"
  "$HOLD" check "$SLT" --head "$SHA" --instance "$BUNDLE" --record --repo "$NWO" --pr 226 >/dev/null 2>&1
}
slice_rec "$SLH.1"
ok "slice 1 of 2, its 3 owned rows ✓, checker by number: permitted while slice 2 is open" "$(verdict "$MERGE" "$PM")" allow
slice_rec ""
ok "a pass line with no pr_criteria hash ⇒ refused" "$(verdict "$MERGE" "$PM")/$(reason | grep -c 'no pr_criteria hash')" "deny:subagent_merge/1"
slice_rec "$SLH.2"
ok "a pass line read as another slice ⇒ refused" "$(verdict "$MERGE" "$PM")/$(reason | grep -c 'committed task says')" "deny:subagent_merge/1"
sed -i.bak 's/"1 · 2, 5, 9"/"1 · 2, 5"/; s/"2 · 1, 3, 4/"2 · 9, 1, 3, 4/' "$SLT"; commit_bundle
slice_rec "$("$REPO/plugin/scripts/slice-map.sh" hash "$SLT").1"
ok "the mapping changed after the first binding ⇒ refused" "$(verdict "$MERGE" "$PM")/$(reason | grep -c 'first slice binding')" "deny:subagent_merge/1"
mv "$SLT.bak" "$SLT"; sed -i.bak 's/pull\/226 · slice 1/pull\/226/' "$SLT"; commit_bundle
slice_rec "$SLH.1"
ok "the PR unbound in the committed pr: ⇒ refused" "$(verdict "$MERGE" "$PM")/$(reason | grep -c 'not bound to a slice')" "deny:subagent_merge/1"
mv "$SLT.bak" "$SLT"; commit_bundle
slice_rec "$SLH.1"
cp "$SLT" "$TMP/slt.keep"; sed -i.bak '/pull\/226/d' "$SLT"
printf -- '---\ntype: Task\ntitle: "other"\nstatus: in-review\npr: [ https://github.com/%s/pull/226 ]\n---\n' "$NWO" > "$BUNDLE/projects/sl/tasks/task-002.md"
ok "an uncommitted edit moving the PR to a task with no mapping ⇒ refused" "$(verdict "$MERGE" "$PM")/$(reason | grep -c 'several tasks')" "deny:subagent_merge/1"
rm -f "$BUNDLE/projects/sl/tasks/task-002.md" "$SLT.bak"; cp "$TMP/slt.keep" "$SLT"
ok "…and with the edit undone: permitted" "$(verdict "$MERGE" "$PM")" allow
"$RECEIPT" record merge-hold.sh --hold live --mark sess --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$SHA"
"$RECEIPT" record dependent-prs.sh --dependents dependent --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$SHA"
ok "a live session building slice 2 on slice 1's branch ⇒ refused, an owner merge (task-073)" \
  "$(verdict "$MERGE" "$PM")/$(reason | grep -c 'live')" "deny:subagent_merge/1"
printf -- '---\ntype: Task\ntitle: "whole"\nstatus: in-review\nacceptance_criteria: [a]\npr_criteria: [ ]\npr: [ https://github.com/%s/pull/226 ]\n---\n\npr_criteria: a body line\n' "$NWO" > "$SLT"; commit_bundle
forget; record_all 226 "$SHA"
ok "the template's empty pr_criteria: [ ] and a body line are no split: the whole-task read permits" "$(verdict "$MERGE" "$PM")" allow
BUNDLE="$KEEP_BUNDLE"

echo
echo "== the record is written by the clearance scripts, and read without network =="
ok "verify is exit 0 for a complete record" \
   "$("$RECEIPT" verify --bundle "$BUNDLE" --repo "$NWO" --pr 226 --head "$SHA" >/dev/null 2>&1; echo $?)" 0
ok "…exit 1 for a PR with none" \
   "$("$RECEIPT" verify --bundle "$BUNDLE" --repo "$NWO" --pr 999 --head "$SHA" >/dev/null 2>&1; echo $?)" 1
ok "…and record outside a bundle writes nothing and fails nobody" \
   "$("$RECEIPT" record review-clearance.sh --bundle "$TMP/work" --repo "$NWO" --pr 226 --head "$SHA" >/dev/null 2>&1; echo $?)" 0
ok "…having created no receipt directory there" \
   "$([ -e "$TMP/work/$AB_RECEIPTS" ] && echo yes || echo no)" no
ok "the four scripts each record their own line" \
   "$(grep -c '^pass ' "$BUNDLE/$AB_RECEIPTS/cbmono-ai-bridge__pr226__$SHA")" 4
for s in review-clearance required-checks pr-body-clearance pr-verdict-clearance; do
  ok "…$s.sh records the receipt on its clearing path" \
     "$(grep -c "record $s.sh" "$REPO/plugin/scripts/$s.sh")" 1
done
ok "the hook never reads the receipt directory itself" \
   "$(grep -c 'tick-receipts' "$HOOK")" 0
ok "…and merge-permit.sh never re-runs a clearance" \
   "$(grep -vE '^[[:space:]]*#' "$PERMIT" | grep -cE '(review-clearance|required-checks|pr-body-clearance|pr-verdict-clearance)\.sh')" 0

echo
echo "== the preflight names the hook as trap three, and probes the real command shape =="
AUTON="$REPO/plugin-yolo/companion/AUTONOMY.md"
DOCS="$REPO/docs/autonomy.md"
ok "AUTONOMY.md's preflight names the hook"        "$(grep -q 'deny-destructive.sh' "$AUTON" && echo yes || echo no)" yes
ok "…and the probe carries the REAL merge command" \
   "$(grep -c 'gh pr merge --squash --match-head-commit' "$AUTON")" 2
ok "…and the hook grows no --probe mode"           "$(grep -c -- '--probe' "$HOOK")" 0
ok "docs/autonomy.md names trap three"             "$(grep -c 'trap three' "$DOCS")" 1

echo
echo "== an EXTERNAL review stands in for the checker table, and nothing else does =="
# The writers run for real against review-clearance.lib.sh's gh stub, in a subshell because
# the lib owns its own TMP, PATH and counters; the tally comes back through a file.
YTALLY="$TMP/external.tally"
(
  # shellcheck source=review-clearance.lib.sh
  . "$REPO/tests/review-clearance.lib.sh"
  export CLAUDE_PROJECT_DIR="$BUNDLE"
  NWO="acme/widgets"; H="$CLEAN_HEAD"
  project ext-proj yolo 42
  RCPT="$("$RECEIPT" path --bundle "$BUNDLE" --repo "$NWO" --pr 42 --head "$H")"
  others() { record_all 42 "$H" required-checks.sh pr-body-clearance.sh; }
  permit() { "$PERMIT" --bundle "$BUNDLE" --repo "$NWO" --pr 42 --head "$H" --role "$PM" \
               >/dev/null 2>&1; echo $?; }
  is() { if [ "$2" = "$3" ]; then assert "$1" 0; else assert "$1 (got $2, want $3)" 1; fi; }
  trailer_body() {
    body_file '<!-- okf-verdict v1' 'verdict: pass' 'reviewer: qa-reviewer' "head_sha: $H" \
      'lenses: correctness=done security=done repro=done' 'unverified_criteria: none' 'caveats: none' '-->'
  }
  checker() { # <PASS|FAIL> — post a checker table from a non-author login, then run the comparison
    local w c; w="$(body_file '## Description' '' 'One sentence.' '' '| Criterion | ✓ | Verified by |' \
      '|---|---|---|' '| the retry backs off | ✓ | `foo.test.sh` 40/0 |')"
    c="$(body_file '| Criterion | Verdict | Evidence |' '|---|---|---|' \
      "| the retry backs off | $1 | \`foo.test.sh\` 40/0 |")"
    "$REAL_JQ" --rawfile b "$w" --rawfile c "$c" \
      '. + {body:$b, comments:[{author:{login:"qa-bot"}, body:$c}]}' "$FIX/pr_json" > "$FIX/pr_json.v" \
      && mv "$FIX/pr_json.v" "$FIX/pr_json"
    "$SCRIPTS/pr-verdict-clearance.sh" 42 >/dev/null 2>&1; echo $?
  }

  forget; setup "$H"; add_review coderabbitai COMMENTED "$H" "$CLEAN"
  expect "route A: a vendor review object at the head clears" 0
  is "…and is recorded external" "$(grep -c '^pass review-clearance.sh .* external$' "$RCPT")" 1
  others
  is "route A external, no pr-verdict pass ⇒ permitted" "$(permit)" 0

  is "…a checker FAIL exits 1" "$(checker FAIL)" 1
  is "…and is recorded as a fail line" "$(grep -c '^fail pr-verdict-clearance.sh ' "$RCPT")" 1
  is "external + a pr-verdict fail line ⇒ refused" "$(permit)" 1
  is "…a later agreeing checker replaces the fail line" "$(checker PASS)" 0
  is "…and the merge is permitted again" "$(permit)" 0
  is "…one pr-verdict line per head" "$(grep -c ' pr-verdict-clearance.sh ' "$RCPT")" 1

  setup "$H"; add_review qa-bot COMMENTED "$H" "$CLEAN"
  expect "an internal mint at the same head clears too" 0 --reviewer qa-bot
  is "…kept beside the external line, not over it" "$(grep -c '^pass review-clearance.sh ' "$RCPT")" 2
  is "internal mint after an external one ⇒ still permitted" "$(permit)" 0

  sed -i.bak 's/^autonomy: yolo$/autonomy: gated/' "$BUNDLE/projects/ext-proj/project.md"
  is "a gated project with a complete external receipt ⇒ refused" "$(permit)" 1
  sed -i.bak 's/^autonomy: gated$/autonomy: yolo/' "$BUNDLE/projects/ext-proj/project.md"

  forget; setup "$H"; add_comment coderabbitai "$CLEAN"
  expect "route C: the vendor's review marker naming the head clears" 0
  is "…and is recorded external" "$(grep -c '^pass review-clearance.sh .* external$' "$RCPT")" 1
  others
  is "route C external, no pr-verdict pass ⇒ permitted" "$(permit)" 0

  forget; setup "$H"; add_comment qa-bot "$(trailer_body)"
  expect "route B: a qa-reviewer trailer clears" 0 --reviewer qa-bot
  is "…and is recorded internal" "$(grep -c '^pass review-clearance.sh .* internal$' "$RCPT")" 1
  others
  is "trailer clearance, no pr-verdict pass ⇒ refused" "$(permit)" 1
  record_all 42 "$H" pr-verdict-clearance.sh
  is "…and its pr-verdict pass is what permits it" "$(permit)" 0

  forget; setup "$H"; add_review qa-bot COMMENTED "$H" "$CLEAN"
  expect "route A from a non-vendor --reviewer account clears" 0 --reviewer qa-bot
  others
  is "a non-vendor --reviewer account, no pr-verdict pass ⇒ refused" "$(permit)" 1

  forget; record_all 42 "$H" review-clearance.sh; others
  is "a kindless (legacy) review line, no pr-verdict pass ⇒ refused" "$(permit)" 1

  # The gate-file refusal, before required-checks.sh asks anything else of the host.
  RB="$TMP/rcbin"; mkdir -p "$RB"
  cat > "$RB/gh" <<STUB
#!/usr/bin/env bash
case "\$1 \$2" in
  "pr view") printf 'https://github.com/$NWO/pull/42\tmain\t$H\n' ;;
  "pr diff") cat "$TMP/rc.diff" ;;
  "pr checks") echo "no required checks reported on the 'topic' branch" >&2; exit 1 ;;
  "api repos/$NWO") echo main ;;
  "api --paginate") ;; # neither a rule nor classic protection requires a check
  *) exit 1 ;;
esac
STUB
  chmod +x "$RB/gh"
  rc_exit() { printf '%s\n' "$@" > "$TMP/rc.diff"
              PATH="$RB:$PATH" "$SCRIPTS/required-checks.sh" 42 >/dev/null 2>&1; echo $?; }
  is "a PR editing clearance-receipt.sh ⇒ required-checks.sh exit 4" \
     "$(rc_exit README.md plugin/scripts/clearance-receipt.sh)" 4
  is "…and AUTONOMY.md too" "$(rc_exit plugin-yolo/companion/AUTONOMY.md)" 4
  is "…while an ordinary diff reaches the required-set question (exit 3)" "$(rc_exit README.md)" 3
  is "a PR editing merge-permit.sh ⇒ required-checks.sh exit 4" \
     "$(rc_exit plugin/scripts/merge-permit.sh)" 4
  is "…and plugin-name.sh, which names the merging role" "$(rc_exit plugin/scripts/plugin-name.sh)" 4

  echo "== the real required-checks.sh writes the ✗ count, re-read on a same-head body edit =="
  RQ="$TMP/rqbin"; mkdir -p "$RQ"
  cat > "$RQ/gh" <<STUB
#!/usr/bin/env bash
f=""; p=""; for a in "\$@"; do [ "\$p" = --jq ] && f="\$a"; p="\$a"; done
case "\$1 \$2" in
  "pr diff") echo README.md ;;
  "pr checks") printf '[{"name":"CI","bucket":"pass"}]' | if [ -n "\$f" ]; then "$REAL_JQ" -r "\$f"; else cat; fi ;;
  "pr view") if [ -n "\$f" ]; then "$REAL_JQ" -r "\$f" "\$FIX/pr_json"; else exec "$TMP/bin/gh" "\$@"; fi ;;
  *) exec "$TMP/bin/gh" "\$@" ;;
esac
STUB
  chmod +x "$RQ/gh"
  edit_body() { # <tally> <second mark> — the PR body as the host serves it, at the same head
    local b; b="$(body_file '## Description' '' 'One sentence.' '' 'Verified: [run 1](https://example.invalid/r/1).' '' \
      "### Criteria ($1)" '' '| Criterion | ✓ | Verified by |' '|---|---|---|' \
      '| the retry backs off | ✓ | `foo.test.sh` 40/0 |' "| the cap holds | $2 | \`cap.test.sh\` 3/0 |" '' \
      '### Decided without asking' '' 'none — the criteria name every choice.')"
    "$REAL_JQ" --rawfile b "$b" '. + {body:$b, baseRefName:"main"}' "$FIX/pr_json" > "$FIX/pr_json.v" \
      && mv "$FIX/pr_json.v" "$FIX/pr_json"
    PATH="$RQ:$PATH" "$SCRIPTS/required-checks.sh" 42 --repo "$NWO" >/dev/null 2>&1; echo $?
  }
  crit() { awk '$1 ~ /^(pass|fail)$/ && $2 == "pr-body-clearance.sh" { print $1, $NF }' "$RCPT"; }
  forget; setup "$H"; add_review coderabbitai COMMENTED "$H" "$CLEAN"; write_pr; hold_rec 42 "$H"
  is "1 ✗ with a reason ⇒ required-checks.sh exit 0" "$(edit_body '1 ✓ / 1 ✗ — the cap is a later slice' ✗)" 0
  is "…its pass line carries criteria=1" "$(crit)" "pass criteria=1"
  is "…and the yolo merge is held" "$(permit)" 1
  is "same head, the body edited to all ✓ ⇒ criteria=0" "$(edit_body '2 ✓ / 0 ✗' ✓)/$(crit)" "0/pass criteria=0"
  is "…and the merge is permitted" "$(permit)" 0
  is "same head, edited to an unexplained ✗ ⇒ exit 1" "$(edit_body '1 ✓ / 1 ✗' ✗)" 1
  is "…which replaces the pass with a fail line, and holds" "$(crit | cut -d' ' -f1)/$(permit)" fail/1

  echo "== merge after the last round: a named receipt line, yolo only =="
  unrev() { # <name> [<head>] — the line review-next.sh --clear writes
    "$RECEIPT" record review-next.sh --unreviewed "$1" --bundle "$BUNDLE" --repo "$NWO" --pr 42 --head "${2:-$H}"
  }
  gated() { sed -i.bak "s/^autonomy: $1\$/autonomy: $2/" "$BUNDLE/projects/ext-proj/project.md"; }
  for name in last-round qa-zero zero-zero; do
    forget; unrev "$name"
    is "$name line alone, no required-checks pass ⇒ refused" "$(permit)" 1
    others
    is "$name line + required checks + body, no review, no checker ⇒ permitted" "$(permit)" 0
    gated yolo gated
    is "…the same receipt under gated ⇒ refused" "$(permit)" 1
    gated gated yolo
    is "…verify without --unreviewed ignores the line" \
       "$("$RECEIPT" verify --bundle "$BUNDLE" --repo "$NWO" --pr 42 --head "$H" >/dev/null 2>&1; echo $?)" 1
  done
  age() { sed -i.bak "s/^$1 \\([^ ]*\\) [^ ]*/$1 \\1 2000-01-01T00:00:00Z/" "$RCPT"; }
  forget; others
  "$RECEIPT" record pr-verdict-clearance.sh --fail --bundle "$BUNDLE" --repo "$NWO" --pr 42 --head "$H"
  age fail; unrev last-round
  is "last-round after a stale checker FAIL line: addressed after the last round ⇒ permitted" "$(permit)" 0
  forget; others; unrev last-round; age last-round
  "$RECEIPT" record pr-verdict-clearance.sh --fail --bundle "$BUNDLE" --repo "$NWO" --pr 42 --head "$H"
  is "a checker FAIL recorded AFTER the last-round line revokes it ⇒ refused" "$(permit)" 1
  forget; others; unrev qa-head
  is "qa-head without a checker pass ⇒ refused" "$(permit)" 1
  record_all 42 "$H" pr-verdict-clearance.sh
  is "…with the checker's pass ⇒ permitted" "$(permit)" 0
  "$RECEIPT" record pr-verdict-clearance.sh --fail --bundle "$BUNDLE" --repo "$NWO" --pr 42 --head "$H"
  age fail
  is "…and qa-head filters no checker FAIL, however old ⇒ refused" "$(permit)" 1
  forget; unrev qa-zero; others
  "$RECEIPT" record pr-verdict-clearance.sh --fail --bundle "$BUNDLE" --repo "$NWO" --pr 42 --head "$H"
  is "qa-zero + a checker FAIL line ⇒ refused" "$(permit)" 1
  forget; unrev last-round "$OTHER_SHA"; others
  is "a last-round line at another head ⇒ refused" "$(permit)" 1
  forget; others
  printf 'cap review-clearance.sh 2026-10-01T00:00:00Z external\n' >> "$RCPT"
  is "the retired cap line no longer permits anything" "$(permit)" 1
  is "record --unreviewed with an unknown name is a usage error" \
     "$("$RECEIPT" record review-next.sh --unreviewed cap --bundle "$BUNDLE" --repo "$NWO" --pr 42 --head "$H" >/dev/null 2>&1; echo $?)" 2
  is "…and from any script but review-next.sh too" \
     "$("$RECEIPT" record review-clearance.sh --unreviewed last-round --bundle "$BUNDLE" --repo "$NWO" --pr 42 --head "$H" >/dev/null 2>&1; echo $?)" 2
  is "mergeAtReviewCap is read nowhere in plugin/ or plugin-yolo/" \
     "$(git -C "$REPO" grep -c mergeAtReviewCap -- plugin plugin-yolo | grep -c .)" 0
  printf '{}\n' > "$BUNDLE/instance.config.json"
  printf '%s %s\n' "$pass" "$fail" > "$YTALLY"
)
read -r ypass yfail < "$YTALLY" 2>/dev/null || { ypass=0; yfail=1; }
pass=$((pass + ypass)); fail=$((fail + yfail))

echo
echo "== a gate-file merge: the receipt's mark, the mode at the committed HEAD, the tick alone =="
GRANT="$REPO/plugin/scripts/gate-file-grant.sh"
mkdir -p "$TMP/gbundle"; BUNDLE="$(res "$TMP/gbundle")"
printf '{}\n' > "$BUNDLE/instance.config.json"
git -C "$BUNDLE" init -q >/dev/null 2>&1
gcommit() { git -C "$BUNDLE" add -A >/dev/null 2>&1; git -C "$BUNDLE" -c user.email=t@example.com -c user.name=t commit -q -m fixture >/dev/null 2>&1; }
gate_autonomy() { autonomy_on; printf 'merges-gate-files: yolo\n' >> "$BUNDLE/AUTONOMY.md"; }
gate_rec() { # <pr> — the receipt a granted gate-file run of required-checks.sh leaves
  record_all "$1" "$SHA"
  "$RECEIPT" record required-checks.sh --gate-files plugin/scripts/step4-hold.sh --required-reviewers - --rcfg "$(rsum)" --bundle "$BUNDLE" --repo "$NWO" --pr "$1" --head "$SHA"
}
gwhy() { "$PERMIT" --bundle "$BUNDLE" --repo "$NWO" --pr "$1" --head "$SHA" --role "$PM" 2>&1; }
gate_autonomy; project gate-proj yolo 240; gcommit
GM="gh pr merge --squash --match-head-commit $SHA 240"
forget; gate_rec 240
ok "the receipt marks the gate-file hit" \
   "$("$RECEIPT" gate-files --bundle "$BUNDLE" --repo "$NWO" --pr 240 --head "$SHA" >/dev/null; echo $?)" 0
ok "the tick, a marked receipt, yolo at the committed HEAD ⇒ permitted" "$(verdict "$GM" "$PM")" allow
ok "…the main thread ⇒ refused" "$(verdict "$GM" '')" "deny:subagent_merge"
for r in project-manager "evil:project-manager" "ai-bridge:project-manager"; do
  ok "…the alias '$r' ⇒ refused" "$(verdict "$GM" "$r")" "deny:subagent_merge"
done
for r in "$PN:software-engineer" "$PN:qa-reviewer"; do
  ok "…another role, '$r' ⇒ refused" "$(verdict "$GM" "$r")" "deny:subagent_merge"
done
ok "…a short SHA ⇒ refused" \
   "$(verdict "gh pr merge --squash --match-head-commit ${SHA:0:7} 240" "$PM")" "deny:subagent_merge"
ok "…no --match-head-commit ⇒ refused" "$(verdict 'gh pr merge --squash 240' "$PM")" "deny:subagent_merge"
ok "…--merge in place of --squash ⇒ refused" \
   "$(verdict "gh pr merge --merge --match-head-commit $SHA 240" "$PM")" "deny:subagent_merge"

project gate-proj gated 240; gcommit
ok "a receipt recorded under yolo, the project now gated ⇒ refused" "$(verdict "$GM" "$PM")" "deny:subagent_merge"
project gate-proj yolo 240
ok "…yolo again in the working tree only ⇒ refused" \
   "$(verdict "$GM" "$PM")/$(gwhy 240 | grep -c 'committed HEAD')" "deny:subagent_merge/1"
gcommit
ok "…and committing it is what permits the merge" "$(verdict "$GM" "$PM")" allow

project gate-twin gated 240; gcommit
ok "a PR two projects own, one gated ⇒ refused" \
   "$(verdict "$GM" "$PM")/$(gwhy 240 | grep -c 'different autonomy modes')" "deny:subagent_merge/1"
rm -rf "$BUNDLE/projects/gate-twin"; gcommit
ok "…and it was the second project" "$(verdict "$GM" "$PM")" allow

autonomy_on
ok "an AUTONOMY.md that does not declare the gate-file merge ⇒ refused" \
   "$(verdict "$GM" "$PM")/$(gwhy 240 | grep -c 'edits merge-gate files')" "deny:subagent_merge/1"
"$RECEIPT" record required-checks.sh --required-reviewers - --rcfg "$(rsum)" --bundle "$BUNDLE" --repo "$NWO" --pr 240 --head "$SHA"
ok "…while the same receipt without the mark is an ordinary merge ⇒ permitted" "$(verdict "$GM" "$PM")" allow
gate_autonomy

echo "== …and every other precondition still decides it =="
for s in review-clearance.sh pr-body-clearance.sh pr-verdict-clearance.sh; do
  forget; gate_rec 240
  sed -i.bak "/ $s /d" "$BUNDLE/$AB_RECEIPTS/cbmono-ai-bridge__pr240__$SHA"
  ok "a marked receipt with no $s pass ⇒ refused" "$(verdict "$GM" "$PM")" "deny:subagent_merge"
done
forget; CRIT=1; gate_rec 240; CRIT=0
ok "a marked receipt with a criteria ✗ ⇒ refused" "$(verdict "$GM" "$PM")" "deny:subagent_merge"
forget; gate_rec 240
ok "…and the complete one is permitted" "$(verdict "$GM" "$PM")" allow

echo "== a task's owner_merges: true refuses the merge before the gate-file grant (D66) =="
GT="$BUNDLE/projects/gate-proj/tasks/task-001.md"
om() { # <value, or empty for no key> — the task's owner_merges line, rewritten in place
  awk -v v="$1" '/^owner_merges:/ { next } { print } /^status:/ && v != "" { print "owner_merges: " v }' "$GT" > "$GT.v" && mv "$GT.v" "$GT"; }
om true; gcommit; forget; gate_rec 240
ok "owner_merges: true under merges-gate-files ⇒ refused" "$(verdict "$GM" "$PM")" "deny:subagent_merge"
ok "…merge-permit.sh exits 1, its line ending the owner merges" \
   "$(gwhy 240 >/dev/null; echo $?)/$(gwhy 240 | sed -n '$s/.*\(the owner merges\)$/\1/p')" "1/the owner merges"
ok "…the merge-hold.sh reason, read before the grant" \
   "$(gwhy 240 | grep -c 'owner_merges: true')/$(gwhy 240 | grep -c 'merge-gate')" 1/0
om false; gcommit
ok "guard: owner_merges: false ⇒ permitted, exactly as without it" "$(verdict "$GM" "$PM")" allow
om ''; gcommit
ok "guard: no owner_merges key ⇒ permitted" "$(verdict "$GM" "$PM")" allow
om true
ok "true in the working tree only ⇒ refused" "$(verdict "$GM" "$PM")/$(gwhy 240 | grep -c 'the owner merges$')" "deny:subagent_merge/1"
gcommit; om false
ok "true at the committed HEAD only ⇒ refused" "$(verdict "$GM" "$PM")/$(gwhy 240 | grep -c 'the owner merges$')" "deny:subagent_merge/1"
om yes; gcommit
ok "a value that is not true or false ⇒ refused" "$(verdict "$GM" "$PM")/$(gwhy 240 | grep -c 'not true or false, so the owner merges$')" "deny:subagent_merge/1"
om ''; gcommit
ok "merge-hold.sh owner: clear exits 0, true exits 1" \
   "$("$HOLD" owner "$GT"; echo "rc=$?")/$(om true; "$HOLD" owner "$GT"; echo "rc=$?")" \
   "clear
rc=0/the task sets owner_merges: true, so the owner merges
rc=1"
printf -- '---\ntitle: "\377\376"\nowner_merges: false\nowner_merges: true\n---\n' > "$TMP/om-bytes.md"
ok "an invalid byte above it, or a second line saying true ⇒ still the owner's" \
   "$("$HOLD" owner "$TMP/om-bytes.md" >/dev/null; echo $?)" 1
om ''; gcommit; forget; gate_rec 240

echo "== gate-file-grant.sh and the resolver it shares with merge-permit.sh =="
OWNER="$REPO/plugin/scripts/owning-project.sh"
ok "owning-project.sh: one yolo owner" \
   "$("$OWNER" --bundle "$BUNDLE" --repo "$NWO" --pr 240)" "yolo	gate-proj"
ok "…no owner ⇒ 1" "$("$OWNER" --bundle "$BUNDLE" --repo "$NWO" --pr 999 >/dev/null 2>&1; echo $?)" 1
ok "…a bundle with no commit owns nothing under --committed" \
   "$("$OWNER" --bundle "$(res "$TMP/bundle")" --repo "$NWO" --pr 226 --committed >/dev/null; echo $?)" 1
ok "merge-permit.sh resolves through it and keeps no second copy" \
   "$(grep -c 'owning-project.sh' "$PERMIT")/$(grep -c 'projects/\*/tasks' "$PERMIT")" "3/0"
ok "the receipt names the gate paths it marks" \
   "$("$RECEIPT" gate-files --bundle "$BUNDLE" --repo "$NWO" --pr 240 --head "$SHA")" plugin/scripts/step4-hold.sh
ok "verify is gone: the merge asks check with the receipt's paths" \
   "$("$GRANT" verify --bundle "$BUNDLE" --repo "$NWO" --pr 240 >/dev/null 2>&1; echo $?)/$(grep -c '"$GRANT" check' "$PERMIT")" 2/1
forget; record_all 240 "$SHA"
"$RECEIPT" record required-checks.sh --gate-files plugin/scripts/step4-hold.sh,plugin/scripts/merge-permit.sh --required-reviewers - --rcfg "$(rsum)" \
  --bundle "$BUNDLE" --repo "$NWO" --pr 240 --head "$SHA"
ok "a receipt naming a core path ⇒ refused at merge time" "$(verdict "$GM" "$PM")" "deny:subagent_merge"
ok "--gate-files with a space or no value is a usage error" \
   "$("$RECEIPT" record required-checks.sh --gate-files 'a b' --bundle "$BUNDLE" --repo "$NWO" --pr 240 --head "$SHA" >/dev/null 2>&1; echo $?)/$("$RECEIPT" record required-checks.sh --gate-files --bundle "$BUNDLE" --repo "$NWO" --pr 240 --head "$SHA" >/dev/null 2>&1; echo $?)" 2/2
forget; gate_rec 240
mkdir -p "$BUNDLE/projects/gate-extra/tasks"
printf -- '---\ntype: Project\nautonomy: yolo\n---\n' > "$BUNDLE/projects/gate-extra/project.md"
printf -- '---\ntype: Task\npr: [ https://github.com/%s/pull/240 ]\n---\n' "$NWO" > "$BUNDLE/projects/gate-extra/tasks/task-001.md"
ok "an owner in the working tree only ⇒ refused" \
   "$(verdict "$GM" "$PM")/$(gwhy 240 | grep -c 'differ from the bundle')" "deny:subagent_merge/1"
ok "…owning-project.sh --committed lists tasks at HEAD" \
   "$("$OWNER" --bundle "$BUNDLE" --repo "$NWO" --pr 240 --committed)" "yolo	gate-proj"
rm -rf "$BUNDLE/projects/gate-extra"
ok "…and removing it permits the merge again" "$(verdict "$GM" "$PM")" allow
ok "check with a covered path ⇒ 0" \
   "$("$GRANT" check --bundle "$BUNDLE" --repo "$NWO" --pr 240 plugin/scripts/step4-hold.sh >/dev/null 2>&1; echo $?)" 0
ok "check with a core path ⇒ 1" \
   "$("$GRANT" check --bundle "$BUNDLE" --repo "$NWO" --pr 240 plugin/scripts/step4-hold.sh plugin/scripts/merge-permit.sh >/dev/null 2>&1; echo $?)" 1
ok "check with no path ⇒ usage" "$("$GRANT" check --bundle "$BUNDLE" --repo "$NWO" --pr 240 >/dev/null 2>&1; echo $?)" 2
ok "record --gate-files from another script is a usage error" \
   "$("$RECEIPT" record review-clearance.sh --gate-files plugin/scripts/step4-hold.sh --bundle "$BUNDLE" --repo "$NWO" --pr 240 --head "$SHA" >/dev/null 2>&1; echo $?)" 2

echo
echo "== a required reviewer's pass at exactly the head, read from the host at merge time (task-018) =="
ok "every row above ran on the file's gh stub and read nothing from the host" "$(cat "$GHF/calls" 2>/dev/null | grep -c .)" 0
FX="$REPO/tests/fixtures/required-verdict"; LNWO=cbmono/loopd; NEXT="$REPO/plugin/scripts/review-next.sh"
vof() { bash -c '. "$1" && verdict_of "$2" "$3"' _ "$REPO/plugin/scripts/lib/required-verdict.sh" "$@"; }
fx() { cp "$FX/loopd-$1.reviews.json" "$GHF/data/$1.reviews.json"; cp "$FX/loopd-$1.pull.json" "$GHF/data/$1.pull.json"; }
lhead() { jq -r .head.sha "$FX/loopd-$1.pull.json"; }
lmerge() { verdict "gh pr merge --squash --match-head-commit $(lhead "$1") https://github.com/$LNWO/pull/$1" "$PM"; }
lwhy() { "$PERMIT" --bundle "$BUNDLE" --repo "$LNWO" --pr "$1" --head "$(lhead "$1")" --role "$PM" 2>&1; }
cfg() { printf '%s\n' "$1" > "$BUNDLE/instance.config.json"; : > "$GHF/calls"; }
calls() { grep -c . "$GHF/calls"; }
mkdir -p "$TMP/rbundle/projects/req-proj/tasks"; BUNDLE="$(res "$TMP/rbundle")"; autonomy_on; cfg '{}'
printf -- '---\ntype: Project\ntitle: "req-proj"\nautonomy: yolo\n---\n' > "$BUNDLE/projects/req-proj/project.md"
rrec() { # <pr> <logins|-> — the receipt a required-checks.sh pass at the PR's head leaves
  local s; for s in review-clearance.sh required-checks.sh pr-body-clearance.sh pr-verdict-clearance.sh; do
    RREV="$2" "$RECEIPT" record "$s" $(RREV="$2" crit_of "$s") --bundle "$BUNDLE" --repo "$LNWO" --pr "$1" --head "$(lhead "$1")"
  done; hold_rec "$1" "$(lhead "$1")" "$LNWO"; }
for n in 870 871 875; do
  fx "$n"
  printf -- '---\ntype: Task\ntitle: "t%s"\nstatus: in-review\npr: [ https://github.com/%s/pull/%s ]\n---\n' "$n" "$LNWO" "$n" \
    > "$BUNDLE/projects/req-proj/tasks/task-$n.md"
done
cfg '{"reviewers": {"cbmono/loopd": "qa"}}'
for n in 870 871 875; do rrec "$n" -; done
ok "this bundle's config resolves no required reviewer: #875 with no review is permitted" "$(lmerge 875)" allow
ok "…#871 past its CHANGES_REQUESTED too, and no host read decides either" "$(lmerge 871)/$(calls)" allow/0
ok "the review reads: #875 none, #871 older with 4 CHANGES_REQUESTED heads, #870 a pass at its head" \
   "$(for n in 875 871 870; do vof klaus-qa "$(lhead "$n")" < "$FX/loopd-$n.reviews.json" | cut -f1,4 | tr '\t' :; done | tr '\n' ' ')" \
   "none:0 older:4 pass:2 "
ok "merge-permit.sh: a 7-hex head ⇒ refused with one line naming it" \
   "$("$PERMIT" --bundle "$BUNDLE" --repo "$LNWO" --pr 870 --head "$(lhead 870 | cut -c1-7)" --role "$PM" | grep -c '40-character')" 1
H871="$(lhead 871)"; H870="$(lhead 870)"
ok "the wait hold: past at the head ⇒ hold, waiting on the login at its sha7" \
   "$("$NEXT" --decide rc=3 crr=1 qar=1 crd=0 qad=0 thr=0 rk=required rq=klaus-qa:past hd="$H871" 2>&1 | tr '\n' '|')" \
   "review-next: waiting on klaus-qa at ${H871:0:7}|hold|"
ok "the round cap: capped ⇒ hold for the owner, never an implementer round" \
   "$("$NEXT" --decide rc=3 crr=1 qar=1 crd=0 qad=0 thr=0 rk=required rq=klaus-qa:capped 2>&1 | tr '\n' '|')" \
   "review-next: required reviewer klaus-qa requested changes at 3 heads, the cap: hold for the owner|hold|"
cfg '{"requiredReviewers": ["klaus-qa"]}'
ok "requiredReviewers set after a pass naming none (-) at the head ⇒ refused, no host read" \
   "$(lmerge 875)/$(lwhy 875 | grep -c 'predates the requiredReviewers/reviewers config')/$(calls)" "deny:subagent_merge/1/0"
cfg '{"requiredReviewers": ["klaus-qa"], "reviewers": {"cbmono/loopd": "qa"}}'; rrec 875 -
cfg '{"requiredReviewers": ["klaus-qa"]}'
ok "…a reviewers entry dropped after the pass ⇒ refused too" "$(lmerge 875)/$(calls)" "deny:subagent_merge/0"
"$RECEIPT" record required-checks.sh --required-reviewers - --rcfg 1 --bundle "$BUNDLE" --repo "$LNWO" --pr 875 --head "$(lhead 875)"
ok "…a fingerprint taken under another config than the one at record time ⇒ refused" "$(lmerge 875)/$(calls)" "deny:subagent_merge/0"
ok "a usage error prints the whole synopsis, its last mode and the exit line" \
   "$("$RECEIPT" bogus 2>&1 | grep -c '^  clearance-receipt.sh verdicts|required-reviewers \|^Exit: ')" 2
ok "…--required-reviewers without --rcfg is a usage error" \
   "$("$RECEIPT" record required-checks.sh --required-reviewers - --bundle "$BUNDLE" --repo "$LNWO" --pr 875 --head "$(lhead 875)" >/dev/null 2>&1; echo $?)" 2
for n in 870 871 875; do rrec "$n" klaus-qa; done; : > "$GHF/calls"
ok "requiredReviewers set, the pass names klaus-qa: #875, no review ⇒ refused" "$(lmerge 875)/$(lwhy 875 | grep -c 'no verdict from required reviewer klaus-qa')" "deny:subagent_merge/1"
ok "…#871, its only verdicts on older SHAs ⇒ refused" "$(lmerge 871)/$(lwhy 871 | grep -c 'is on fc4ef51, not the head 151d9c1')" "deny:subagent_merge/1"
: > "$GHF/calls"
ok "…#870, a pass at the head ⇒ permitted" "$(lmerge 870)" allow
ok "…read with per_page=100 --paginate" "$(grep -c "^api repos/$LNWO/pulls/870/reviews?per_page=100 --paginate\$" "$GHF/calls")" 1
sed -i.bak 's/ required-reviewers=klaus-qa / /' "$("$RECEIPT" path --bundle "$BUNDLE" --repo "$LNWO" --pr 870 --head "$H870")"
ok "a required-checks.sh pass naming no required reviewers (an older line) ⇒ refused" "$(lmerge 870)/$(lwhy 870 | grep -c 'names no required reviewers')" "deny:subagent_merge/1"
rrec 870 klaus-qa
: > "$GHF/calls"; sed -i.bak 's/ required-reviewers=klaus-qa / required-reviewers= /' "$("$RECEIPT" path --bundle "$BUNDLE" --repo "$LNWO" --pr 870 --head "$H870")"
ok "…an empty required-reviewers= value ⇒ refused, never read as none" "$(lmerge 870)/$(calls)" "deny:subagent_merge/0"
rrec 870 klaus-qa
jq --arg h "$H870" '. + [{id: 1, user: {login: "klaus-qa"}, state: "CHANGES_REQUESTED", commit_id: $h, submitted_at: "2026-12-17T21:00:00Z"}]' \
  "$FX/loopd-870.reviews.json" > "$GHF/data/870.reviews.json"
ok "the latest verdict a CHANGES_REQUESTED at the head ⇒ refused" "$(lmerge 870)/$(lwhy 870 | grep -c 'requested changes at')" "deny:subagent_merge/1"
jq --arg h "$H870" '. + [{id: 2, user: {login: "klaus-qa"}, state: "CHANGES_REQUESTED", commit_id: $h, submitted_at: "2026-12-17T20:41:49Z"}]' \
  "$FX/loopd-870.reviews.json" > "$GHF/data/870.reviews.json"
ok "a CHANGES_REQUESTED in the approval's second ⇒ refused" "$(lmerge 870)/$(lwhy 870 | grep -c 'share one submitted_at')" "deny:subagent_merge/1"
jq 'map(if .state == "APPROVED" then .user.login = "example-user-008" else . end)' "$FX/loopd-870.reviews.json" > "$GHF/data/870.reviews.json"
ok "another login's APPROVED at the head ⇒ refused" "$(lmerge 870)" "deny:subagent_merge"
fx 870; rrec 870 cbmono
ok "the PR's author as the required reviewer ⇒ refused" "$(lmerge 870)/$(lwhy 870 | grep -c 'is the author')" "deny:subagent_merge/1"
rrec 870 klaus-qa; : > "$GHF/calls"
sed -i.bak 's/^autonomy: yolo$/autonomy: gated/' "$BUNDLE/projects/req-proj/project.md"
ok "gated unchanged: a pass at the head is still refused, before any host read" "$(lmerge 870)/$(calls)" "deny:subagent_merge/0"
sed -i.bak 's/^autonomy: gated$/autonomy: yolo/' "$BUNDLE/projects/req-proj/project.md"
for m in fail:'unreadable (gh exit 1)' auth:'not authenticated' hang:'did not arrive within 10 s'; do
  printf '%s\n' "${m%%:*}" > "$GHF/mode"
  ok "host read: ${m%%:*} ⇒ refused with one line saying so" "$(lmerge 870)/$(lwhy 870 | grep -cF "${m#*:}")" "deny:subagent_merge/1"
done
rm -f "$GHF/mode"
ok "the verdict receipt: the pass's review id, recorded at the head, read back" \
   "$("$RECEIPT" record review-next.sh --verdict "review:$(vof klaus-qa "$H870" < "$FX/loopd-870.reviews.json" | cut -f2)" --by klaus-qa \
      --bundle "$BUNDLE" --repo "$LNWO" --pr 870 --head "$H870"; "$RECEIPT" verdicts --bundle "$BUNDLE" --repo "$LNWO" --pr 870 --head "$H870")" \
   "verdict=review:6399849006 by=klaus-qa"
ok "…and the receipt with it still permits the merge" "$(lmerge 870)" allow
ok "merge-permit.sh reaches no Python resolver: it reads the logins off the receipt" "$(grep -c 'resolve-reviewer' "$PERMIT")" 0

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
