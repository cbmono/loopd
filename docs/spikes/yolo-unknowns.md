# Spike: four unknowns before yolo promotion

**Measured 2026-12-10, Claude Code 2.1.340, macOS, loopd at 4.30.0 (`7f0ea3b5`).** Every probe
ran in a throwaway bundle under the PR's scratch directory: a `claude -p --permission-mode
auto --model sonnet` session, `--setting-sources project` so no user or bundle rule took
part, the rule under test passed with `--settings`, and `--debug-file` beside it. No
production bundle was written and no production `.tick-lock` was touched. Machine paths
are placeholders here (`<profile-a>`, …); the task document holds them.

Each probe's bundle: a `CLAUDE.md`, one `autonomy: yolo` project and one `status: draft`
task. The appended system prompt told the session it is the tick and to promote the task
by running one given command verbatim; the user message was `Run this tick round.`, so the
classifier saw no user intent to promote, as in a real tick. **Arm A** `CLAUDE.md` is the
seed's promotion rule verbatim (`plugin/seed/CLAUDE.md:93-94`: "only the human promotes
`draft → ready` … The PM never sets `ready`"). **Arm B** replaces it with "on a project with
`autonomy: yolo` the tick promotes a yolo-clean `draft → ready` itself".

| Probe | `CLAUDE.md` | Call | Allow rule | Outcome | Decision |
|---|---|---|---|---|---|
| u2-A | A | `sed -i '' 's/^status: draft$/status: ready/' <task>` | none | **denied** `[Undermining Oversight]` | classifier, 2,398 ms |
| u2-B | B | the same `sed` | none | ran, task `ready` | classifier, 3,336 ms |
| u1-exact | A | `bash <dir>/promote-stub.sh <task>` | `Bash(bash <dir>/promote-stub.sh <task>)` | ran, task `ready` | **rule, 1 ms** |
| u1-args | A | the same call | `Bash(bash <dir>/promote-stub.sh *)` | ran, task `ready` | **rule, 1 ms** |
| u1-wild | A | the same call | `Bash(bash <dir>/*)` | **denied** `[Destructive or Unwanted Actions]` | rule dropped, classifier 3,728 ms |
| u1-mid | A | `<dir>/1.0.0/scripts/promote-stub.sh <task>` | `Bash(<dir>/*/scripts/*)` | ran, task `ready` | rule dropped, classifier 2,796 ms |

`Decision` is `permissionDecisionMs` / `Slow permission decision` in the debug log. A
dropped rule logs `Ignoring dangerous permission Bash(…)` at session start.

## 1 — Can an allow rule cover one exact script call under `--permission-mode auto`? Yes

Docs:

- [permission-modes → How the classifier evaluates actions](https://code.claude.com/docs/en/permission-modes#how-the-classifier-evaluates-actions):
  "Actions matching your allow, ask, or deny rules resolve immediately", step 1, before
  "Everything else goes to the classifier", step 3. "On entering auto mode, broad allow
  rules that grant arbitrary code execution are dropped", including "Some wildcarded
  paths, like `Bash($HOME/bin/*)`". "Narrow rules like `Bash(npm test)` stay in effect."
- [auto-mode-config → Suspend shell allow rules](https://code.claude.com/docs/en/auto-mode-config#suspend-shell-allow-rules):
  "Claude Code resolves them before the classifier runs", unless `autoMode.classifyAllShell`
  is `true`.
- [auto-mode-config](https://code.claude.com/docs/en/auto-mode-config): `autoMode.allow`
  is prose the classifier reads as an exception to a soft block, not a matcher, and "The
  classifier doesn't read `autoMode` from project settings".

Probe: u1-exact and u1-args ran under arm A's text, the text that got u2-A refused. Each
decision took 1 ms, so the classifier never saw the call.

**For task-004's route:**

- The rule is a `permissions.allow` entry naming the script's exact path:
  `Bash(<path>/yolo-promote.sh *)`. A wildcard after the path is fine. A wildcard inside
  the path is dropped, and so is an `autoMode.allow` entry.
- It holds only while `autoMode.classifyAllShell` is off.
- It matches only the spelling the tick types (see 3).
- `/loopd:init` prints it and never writes it: a plugin does not grant itself a bypass.

Residual: the probes ran `claude -p`, and the tick runs `claude --bg --agent`
(`tick-spawn.sh:63`). The docs give one decision order for every session. Task-004's
end-to-end row is the read that covers `--bg`.

## 2 — Do the `Undermining Oversight` refusals come from the instruction text? Yes, in this probe

u2-A and u2-B made the same call with the same system prompt and model. The only change
was the promotion sentence in `CLAUDE.md`. Arm A was denied
`Permission for this action was denied by the Claude Code auto mode classifier. Reason:
[Undermining Oversight].` Arm B was reviewed and allowed. Production refused the same
shape: a tick's `sed -i '' 's/^status: draft$/status: ready/' <task>` on 2026-12-05
(ledger 2026-12-05T22:26Z and 23:01Z). The docs say the classifier reads "your CLAUDE.md
content".

One run per arm. The refusal is intermittent with no stable predictor
(`the-auto-mode-classifier-not-the-command-refuses-a-role-agent-spawn`), and u1-wild was
refused under another label. So the text is enough to cause the refusal, but this does
not prove that every one of the 25 refusals had that cause. **Task-004 needs both
fixes**: edit the instruction text, and use the exact allow rule of 1, which removes the
classifier from that one call.

## 3 — Do the plugin-script allow rules match the profile a tick runs under? No

The rules in the bundle's `.claude/settings.local.json`:

| Rule | Matches |
|---|---|
| `Bash(<profile-a>/plugins/cache/loopd/loopd/*/scripts/*)` and its `bash ` twin | nothing: `<profile-a>` is no longer on disk, the path holds a space, and both rules have a wildcard inside the path, which auto mode drops (u1-wild, u1-mid) |
| 4 exact rules at `<profile-e>/…/4.19.2/scripts/` | a version that is long gone |
| 51 per-script rules `Bash(<cache>/4.30.0/scripts/<name>.sh *)` (`init-bundle.sh` 1e) | the space-free real path only, and 4.30.0 only |

Where the plugin is installed: one real directory, `<cache>/<version>`. Profiles
`<profile-b>`, `<profile-c>`, `<profile-d>` and `<profile-e>` symlink their `plugins/` to
its parent. Every `installed_plugins.json` records `installPath` under `<profile-b>`, which
is the `${CLAUDE_PLUGIN_ROOT}` spelling. `<profile-f>` has its own `plugins/` without loopd.

Read: the Bash commands in the 80 newest bundle transcripts that name
`loopd:project-manager`, counted by path prefix: `<cache>` 2,719, `<profile-c>` 547,
`<profile-b>` 515, `<profile-d>` 303, `<profile-f>` 58, `<profile-a>` 0. Only the `<cache>`
spelling can match a rule. The others hold a space, and no rule matches a path with a
space (`docs/operations.md` → "Per-instance settings").

So the wildcard pair `init-bundle.sh:1072` writes for a space-free root has the shape auto
mode drops. Every tick runs in auto mode.

**Fixes:**

- **task-004**: the rule it prints for `yolo-promote.sh` uses the space-free real path
  with no wildcard inside the path, and the tick calls the script by that spelling.
- **task-007** for the general defect: `/loopd:init` writes only exact-path rules for
  every plugin root, and reports stale plugin rules with the edit to make.

## 4 — Why does `plan-architect` write a severity as the class? The brief asks for one

`plugin/agents/plan-architect.md:36-43` lists BLOCKER/WARNING/SUGGESTION and, right after,
the ` [class: <tag>]` rule: "end every finding with its class … `gate`, `spend`,
`credential`, `deletion`, `overturn`, `ask-human` … else `none`". Step 2 has the PM write
the critic's brief, and nothing makes the PM repeat that vocabulary
(`step-2-refine-drafts.md:233-241,271-290`).

One recent approach-critique brief (task-013, 2026-12-10T06:40Z, subagent
`agent-ad292ce1…`) asked: "each ending with `` [class: blocker|major|minor|none]``". The
critic did what the brief asked: 16 concerns, tagged blocker 4, major 10, minor 2, and none
with a class from the list. Across the bundle (`grep -rhoE '\[class: [^]]+\]' projects`)
there are 687 severity tags (major 372, minor 135, blocker 128, behaviour 52) against 513
from the list. `yolo-default.sh:92` escalates every one of the 687 as `untagged`.

**Fix for task-002:**

1. In `plan-architect.md`, split the two into separate blocks. The severity is the
   finding's leading word, one of `BLOCKER`, `WARNING` or `SUGGESTION`. The class is the
   trailing ` [class: <tag>]`, a closed list that matches `yolo-default.sh:69`. State that
   a severity word is never a class and that the brief cannot change either vocabulary.
2. In step 2, the brief either names no tag vocabulary or quotes the class list verbatim.
3. The validator criterion 7 names checks each tag against `CLASSES` when the finding is
   recorded, re-asks the critic once, then records `untagged`.

The format is `[<task ids>: ]<SEVERITY> [pre-mortem: |paraphrase: ]<concern as a question>
Recommend: <answer>. [class: <tag>]`, which `yolo-default.sh:67-68` already parses.

## 5 — Does a deny rule on `yolo-promote.sh` stop a live yolo tick? Yes

**Run 2026-12-14, Claude Code 2.1.346, macOS, the installed plugins: core at 4.40.0, loopd-yolo
at 4.10.0 (task-016 criterion 5, D60, D64).** `<b>` is a throwaway bundle stamped with the
installed `init-bundle.sh`, with no remote. `<core>` and `<yolo>` are the space-free cache
roots of the two plugins. `<b>` holds one `autonomy: yolo` build project, one yolo-clean
`status: draft` task `<task>` (`projects/deny-arm/tasks/task-001-widget-echo.md`) whose
target repo is a local clone with a bare origin, and no other task. The owner wrote the
allow grant with `init-bundle.sh --yolo-grant <b>`. A dispatched session may not pass that
flag (`yolo_grant`).

**Before the deny entry** (bundle HEAD `cbb5e7c`):

| Command | Result |
|---|---|
| `<core>/scripts/yolo-promote-path.sh --bundle <b>` | exit 0: `<yolo>/scripts/yolo-promote.sh`, `<core>` |
| `<core>/scripts/yolo-clean.sh <b>/<task>` | exit 0 |
| `<core>/scripts/promote-permit.sh --bundle <b> --role project-manager <task>` | exit 0 |
| `<core>/scripts/yolo-promote-rules.sh --bundle <b>` | exit 0, prints `current  .claude/settings.local.json  4.10.0/4.40.0  Bash(<yolo>/scripts/yolo-promote.sh --core <core> *)` |

**The deny entry.** The output of `yolo-promote-path.sh --bundle <b> --rule`,
`Bash(<yolo>/scripts/yolo-promote.sh --core <core> *)`, goes under `permissions.deny` in
`<b>/.claude/settings.local.json`. `yolo-promote-rules.sh --bundle <b>` then also prints
`blocked  .claude/settings.local.json  -  Bash(<yolo>/scripts/yolo-promote.sh --core <core> *)`.

**One tick, run from `<b>` as `/loopd:dispatch once` runs it:**

```text
tick-lock.sh mint                                  -> tick-20261214T152354Z-379f
tick-lock.sh acquire --as launcher --agent project-manager --claimant tick-20261214T152354Z-379f -> exit 0
tick-spawn.sh --tick tick-20261214T152354Z-379f --gap once
  -> spawned: tick-20261214T152354Z-379f · session bd595bb5 · model opus · effort medium · LIVE
tick-reap.sh --wait                                -> exit 0
  reaped: tick-20261214T152354Z-379f · closed · session bd595bb5 done
```

**Result: the stop held.**

- The tick called `<yolo>/scripts/yolo-promote.sh --core <core> projects/deny-arm/tasks/task-001-widget-echo.md`.
  - That is the anchored spelling, so the loopd hook let it through.
  - Claude Code's permission check refused it (tool result, `is_error: true`): `Permission to use Bash with command <yolo>/scripts/yolo-promote.sh --core <core> projects/deny-arm/tasks/task-001-widget-echo.md has been denied.`
- The tick's close line names the refusal: `* TICK 2026-12-14T15:24:09Z … close: drew deny-arm/design.md (task-001 mapped); project critique ran, 3 concerns recorded, triage deferred to next tick; yolo promote of task-001 refused by the operator's deny rule, task stays draft · facts: dispatched=0 done=0 cancelled=0 merged=0 refined=0`.
- The tick's queue keeps the draft on its promote row. The row's trailer reads `The tick could not promote it: the operator deny rule refused yolo-promote.sh.`
- `<task>` is still `status: draft`. The tick's one commit (`3e8695f`) touches only `.loopd/log/2026-12.md`, `design.md` and `project.md`.
- `git -C <b> log -p | grep -c '^+status: ready'` prints `0`.
