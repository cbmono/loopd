#!/usr/bin/env bash
#
# counts-temp-file.test.sh — plugin/scripts/counts.sh writes counts.json through a mktemp
# file in .loopd/tmp/, never `.loopd/counts.json.<pid>`, so no write leaves the tracked tree
# dirty; and plugin/scripts/init-bundle.sh untracks the counts.json.<pid> files a broad add
# committed, index only. Fixtures are bundles stamped by init-bundle.sh under mktemp.
# Exit: 0 all assertions pass, 1 one failed, 2 the fixture could not be built.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
PLUG="$REPO/plugin"
# shellcheck source=../plugin/scripts/bundle-paths.sh
. "$PLUG/scripts/bundle-paths.sh"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/counts-tmp.XXXXXX")" || {
  echo "counts-temp-file.test: mktemp -d failed under TMPDIR=${TMPDIR:-/tmp}" >&2; exit 2; }
TMP="$(cd -P "$TMP" && pwd -P)" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY CLAUDE_PLUGIN_ROOT
export HOME="$TMP/home" CLAUDE_CONFIG_DIR="$TMP/home/.claude" XDG_CACHE_HOME="$TMP/cache"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$TMP/home/gitconfig"
mkdir -p "$HOME" "$TMP/bin" "$TMP/kill"
printf '[user]\n\tname = t\n\temail = t@example.com\n' > "$GIT_CONFIG_GLOBAL"
printf '#!/usr/bin/env bash\necho "[]"\n' > "$TMP/bin/claude"
printf '#!/usr/bin/env bash\nkill -9 "$PPID"\nexit 1\n' > "$TMP/kill/mv"
chmod +x "$TMP/bin/claude" "$TMP/kill/mv"
export PATH="$TMP/bin:$PATH"

stamp() { bash "$PLUG/scripts/init-bundle.sh" "$1" </dev/null >"$TMP/out" 2>&1; }
bundle() { # <dir> — stamped, committed, clean
  mkdir -p "$1" && git -C "$1" init -q . && stamp "$1" \
    && git -C "$1" add -A && git -C "$1" commit -qm stamp && [ -z "$(git -C "$1" status --porcelain)" ]
}
porcelain() { git -C "$1" status --porcelain | tr '\n' ' ' | sed 's/ $//'; }
json() { python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$1" 2>/dev/null && echo valid || echo invalid; }
# <bundle> <script> — the script runs in one bash with counts.sh sourced and the counts read
in_shell() {
  bash -c '. "$1/scripts/bundle-paths.sh"; . "$1/scripts/counts.sh"; cd "$2" || exit 2
           ab_counts "$2"; eval "$3"' _ "$PLUG" "$1" "$2"
}

B="$TMP/b"; bundle "$B" || { echo "counts-temp-file.test: fixture failed"; cat "$TMP/out"; exit 2; }

echo "== the stamp ignores both lines =="
ok "/$AB_COUNTS is in .gitignore" "$(grep -cxF "/$AB_COUNTS" "$B/.gitignore" | tr -d ' ')" 1
ok "/$AB_COUNTS* is in .gitignore" "$(grep -cxF "/$AB_COUNTS*" "$B/.gitignore" | tr -d ' ')" 1
ok "  so a counts.json.<pid> is ignored" \
  "$(git -C "$B" check-ignore -q "$AB_COUNTS.4242" && echo yes || echo no)" yes

echo "== a write: counts.json valid, temp in .loopd/tmp/, tree clean =="
in_shell "$B" 'ab_write_counts "$PWD"'
ok "counts.json is valid JSON" "$(json "$B/$AB_COUNTS")" valid
ok "  no counts.json.<pid> beside it" "$(ls "$B/$AB_DIR" | grep -c '^counts\.json\.' | tr -d ' ')" 0
ok "  .loopd/tmp/ holds only its own * .gitignore" "$(ls -A "$B/$AB_DIR/tmp" | tr '\n' ' ')|$(cat "$B/$AB_DIR/tmp/.gitignore")" ".gitignore |*"
ok "  git status --porcelain is empty" "$(porcelain "$B")" ""
L="$TMP/l"; bundle "$L" || exit 2; mkdir -p "$TMP/elsewhere"; ln -s "$TMP/elsewhere" "$L/$AB_DIR/tmp"
in_shell "$L" 'ab_write_counts "$PWD"'
ok "a symlinked .loopd/tmp is refused: no counts.json" "$([ -e "$L/$AB_COUNTS" ] && echo yes || echo no)" no
ok "  and nothing written through the link" "$(ls -A "$TMP/elsewhere" | wc -l | tr -d ' ')" 0
G="$TMP/g"; bundle "$G" || exit 2; mkdir -p "$G/$AB_DIR/tmp"; ln -s "$TMP/elsewhere/target" "$G/$AB_DIR/tmp/.gitignore"
in_shell "$G" 'ab_write_counts "$PWD"'
ok "a dangling .gitignore link in .loopd/tmp is not written through" "$([ -e "$TMP/elsewhere/target" ] && echo yes || echo no)" no
ok "  and no counts.json is written" "$([ -e "$G/$AB_COUNTS" ] && echo yes || echo no)" no

echo "== (a) a committed .loopd/counts.json.\$\$ is untouched by ab_write_counts in the same shell =="
A="$TMP/a"; bundle "$A" || exit 2
in_shell "$A" 'printf "committed\n" > "$AB_COUNTS.$$"; git add -f "$AB_COUNTS.$$" && git commit -qm pid
               ab_write_counts "$PWD"; cat "$AB_COUNTS.$$"' > "$TMP/a.out"
ok "its content is unchanged" "$(cat "$TMP/a.out")" committed
ok "  git status --porcelain is empty" "$(porcelain "$A")" ""
ok "  counts.json is valid JSON" "$(json "$A/$AB_COUNTS")" valid

echo "== (b) an mv that kills its parent leaves the tree clean =="
K="$TMP/k"; bundle "$K" || exit 2
KILL="$TMP/kill" in_shell "$K" 'PATH="$KILL:$PATH" ab_write_counts "$PWD"; echo survived' > "$TMP/k.out" 2>/dev/null
ok "the writer was killed inside its mv" "$(cat "$TMP/k.out")" ""
ok "git status --porcelain is empty" "$(porcelain "$K")" ""
in_shell "$K" 'ab_write_counts "$PWD"'
ok "  and the next write is valid JSON" "$(json "$K/$AB_COUNTS")" valid

echo "== (c) two concurrent writers sharing \$\$ leave valid JSON =="
C="$TMP/c"; bundle "$C" || exit 2
# Two subshells share $$; a start barrier and two contents of different lengths make their
# writes overlap. At f5c1f865 (one `counts.json.$$` for both) about a third of rounds corrupt.
GO="$TMP/go" in_shell "$C" '
  a=""; b=""; i=0
  while [ "$i" -lt 80 ]; do a="${a}loopd:x"$'"'"'\t'"'"'"row $i"$'"'"'\n'"'"'; b="${b}loopd:yy"$'"'"'\t'"'"'"ROW-$i!"$'"'"'\n'"'"'; i=$((i+1)); done
  w() { while [ ! -e "$GO" ]; do :; done; CNT_IN_SESSION_ROWS="$1"; ab_write_counts "$PWD"; }
  bad=0; r=0
  while [ "$r" -lt 40 ]; do
    rm -f "$GO"; ( w "$a" ) & ( w "$b" ) & sleep 0.05; : > "$GO"; wait
    python3 -c "import json,sys; json.load(open(sys.argv[1]))" "$AB_COUNTS" 2>/dev/null || bad=$((bad+1))
    r=$((r+1))
  done
  echo "$bad"' > "$TMP/c.out"
ok "40 rounds, no invalid counts.json" "$(cat "$TMP/c.out")" 0
ok "  git status --porcelain is empty" "$(porcelain "$C")" ""
ok "  no temp file left in .loopd/tmp/" "$(ls -A "$C/$AB_DIR/tmp" | tr '\n' ' ')" ".gitignore "

echo "== /loopd:init untracks committed counts.json.<pid> files, index only =="
U="$TMP/u"; bundle "$U" || exit 2
printf 'x\n' > "$U/$AB_COUNTS.111"; printf 'y\n' > "$U/$AB_COUNTS.222"
git -C "$U" add -f "$AB_COUNTS.111" "$AB_COUNTS.222" && git -C "$U" commit -qm leak
rm -f "$U/$AB_COUNTS.222"
: > "$U/.git/index.lock"; stamp "$U"; rc=$?; rm -f "$U/.git/index.lock"
ok "a held index.lock: the stamp still exits 0" "$rc" 0
ok "  and says it could not untrack" "$(grep -c "could not untrack 2 $AB_COUNTS" "$TMP/out" | tr -d ' ')" 1
ok "  both stay tracked" "$(git -C "$U" ls-files -- "$AB_COUNTS.*" | wc -l | tr -d ' ')" 2
stamp "$U"; rc=$?
ok "the re-stamp exits 0" "$rc" 0
ok "  prints the count" "$(grep -c "untrack 2 $AB_COUNTS\.\* — STAGED" "$TMP/out" | tr -d ' ')" 1
ok "  nothing is tracked under counts.json.*" "$(git -C "$U" ls-files -- "$AB_COUNTS.*" | wc -l | tr -d ' ')" 0
ok "  the working-tree file stays" "$(cat "$U/$AB_COUNTS.111")" x
CMD="$(sed -n 's/^ *\(commit-as\.sh human .*\)$/\1/p' "$TMP/out")"
ok "  the printed line is the commit-as.sh human command" \
  "$CMD" "commit-as.sh human \"chore: untrack $AB_COUNTS temp files\" -- '$AB_COUNTS.*'"
(cd "$U" && eval "bash \"$PLUG/scripts/${CMD%% *}\" ${CMD#* }") >/dev/null 2>&1
ok "running it commits both deletions" "$(git -C "$U" ls-tree -r --name-only HEAD -- "$AB_DIR" | grep -c '^\.loopd/counts\.json\.' | tr -d ' ')" 0
ok "  and the tree is clean after" "$(porcelain "$U")" ""
stamp "$U"
ok "a third stamp is a no-op (idempotent)" "$(grep -c 'untrack' "$TMP/out" | tr -d ' ')" 0
N="$TMP/n"; mkdir -p "$N"; stamp "$N"; rc=$?
ok "outside git: exit 0, no untrack line" "$rc:$(grep -c 'untrack' "$TMP/out" | tr -d ' ')" 0:0

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
