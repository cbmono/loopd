---
name: report-upstream
disable-model-invocation: true
description: Report one queued loopd-generic review cause to the plugin's public repo — shows the exact issue or comment text and the gh login it posts as, and posts only after the owner says yes to that text. Answers a `report` row in the Needs-you queue.
argument-hint: "<fingerprint>"
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/report-upstream.sh:*), AskUserQuestion
---

Answer one `👉 report` row. The repo it posts to is public, so the owner sees every word
before it leaves the bundle, and only the owner's yes posts it.

## 1. Show

From the bundle root, run `${CLAUDE_PLUGIN_ROOT}/scripts/report-upstream.sh <fingerprint>` with
the fingerprint from `$ARGUMENTS`; none ⇒ say the row names it and stop. Exit 0 writes nothing
and prints the target, the login, the title and body, then `shown: <hash>`.

Relay the printed block **verbatim** in a fenced block, never reworded or shortened, then
ask the owner one question: post this text, as that login, yes or no?

## 2. Post, only on a yes

On a yes, run `${CLAUDE_PLUGIN_ROOT}/scripts/report-upstream.sh --shown <hash> <fingerprint>`
with the hash step 1 printed, and relay its last line. On a no or no answer, run nothing:
the row stays.

| Exit | Say |
|---|---|
| 1 | the scrub check refused the draft; nothing was posted — relay the line |
| 2 | its `UNKNOWN:` line; nothing was posted, or the line says what was |
| 4 | the line: reporting is off, or the fingerprint is not queued |
| 5 | the line: over the weekly cap; the row waits for next week |
| 7 | the text changed since it was shown; nothing posted — go back to step 1 |

Never pass `--shown` with a hash the owner has not seen, never edit the text, and never post
through `gh` yourself.
