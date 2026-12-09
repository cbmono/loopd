---
type: Service
title: Demo service
description: "A service document"
status: current
owner: example-user-007
contact: "#demo-channel"
owns: [ example-org/example-repo ]
runtime: bash
stack: [ bash, awk, "python 3.15" ]
interfaces:
  - "cli: demo.sh"
deploy: plugin
path: plugin/scripts
dispatch: background
retain: 30d
project: demo
tasks:
  task-001: "a nested map, not a list"
  task-002: second
provenance: human
timestamp: 2026-12-01T06:00:00Z
---
body
