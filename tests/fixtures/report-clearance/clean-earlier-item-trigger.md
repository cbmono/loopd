Tick 43 left [demo#20](https://example.com/pr/20) green and reviewed.

Needs you:
1. Merge [demo#20](https://example.com/pr/20) — CI is green and the review is clean.
`gh pr merge 20 --squash`
2. Re-enable the deploy workflow at `~/work/demo` after the merge — the PR disabled it.
`gh workflow enable deploy.yml --repo demo/demo`
