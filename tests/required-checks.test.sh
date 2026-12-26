#!/usr/bin/env bash
# Exercises the delegated merge gate's precondition 1 — plugin/scripts/required-checks.sh.
#
# `gh` is replaced by a stub on PATH that answers from fixture files, so the whole
# matrix runs offline: platform-required sets, the declared-list fallback, and every
# way both are supposed to REFUSE. The refusals are the point — this gate is the only
# thing standing between an autonomous loop and a merge, so the tests that matter most
# are the ones proving it fails closed.
#
# THE LAST SECTIONS COVER THE ONE GREEN CHECK THAT MEANS NOTHING. A reviewer that declines
# to review still exits successfully, so its check reports `pass` exactly as a reviewed
# PR's does — which is how two PRs merged unreviewed.
#
# AND A CHECK'S NAME NO LONGER DECIDES WHETHER ANYONE LOOKED. That used to be a table of
# vendor names inside review-clearance.sh, and a required check called `Codex Review`, or
# bare `Cursor` / `Copilot` / `Devin` / `PR Agent`, matched no row, was read as plain CI
# and settled on its green bucket with zero artifacts read. This script now asks for
# clearance on EVERY pull request it is about to clear, so `setup()` below ships a review
# that clears by default and the cases that must refuse take it away. `the name never
# settles it` drives exactly that.
set -uo pipefail

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/plugin/scripts/required-checks.sh"
TMP="$(mktemp -d)" || {
  echo "required-checks.test: mktemp -d failed under TMPDIR=${TMPDIR:-/tmp} — create that directory first." >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0

export FIX="$TMP/fix"
mkdir -p "$TMP/bin"

# --- gh stub -----------------------------------------------------------------
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
# Minimal `gh` for required-checks.sh. Answers from $FIX; absent fixture = absent thing.
has() { local n="$1"; shift; for a in "$@"; do [ "$a" = "$n" ] && return 0; done; return 1; }

case "${1:-}" in
  pr)
    case "${2:-}" in
      view)
        # THREE different `pr view` calls now reach this stub: required-checks.sh asks
        # for a TSV of PR facts, review-clearance.sh asks for the PR's own facts as
        # JSON, and pr-body-clearance.sh asks for the BODY as JSON. Branch on the field
        # list, not on argument position — and not on `comments`, which
        # review-clearance.sh no longer asks `pr view` for at all. `body` and `author`
        # are each wanted by exactly one caller; all three ask for headRefOid.
        if grep -q body <<<"$(printf '%s\n' "$@")"; then
          [ -f "$FIX/pr_body_json" ] || { echo "no PR" >&2; exit 1; }
          cat "$FIX/pr_body_json"
        elif grep -q headRepositoryOwner <<<"$(printf '%s\n' "$@")"; then
          [ -f "$FIX/pr_json" ] || { echo "no PR" >&2; exit 1; }
          f=""; p=""; for a in "$@"; do [ "$p" = --jq ] && f="$a"; p="$a"; done
          jq -r "$f" "$FIX/pr_json"
        elif grep -q author <<<"$(printf '%s\n' "$@")"; then
          [ -f "$FIX/pr_json" ] || { echo "no PR" >&2; exit 1; }
          cat "$FIX/pr_json"
        else
          [ -f "$FIX/pr_meta" ] || { echo "no PR" >&2; exit 1; }
          cat "$FIX/pr_meta"
        fi ;;
      checks)
        if has --required "$@"; then
          if [ -f "$FIX/platform_broken" ]; then
            # A transient failure. Real gh puts errors on stderr, same as the
            # no-required message — which is exactly why the two can't be told
            # apart by stream or exit code, only by text.
            echo "error connecting to api.github.com" >&2; exit 1
          elif [ -f "$FIX/platform_garbage" ]; then
            # Some other message entirely — a reworded gh, a proxy page, anything.
            echo "could not resolve to a Repository" >&2; exit 1
          elif [ -f "$FIX/platform_empty" ]; then
            if has --jq "$@"; then :; else echo '[]'; fi
          elif [ -f "$FIX/platform_names" ]; then
            # `platform_names` holds a REAL JSON array (built by jq in `platform()` below),
            # not pre-flattened text — the classify call (no --jq) cats it verbatim, and the
            # enumerate call (--jq '.[].name') is piped through a REAL jq, exactly as real
            # `gh --jq` would flatten it. A stub that instead special-cased its own
            # hardcoded name/output here would exercise the script's two-call shape without
            # ever running the jq flattening those two gh calls actually depend on.
            if has --jq "$@"; then
              [ -f "$FIX/platform_enum_broken" ] && { echo "boom" >&2; exit 1; }
              filter=""; prev=""
              for a in "$@"; do
                [ "$prev" = "--jq" ] && { filter="$a"; break; }
                prev="$a"
              done
              jq -r "$filter" "$FIX/platform_names"
            else
              cat "$FIX/platform_names"
            fi
          else
            # Real gh: this goes to STDERR and exits 1 (verified against a live repo
            # with no protection). The script must not confuse it with a failing
            # required check, nor with a query that errored.
            echo "no required checks reported on the 'topic' branch" >&2; exit 1
          fi
        else
          cat "$FIX/checks" 2>/dev/null
          # Real gh exits 8 when anything is pending, 1 on failure.
          grep -qv '^pass	' "$FIX/checks" 2>/dev/null && exit 8
        fi ;;
      diff)
        [ -f "$FIX/diff_fails" ] && { echo "no diff" >&2; exit 1; }
        cat "$FIX/diff" 2>/dev/null; exit 0 ;;
      *) echo "stub: unhandled pr $2" >&2; exit 99 ;;
    esac ;;
  api)
    # GraphQL FIRST: review-clearance.sh reads review THREADS there (SCHEMA.md clause 9;
    # `isResolved` exists on no REST endpoint), and `gh api graphql …` would otherwise fall
    # through to the declared-list branch below and be answered with a 404 — which the
    # sibling correctly reads as unreadable thread state and refuses at exit 2, turning
    # every clearing case in this file red for a reason none of them is about. Default is
    # no threads and no further page.
    if [ "${2:-}" = "graphql" ]; then
      [ -f "$FIX/threads_fail" ] && { echo "graphql: 502" >&2; exit 1; }
      t='{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}}'
      [ -f "$FIX/threads_json" ] && t="$(cat "$FIX/threads_json")"
      h="$(jq -r '.headRefOid // empty' "$FIX/pr_json" 2>/dev/null)"
      printf '%s' "$t" | jq -c --arg h "$h" '.data.repository.pullRequest.headRefOid //= $h'; exit 0
    fi
    if [ "${2:-}" = "repos/acme/widgets" ]; then
      [ -f "$FIX/repo_fails" ] && { echo "gh: HTTP 502" >&2; exit 1; }
      filter=""; prev=""
      for a in "$@"; do [ "$prev" = "--jq" ] && { filter="$a"; break; }; prev="$a"; done
      { cat "$FIX/repo_json" 2>/dev/null || echo '{"default_branch":"main"}'; } | jq -r "$filter"; exit 0
    fi
    # What the base branch requires, reported or not: its rules, then its classic protection.
    # Real gh applies --jq to a good answer only; on an HTTP error the BODY goes to stdout
    # and `gh: <message> (HTTP <code>)` to stderr. `<kind>_fails` holds "<code> <message>".
    case "$*" in
      *repos/acme/widgets/rules/branches/*|*repos/acme/widgets/branches/*)
        kind=classic; body='{"protected":false,"protection":{"enabled":false,"required_status_checks":{"enforcement_level":"off","contexts":[]}}}'
        case "$*" in */rules/branches/*) kind=rules; body='[]' ;; esac
        printf '%s\n' "$*" >> "$FIX/platform_calls"
        if [ -f "$FIX/${kind}_fails" ]; then
          read -r code msg < "$FIX/${kind}_fails"
          printf '{"message":"%s","status":"%s"}\n' "$msg" "$code"
          echo "gh: $msg (HTTP $code)" >&2; exit 1
        fi
        [ -f "$FIX/${kind}_json" ] && body="$(cat "$FIX/${kind}_json")"
        filter=""; prev=""
        for a in "$@"; do [ "$prev" = "--jq" ] && { filter="$a"; break; }; prev="$a"; done
        jq -r "$filter" <<<"$body" || exit 1
        exit 0 ;;
    esac
    # Three endpoints reach this stub. review-clearance.sh reads the REVIEW OBJECTS
    # (the only place a review's state and commit_id exist) and the ISSUE COMMENTS —
    # separately and paginated, because `gh pr view --json comments` answers one page and
    # the artifact that must never be lost is a refusal, which is a comment.
    # required-checks.sh reads the declared list out of the repo's contents.
    case "$*" in
      */pulls/*/reviews*|*/issues/*/comments*|*/pulls/*/commits*)
        src="$FIX/reviews_json"
        case "$*" in */issues/*/comments*) src="$FIX/comments_json" ;; esac
        case "$*" in */pulls/*/commits*) src="$FIX/commits_json"
          jq -n --slurpfile p "$FIX/pr_json" '[{sha: $p[0].headRefOid}]' > "$src" 2>/dev/null ;; esac
        [ -f "$src" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
        filter=""; prev=""
        for a in "$@"; do
          [ "$prev" = "--jq" ] && { filter="$a"; break; }
          prev="$a"
        done
        if [ -n "$filter" ]; then jq -r "$filter" "$src"
        else cat "$src"; fi
        exit 0 ;;
    esac
    # Real gh prints the error BODY to stdout on a 404 and only the summary to
    # stderr — reproduce that, or the script's "did the fetch work" logic is untested.
    [ -f "$FIX/declared" ] || {
      echo '{"message":"Not Found","documentation_url":"https://docs.github.com/rest","status":"404"}'
      echo "gh: Not Found (HTTP 404)" >&2
      exit 1
    }
    cat "$FIX/declared" ;;
  *) echo "stub: unhandled $1" >&2; exit 99 ;;
esac
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"
mkdir -p "$TMP/bundle"; printf '{}\n' > "$TMP/bundle/instance.config.json"
export CLAUDE_PROJECT_DIR="$TMP/bundle"

HEAD_SHA="0c2592f7bb98d3de9a7a181d1762dfcaf80785d9"
HAVE_JQ=0; command -v jq >/dev/null 2>&1 && HAVE_JQ=1

# A cleared PR by default. Clearance is now asked for on EVERY pull request, so a fixture
# with no reviewer artifact would make every "-> clear" case below refuse for a reason
# none of them is about. `reviewer_pr` replaces it where the absent review is the point
# being tested.
#
# IT CARRIES A BODY, and that is not decoration: an empty-bodied APPROVED clears through the
# HELD route alone, so with one as the default fixture almost every positive case in this
# file exercised that one branch and neither of the two the caller actually depends on. This
# is a submitted review object at the head WITH content — route A, end to end.
reviewed_pr() {
  [ "$HAVE_JQ" = 1 ] || return 0
  jq -n --arg h "$HEAD_SHA" \
    '{url:"https://github.com/acme/widgets/pull/42", number:42, headRefOid:$h,
      author:{login:"dev"}, mergeable:"MERGEABLE", mergeStateStatus:"CLEAN"}' > "$FIX/pr_json"
  printf '[]\n' > "$FIX/comments_json"
  jq -n --arg h "$HEAD_SHA" \
    '[{user:{login:"coderabbitai"}, state:"APPROVED", commit_id:$h,
       body:"**Actionable comments posted: 0**"}]' \
    > "$FIX/reviews_json"
}

# The PR's BODY, as pr-body-clearance.sh reads it (precondition 3). The default is a
# CONFORMING one for the same reason `reviewed_pr` carries a review: clearance is asked
# for on every pull request, so a fixture with a malformed body would make every
# "-> clear" case below refuse for a reason none of them is about. `pr_body` overrides it
# where the body is the point being tested.
CONFORMING_BODY='## Description
Adds the thing, and the harness covers it.

Verified: `a.test.sh` 3/0 on [run 1](https://example.invalid/actions/runs/1).

### Criteria (1 ✓ / 0 ✗)

| Criterion | ✓ | Verified by |
|---|---|---|
| it works | ✓ | `a.test.sh` 3/0 |

### Decided without asking

none — every choice is named by a criterion.'

pr_body() { # <body text> — at <head>, defaulting to whatever pr_meta says
  [ "$HAVE_JQ" = 1 ] || return 0
  jq -n --arg h "${2:-$HEAD_SHA}" --arg b "$1" \
    '{url:"https://github.com/acme/widgets/pull/42", number:42, headRefOid:$h,
      body:$b}' > "$FIX/pr_body_json"
}

setup() { # start from: a readable, REVIEWED PR with a conforming body, no protection,
          # no declared list, no diff
  rm -rf "$FIX"; mkdir -p "$FIX"
  printf 'https://github.com/acme/widgets/pull/42\tmain\t%s\n' "$HEAD_SHA" > "$FIX/pr_meta"
  : > "$FIX/checks"
  reviewed_pr
  pr_body "$CONFORMING_BODY"
}

checks() { printf '%s\n' "$@" > "$FIX/checks"; }        # each arg: "bucket<TAB>name"
declared() { printf '%s\n' "$@" > "$FIX/declared"; }
platform() { jq -n --args '[$ARGS.positional[] | {name: ., bucket: "pass"}]' -- "$@" > "$FIX/platform_names"; }
diff_files() { printf '%s\n' "$@" > "$FIX/diff"; }

expect() { # <name> <expected-rc> [extra args to the script...]
  local name="$1" want="$2"; shift 2
  local out rc
  out="$("$SCRIPT" 42 "$@" 2>&1)"; rc=$?
  if [ "$rc" -eq "$want" ]; then
    printf '  PASS  %-56s (rc=%s)\n' "$name" "$rc"; pass=$((pass+1))
  else
    printf '  FAIL  %-56s expected rc=%s got rc=%s\n' "$name" "$want" "$rc"
    printf '        output: %s\n' "$(head -3 <<<"$out" | tr '\n' '|')"
    fail=$((fail+1))
  fi
  LAST_OUT="$out"
}

says() { # <name> <substring> — assert against the previous expect()'s output
  if grep -Fq "$2" <<<"$LAST_OUT"; then
    printf '  PASS  %-56s\n' "$1"; pass=$((pass+1))
  else
    printf '  FAIL  %-56s missing %s in: %s\n' "$1" "$2" "$(head -2 <<<"$LAST_OUT" | tr '\n' '|')"
    fail=$((fail+1))
  fi
}

if [ "$HAVE_JQ" != 1 ]; then
  echo "jq is required to run this test (the script's sibling needs it too)"; exit 2
fi

echo "== required-checks gate =="

# --- nothing to enforce: the authority is not exercisable --------------------
setup; checks "pass	Build"
expect "no protection, no declared list -> not exercisable" 3
says   "  ...and says which file it looked for" "$(printf '.github/required-checks.txt')"

setup; checks "pass	Build"; declared "# only a comment" "" "   "
expect "declared list empty after parsing -> not exercisable" 3

# --- declared fallback: the happy path ---------------------------------------
setup
checks "pass	Build, Lint & Format" "pass	Unit Tests (vitest)" "pass	CodeRabbit"
declared "# what must be green before an autonomous merge" "Build, Lint & Format" "" "Unit Tests (vitest)"
expect "declared list, all green -> clear" 0
says   "  ...and reports the declared source" "source: declared"
says   "  ...and says a review cleared it too" "a review clears"

# --- declared fallback: every way it must refuse -----------------------------
setup
checks "pass	Build, Lint & Format"
declared "Build, Lint & Format" "Unit Tests (vitest)"
expect "declared name never reported (renamed) -> refuse" 1
says   "  ...and names the drifted check" "Unit Tests (vitest): not reported"
says   "  ...and says what to do next, never bypass" "surface the PR to"
says   "  ...and forbids merging around it" "Do NOT merge around this gate"

setup; checks "fail	Build" "pass	Other"; declared "Build"
expect "declared check failing -> refuse" 1

setup; checks "pending	Build"; declared "Build"
expect "declared check pending -> refuse" 1

setup; checks "skipping	Build"; declared "Build"
expect "declared check skipped -> refuse (skipped is not passed)" 1

setup; checks "pass	Build" "fail	Build"; declared "Build"
expect "same name reported twice, one failing -> refuse" 1

# --- the gate cannot clear a PR that rewrites the gate -----------------------
setup
checks "pass	Build"; declared "Build"; diff_files "src/app.ts" ".github/required-checks.txt"
expect "PR edits the declared list -> human decision" 4

GATES="$(sed -n '/^GATE_FILES="$/,/^"$/p' "$SCRIPT" | grep -v '"')"
[ "$(grep -c . <<<"$GATES")" -ge 19 ] || { echo "  FAIL  GATE_FILES parsed to $(grep -c . <<<"$GATES") entries"; fail=$((fail+1)); }
for f in $GATES; do
  setup; checks "pass	Build"; declared "Build"; diff_files "$f"
  expect "PR edits only $f -> human decision" 4
  says   "  ...and names it" "edits the merge gate itself ($f)"
done

setup; checks "pass	Build"; declared "Build"; diff_files "src/app.ts" "plugin/core/brand_new.py"
expect "PR adds a core file GATE_FILES names only by its plugin/core/ prefix -> human decision" 4
says   "  ...and names it" "edits the merge gate itself (plugin/core/brand_new.py)"
setup; checks "pass	Build"; declared "Build"; diff_files "docs/plugin/core/notes.md" "plugin/corelib/x.py" "plugin/core"
expect "a path that only contains or resembles the prefix -> unaffected" 0

setup; checks "pass	Build"; declared "Build"; diff_files "src/app.ts" "README.md"
expect "PR touches unrelated files -> unaffected" 0

# --- ...unless the owning project's mode lets the loop merge it ---------------
GRANT="$(dirname "$SCRIPT")/gate-file-grant.sh"
RECEIPT="$(dirname "$SCRIPT")/clearance-receipt.sh"
GB="$TMP/gate-bundle"
export CLAUDE_CONFIG_DIR="$TMP/cfg"
gate_project() { # <slug> <autonomy> — a project whose task names acme/widgets#42
  mkdir -p "$GB/projects/$1/tasks"
  printf -- '---\ntype: Project\ntitle: "%s"\nautonomy: %s\n---\n' "$1" "$2" > "$GB/projects/$1/project.md"
  printf -- '---\ntype: Task\ntitle: "t"\nstatus: in-review\npr: [ https://github.com/acme/widgets/pull/42 ]\n---\n' > "$GB/projects/$1/tasks/task-001.md"
}
gate_commit() { git -C "$GB" add -A >/dev/null 2>&1; git -C "$GB" -c user.email=t@example.com -c user.name=t commit -q -m fixture >/dev/null 2>&1; }
gate_bundle() { # <autonomy> — a committed bundle with the capability file at its root
  rm -rf "$GB"; mkdir -p "$GB"
  printf '{}\n' > "$GB/instance.config.json"
  printf '# Mode: `yolo`\n## Merge under `yolo`\nmerges-gate-files: yolo\n' > "$GB/AUTONOMY.md"
  git -C "$GB" init -q >/dev/null 2>&1
  gate_project p "$1"; gate_commit
}
gate_case() { # <name> <expected rc> — the gate run from inside the fixture bundle
  local name="$1" want="$2"
  CLAUDE_PROJECT_DIR="$GB" expect "$name" "$want"
}
marked() { "$RECEIPT" gate-files --bundle "$GB" --repo acme/widgets --pr 42 --head "$HEAD_SHA" >/dev/null 2>&1; echo $?; }
is() { if [ "$2" = "$3" ]; then printf '  PASS  %-56s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-56s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

for f in plugin/scripts/required-checks.sh plugin/scripts/step4-hold.sh plugin/core/config.schema.json; do
  gate_bundle yolo; setup; checks "pass	Build"; declared "Build"; diff_files "src/app.ts" "$f"
  gate_case "yolo project, PR edits $f -> clear" 0
  says   "  ...and says the mode lets the loop merge it" "lets the loop merge it"
  is     "  ...and its receipt marks the gate-file hit" "$(marked)" 0
  is     "  ...naming the gate path" "$("$RECEIPT" gate-files --bundle "$GB" --repo acme/widgets --pr 42 --head "$HEAD_SHA" 2>/dev/null)" "$f"
done
gate_bundle yolo; setup; checks "pass	Build"; declared "Build"; diff_files "src/app.ts"
gate_case "yolo project, no gate file -> clear" 0
is     "  ...and its receipt carries no gate-file mark" "$(marked)" 1

CORE="$(sed -n '/^CORE="$/,/^"$/p' "$GRANT" | grep -v '"')"
is "the never-delegated core parses to 15 paths" "$(grep -c . <<<"$CORE")" 15
for f in $CORE; do
  gate_bundle yolo; setup; checks "pass	Build"; declared "Build"; diff_files "plugin/scripts/step4-hold.sh" "$f"
  gate_case "yolo project, PR edits core $f -> human decision" 4
  says   "  ...and names it" "$f decides the merge itself"
  is     "  ...and no receipt is written" "$(marked)" 1
  is     "  ...and it is a GATE_FILES entry" "$(grep -cxF "$f" <<<"$GATES")" 1
done
gate_bundle yolo; setup; checks "pass	Build"; declared "Build"; diff_files "src/app.ts" ".github/required-checks.txt"
gate_case "yolo project, PR edits the declared list -> human decision" 4

gate_bundle gated; setup; checks "pass	Build"; declared "Build"; diff_files "plugin/scripts/step4-hold.sh"
gate_case "gated project, PR edits a gate file -> human decision" 4
gate_bundle yolo; rm -f "$GB/AUTONOMY.md"; setup; checks "pass	Build"; declared "Build"; diff_files "plugin/scripts/step4-hold.sh"
gate_case "yolo project, no AUTONOMY.md (companion uninstalled) -> human decision" 4
gate_bundle yolo; printf '# Mode: `yolo`\n## Merge under `yolo`\n' > "$GB/AUTONOMY.md"
setup; checks "pass	Build"; declared "Build"; diff_files "plugin/scripts/step4-hold.sh"
gate_case "an AUTONOMY.md that does not declare the gate-file merge -> human decision" 4
gate_bundle yolo; gate_project q gated; gate_commit
setup; checks "pass	Build"; declared "Build"; diff_files "plugin/scripts/step4-hold.sh"
gate_case "two owning projects, one gated -> human decision" 4
says   "  ...and says the modes differ" "different autonomy modes"
gate_bundle gated; gate_project p yolo
setup; checks "pass	Build"; declared "Build"; diff_files "plugin/scripts/step4-hold.sh"
gate_case "yolo in the working tree only, gated at the committed HEAD -> human decision" 4
gate_bundle yolo; printf -- '---\ntype: Project\ntitle: "p"\n---\nautonomy: yolo\n' > "$GB/projects/p/project.md"; gate_commit
setup; checks "pass	Build"; declared "Build"; diff_files "plugin/scripts/step4-hold.sh"
gate_case "autonomy: yolo below the frontmatter -> human decision" 4
gate_bundle yolo; rm -rf "$GB/projects"; gate_commit
setup; checks "pass	Build"; declared "Build"; diff_files "plugin/scripts/step4-hold.sh"
gate_case "no task names the PR -> human decision" 4
setup; checks "pass	Build"; declared "Build"; diff_files "plugin/scripts/step4-hold.sh"
out="$(cd "$TMP" && env -u CLAUDE_PROJECT_DIR "$SCRIPT" 42 2>&1)"; rc=$?
is "no bundle resolves -> human decision" "$rc" 4

# --- and every other precondition still decides a gate-file PR ----------------
gate_bundle yolo; setup; checks "fail	Build"; declared "Build"; diff_files "plugin/scripts/step4-hold.sh"
gate_case "yolo gate-file PR, required check failing -> refuse" 1
is     "  ...and no receipt is written" "$(marked)" 1
gate_bundle yolo; setup; checks "pass	Build"; declared "Build"; diff_files "plugin/scripts/step4-hold.sh"
printf '[]\n' > "$FIX/reviews_json"
gate_case "yolo gate-file PR, no review at the head -> refuse" 1
is     "  ...and no receipt is written" "$(marked)" 1
gate_bundle yolo; setup; checks "pass	Build"; declared "Build"; diff_files "plugin/scripts/step4-hold.sh"
pr_body "no criteria table here"
gate_case "yolo gate-file PR, body without its criteria table -> refuse" 1
is     "  ...and no receipt is written" "$(marked)" 1

setup; checks "pass	Build"; declared "Build"; : > "$FIX/diff_fails"
expect "cannot list the PR's files -> refuse, not clear" 2

# --- platform protection wins, and is never confused with 'nothing required' --
setup
platform "Build" "E2E"
checks "pass	Build" "pass	E2E"
declared "A check nobody reports"          # would refuse if the fallback were used
expect "platform set present -> platform wins over declared" 0
says   "  ...and reports the platform source" "source: platform"

setup
platform "Build"
checks "fail	Build"
declared "Something that passes"           # must NOT rescue a failing platform check
expect "platform check failing -> refuse, no fallback to declared" 1

# An unreadable platform is NOT an unprotected one. Every case below has a declared
# list that would clear — the gate must refuse anyway, because falling back here
# would swap protection we failed to read for a list that may be weaker.
setup
: > "$FIX/platform_broken"
checks "pass	Build"; declared "Build"
expect "platform probe errors (no output) -> refuse, no fallback" 2

setup
: > "$FIX/platform_garbage"
checks "pass	Build"; declared "Build"
expect "platform probe answers something unrecognised -> refuse" 2
says   "  ...and shows what it got" "could not resolve to a Repository"

setup
platform "Build"; : > "$FIX/platform_enum_broken"
checks "pass	Build"; declared "Build"
expect "protection answered but names unreadable -> refuse" 2

# ...but an EMPTY required set is a real answer, not a failure: protection exists and
# requires nothing, so the declared list is allowed to speak.
setup
: > "$FIX/platform_empty"
checks "pass	Build"; declared "Build"
expect "protection requires nothing -> declared list may answer" 0
says   "  ...via the declared source" "source: declared"

# --- a required check that has not reported yet is pending, never "none required" ---
# `gh pr checks --required` lists only what has already reported, so it says "no required
# checks" while a required job (an aggregate that starts last) is not queued yet. Every case
# down to the free plan carries a declared list that would clear.
ruleset() { # <context>... — the base branch's rules, a non-check rule among them
  jq -n --args '[{type:"deletion"}, {type:"required_status_checks",
    parameters:{required_status_checks:[$ARGS.positional[] | {context:.}]}}]' -- "$@" > "$FIX/rules_json"
}
classic() { # <context>... — classic protection, as GET /branches/<b> shows it to a non-admin
  jq -n --args '{protected:true, protection:{enabled:true,
    required_status_checks:{enforcement_level:"non_admins", contexts:$ARGS.positional}}}' -- "$@" > "$FIX/classic_json"
}

setup; ruleset "checks-ok"; checks "pass	Build"; declared "Build"
expect "a ruleset requires a check not reported yet -> hold" 1
says   "  ...naming it as pending" "checks-ok: pending, not reported yet"
says   "  ...from the platform, not the declared list" "source: platform"
expect "  ...--checks-only holds too" 1 --checks-only

setup; classic "checks-ok"; checks "pass	Build"; declared "Build"
expect "classic protection requires a check not reported yet -> hold" 1
says   "  ...naming it as pending" "checks-ok: pending, not reported yet"

setup; ruleset "from-rules"; classic "from-classic"; checks "pass	Build"; declared "Build"
expect "both require one -> hold" 1
says   "  ...naming the ruleset's" "from-rules: pending"
says   "  ...and the classic one" "from-classic: pending"

setup; : > "$FIX/platform_empty"; ruleset "checks-ok"; checks "pass	Build"; declared "Build"
expect "an empty JSON answer is confirmed the same way -> hold" 1

setup; ruleset "checks-ok"; checks "pass	Build" "pass	checks-ok"
expect "the check reports green between the two reads -> clear" 0
says   "  ...on the platform's set" "source: platform"
setup; ruleset "checks-ok"; checks "pass	Build" "fail	checks-ok"
expect "  ...or reports red -> refuse" 1
says   "  ...with its colour, not as pending" "checks-ok: fail"

setup; ruleset; classic; checks "pass	Build"
expect "rules and protection that require no check -> not exercisable" 3
says   "  ...said as before" "not-exercisable: no required checks"
setup; ruleset; classic; checks "pass	Build"; declared "Build"
expect "  ...and the declared list may answer" 0
says   "  ...via the declared source" "source: declared"

# A failed read is unknown, whichever of the two fails and whatever the other one said.
for why in "502 Bad Gateway" "403 Resource not accessible by personal access token" \
           "403 API rate limit exceeded" "404 Not Found"; do
  for kind in rules classic; do
    setup; echo "$why" > "$FIX/${kind}_fails"; checks "pass	Build"; declared "Build"
    expect "$kind read answers ${why%% *} (${why#* }) -> unknown" 2
    says   "  ...showing what it got" "${why#* } (HTTP ${why%% *})"
  done
done
setup; echo "502 Bad Gateway" > "$FIX/rules_fails"; checks "pass	Build"
expect "an unreadable platform and no declared list -> unknown, not 3" 2
setup; ruleset "checks-ok"; echo "502 Bad Gateway" > "$FIX/classic_fails"; checks "pass	Build" "pass	checks-ok"
expect "the ruleset's check is green, the classic half unread -> unknown" 2
for junk in '{"message":"ok"}' 'null'; do
  setup; echo "$junk" > "$FIX/rules_json"; checks "pass	Build"; declared "Build"
  expect "rules answer $junk with HTTP 200 -> unknown" 2
  setup; echo "$junk" > "$FIX/classic_json"; checks "pass	Build"; declared "Build"
  expect "classic answers $junk with HTTP 200 -> unknown" 2
done

# A private repo on the free plan cannot enforce anything: unchanged, the declared list answers.
for plan in "Pro" "Team"; do
  setup; echo "403 Upgrade to GitHub $plan or make this repository public to enable this feature." > "$FIX/rules_fails"
  classic "left from a paid plan"; checks "pass	Build"; declared "Build"
  expect "free plan (Upgrade to GitHub $plan) -> the declared list answers" 0
  says   "  ...via the declared source" "source: declared"
  rm -f "$FIX/declared"
  expect "  ...and with no declared list -> not exercisable" 3
done

setup; printf 'https://github.com/acme/widgets/pull/42\trelease/1#x\t%s\n' "$HEAD_SHA" > "$FIX/pr_meta"
ruleset "checks-ok"
expect "a base branch with / and # in its name is read whole -> hold" 1 --checks-only
LAST_OUT="$(cat "$FIX/platform_calls" 2>/dev/null)"
says   "  ...encoded in the rules path" "repos/acme/widgets/rules/branches/release%2F1%23x"
says   "  ...and in the classic one" "repos/acme/widgets/branches/release%2F1%23x"

# One required check that has reported does not mean every one has: gh lists the first and
# says nothing about the second, so both reads run whatever gh answered.
partly() { setup; platform "Build"; checks "pass	Build"; declared "Build"; }

partly; ruleset "Build" "checks-ok"
expect "one required check green, the ruleset's other not reported -> hold" 1
says   "  ...naming the missing one as pending" "checks-ok: pending, not reported yet"
says   "  ...from the platform" "source: platform"
LAST_OUT="named=$(grep -c '^  - ' <<<"$LAST_OUT")"
says   "  ...and only that one" "named=1"
expect "  ...--checks-only holds too" 1 --checks-only

partly; classic "Build" "checks-ok"
expect "one green, classic protection's other not reported -> hold" 1
says   "  ...naming the missing one as pending" "checks-ok: pending, not reported yet"

partly; platform "Build" "Lint"; checks "pass	Build" "fail	Lint"; ruleset "Build" "Lint" "checks-ok"
expect "one green, one red, one not reported -> refuse" 1
says   "  ...the red one by its colour" "Lint: fail"
says   "  ...the missing one as pending" "checks-ok: pending, not reported yet"

partly; ruleset "Build" "checks-ok"; classic "Build"; checks "pass	Build" "pass	checks-ok"
expect "every required check green -> clear" 0
says   "  ...each counted once, whoever names it" "ok: 2 required check(s) pass"
LAST_OUT="calls=$(grep -c '^api ' "$FIX/platform_calls" 2>/dev/null)"
says   "  ...after one read of each" "calls=2"

partly
expect "a check gh lists stays required where neither read names it -> clear" 0
says   "  ...on the platform's set" "source: platform"
partly; checks "fail	Build"
expect "  ...and still refuses when red" 1

for kind in rules classic; do
  partly; echo "502 Bad Gateway" > "$FIX/${kind}_fails"
  expect "one green, the $kind read fails -> unknown" 2
  says   "  ...showing what it got" "Bad Gateway (HTTP 502)"
done
partly; echo "403 Upgrade to GitHub Pro or make this repository public to enable this feature." > "$FIX/rules_fails"
expect "a free plan's 403 leaves the set gh listed -> clear" 0
says   "  ...on the platform's set" "source: platform"
partly; ruleset "Build" "checks-ok"
echo "403 Upgrade to GitHub Pro or make this repository public to enable this feature." > "$FIX/classic_fails"
expect "...and never drops a name the rules gave -> hold" 1
says   "  ...naming it" "checks-ok: pending, not reported yet"

# --- head pinning -------------------------------------------------------------
setup; checks "pass	Build"; declared "Build"
expect "head matches the verified SHA -> clear" 0 --head "$HEAD_SHA"

setup; checks "pass	Build"; declared "Build"
expect "head moved since verification -> refuse" 1 --head "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"

# --- environment failures fail closed, not open -------------------------------
setup; rm -f "$FIX/pr_meta"; declared "Build"
expect "PR unreadable -> error, never a clearance" 2

setup; checks "pass	Build"; declared "Build"
expect "unknown option -> usage error" 2 --nope

# --- a green required set is never enough on its own --------------------------
# The failure this whole section exists for: three PRs in one tick, all three with a
# green reviewer check, one reviewed and two refused — and the two refusals merged.
FIXTURES="$(cd "$(dirname "$0")" && pwd)/fixtures/reviewer"
CR_CLEAN="$FIXTURES/clean-review.pr29.md"      # a real review, recorded verbatim
CR_REFUSAL="$FIXTURES/rate-limit-refusal.pr30.md"  # "Review limit reached", ditto
CR_HEAD="8f40f2ed565a31e141f5ae54a6935ad0810314c4"   # the head #29 was reviewed at

reviewer_pr() { # <body-file>|"" — the artifacts review-clearance.sh will read
  printf 'https://github.com/acme/widgets/pull/42\tmain\t%s\n' "$CR_HEAD" > "$FIX/pr_meta"
  printf '[]\n' > "$FIX/reviews_json"
  jq -n --arg h "$CR_HEAD" \
    '{url:"https://github.com/acme/widgets/pull/42", number:42, headRefOid:$h,
      author:{login:"dev"}, mergeable:"MERGEABLE", mergeStateStatus:"CLEAN"}' > "$FIX/pr_json"
  # It moves the head, so the PR-body fixture has to follow it or precondition 3 refuses
  # on a stale head in every case this helper sets up.
  pr_body "$CONFORMING_BODY" "$CR_HEAD"
  if [ -n "${1:-}" ]; then
    jq -n --rawfile b "$1" '[{user:{login:"coderabbitai"}, body:$b}]' > "$FIX/comments_json"
  else
    printf '[]\n' > "$FIX/comments_json"
  fi
}

setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$CR_CLEAN"
expect "required reviewer check + a real review -> clear" 0

# A reviewers list: every listed login at the head, and no other review stands in for one.
if [ "$HAVE_JQ" = 1 ] && "$(dirname "$SCRIPT")/loopd-python" --no-write >/dev/null 2>&1; then
  printf '%s\n' '{"reviewers": {"acme/widgets": [{"login": "example-bot[bot]", "trigger": "@example-bot review"},
    {"login": "example-user-008", "trigger": "@example-user-008 review"}]}}' > "$CLAUDE_PROJECT_DIR/instance.config.json"
  listed() { jq -n --arg h "$HEAD_SHA" '[$ARGS.positional[] | {user:{login:.}, state:"COMMENTED", commit_id:$h,
    body:"**Actionable comments posted: 0**"}]' --args "$@" > "$FIX/reviews_json"; }
  setup; checks "pass	Build"; declared "Build"; listed example-bot[bot] example-user-008
  expect "a reviewers list, both logins reviewed the head -> clear" 0
  setup; checks "pass	Build"; declared "Build"; listed example-bot[bot] coderabbitai
  expect "...one listed login and CodeRabbit -> no clearance (--clear unread here)" 2
  says   "  ...naming the missing reviewer" "example-user-008"
  setup; checks "pass	Build"; declared "Build"; listed example-user-008
  expect "...the second listed login alone -> no clearance" 2
  printf '%s\n' '{"reviewers": {"acme/widgets": {"mode": "first", "reviewers": [{"login": "example-bot[bot]", "trigger": "@example-bot review"},
    {"login": "example-user-008", "trigger": "@example-user-008 review"}]}}}' > "$CLAUDE_PROJECT_DIR/instance.config.json"
  setup; checks "pass	Build"; declared "Build"; listed example-user-008
  expect "a first list, the second listed login alone reviewed the head -> clear" 0
  setup; checks "pass	Build"; declared "Build"; listed example-bot[bot]
  expect "...the first listed login alone -> clear" 0
  setup; checks "pass	Build"; declared "Build"; listed coderabbitai
  expect "...no listed login, only CodeRabbit -> no clearance (--clear unread here)" 2
  W="$TMP/wrapped"; mkdir -p "$W/scripts"
  for f in "$(dirname "$SCRIPT")"/*; do ln -s "$f" "$W/scripts/$(basename "$f")"; done
  ln -s "$(dirname "$SCRIPT")/../core" "$W/core"; rm "$W/scripts/review-clearance.sh"
  { echo '#!/usr/bin/env bash'; echo 'case " $* " in *" --reviewer example-bot "*) exit 2 ;; esac'
    printf 'exec %q "$@"\n' "$(dirname "$SCRIPT")/review-clearance.sh"; } > "$W/scripts/review-clearance.sh"
  chmod +x "$W/scripts/review-clearance.sh"
  setup; checks "pass	Build"; declared "Build"; listed example-bot[bot] example-user-008
  SCRIPT="$W/scripts/required-checks.sh" expect "a first list, the first login unreadable (2), the second reviewed -> clear" 0
  setup; checks "pass	Build"; declared "Build"; listed coderabbitai
  SCRIPT="$W/scripts/required-checks.sh" expect "...the first login unreadable (2), no other review -> unknown" 2
  printf '{}\n' > "$CLAUDE_PROJECT_DIR/instance.config.json"
elif [ -n "${GITHUB_ACTIONS:-}" ]; then printf '  FAIL  a reviewers list: no Python 3.15 — required in CI\n'; fail=$((fail+1))
else printf '  SKIP  a reviewers list: no Python 3.15 or newer\n'; fi

# THE OTHER WAY A GREEN CHECK AND A REAL REVIEW STILL DO NOT CLEAR: SCHEMA.md clause 9.
# The same recorded review that clears one case above, with a reviewer-authored thread left
# unresolved — the sibling answers 6, and this gate refuses. The advice is what makes 6
# worth its own code: exit 4 means ask for a review, exit 6 means DO NOT, you have one.
open_thread() { # <isResolved> [<login>]
  jq -n --argjson r "$1" --arg l "${2:-coderabbitai}" \
    '{data:{repository:{pullRequest:{reviewThreads:{pageInfo:{hasNextPage:false},
       nodes:[{isResolved:$r, path:"plugin/scripts/run.sh", line:42,
               comments:{nodes:[{author:{login:$l},
                                 url:"https://example.invalid/t/1",
                                 body:"`$dir` is unquoted here."}]}}]}}}}}' \
    > "$FIX/threads_json"
}
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$CR_CLEAN"; open_thread false
expect "a REAL review, but a reviewer thread left unresolved -> refuse" 1
says   "  ...naming the unresolved thread"            "plugin/scripts/run.sh:42"
says   "  ...and telling the caller not to re-request" "do NOT request another one"
# The control: the identical fixture with the thread resolved clears, so the case above
# is measuring thread state and not the fixture.
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$CR_CLEAN"; open_thread true
expect "...and the same fixture with the thread RESOLVED -> clear" 0
# The yolo self-merge reads every non-author thread, not only the clearing reviewer's.
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$CR_CLEAN"; open_thread false example-user-007
expect "a real review, a thread from another account left open -> refuse" 1
says   "  ...naming the --threads refusal" "review-clearance.sh --threads exit 6"
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$CR_CLEAN"; open_thread false dev
expect "...while the PR author's own open thread clears" 0

# After the last round: where review-clearance refuses, review-next.sh --clear may still
# clear the review half. A copy of the scripts with that one sibling stubbed, so each case
# asks only how required-checks.sh wires the answer (review-next.test.sh drives the answer).
NB="$TMP/nextbundle"; mkdir -p "$NB"; printf '{}\n' > "$NB/instance.config.json"
SC="$TMP/scripts"; cp -R "$(dirname "$SCRIPT")" "$SC"
cat > "$SC/review-next.sh" <<'STUB'
#!/usr/bin/env bash
echo "--clear asked: $*" >> "$FIX/next_calls"
[ -f "$FIX/next_unknown" ] && { echo "review-next: the review threads at X are unread — holding" >&2; echo hold; exit 2; }
[ -f "$FIX/next" ] || { echo "review-next: hold for the human: the fix after the last round changes 301 lines since X, over reviewFixMaxLines (300)" >&2; exit 1; }
cat "$FIX/next"
STUB
chmod +x "$SC/review-next.sh"
next_case() { # <name> <expected rc> — run the copied gate
  local out rc
  out="$(CLAUDE_PROJECT_DIR="$NB" "$SC/required-checks.sh" 42 2>&1)"; rc=$?
  if [ "$rc" -eq "$2" ]; then printf '  PASS  %-56s (rc=%s)\n' "$1" "$rc"; pass=$((pass+1))
  else printf '  FAIL  %-56s expected rc=%s got rc=%s\n' "$1" "$2" "$rc"
       printf '        output: %s\n' "$(head -3 <<<"$out" | tr '\n' '|')"; fail=$((fail+1)); fi
  LAST_OUT="$out"
}
stale_review() { # a CodeRabbit review object one commit back: review-clearance exit 4 at the head
  reviewer_pr ""
  jq -n --rawfile b "$CR_CLEAN" '[{user:{login:"coderabbitai"}, state:"COMMENTED",
    commit_id:"1111111111111111111111111111111111111111", body:$b}]' > "$FIX/reviews_json"
}
setup; checks "pass	Build" "fail	CodeRabbit"; declared "Build"; stale_review; echo last-round > "$FIX/next"
next_case "exit 4 past the last round, --clear says last-round -> clear" 0
says "  ...naming the waiver" "cleared by review-next.sh --clear (last-round)"
setup; checks "pass	Build" "fail	CodeRabbit"; declared "Build"; stale_review; rm -f "$FIX/next"
next_case "...over the cap, --clear holds -> refuse" 1
says "  ...surfacing the hold reason with both numbers" "changes 301 lines since X, over reviewFixMaxLines (300)"
says "  ...and the exit 4 it refused on" "review-clearance.sh exit 4"
setup; checks "pass	Build" "pending	CodeRabbit"; declared "Build"; reviewer_pr "$CR_REFUSAL"; echo qa-zero > "$FIX/next"
next_case "a refusal, pending CodeRabbit check not required, qa-zero -> clear" 0
setup; checks "pass	Build"; declared "Build"; reviewer_pr ""; echo zero-zero > "$FIX/next"
next_case "no reviewer signal (exit 3), zero-zero -> clear" 0
setup; checks "pass	Build"; declared "Build"; reviewer_pr ""; echo zero-zero > "$FIX/next"; : > "$FIX/threads_fail"
next_case "...the same, the thread read fails -> refuse as unknown" 2
rm -f "$FIX/threads_fail"
setup; checks "pass	Build" "fail	CodeRabbit"; declared "Build"; stale_review; echo last-round > "$FIX/next"
open_thread false
next_case "last-round, a thread left unresolved -> refuse" 1
setup; checks "pass	Build" "fail	CodeRabbit"; declared "Build"; stale_review; : > "$FIX/next_unknown"
next_case "--clear answers unknown (exit 2) -> 2, not the stale-review 1" 2
says "  ...passing its reason through" "the review threads at X are unread"
rm -f "$FIX/next_unknown"
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build"; reviewer_pr "$CR_CLEAN"; open_thread false
echo last-round > "$FIX/next"; : > "$FIX/next_calls"
next_case "exit 6 at the head is never asked about -> refuse" 1
LAST_OUT="calls=$(grep -c . "$FIX/next_calls")"
says "  ...--clear was not consulted" "calls=0"
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"; stale_review; echo last-round > "$FIX/next"
next_case "the host requires CodeRabbit's own check -> refuse, never waived" 1
says "  ...saying the host refuses it anyway" "The host itself requires that reviewer's check"
setup; checks "fail	Build" "pass	CodeRabbit"; declared "Build"; stale_review; echo last-round > "$FIX/next"
next_case "a red required check still refuses past the last round" 1

echo "== --checks-only: the required set's colours alone (review-next.sh --merge-row) =="
setup; checks "pass	Build"; declared "Build"; reviewer_pr ""; diff_files plugin/scripts/review-next.sh
expect "--checks-only: green, a gate-file edit and no review -> 0" 0 --checks-only
setup; checks "fail	Build"; declared "Build"
expect "--checks-only: a red required check -> 1" 1 --checks-only
setup; checks "pending	Build"; declared "Build"
expect "--checks-only: a pending required check -> 1" 1 --checks-only
setup
expect "--checks-only: no required set -> 3" 3 --checks-only
setup; checks "pass	Build"; declared "Build"; diff_files plugin/scripts/review-next.sh
expect "...while the full gate still refuses the gate-file edit -> 4" 4

setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$CR_REFUSAL"
expect "required reviewer check GREEN but the reviewer refused -> refuse" 1
says   "  ...and says a green check is not a review" "never that a review happened"
says   "  ...and quotes the refusal" "Review limit reached"
says   "  ...and names the reviewer-owned required check" "required, and reviewer-owned: CodeRabbit"

setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr ""
expect "required reviewer check green but nothing reviewed -> refuse" 1

setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$CR_CLEAN"; rm -f "$FIX/pr_json"
expect "reviewer state unreadable -> refuse as unknown, not as clear" 2

# --- the fifth round's three routes, driven to the sentence that authorises ---
# Each of these ended at `ok: N required check(s) pass` — the line a merge is taken from —
# while the reviewer's own refusal sat on the pull request, or while nobody was named as
# its author. They are driven from HERE, and not only against the clearance script, because
# this is the only place the outcome of getting it wrong is a merge.
#
# 1. AN INDENTED FENCE HID THE UNCONDITIONAL SENTINEL. The refusal side called an indented
#    ``` a fence and the clearing side did not, so a sentinel between two of them was
#    stripped out of the text the refusal tables read, while the review marker outside them
#    survived on the side that clears.
hidden_refusal="$TMP/refusal-behind-an-indented-fence.md"
{ printf '<!-- walkthrough_start -->\n'
  printf 'Reviewed %s.\n' "$CR_HEAD"
  printf '    ```\n    rate limited by coderabbit.ai\n    ```\n'; } > "$hidden_refusal"
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$hidden_refusal"
expect "a refusal behind an INDENTED fence -> refuse, never 'ok'" 1
says   "  ...quoting the sentinel a human can plainly read" "rate limited by coderabbit.ai"
# The control: the same indented block with no refusal in it still clears, so the case above
# fails for the refusal and not because indented text stopped being read at all.
harmless_block="$TMP/review-with-an-indented-block.md"
{ printf '<!-- walkthrough_start -->\n'
  printf 'Reviewed %s.\n' "$CR_HEAD"
  printf '    ```\n    make test\n    ```\n'; } > "$harmless_block"
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$harmless_block"
expect "…while the same block with no refusal in it clears" 0

# 2. AN EMPTY REVIEW OBJECT AT THE HEAD outranked the recorded refusal at that same head.
#    Review objects are streamed before comments, so it exited 0 before the refusal was
#    read at all.
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$CR_REFUSAL"
jq -n --arg c "$CR_HEAD" \
  '[{user:{login:"coderabbitai"}, state:"COMMENTED", commit_id:$c, body:""}]' \
  > "$FIX/reviews_json"
expect "an EMPTY review object at the head -> refuse, never 'ok'" 1
says   "  ...still quoting the refusal" "Review limit reached"
# The control: the same object at the same head WITH a body is a review, and clears.
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$CR_REFUSAL"
jq -n --arg c "$CR_HEAD" \
  '[{user:{login:"coderabbitai"}, state:"COMMENTED", commit_id:$c,
     body:"**Actionable comments posted: 1**"}]' > "$FIX/reviews_json"
expect "…while the same object carrying a body clears" 0

# 3. A MISSING AUTHOR LOGIN switched SCHEMA.md clause 8 off, so the reviewer account could
#    clear a pull request it had authored itself.
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$CR_CLEAN"
jq '.author = null' "$FIX/pr_json" > "$FIX/pr_json.n" && mv "$FIX/pr_json.n" "$FIX/pr_json"
expect "a PR with no author login -> refuse as unknown state" 2

# --- the sixth round's routes, driven to the same sentence --------------------
# 4. THE FENCE RULE DID NOT MATCH THE HOST. A fence opened inside a blockquote was closed
#    by a line outside it, and that is the reviewer's own idiom rather than a construction:
#    its notices arrive inside a `> [!WARNING]` blockquote. The RECORDED refusal, unaltered,
#    inside such a pair.
quoted_fence="$TMP/refusal-behind-a-quote-opened-fence.md"
{ printf '<!-- walkthrough_start -->\n'
  printf 'Reviewed %s.\n' "$CR_HEAD"
  printf '> ```\n'; cat "$CR_REFUSAL"; printf '```\n'; } > "$quoted_fence"
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$quoted_fence"
expect "a refusal behind a QUOTE-OPENED fence -> refuse, never 'ok'" 1
says   "  ...quoting the reviewer's own words" "Review limit reached"
# The control: both markers at one depth are a real fence, so that body is a review
# QUOTING a refusal and clears — the case above is the containment, not the fence.
same_depth="$TMP/review-quoting-a-refusal.md"
{ printf '<!-- walkthrough_start -->\n'
  printf 'Reviewed %s.\n' "$CR_HEAD"
  printf '```\n'; cat "$CR_REFUSAL"; printf '```\n'; } > "$same_depth"
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$same_depth"
expect "…while both markers at one depth ARE a pair, so that clears" 0

# 5. A REVIEW OBJECT WHOSE BODY RENDERS NOTHING counted as a claim, because "content" was
#    any non-whitespace byte: one zero-width space restored route 2 above exactly.
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$CR_REFUSAL"
jq -n --arg c "$CR_HEAD" --arg b "$(printf '\342\200\213')" \
  '[{user:{login:"coderabbitai"}, state:"COMMENTED", commit_id:$c, body:$b}]' \
  > "$FIX/reviews_json"
expect "a review object holding one zero-width space -> refuse" 1
says   "  ...still quoting the refusal" "Review limit reached"

# --- the seventh round's routes, driven to the same sentence ------------------
# 7. A RAW-HTML BLOCK CHANGES WHAT ``` MEANS, and the machine modelled no containers. The
#    RECORDED refusal inside the vendor's own `<details>` idiom: the host renders its
#    content as HTML, so the backticks are three characters on the page and the refusal
#    with them, while a fence machine that has never heard of an HTML block strips it.
html_block="$TMP/refusal-inside-an-html-block.md"
{ printf '<!-- walkthrough_start -->\n'
  printf 'Reviewed %s.\n\n' "$CR_HEAD"
  printf '<details>\n<summary>d</summary>\n```\n'; cat "$CR_REFUSAL"
  printf '```\n</details>\n'; } > "$html_block"
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$html_block"
expect "a refusal inside a <details> block -> refuse, never 'ok'" 1
says   "  ...quoting the reviewer's own words" "Review limit reached"
# The control: the same fence with no HTML block around it is a quotation and clears, so
# the case above is about the container and not about fences having stopped working.
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$same_depth"
expect "…while the same fence outside one is still a quotation" 0

# 8. A FENCE DIES WITH THE LIST ITEM THAT HOLDS IT, so the paragraph after the item is on
#    the page — and carrying the fence past it also turned an odd marker count even.
list_fence="$TMP/refusal-after-a-list-item-ends.md"
{ printf '<!-- walkthrough_start -->\n'
  printf 'Reviewed %s.\n\n' "$CR_HEAD"
  printf -- '- item\n  ```\n  x\n\nrate limited by coderabbit.ai\n\n  ```\n'; } > "$list_fence"
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$list_fence"
expect "a refusal after a list item ENDS the fence -> refuse, never 'ok'" 1
says   "  ...quoting the sentinel a human can plainly read" "rate limited by coderabbit.ai"

# 9. THE EVIDENCE HALF WAS REACHABLE FROM PROSE. Spelled inside an inline code span the
#    vendor's marker renders as visible characters, so a comment merely DESCRIBING it
#    cleared the pull request — which is what this round's own review ran into.
span_marker="$TMP/prose-quoting-the-marker.md"
{ printf 'The vendor emits `<!-- walkthrough_start -->` around its walkthrough.\n'
  printf 'Reviewed %s.\n' "$CR_HEAD"; } > "$span_marker"
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$span_marker"
expect "prose quoting the marker in a code span -> refuse, never 'ok'" 1

# 10. "CONTENT" WAS A LIST OF INVISIBLE CHARACTERS, and three constructs no character list
#     reaches went through it. Each is a review object at the head over the recorded
#     refusal at that head, and each must lose to it.
for blank in '&#8203;' '[//]: # ()' '<div></div>'; do
  setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
  reviewer_pr "$CR_REFUSAL"
  jq -n --arg c "$CR_HEAD" --arg b "$blank" \
    '[{user:{login:"coderabbitai"}, state:"COMMENTED", commit_id:$c, body:$b}]' \
    > "$FIX/reviews_json"
  expect "a review object whose body is '$blank' -> refuse" 1
done

# 6. AN ARTIFACT NOBODY CAN ATTRIBUTE was skipped before the refusal tables read it, so a
#    refusal published by one was never weighed.
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
reviewer_pr "$CR_CLEAN"
jq '. + [{user:null, body:"anything"}]' "$FIX/comments_json" > "$FIX/comments_json.n" \
  && mv "$FIX/comments_json.n" "$FIX/comments_json"
expect "an artifact with no author login -> refuse as unknown state" 2

# The default fixture above now clears through route A WITH a body, so the held route — an
# empty APPROVED at the head, which is a claim the state makes rather than the body — is
# asserted here explicitly instead of being what every positive case happened to exercise.
setup; checks "pass	Build" "pass	CodeRabbit"; declared "Build" "CodeRabbit"
jq -n --arg h "$HEAD_SHA" \
  '[{user:{login:"coderabbitai"}, state:"APPROVED", commit_id:$h, body:""}]' \
  > "$FIX/reviews_json"
expect "an EMPTY APPROVED at the head, with nothing refusing, still clears" 0

echo
echo "== the name never settles it =="
# ROUTE 1 OF THE FOURTH REVIEW ROUND, and it is the original incident with a 2026 vendor's
# name on it. `Cursor Bugbot`, `Codex Review` and bare `Cursor` / `Copilot` / `Devin` /
# `PR Agent` are shipping code reviewers whose checks are green whether or not they
# reviewed. A table of names classified them as plain CI and settled them on that bucket
# with zero artifacts read; a table of names cannot be finished, so the name is not asked.
for reviewerish in "Cursor Bugbot" "Codex Review" "Cursor" "Copilot" "Devin" "PR Agent" \
                   "Korbit AI" "CodeAnt AI"; do
  setup; checks "pass	Build" "pass	$reviewerish"; declared "Build" "$reviewerish"
  reviewer_pr ""
  expect "'$reviewerish' green, nothing reviewed -> refuse" 1
done
# ...and the identical set with a real review clears, so the refusals above are the absent
# review and not the check's name having become a refusal of its own.
for reviewerish in "Cursor Bugbot" "Codex Review" "PR Agent"; do
  setup; checks "pass	Build" "pass	$reviewerish"; declared "Build" "$reviewerish"
  reviewer_pr "$CR_CLEAN"
  expect "…while '$reviewerish' with a real review clears" 0
done

# The same rule where no required name reads like a reviewer at all. A repo whose reviewer
# posts no check — or posts one called `Build` — is exactly where "which required check is
# a reviewer's" had no answer to give.
setup; checks "pass	Build"; declared "Build"; reviewer_pr ""
expect "plain CI names only, and nothing reviewed -> refuse" 1
says   "  ...saying no review clears the head" "no independent review clears PR"
setup; checks "pass	Build"; declared "Build"; reviewer_pr "$CR_CLEAN"
expect "…and the same set with a real review clears" 0

# Unknown reviewer state, with no reviewer-named check anywhere in the required set. This
# used to be exit 0 — the required names were all "CI", so nothing consulted the reviewer.
setup; checks "pass	Build"; declared "Build"; rm -f "$FIX/pr_json"
expect "reviewer state unreadable, no reviewer-named check -> refuse" 2

echo
echo "== one vendor's review may not clear another vendor's check =="
# Two reviewers required, one rate-limited. A single unscoped clearance call answers
# "is there a review on this PR" and the vendor that DID review clears the vendor that
# refused — the same substitution as the green check, one level in. Each reviewer-owned
# name is cleared against the reviewer that owns it.
two_vendors() { # <coderabbit-body> <sourcery-body>
  printf 'https://github.com/acme/widgets/pull/42\tmain\t%s\n' "$CR_HEAD" > "$FIX/pr_meta"
  printf '[]\n' > "$FIX/reviews_json"
  jq -n --arg h "$CR_HEAD" \
    '{url:"https://github.com/acme/widgets/pull/42", number:42, headRefOid:$h,
      author:{login:"dev"}, mergeable:"MERGEABLE", mergeStateStatus:"CLEAN"}' > "$FIX/pr_json"
  jq -n --rawfile a "$1" --rawfile b "$2" \
    '[{user:{login:"coderabbitai"}, body:$a},
      {user:{login:"sourcery-ai"},  body:$b}]' > "$FIX/comments_json"
  # Same reason as reviewer_pr: this helper moves the head, so the PR-body fixture has to
  # follow it or precondition 3 refuses on a stale head rather than on anything this
  # section is about.
  pr_body "$CONFORMING_BODY" "$CR_HEAD"
}

setup; checks "pass	Build" "pass	CodeRabbit" "pass	Sourcery review"
declared "Build" "CodeRabbit" "Sourcery review"
two_vendors "$CR_REFUSAL" "$CR_CLEAN"
expect "one vendor reviewed, the other refused -> refuse" 1
says   "  ...naming the check whose reviewer refused" "required check 'CodeRabbit'"

setup; checks "pass	Build" "pass	CodeRabbit" "pass	Sourcery review"
declared "Build" "CodeRabbit" "Sourcery review"
two_vendors "$CR_CLEAN" "$CR_CLEAN"
expect "both vendors reviewed this head -> clear" 0

# --- the sibling has to be there AND have to run -----------------------------
# The two scripts ship as one unit. Without the sibling, this one cannot ask whether a
# review happened at all — an unknown reviewer state, which must refuse.
#
# AND A PRESENT-BUT-BROKEN SIBLING IS THE WORSE CASE, which is what the rest of this
# section is. `[ -x ]` tests a mode bit: every variant below carries it and none of them
# runs, so every call fails, and a caller that read those failures as "then no reviewer is
# involved" would report `ok` on an unreviewed PR. The gate does not fail — it silently is
# not there. Each case therefore asserts BOTH the exit code and that the output is the
# sibling complaint, so a pass here cannot come from some unrelated refusal.
echo
sibling_case() { # <name> <what to write into review-clearance.sh> <expected message>
  local name="$1" writer="$2" want="$3"
  local dir="$TMP/sib.$((sib_n = ${sib_n:-0} + 1))"; mkdir -p "$dir"
  cp "$SCRIPT" "$dir/required-checks.sh"
  cp "$(dirname "$SCRIPT")/bundle-paths.sh" "$dir/bundle-paths.sh"
  eval "$writer" > "$dir/review-clearance.sh"
  chmod +x "$dir/review-clearance.sh"           # the mode bit `[ -x ]` would be happy with
  setup; checks "pass	Build"; declared "Build"
  local out rc
  out="$("$dir/required-checks.sh" 42 2>&1)"; rc=$?
  if [ "$rc" -eq 2 ] && grep -Fq "$want" <<<"$out"; then
    printf '  PASS  %-56s (rc=%s)\n' "$name" "$rc"; pass=$((pass+1))
  else
    printf '  FAIL  %-56s expected rc=2 + %s, got rc=%s: %s\n' \
      "$name" "$want" "$rc" "$(head -2 <<<"$out" | tr '\n' '|')"
    fail=$((fail+1))
  fi
}

LONELY="$TMP/lonely"; mkdir -p "$LONELY"
cp "$SCRIPT" "$LONELY/required-checks.sh"
cp "$(dirname "$SCRIPT")/bundle-paths.sh" "$LONELY/bundle-paths.sh"
setup; checks "pass	Build"; declared "Build"
out="$("$LONELY/required-checks.sh" 42 2>&1)"; rc=$?
if [ "$rc" -eq 2 ] && grep -Fq "review-clearance.sh not found" <<<"$out"; then
  printf '  PASS  %-56s (rc=%s)\n' "review-clearance.sh missing -> refuse, never clear" "$rc"; pass=$((pass+1))
else
  printf '  FAIL  %-56s expected rc=2 got rc=%s\n' "review-clearance.sh missing -> refuse, never clear" "$rc"
  fail=$((fail+1))
fi

BROKEN="is present but does not run"
sibling_case "zero-byte sibling -> refuse, never clear" \
  'printf ""' "$BROKEN"
sibling_case "dead shebang -> refuse, never clear" \
  'printf "#!/nonexistent/interpreter\nexit 0\n"' "$BROKEN"
sibling_case "syntax error -> refuse, never clear" \
  'printf "#!/usr/bin/env bash\nif [ 1 ; then\n"' "$BROKEN"
sibling_case "truncated in its header comment -> refuse, never clear" \
  'head -c 400 "$(dirname "$SCRIPT")/review-clearance.sh"' "$BROKEN"

# THE TRUNCATION THAT ACTUALLY GETS THROUGH, and the case above cannot show it: a cut at
# 400 bytes lands inside the sibling's header comment, so the file has no --self-test at
# all and fails for that. The dangerous cut is BELOW the self-test block — the file still
# parses, still answers the self-test, and has lost the tables and the classifier the
# answer was vouching for. Swept over the version before the sentinel, 109 such cuts went
# on to clear an unreviewed PR through this script. These four walk that range end to end.
SIB_SRC="$(dirname "$SCRIPT")/review-clearance.sh"
SIB_SELFTEST="$(head -1 <<<"$(grep -n -- '--self-test" \]; then' "$SIB_SRC")" | cut -d: -f1)"
SIB_LINES="$(wc -l < "$SIB_SRC" | tr -d ' ')"
# Loudly, not vacuously: if the block can no longer be located, every case below would
# degenerate into the zero-byte case and pass for the wrong reason.
if [ -n "$SIB_SELFTEST" ] && [ "$SIB_SELFTEST" -lt "$SIB_LINES" ]; then
  printf '  PASS  %-56s (line %s of %s)\n' "the sibling's self-test block is located" \
    "$SIB_SELFTEST" "$SIB_LINES"; pass=$((pass+1))
else
  printf '  FAIL  %-56s\n' "the sibling's self-test block could not be located"
  fail=$((fail+1)); SIB_SELFTEST=1
fi
for frac in 5 33 66 99; do
  cut_line=$(( SIB_SELFTEST + (SIB_LINES - SIB_SELFTEST) * frac / 100 ))
  sibling_case "cut ${frac}% past the self-test -> refuse, never clear" \
    "head -n $cut_line \"\$SIB_SRC\"" "$BROKEN"
done
# Version skew, which is the likely way this happens in a live instance rather than a
# corrupted file: a sibling from before the self-test contract answers a usage error to
# `--self-test` and works perfectly otherwise. Refuse anyway — "I cannot confirm this
# runs" is the same unknown state whether the cause is corruption or an old copy, and
# the repair (`install.sh`) is the same one.
sibling_case "a sibling too old to self-test -> refuse until relinked" \
  'printf "#!/usr/bin/env bash\n[ \"\$1\" = --match-check ] && exit 1\nexit 2\n"' \
  "$BROKEN"
# A liar is deliberately NOT tested here. A sibling that fakes the sentinel and then
# answers whatever it likes is not a failure mode this gate can detect — it is the gate,
# and anyone who can rewrite it can rewrite this file beside it. The self-test's job is
# the accidental break (truncation, syntax error, skew), which is the one that happens.
# Any answer outside {0,1} means the sibling is doing something this script has no reading
# for. Unknown, so refuse — rather than treating "not 0" as "no reviewer owns it".
sibling_case "--match-check answers an unknown code -> refuse" \
  'printf "#!/usr/bin/env bash\n[ \"\$1\" = --self-test ] && { echo \"review-clearance: self-test ok\"; exit 0; }\n[ \"\$1\" = --match-check ] && exit 7\nexit 0\n"' \
  "which is not one of"
sibling_case "…including the deleted third answer -> refuse" \
  'printf "#!/usr/bin/env bash\n[ \"\$1\" = --self-test ] && { echo \"review-clearance: self-test ok\"; exit 0; }\n[ \"\$1\" = --match-check ] && exit 3\nexit 0\n"' \
  "which is not one of"

# The passing control for the whole section: the REAL sibling, same fixture, clears. So
# the refusals above are the sibling being broken and not the fixture being unclearable.
REALSIB="$TMP/realsib"; mkdir -p "$REALSIB"
cp "$SCRIPT" "$REALSIB/required-checks.sh"
cp "$(dirname "$SCRIPT")/bundle-paths.sh" "$REALSIB/bundle-paths.sh"
cp "$(dirname "$SCRIPT")/review-clearance.sh" "$REALSIB/review-clearance.sh"
mkdir -p "$REALSIB/lib"; cp "$(dirname "$SCRIPT")/lib/thread-mark.jq" "$REALSIB/lib/thread-mark.jq"
# Precondition 3's sibling travels with the other two: this control asserts that an
# INTACT install clears, so a copy missing one of the three would make it pass for the
# wrong reason (or, as here, fail for one).
cp "$(dirname "$SCRIPT")/pr-body-clearance.sh" "$REALSIB/pr-body-clearance.sh"
setup; checks "pass	Build"; declared "Build"
out="$("$REALSIB/required-checks.sh" 42 2>&1)"; rc=$?
if [ "$rc" -eq 0 ]; then
  printf '  PASS  %-56s (rc=%s)\n' "…and an intact sibling clears the same fixture" "$rc"; pass=$((pass+1))
else
  printf '  FAIL  %-56s expected rc=0 got rc=%s: %s\n' "…and an intact sibling clears the same fixture" \
    "$rc" "$(head -2 <<<"$out" | tr '\n' '|')"
  fail=$((fail+1))
fi

echo
echo "== a CONFLICTING PR never clears the merge gate, however green it is =="
# 2026-09-13: three PRs read "merge — verified, CLEAN" with a review at head and every
# check green, while the host reported them CONFLICTING/DIRTY. The gate has one job here
# and it is to say no; the advice is what tells the caller a review would not help.
conflicting() { # <mergeable> <mergeStateStatus>
  jq -n --arg h "$HEAD_SHA" --arg m "$1" --arg s "$2" \
    '{url:"https://github.com/acme/widgets/pull/42", number:42, headRefOid:$h,
      author:{login:"dev"}, mergeable:$m, mergeStateStatus:$s}' > "$FIX/pr_json"
}
setup; checks "pass	Build"; declared "Build"; conflicting CONFLICTING DIRTY
expect "every check green but the PR conflicts -> refuse" 1
says   "  ...quoting the sibling's own code"       "review-clearance.sh exit 7"
says   "  ...and sending the caller to a rebase"   "CONFLICTS with its base"
says   "  ...not to a reviewer"                    "do NOT request a review"

setup; checks "pass	Build"; declared "Build"; conflicting UNKNOWN UNKNOWN
# 2, not 1: an UNKNOWN mergeability is unreadable state, and this file already keeps that
# apart from a reviewer that answered and declined. A hold, either way — never a clearance.
expect "an UNKNOWN mergeability holds the gate too -> unknown" 2
says   "  ...as unknown state, not as a conflict"  "review-clearance.sh exit 2"

echo
echo "== a base that is not the default branch never clears (D239, D240) =="
based_on() { printf 'https://github.com/acme/widgets/pull/42\t%s\t%s\n' "$1" "$HEAD_SHA" > "$FIX/pr_meta"; }
setup; checks "pass	Build"; declared "Build"
expect "guard: based on the default branch -> clear" 0
setup; checks "pass	Build"; declared "Build"; based_on stack/a
expect "green and reviewed, based on a stack branch -> refused" 1
says   "  ...a refuse: line naming both branches" "refuse: PR 42 targets stack/a, not the default branch main"
expect "  ...--checks-only is exempt: the colours alone -> 0" 0 --checks-only
setup; checks "pass	Build"; declared "Build"; based_on stack/a; diff_files "plugin/scripts/required-checks.sh"
expect "  ...refused before the gate-file question" 1
setup; checks "pass	Build"; declared "Build"; : > "$FIX/repo_fails"
expect "the default branch unread -> unknown, on a PR based on main too" 2
says   "  ...naming the read" "could not read the default branch of acme/widgets"
expect "  ...--checks-only never reads it -> 0" 0 --checks-only
setup; checks "pass	Build"; declared "Build"; echo '{}' > "$FIX/repo_json"
expect "a repo read naming no default branch -> unknown" 2
setup; checks "pass	Build"; declared "Build"; based_on release/1; echo '{"default_branch":"release/1"}' > "$FIX/repo_json"
expect "the default branch is whatever the repo names, never a literal main -> clear" 0

echo
echo "== --task hands a slice PR's task to the body gate (loopd-core/task-071) =="
ST="$TMP/slice-task.md"
printf -- '---\ntype: Task\nacceptance_criteria: [a, b]\npr_criteria: ["1 · 1", "2 · 2"]\npr: [ https://github.com/acme/widgets/pull/42 ]\n---\n' > "$ST"
setup; checks "pass	Build"; declared "Build"
expect "a PR its sliced --task binds to no slice -> refused" 1 --task "$ST"
says   "  ...by the body gate" "does not carry the shape"
expect "  ...the same PR with no --task, read whole-task -> clear" 0

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
