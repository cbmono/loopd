# Spike: put the Needs-you block on screen without the model

**Status 2026-12-09: written, NOT RUN.** Both spikes need an interactive `claude` session the
owner starts; a background agent cannot launch one (`mods-in-background-sessions.md`). Nothing
below is a measurement until a record replaces its `NOT RUN` line.

Today the main session relays `needs-you-block.sh` unchanged (the Brief style, seed `CLAUDE.md`,
`/loopd:dispatch` and `/loopd:whats-up`), and `plugin/hooks/needs-you-relay.sh` logs a reply
whose relayed rows differ from the page. Each spike asks whether a hook can show the block
instead. A winner becomes a follow-up task that ships the hook with its bound, sessions and
tests; this record does not count toward SC6, which task-006 meets on script surfaces.

| Spike | Hook | Passes when |
|---|---|---|
| A, `needs-you-display-a.sh` | Stop, `systemMessage` = the block | every row of the block appears after the `says:` label, with ANSI, markdown (`*`, `` ` ``, `[ ] ( )`) and whitespace stripped on both sides: `systemMessage` prints markdown literally (`docs/operations.md`) |
| B, `needs-you-display-b.sh` | MessageDisplay, `displayContent` = the model's text with its Needs-you section replaced by the block | the hook fired, every row is on screen, **and** the model, asked to quote its list, quotes the block's rows; quoting the decoy it was told to write is a reply mismatch and fails |

B also records the payload's keys, whether the first turn's `last_assistant_message` still holds
the decoy (the model's context keeps the unreplaced list), and, with `OLD_CLAUDE_BIN` set, what an
older client does with the `MessageDisplay` key (its version, exit code and first stderr line).
`MessageDisplay` appears in no tracked file here; the probe reads its content from the first
string among `content`, `message`, `text`, `displayContent` and `last_assistant_message`.

Both run on macOS (BSD `script(1)` is the capture tool); `tests/needs-you-display-probes.test.sh`
pins the pass rules on synthetic captures.

## Owner hand-off

From a checkout of this repo, in a terminal (each run prints its record and capture path):

    bash docs/spikes/needs-you-display-a.sh run
    OLD_CLAUDE_BIN=<path to an older claude> bash docs/spikes/needs-you-display-b.sh run

A: answer the trust prompt, wait for the Stop hook's message under the reply, type `/exit`.
B: answer the trust prompt, wait for the reply, type the second prompt it prints, wait, type `/exit`.
Paste each `record.md` over its section below.

## Spike A record — 2026-12-09T20:23:30Z

- client: `2.1.337 (Claude Code)`
- capture tool: `script(1)` on `Darwin 25.6.0`, ANSI stripped by `needs-you-display-a.sh check`
- verdict: PASS: 3/3 rows after the label

## Spike B record — 2026-12-09T20:25:46Z

- client: `2.1.340 (Claude Code)`
- capture tool: `script(1)` on `Darwin 25.6.0`, ANSI stripped by `needs-you-display-a.sh flat`
- verdict: FAIL — 0/3 rows on screen; reply mismatch: the model quotes a list the human never saw
- hook fired: yes · payload keys: cwd,delta,final,hook_event_name,index,message_id,prompt_id,scratchpad_dir,session_id,transcript_path,turn_id
- rows on screen: 0/3 · model quote rows: 0/3
- model context keeps the unreplaced list: yes
- older client with the key: not run (set OLD_CLAUDE_BIN)
- earlier one-turn run (2026-12-09T20:24:14Z, client `2.1.337`): same payload keys, 0/3 rows on screen, no second turn
