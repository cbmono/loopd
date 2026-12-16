#!/usr/bin/env bash
# iced — the board is on hold (owner's decision, 2026-10-05). `run.sh --iced`, the nightly
# workflow and any PR whose diff names this file's subject still run it. Thaw: delete these lines.
#
# write-snapshot.test.sh — the snapshot's `awaiting` verbs agree with AWAITING.md on a
# paused project: `merge` survives, every other verb is emptied, and `counts.awaiting` falls
# by exactly the rows suppressed. The board's `N need you` rail reads these verbs directly.
# And each project's `mine` resolves as build-board.sh's owner_of()/is_mine() do.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/plugin/scripts/write-snapshot.sh"
. "$REPO/plugin/scripts/bundle-paths.sh"
command -v python3 >/dev/null 2>&1 || { echo "write-snapshot.test: python3 required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/write-snapshot.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { # <label> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s (want %s, got %s)\n' "$1" "$3" "$2"; fail=$((fail+1)); fi; }

INST="$TMP/inst"
mkdir -p "$INST/$AB_DIR"
printf '{ "org": "o" }\n' > "$INST/instance.config.json"
printf 'stub\n' > "$INST/$AB_SCHEMA"
printf '{}\n' > "$INST/$AB_SNAPSHOT"
for p in live held; do
  d="$INST/projects/$p/tasks"; mkdir -p "$d"
  printf -- '---\ntype: Project\ntitle: %s\nstatus: active\n---\n' "$p" > "$INST/projects/$p/project.md"
  printf -- '---\ntype: Task\ntitle: a\nstatus: draft\nacceptance_criteria: [ "c" ]\nopen_questions: [ ]\n---\n' > "$d/t1.md"
  printf -- '---\ntype: Task\ntitle: b\nstatus: draft\nacceptance_criteria: [ "c" ]\nopen_questions: [ "Q1: which?" ]\n---\n' > "$d/t2.md"
  printf -- '---\ntype: Task\ntitle: c\nstatus: blocked\n---\n' > "$d/t3.md"
  printf -- '---\ntype: Task\ntitle: d\nstatus: in-review\npr_mergeable: MERGEABLE\npr: [ "https://github.com/o/r/pull/7" ]\n---\n' > "$d/t4.md"
done

snap() { ( cd "$INST" && bash "$SCRIPT" --quiet ) || echo "write-snapshot exited $?" >&2; }
verb() { # <project> <task> -> the task's awaiting verb, or <none>
  python3 -c 'import json,sys
d = json.load(open(sys.argv[1]))
p = [p for p in d["projects"] if p["slug"] == sys.argv[2]][0]
print([t for t in p["tasks"] if t["id"] == sys.argv[3]][0]["awaiting"] or "<none>")' "$INST/$AB_SNAPSHOT" "$1" "$2"; }
total() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["counts"]["awaiting"])' "$INST/$AB_SNAPSHOT"; }

snap; BEFORE="$(total)"
ok "both active: every verb present, 8 awaiting" "$BEFORE" 8

printf -- '---\ntype: Project\ntitle: held\nstatus: paused\n---\n' > "$INST/projects/held/project.md"
snap
ok "paused: the merge task keeps its verb"    "$(verb held t4)" merge
ok "paused: the clean draft carries no verb"  "$(verb held t1)" "<none>"
ok "paused: the questioned draft, none"       "$(verb held t2)" "<none>"
ok "paused: the blocked task, none"           "$(verb held t3)" "<none>"
ok "active: approve unchanged"                "$(verb live t1)" approve
ok "active: answer unchanged"                 "$(verb live t2)" answer
ok "active: unblock unchanged"                "$(verb live t3)" unblock
ok "active: merge unchanged"                  "$(verb live t4)" merge
ok "counts.awaiting falls by exactly the 3 suppressed" "$(total)" 5

mine() { python3 -c 'import json,sys
d = json.load(open(sys.argv[1]))
print(str([p for p in d["projects"] if p["slug"] == sys.argv[2]][0]["mine"]).lower())' "$INST/$AB_SNAPSHOT" "$1"; }
own() { printf -- '---\ntype: Project\ntitle: %s\nstatus: active\n%b---\n' "$1" "$2" > "$INST/projects/$1/project.md"; }
own live ''; own held ''
snap
ok "no owner, no defaultOwner: mine"             "$(mine live)" true
own held 'owner: jdoe\n'
snap
ok "owner set, no ownerGithubUser: not mine"     "$(mine held)" false
printf '{ "ownerGithubUser": "JDoe" }\n' > "$INST/instance.config.local.json"
snap
ok "owner matches ownerGithubUser, any case"     "$(mine held)" true
printf '{ "ownerGithubUser": "alice" }\n' > "$INST/instance.config.local.json"
snap
ok "another owner: not mine"                     "$(mine held)" false
printf '{ "org": "o", "defaultOwner": "jdoe" }\n' > "$INST/instance.config.json"
snap
ok "no owner, defaultOwner another: not mine"    "$(mine live)" false
own live 'owner: alice\n'
snap
ok "own owner: beats defaultOwner: mine"         "$(mine live)" true

cat > "$INST/$AB_AWAITING" <<'AW'
## 🔴 Awaiting you (6)
* 👀 **review** — [live](/projects/live/project.md) · D12: SENTINEL-DECISION-TEXT (recommended: ok)
* 👀 **review** — [live](/projects/live/project.md) · D1a: SENTINEL-DECISION-TEXT
* 👀 **review** — [live](/projects/live/project.md) · see D3: SENTINEL-DECISION-TEXT
* ❓ **answer** — [live](/projects/live/project.md) · D4: SENTINEL-DECISION-TEXT
* 👀 **review** — [b](/projects/live/tasks/t4.md) · D5: SENTINEL-DECISION-TEXT
* ⏸ **held** — [d](/projects/live/tasks/t4.md) · D6: SENTINEL-DECISION-TEXT
AW
snap
decisions() { python3 -c 'import json,sys; print(",".join(i["verb"] + ":" + i["decision"] for i in json.load(open(sys.argv[1]))["awaiting_items"]))' "$INST/$AB_SNAPSHOT"; }
ok "decision: the D<n> label on a project review row, else empty" "$(decisions)" "review:D12,review:,review:,answer:,review:,held:"
ok "…and no decision text reaches the snapshot" "$(grep -c SENTINEL-DECISION-TEXT "$INST/$AB_SNAPSHOT")" 0
ok "…while _carries documents the field" "$(grep -c 'decision -- a Dn LABEL' "$INST/$AB_SNAPSHOT")" 1
rm -f "$INST/$AB_AWAITING"

echo
echo "== awaiting_refreshed_at: AWAITING.md's Last refreshed stamp, ISO or never (session-friction/task-008) =="
refreshed() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("awaiting_refreshed_at", "<absent>"))' "$INST/$AB_SNAPSHOT"; }
printf '# Awaiting you\n\nLast refreshed: 2026-01-02T03:04:05Z.\nUpdated: 2026-01-02T09:00:00Z.\n\n## 🔴 Awaiting you (0)\n_None._\n' > "$INST/$AB_AWAITING"; snap
ok "the tick's stamp, not the Updated: line" "$(refreshed)" "2026-01-02T03:04:05Z"
updated() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("awaiting_updated_at", "<absent>"))' "$INST/$AB_SNAPSHOT"; }
ok "awaiting_updated_at: the Updated: line (loopd-core/task-067)" "$(updated)" "2026-01-02T09:00:00Z"
ok "_carries names awaiting_updated_at" "$(grep -c 'awaiting_updated_at (AWAITING.md' "$INST/$AB_SNAPSHOT")" 1
printf '# Awaiting you\n\nDerived.\nto turn the queue off. Last refreshed: never (no tick has run yet).\n\n## 🔴 Awaiting you (0)\n_None._\n' > "$INST/$AB_AWAITING"; snap
ok "the seed's never" "$(refreshed)" never
ok "…and no Updated: line leaves awaiting_updated_at out" "$(updated)" "<absent>"
printf '# Awaiting you\n\nLast refreshed: <b>soon</b>.\n\n## 🔴 Awaiting you (0)\n_None._\n' > "$INST/$AB_AWAITING"; snap
ok "any other shape is left out" "$(refreshed)" "<absent>"
ok "_carries names the field" "$(grep -c 'awaiting_refreshed_at (AWAITING.md' "$INST/$AB_SNAPSHOT")" 1
rm -f "$INST/$AB_AWAITING"; snap
ok "no AWAITING.md: left out" "$(refreshed)" "<absent>"

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
