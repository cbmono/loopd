Tick 43 left [demo#20](https://example.com/pr/20) and [demo#21](https://example.com/pr/21) green and reviewed.

Needs you:
1. Merge [demo#20](https://example.com/pr/20) and [demo#21](https://example.com/pr/21) — CI is green and the reviews are clean.
`gh pr merge 20 --squash --match-head-commit 0123456789abcdef0123456789abcdef01234567`
`gh pr merge 21 --squash --match-head-commit="$(gh pr view 21 --json headRefOid -q .headRefOid)"`
`gh pr merge 22 --squash --match-head-commit "$SHA"`
