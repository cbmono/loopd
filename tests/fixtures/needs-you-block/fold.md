# Awaiting you

## 🔴 Awaiting you (6)
* 🔀 **merge** #7 — [A](/projects/p/tasks/a.md) · [r#3](https://github.com/o/r/pull/3) · head 0123456789abcdef0123456789abcdef01234567
  > warning: concurrency unknown: deploy.yml
  > criteria: 1 ✗
* 🔀 **merge** #8 — [B](/projects/p/tasks/b.md) · [r#4](https://github.com/o/r/pull/4) · head 0123456789abcdef0123456789abcdef01234567
  > warning: a deploy run is in progress on main; merging now cancels it
  > dependent PR [r#9](https://github.com/o/r/pull/9) will be retargeted
* 🔀 **merge** #9 — [C](/projects/p/tasks/c.md) · [r#5](https://github.com/o/r/pull/5) · head 0123456789abcdef0123456789abcdef01234567
  > warning: concurrency unknown: release.yml
  > criteria: 2 ✗
* 🔀 **merge** #10 — [D](/projects/p/tasks/d.md) · [r#6](https://github.com/o/r/pull/6) · head 0123456789abcdef0123456789abcdef01234567
  > criteria: 1 ✗
  > dependent PR [r#9](https://github.com/o/r/pull/9) will be retargeted
* ⏸ **held** #11 — [E](/projects/p/tasks/e.md) · [r#7](https://github.com/o/r/pull/7) merge held: role session live — its round is still running; the row returns once it ends
  > criteria: 1 ✗
* ✅ **prom** #12 — [F](/projects/p/tasks/f.md) · refined

All items at once, with the recommendations: `mrg 10; prom 12`
