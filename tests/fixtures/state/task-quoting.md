---
type: Task
title: "Quote `backticks`, commas, and a colon: here"
description: 'It''s single-quoted, with "double" quotes inside'
kind: build
status: in-review   # a trailing comment
assignee: software-engineer
owner: example-user-007
target_repo: example-org/example-repo
depends_on: [ "/projects/demo/tasks/task-001-a.md", "/projects/demo/tasks/task-002-b.md" ]
acceptance_criteria:
  - "A criterion with `code`, a comma, and a ` --- ` divider"
  - 'Single-quoted, it''s fine --- still one entry'
  - plain entry # with a comment
  - "Escaped \"quote\" and a back\\slash"
open_questions: [ ]
answered_questions:
  - "2026-12-01T10:00:00Z by example-user-007 · Q1: which one? --- the first, because `a, b`"
pr: [ "https://github.com/example-org/example-repo/pull/12", "https://github.com/example-org/example-repo/pull/13" ]
pr_criteria: [ "1 · 1, 2", "2 · 3, 4" ]
branch: feat/quoting
worktree: /tmp/example/_wt/task-quoting
session: 0a1b2c3d-0000-4000-8000-00000000000a
stall_count: 2
last_blocker: "the same `check` failed, twice"
do_not_repeat:
  - "tried a, then b --- both failed on `lint`"
timestamp: 2026-12-01T10:00:00Z
---

# Context

status: this line is in the body and is not a key
