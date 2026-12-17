#!/usr/bin/env bash
#
# prune-scratch.test.sh — plugin/scripts/prune-scratch.sh, the scratch clear behind /loopd:prune-wt.
#
# Each of tmp/, .loopd/tmp/ and .loopd/.tmp/ holds an old file, a fresh one and a symlink to an
# old file outside the bundle; tmp/ also holds old files under closed-projects/, close-project/
# and a cited path. Only the old in-scope files may go, and nothing goes under a lock held at
# start or taken mid-run (a git shim takes it), through a linked scratch directory, or when the
# tracked files cannot be read. PRUNE_SCRATCH_MINUTES=0 stands in for 24 h; "fresh" is a future mtime.
set -uo pipefail
unset CDPATH

TPL="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${PRUNE_SCRATCH:-$TPL/plugin/scripts/prune-scratch.sh}"
LOCK="$TPL/plugin/scripts/tick-lock.sh"
die() { printf 'prune-scratch.test: %s\n' "$*" >&2; exit 2; }
[ -f "$SCRIPT" ] || die "script not found at $SCRIPT"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/prune-scratch.XXXXXX")" || die "mktemp failed"
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
B="$TMP/bundle"; OUT="$TMP/outside"; BIN="$TMP/bin"
mkdir -p "$B" "$OUT" "$BIN"

OLD=202001010000; FUTURE=209912310000
old()   { mkdir -p "$(dirname "$1")"; printf 'x%.0s' $(seq 1 "${2:-100}") > "$1"; touch -t "$OLD" "$1"; }
fresh() { mkdir -p "$(dirname "$1")"; printf 'fresh\n' > "$1"; touch -t "$FUTURE" "$1"; }

printf '{ "org": "fixture-org" }\n' > "$B/instance.config.json"
printf 'tmp/\n.loopd/\n' > "$B/.gitignore"
printf 'Evidence: tmp/cited.txt\n' > "$B/notes.md"
git -C "$B" init -q; git -C "$B" add -A
git -C "$B" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm fixture
for d in tmp .loopd/tmp .loopd/.tmp; do
  old "$B/$d/old.txt"; fresh "$B/$d/fresh.txt"
  t="$OUT/target-${d//\//_}"; old "$t"; ln -s "$t" "$B/$d/link"
done
old "$B/tmp/sub/deep.txt" 2000
old "$B/tmp/closed-projects/p/20261201T000000Z/kept.txt"
old "$B/tmp/close-project/pre-run.txt"
old "$B/tmp/cited.txt"
old "$B/.loopd/state.txt"; old "$B/other/old.txt"
old "$B/.loopd/tmp/.gitignore"
old "$B/tmp/tracked.txt"; git -C "$B" add -f tmp/tracked.txt
git -C "$B" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm tracked
touch -t "$OLD" "$B/tmp/tracked.txt"
git -C "$B" config color.ui always
sleep 1

pass=0; fail=0; OUT_TXT=""; RC=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
       else printf '  FAIL  %s — got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
run() { # <bundle> <minutes|default> <args...> → OUT_TXT, RC
  local b=$1 m=$2; shift 2
  if [ "$m" = default ]; then OUT_TXT="$(cd "$b" && env -u PRUNE_SCRATCH_MINUTES PATH="$BIN:$PATH" bash "$SCRIPT" "$@" 2>&1)"; RC=$?
  else OUT_TXT="$(cd "$b" && PATH="$BIN:$PATH" PRUNE_SCRATCH_MINUTES="$m" bash "$SCRIPT" "$@" 2>&1)"; RC=$?; fi
}
there() { [ -e "$B/$1" ] || [ -L "$B/$1" ] && echo yes || echo no; }
OLDS="tmp/old.txt tmp/sub/deep.txt .loopd/tmp/old.txt .loopd/.tmp/old.txt"
KEEPS="tmp/fresh.txt .loopd/tmp/fresh.txt .loopd/.tmp/fresh.txt tmp/link .loopd/tmp/link .loopd/.tmp/link
tmp/closed-projects/p/20261201T000000Z/kept.txt tmp/close-project/pre-run.txt tmp/cited.txt .loopd/state.txt other/old.txt
.loopd/tmp/.gitignore tmp/tracked.txt"
olds_there() { local f; for f in $OLDS; do [ -f "$B/$f" ] || { echo no; return; }; done; echo yes; }

echo "== a lock held at start refuses, and nothing goes =="
bash "$LOCK" acquire --as launcher --instance "$B" >/dev/null 2>&1
run "$B" 0 --yes
ok "--yes under a held lock exits 1" "$RC" 1
ok "…with the worktree refusal" "$(grep -c 'a tick holds the dispatch lock' <<<"$OUT_TXT" | tr -d ' ')" 1
ok "…and every old file is still there" "$(olds_there)" yes
bash "$LOCK" release --instance "$B" >/dev/null 2>&1

echo "== the preview counts per directory, names no file, touches nothing =="
run "$B" 0
ok "preview exits 0" "$RC" 0
ok "tmp/: the old file and the nested one" "$(grep -c '^would clear: tmp/ — 2 files, 3 kB$' <<<"$OUT_TXT" | tr -d ' ')" 1
ok ".loopd/tmp/: one" "$(grep -c '^would clear: .loopd/tmp/ — 1 files, 1 kB$' <<<"$OUT_TXT" | tr -d ' ')" 1
ok ".loopd/.tmp/: one" "$(grep -c '^would clear: .loopd/.tmp/ — 1 files, 1 kB$' <<<"$OUT_TXT" | tr -d ' ')" 1
ok "the summary line totals them and counts the cited file" \
   "$(grep -c '^prune-scratch: preview — 4 files, 3 kB would go · kept: 1 cited, 1 tracked\. Nothing was changed\.$' <<<"$OUT_TXT" | tr -d ' ')" 1
ok "fixture: the bundle's git config sets color.ui=always" \
   "$(git -C "$B" config color.ui)" always
ok "no file name is printed" "$(grep -cE 'old\.txt|deep|cited\.txt|fresh|link|pre-run' <<<"$OUT_TXT" | tr -d ' ')" 0
ok "…and nothing was removed" "$(olds_there)" yes

echo "== a file whose ctime is recent is not old, whatever its mtime =="
run "$B" 1
ok "at a one-minute threshold, the just-made files (old mtime) would not go" \
   "$(grep -c '^prune-scratch: preview — 0 files, 0 kB would go' <<<"$OUT_TXT" | tr -d ' ')" 1

echo "== a lock taken mid-run stops the delete =="
REAL_GIT="$(command -v git)"
cat > "$BIN/git" <<SHIM
#!/usr/bin/env bash
[ "\$3" = grep ] && bash "$LOCK" acquire --as launcher --instance "$B" >/dev/null 2>&1
exec "$REAL_GIT" "\$@"
SHIM
chmod +x "$BIN/git"
run "$B" 0 --yes
rm -f "$BIN/git"
ok "--yes exits 1 when the lock is taken after the start check" "$RC" 1
ok "…saying so" "$(grep -c 'took the lock mid-run' <<<"$OUT_TXT" | tr -d ' ')" 1
ok "…and every old file is still there" "$(olds_there)" yes
bash "$LOCK" release --instance "$B" >/dev/null 2>&1

echo "== --yes removes only the old in-scope files =="
run "$B" 0 --yes
ok "--yes exits 0" "$RC" 0
for f in $OLDS; do ok "$f is gone" "$(there "$f")" no; done
for f in $KEEPS; do ok "$f is kept" "$(there "$f")" yes; done
for t in "$OUT"/target-*; do ok "symlink target ${t##*/} survives" "$([ -f "$t" ] && echo yes || echo no)" yes; done
ok "the summary names counts only" \
   "$(grep -c '^prune-scratch: 4 files cleared, 3 kB, 0 failed · kept: 1 cited, 1 tracked\.$' <<<"$OUT_TXT" | tr -d ' ')" 1
ok "tmp/ and .loopd/tmp/ are kept as directories" "$([ -d "$B/tmp" ] && [ -d "$B/.loopd/tmp" ] && echo yes || echo no)" yes
ok ".loopd/.tmp/ is kept while it still holds files" "$([ -d "$B/.loopd/.tmp" ] && echo yes || echo no)" yes
rm -f "$B/.loopd/.tmp/fresh.txt" "$B/.loopd/.tmp/link"; old "$B/.loopd/.tmp/last.txt"; sleep 1
run "$B" 0 --yes
ok "an emptied .loopd/.tmp/ is removed" "$RC:$(there .loopd/.tmp)" "0:no"
ok "…and an emptied tmp/sub/ leaves tmp/ in place" "$([ -d "$B/tmp" ] && echo yes || echo no)" yes

echo "== a linked scratch directory, or a linked .loopd, is skipped =="
L="$TMP/linked"; mkdir -p "$L" "$OUT/ext-tmp" "$OUT/ext-loopd/tmp" "$OUT/ext-loopd/.tmp"
cp "$B/instance.config.json" "$L/"; git -C "$L" init -q
old "$OUT/ext-tmp/old.txt"; old "$OUT/ext-loopd/tmp/old.txt"; old "$OUT/ext-loopd/.tmp/old.txt"
ln -s "$OUT/ext-tmp" "$L/tmp"; ln -s "$OUT/ext-loopd" "$L/.loopd"; sleep 1
run "$L" 0 --yes
ok "--yes exits 0" "$RC" 0
ok "each linked directory is reported skipped" "$(grep -c '^skip: .* a symlink, or it resolves outside the bundle$' <<<"$OUT_TXT" | tr -d ' ')" 3
ok "…and every file behind them survives" \
   "$([ -f "$OUT/ext-tmp/old.txt" ] && [ -f "$OUT/ext-loopd/tmp/old.txt" ] && [ -f "$OUT/ext-loopd/.tmp/old.txt" ] && echo yes || echo no)" yes

echo "== a directory swapped for a symlink after the scan is not deleted through =="
S="$TMP/swap"; mkdir -p "$S" "$OUT/ext-sub"; cp "$B/instance.config.json" "$S/"; git -C "$S" init -q
old "$S/tmp/sub/deep.txt"; old "$OUT/ext-sub/deep.txt"; sleep 1
cat > "$BIN/git" <<SHIM
#!/usr/bin/env bash
[ "\$3" = grep ] && mv "$S/tmp/sub" "$S/tmp/sub.real" && ln -s "$OUT/ext-sub" "$S/tmp/sub"
exec "$REAL_GIT" "\$@"
SHIM
chmod +x "$BIN/git"
run "$S" 0 --yes
rm -f "$BIN/git"
ok "--yes exits 1, the old file it found no longer reachable inside the bundle" "$RC" 1
ok "…and the file behind the new symlink survives" "$([ -f "$OUT/ext-sub/deep.txt" ] && echo yes || echo no)" yes

echo "== a find that refuses the delete is a failure, not 'nothing was old' =="
E="$TMP/finderr"; mkdir -p "$E"; cp "$B/instance.config.json" "$E/"; git -C "$E" init -q; old "$E/tmp/old.txt"; sleep 1
REAL_FIND="$(command -v find)"
cat > "$BIN/find" <<SHIM
#!/usr/bin/env bash
case " \$* " in *" -delete "*) echo "find: refused" >&2; exit 1 ;; esac
exec "$REAL_FIND" "\$@"
SHIM
chmod +x "$BIN/find"
run "$E" 0 --yes
rm -f "$BIN/find"
ok "--yes exits 1 when find refuses to delete" "$RC" 1
ok "…counting the file as failed" "$(grep -c '0 files cleared, 0 kB, 1 failed' <<<"$OUT_TXT" | tr -d ' ')" 1

echo "== an unreadable old file is counted and removed, not silently skipped =="
U="$TMP/unreadable"; mkdir -p "$U"; cp "$B/instance.config.json" "$U/"; git -C "$U" init -q
old "$U/tmp/locked.txt"; chmod 000 "$U/tmp/locked.txt"; touch -h -t "$OLD" "$U/tmp/locked.txt"; sleep 1
run "$U" 0
ok "the preview counts it" "$(grep -c '^would clear: tmp/ — 1 files' <<<"$OUT_TXT" | tr -d ' ')" 1
run "$U" 0 --yes
ok "--yes removes it and says so" "$RC:$([ -e "$U/tmp/locked.txt" ] && echo yes || echo no):$(grep -c '^prune-scratch: 1 files cleared' <<<"$OUT_TXT" | tr -d ' ')" "0:no:1"

echo "== with PRUNE_SCRATCH_MINUTES unset, the 24 h default keeps just-made files =="
F="$TMP/default"; mkdir -p "$F"; cp "$B/instance.config.json" "$F/"; git -C "$F" init -q
old "$F/tmp/old-mtime.txt"; fresh "$F/.loopd/tmp/new.txt"; sleep 1
run "$F" default --yes
ok "--yes exits 0 and clears nothing" "$RC:$(grep -c '^prune-scratch: 0 files cleared' <<<"$OUT_TXT" | tr -d ' ')" "0:1"
ok "…keeping both files" "$([ -f "$F/tmp/old-mtime.txt" ] && [ -f "$F/.loopd/tmp/new.txt" ] && echo yes || echo no)" yes

echo "== tracked files that cannot be read refuse to guess what is cited =="
N="$TMP/nogit"; mkdir -p "$N"; cp "$B/instance.config.json" "$N/"; old "$N/tmp/old.txt"; sleep 1
run "$N" 0 --yes
ok "outside a git repo --yes exits 2" "$RC" 2
ok "…and the old file is still there" "$([ -f "$N/tmp/old.txt" ] && echo yes || echo no)" yes

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
