# Spike: put the Needs-you block on screen without the model

**Status 2026-12-09: A PASS, B FAIL — A (Stop `systemMessage`) is the candidate for the follow-up
hook task.** B's event does replace the display, but the model's context keeps the list it wrote,
so a reply typed off the screen is read against rows the human never saw. Both spikes need an
interactive `claude` session the owner starts (`mods-in-background-sessions.md`); no older client
was on the owner's machine, so B's `OLD_CLAUDE_BIN` row stays not run.

Today the main session relays `needs-you-block.sh` unchanged (the Brief style, seed `CLAUDE.md`,
`/loopd:dispatch` and `/loopd:whats-up`), and `plugin/hooks/needs-you-relay.sh` logs a reply
whose relayed rows differ from the page. Each spike asks whether a hook can show the block
instead. A winner becomes a follow-up task that ships the hook with its bound, sessions and
tests; this record does not count toward SC6, which task-006 meets on script surfaces.

| Spike | Hook | Passes when |
|---|---|---|
| A, `needs-you-display-a.sh` | Stop, `systemMessage` = the block | every row of the block appears after the `Stop… says:` label, with ANSI, link targets, markdown (`*`, `` ` ``, `[ ] ( )`) and whitespace stripped on both sides: `systemMessage` prints markdown literally (`docs/operations.md`), B's path renders it, so both are judged on what either shows |
| B, `needs-you-display-b.sh` | MessageDisplay, `displayContent` = the model's text with its Needs-you section replaced by the block | the hook fired, every row is on screen, **and** the model, asked to quote its list, quotes the block's rows; quoting the decoy it was told to write is a reply mismatch and fails |

B also records the payload's keys, whether the first turn's `last_assistant_message` still holds
the decoy (the model's context keeps the unreplaced list), and, with `OLD_CLAUDE_BIN` set, what an
older client does with the `MessageDisplay` key (its version, exit code and first stderr line).
Measured on 2.1.340 (the owner's first B run): the hook fires once per flush, its text in `delta`
(`index` 0, 1 …, `final: true` on the last, keyed by `message_id`), and calls can log out of
order. So `needs-you-display-b.sh display` judges each flush alone: the heading becomes the whole
block, a `- #<id>` row or all-at-once line is dropped (`displayContent: ""`), anything else is
left untouched; every value it returns goes to `display-out.jsonl`. A shipped hook cannot carry
"drop every line after the heading" across flushes without per-message state, which those
out-of-order calls would race: the follow-up task decides that.

Both run on macOS (BSD `script(1)` is the capture tool); `tests/needs-you-display-probes.test.sh`
pins the pass rules on synthetic captures.

## Owner hand-off

From a checkout of this repo, in a terminal (each run prints its record and capture path):

    OLD_CLAUDE_BIN=<path to an older claude> bash docs/spikes/needs-you-display-b.sh run

Spike A is done. B: answer the trust prompt, wait for the reply, type the second prompt it prints, wait, type `/exit`.
Paste its `record.md` above the superseded record below.

## Spike A record — 2026-12-09T20:23:30Z

- client: `2.1.337 (Claude Code)`
- capture tool: `script(1)` on `Darwin 25.6.0`, ANSI stripped by `needs-you-display-a.sh check`
- verdict: PASS: 3/3 rows after the label

## Spike B record — 2026-12-09T21:17:37Z

- client: `2.1.340 (Claude Code)`
- capture tool: `script(1)` on `Darwin 25.6.0`, ANSI stripped by `needs-you-display-a.sh flat`
- verdict: FAIL — 0/3 rows on screen; reply mismatch: the model quotes a list the human never saw
- hook fired: yes · payload keys: cwd,delta,final,hook_event_name,index,message_id,prompt_id,scratchpad_dir,session_id,transcript_path,turn_id · displayContent returned: 4
- rows on screen: 0/3 · model quote rows: 0/3
- model context keeps the unreplaced list: yes
- older client with the key: not run (set OLD_CLAUDE_BIN)
- owner's eyes (contradicts the 0/3 above): both replies showed rows A, B and C on screen, the decoy never; `stop.jsonl` holds `DECOY-ROW` for both turns. So the event replaces the display, the capture check misses it (a check defect), and the model's context keeps the decoy: the quote mismatch stands, which fails B on its own rule
- re-judged on the same capture after the check fix (rendered links show only their text, so link targets are now stripped before matching): `verdict: FAIL — reply mismatch` · rows on screen: 3/3 · model quote rows: 0/3. Spike A's recorded capture re-judged the same way: PASS 3/3

## Spike B record — 2026-12-09T20:25:46Z (superseded: a probe defect)

The probe read none of the payload's keys, so it returned no `displayContent`: 0/3 is the
probe's failure, not the event's. The context finding stands: the model quoted the decoy.


- client: `2.1.340 (Claude Code)`
- capture tool: `script(1)` on `Darwin 25.6.0`, ANSI stripped by `needs-you-display-a.sh flat`
- verdict: FAIL — 0/3 rows on screen; reply mismatch: the model quotes a list the human never saw
- hook fired: yes · payload keys: cwd,delta,final,hook_event_name,index,message_id,prompt_id,scratchpad_dir,session_id,transcript_path,turn_id
- rows on screen: 0/3 · model quote rows: 0/3
- model context keeps the unreplaced list: yes
- older client with the key: not run (set OLD_CLAUDE_BIN)
- earlier one-turn run (2026-12-09T20:24:14Z, client `2.1.337`): same payload keys, 0/3 rows on screen, no second turn
