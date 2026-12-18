# Awaiting you

Last refreshed: 2026-12-17T10:00:00Z.

## 🔴 Awaiting you (17)
* 👉 **do** #1 — [Ship the web app](/projects/alpha/tasks/task-002-ship-web.md) · Q2: do: deploy the web app to staging once the image is built (recommended: done)
* 👉 **do** #2 — [Ship the web app](/projects/alpha/tasks/task-002-ship-web.md) · Q3: do: slack post the release note in the team channel (recommended: done)
* 👉 **do** #3 — [Rotate keys](/projects/alpha/tasks/task-003-rotate-keys.md) · Rotate the staging API key in the vault · then answer Q1 `done`
* 👉 **do** #4 — [Seed the database](/projects/beta/tasks/task-002-seed-db.md) · Load the anonymised fixture set into the staging database · then answer Q2 `done`
* 👉 **do** #5 — [Seed the database](/projects/beta/tasks/task-002-seed-db.md) · Q4: do: qa rerun the review after the fixture load (recommended: done)
* 👉 **do** #6 — [Billing export](/projects/beta/tasks/task-003-billing.md) · Q1: do: session unknown for the export round, check whether it still runs (recommended: done)
* 👉 **do** #7 — [Search index](/projects/gamma/tasks/task-002-search.md) · Grant the indexer read access to the archive bucket · then answer Q3 `done`
* 👉 **do** #8 — [Search index](/projects/gamma/tasks/task-002-search.md) · Q5: do: deploy the indexer to production after the window (recommended: done)
* 👉 **do** #9 — [Mail templates](/projects/gamma/tasks/task-003-mail.md) · Upload the signed sender certificate to the mail host · then answer Q2 `done`
* 👉 **do** #10 — [Mail templates](/projects/gamma/tasks/task-003-mail.md) · Q3: do: slack post the template preview link for the reviewers (recommended: done)
* 👉 **do** #11 — [Status page](/projects/delta/tasks/task-002-status.md) · Point the status page DNS record at the new host · then answer Q1 `done`
* 👉 **do** #12 — [Status page](/projects/delta/tasks/task-002-status.md) · Q2: do: deploy the status page after the DNS change settles (recommended: done)
* ⛔ **unblock** #13 — [Archive cleanup](/projects/alpha/tasks/task-004-archive.md) · blocked: the archive bucket policy denies the cleanup role \(403 on DeleteObject\) (recommended: unblock — once it clears, else cancel it)
  > step: /loopd:answer projects/alpha/tasks/task-004-archive.md
* ⛔ **unblock** #14 — [Quota alerts](/projects/beta/tasks/task-004-quota.md) · blocked: the alert webhook needs a token nobody has issued yet (recommended: unblock — once it clears, else cancel it)
  > step: /loopd:answer projects/beta/tasks/task-004-quota.md
* ⛔ **unblock** #15 — [Theme switch](/projects/delta/tasks/task-003-theme.md) · blocked, no blocker recorded (recommended: read the task — then unblock or cancel it)
  > step: /loopd:answer projects/delta/tasks/task-003-theme.md
* ❓ **answer** #16 — [Region choice](/projects/delta/tasks/task-004-region.md) · Q1: which region hosts the backup bucket (no recommendation)
* 🔀 **merge** #17 — [Login form](/projects/gamma/tasks/task-004-login.md) · [r#8](https://github.com/o/r/pull/8) · head 0123456789abcdef0123456789abcdef01234567
  > warning: a deploy run is in progress on main; merging now cancels it
  > warning: the base moved since the last review

## Optional (2)
* 👉 **do** #18 — [Draft the FAQ](/projects/alpha/tasks/task-005-faq.md) · start it, or review the deliverable and close it (recommended: start — a criterion still fails)
* ⏸ **held** #19 — [Land the parser](/projects/beta/tasks/task-005-parser.md) · [r#9](https://github.com/o/r/pull/9) merge held: role session live — its round is still running
