---
type: Task
title: Flow lists across lines
kind: research
not_before: 2026-12-23
status: in-progress
assignee: qa-reviewer
imported: upstream
depends_on: [ /projects/demo/tasks/task-001-a.md,
  /projects/demo/tasks/task-003-c.md ]
pr: https://github.com/example-org/example-repo/pull/7
open_questions: [ "Q1: a question, with a comma --- and no answer", 'Q2: it''s open' ]
answered_questions: []
acknowledged_decisions: [ "D1: kept the awk reader --- ok" ]
advisor_notes:
  - "2026-12-01T09:00:00Z · a note with `code` [class: major]"
caveats: [ "a caveat" ]
open_caveats: [ ]
unverified_criteria: [ "criterion 3" ]
artifacts:
  - /projects/demo/deliverables/report.md
inputs: [ "/projects/demo/sources/a.md" ]
inputs_hash: 0123abcd
head_sha: 0123456789abcdef0123456789abcdef01234567
pr_mergeable: "true"
ui: false
stacked: true
owner_merges: true
model: sonnet
reviewer: qa-reviewer
verdict: pass
need: none
lenses: [ security, "data, integrity" ]
order: 3
phase: 2
timebox: 2d
continued: 1
original_request: "Build it: one line, with `code`, commas, and ` --- ` inside"
pre_mortem: "it fails because the parser drops a quoted comma"
---
body
