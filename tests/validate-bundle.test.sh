#!/usr/bin/env bash
#
# Exercises plugin/scripts/validate-bundle.sh against a throwaway bundle whose
# every document is a deliberate decision class: valid, invalid enum, missing
# field, dangling structural reference, declared-but-unwritten artifact, and the
# non-concept files that must NOT be validated at all.
#
# That last group is the point of several cases. The first version of the script
# validated `index.md`, `log.md`, `sources/` and `deliverables/` too, and buried 6
# real errors under 77 warnings on a live instance. A validator nobody reads is
# worse than none, so "these files are ignored" is a tested property.
#
# assert() follows the same convention as the other harnesses here: 0 is a PASS.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
VALIDATOR="$HERE/../plugin/scripts/validate-bundle.sh"
[[ -f "$VALIDATOR" ]] || { echo "validate-bundle.test: validator not found at $VALIDATOR" >&2; exit 2; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/validate-bundle-fixture.XXXXXX")" || {
  echo "validate-bundle.test: mktemp -d failed under TMPDIR=${TMPDIR:-/tmp} — create that directory first." >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT
B="$TMP/bundle"
mkdir -p "$B"/{objectives,knowledge/findings}
mkdir -p "$B"/projects/live/{tasks,phases,sources,deliverables}
cd "$B"

echo '{ "org": "x", "reposRoot": "/tmp" }' > instance.config.json
echo '# Schema' > SCHEMA.md

TS="2026-01-01T00:00:00Z"

doc() { # <path> <body...>
  local p="$1"; shift
  mkdir -p "$(dirname "$p")"
  printf '%s\n' "$@" > "$p"
}

# --- valid documents -----------------------------------------------------------
doc objectives/good.md '---' 'type: Objective' 'title: Good' 'status: active' "timestamp: $TS" '---' 'body'
doc projects/live/project.md '---' 'type: Project' 'title: Live' 'kind: build' \
  'objective: /objectives/good.md' 'status: active' "timestamp: $TS" '---' 'body'
doc projects/live/phases/1-a.md '---' 'type: Phase' 'title: A' \
  'project: /projects/live/project.md' 'status: active' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-001-ok.md '---' 'type: Task' 'title: Ok' 'status: ready' \
  'objective: /objectives/good.md' 'phase: /projects/live/phases/1-a.md' "timestamp: $TS" '---' 'body'
doc knowledge/findings/good.md '---' 'type: Finding' 'title: F' 'category: learning' \
  'lesson: a one-line takeaway' 'status: current' 'provenance: machine' "timestamp: $TS" '---' 'body'

# A task carrying the free-text `answered_questions:` audit list. Asserted SILENT on
# purpose: that key is deliberately NOT machine-read, so the validator must have no
# opinion about it. There is no error class here with one right answer — a free-text
# list is neither an enum nor a reference — and a "missing ` --- ` delimiter" warning is
# precisely the noise this file's header says buries real errors. If someone later adds
# a check for it, this assertion is what fails.
doc projects/live/tasks/task-013-answered.md '---' 'type: Task' 'title: Answered' 'status: ready' \
  'objective: /objectives/good.md' 'open_questions: [ ]' \
  'answered_questions: [ "2026-01-01T00:00:00Z · Q1: which region? --- eu-central-1", "2026-01-02T00:00:00Z · Q2: moot, the endpoint was removed" ]' \
  "timestamp: $TS" '---' 'body'

# --- one document per failure class -------------------------------------------
doc projects/live/tasks/task-002-bad-status.md '---' 'type: Task' 'title: Bad' \
  'status: activ' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-003-wrong-type-status.md '---' 'type: Task' 'title: Wrong' \
  'status: active' "timestamp: $TS" '---' 'a Task may not be "active" — that is a Project status'
doc projects/live/tasks/task-004-no-timestamp.md '---' 'type: Task' 'title: NoTs' 'status: draft' '---' 'body'
doc projects/live/tasks/task-005-no-type.md '---' 'title: NoType' 'status: draft' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-006-unknown-type.md '---' 'type: Sprint' 'title: Unknown' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-007-dangling.md '---' 'type: Task' 'title: Dangling' 'status: draft' \
  'depends_on: [ /projects/closed/tasks/task-009-gone.md ]' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-008-artifact.md '---' 'type: Task' 'title: Artifact' 'status: draft' \
  'artifacts: [ /projects/live/deliverables/not-written-yet.md ]' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-009-no-frontmatter.md '# just a heading, no frontmatter'

# --- classes added after review (each was a false negative) --------------------
# A block-style YAML sequence is valid and was silently skipped, so the validator
# could report success while a structural reference dangled.
doc projects/live/tasks/task-010-block-dangling.md '---' 'type: Task' 'title: Block' 'status: draft' \
  'depends_on:' '  - /projects/closed/tasks/task-block-gone.md' "timestamp: $TS" '---' 'body'
# A block sequence that resolves must stay silent.
doc projects/live/tasks/task-011-block-ok.md '---' 'type: Task' 'title: BlockOk' 'status: draft' \
  'depends_on:' '  - /projects/live/tasks/task-001-ok.md # extends its phase' "timestamp: $TS" '---' 'body'
# Frontmatter that opens and never closes used to return the whole file, so bogus
# fields passed.
doc projects/live/tasks/task-012-unterminated.md '---' 'type: Task' 'title: Unterminated' 'status: draft' \
  "timestamp: $TS" 'body with no closing delimiter'
# Service carries its own status enum, which enum_for originally omitted.
doc knowledge/services/bad-service.md '---' 'type: Service' 'title: S' 'status: retired' 'provenance: machine' "timestamp: $TS" '---' 'body'
doc knowledge/services/good-service.md '---' 'type: Service' 'title: S2' 'status: active' 'provenance: machine' "timestamp: $TS" '---' 'body'
# `deploy:` is an enum on a Service and a Task (task-008): manual | auto, absent ⇒ auto.
doc knowledge/services/deploy-bad.md '---' 'type: Service' 'title: S3' 'status: active' 'deploy: sometimes' 'provenance: machine' "timestamp: $TS" '---' 'body'
doc knowledge/services/deploy-ok.md '---' 'type: Service' 'title: S4' 'status: active' 'deploy: manual' 'provenance: machine' "timestamp: $TS" '---' 'body'
# `repo:` off the canonical <org>/<repo> form only WARNS: service-doc.sh normalises a spelling.
doc knowledge/services/repo-bare.md '---' 'type: Service' 'title: S5' 'repo: loopd' 'status: active' 'provenance: machine' "timestamp: $TS" '---' 'body'
doc knowledge/services/repo-ok.md '---' 'type: Service' 'title: S6' 'repo: cbmono/loopd' 'status: active' 'provenance: machine' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-030-deploy-bad.md '---' 'type: Task' 'title: D' 'status: ready' 'deploy: "yes"' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-032-deploy-empty.md '---' 'type: Task' 'title: D3' 'status: ready' 'deploy:' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-033-deploy-quoted-comment.md '---' 'type: Task' 'title: D4' 'status: ready' 'deploy: "manual # note"' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-034-deploy-quoted-ok.md '---' 'type: Task' 'title: D5' 'status: ready' "deploy: 'manual'  # by hand" "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-031-deploy-ok.md '---' 'type: Task' 'title: D2' 'status: ready' 'deploy: auto  # opt-out' "timestamp: $TS" '---' 'body'
# `owner_merges:` is a boolean on a Task (yolo-means-yolo/task-021): true | false, absent ⇒ false.
doc projects/live/tasks/task-035-owner-merges-bad.md '---' 'type: Task' 'title: O' 'status: ready' 'owner_merges: yes' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-036-owner-merges-ok.md '---' 'type: Task' 'title: O2' 'status: ready' 'owner_merges: true' "timestamp: $TS" '---' 'body'
# A bare depends_on id resolves by the one rule (lib/dep-resolve.awk); an unresolvable one is an error.
doc projects/live/tasks/task-040-bare-ok.md '---' 'type: Task' 'title: B' 'status: ready' 'depends_on: [ task-001 ] # extends its phase' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-041-bare-missing.md '---' 'type: Task' 'title: B' 'status: ready' 'depends_on: [ task-099 ]' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-042-bare-ambiguous.md '---' 'type: Task' 'title: B' 'status: ready' 'depends_on:' '  - task-043' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-043-a.md '---' 'type: Task' 'title: B' 'status: done' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-043-b.md '---' 'type: Task' 'title: B' 'status: done' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-044-slashless.md '---' 'type: Task' 'title: B' 'status: ready' 'depends_on: [ projects/closed/tasks/task-044-gone.md ]' "timestamp: $TS" '---' 'body'
# CONVENTIONS.md -> "Write less" bounds a Finding at 40 lines and requires a one-line
# `lesson:`. Both WARN rather than fail: every bundle alive has findings that predate the
# rule, and a validator that fails on all of them is one people switch off.
doc knowledge/findings/no-lesson.md '---' 'type: Finding' 'title: NoLesson' \
  'category: learning' 'status: current' 'provenance: machine' "timestamp: $TS" '---' 'body'
{ printf '%s\n' '---' 'type: Finding' 'title: TooLong' 'category: learning' \
    'lesson: it is too long' 'status: current' 'provenance: machine' "timestamp: $TS" '---'
  for i in $(seq 41); do echo "line $i"; done
} > knowledge/findings/too-long.md
# The cap counts the BODY: a long frontmatter over 40 body lines is at the cap, not over it.
{ printf '%s\n' '---' 'type: Finding' 'title: AtCap' 'category: learning' \
    'lesson: at the cap' 'status: current' 'provenance: machine' "timestamp: $TS"
  for i in $(seq 20); do echo "x$i: frontmatter line $i"; done
  echo '---'
  for i in $(seq 40); do echo "line $i"; done
} > knowledge/findings/at-cap.md
# Below knowledge/<kind>/ is not a schema location and must be ignored.
doc knowledge/findings/sources/raw-note.md '# a raw note a human dropped in'
# The FIFTH knowledge kind. `knowledge/<kind>/` is a shape, not a list of four names,
# so these documents were always collected and checked for type, timestamp and refs —
# the one gap was `status`, because `Reference` carried no enum. A Finding's enum
# applied to a Reference (`open`) is exactly the drift class this script exists for.
doc knowledge/references/bad-ref.md '---' 'type: Reference' 'title: R' 'status: open' 'provenance: machine' "timestamp: $TS" '---' 'body'
doc knowledge/references/good-ref.md '---' 'type: Reference' 'title: R2' 'status: current' 'provenance: machine' "timestamp: $TS" '---' 'body'
# Declaring the enum also makes `status` REQUIRED on a Reference in a schema
# location. Root documents typed `Reference` (SCHEMA.md, AUTONOMY.md) carry none and
# are unaffected, because they are not in one — the `index.md`/`log.md` cases below
# assert that side of it.
doc knowledge/references/no-status-ref.md '---' 'type: Reference' 'title: R3' 'provenance: machine' "timestamp: $TS" '---' 'body'
# `owner` is deliberately NOT validated: it names a person outside the bundle, so
# nothing here can resolve it. Both of these must be silent — including the second,
# whose value is not a username at all (task-owner.sh judges the shape at dispatch,
# where a refusal has somewhere to go). If a check for it is ever added, this fails.
doc projects/live/tasks/task-014-owner.md '---' 'type: Task' 'title: Owned' 'status: draft' \
  'owner: some-user' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-015-owner-odd.md '---' 'type: Task' 'title: OddOwner' 'status: draft' \
  'owner: not a username!' "timestamp: $TS" '---' 'body'

# --- open_caveats: a TERMINAL-WRITE gate, not a promotion gate ------------------
# Three states, because two of them cannot tell this field from `open_questions`. The
# third — in-progress with a caveat outstanding must PASS — is the only one that does,
# and a two-case harness would go green on an implementation that gated promotion.
doc projects/live/tasks/task-016-caveat-done.md '---' 'type: Task' 'title: CaveatDone' 'status: done' \
  'open_caveats: [ "2026-01-01T00:00:00Z · the rollout did not fix the 500s — error rate unchanged" ]' \
  "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-017-caveat-cancelled.md '---' 'type: Task' 'title: CaveatCancelled' 'status: cancelled' \
  'open_caveats: [ "2026-01-02T00:00:00Z · cancelled for a fix that has not landed" ]' \
  "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-018-caveat-empty.md '---' 'type: Task' 'title: CaveatEmpty' 'status: done' \
  'open_caveats: [ ]' "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-019-caveat-in-progress.md '---' 'type: Task' 'title: CaveatInProgress' 'status: in-progress' \
  'open_caveats: [ "2026-01-03T00:00:00Z · the rollout has not fixed what this would be cancelled for" ]' \
  "timestamp: $TS" '---' 'body'
# The count primitive this file already had (`flow_entries`) sees only QUOTED entries on
# one line, so block form and bare entries would read as empty and pass the gate in
# silence — the same false negative the block-style `depends_on` cases above record.
doc projects/live/tasks/task-020-caveat-block.md '---' 'type: Task' 'title: CaveatBlock' 'status: done' \
  'open_caveats:' '  - "2026-01-04T00:00:00Z · a block-form caveat is still a caveat"' \
  "timestamp: $TS" '---' 'body'
doc projects/live/tasks/task-021-caveat-bare.md '---' 'type: Task' 'title: CaveatBare' 'status: cancelled' \
  'open_caveats: [ 2026-01-05T00:00:00Z · an unquoted caveat is still a caveat ]' \
  "timestamp: $TS" '---' 'body'

# --- files that must be IGNORED ------------------------------------------------
# Navigation and content. None of these carries frontmatter, and validating them
# is what drowned the first version.
doc projects/live/index.md '# Live — tasks' '* nothing'
doc projects/live/log.md '# Live — log'
doc projects/live/sources/README.md '# sources'
doc projects/live/deliverables/written.md '# a deliverable, not a concept doc'
doc projects/live/HANDOVER.md '# a doc a human dropped in'
doc index.md '# bundle index'
doc log.md '# activity log'
doc knowledge/log/2026-10.md '# 2026-10 — knowledge log shard'
doc knowledge/papercuts/2026-10.md '- a papercut line'

set +e
OUT="$(bash "$VALIDATOR" 2>&1)"; RC=$?
bash "$VALIDATOR" --strict >/dev/null 2>&1; RC_STRICT=$?
set -e

pass=0; fail=0
assert() { # <label> <0|1>
  if [[ "$2" == 0 ]]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s\n' "$1"; fail=$((fail+1)); fi
}
saw() { grep -q -- "$1" <<<"$OUT" && echo 0 || echo 1; }
not_seen() { grep -q -- "$1" <<<"$OUT" && echo 1 || echo 0; }

echo "== failure classes are each reported =="
assert "an invalid enum value is an error"        "$(saw "status 'activ' is not valid")"
assert "a valid-elsewhere status is wrong per type" "$(saw "status 'active' is not valid for type Task")"
assert "a missing timestamp is an error"          "$(saw 'missing required field: timestamp')"
assert "a missing type is an error"               "$(saw 'missing required field: type — add `type: <Type>` to the frontmatter, one of: Objective Project Phase Task Design Agent Service Finding Team Runbook Reference Backlog')"
assert "…and says where the schema defines it"      "$(saw 'SCHEMA.md defines each under its `## type:` heading')"
assert "an unknown type is an error"              "$(saw "unknown type 'Sprint'")"
assert "a dangling depends_on is an error"        "$(saw 'dangling reference: /projects/closed/tasks/task-009-gone.md')"
assert "a concept doc with no frontmatter is an error" "$(saw 'no YAML frontmatter')"

echo "== artifacts warn, they do not fail =="
assert "an unwritten declared artifact WARNS"     "$(saw 'declared artifact does not exist yet')"
# The label and the message are on separate lines, so look at the pair.
assert "the artifact finding is labelled WARN, not ERROR" \
  "$(grep -q 'WARN' <<<"$(printf '%s\n' "$OUT" | grep -B1 'not-written-yet')" && echo 0 || echo 1)"
assert "no ERROR mentions the unwritten artifact" \
  "$(grep -q 'ERROR' <<<"$(printf '%s\n' "$OUT" | grep -B1 'not-written-yet')" && echo 1 || echo 0)"

echo "== classes found by review (each was a false negative) =="
assert "a BLOCK-style dangling depends_on is an error" \
  "$(saw 'dangling reference: /projects/closed/tasks/task-block-gone.md')"
assert "a BLOCK-style resolving depends_on is silent" "$(not_seen 'task-011-block-ok.md')"
assert "a bare depends_on id resolving to its <id>- file is silent" "$(not_seen 'task-040-bare-ok.md')"
assert "a bare depends_on id with no task is an error" "$(saw 'depends_on task-099 unresolvable: no task')"
assert "a bare id two files share is an error naming both" "$(saw 'depends_on task-043 unresolvable: ambiguous: task-043-a.md task-043-b.md')"
assert "a slash-less projects/… path joins the dangling check" "$(saw 'dangling reference: /projects/closed/tasks/task-044-gone.md')"
assert "unterminated frontmatter is an error"        "$(saw 'never closed by a second')"
assert "an invalid Service status is an error"       "$(saw "status 'retired' is not valid for type Service")"
assert "a valid Service status is silent"            "$(not_seen 'good-service.md')"
assert "an invalid Service deploy: names the doc"    "$(saw "deploy 'sometimes' is not valid (one of: manual auto")"
assert "…on the doc it names"                        "$(grep -q 'deploy-bad.md' <<<"$(grep -B1 "deploy 'sometimes'" <<<"$OUT")" && echo 0 || echo 1)"
assert "an invalid Task deploy: is an error"         "$(saw "deploy 'yes' is not valid")"
assert "an empty deploy: is an error, not absent"   "$(saw "task-032-deploy-empty.md")"
assert "a # inside the quotes is not a comment"     "$(saw "deploy 'manual # note' is not valid")"
assert "…on the doc it names"                        "$(grep -q 'task-033-deploy-quoted-comment.md' <<<"$(grep -B1 "deploy 'manual # note'" <<<"$OUT")" && echo 0 || echo 1)"
assert "…while a comment after the quotes is one"   "$(not_seen 'task-034-deploy-quoted-ok.md')"
assert "an owner_merges: that is not a boolean is an error" "$(saw "owner_merges 'yes' is not a boolean")"
assert "…while owner_merges: true is silent"         "$(not_seen 'task-036-owner-merges-ok.md')"
assert "a valid deploy: is silent, on either type"   "$(not_seen 'deploy-ok.md')"
assert "a bare Service repo: warns, naming the doc"  "$(grep -q 'WARN   knowledge/services/repo-bare.md' <<<"$OUT" && echo 0 || echo 1)"
assert "…as not the canonical form"                  "$(saw "repo: 'loopd' is not the canonical <org>/<repo> form")"
assert "…and no ERROR names it"                      "$(grep -q 'ERROR  knowledge/services/repo-bare.md' <<<"$OUT" && echo 1 || echo 0)"
assert "a canonical repo: cbmono/loopd is silent"    "$(not_seen 'repo-ok.md')"
assert "files below knowledge/<kind>/ are ignored"   "$(not_seen 'raw-note.md')"

echo "== the fifth knowledge kind, and the field deliberately left unchecked =="
assert "an invalid Reference status is an error" \
  "$(saw "status 'open' is not valid for type Reference")"
assert "a valid Reference status is silent"          "$(not_seen 'good-ref.md')"
assert "a Reference must HAVE a status" \
  "$(saw 'type Reference requires a status')"
assert "an owner field is never validated"           "$(not_seen 'task-014-owner.md')"
assert "…not even a malformed one"                   "$(not_seen 'task-015-owner-odd.md')"

echo "== a Finding is bounded, and both bounds only WARN =="
assert "a Finding with no lesson: warns"            "$(saw "no one-line 'lesson:'")"
assert "…and it is a WARN, not an ERROR"            "$(grep -q "WARN.*no-lesson.md" <<<"$OUT" && echo 0 || echo 1)"
assert "a 41-body-line Finding warns"                    "$(saw 'Finding body is 41 lines')"
assert "…naming the cap"                            "$(saw "caps it at 40")"
assert "40 body lines under a long frontmatter pass" "$(not_seen 'at-cap.md')"
assert "--strict turns both into failures"          "$([[ $RC_STRICT -ne 0 ]] && echo 0 || echo 1)"

echo "== open_caveats holds a TERMINAL write, and holds nothing else =="
assert "done with a non-empty open_caveats FAILS" \
  "$(saw 'the rollout did not fix the 500s')"
assert "…as an ERROR, not a WARN" \
  "$(grep -q 'ERROR' <<<"$(printf '%s\n' "$OUT" | grep -B1 'the rollout did not fix the 500s')" && echo 0 || echo 1)"
assert "…and no WARN is emitted for it" \
  "$(grep -q 'WARN' <<<"$(printf '%s\n' "$OUT" | grep -B1 'the rollout did not fix the 500s')" && echo 1 || echo 0)"
assert "…naming the status that is held"        "$(saw "status 'done' is held by an open caveat")"
assert "cancelled with a non-empty open_caveats FAILS" \
  "$(saw "status 'cancelled' is held by an open caveat")"
assert "done with an EMPTY open_caveats passes"  "$(not_seen 'task-018-caveat-empty.md')"
assert "in-progress with a non-empty open_caveats passes" \
  "$(not_seen 'task-019-caveat-in-progress.md')"
assert "…so it is not a promotion gate: the caveat text is never quoted for it" \
  "$(not_seen 'has not fixed what this would be cancelled for')"
assert "a BLOCK-form caveat is still seen"       "$(saw 'a block-form caveat is still a caveat')"
assert "a BARE (unquoted) caveat is still seen"  "$(saw 'an unquoted caveat is still a caveat')"

echo "== valid documents are silent =="
for f in objectives/good.md projects/live/project.md projects/live/phases/1-a.md \
         projects/live/tasks/task-001-ok.md projects/live/tasks/task-013-answered.md \
         projects/live/tasks/task-018-caveat-empty.md projects/live/tasks/task-019-caveat-in-progress.md \
         knowledge/findings/good.md knowledge/findings/sources/raw-note.md; do
  assert "no complaint about $f" "$(not_seen "$f")"
done

echo "== non-concept files are never validated =="
for f in 'projects/live/index.md' 'projects/live/log.md' 'projects/live/sources/README.md' \
         'projects/live/deliverables/written.md' 'projects/live/HANDOVER.md' 'index.md' 'log.md' \
         'knowledge/log/2026-10.md' 'knowledge/papercuts/2026-10.md'; do
  assert "ignored: $f" "$(grep -q . <<<"$(printf '%s\n' "$OUT" | grep -E "(ERROR|WARN) +$f\$")" && echo 1 || echo 0)"
done

echo "== exit codes =="
assert "errors make it exit 1"                    "$([[ $RC -eq 1 ]] && echo 0 || echo 1)"
assert "--strict also exits non-zero"             "$([[ $RC_STRICT -ne 0 ]] && echo 0 || echo 1)"

echo "== a scope selects DOCUMENTS, and every per-document check runs on it =="
# The 40-line Finding cap used to reach a full run only, so a Finding was written long and
# trimmed later. Naming the document is what makes the cap arrive while it is being written.
set +e
ONE="$(bash "$VALIDATOR" knowledge/findings/too-long.md 2>&1)"; ONE_RC=$?
ONE_STRICT_RC=0; bash "$VALIDATOR" --strict knowledge/findings/too-long.md >/dev/null 2>&1 || ONE_STRICT_RC=$?
GOOD_ONE="$(bash "$VALIDATOR" ./knowledge/findings/good.md 2>&1)"
ABS_ONE="$(bash "$VALIDATOR" "$B/knowledge/findings/too-long.md" 2>&1)"
SKIP_ONE="$(bash "$VALIDATOR" projects/live/HANDOVER.md 2>&1)"; SKIP_RC=$?
set -e
one() { grep -q -- "$1" <<<"$ONE" && echo 0 || echo 1; }
assert "a named Finding is checked on its own"    "$(one 'Finding body is 41 lines')"
assert "…and only it"                             "$(grep -q 'checked 1, skipped 0,' <<<"$ONE" && echo 0 || echo 1)"
assert "…so another document's error is not reported" "$(grep -q 'unknown type' <<<"$ONE" && echo 1 || echo 0)"
assert "…and a warning alone still exits 0"       "$([[ $ONE_RC -eq 0 ]] && echo 0 || echo 1)"
assert "--strict gates the single document"       "$([[ $ONE_STRICT_RC -eq 1 ]] && echo 0 || echo 1)"
assert "an absolute path names the same document" "$(grep -q 'Finding body is 41 lines' <<<"$ABS_ONE" && echo 0 || echo 1)"
assert "a clean named document is silent"         "$(grep -q '0 errors, 0 warnings' <<<"$GOOD_ONE" && echo 0 || echo 1)"
assert "a named non-concept file is SKIPped"      "$(grep -q 'SKIP   projects/live/HANDOVER.md' <<<"$SKIP_ONE" && echo 0 || echo 1)"
assert "…not turned into an error"                "$([[ $SKIP_RC -eq 0 ]] && echo 0 || echo 1)"

echo "== a task # Result over 15 lines WARNS =="
# Counted: the lines after `# Result` up to the next `# ` heading outside a fence, or EOF,
# minus blank lines at either end. The fenced `# ` line is content, so it counts.
result_task() { # <path> <result lines>
  { printf '%s\n' '---' 'type: Task' 'title: R' 'status: done' "timestamp: $TS" '---' '# Result' ''
    printf '%s\n' '```' '# fenced, not a heading' '```'
    for i in $(seq $(( $2 - 3 ))); do echo "line $i"; done
    printf '%s\n' '' '' '# Notes' 'note'; } > "$1"
}
result_task projects/live/tasks/task-090-result-15.md 15
result_task projects/live/tasks/task-091-result-16.md 16
set +e
R15="$(bash "$VALIDATOR" projects/live/tasks/task-090-result-15.md 2>&1)"
R16="$(bash "$VALIDATOR" projects/live/tasks/task-091-result-16.md 2>&1)"; R16_RC=$?
set -e
# A fence closes only on its own character, at least as long; a fenced `# Result` is content.
{ printf '%s\n' '---' 'type: Task' 'title: R' 'status: done' "timestamp: $TS" '---' \
    '````' '# Result' 'example' '```' '# Notes' '````' '# Result' '```' '~~~' '# example'
  for i in $(seq 14); do echo "line $i"; done; echo '```'; } > projects/live/tasks/task-092-result-fenced.md
RF="$(bash "$VALIDATOR" projects/live/tasks/task-092-result-fenced.md 2>&1)"
rm projects/live/tasks/task-090-result-15.md projects/live/tasks/task-091-result-16.md projects/live/tasks/task-092-result-fenced.md
assert "a 15-line Result: 0 warnings"            "$(grep -q -- '0 errors, 0 warnings' <<<"$R15" && echo 0 || echo 1)"
assert "a 16-line Result: 1 warning"             "$(grep -q -- '0 errors, 1 warnings' <<<"$R16" && echo 0 || echo 1)"
assert "…naming the count"                       "$(grep -q -- '# Result is 16 lines' <<<"$R16" && echo 0 || echo 1)"
assert "…and it is a WARN, so it exits 0"        "$([[ $R16_RC -eq 0 ]] && echo 0 || echo 1)"
assert "a mismatched fence and a fenced example do not hide it" "$(grep -q -- '# Result is 18 lines' <<<"$RF" && echo 0 || echo 1)"

echo "== a named path is found whatever its form or order, past a 64 KiB FILE_LIST =="
# `printf | grep -q` under pipefail: grep exits on the first match, printf takes SIGPIPE once
# the list outgrows the pipe buffer, and a checked document was also reported SKIP.
BIG="$TMP/big"; mkdir -p "$BIG/knowledge/findings" "$BIG/knowledge/log" "$BIG/knowledge/papercuts"; cd "$BIG"
echo '{ "org": "x", "reposRoot": "/tmp" }' > instance.config.json; echo '# Schema' > SCHEMA.md
doc knowledge/findings/a.md '---' 'type: Finding' 'title: A' 'lesson: l' 'status: current' 'provenance: machine' "timestamp: $TS" '---' 'body'
cp knowledge/findings/a.md knowledge/findings/b.md
PAD="$(printf 'p%.0s' $(seq 1 200))"
for i in $(seq 1 300); do cp knowledge/findings/a.md "knowledge/findings/z$i-$PAD.md"; done
doc knowledge/log/2026-10.md '# 2026-10'
doc knowledge/papercuts/2026-10.md '- a papercut line'
set +e
BIG_AB="$(bash "$VALIDATOR" knowledge/findings/a.md knowledge/findings/b.md 2>&1)"
BIG_BA="$(bash "$VALIDATOR" knowledge/findings/b.md knowledge/findings/a.md 2>&1)"
BIG_ABS_AB="$(bash "$VALIDATOR" "$BIG/knowledge/findings/a.md" "$BIG/knowledge/findings/b.md" 2>&1)"
BIG_ABS_BA="$(bash "$VALIDATOR" "$BIG/knowledge/findings/b.md" "$BIG/knowledge/findings/a.md" 2>&1)"
set -e
assert "the fixture's FILE_LIST is over 64 KiB" \
  "$([[ $(find ./knowledge -name '*.md' | wc -c) -gt 65536 ]] && echo 0 || echo 1)"
assert "two named Findings: checked 2, skipped 0, 0 errors" \
  "$(grep -q 'checked 2, skipped 0, 0 errors, 0 warnings' <<<"$BIG_AB" && echo 0 || echo 1)"
assert "…with no SKIP line"                        "$(grep -q 'SKIP' <<<"$BIG_AB" && echo 1 || echo 0)"
assert "…and the same output in either order, relative or absolute" \
  "$([[ "$BIG_AB" == "$BIG_BA" && "$BIG_AB" == "$BIG_ABS_AB" && "$BIG_AB" == "$BIG_ABS_BA" ]] && echo 0 || echo 1)"
cd "$B"

echo "== the knowledge/index.md drift check is bundle-level, so a named scope leaves it out =="
STALE='carries rows the generator would not produce'
printf '# Knowledge Base — index\n\n| hand-written | row |\n' > knowledge/index.md
set +e
IDX_NAMED="$(bash "$VALIDATOR" knowledge/findings/good.md 2>&1)"
IDX_FULL="$(bash "$VALIDATOR" 2>&1)"
IDX_SELF="$(bash "$VALIDATOR" knowledge/index.md 2>&1)"
IDX_ABS="$(bash "$VALIDATOR" "$B/knowledge/index.md" 2>&1)"
set -e
rm knowledge/index.md
seen() { grep -q -- "$2" <<<"$1" && echo 0 || echo 1; }
assert "a named document on a stale index: no index warning" "$(seen "$IDX_NAMED" '0 errors, 0 warnings')"
assert "a no-argument run on the same stale index still warns" "$(seen "$IDX_FULL" "$STALE")"
assert "naming the index itself still checks it"  "$(seen "$IDX_SELF" "$STALE")"
assert "…by absolute path too"                    "$(seen "$IDX_ABS" "$STALE")"
assert "…without also SKIPping it"                "$(grep -q 'SKIP' <<<"$IDX_SELF" && echo 1 || echo 0)"

echo "== --changed reads git, and refuses when it cannot =="
# The ceiling keeps the answer the fixture's, not that of whatever TMPDIR sits under.
set +e; GIT_CEILING_DIRECTORIES="$TMP" bash "$VALIDATOR" --changed >/dev/null 2>&1; NOGIT_RC=$?; set -e
assert "--changed outside a work tree exits 2"    "$([[ $NOGIT_RC -eq 2 ]] && echo 0 || echo 1)"
G="$TMP/changed"; mkdir -p "$G/knowledge/findings"; cd "$G"
echo '{ "org": "x", "reposRoot": "/tmp" }' > instance.config.json; echo '# Schema' > SCHEMA.md
doc knowledge/findings/committed.md '---' 'type: Finding' 'title: C' 'lesson: l' 'status: current' 'provenance: machine' "timestamp: $TS" '---' 'body'
git init -q . && git add -A \
  && git -c user.email=t@t -c user.name=t -c commit.gpgsign=false commit -qm init
{ printf -- '---\ntype: Finding\ntitle: N\nlesson: l\nstatus: current\nprovenance: machine\ntimestamp: %s\n---\n' "$TS"
  for i in $(seq 1 50); do echo "line $i"; done; } > knowledge/findings/just-written.md
set +e; CH="$(bash "$VALIDATOR" --changed 2>&1)"; set -e
assert "an untracked over-long Finding is caught" "$(grep -q 'just-written.md' <<<"$CH" && echo 0 || echo 1)"
assert "…and the committed clean one is not rechecked" "$(grep -q 'checked 1, skipped 0,' <<<"$CH" && echo 0 || echo 1)"
cd "$B"

echo "== a new depends_on error is scoped to what the uncommitted change adds (D296) =="
DS="$TMP/depscope"; mkdir -p "$DS/projects/p/tasks"; cd "$DS"
echo '{ "org": "x", "reposRoot": "/tmp" }' > instance.config.json; echo '# Schema' > SCHEMA.md
doc projects/p/project.md '---' 'type: Project' 'title: P' 'status: active' "timestamp: $TS" '---' 'body'
dtask() { doc "projects/p/tasks/$1.md" '---' 'type: Task' 'title: T' 'status: ready' "depends_on: [ $2 ]" "timestamp: $TS" '---' 'body'; }
dtask task-001-old 'task-099, projects/p/tasks/task-gone.md, /projects/p/tasks/task-002-new.md'
git init -q . && git add -A && git -c user.email=t@t -c user.name=t -c commit.gpgsign=false commit -qm init
dtask task-002-new 'task-098, projects/p/tasks/task-lost.md, /projects/p/project.md'
set +e; DSO="$(bash "$VALIDATOR" 2>&1)"; set -e
lvl() { grep -B1 -F -- "$1" <<<"$DSO" | awk 'NR == 1 { print $1 }'; }
assert "a committed unresolvable bare id warns"          "$([[ "$(lvl 'depends_on task-099 unresolvable: no task')" == WARN ]] && echo 0 || echo 1)"
assert "…one the change adds errors"                     "$([[ "$(lvl 'depends_on task-098 unresolvable: no task')" == ERROR ]] && echo 0 || echo 1)"
assert "a committed slash-less dangling path warns"      "$([[ "$(lvl 'dangling reference: /projects/p/tasks/task-gone.md')" == WARN ]] && echo 0 || echo 1)"
assert "…one the change adds errors"                     "$([[ "$(lvl 'dangling reference: /projects/p/tasks/task-lost.md')" == ERROR ]] && echo 0 || echo 1)"
assert "a path entry outside tasks/ is not a task path"  "$([[ "$(lvl 'depends_on /projects/p/project.md unresolvable: not a task path')" == ERROR ]] && echo 0 || echo 1)"
assert "…and exactly those three are errors"             "$(grep -q ' 3 errors,' <<<"$DSO" && echo 0 || echo 1)"
cd "$B"

echo "== a clean bundle passes, and --strict still passes with no warnings =="
# task-018/019 stay: they are the two caveat cases that must be CLEAN, not merely unchecked.
rm -f projects/live/tasks/task-00[2-9]*.md projects/live/tasks/task-01[02]*.md \
      projects/live/tasks/task-016*.md projects/live/tasks/task-017*.md \
      projects/live/tasks/task-02[01]*.md projects/live/tasks/task-03[0235]*.md projects/live/tasks/task-04[1-4]*.md \
      knowledge/services/bad-service.md knowledge/services/deploy-bad.md knowledge/services/repo-bare.md \
      knowledge/findings/no-lesson.md knowledge/findings/too-long.md \
      knowledge/references/bad-ref.md knowledge/references/no-status-ref.md
set +e
CLEAN="$(bash "$VALIDATOR" 2>&1)"; CRC=$?
CLEAN_STRICT_RC=0; bash "$VALIDATOR" --strict >/dev/null 2>&1 || CLEAN_STRICT_RC=$?
set -e
assert "a clean bundle exits 0"                   "$([[ $CRC -eq 0 ]] && echo 0 || echo 1)"
assert "a clean bundle reports 0 errors"          "$(grep -q '0 errors, 0 warnings' <<<"$CLEAN" && echo 0 || echo 1)"
assert "--strict passes when there are no warnings" "$([[ $CLEAN_STRICT_RC -eq 0 ]] && echo 0 || echo 1)"

echo "== objectives/ is optional: no directory, and a project anchored on its own criteria =="
# SCHEMA.md makes `objectives/` an opt-in layer and `objective:` optional, so a bundle with
# neither must be VALID — not merely unchecked. A second fixture, because the one above is
# built around an objective and cannot answer this.
NOOBJ="$TMP/no-objectives"
mkdir -p "$NOOBJ/projects/solo/tasks" "$NOOBJ/knowledge/findings"
cd "$NOOBJ"
echo '{ "org": "x", "reposRoot": "/tmp" }' > instance.config.json
echo '# Schema' > SCHEMA.md
doc projects/solo/project.md '---' 'type: Project' 'title: Solo' 'kind: build' \
  'success_criteria: [ "harness suite 277/0 (today: 277/0)", "seed CLAUDE.md under 22136 bytes" ]' \
  'status: active' "timestamp: $TS" '---' 'body'
doc projects/solo/tasks/task-001-solo.md '---' 'type: Task' 'title: Solo' 'status: ready' \
  'project: /projects/solo/project.md' "timestamp: $TS" '---' 'body'
set +e
NOOBJ_OUT="$(bash "$VALIDATOR" 2>&1)"; NOOBJ_RC=$?
NOOBJ_STRICT_RC=0; bash "$VALIDATOR" --strict >/dev/null 2>&1 || NOOBJ_STRICT_RC=$?
set -e
assert "a bundle with no objectives/ exits 0"    "$([[ $NOOBJ_RC -eq 0 ]] && echo 0 || echo 1)"
assert "…with 0 errors and 0 warnings"           "$(grep -q '0 errors, 0 warnings' <<<"$NOOBJ_OUT" && echo 0 || echo 1)"
assert "…and --strict passes too"                "$([[ $NOOBJ_STRICT_RC -eq 0 ]] && echo 0 || echo 1)"
assert "a project with success_criteria and no objective: is silent" \
  "$(grep -q 'projects/solo/project.md' <<<"$NOOBJ_OUT" && echo 1 || echo 0)"
assert "…and its documents were actually checked, not skipped" \
  "$(grep -q 'checked 2, skipped 0,' <<<"$NOOBJ_OUT" && echo 0 || echo 1)"

echo "== malformed frontmatter is an error, per measured fault class =="
# Each of these four made a real document unreadable to every YAML consumer while
# passing every field check in this script. The validator is bash + awk, so these are
# the classes that have been SEEN, checked structurally — not a YAML parse.
mkdir -p "$TMP/fm/projects/p/tasks" && cd "$TMP/fm"
echo '{ "org": "x", "reposRoot": "/tmp" }' > instance.config.json
mkdir -p .loopd && touch .loopd/SCHEMA.md SCHEMA.md

fmdoc() { # <file> <lines...>
  local f="$1"; shift; mkdir -p "$(dirname "$f")"; printf '%s\n' "$@" > "$f"
}
fmdoc projects/p/tasks/task-001-two-entries.md '---' 'type: Task' 'title: T' 'status: draft' \
  "timestamp: $TS" 'advisor_notes:' '  - "first entry."  - "second opened on the same line"' '---' 'body'
fmdoc projects/p/tasks/task-002-inner-quotes.md '---' 'type: Task' 'title: T' 'status: draft' \
  "timestamp: $TS" 'acceptance_criteria:' '  - "include already lists ["src/**/*", "test/**/*"] so it is covered"' '---' 'body'
fmdoc projects/p/tasks/task-003-colon-space.md '---' 'type: Task' 'title: T' 'status: draft' \
  "timestamp: $TS" 'description: Unblock the deploy: port the guard first' '---' 'body'
fmdoc projects/p/tasks/task-004-reserved.md '---' 'type: Task' 'title: T' 'status: draft' \
  "timestamp: $TS" 'description: `gh pr view --json reviewThreads` errors' '---' 'body'
# the control: every shape above, written legally
fmdoc projects/p/tasks/task-005-legal.md '---' 'type: Task' 'title: T' 'status: draft' \
  "timestamp: $TS" 'description: "Fine: this value is quoted"' 'acceptance_criteria:' \
  '  - "he said \"hello\" and that is escaped"' '  - "a url http://example.com/a:b is not a mapping"' \
  '  - "trailing text after a backtick `cmd` is fine"' '---' 'body'
# A block scalar is opaque text: prose inside it may carry the shapes above and is not
# a fault. Skipping it is what the entry rule is anchored for.
fmdoc projects/p/tasks/task-006-block-scalar.md '---' 'type: Task' 'title: T' 'status: draft' \
  "timestamp: $TS" 'description: |' '  a quoted list in prose: "one"  - "two" stays prose' \
  '  - a dash-led line is block content, not an entry' '  and a colon: space pair is legal here' '---' 'body'
# A single-quoted entry needs no escaping for a double quote, so "one"  - "two" inside
# one is prose. The rule is anchored to a structural entry for exactly this.
fmdoc projects/p/tasks/task-007-single-quoted.md '---' 'type: Task' 'title: T' 'status: draft' \
  "timestamp: $TS" 'acceptance_criteria:' "  - 'he said \"one\"  - \"two\" in one breath'" '---' 'body'
# …and the anchoring must still see past an ESCAPED quote to the real delimiter.
fmdoc projects/p/tasks/task-008-escaped-then-split.md '---' 'type: Task' 'title: T' 'status: draft' \
  "timestamp: $TS" 'acceptance_criteria:' '  - "he said \"go\""  - "and left"' '---' 'body'
# A trailing inline comment is not part of the scalar, so the quotes inside it are not
# inner ones. Rule 3 strips one already; rule 2 flagged this and skipped the document,
# which is why the timestamp below is missing: the field checks must still reach it.
fmdoc projects/p/tasks/task-009-inline-comment.md '---' 'type: Task' 'title: T' 'status: draft' \
  'acceptance_criteria:' '  - "ship it" # reviewer said "go"' '---' 'body'
set +e; FM_OUT="$(bash "$VALIDATOR" 2>&1)"; set -e
fm_saw() { grep -q -- "$1" <<<"$FM_OUT" && echo 0 || echo 1; }
# The path and the message land on TWO lines, so a document counts as flagged only
# when the message follows its own ERROR line. Grepping both on one line finds nothing.
fm_flagged() { grep -q 'malformed' <<<"$(printf '%s\n' "$FM_OUT" | grep -A1 -- "$1")" && echo 0 || echo 1; }
fm_clean() { [ "$(fm_flagged "$1")" = 1 ] && echo 0 || echo 1; }

assert "a list entry opened on another entry's line is an error" "$(fm_saw "opened on another entry")"
assert "unescaped inner quotes in a quoted entry are an error"   "$(fm_saw "unescaped double quotes")"
assert "an unquoted value with a colon-space pair is an error"   "$(fm_saw "contains a colon-space pair")"
assert "an unquoted value opening on a reserved indicator is an error" "$(fm_saw "YAML reserves at the start")"
assert "the message names the offending line"                    "$(fm_saw "line 6:")"
assert "the legal control document is NOT flagged"                "$(fm_clean task-005-legal)"
assert "a block scalar's prose is NOT read as syntax"             "$(fm_clean task-006-block-scalar)"
assert "a single-quoted entry's inner quotes are NOT a delimiter" "$(fm_clean task-007-single-quoted)"
assert "…and an escaped quote does not hide a real split entry"   "$(fm_flagged task-008-escaped-then-split)"
# A malformed document stops at the structure fault, the way an unterminated block does:
# the field checks below it read lines, and lines lie about a broken block.
assert "a malformed document is not also field-checked" \
  "$(grep -q 'task-001-two-entries.md.*missing required' <<<"$FM_OUT" && echo 1 || echo 0)"
assert "an entry whose inline comment carries quotes is NOT flagged" "$(fm_clean task-009-inline-comment)"
assert "…and that document is still field-checked" \
  "$(grep -q 'missing required field: timestamp' <<<"$(printf '%s\n' "$FM_OUT" | grep -A1 'task-009-inline-comment.md')" && echo 0 || echo 1)"

cd "$B"

echo "== provenance: required on all five knowledge types, from a closed set =="
P="$TMP/prov"; mkdir -p "$P"; cd "$P"
echo '{ "org": "x", "reposRoot": "/tmp" }' > instance.config.json; echo '# Schema' > SCHEMA.md
for v in machine mixed human; do
  doc "knowledge/findings/ok-$v.md" '---' 'type: Finding' 'title: F' 'lesson: l' 'status: current' "provenance: $v" "timestamp: $TS" '---' 'body'
done
doc knowledge/teams/none.md '---' 'type: Team' 'title: T' "timestamp: $TS" '---' 'body'
doc knowledge/runbooks/none.md '---' 'type: Runbook' 'title: R' "timestamp: $TS" '---' 'body'
doc knowledge/services/none.md '---' 'type: Service' 'title: S' 'status: active' "timestamp: $TS" '---' 'body'
doc knowledge/references/none.md '---' 'type: Reference' 'title: R' 'status: current' "timestamp: $TS" '---' 'body'
doc knowledge/findings/none.md '---' 'type: Finding' 'title: F' 'lesson: l' 'status: current' "timestamp: $TS" '---' 'body'
doc knowledge/runbooks/bot.md '---' 'type: Runbook' 'title: R' 'provenance: bot' "timestamp: $TS" '---' 'body'
# Only the frontmatter counts: a body line of the same shape is prose.
doc knowledge/teams/body-only.md '---' 'type: Team' 'title: T' "timestamp: $TS" '---' 'provenance: machine'
{ printf '%s\n' '---' 'type: Finding' 'title: Forty' 'lesson: l' 'status: current' 'provenance: machine' "timestamp: $TS" '---'
  for i in $(seq 32); do echo "line $i"; done; } > knowledge/findings/forty.md
set +e; POUT="$(bash "$VALIDATOR" 2>&1)"; set -e
pmiss() { grep -q "requires provenance" <<<"$(printf '%s\n' "$POUT" | grep -A1 "ERROR  knowledge/$1")" && echo 0 || echo 1; }
for k in teams/none runbooks/none services/none references/none findings/none; do
  assert "a missing provenance is an ERROR on $k" "$(pmiss "$k.md")"
done
assert "…and the message names the repair" "$(grep -q 'migrate-bundle.sh --apply fills it from git' <<<"$POUT" && echo 0 || echo 1)"
assert "a value outside the set is an ERROR" "$(grep -q "provenance 'bot' is not one of: machine mixed human" <<<"$POUT" && echo 0 || echo 1)"
assert "a body line is not the field" "$(pmiss teams/body-only.md)"
assert "machine, mixed and human are all silent" "$(grep -q 'ok-' <<<"$POUT" && echo 1 || echo 0)"
assert "the provenance line is not counted against the 40-line cap" "$(grep -q 'forty.md' <<<"$POUT" && echo 1 || echo 0)"
assert "exactly the seven faulty documents error" "$(grep -q ', 7 errors,' <<<"$POUT" && echo 0 || echo 1)"
cd "$B"

echo "== a Q<n> open question needs a '### Q<n>' block: warned, never an error =="
QB="$TMP/questions"
mkdir -p "$QB/projects/q/tasks" && cd "$QB"
echo '{ "org": "x", "reposRoot": "/tmp" }' > instance.config.json
echo '# Schema' > SCHEMA.md
qtask() { # <file> <open_questions line> <body lines...>
  local f="$1" oq="$2"; shift 2
  doc "projects/q/tasks/$f" '---' 'type: Task' 'title: Q' 'status: draft' "$oq" "timestamp: $TS" '---' "$@"
}
DEPTHS=( 'Context:' '- Depth 1: one sentence.' '- Depth 2: one paragraph.' '- Depth 3: everything.' )
qtask complete.md 'open_questions: [ "Q1: which region?", "Q2: which tier? --- standard" ]' \
  '# Context' '```markdown' '### Q2' '```' '## Question details' '' \
  '### Q1' 'Recommendation: eu-central-1' 'Options:' '1. eu-central-1' '2. us-east-1' "${DEPTHS[@]}" '' \
  '### Q2' 'Recommendation: standard' 'Options:' '1. standard' "${DEPTHS[@]}" '' '# Notes' 'n'
qtask missing.md 'open_questions: [ "Q1: which region?" ]' '# Context' '```' '## Question details' '### Q1' '```'
qtask no-options.md 'open_questions: [ "Q1: which region?" ]' '## Question details' '### Q1' \
  'Recommendation: eu-central-1' 'Options:' "${DEPTHS[@]}"
qtask other-label.md 'open_questions: [ "Q1: which region?" ]' '## Question details' '### Q1' \
  'Recommendation: eu-central-1' 'Options:' 'Rationale:' '1. a numbered line under another field' "${DEPTHS[@]}"
qtask two-depths.md 'open_questions: [ "Q1: which region?" ]' '## Question details' '### Q1' \
  'Recommendation: eu-central-1' 'Options:' '1. eu-central-1' 'Context:' '- Depth 1: s.' '- Depth 2: p.' '- Depth 3:'
qtask exempt.md 'open_questions: [ "Promote the proposed Finding?", "advisor: Q3: is the approach sound?" ]' 'body'
set +e
QOUT="$(bash "$VALIDATOR" 2>&1)"; QRC=$?
QSTRICT_RC=0; bash "$VALIDATOR" --strict >/dev/null 2>&1 || QSTRICT_RC=$?
set -e
qsaw() {
  local ctx
  ctx="$(grep -A1 "WARN   projects/q/tasks/$1" <<<"$QOUT" || true)"
  grep -q -- "$2" <<<"$ctx" && echo 0 || echo 1
}
qsilent() { grep -q "projects/q/tasks/$1" <<<"$QOUT" && echo 1 || echo 0; }
assert "a complete block validates clean (a fenced example is not a block)" "$(qsilent complete.md)"
assert "a missing block warns"                      "$(qsaw missing.md "open question Q1 has no '### Q1' block")"
assert "empty options warn"                         "$(qsaw no-options.md "'### Q1' has an empty 'Options:' list")"
assert "a numbered line under a later field is not an option" "$(qsaw other-label.md "'### Q1' has an empty 'Options:' list")"
assert "two depths warn"                            "$(qsaw two-depths.md "'### Q1' has 2 of 3 context depths")"
assert "unlabelled and advisor: questions get no warning" "$(qsilent exempt.md)"
assert "exactly four warnings, no errors"           "$(grep -q '0 errors, 4 warnings' <<<"$QOUT" && echo 0 || echo 1)"
assert "…so a plain run exits 0"                    "$([[ $QRC -eq 0 ]] && echo 0 || echo 1)"
assert "…and only --strict fails it"                "$([[ $QSTRICT_RC -eq 1 ]] && echo 0 || echo 1)"
cd "$B"

echo "== no Recommendation: warns bundle-wide, and errors only on a question this change adds =="
RB="$TMP/recs"
mkdir -p "$RB/projects/q/tasks" && cd "$RB"
echo '{ "org": "x", "reposRoot": "/tmp" }' > instance.config.json
echo '# Schema' > SCHEMA.md
NOREC=( 'Options:' '1. eu-central-1' "${DEPTHS[@]}" '' )
REC=( 'Recommendation: eu-central-1' "${NOREC[@]}" )
qtask old.md 'open_questions: [ "Q1: which region?" ]' '## Question details' '### Q1' "${NOREC[@]}"
GIT() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }
GIT init -q . && GIT add -A && GIT commit -qm init
set +e; ROUT_OLD="$(bash "$VALIDATOR" 2>&1)"; ROLD_RC=$?; set -e
qtask old.md 'open_questions: [ "Q1: which region?", "Q2: which tier?", "Q3: which zone?", "Q4: advisor: is it sound?", "Q5: which size?" ]' \
  '## Question details' '### Q1' "${NOREC[@]}" '### Q2' "${NOREC[@]}" '### Q3' "${REC[@]}" '### Q4' "${NOREC[@]}"
qtask fresh.md 'open_questions: [ "Q1: which region?" ]' '## Question details' '### Q1' "${NOREC[@]}"
set +e; ROUT="$(bash "$VALIDATOR" 2>&1)"; RRC=$?; set -e
rsaw() { grep -qF -- "$4" <<<"$(grep -A1 -E "$1 +projects/q/tasks/$2" <<<"$3")" && echo 0 || echo 1; }
assert "a committed question without one warns"   "$(rsaw WARN old.md "$ROUT_OLD" "'### Q1' has no 'Recommendation:' line")"
assert "…and that run has no error"               "$([[ $ROLD_RC -eq 0 ]] && echo 0 || echo 1)"
assert "it still only warns once the doc changes" "$(rsaw WARN old.md "$ROUT" "'### Q1' has no 'Recommendation:' line")"
assert "a question this change adds errors"       "$(rsaw ERROR old.md "$ROUT" "open question Q2 is new in this change")"
assert "…and so does one with no block at all"    "$(rsaw ERROR old.md "$ROUT" "open question Q5 is new in this change")"
assert "…and every question of an uncommitted doc" "$(rsaw ERROR fresh.md "$ROUT" "open question Q1 is new in this change")"
assert "a new question that carries one is silent" "$(grep -q "Q3" <<<"$ROUT" && echo 1 || echo 0)"
assert "an advisor: question stays exempt"        "$(grep -q "Q4" <<<"$ROUT" && echo 1 || echo 0)"
assert "exactly three errors, and the run fails"  "$(grep -q ', 3 errors,' <<<"$ROUT" && [[ $RRC -eq 1 ]] && echo 0 || echo 1)"
assert "a new question with no block names the missing block, once" \
  "$([[ "$(grep -c "Q5 is new in this change and has no '### Q5' block" <<<"$ROUT")" == 1 ]] \
     && ! grep -q "open question Q5 has no '### Q5' block" <<<"$ROUT" && echo 0 || echo 1)"
GIT add -A && GIT commit -qm second
GIT mv projects/q/tasks/old.md projects/q/tasks/moved.md
mkdir -p projects/r/tasks && mv projects/q/tasks/fresh.md projects/r/tasks/fresh.md
set +e; MOUT="$(bash "$VALIDATOR" 2>&1)"; set -e
assert "a git mv keeps its committed questions committed" "$(rsaw WARN moved.md "$MOUT" "'### Q2' has no 'Recommendation:' line")"
assert "…and so does a plain mv"                  "$(grep -qF "fresh.md" <<<"$(grep -A1 -E 'WARN +projects/r/tasks/fresh.md' <<<"$MOUT")" && echo 0 || echo 1)"
assert "…so a move errors on nothing"             "$(grep -q ', 0 errors,' <<<"$MOUT" && echo 0 || echo 1)"
GIT add -A && GIT commit -qm moved
mv projects/q/tasks/moved.md projects/q/tasks/renamed.md
set +e; NOUT="$(bash "$VALIDATOR" 2>&1)"; set -e
assert "an unstaged rename beside a deletion is unknown: it warns" "$(rsaw WARN renamed.md "$NOUT" "'### Q2' has no 'Recommendation:' line")"
assert "…and errors on nothing"                   "$(grep -q ', 0 errors,' <<<"$NOUT" && echo 0 || echo 1)"
GIT add -A && GIT commit -qm renamed
pad="$(printf 'filler line for a document larger than any pipe buffer\n%.0s' $(seq 1 4000))"
qtask big.md 'open_questions: [ "Q1: which region?" ]' '## Question details' '### Q1' "${REC[@]}" "$pad"
GIT add -A && GIT commit -qm big
qtask big.md 'open_questions: [ "Q1: which region?", "Q2: which tier?" ]' '## Question details' '### Q1' "${REC[@]}" '### Q2' "${NOREC[@]}" "$pad"
set +e; BOUT="$(bash "$VALIDATOR" 2>&1)"; set -e
assert "a large document's new question still errors" "$(rsaw ERROR big.md "$BOUT" "open question Q2 is new in this change")"
cd "$B"

echo "== a baseline of standing errors: opt-in, keyed on path plus message, counted as a multiset =="
BL="$TMP/baseline"; mkdir -p "$BL/projects/b/tasks" && cd "$BL"
echo '{}' > instance.config.json
btask() { # <name> <status> [caveat...] — caveats make repeatable, identical errors
  local n="$1" st="$2" c; shift 2
  { printf -- '---\ntype: Task\ntitle: %s\nstatus: %s\ntimestamp: %s\nopen_caveats:\n' "$n" "$st" "$TS"
    for c in "$@"; do printf '  - "%s"\n' "$c"; done; printf -- '---\nbody\n'; } > "projects/b/tasks/$n.md"
}
BGIT() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -c user.email=t@t -c "user.name=$1" -c commit.gpgsign=false "${@:2}"; }
btask task-001-a activ; btask task-002-b done "c1"; btask task-003-c ready
BGIT Alice init -q . && BGIT Alice add -A && BGIT Alice commit -qm init
run() { set +e; OUT="$(bash "$VALIDATOR" "$@" 2>&1)"; RC=$?; set -e; }
SUMMARY='validate-bundle: checked 3, skipped 0, 2 errors, 0 warnings.'
run; RAW="$OUT"
run --write-baseline --changed
assert "--write-baseline refuses --changed (exit 2)" "$([[ $RC -eq 2 ]] && echo 0 || echo 1)"
run --write-baseline .loopd/validate-baseline.txt projects/b/tasks/task-001-a.md
assert "…and refuses paths (exit 2)" "$([[ $RC -eq 2 ]] && echo 0 || echo 1)"
assert "…writing nothing" "$([[ ! -e .loopd/validate-baseline.txt ]] && echo 0 || echo 1)"
run --write-baseline
assert "--write-baseline writes the tracked file and exits 0" "$([[ $RC -eq 0 && -f .loopd/validate-baseline.txt ]] && echo 0 || echo 1)"
assert "…one row per error, path plus message" \
  "$([[ "$(grep -c '^validate	projects/b/tasks/task-00[12]-[ab].md	' .loopd/validate-baseline.txt)" -eq 2 ]] && echo 0 || echo 1)"
run --baseline
assert "an uncommitted baseline is read raw, with a warning" "$([[ $RC -eq 1 ]] && [[ "$(saw 'baseline not read — .loopd/validate-baseline.txt has uncommitted changes')" == 0 ]] && echo 0 || echo 1)"
BGIT project-manager add -A && BGIT project-manager commit -qm baseline
run --baseline
assert "a baseline last committed by a role is read raw" "$([[ $RC -eq 1 ]] && [[ "$(saw 'last committed by project-manager, not a human')" == 0 ]] && echo 0 || echo 1)"
LONE="$TMP/lone"; mkdir -p "$LONE/scripts" "$LONE/agents"; cp "$(dirname "$VALIDATOR")/validate-baseline.sh" "$LONE/scripts/"
printf '# roster\n' > "$LONE/agents/index.md"
LONE_RC=0; LONE_OUT="$(bash -c '. "$1"; vb_trusted . .loopd/validate-baseline.txt' _ "$LONE/scripts/validate-baseline.sh")" || LONE_RC=$?
assert "outside the plugin tree no agent list is trusted, so a role's baseline stays unread" \
  "$([[ $LONE_RC -eq 1 && "$LONE_OUT" == *"agent list is unreadable"* ]] && echo 0 || echo 1)"
ln -s "$(dirname "$VALIDATOR")/validate-baseline.sh" "$LONE/linked.sh"
assert "…while a link to the plugin's own copy still names the role" \
  "$([[ "$(bash -c '. "$1"; vb_trusted . .loopd/validate-baseline.txt' _ "$LONE/linked.sh" || true)" == *"by project-manager, not a human"* ]] && echo 0 || echo 1)"
BGIT Alice commit -q --allow-empty -m noop; echo >> .loopd/validate-baseline.txt; BGIT Alice commit -qam human
run --baseline
assert "every error baselined => exit 0" "$([[ $RC -eq 0 ]] && echo 0 || echo 1)"
assert "…the summary line is byte-identical, N = all errors" "$(grep -qxF "$SUMMARY" <<<"$OUT" && grep -qxF "$SUMMARY" <<<"$RAW" && echo 0 || echo 1)"
assert "…and the counts follow it on their own line" "$([[ "$(grep -A1 -xF "$SUMMARY" <<<"$OUT")" == "$SUMMARY"$'\n''validate-bundle: baselined 2, new 0, fixed 0.' ]] && echo 0 || echo 1)"
assert "…naming no baselined error" "$(grep -q '  ERROR  ' <<<"$OUT" && echo 1 || echo 0)"
run
assert "without --baseline: today's raw output and exit code" "$([[ $RC -eq 1 && "$OUT" == "$RAW" ]] && echo 0 || echo 1)"
btask task-001-a activ; printf -- '---\ntype: Task\ntitle: a\nstatus: activ\n---\n' > projects/b/tasks/task-001-a.md
run --baseline
assert "a second, different error in a baselined file => exit 1" "$([[ $RC -eq 1 ]] && echo 0 || echo 1)"
assert "…naming only the new one" "$([[ "$(grep -c '  ERROR  ' <<<"$OUT")" -eq 1 ]] && [[ "$(saw 'missing required field: timestamp')" == 0 ]] && echo 0 || echo 1)"
assert "…counted" "$(saw 'validate-bundle: baselined 2, new 1, fixed 0.')"
btask task-001-a activ; btask task-002-b done "c1" "c1"
run --baseline
assert "the same error twice where the baseline has it once => new 1 (multiset)" "$([[ $RC -eq 1 ]] && [[ "$(saw 'baselined 2, new 1, fixed 0.')" == 0 ]] && echo 0 || echo 1)"
btask task-002-b done
run --baseline
assert "a fixed error counts on a full run" "$([[ $RC -eq 0 ]] && [[ "$(saw 'validate-bundle: baselined 1, new 0, fixed 1.')" == 0 ]] && echo 0 || echo 1)"
run --baseline projects/b/tasks/task-001-a.md
assert "a scoped run compares only the rows of the paths it checked" "$(saw 'validate-bundle: baselined 1, new 0.')"
assert "…and prints no fixed" "$(grep -q 'fixed' <<<"$OUT" && echo 1 || echo 0)"
btask task-003-c activ
run --baseline --changed
assert "--changed sees the new error and not the other file's fixed row" "$([[ $RC -eq 1 ]] && [[ "$(saw 'validate-bundle: baselined 0, new 1.')" == 0 ]] && echo 0 || echo 1)"
btask task-003-c ready; btask task-002-b done "c1"
sed 's/(one of: [^)]*)/(one of: draft ready done)/' .loopd/validate-baseline.txt > "$TMP/bl.old" && mv "$TMP/bl.old" .loopd/validate-baseline.txt
BGIT Alice commit -qam "an older release's list"
assert "the fixture's list really differs from today's" "$(grep -q 'one of: draft ready done)' .loopd/validate-baseline.txt && echo 0 || echo 1)"
run --baseline
assert "a changed '(one of: …)' list neither adds nor fixes a row" "$([[ $RC -eq 0 ]] && [[ "$(saw 'baselined 2, new 0, fixed 0.')" == 0 ]] && echo 0 || echo 1)"
run --write-baseline "$TMP/pre.txt"
assert "--write-baseline <file> writes that file and leaves the tracked one" "$([[ $RC -eq 0 && -f "$TMP/pre.txt" && -z "$(BGIT Alice status --porcelain)" ]] && echo 0 || echo 1)"
run --against "$TMP/pre.txt"
assert "--against <file> => exit 0 when nothing is new" "$([[ $RC -eq 0 ]] && [[ "$(saw 'baselined 2, new 0, fixed 0.')" == 0 ]] && echo 0 || echo 1)"
btask task-003-c activ
run --against "$TMP/pre.txt"
assert "--against <file> => exit 1 naming each new error" "$([[ $RC -eq 1 ]] && [[ "$(saw "status 'activ' is not valid")" == 0 ]] && [[ "$(grep -c '  ERROR  ' <<<"$OUT")" -eq 1 ]] && echo 0 || echo 1)"
run --against "$TMP/missing.txt"
assert "--against a missing file => exit 2" "$([[ $RC -eq 2 ]] && echo 0 || echo 1)"
run --baseline --against "$TMP/pre.txt"
assert "--baseline with --against => exit 2" "$([[ $RC -eq 2 ]] && echo 0 || echo 1)"
cp .loopd/validate-baseline.txt "$TMP/bl.keep"
run --write-baseline "$TMP/a.txt" --write-baseline
assert "a repeated --write-baseline => exit 2, writing nothing" \
  "$([[ $RC -eq 2 && ! -e "$TMP/a.txt" ]] && cmp -s .loopd/validate-baseline.txt "$TMP/bl.keep" && echo 0 || echo 1)"
cp projects/b/tasks/task-001-a.md "$TMP/doc.keep"
run --write-baseline projects/b/tasks/task-001-a.md
assert "--write-baseline over a file it did not write => exit 2, untouched" \
  "$([[ $RC -eq 2 ]] && cmp -s projects/b/tasks/task-001-a.md "$TMP/doc.keep" && echo 0 || echo 1)"
run --write-baseline .loopd
assert "…and over a directory" "$([[ $RC -eq 2 ]] && echo 0 || echo 1)"
: > "$TMP/empty.txt"; run --write-baseline "$TMP/empty.txt"
assert "an empty file (mktemp's) is written" "$([[ $RC -eq 0 && -s "$TMP/empty.txt" ]] && echo 0 || echo 1)"
for flag in --skip-worktree --assume-unchanged; do
  BGIT Alice update-index "$flag" .loopd/validate-baseline.txt
  run --write-baseline
  assert "$flag: the fixture's edit reads clean" "$([[ -z "$(BGIT Alice status --porcelain -- .loopd)" ]] && echo 0 || echo 1)"
  run --baseline
  assert "…and the baseline is read raw" "$([[ $RC -eq 1 ]] && [[ "$(saw 'baseline not read')" == 0 ]] && echo 0 || echo 1)"
  BGIT Alice update-index "${flag/--/--no-}" .loopd/validate-baseline.txt
  BGIT Alice checkout -- .loopd/validate-baseline.txt
done
run --write-baseline; BGIT project-manager commit -qam "a role's baseline"
FORGED="$(BGIT Alice cat-file commit HEAD | sed 's/^author project-manager/author Alice/' | BGIT Alice hash-object -t commit -w --stdin)"
BGIT Alice replace HEAD "$FORGED"
assert "the fixture's replace ref shows a human author" "$([[ "$(BGIT Alice log -1 --format=%an)" == Alice ]] && echo 0 || echo 1)"
run --baseline
assert "…and a replace ref does not launder a role's commit" "$([[ $RC -eq 1 ]] && [[ "$(saw 'by project-manager, not a human')" == 0 ]] && echo 0 || echo 1)"
cd "$B"

echo "== the batched closeout: one validation against the pre-run set, never the tracked baseline alone (task-006) =="
CB="$TMP/closeout"; mkdir -p "$CB/projects/alpha/tasks" "$CB/projects/keep/tasks" && cd "$CB"
echo '{}' > instance.config.json; printf 'tmp/\n' > .gitignore
printf -- '---\ntype: Task\ntitle: a\nstatus: done\ntimestamp: %s\n---\n' "$TS" > projects/alpha/tasks/task-001-a.md
printf -- '---\ntype: Task\ntitle: k\nstatus: ready\ndepends_on: [ /projects/alpha/tasks/task-001-a.md ]\ntimestamp: %s\n---\n' "$TS" > projects/keep/tasks/task-001-k.md
BGIT Alice init -q . && BGIT Alice add -A && BGIT Alice commit -qm init
BGIT Alice init -q --bare "$TMP/closeout-remote.git" && BGIT Alice remote add origin "$TMP/closeout-remote.git" && BGIT Alice push -q origin HEAD:main
mv projects/alpha "$TMP/alpha.keep"; run --write-baseline; mv "$TMP/alpha.keep" projects/alpha
BGIT Alice add -A && BGIT Alice commit -qm "a human's baseline, written while the ref dangled"
BATCH="$(dirname "$VALIDATOR")/close-batch.sh"
set +e; bash "$BATCH" preflight alpha >/dev/null 2>&1; PRC=$?; set -e
assert "the closeout records its pre-run set with --write-baseline <file>" \
  "$([[ $PRC -eq 0 ]] && grep -q 'validate-bundle baseline' tmp/close-project/pre-run.txt && echo 0 || echo 1)"
BGIT Alice rm -rq projects/alpha
HEAD0="$(BGIT Alice rev-parse HEAD)"; REMOTE0="$(BGIT Alice --git-dir="$TMP/closeout-remote.git" rev-parse main)"
run --baseline
assert "the tracked baseline alone would hide the closeout's dangling ref" "$([[ $RC -eq 0 ]] && echo 0 || echo 1)"
set +e; COUT="$(bash "$BATCH" validate alpha 2>&1)"; CRC=$?; set -e
assert "…the pre-run set does not: --against <file> refuses it" \
  "$([[ $CRC -eq 1 ]] && grep -q 'baselined 0, new 1' <<<"$COUT" && echo 0 || echo 1)"
assert "…naming the slug" "$(grep -qxF 'refused: a new error names alpha' <<<"$COUT" && echo 0 || echo 1)"
assert "…committing nothing" "$([[ "$(BGIT Alice rev-parse HEAD)" == "$HEAD0" ]] && echo 0 || echo 1)"
assert "…pushing nothing" "$([[ "$(BGIT Alice --git-dir="$TMP/closeout-remote.git" rev-parse main)" == "$REMOTE0" ]] && echo 0 || echo 1)"
assert "…and restoring the folder" "$([[ -f projects/alpha/tasks/task-001-a.md && -z "$(BGIT Alice status --porcelain)" ]] && echo 0 || echo 1)"
cd "$B"

echo "== refusing to run outside an instance root =="
mkdir -p "$TMP/notabundle" && cd "$TMP/notabundle"
set +e; bash "$VALIDATOR" >/dev/null 2>&1; OUTSIDE=$?; set -e
assert "exits 2 without SCHEMA.md + instance.config.json" "$([[ $OUTSIDE -eq 2 ]] && echo 0 || echo 1)"

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[[ $fail -eq 0 ]]
