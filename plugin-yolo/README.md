# loopd-yolo — the delegated-autonomy companion

`loopd` core is **gated-only**: the human promotes `draft → ready`, and the human
merges. This companion is the *only* thing that makes any other mode exist; under its
`yolo` the tick also promotes a `yolo-clean` build draft, through the one script it ships.

```
/plugin marketplace add cbmono/loopd     # already added? skip
/plugin install loopd-yolo@loopd         # choose user scope, like core
/reload-plugins                          # or restart Claude Code
```

User scope, because `/loopd:update` updates only the user-scope plugins of the marketplace;
a project- or local-scope install silently stays on its old version.

Uninstall it and every project is `gated` again, with **no other edits** anywhere. That
is the whole design — a capability some deployments must not have is one deletable
thing, and its absence is the safe behaviour rather than an error.

## What it ships

| Path | What core does with it |
|---|---|
| `companion/AUTONOMY.md` | The capability file. `resolve-autonomy.sh` finds it here when the bundle root has none; it defines `yolo`, its preflight, and the four things `yolo` never delegates. |
| `scripts/yolo-promote.sh` | The loop's promotion of a `yolo-clean` draft. Only the top-level tick runs it, on the `pwd -P` path core's `yolo-promote-path.sh` prints; core's `promote-permit.sh` decides, and `commit-as.sh` and `deny-destructive.sh` hold the line. |

Nothing else. No skills, no agents, no hooks — a companion that shipped a second copy of an
enforcement hook would fire it twice in every session on the machine.

**The tick runs `yolo-promote.sh` in auto mode, so it needs one operator allow rule**:
`Bash(<script> --core <core root> *)`, both on the `pwd -P` paths `yolo-promote-path.sh` prints, in the
bundle's `.claude/settings.local.json`. A plugin does not grant itself a bypass, so it is written
only when you type `/loopd:init --yolo-grant <bundle>`. It names both versions, so a later
`/loopd:init` or `/loopd:update` on that bundle carries your grant to the installed versions and
says so in one `carried` line; removing the rule revokes it. `/loopd:welcome check` says when it
is missing. Without it the auto-mode classifier judges each call, and a refused promotion
leaves the draft on the owner's promote row.

## Two things to know before you install it

1. **It arms every bundle on this machine**, because a plugin is installed per user
   while `AUTONOMY.md` at a bundle root is per bundle. The per-bundle opt-out is
   unchanged and still the human's: set that project's `autonomy: gated`.
2. **A bundle root beats it.** A bundle that carries its own real `AUTONOMY.md` — a v1
   instance, or one deliberately pinned — keeps using that file, installed or not.

`yolo` is all-out: it delegates both gates, browser writes, and every recommended answer. Read [`companion/AUTONOMY.md`](companion/AUTONOMY.md) before you install it, and
pair it with the slow drift check in `docs/autonomy.md` → "The audit counter-metric".

The contract this plugin is an instance of — how a companion registers, where core looks,
and the rule that a companion may ADD behaviour but never remove a core gate — is in
[`../plugin/README.md`](../plugin/README.md) → "Companion plugins".
