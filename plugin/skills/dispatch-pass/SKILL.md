---
name: dispatch-pass
disable-model-invocation: true
description: One cron fire of the /loopd:dispatch loop — runs dispatch-pass.sh and acts on its last stage line; the job /loopd:dispatch creates, not typed by hand
argument-hint: "<gap> [wanted]  the loop's gap (e.g. 10m); wanted = the one-shot extra fire"
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-pass.sh:*), CronCreate, CronList, PushNotification
---

One fire of the `/loopd:dispatch` loop. Read nothing else — the pass owns every read
(`/loopd:dispatch` → "The launcher reads nothing else"). `<gap>` is the first word of `$ARGUMENTS`; with
`wanted` after it, drop that and add `--extra`. Run, with the Bash tool's longest timeout:

    ${CLAUDE_PLUGIN_ROOT}/scripts/dispatch-pass.sh --gap <gap> --brief

Relay only its `changed:` line, a `Needs you:` block and `unpushed:`, `autonomy downgraded:` or
`… by name.` lines, by prefix, not stream; the `stage:` line and its diagnostics only on a failure
row. Then **act on its LAST `stage:` line**, never the exit code — three stages share codes:

| Last line | Action |
|---|---|
| `stage: reap rc=0` | a `wanted` fire whose marker already cleared: end the pass |
| `stage: reap rc=1` | the tick is still running: end the pass; a `tick-wanted` line arms the extra fire (below) |
| `stage: reap rc=2` or `rc=4` | put the line in front of the human |
| `stage: acquire rc=1` | HELD — a clean skip, not an error: end the pass successfully, nothing put in front of the human |
| `stage: acquire rc=2` or `rc=3` | to the human, and stop |
| `stage: idle rc=0` | the idle tick is recorded and the lock released: end the pass |
| `stage: idle rc=2` | an idle step failed (commit, push, `record`) and the lock is released: report the line |
| `stage: spawn rc=0` | the tick is dispatched: end the pass |
| `stage: spawn rc=1` or `rc=3` | 1 already released the lock, 3 is a refusal; report it |

**A `tick-wanted <age>m · cron <expr> · in <s>s · …` line with `reap rc=1`**: if `CronList`
shows no non-recurring job naming `/loopd:dispatch`, `CronCreate` one — `cron` = `<expr>`,
`prompt` = `/loopd:dispatch-pass <gap> wanted`, not recurring. A `capped` line arms nothing.

**A `deadline <task-id> Q<n> <ISO 8601>` line**: send one `PushNotification` per line, text
`<task-id> Q<n> due <ISO 8601>`, never the question text; with no push tool, print it under
`Needs you:`. `Needs you:` lines are printed as they came.

**A `loopd-signal:` line later in this session** is one wake: run this pass once as a
`wanted` fire. Schedule nothing else — the cron is the cadence; `/loopd:dispatch stop` ends it.
