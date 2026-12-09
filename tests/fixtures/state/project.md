---
type: Project
title: "Demo project: a synthetic fixture"
description: A project document with every project key.
kind: build
status: active
objective: "Ship the demo, then stop"
success_criteria:
  - "Zero `cfg()` definitions, measured with `git grep`"
  - 'A second, with a comma'
non_goals: [ "no emitter", "no round-trip" ]
exit_criteria: [ "all tasks done" ]
cost_of_not_doing: "the readers drift, one per script"
autonomy: assisted
browser: none
clis: []
deliverables: [ "a parser" ]
deliverable_paths: [ /projects/demo/deliverables/ ]
decisions:
  - "D1: one parser --- ok"
acknowledged_decisions: [ ]
owner: example-user-008
repo: example-org/example-repo
no_owner: false
timestamp: 2026-12-01T08:00:00Z
---

# Notes
