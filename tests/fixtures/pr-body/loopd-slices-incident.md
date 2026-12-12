## Description

Slice 1 of 5: the route table and its registration guard land; the rest is split into later slices.

### Criteria (3 ✓ / 9 ✗ — slices 2-5 own the rest)

| # | Criterion | | Verified by |
|---|---|---|---|
| 1 | The route table is exported and complete | ✓ | `route-table.test.sh` 12/0 |
| 2 | An unmapped route refuses to register | ✓ | `register.test.sh` 4/0 |
| 3 | Reads are gated on the read capability | ✓ | `gate.test.sh` 9/0 |
| 4 | Writes are gated on the write capability | ✗ | not in this slice |
| 5 | Template edits are gated on their own capability | ✗ | not in this slice |
| 6 | Promotion reads its target from the body | ✗ | not registered yet |
| 7 | Every request carries the caller's identity | ✗ | headers only |
| 8 | Uploads over 50 MB pass without a timeout | ✗ | not in this slice |
| 9 | Binary responses pass through byte for byte | ✗ | not in this slice |
| 10 | Upstream status codes pass through unchanged | ✗ | reads only |
| 11 | Nothing is aggregated or reshaped | ✗ | reads only |
| 12 | The end-to-end acceptance test passes | ✗ | needs a deployed service |

### Decided without asking

none — the slicing follows the design.
