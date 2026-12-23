# loopd — the plugin

The OKF control panel, delivered as a Claude Code plugin instead of a symlink farm.
Skills, agents, hooks **and the machinery itself** ship here, reading and writing bundles
(`projects/`, `knowledge/`, `instance.config.json`) that hold data and nothing else. A
bundle carries no machinery and no link into any checkout: `/loopd:init` stamps one,
and converts one stamped by the retired `install.sh`.

## Install

```
/plugin marketplace add cbmono/loopd
/plugin install loopd@loopd
```

That is the whole install — core, gated, with the three **mods** (usage, pane, signal) on by
default and each a `/config` switch ([`hooks/MODS.md`](hooks/MODS.md)). The one companion,
[`loopd-yolo`](../plugin-yolo/README.md), is a separate install on purpose: delegated
autonomy is a choice, never a default.

Updates ship by version bump (no ambient auto-update): `/plugin` → Marketplaces.
Joining somebody's bundle and running two commands, no more: [`docs/getting-started.md`](../docs/getting-started.md#joining-someone-elses-bundle).

**It also ships a colour theme.** `themes/loopd.json`, declared by `experimental.themes`
and listed in `/theme` as `custom:loopd:loopd` — select it there, because nothing
here writes your `theme` setting. Blue is the machine's and pink is yours; green #76d6a4
marks done, and a dark tint of it sits behind your past prompts. Every colour comes from
[`tests/fixtures/theme-palette.txt`](../tests/fixtures/theme-palette.txt); the token names a
theme file may use are listed once, in
[`tests/fixtures/theme-tokens.txt`](../tests/fixtures/theme-tokens.txt).
For a light terminal, pick `custom:loopd:loopd-light` (`themes/loopd-light.json`) in `/theme`, as
nothing selects it for you: the same meanings on the `light` base, blue #2457c0 and pink #b02a70 so
both read on white, the soft pink #ffc7e5 behind your past prompts. The
pane follows the `/theme` name, not the terminal's colours, and draws its light colours on any light
theme, built-in ones included, in the terminal — under `auto` or any other theme it keeps its dark
ones. The desktop app takes no plugin theme, so there the pane draws theme keys its own light or dark
appearance paints.

**What ships here, and the one thing that does not.** An installed plugin is the CONTENTS
of this directory — `agents/ evals/ hooks/ scripts/ skills/ themes/` and, since task-022, the three
files a stamp reads: `seed/`, `RETIRED` and a mirror of the template `VERSION`. So
`/loopd:init` needs **no clone of `cbmono/loopd`**, which is the whole point of
shipping the installer in the plugin and was not true before 0.15.0: the root detection
looked two directories above `scripts/` for `seed/`, which is where a *checkout* keeps it
and not where a plugin cache does, so init exited 2 on every machine that installed it the
supported way.

**There is no exception any more.** `init-bundle.sh --config` used to link three advisory
agent files (`code-architect`, `deep-bug-scan`, `plan-architect`) into
`${CLAUDE_CONFIG_DIR:-~/.claude}` from a clone of this repo, because they were not plugin
agents. Since 2026-10-28 they ship in `agents/` beside the role agents, dispatched as
`loopd:code-architect` and so on, so "install the plugin, stamp a bundle" is the whole
setup and nothing on a machine needs a clone. A stale link an older `--config` left in
`~/.claude/agents/` is reported by `/loopd:init` with the `rm`, never removed.

## Skills today

| Skill | What it does |
|---|---|
| `/whats-up` | Read-only. Reprints the Needs-you rows of `AWAITING.md` under their stored ids (`- #7`) and verbatim, each ending with its reply (`prom 7`), with when it was last refreshed — nothing else is read. |
| `/metrics [--project <slug>] [--since <YYYY-MM>]` | Read-only. Prints the metrics report from `.loopd/METRICS.json` through `metrics-report.sh`, ending with up to three rule-based suggested changes. |
| `/add-task <slug> <description> [kind=<build\|research>]` | Writes the next `draft` task into an open project through `add-task.sh`: kind and `target_repo` from `project.md`, the description verbatim as `original_request`; validated, committed and pushed. Refuses a done or missing project and a `kind=` that differs. |
| `/dispatch [gap]` | The gated background loop. It carries the contract itself now — during the migration it delegated to the bundle's own copy verbatim, so there was never a second implementation to drift. |
| `/dispatch-pass <gap>` | One cron fire of `/dispatch`: runs `dispatch-pass.sh --brief`, ends with no reply when it printed nothing, else relays only its `changed:` line, a changed Needs-you block and alarm lines, and acts on its last `stage:` line. The job `/dispatch` creates types it, so each fire injects this short prompt instead of the whole loop skill. |
| `/handoff <path> <login>` | Ownership transfer with the context that makes it real: `owner:` set, a dated handoff note, and a paste-ready summary (open questions, PRs, linked Findings) for the new owner. Dispatch-gating only — never a promotion. |
| `/welcome` | The welcome screen: bundle, owner, config layers, tier→model routing, board path, what awaits you. `check` reports state that could be wrong; `fix` repairs only the idempotent tier. |
| `/init <dir>` | Create a bundle, refresh one, or convert one stamped by the retired `install.sh` — data only, and the only symlinks it leaves are under `repos/`. |
| `/new-project <description>` | Scaffold a project: phases, draft tasks, acceptance criteria. |
| `/close-project [<slug>...]` | Close one or more projects in one batch and fold their conclusions into `knowledge/`. |
| `/answer` | Answer the PM's open questions; given a `blocked` task, take your one decision and return it to `ready`. |
| `/board` | Serve the board on a local URL, or publish it as a private artifact. |
| `/fanout <task>` | Parallel work across several repos. |
| `/prune-wt` | Remove the worktrees `prune-worktrees.sh` reports `REMOVABLE`, or `KEEP (unmerged)`/`KEEP (pr open)` with no PR on the branch, with the Docker containers, networks, volumes and built images their compose projects own, and clear scratch files over 24 h old, after one yes. |
| `/report-upstream <fingerprint>` | Show one queued loopd-generic review cause as the exact issue or comment `report-upstream.sh` would post, and post it only on your yes (`--shown <hash>`). |
| `/update` | Update the marketplace and every user-scope plugin installed from it, re-stamp the current bundle with the new version's init, then tell you to `/reload-plugins`. |

Each also answers to its namespaced form (`/loopd:whats-up`, `/loopd:dispatch`).
**`ai-bridge-v2` was the transition name** — its one-version deprecation stub was
removed in 1.0.0; the swap is in [`docs/migrating.md`](../docs/migrating.md).
Run them from a bundle root (where `SCHEMA.md` and `instance.config.json` live).

## Evals

`evals/` holds the `claude plugin eval` suite: real model runs, graded, pinning the one
class of contract a file check cannot reach. Two that the model never
reaches for `/dispatch` or `/answer` on its own, plus a control arm that proves
those two are not vacuous; and three that grade the **main thread** rather than a skill —
diagnosis dispatched instead of run inline, an unanswerable read reported as unknown, and a
tick caveat outranking the launcher's own conclusion. See
[`evals/README.md`](evals/README.md) for how to run it and why it self-skips where
`plugin eval` is not enabled.

## Hooks

Registered by `hooks/hooks.json`. Unlike the skills these are **not invoked** — they fire
on their own at every `PreToolUse` boundary, in every session, which is the point: a
guarantee that depends on someone remembering to run it is not a guarantee.

| Hook | What it does |
|---|---|
| `hooks/deny-destructive.sh` | The destructive-action deny baseline. Refuses `terraform destroy`, irreversible `kubectl delete`s, destructive DDL against a remote host, `rm -rf` at a repo root, a force-push to a protected branch, secret exfiltration, a write or delete on a credential store outside the working tree, and a dispatched agent merging a PR or pushing a product repo's default branch. Narrow on purpose, and the escape hatch is a human running the command in their own terminal. |
| `hooks/agent-control.sh` | The live kill switch. `gate`, `steer` and `halt` against ONE dispatched agent, keyed on `agent_id` so it can never take the human's own session down with it. The operator side is `scripts/control.sh`, beside it in this plugin — arming a bundle on a machine whose plugin is not installed writes directives nothing reads. Also the doom-loop breaker: with `maxRepeatedToolCalls` set, one agent's Nth identical tool call is denied (never killed); absent, nothing is counted. And the wall clock: past `maxAgentMinutes` (absent ⇒ 45; `roleMinutes.<role>` per role, and the `project-manager` absent ⇒ 180) an agent may only read, land what it has and hand back. Registered on `SubagentStart` and `SubagentStop` too, which start and park that per-agent state. A top-level `--bg` role session is keyed on its `session_id`; `control.sh round` restarts its clock before step 4 resumes it. And, registered on `PostToolUseFailure`, the stuck-signature counter: with `stuckSignature` set it logs one `stuck-signature` line for an agent that repeats a failure or piles up errors, and denies nothing; absent, nothing is counted. |
| `hooks/permission-mode.sh` | Bash-matched, and writes only for the one call that runs `scripts/spawn-preflight.sh`: records that call's `permission_mode` **and its `--token`** under the session id in `.loopd/.permission-mode/` (self-ignoring), so step 3 can report *what mode is this session in?* before the wave. Never a decision; every failure is silent, and an unrefreshed record then reads as `could-not-read` rather than as this call's. |
| `hooks/write-path.sh` | `Write`/`Edit`, only in a session rooted in a worktree `link-repos.sh` marked: reports a path outside that worktree, the task's `projects/<slug>/` and the bundle's `knowledge/` as a `systemMessage` and agent context. Never refuses; every other session, the main one included, is silent. |
| `hooks/session-store-write.sh` | `Bash`/`Write`/`Edit`. Under a Claude config directory's `projects/`, symlinks resolved, refuses a write (it says to copy to the bundle's `tmp/`) and any Bash command naming a `tool-results/` path, reads included (it says to narrow the first command or use the Read tool): each raises a permission prompt that leaves a headless session blocked. `projects/<slug>/memory/`, the Read tool and a Bash read of anything else there pass; a path built at run time is not seen. Outside a bundle or a marked worktree it is silent. |
| `hooks/pr-title.sh` | Bash-matched. Refuses a `gh pr create` whose `--title` is not `<type>: <subject>` followed by exactly the `ticketPrefix` tag — nothing when it is absent, `[<PREFIX>-<n>]` when set. A title it cannot read, and every plumbing failure, is allowed; outside a bundle or a marked worktree it is silent. |
| `hooks/review-request.sh` | Bash-matched. Reports, never refuses, a `gh pr comment` or `gh api …/comments` carrying `@coderabbitai review`, or a trigger from the tracked `reviewers` config, when the PR already has a comment carrying it by neither a bot nor a configured reviewer login — one `gh pr view` read per matching call, never detection. An unreadable PR, and every plumbing failure, is silent; outside a bundle or a marked worktree it is silent. |
| `hooks/commit-shape.sh` | Bash-matched, on `git push` or `git -C <dir> push` in a worktree `link-repos.sh` marked: runs `scripts/commit-shape.sh` over `origin/<default>..HEAD` and hands any commit off the commit rule to the human (`systemMessage`) and the session (`additionalContext`, fenced as data). Report-only — never a decision; silent on a clean range and everywhere else. |
| `hooks/report-shape.sh` | `SubagentStop`, for the `project-manager` only. Runs the tick's final message through `scripts/report-clearance.sh` before the launcher relays it — what happened, `Blocking:` only when something is, a numbered `Needs you:` list in dependency order. Refused once ⇒ the tick rewrites it; refused twice ⇒ it goes out with a `systemMessage` naming what failed, so a false positive can never loop a tick. A detached `claude --bg` tick fires no `SubagentStop`, so it reaches only a tick an older launcher spawned with the `Agent` tool. |
| `hooks/tick-merge-mark.sh` | `PostToolUse`, Bash-matched, only in the session `.tick-lock` records as `session:`. After the delegated `gh pr merge --squash --match-head-commit <sha>` for a PR a task's `pr:` names, it reads the PR and, once it is MERGED at the pinned head, posts one comment, `Merged by loopd tick: <claimant>` (`scripts/merge-marker.sh`), retrying a failed post once; a human's merge (another session, or gh saying the PR `was already merged`), a lock with no claimant and a PR already marked get nothing. `--auto`, a read not MERGED (or failed, or at another head) or two failed posts append `merge marker failed <pr> <tick-id>` to the owning task's `# Notes` and exit 1. A merge confirmed at a head whose receipt marks a `GATE_FILES` hit also appends `loop merged gate-file PR <url> at <head>` to those `# Notes` and writes a `.loopd/.gate-merges/` mark (`scripts/lib/gate-mark.sh`) carrying `scripts/critical-class.sh`'s class; `build-awaiting.sh` shows a `👀 review` row naming it, only for a critical class, until the plugin version changes. Reads the command only, after it ran: never decides or blocks a merge. |
| `hooks/session-banner.sh` | The `SessionStart` banner: which bundle this is, what it is configured to do, where the board is, what awaits the human — and, above all of it, an alarm if the bundle still carries machinery symlinks into a template checkout. Every line is a fact that can be false; none of it is a rules recital. |
| `hooks/board-session.sh` | `SessionEnd`, and called by the banner at `SessionStart`. With `boardServe` on, a session that starts records itself under `.loopd/.board-live/sessions/` and starts `scripts/board-serve.sh --detach --auto` if nothing serves; a session that ends drops its record and nudges the server, which stops itself once no recorded session is alive. A hand-started server is never stopped. |
| `hooks/push-state.sh` | `UserPromptSubmit`. Encodes the bundle's live state — projects, tasks in flight, what is awaiting a human — into the turn's context, at one awk choke point so a filename cannot forge the fence's markers. |
| `hooks/refresh-state.sh` | Stop, `SubagentStop` and `UserPromptSubmit`, in the bundle's own sessions and in role sessions whose `loopd-bundle` marker names a bundle that links the repo back (`repos/`); the canonical root must hold `instance.config.json`, `.loopd/` and `SNAPSHOT.json`, or nothing starts. Starts `scripts/refresh-state.sh` detached and returns: `.loopd/counts.json` rewritten through `counts.sh`, and `.loopd/SNAPSHOT.json` through `write-snapshot.sh` only when a document moved since the last write, so `/pane` follows a turn within seconds; `.loopd/METRICS.json` through one `metrics.sh` run, reading no PR, when it is absent or older than the newest full tick; and `scripts/refresh-merged.sh`, detached, which may read GitHub once per 5 minutes to drop a merged PR's `AWAITING.md` row, and with `--force` serves a pane Refresh once. No network of its own, no model, no tracked file. |
| `hooks/task-doc-dirty.sh` | Stop, in role sessions whose `loopd-bundle` marker names a bundle that links the repo back (`repos/`). Finds the task whose `worktree:` is the session's path and, when `git status --porcelain` shows its doc uncommitted in the bundle, prints a `systemMessage` naming it. Report-only: never commits, stages or edits — its `git status` runs with `--no-optional-locks`, so not even the index is rewritten. |
| `hooks/agent-turn-wake.sh` | Stop, in a linked worktree whose `loopd-bundle` marker names a bundle. A `Stop` turn end (never `StopFailure`) of the session an `in-progress` task records as `session:` runs `tick-wanted.sh touch --by agent-turn`; anything else writes nothing. Silent, exit 0. |
| `hooks/needs-you-relay.sh` | Stop, in the owner's main session at a bundle root (no `agent_id`, no `agent_type`). A reply carrying a `ℹ️ **Needs you:**` block whose rows differ from `needs-you-block.sh --rows-only` over `AWAITING.md` read then appends one line to `.loopd/needs-you-relay.log` (pruned to 200 lines). Notes only: no output, no `gh`, exit 0. |
| `hooks/register.ts` | The three **mods**, one hooks module Claude Code runs in-process (`modules` in `hooks.json`): **usage** records what the session spent under `loopd.usage.<session id>` in the plugin store, which `scripts/session-usage.sh` reads before the transcript; **pane** adds `/pane`, the fourth renderer over `.loopd/SNAPSHOT.json` (or, `paneMode: simple`, an inbox read from the task documents); **signal** lets a role agent's session tell the PM session its turn is over with one `loopd-signal:` line. Each is a `/config` switch, default on; off registers nothing. Observe-only by `tests/mods.test.sh`: no model call, no permission decision, no process, network or environment, no file write, reads only what [`hooks/MODS.md`](hooks/MODS.md) → "What it reads" names. |

**All of them no-op SILENTLY outside a bundle root.** A plugin is installed once per user, so
these fire in every project on the machine. Each resolves `$CLAUDE_PROJECT_DIR` (never the
payload's `cwd` — a dispatched agent's cwd is a worktree of a target repo) and exits 0 with
no stdout, no stderr and nothing written unless `instance.config.json` is there. The two safety hooks have one way back in: when the project dir is a **linked worktree** (its `.git` is a file) they read `<repo>/.git/loopd-bundle`, the marker `scripts/link-repos.sh` writes into every linked repo, and treat the bundle it names as the instance — because a role agent is a `claude --bg` session rooted in its worktree, and without that the baseline allowed everything it ran. Zero noise
in any other folder is the requirement, not a side effect.

**The banner and push-state moved here in ai-bridge-v2/task-013**, from a bundle's own
`.claude/settings.json` — itself a symlink into a template checkout, so they reached only
the bundles somebody had re-stamped, and a template that moved took the registration with
it. A detector made of symlinks cannot see its own failure; a plugin hook is a real file
the plugin manager replaces whole.

**`permissions.deny` stays in the bundle's `settings.json`**, which `/loopd:init`
seeds. It is the second, unconditional layer behind the deny baseline, and a plugin
manifest has no permissions block to carry it.

## Companion plugins

**Core is gated-only, and stays that way.** Behaviour that holds a human gate less —
delegated autonomy — ships as a **separate plugin in this same marketplace**, and core picks
it up **by presence**. Nothing is configured, nothing is flagged: install the companion and
the behaviour exists, uninstall it and it doesn't. The marketplace is exactly two plugins:
`loopd` and `loopd-yolo`. Behaviour that only observes, records or draws — the three mods —
is core with a `/config` switch each, not a companion: a switch costs the human nothing to
flip and removes no gate, so the companion shape bought it nothing (2026-10-28, when the
mods, the `loopd-all` bundle, the `ai-bridge` alias and the accounts and llm launchers were
retired — `MIGRATION.md`).

**One rule, and it is not negotiable: a companion may ADD behaviour but may never remove a core gate.**
The two human authorities (`SCHEMA.md`) — the human promotes
`draft → ready`, the human merges — hold with no companion installed, and no companion
may make either of them hold *less*. `loopd-yolo` is not a counter-example: it does
not delete a gate, it ships the file that defines a mode in which the loop may hold one,
and the human still chooses that mode per project. A companion that removed a gate would
be indistinguishable from a supply-chain downgrade of the thing this whole design exists
to protect. Read it as a constraint on what may be *built*, not only on what is
installed today: any next companion is held to it too, and a companion that could
remove a core gate would not be a companion.

### The contract

| | |
|---|---|
| **How it registers** | An entry in [`.claude-plugin/marketplace.json`](../.claude-plugin/marketplace.json) with its own `source: ./<dir>` and `.claude-plugin/plugin.json` — installed with `/plugin install <name>@loopd`. |
| **Where core looks** | `<companion plugin root>/companion/<file>` — a **fixed relative path**, so a companion's own `README.md` or docs can never be mistaken for something core reads. |
| **Which plugins count** | Only those installed from the **same marketplace core itself came from**, read out of `~/.claude/plugins/installed_plugins.json`. An unrelated plugin that happens to carry that path is not a companion. |
| **What core reads** | Only names it already knows. Core's scripts never execute a companion's code; the one exception is the tick running `loopd-yolo`'s `scripts/yolo-promote.sh` on the path core's `yolo-promote-path.sh` resolves, behind core's `promote-permit.sh` and the deny hook. A companion ships no settings hook, no hooks module and no agent — a second copy of a `PreToolUse` hook fires in every session on the machine. A hooks module that observes, records or draws is a **mod**, and mods are core (`hooks/register.ts`, one `/config` switch each), held to the narrower rule `tests/mods.test.sh` keeps: never a model call, never the permission event, never a process, the network or the environment, never a file write — a file read only where [`hooks/MODS.md`](hooks/MODS.md) → "What it reads" names the exact path, and a message sent to another session is a line Claude there reads as plain text, never a prompt it submits or a status it decides. |
| **When it is absent** | The gated default, silently. Absence is never an error, and every unknown (no registry, an unreadable one, a root gone from disk) resolves to absence. |

### How a companion is versioned

**A companion tracks core's MAJOR and moves its own MINOR and PATCH independently.**
`loopd-yolo 2.0.x` is the companion of `loopd 2.x`, and it releases a MINOR or a
PATCH whenever its own shipped contents change — the field the core release carrying that
change takes, and only for the companions that changed. **The reason:**
MAJOR is the only field carrying a compatibility claim — the fixed `companion/<file>` path
and the names core reads out of it — so a shared MAJOR says *this companion speaks the core
contract you have installed*, while independent MINOR/PATCH keeps a companion's own fixes
from forcing a core release nobody needed. `tests/template-version.test.sh` asserts both
halves for every companion entry in the marketplace, so a companion cannot drift silently.
`plugin/scripts/release-bump.sh major` moves every companion to the new major alongside core;
`minor` and `patch` move, by the same field, each companion whose shipped tree changed since the
commit that set its current version — `tests/` and `*.test.*` ship nothing and do not count —
and leave the rest alone. A history that cannot name that commit (a shallow clone) is refused.

### Today's companions

| Companion | Ships | Read by |
|---|---|---|
| [`loopd-yolo`](../plugin-yolo/README.md) | `companion/AUTONOMY.md` — the delegated-autonomy capability and the `yolo` preflight | `scripts/resolve-autonomy.sh`, and through it `scripts/build-awaiting.sh`'s `yolo-clean` promote-row mark |

That is the whole list, on purpose. Retired 2026-10-28 (`MIGRATION.md` names the uninstall
for each): the three mods, folded into core as `hooks/register.ts`; `loopd-all`, the
one-command bundle, because with the mods in core it would have bundled only core and `yolo`,
and a one-command install that includes `yolo` makes delegated autonomy a default instead of a
choice; the `ai-bridge` rename alias, which had served its purpose since 3.0.0; and the accounts and
llm launchers, which nothing used — core already behaved as if they were absent, and now
carries no code path for them at all.

`scripts/resolve-autonomy.sh` is the **one** reader of "does delegated autonomy exist
here": the **bundle root wins outright** (a v1-era bundle carrying its own real
`AUTONOMY.md` keeps working, installed companion or not), then an installed companion,
then exit 1 — which is `gated`. One lookup with one reader, so the promote-row mark and
the loop cannot come to disagree about whether delegation exists at all.

## During the transition — what stays an instance command, and why

A plugin skill **shadows** a same-named project command, so each command migrated in a
slice that moved the contract and retired the instance copy **in one change**, with the
template's test suite as the spec — `/loopd:welcome` first (its whole contract is this
plugin's `/welcome`), then `/answer`, `/fanout`,
`/new-project`, `/close-project` and finally the loop itself, which is `/dispatch` here.
The
**enforcement hooks** have made that move (above); `session-banner.sh` and
`push-state.sh` are still instance hooks and carry the same instance-root guard when
they follow.

**Agents had the REVERSE precedence, and that is why they moved last:** a same-named
project agent shadows the plugin copy (plugins are the lowest agent scope). So the eight
role agents shipped here in byte-parity with the instance copies first, and the name swap
retired those copies — the plugin is the only place they ship from now. The three advisory
review agents followed on 2026-10-28, from the retired `config/` layer.
**Dispatch them namespaced, `loopd:<role>`.** A bare agent name does NOT resolve
(measured 2026-09-02), which is why the strings changed exactly once, here.
