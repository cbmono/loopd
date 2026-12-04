#!/usr/bin/env bash
#
# kb-sync-write.test.sh — the KB write transaction, against a fixture KB repo: one bare
# repo and two bundles that both write to it.
#
# WHAT THE TWO CLONES ARE FOR. Every interesting property of this path only exists with a
# second writer — the derived index conflicting on every commit, the non-fast-forward
# retry, and a same-slug `Finding` arriving from two people. So the fixture is the shape
# the real thing has, and every case below is a race the harness constructs deliberately.
#
# THE DISTINCTION THE SUITE EXISTS TO PIN: `index.md` is DERIVED and its conflict is
# resolved by REGENERATION; anything else is a real collision and stops for a human.
# A script that resolved both would silently pick a winner between two people's Findings.
#
# OFFLINE. The remote is a local bare repo. Nothing here reaches the network.
# ok() compares actual to expected, in that order. Seeded ai-bridge-v3/task-021.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$(dirname "$0")/../plugin/scripts/bundle-paths.sh"
SYNC="$REPO/plugin/scripts/kb-sync.sh"
MIGRATE="$REPO/plugin/scripts/kb-migrate.sh"
COMMIT_AS="$REPO/plugin/scripts/commit-as.sh"
SEED="$REPO/plugin/seed"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/kb-sync-write.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() {
  if [ "$2" = "$3" ]; then printf '  PASS  %-58s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-58s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
has() { grep -qF -- "$2" <<<"$1" && echo yes || echo no; }

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export LOOPD_KB_TIMEOUT=5

# `gh` is never called on this path; the stub is here so a regression that starts calling
# it fails loudly instead of reaching a real host (tests/check-dispatch.test.sh:83).
mkdir -p "$TMP/bin"
printf '#!/bin/sh\necho "gh: refused in a test" >&2\nexit 90\n' > "$TMP/bin/gh"
chmod +x "$TMP/bin/gh"; PATH="$TMP/bin:$PATH"; export PATH

finding() { # <file> <slug> <lesson>
  mkdir -p "$(dirname "$1")"
  cat > "$1" <<EOF
---
type: Finding
title: $2
description: $2
lesson: $3
category: learning
status: current
author: example-user-007
timestamp: 2026-09-13T00:00:00Z
---

# Finding

$3
EOF
}

BARE="$TMP/kb.git"; git init --bare --quiet "$BARE"
SEEDC="$TMP/seedclone"; git init --quiet -b main "$SEEDC"
finding "$SEEDC/findings/alpha.md" alpha "the first finding"
cp "$SEED/knowledge/vocab.md" "$SEEDC/vocab.md" 2>/dev/null || true
: > "$SEEDC/log.md"
( cd "$SEEDC" && git add -A >/dev/null && git commit -qm seed && git remote add origin "$BARE" && git push -q origin main )

bundle() { # <dir> — a bundle whose knowledge/ is mounted from $BARE
  local d="$1"
  mkdir -p "$d/projects"
  mkdir -p "$d/$AB_DIR" && cp "$SEED/SCHEMA.md" "$d/$AB_SCHEMA"
  cat > "$d/instance.config.json" <<EOF
{ "org": "acme", "ownerGithubUser": "example-user-007",
  "people": { "example-user-007": "seven@example.com" },
  "knowledge": { "repo": "$BARE", "path": "/", "ref": "main" } }
EOF
  git init --quiet -b main "$d" && ( cd "$d" && git add -A >/dev/null && git commit -qm bundle )
  bash "$SYNC" --instance "$d" mount >/dev/null 2>&1
}

A="$TMP/a"; B="$TMP/b"; bundle "$A"; bundle "$B"

echo "== one commit, pushed =="

finding "$A/knowledge/findings/beta.md" beta "a commit is pushed straight away"
out="$(bash "$SYNC" --instance "$A" commit --role cataloguer --message "docs: beta" -- knowledge/findings/beta.md 2>&1)"; rc=$?
ok "a KB commit succeeds" "$rc" 0
ok "…and says it pushed" "$(has "$out" 'pushed')" yes
ok "…leaving nothing local and unpushed" \
  "$(bash "$SYNC" --instance "$A" status >/dev/null 2>&1; echo $?)" 0
ok "…and the derived index was regenerated and carries the new row" \
  "$(grep -c 'a commit is pushed straight away' "$A/knowledge/index.md" | tr -d ' ')" 1
ok "…and the bare repo now has it" \
  "$(git --git-dir="$BARE" show main:findings/beta.md >/dev/null 2>&1; echo $?)" 0

echo "== authorship: the human authors, the tool co-authors =="

msg="$(git --git-dir="$BARE" log -1 --format='%an%x09%ae%x09%B' main)"
ok "the KB commit's author is the human login" "${msg%%$'\t'*}" example-user-007
rest="${msg#*$'\t'}"
ok "…with the human's email from people[]" "${rest%%$'\t'*}" seven@example.com
ok "…and the AI as Co-Authored-By, naming the role and the tool" \
  "$(has "$msg" 'Co-Authored-By: loopd cataloguer (Claude)')" yes
ok "…never the reverse (the tool is not the author)" \
  "$(has "${msg%%$'\t'*}" 'Claude')" no

echo "== index.md conflicts are regenerated, never merged =="

# Both bundles add a Finding and both regenerate the index: the only textual conflict on
# the rebase is index.md, and taking neither side is the whole rule.
finding "$B/knowledge/findings/gamma.md" gamma "the second writer"
out="$(bash "$SYNC" --instance "$B" commit --role cataloguer --message "docs: gamma" -- knowledge/findings/gamma.md 2>&1)"; rc=$?
ok "the second writer's commit lands too" "$rc" 0
ok "…after rebasing over the first" "$(has "$out" 'pushed')" yes
ok "…and the pushed index carries BOTH rows, not one side of a merge" \
  "$(git --git-dir="$BARE" show main:index.md | grep -cE 'the second writer|a commit is pushed straight away' | tr -d ' ')" 2
ok "…and no conflict marker reached the index" \
  "$(git --git-dir="$BARE" show main:index.md | grep -c '<<<<<<<' | tr -d ' ')" 0
ok "…and no rebase was left behind" \
  "$([ -d "$B/$AB_DIR/kb.git/rebase-merge" ] || [ -d "$B/$AB_DIR/kb.git/rebase-apply" ] && echo yes || echo no)" no

echo "== a same-slug Finding from two clones is a REAL conflict a human resolves =="

bash "$SYNC" --instance "$A" pull >/dev/null 2>&1
finding "$A/knowledge/findings/delta.md" delta "A's version of delta"
finding "$B/knowledge/findings/delta.md" delta "B's version of delta"
bash "$SYNC" --instance "$A" commit --role cataloguer --message "docs: delta (A)" -- knowledge/findings/delta.md >/dev/null 2>&1
out="$(bash "$SYNC" --instance "$B" commit --role cataloguer --message "docs: delta (B)" -- knowledge/findings/delta.md 2>&1)"; rc=$?
ok "the same slug from two clones STOPS" "$rc" 1
ok "…naming it a collision rather than resolving it" "$(has "$out" 'real collision')" yes
ok "…naming the conflicted file" "$(has "$out" 'findings/delta.md')" yes
ok "…and aborting its own rebase, so the next reader is not blocked" \
  "$([ -d "$B/$AB_DIR/kb.git/rebase-merge" ] || [ -d "$B/$AB_DIR/kb.git/rebase-apply" ] && echo yes || echo no)" no
ok "…and never force-pushing A's work away" \
  "$(git --git-dir="$BARE" show main:findings/delta.md | grep -c "B's version" | tr -d ' ')" 0
ok "…leaving B's own commit local and reported as unpushed" \
  "$(bash "$SYNC" --instance "$B" status >/dev/null 2>&1; echo $?)" 1

echo "== a rejected push is retried exactly once, then stops =="

# A pre-receive hook that refuses the first push of each run and accepts the next is the
# only deterministic way to reach the retry: a real race cannot be scheduled.
retry_bare() { # <dir> <refusals> — seeded FIRST, so the hook only ever sees our push
  git init --bare --quiet "$1"
  ( cd "$SEEDC" && git push -q "$1" main )
  cat > "$1/hooks/pre-receive" <<EOF
#!/bin/sh
n=\$(cat "\$GIT_DIR/refused" 2>/dev/null || echo 0)
if [ "\$n" -lt $2 ]; then echo \$((n+1)) > "\$GIT_DIR/refused"; echo "refused \$n" >&2; exit 1; fi
exit 0
EOF
  chmod +x "$1/hooks/pre-receive"
}

for spec in "1 0 pushed" "2 1 failed twice"; do
  set -- $spec; refusals=$1; want_rc=$2
  RB="$TMP/retry$refusals.git"; retry_bare "$RB" "$refusals"
  R="$TMP/r$refusals"; mkdir -p "$R/projects"; mkdir -p "$R/$AB_DIR" && cp "$SEED/SCHEMA.md" "$R/$AB_SCHEMA"
  printf '{ "ownerGithubUser": "example-user-007", "people": { "example-user-007": "seven@example.com" }, "knowledge": { "repo": "%s", "path": "/", "ref": "main" } }\n' "$RB" > "$R/instance.config.json"
  bash "$SYNC" --instance "$R" mount >/dev/null 2>&1
  finding "$R/knowledge/findings/eta.md" eta "a rejected push is retried once"
  out="$(bash "$SYNC" --instance "$R" commit --role cataloguer --message "docs: eta" -- knowledge/findings/eta.md 2>&1)"; rc=$?
  ok "$refusals rejection(s): exit $want_rc" "$rc" "$want_rc"
  ok "…and the transaction is reported, not silent" "$(has "$out" 'attempt')" yes
  if [ "$refusals" -eq 1 ]; then
    ok "…and the accepted retry actually pushed eta" \
      "$(git --git-dir="$RB" show main:findings/eta.md >/dev/null 2>&1; echo $?)" 0
    ok "…leaving no unpushed KB commit behind" \
      "$(bash "$SYNC" --instance "$R" status >/dev/null 2>&1; echo $?)" 0
  fi
  ok "…and no rebase is left behind" \
    "$([ -d "$R/$AB_DIR/kb.git/rebase-merge" ] && echo yes || echo no)" no
done
ok "two rejections stop rather than force" \
  "$(bash "$SYNC" --instance "$TMP/r2" status 2>&1 | grep -c 'UNPUSHED' | tr -d ' ')" 1

echo "== the documented recovery command pushes a commit an earlier run left local =="
out="$(bash "$SYNC" --instance "$TMP/r2" commit --role cataloguer --message "docs: eta" -- knowledge/findings/eta.md 2>&1)"; rc=$?
ok "re-running commit with nothing new staged still pushes" "$rc" 0
ok "…rather than reporting 'nothing to commit' forever" "$(has "$out" 'already made')" yes
ok "…and the KB repo now carries eta" \
  "$(git --git-dir="$TMP/retry2.git" show main:findings/eta.md >/dev/null 2>&1; echo $?)" 0
ok "…and the mount reports clean" \
  "$(bash "$SYNC" --instance "$TMP/r2" status >/dev/null 2>&1; echo $?)" 0

echo "== there are no per-user folders anywhere in the KB =="
ok "the KB carries exactly one findings/ folder" \
  "$(git --git-dir="$BARE" ls-tree -d --name-only main | grep -c '^findings$' | tr -d ' ')" 1
ok "…and SCHEMA.md says so" \
  "$(grep -c 'no per-user folders' "$SEED/SCHEMA.md" | tr -d ' ')" 1

echo "== commit-as.sh refuses a path under the mount, by name =="

out="$(cd "$A" && bash "$COMMIT_AS" cataloguer "docs: x" -- knowledge/findings/beta.md 2>&1)"; rc=$?
ok "commit-as.sh refuses a mounted KB path" "$rc" 5
ok "…instead of silently committing nothing" "$(has "$out" 'MOUNTED knowledge base')" yes
ok "…and points at the script that CAN write it" "$(has "$out" 'kb-sync.sh commit')" yes

echo "== unmounted, commit-as.sh regenerates and stages the index instead =="

LOCAL="$TMP/local"
mkdir -p "$LOCAL/knowledge/findings" "$LOCAL/projects"
mkdir -p "$LOCAL/$AB_DIR" && cp "$SEED/SCHEMA.md" "$LOCAL/$AB_SCHEMA"
cp "$SEED/knowledge/vocab.md" "$LOCAL/knowledge/vocab.md" 2>/dev/null || true
: > "$LOCAL/knowledge/log.md"
printf '{ "org": "acme", "authorEmail": "e@example.com" }\n' > "$LOCAL/instance.config.json"
finding "$LOCAL/knowledge/findings/alpha.md" alpha "a local KB"
( cd "$LOCAL" && bash "$REPO/plugin/scripts/build-kb-index.sh" >/dev/null 2>&1 \
  && git init --quiet -b main . && git add -A >/dev/null && git commit -qm seed )
finding "$LOCAL/knowledge/findings/epsilon.md" epsilon "staged without its index row"
( cd "$LOCAL" && git add -- knowledge/findings/epsilon.md )
( cd "$LOCAL" && bash "$COMMIT_AS" cataloguer "docs: epsilon" -- knowledge/findings/epsilon.md ) >/dev/null 2>&1
rc=$?
ok "commit-as.sh still commits a LOCAL knowledge/ path" "$rc" 0
ok "…and regenerated the index into that same commit" \
  "$(cd "$LOCAL" && git show --name-only --format= HEAD | grep -c 'knowledge/index.md' | tr -d ' ')" 1
ok "…with the new row in it" \
  "$(cd "$LOCAL" && git show HEAD:knowledge/index.md | grep -c 'staged without its index row' | tr -d ' ')" 1

echo "== the migration is one recorded commit pair =="

BARE3="$TMP/kb3.git"; git init --bare --quiet "$BARE3"
MIG="$TMP/mig"
mkdir -p "$MIG/knowledge/findings" "$MIG/projects"
mkdir -p "$MIG/$AB_DIR" && cp "$SEED/SCHEMA.md" "$MIG/$AB_SCHEMA"
cp "$SEED/knowledge/vocab.md" "$MIG/knowledge/vocab.md" 2>/dev/null || true
: > "$MIG/knowledge/log.md"
printf '{ "org": "acme", "ownerGithubUser": "example-user-007", "people": { "example-user-007": "seven@example.com" }, "knowledge": { "repo": "%s", "path": "/", "ref": "main" } }\n' "$BARE3" > "$MIG/instance.config.json"
finding "$MIG/knowledge/findings/zeta.md" zeta "a finding that must survive the move"
( cd "$MIG" && bash "$REPO/plugin/scripts/build-kb-index.sh" >/dev/null 2>&1 \
  && git init --quiet -b main . && git add -A >/dev/null && git commit -qm seed )

finding "$MIG/knowledge/findings/dirty.md" dirty "an uncommitted file makes the tree dirty"
out="$(bash "$MIGRATE" --instance "$MIG" 2>&1)"; rc=$?
ok "a dirty tree REFUSES the migration" "$rc" 1
ok "…saying why" "$(has "$out" 'dirty')" yes
rm -f "$MIG/knowledge/findings/dirty.md"

out="$(bash "$MIGRATE" --instance "$MIG" --dry-run 2>&1)"
ok "--dry-run prints every path it would move" "$(has "$out" 'knowledge/findings/zeta.md')" yes
ok "…and writes nothing" "$(cd "$MIG" && git ls-files -- knowledge | grep -c zeta | tr -d ' ')" 1

out="$(bash "$MIGRATE" --instance "$MIG" 2>&1)"; rc=$?
ok "the migration runs" "$rc" 0
ok "…and the KB repo now holds the files" \
  "$(git --git-dir="$BARE3" show main:findings/zeta.md >/dev/null 2>&1; echo $?)" 0
ok "…and the bundle tracks none of them any more" \
  "$(cd "$MIG" && git ls-files -- knowledge | grep -c . | tr -d ' ')" 0
ok "…via ONE bundle commit carrying the ignore line too" \
  "$(cd "$MIG" && git show --name-only --format= HEAD | grep -c '^\.gitignore$' | tr -d ' ')" 1
ok "…which ignores the mount" \
  "$(cd "$MIG" && git check-ignore -q knowledge && echo yes || echo no)" yes
ok "…and knowledge/ is still populated here, from the mount" \
  "$([ -f "$MIG/knowledge/findings/zeta.md" ] && echo yes || echo no)" yes
ok "…and the KB repo carries the harness-neutral reading rule" \
  "$(git --git-dir="$BARE3" show main:README.md | grep -c 'at most three' | tr -d ' ')" 1
ok "…including the Superseded clause" \
  "$(git --git-dir="$BARE3" show main:README.md | grep -ci 'superseded' | tr -d ' ')" 1
ok "…and the index-first clause" \
  "$(git --git-dir="$BARE3" show main:README.md | grep -c 'index.md' | tr -d ' ')" 1

echo "== a clone that pulls that commit before syncing sees NO knowledge/ =="

FRESH="$TMP/fresh"
git clone --quiet "$MIG" "$FRESH" 2>/dev/null
ok "a fresh clone has no knowledge/ at all" \
  "$([ -e "$FRESH/knowledge" ] && echo yes || echo no)" no
ok "…and no dangling link either" \
  "$([ -L "$FRESH/knowledge" ] && echo yes || echo no)" no
ok "…and the ignore line names the one command that makes one" \
  "$(grep -c 'kb-sync.sh mount' "$FRESH/.gitignore" | tr -d ' ')" 1
cp "$MIG/instance.config.json" "$FRESH/instance.config.json"
bash "$SYNC" --instance "$FRESH" mount >/dev/null 2>&1
ok "…and that one command populates it" \
  "$([ -f "$FRESH/knowledge/findings/zeta.md" ] && echo yes || echo no)" yes

echo "== a migration that stopped half-way is finished by running it again (task-008) =="
# 2026-10-03: the push failed after the mount, and every later run refused the tree its own
# first run had dirtied. Each stop below is a real one, and the same command resumes it.
BARE4="$TMP/kb4.git"; git init --bare --quiet "$BARE4"
RES="$TMP/res"
mkdir -p "$RES/knowledge/findings" "$RES/projects" "$RES/$AB_DIR"
cp "$SEED/SCHEMA.md" "$RES/$AB_SCHEMA"; cp "$SEED/.gitignore" "$RES/.gitignore"
: > "$RES/knowledge/log.md"
printf '{ "org": "acme", "ownerGithubUser": "example-user-007", "people": { "example-user-007": "seven@example.com" }, "knowledge": { "repo": "%s", "path": "/", "ref": "main" } }\n' "$BARE4" > "$RES/instance.config.json"
finding "$RES/knowledge/findings/eta.md"   eta   "a finding that must survive a stopped move"
finding "$RES/knowledge/findings/theta.md" theta "a second one"
( cd "$RES" && bash "$REPO/plugin/scripts/build-kb-index.sh" >/dev/null 2>&1 \
  && git init --quiet -b main . && git add -A >/dev/null && git commit -qm seed )
tracked() { (cd "$RES" && git ls-files -- knowledge | grep -c . | tr -d ' '); }
want="$(tracked)"
printf '#!/bin/sh\nexit 1\n' > "$BARE4/hooks/pre-receive"; chmod +x "$BARE4/hooks/pre-receive"

out="$(bash "$MIGRATE" --instance "$RES" 2>&1)"; rc=$?
ok "a rejected push stops the first run" "$rc" 1
ok "…after the mount was made" "$([ -d "$RES/$AB_DIR/kb.git" ] && echo yes || echo no)" yes
ok "…removing nothing from the bundle's index" "$(tracked)" "$want"
ok "…and leaving the bundle's tree clean, mount and README included" \
  "$(cd "$RES" && git status --porcelain | grep -c . | tr -d ' ')" 0

out="$(bash "$MIGRATE" --instance "$RES" 2>&1)"; rc=$?
ok "the re-run is not refused as dirty" "$(has "$out" 'dirty')" no
ok "…it resumes, and stops on the same push" "$rc" 1

rm -f "$BARE4/hooks/pre-receive"
printf '#!/bin/sh\nexit 1\n' > "$RES/.git/hooks/pre-commit"; chmod +x "$RES/.git/hooks/pre-commit"
out="$(bash "$MIGRATE" --instance "$RES" 2>&1)"; rc=$?
ok "a refused bundle commit stops the run" "$rc" 1
ok "…after the KB push landed" "$(git --git-dir="$BARE4" show main:findings/eta.md >/dev/null 2>&1; echo $?)" 0
ok "…rolled back to a clean tree" "$(cd "$RES" && git status --porcelain | grep -c . | tr -d ' ')" 0
ok "…still tracking every file" "$(tracked)" "$want"

DEL="$TMP/res-del"; git clone --quiet -b main "$BARE4" "$DEL"
( cd "$DEL" && git rm -q findings/eta.md && git commit -qm "remove eta" && git push -q origin main )
out="$(bash "$MIGRATE" --instance "$RES" 2>&1)"; rc=$?
ok "a file absent from the remote refuses the index removal" "$rc" 1
ok "…naming the count" "$(has "$out" "1 of $want tracked file(s) are NOT on")" yes
ok "…and the file, in the absent list" "$(has "$out" '         knowledge/findings/eta.md')" yes
ok "…removing nothing" "$(tracked)" "$want"

( cd "$DEL" && git revert --no-edit HEAD >/dev/null && git push -q origin main )
rm -f "$RES/.git/hooks/pre-commit"
out="$(bash "$MIGRATE" --instance "$RES" 2>&1)"; rc=$?
ok "the same command then finishes the migration" "$rc" 0
ok "…after verifying every file on the remote" "$(has "$out" "verified $want of $want file(s)")" yes
ok "…and the bundle tracks none of them" "$(tracked)" 0
ok "…in one commit with the ignore line" \
  "$(cd "$RES" && git show --name-only --format= HEAD | grep -c '^\.gitignore$' | tr -d ' ')" 1
ok "…leaving the tree clean" "$(cd "$RES" && git status --porcelain | grep -c . | tr -d ' ')" 0

out="$(bash "$MIGRATE" --instance "$RES" 2>&1)"; rc=$?
ok "a run after the migration is a no-op" "$rc" 0
ok "…saying so" "$(has "$out" 'already migrated')" yes

# The README is hidden from the bundle in its own exclude, not its .gitignore: with
# `path: knowledge` the KB worktree IS the bundle root and reads that file.
BARE5="$TMP/kb5.git"; git init --bare --quiet "$BARE5"
RK="$TMP/res-k"; mkdir -p "$RK/knowledge/findings" "$RK/$AB_DIR"
cp "$SEED/SCHEMA.md" "$RK/$AB_SCHEMA"; cp "$SEED/.gitignore" "$RK/.gitignore"; : > "$RK/knowledge/log.md"
printf '{ "ownerGithubUser": "example-user-007", "people": { "example-user-007": "seven@example.com" }, "knowledge": { "repo": "%s", "path": "knowledge", "ref": "main" } }\n' "$BARE5" > "$RK/instance.config.json"
finding "$RK/knowledge/findings/iota.md" iota "a shared-repo migration"
( cd "$RK" && bash "$REPO/plugin/scripts/build-kb-index.sh" >/dev/null 2>&1 \
  && git init --quiet -b main . && git add -A >/dev/null && git commit -qm seed )
bash "$MIGRATE" --instance "$RK" >/dev/null 2>&1; rc=$?
ok "a path: knowledge migration runs" "$rc" 0
ok "…and its KB commit carries the README" \
  "$(git --git-dir="$BARE5" show main:knowledge/README.md >/dev/null 2>&1; echo $?)" 0

echo "== a path: knowledge mount stages a NEW file past the bundle's /knowledge/ line (task-035) =="
ok "the migrated bundle ignores /knowledge/" "$(grep -cxF '/knowledge/' "$RK/.gitignore" | tr -d ' ')" 1
finding "$RK/knowledge/findings/kappa.md" kappa "a new file after the migration"
out="$(bash "$SYNC" --instance "$RK" commit --message "docs: kappa" -- knowledge/findings/kappa.md 2>&1)"; rc=$?
ok "a NEW file commits" "$rc" 0
ok "…without 'could not stage'" "$(has "$out" 'could not stage')" no
ok "…and reaches the remote" \
  "$(git --git-dir="$BARE5" show main:knowledge/findings/kappa.md >/dev/null 2>&1; echo $?)" 0
ok "…with its index row" "$(git --git-dir="$BARE5" show main:knowledge/index.md | grep -c 'a new file after the migration' | tr -d ' ')" 1
ok "…and the bundle still lists no knowledge/ file" \
  "$(cd "$RK" && git status --porcelain --untracked-files=all | grep -c 'knowledge/' | tr -d ' ')" 0
printf 'scratch.md\n' > "$RK/knowledge/.gitignore"
finding "$RK/knowledge/findings/lambda.md" lambda "a directory commit"
: > "$RK/knowledge/findings/scratch.md"
bash "$SYNC" --instance "$RK" commit --message "docs: lambda" -- knowledge/findings >/dev/null 2>&1; rc=$?
ok "a directory commit stages its new files" "$rc$(git --git-dir="$BARE5" show main:knowledge/findings/lambda.md >/dev/null 2>&1; echo $?)" 00
ok "…but not one the KB's own .gitignore excludes" \
  "$(git --git-dir="$BARE5" show main:knowledge/findings/scratch.md >/dev/null 2>&1; echo $?)" 128
rm "$RK/knowledge/findings/kappa.md"
bash "$SYNC" --instance "$RK" commit --message "docs: drop kappa" -- knowledge/findings/kappa.md >/dev/null 2>&1; rc=$?
ok "a deleted file still commits as a deletion" "$rc$(git --git-dir="$BARE5" show main:knowledge/findings/kappa.md >/dev/null 2>&1; echo $?)" 0128
out="$(bash "$SYNC" --instance "$RK" commit --message "docs: none" -- knowledge/findings/nope.md 2>&1)"; rc=$?
ok "a path that matches nothing is still refused" "$rc$(has "$out" 'could not stage')" 1yes

echo "== a path: knowledge mount keeps the bundle's own root files out of the KB =="
BARE6="$TMP/kb6.git"; git init --bare --quiet "$BARE6"
UP6="$TMP/up6"; git init --quiet -b main "$UP6"
finding "$UP6/knowledge/findings/mu.md" mu "a shared KB with a root README"
printf '# the KB README\n' > "$UP6/README.md"; printf 'kb rules\n' > "$UP6/CLAUDE.md"
( cd "$UP6" && git add -A >/dev/null && git commit -qm seed && git remote add origin "$BARE6" && git push -q origin main )
up6() { ( cd "$UP6" && git pull -q origin main && "$@" >/dev/null && git add -A >/dev/null && git commit -qm up && git push -q origin main ); }
kb_bundle() { # <dir> <README text>
  mkdir -p "$1/$AB_DIR"; cp "$SEED/SCHEMA.md" "$1/$AB_SCHEMA"
  printf '%s' "$2" > "$1/README.md"; printf 'bundle rules\n' > "$1/CLAUDE.md"
  cp "$1/README.md" "$1/README.want"; cp "$1/CLAUDE.md" "$1/CLAUDE.want"
  printf '{ "ownerGithubUser": "example-user-007", "people": { "example-user-007": "seven@example.com" }, "knowledge": { "repo": "%s", "path": "knowledge", "ref": "main" } }\n' "$BARE6" > "$1/instance.config.json"
  bash "$SYNC" --instance "$1" mount >/dev/null 2>&1
}
bits() { git --git-dir="$1/$AB_DIR/kb.git" ls-files -v -- README.md CLAUDE.md | cut -c1 | tr -d '\n'; }
same() { cmp -s "$1/README.md" "$1/README.want" && cmp -s "$1/CLAUDE.md" "$1/CLAUDE.want" && echo yes || echo no; }
unheal() { git --git-dir="$1/$AB_DIR/kb.git" config --unset sparse.expectFilesOutsideOfPatterns
  ( cd "$1" && git --git-dir="$AB_DIR/kb.git" ls-files -z -- README.md CLAUDE.md \
    | git --git-dir="$AB_DIR/kb.git" update-index --no-skip-worktree -z --stdin ); }
at_remote() { [ "$(git --git-dir="$1/$AB_DIR/kb.git" rev-parse HEAD)" = "$(git --git-dir="$BARE6" rev-parse main)" ] && echo yes || echo no; }

KR="$TMP/kr"; kb_bundle "$KR" '# this bundle has its own README
'
ok "a differing bundle README stays skip-worktree at mount" "$(git --git-dir="$KR/$AB_DIR/kb.git" ls-files -v README.md)" "S README.md"
ok "…as does a second colliding root file" "$(bits "$KR")" SS
ok "…and both stay byte-identical" "$(same "$KR")" yes

unheal "$KR"; ok "a pre-fix mount has the bits cleared" "$(bits "$KR")" HH
up6 sh -c 'printf "# the KB README, edited\n" > README.md'
out="$(bash "$SYNC" --instance "$KR" pull 2>&1)"
ok "pull heals the bits on every colliding root file" "$(bits "$KR")" SS
ok "…and fast-forwards past an upstream README change" "$(at_remote "$KR")$(has "$out" 'not fast-forwardable')" yesno
ok "…leaving the bundle's files byte-identical" "$(same "$KR")" yes

unheal "$KR"
up6 sh -c 'printf "kb rules, edited\n" > CLAUDE.md'
finding "$KR/knowledge/findings/nu.md" nu "committed while upstream moved ahead"
out="$(bash "$SYNC" --instance "$KR" commit --message "docs: nu" -- knowledge/findings/nu.md 2>&1)"; rc=$?
ok "commit heals the bits too" "$(bits "$KR")" SS
ok "…and rebases over an upstream move, then pushes" "$rc$(has "$out" 'pushed')$(at_remote "$KR")" 0yesyes
ok "…carrying the replayed upstream change" \
  "$(git --git-dir="$BARE6" show main:CLAUDE.md)$(git --git-dir="$BARE6" show main:knowledge/findings/nu.md >/dev/null 2>&1; echo $?)" "kb rules, edited0"
ok "…leaving the bundle's files byte-identical" "$(same "$KR")" yes
out="$(bash "$SYNC" --instance "$KR" commit --message "docs: readme" -- README.md 2>&1)"; rc=$?
ok "commit -- README.md is still refused" "$rc$(has "$out" 'outside knowledge/')" 1yes
ok "…and the KB README is untouched" "$(git --git-dir="$BARE6" show main:README.md)" "# the KB README, edited"

up6 git rm -q README.md
out="$(bash "$SYNC" --instance "$KR" pull 2>&1)"; rc=$?
ok "pull REFUSES an upstream delete of a path the bundle has on disk" "$rc$(at_remote "$KR")" 0no
ok "…naming it" "$(grep -cxF '         README.md' <<<"$out" | tr -d ' ')" 1
ok "…and the bundle README stays, byte-identical" "$(same "$KR")" yes
mv "$KR/README.md" "$TMP/kr-readme"; bash "$SYNC" --instance "$KR" pull >/dev/null 2>&1; mv "$TMP/kr-readme" "$KR/README.md"
ok "moved aside, the same pull takes the delete" "$(at_remote "$KR")$(git --git-dir="$KR/$AB_DIR/kb.git" ls-files README.md | grep -c . | tr -d ' ')$(same "$KR")" yes0yes
up6 git rm -q CLAUDE.md
finding "$KR/knowledge/findings/pi.md" pi "committed over an upstream delete"
out="$(bash "$SYNC" --instance "$KR" commit --message "docs: pi" -- knowledge/findings/pi.md 2>&1)"; rc=$?
ok "commit REFUSES to rebase over an upstream delete of a bundle file" "$rc$(grep -cxF '         CLAUDE.md' <<<"$out" | tr -d ' ')" 11
ok "…pushing nothing and leaving no rebase behind" \
  "$(git --git-dir="$BARE6" show main:knowledge/findings/pi.md >/dev/null 2>&1; echo $?)$([ -d "$KR/$AB_DIR/kb.git/rebase-merge" ] && echo yes || echo no)" 128no
ok "…and the bundle file stays, byte-identical" "$(same "$KR")" yes
mv "$KR/CLAUDE.md" "$TMP/kr-claude"
bash "$SYNC" --instance "$KR" commit --message "docs: pi" -- knowledge/findings/pi.md >/dev/null 2>&1; rc=$?
mv "$TMP/kr-claude" "$KR/CLAUDE.md"
ok "moved aside, the same commit rebases and pushes" "$rc$(at_remote "$KR")$(same "$KR")" 0yesyes
up6 sh -c 'printf "# the KB README\n" > README.md'
bash "$SYNC" --instance "$KR" pull >/dev/null 2>&1
ok "an upstream re-add of README.md is pulled skip-worktree, over the bundle's own" "$(at_remote "$KR")$(git --git-dir="$KR/$AB_DIR/kb.git" ls-files -v README.md)$(same "$KR")" "yesS README.mdyes"

KI="$TMP/ki"; kb_bundle "$KI" "$(git --git-dir="$BARE6" show main:README.md)
"
ok "a README byte-identical to the KB's survives the mount" "$(same "$KI")" yes
unheal "$KI"; ok "…whose bit is then cleared" "$(bits "$KI")" H
bash "$SYNC" --instance "$KI" pull >/dev/null 2>&1
ok "…and the healing pull" "$(same "$KI")$(bits "$KI")" yesS
unheal "$KI"; ok "…cleared again" "$(bits "$KI")" H
finding "$KI/knowledge/findings/xi.md" xi "an identical README"
bash "$SYNC" --instance "$KI" commit --message "docs: xi" -- knowledge/findings/xi.md >/dev/null 2>&1; rc=$?
ok "…and the healing commit" "$rc$(same "$KI")$(bits "$KI")" 0yesS

echo "== status names every file it counts, pasteable into commit =="
printf 'edited\n' >> "$KR/knowledge/findings/mu.md"
finding "$KR/knowledge/findings/omicron.md" omicron "a new file status names"
out="$(bash "$SYNC" --instance "$KR" status 2>&1)"; rc=$?
ok "path: knowledge — the tracked file is named under its warning" \
  "$rc$(has "$out" '1 tracked KB file(s) have UNCOMMITTED')$(grep -cxF '         knowledge/findings/mu.md' <<<"$out" | tr -d ' ')" 1yes1
ok "…and the new file too, bundle-relative" "$(grep -cxF '         knowledge/findings/omicron.md' <<<"$out" | tr -d ' ')" 1
ok "…and never a bundle root file" "$(has "$out" 'README')$(has "$out" 'CLAUDE.md')" nono
pasted() { eval "names=($(sed -n 's/^         //p' <<<"$1"))"; }
spaced="$KR/knowledge/findings/with space é.md"; finding "$spaced" rho "a name with a space and non-ASCII"
out="$(bash "$SYNC" --instance "$KR" status 2>&1)"; pasted "$out"
ok "a new name with a space and non-ASCII pastes back as one argument" \
  "$(printf '%s\n' "${names[@]}" | grep -cxF 'knowledge/findings/with space é.md' | tr -d ' ')" 1
bash "$SYNC" --instance "$KR" commit --message "docs: named" -- "${names[@]}" >/dev/null 2>&1; rc=$?
ok "the named paths paste into commit, which leaves the mount clean" \
  "$rc$(bash "$SYNC" --instance "$KR" status >/dev/null 2>&1; echo $?)" 00
two="findings/two words.md"; printf 'two\n' > "$A/knowledge/$two"
bash "$SYNC" --instance "$A" commit --message "docs: two words" -- "knowledge/$two" >/dev/null 2>&1
printf 'edited\n' >> "$A/knowledge/findings/beta.md"; printf 'edited\n' >> "$A/knowledge/$two"
out="$(bash "$SYNC" --instance "$A" status 2>&1)"; pasted "$out"
ok "path: / — the tracked file is named bundle-relative too" "$(grep -cxF '         knowledge/findings/beta.md' <<<"$out" | tr -d ' ')" 1
ok "…and a spaced name pastes back as one argument" \
  "$(printf '%s\n' "${names[@]}" | grep -cxF "knowledge/$two" | tr -d ' ')" 1
odd=$'findings/odd\nR  x.md'; printf 'odd\n' > "$A/knowledge/$odd"
bash "$SYNC" --instance "$A" commit --message "docs: odd name" -- "knowledge/$odd" >/dev/null 2>&1
printf 'edited\n' >> "$A/knowledge/$odd"
out="$(bash "$SYNC" --instance "$A" status 2>&1)"; pasted "$out"
ok "a name holding a newline and an R line is counted once, never hiding the next" \
  "$(has "$out" '3 tracked KB file(s) have UNCOMMITTED')" yes
ok "…printed escaped on one line, and still pastes back exactly" \
  "$(grep -cF "\$'knowledge/findings/odd\\x0aR  x.md'" <<<"$out" | tr -d ' ')$(for n in "${names[@]}"; do [ "$n" = "knowledge/$odd" ] && echo 1; done)" 11
( cd "$A/knowledge" && git --git-dir="../$AB_DIR/kb.git" checkout -q -- findings/beta.md "$two" "$odd" )

TOK="$TMP/res-tok"; mkdir -p "$TOK/knowledge"; : > "$TOK/knowledge/log.md"
printf '{ "knowledge": { "repo": "https://u:s3cr3tt0ken@example.com/kb.git", "path": "/" } }\n' > "$TOK/instance.config.json"
( cd "$TOK" && git init --quiet -b main . && git add -A >/dev/null && git commit -qm seed )
out="$(bash "$MIGRATE" --instance "$TOK" --dry-run 2>&1)"
ok "a tokened knowledge.repo is named without its token" \
  "$(has "$out" 'example.com/kb.git')$(has "$out" 's3cr3tt0ken')" yesno

echo
echo "== the pre-rename AI_BRIDGE_KB_TIMEOUT: read, noted only when it decides the bound =="
NOKB="$TMP/nokb"; mkdir -p "$NOKB"; printf '{ "org": "x" }\n' > "$NOKB/instance.config.json"
note() { env -u LOOPD_KB_TIMEOUT "$@" bash "$SYNC" --instance "$NOKB" status 2>&1 >/dev/null | grep -c 'AI_BRIDGE_KB_TIMEOUT is deprecated'; }
ok "the old name alone deciding the bound -> one note"   "$(note AI_BRIDGE_KB_TIMEOUT=7)" 1
ok "…none beside an explicit --timeout (the SessionStart pull)" \
   "$(env -u LOOPD_KB_TIMEOUT AI_BRIDGE_KB_TIMEOUT=7 bash "$SYNC" --instance "$NOKB" --timeout 10 status 2>&1 >/dev/null | grep -c deprecated)" 0
ok "…none when the new name is set too"                  "$(note AI_BRIDGE_KB_TIMEOUT=7 LOOPD_KB_TIMEOUT=5)" 0

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
