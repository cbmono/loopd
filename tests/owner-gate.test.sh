#!/usr/bin/env bash
#
# owner-gate.test.sh — owner-gate.sh's verdict per path (`mine`, `covered`, `theirs-live`, `theirs-absent`) and `--write`, from
# task-owner.sh's `owner:` field and the other owner's tick lines at origin/<branch>: a recent line, an
# open entry with no close at any age, the tracked `ownerLiveMinutes` (absent ⇒ 60), and every unknown
# (no origin, a failed fetch, an unreadable ledger, task-owner.sh exit 2, `--offline`) reading `theirs-live`.
# Two clones of one bare origin; clone A never pulls. Exit 0 pass, 1 fail, 2 setup.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
OG="$REPO/plugin/scripts/owner-gate.sh"
[ -f "$OG" ] || { echo "owner-gate.test: $OG not found" >&2; exit 2; }
command -v git >/dev/null 2>&1 || { echo "owner-gate.test: git required" >&2; exit 2; }
. "$REPO/plugin/scripts/bundle-paths.sh" || exit 2
TMP="$(mktemp -d "${TMPDIR:-/tmp}/owner-gate.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-70s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-70s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
GIT() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -c user.email=t@example.com \
          -c user.name=Test -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }

ME=example-user-007; THEM=example-user-008
A="$TMP/a"; B="$TMP/b"; O="$TMP/origin.git"
NOW=1796817600 # 2026-12-09T12:00:00Z
GIT init -q --bare -b main "$O"
GIT init -q -b main "$A"
mkdir -p "$A/projects/mine/tasks" "$A/projects/theirs/tasks" "$A/$AB_LEDGER_DIR"
printf '{ "defaultOwner": "%s" }\n' "$ME" > "$A/instance.config.json"
printf 'instance.config.local.json\n' > "$A/.gitignore"
doc() { printf -- '---\ntype: %s\nstatus: %s\n%s---\n' "$2" "$3" "${4:+owner: $4
}" > "$A/$1"; }
doc projects/mine/project.md Project active
doc projects/mine/tasks/task-001-a.md Task in-progress
doc projects/theirs/project.md Project active "$THEM"
doc projects/theirs/tasks/task-001-b.md Task in-progress
doc projects/mine/tasks/task-002-bad.md Task in-progress "not a login"
: > "$A/$AB_LEDGER_DIR/2026-12.md"
GIT -C "$A" add -A && GIT -C "$A" commit -qm init && GIT -C "$A" remote add origin "$O" && GIT -C "$A" push -q origin main
GIT clone -q "$O" "$B"
printf '{ "ownerGithubUser": "%s" }\n' "$ME" > "$A/instance.config.local.json"

TB=projects/theirs/tasks/task-001-b.md
ledger() { # <ledger lines…> — clone B pushes them; clone A does not pull
  printf '%s\n' "$@" > "$B/$AB_LEDGER_DIR/2026-12.md"
  GIT -C "$B" add -A && GIT -C "$B" commit -q --allow-empty -m ledger && GIT -C "$B" push -q origin main
}
gate() { OWNER_GATE_NOW="$NOW" bash "$OG" --instance "$A" "$@" 2>/dev/null; }
v() { gate "$@" | cut -f1,2 | tr '\t' ' '; }

echo "== the resolution: task-owner.sh's owner field =="
ok "this clone's task is mine" "$(v projects/mine/tasks/task-001-a.md)" "mine $ME"
ok "a project path answers too" "$(v projects/mine/project.md)" "mine $ME"
ok "the row ends with the path as given" "$(gate projects/mine/project.md | cut -f3)" "projects/mine/project.md"
ok "task-owner.sh exit 2 reads theirs-live with no owner" "$(v projects/mine/tasks/task-002-bad.md)" "theirs-live -"
ok "one row per path, in order" "$(gate projects/mine/project.md "$TB" | cut -f1 | tr '\n' ' ')" "mine theirs-absent "
ok "outside an instance root is exit 2" "$(bash "$OG" --instance "$TMP" x >/dev/null 2>&1; echo $?)" 2

echo "== liveness: the other owner's tick lines at origin/<branch> =="
ledger "* TICK 2026-12-09T09:00:00Z by $THEM open: tick" "* TICK 2026-12-09T09:00:00Z by $THEM close: done"
ok "a closed entry three hours old is theirs-absent" "$(v "$TB")" "theirs-absent $THEM"
ok "…and clone A read it without pulling" "$(grep -c TICK "$A/$AB_LEDGER_DIR/2026-12.md")" 0
ok "--offline reads theirs-live with no fetch" "$(v --offline "$TB")" "theirs-live $THEM"
ledger "* TICK 2026-12-09T11:30:00Z by $THEM idle — fingerprint unchanged (tick-delta)"
ok "an idle line 30 minutes old is theirs-live" "$(v "$TB")" "theirs-live $THEM"
ledger "* TICK 2026-12-09T10:30:00Z by $THEM idle — fingerprint unchanged (tick-delta)"
ok "an idle line 90 minutes old is theirs-absent (absent key ⇒ 60)" "$(v "$TB")" "theirs-absent $THEM"
ledger "* TICK 2026-12-09T07:00:00Z by $THEM open: a long tick"
ok "an open entry with no close is theirs-live at five hours" "$(v "$TB")" "theirs-live $THEM"
ledger "* TICK 2026-12-09T11:30:00Z by $ME idle — fingerprint unchanged (tick-delta)"
ok "another login's recent line does not count" "$(v "$TB")" "theirs-absent $THEM"
ledger "* TICK 2026-12-09T10:30:00Z by $THEM idle — fingerprint unchanged (tick-delta)"
printf '{ "defaultOwner": "%s", "ownerLiveMinutes": 120 }\n' "$ME" > "$A/instance.config.json"
ok "ownerLiveMinutes 120 makes the 90-minute line live" "$(v "$TB")" "theirs-live $THEM"
printf '{ "defaultOwner": "%s" }\n' "$ME" > "$A/instance.config.json"

echo "== coverOwners: a per-machine cover for an absent owner only =="
loc() { printf '{ "ownerGithubUser": "%s"%s }\n' "$ME" "${1:+, $1}" > "$A/instance.config.local.json"; }
loc '"coverOwners": [ "EXAMPLE-USER-008" ]'
ok "a covered owner reads covered while absent" "$(v "$TB")" "covered $THEM"
ok "…and --offline still fetches for a covered owner" "$(v --offline "$TB")" "covered $THEM"
ledger "* TICK 2026-12-09T11:30:00Z by $THEM idle — fingerprint unchanged (tick-delta)"
ok "a covered owner who is live again reads theirs-live" "$(v "$TB")" "theirs-live $THEM"
ledger "* TICK 2026-12-09T10:30:00Z by $THEM idle — fingerprint unchanged (tick-delta)"
loc
printf '{ "defaultOwner": "%s", "coverOwners": [ "%s" ] }\n' "$ME" "$THEM" > "$A/instance.config.json"
ok "the tracked config cannot set coverOwners" "$(v "$TB")" "theirs-absent $THEM"
printf '{ "defaultOwner": "%s" }\n' "$ME" > "$A/instance.config.json"

echo "== --write: the one seam before a tick write =="
w() { gate --write "$@" >/dev/null; echo $?; }
doc projects/theirs/tasks/task-002-c.md Task draft
doc projects/theirs/tasks/task-003-d.md Task in-review "$ME"
doc projects/mine/tasks/task-003-e.md Task done
printf -- '---\ntype: Task\nstatus: in-review\npr:\n  - https://github.com/o/r/pull/12\n---\n' > "$A/$TB"
ok "my task is writable" "$(w projects/mine/tasks/task-001-a.md)" 0
ok "a terminal task in my project is writable" "$(w projects/mine/tasks/task-003-e.md)" 0
ok "their in-flight task is refused" "$(w "$TB")" 1
ok "…with its row" "$(gate --write "$TB" | cut -f1)" theirs-absent
ok "a draft in their project is refused (the project decides)" "$(w projects/theirs/tasks/task-002-c.md)" 1
ok "my in-flight task in their project is writable (the dispatching clone keeps it)" "$(w projects/theirs/tasks/task-003-d.md)" 0
ok "their project.md is refused" "$(w projects/theirs/project.md)" 1
ok "one refused path refuses the call" "$(w projects/mine/tasks/task-001-a.md "$TB")" 1
ok "a PR URL resolves to the task whose pr: names it" "$(gate --write https://github.com/o/r/pull/12 | cut -f1,3 | tr '\t' ' ')" "theirs-absent $TB"
ok "…and is refused" "$(w https://github.com/o/r/pull/12)" 1
ok "owner/repo#n resolves the same way" "$(w o/r#12)" 1
ok "a PR no task names is writable" "$(w o/r#1)" 0
for a in https://github.com/o/r/pull/12/ https://github.com/o/r/pull/12/files 'https://github.com/o/r/pull/12#issuecomment-1' \
         http://github.com/o/r/pull/12 o/r/pull/12 'https://github.com/O/R/pull/12?w=1' https://github.com/o/r/pull/0012; do
  ok "PR shape $a resolves to their task" "$(gate --write "$a" | cut -f1,3 | tr '\t' ' ') $(w "$a")" "theirs-absent $TB 1"
done
ok "a PR no task names is writable with a trailing path too" "$(w https://github.com/o/r/pull/1/files)" 0
for a in projects/theirs projects/theirs/ projects/theirs/tasks "$A/projects/theirs" projects/theirs/notes.md projects/theirs/pull/1 projects/theirs/no/such/x.md; do
  ok "project path $a decides by their project.md" "$(gate --write "$a" | cut -f1,3 | tr '\t' ' ') $(w "$a")" "theirs-absent projects/theirs/project.md 1"
done
ok "my project directory is writable" "$(w projects/mine)" 0
ok "a non-task file in my project is writable" "$(w projects/mine/design.md)" 0
ln -s ../../theirs/tasks/task-001-b.md "$A/projects/mine/tasks/task-009-link.md"
for a in '' 12 '#12' o/r#12/files projects projects/ README.md 'projects/theirs#1' ../a/projects/theirs/project.md "$TMP/elsewhere/x.md" not/a/pr \
         o/r/pull/0 o/r/pull/12345678901 projects/mine/tasks/task-009-link.md; do
  ok "unparsed argument '$a' is refused" "$(gate --write "$a" | cut -f1) $(w "$a")" "theirs-live 1"
done
loc '"coverOwners": [ "example-user-008" ]'
ok "coverOwners opens their task while they are absent" "$(w "$TB" projects/theirs/tasks/task-002-c.md)" 0
loc

echo "== two clones: an idle --pass on a shared ledger keeps its owner live (D282) =="
S="$TMP/scripts"; mkdir -p "$S/lib"; SC="$REPO/plugin/scripts"
cp "$SC/tick-idle.sh" "$SC/bundle-paths.sh" "$S/"; cp "$SC/lib/tick-cost.sh" "$SC/lib/tick-ledger.sh" "$SC/lib/bounded-git.sh" "$SC/lib/union-merge.sh" "$S/lib/"
for f in session-sweep prune-state; do printf '#!/usr/bin/env bash\n' > "$S/$f.sh"; done
printf '#!/usr/bin/env bash\necho %s\n' "$THEM" > "$S/decision-stamp.sh"
printf '#!/usr/bin/env bash\np="${!#}"; git add -- "$p" && git -c user.email=t@example.com -c user.name=T commit -qm "$2" -- "$p"\n' > "$S/commit-as.sh"
cat > "$S/tick-delta.sh" <<'EOF'
#!/usr/bin/env bash
case " $* " in *" --idle "*) echo "* TICK 2026-12-09T12:40:00Z by $HB_BY idle — fingerprint unchanged (tick-delta)" >> "$3/.loopd/log/2026-12.md"
  echo "idle: 2026-12-09T12:40:00Z — commit .loopd/log/2026-12.md" ;; esac
EOF
ledger "* TICK 2026-12-09T11:00:00Z by $THEM idle — fingerprint unchanged (tick-delta)"
GIT clone -q "$O" "$TMP/peer"; echo "* TICK 2026-12-09T11:50:00Z by $ME close: x" >> "$TMP/peer/$AB_LEDGER_DIR/2026-12.md"
GIT -C "$TMP/peer" commit -qam peer; GIT -C "$TMP/peer" push -q origin main; GIT -C "$B" fetch -q origin
LATER=$((NOW + 2400))
ok "their last line 100 minutes old: theirs-absent" "$(OWNER_GATE_NOW=$LATER bash "$OG" --instance "$A" "$TB" 2>/dev/null | cut -f1)" theirs-absent
HB_BY="$THEM" TICK_IDLE_NOW=$LATER bash "$S/tick-idle.sh" --instance "$B" --pass >/dev/null 2>&1
ok "…their clone's quiet pass pushes one tracked line, and they read theirs-live" \
  "$(GIT -C "$O" show main:"$AB_LEDGER_DIR/2026-12.md" | grep -c '12:40:00Z by') $(OWNER_GATE_NOW=$LATER bash "$OG" --instance "$A" "$TB" 2>/dev/null | cut -f1)" "1 theirs-live"
ledger "* TICK 2026-12-09T10:30:00Z by $THEM idle — fingerprint unchanged (tick-delta)"

echo "== every unknown reads theirs-live =="
ok "the same 90-minute line reads theirs-absent while the ledger is readable" "$(v "$TB")" "theirs-absent $THEM"
GIT -C "$A" config --unset-all remote.origin.fetch
GIT -C "$A" update-ref -d refs/remotes/origin/main
ok "a fetch that succeeds with origin/<branch> unresolvable is theirs-live" "$(v "$TB")" "theirs-live $THEM"
ok "…and that fetch did succeed" "$(GIT -C "$A" fetch -q origin main >/dev/null 2>&1; echo $?)" 0
GIT -C "$A" remote set-url origin "$TMP/gone.git"
ok "a failed fetch is theirs-live" "$(v "$TB")" "theirs-live $THEM"
GIT -C "$A" remote remove origin
ok "no origin is theirs-live" "$(v "$TB")" "theirs-live $THEM"
ok "a clock that is not an epoch is exit 2" "$(OWNER_GATE_NOW=soon bash "$OG" --instance "$A" "$TB" >/dev/null 2>&1; echo $?)" 2

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
