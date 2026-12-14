#!/usr/bin/env bash
#
# init-script-allowlist.test.sh — plugin/scripts/init-bundle.sh writes one exact-version rule
# per read-only script into .claude/settings.local.json, on the logical plugin root (§1-§7), or
# its space-free real path when the root has whitespace (§8-§14); never a wildcard inside a path.
# A rule under a gone root or version is removed, any other foreign rule a note (§16). The plugin is copied to a cache-shaped path
# under a fixture HOME, because the rule is derived from where the running init lives.
# Reasoning: task-016.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$(dirname "$0")/tools/plugin-name.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/initallow.XXXXXX")" || {
  echo "init-script-allowlist.test: mktemp -d failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-58s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-58s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
yn() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }

copy_plugin() { # <dest> — the tracked plugin/ tree as plain files
  ( cd "$REPO/plugin" && git ls-files . ) | while IFS= read -r f; do
    mkdir -p "$1/$(dirname "$f")"; cp "$REPO/plugin/$f" "$1/$f"
  done
  chmod +x "$1"/scripts/*.sh
}
MK="$TMP/home/.claude/plugins/cache/mk/${PN}"
copy_plugin "$MK/9.9.9"
copy_plugin "$TMP/checkout/plugin"

STUB="$TMP/bin"; mkdir -p "$STUB"; printf '#!/bin/sh\nexit 1\n' > "$STUB/gh"; chmod +x "$STUB/gh"
show_out() { local rc=$?; echo "  stamp exited $rc; its output:"; sed 's/^/    | /' "$TMP/out"; return "$rc"; }
stamp() { # <plugin root> <instance> [PATH]
  PATH="${3:-$STUB:$PATH}" HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/home" CLAUDE_CONFIG_DIR="$TMP/home/.claude" \
    GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$TMP/home/none" \
    bash "$1/scripts/init-bundle.sh" --verbose "$2" </dev/null >"$TMP/out" 2>&1 || show_out
}
R1="Bash($MK/*/scripts/*)"; R2="Bash(bash $MK/*/scripts/*)"
has() { grep -cF "\"$1\"" "$2" | tr -d ' '; }
json() { python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$1"; }
PY=$(command -v python3 >/dev/null 2>&1 && echo yes || echo no)
LIST="$MK/9.9.9/data/script-classes.txt"
RO="$(awk '$2 == "read-only" { print $1 }' "$LIST")"; WR="$(awk '$2 == "writing" { print $1 }' "$LIST")"
N_RO="$(printf '%s\n' "$RO" | grep -c .)"
rule() { printf 'Bash(%s/%s/scripts/%s *)' "$MK" "$1" "$2"; }
want() { printf '%s\n' "$RO" | while read -r n; do printf 'Bash(%s/scripts/%s *)\n' "$1" "$n"; done; }
allow() { python3 -c 'import json,sys; [print(a) for a in json.load(open(sys.argv[1]))["permissions"]["allow"]]' "$1"; }
wild() { allow "$1" | grep -cE '^Bash\((bash )?[^ ]*\*[^ ]*/scripts/' | tr -d ' '; }
mkfile() { # <file> <rule>... -> a settings.local.json allowing exactly those rules
  mkdir -p "$(dirname "$1")"; f="$1"; shift
  python3 -c 'import json,sys; json.dump({"permissions": {"allow": sys.argv[2:]}}, open(sys.argv[1], "w"), indent=2)' "$f" "$@"
}
NOPY="$TMP/nopy"; mkdir -p "$NOPY"
( IFS=:; for d in $PATH; do
    [ -d "$d" ] || continue
    for f in "$d"/*; do
      n="${f##*/}"; case "$n" in python3*) continue ;; esac
      [ -x "$f" ] && [ ! -e "$NOPY/$n" ] && ln -s "$f" "$NOPY/$n"
    done
  done ) 2>/dev/null
NOPJ="$TMP/nopj"; mkdir -p "$NOPJ"
for f in "$NOPY"/*; do [ "${f##*/}" = jq ] || ln -s "$(readlink "$f")" "$NOPJ/${f##*/}"; done

if [ "$PY" = no ]; then echo "  SKIP  §1-§7 need python3 to read the fixture JSON"; else
echo "== 1. a space-free root: one exact rule per read-only script, no wildcard in a path =="
I="$TMP/i1"; git init -q "$I"; stamp "$MK/9.9.9" "$I"; rc=$?
L="$I/.claude/settings.local.json"
ok "stamp exits 0" "$rc" 0
ok "the file parses as JSON" "$(yn json "$L")" yes
ok "one rule per read-only entry, nothing else" "$(allow "$L" | sort | cksum)" "$(want "$MK/9.9.9" | sort | cksum)"
ok "…and the list has read-only entries to write" "$([ "$N_RO" -gt 10 ] && echo yes)" yes
ok "0 rules with a * inside the path" "$(wild "$L")" 0
ok "0 rules for any writing entry" "$(printf '%s\n' "$WR" | while read -r n; do allow "$L" | grep -F "/scripts/$n " ; done | grep -c .)" 0
ok "the stamp says it wrote them" "$(grep -c "wrote script allowlist.*$N_RO read-only script rule" "$TMP/out" | tr -d ' ')" 1
ok "the file is gitignored in the bundle" "$(yn git -C "$I" check-ignore -q --no-index .claude/settings.local.json)" yes

echo "== 2. a second stamp adds nothing =="
cp "$L" "$TMP/before"; stamp "$MK/9.9.9" "$I"
ok "file byte-identical after re-stamp" "$(yn cmp -s "$TMP/before" "$L")" yes
ok "the stamp says keep" "$(grep -c 'keep  script allowlist' "$TMP/out" | tr -d ' ')" 1

echo "== 3. an operator's file is extended, never replaced =="
I="$TMP/i3"; mkdir -p "$I/.claude"; L="$I/.claude/settings.local.json"
cat > "$L" <<EOF
{
  "permissions": {
    "allow": [
      "Bash($MK/*/scripts/*.sh:*)",
      "Bash(git status)"
    ],
    "deny": []
  }
}
EOF
stamp "$MK/9.9.9" "$I"
ok "every exact rule added" "$(allow "$L" | grep -cF "$MK/9.9.9/scripts/")" "$N_RO"
ok "the operator's entry is kept" "$(grep -cF '"Bash(git status)"' "$L" | tr -d ' ')" 1
ok "the extended file parses as JSON" "$(yn json "$L")" yes
ok "the dead *.sh:* rule is reported" "$(grep -c 'matches nothing — drop it' "$TMP/out" | tr -d ' ')" 1

echo "== 4. a re-stamp removes the version-wild pair, one removed line each =="
I="$TMP/i4"; L="$I/.claude/settings.local.json"; mkfile "$L" "$R1" "$R2" "Bash(git status)"
stamp "$MK/9.9.9" "$I"
ok "the pair is gone" "$(has "$R1" "$L")/$(has "$R2" "$L")" 0/0
ok "0 wildcard-path plugin rules after the stamp" "$(wild "$L")" 0
ok "one removed line each" "$(grep -cxF -e "  removed $R1" -e "  removed $R2" "$TMP/out" | tr -d ' ')" 2
ok "every exact rule written" "$(allow "$L" | grep -cF "$MK/9.9.9/scripts/")" "$N_RO"
ok "the operator's entry is kept" "$(has 'Bash(git status)' "$L")" 1

echo "== 5. only a plugin-cache install writes a rule =="
I="$TMP/i5"; mkdir -p "$I"; stamp "$TMP/checkout/plugin" "$I"
ok "a checkout stamp writes no settings.local.json" "$(yn test -f "$I/.claude/settings.local.json")" no
ok "…and says it skipped" "$(grep -c 'skip  script allowlist' "$TMP/out" | tr -d ' ')" 1

echo "== 6. a space-free root reached through a symlink names the logical root =="
mkdir -p "$TMP/alt"; ln -s "$TMP/home/.claude/plugins" "$TMP/alt/plugins"
LG="$TMP/alt/plugins/cache/mk/${PN}/9.9.9"
ok "fixture: logical and real differ" "$(cd "$LG" && pwd -P)" "$MK/9.9.9"
I="$TMP/i6"; L="$I/.claude/settings.local.json"; mkfile "$L" "$R1" "$R2"; stamp "$LG" "$I"
ok "one rule per read-only entry on the logical root" "$(allow "$L" | sort | cksum)" "$(want "$LG" | sort | cksum)"
ok "the real-path pair is removed" "$(grep -c '^  removed ' "$TMP/out" | tr -d ' ')" 2
ok "no claude --bg / bypassPermissions in what init writes" "$(grep -cE 'claude --bg|bypassPermissions' "$L" | tr -d ' ')" 0

echo "== 7. neither python3 nor jq: warn, leave the pair, print the edit =="
I="$TMP/i7"; L="$I/.claude/settings.local.json"; mkfile "$L" "$R1" "$R2"; cp "$L" "$TMP/before"
stamp "$MK/9.9.9" "$I" "$STUB:$NOPJ"; rc=$?
ok "no python3 or jq on the fixture PATH" "$( (PATH="$NOPJ"; command -v python3 jq | grep -c .) )" 0
# Its intermittent 1 (task-055) was step 1e's SIGPIPE race; §17 pins it.
ok "stamp exits 0" "$rc" 0
ok "file byte-identical" "$(yn cmp -s "$TMP/before" "$L")" yes
ok "a warning names the missing tools" "$(grep -c 'needs python3 or jq' "$TMP/out" | tr -d ' ')" 1
ok "the edit names both pair rules to remove" "$(sed -n '/Remove from permissions.allow/,/Add to/p' "$TMP/out" | grep -cxF -e "          $R1" -e "          $R2" | tr -d ' ')" 2
ok "…and every exact rule to add" "$(sed -n '/Add to permissions.allow/,$p' "$TMP/out" | grep -cF "          Bash($MK/9.9.9/scripts/")" "$N_RO"
fi

SPD="$TMP/home/Library/Application Support/profile"; mkdir -p "$SPD"
ln -s "$TMP/home/.claude/plugins" "$SPD/plugins"
SP="$SPD/plugins/cache/mk/${PN}"
HAND1='Bash(git status)'; HAND2="Bash($MK/9.9.8/scripts/bundle-paths.sh)"
HAND3="Bash($TMP/home/.claude/plugins/cache/other/${PN}/*/scripts/*)"
mkdir -p "$TMP/home/.claude/plugins/cache/other/${PN}/9.9.2"
OLD_SP1="Bash($SP/*/scripts/*)"; OLD_SP2="Bash(bash $SP/*/scripts/*)"
OLD_MK2="Bash(bash $MK/*/scripts/*)"; OLD_V="$(rule 9.9.8 bundle-paths.sh)"; OLD_W="$(rule 9.9.8 commit-as.sh)"

if [ "$PY" = no ]; then echo "  SKIP  §8-§14 need python3 to read the fixture JSON"; else
echo "== 8. a whitespace root writes one exact-version rule per read-only script =="
ok "the fixture root holds a space and links to the cache" "$(cd "$SP/9.9.9" && pwd -P)" "$MK/9.9.9"
I="$TMP/i8"; git init -q "$I"; stamp "$SP/9.9.9" "$I"; rc=$?; L="$I/.claude/settings.local.json"
ok "stamp exits 0" "$rc" 0
ok "the file parses as JSON" "$(yn json "$L")" yes
ok "one rule per read-only entry, nothing else" "$(allow "$L" | sort | cksum)" \
  "$(printf '%s\n' "$RO" | while read -r n; do rule 9.9.9 "$n"; echo; done | sort | cksum)"
ok "…and the list has read-only entries to write" "$([ "$(printf '%s\n' "$RO" | grep -c .)" -gt 10 ] && echo yes)" yes
ok "merge-queue.sh gets the literal measured rule" "$(allow "$L" | grep -cxF "Bash($MK/9.9.9/scripts/merge-queue.sh *)")" 1
ok "no rule names the spaced path" "$(grep -cF "$SPD" "$L" | tr -d ' ')" 0
ok "no bash-prefixed twin and no wildcard version" "$(allow "$L" | grep -cE '^Bash\(bash |/\*/scripts/')" 0
ok "0 rules for any writing entry" "$(printf '%s\n' "$WR" | while read -r n; do allow "$L" | grep -F "/scripts/$n " ; done | grep -c .)" 0
for n in commit-as.sh reclaim-worktree.sh release-bump.sh; do
  ok "$n is classed writing and has no rule" "$(grep -c "^$n writing" "$LIST")/$(allow "$L" | grep -cF "/$n")" 1/0
done

echo "== 9. a second stamp is a no-op =="
cp "$L" "$TMP/before"; stamp "$SP/9.9.9" "$I"
ok "file byte-identical" "$(yn cmp -s "$TMP/before" "$L")" yes
ok "the stamp says keep" "$(grep -c 'keep  script allowlist' "$TMP/out" | tr -d ' ')" 1

echo "== 10. a re-stamp removes only the rules this writer wrote =="
I="$TMP/i10"; L="$I/.claude/settings.local.json"
mkfile "$L" "$HAND1" "$OLD_SP1" "$OLD_SP2" "$R1" "$OLD_MK2" "$OLD_V" "$HAND2" "$HAND3" "$OLD_W"
stamp "$SP/9.9.9" "$I"
for r in "$OLD_SP1" "$OLD_SP2" "$R1" "$OLD_MK2" "$OLD_V" "$OLD_W"; do
  ok "removed: ${r#"$TMP"}" "$(allow "$L" | grep -cxF -- "$r")" 0
done
for r in "$HAND1" "$HAND2" "$HAND3"; do
  ok "kept byte-identical: ${r#"$TMP"}" "$(grep -cF "\"$r\"" "$L" | tr -d ' ')" 1
done
ok "every read-only rule written" "$(allow "$L" | grep -cF "$MK/9.9.9/scripts/")" "$(printf '%s\n' "$RO" | grep -c .)"
ok "the stamp names each removal" "$(grep -c '^  removed ' "$TMP/out" | tr -d ' ')" 6

echo "== 11. a stamp from an older plugin root never replaces newer rules =="
I="$TMP/i11"; L="$I/.claude/settings.local.json"
mkfile "$L" "$(rule 9.10.0 merge-queue.sh)" "$OLD_SP1"; cp "$L" "$TMP/before"
stamp "$SP/9.9.9" "$I"
ok "9.10.0 is newer than 9.9.9: file byte-identical" "$(yn cmp -s "$TMP/before" "$L")" yes
mkfile "$L" "$(rule 9.10.0 commit-as.sh)" "$OLD_SP1"; cp "$L" "$TMP/before"
stamp "$SP/9.9.9" "$I"
ok "…a newer rule for any script name holds it too" "$(yn cmp -s "$TMP/before" "$L")" yes
ok "…and the stamp says why" "$(grep -c 'names a newer' "$TMP/out" | tr -d ' ')" 1

echo "== 12. neither python3 nor jq: skip with a warning =="
I="$TMP/i12"; L="$I/.claude/settings.local.json"; mkfile "$L" "$OLD_SP1" "$OLD_SP2"; cp "$L" "$TMP/before"
stamp "$SP/9.9.9" "$I" "$STUB:$NOPJ"
ok "no python3 or jq on the fixture PATH" "$( (PATH="$NOPJ"; command -v python3 jq | grep -c .) )" 0
ok "file byte-identical" "$(yn cmp -s "$TMP/before" "$L")" yes
ok "…and a warning names the missing tools" "$(grep -c 'needs python3 or jq' "$TMP/out" | tr -d ' ')" 1

echo "== 13. a bad list keeps the old rules and warns =="
cp "$LIST" "$TMP/list"
n13=0
for bad in missing empty unparseable "names a missing script"; do
  n13=$((n13+1)); cp "$TMP/list" "$LIST"
  case "$bad" in
    missing) rm "$LIST" ;;
    empty) : > "$LIST" ;;
    unparseable) printf 'bundle-paths.sh maybe\n' >> "$LIST" ;;
    *) printf 'gone.sh read-only\n' >> "$LIST" ;;
  esac
  I="$TMP/i13-$n13"; L="$I/.claude/settings.local.json"; mkfile "$L" "$OLD_SP1" "$OLD_SP2"; cp "$L" "$TMP/before"
  stamp "$SP/9.9.9" "$I"
  ok "list $bad: old rules kept, file byte-identical" "$(yn cmp -s "$TMP/before" "$L")" yes
  ok "list $bad: a warning is printed" "$(grep -c 'script-classes.txt is missing, empty' "$TMP/out" | tr -d ' ')" 1
done
cp "$TMP/list" "$LIST"

echo "== 14. a real path that needs quoting or holds a rule wildcard writes no rule and names it =="
n14=0
NL="$(printf '\nx')"; NL="${NL%x}"
for d in "sp ace" 'do$llar' "apo'strophe" 'amp&ersand' 'semi;colon' 'ha#sh' "$(printf 'ta\tb')" "new${NL}line" \
         'st*ar' 'qu?ery' 'br[ack]et'; do
  n14=$((n14+1)); R="$TMP/m$n14/$d/plugins/cache/mk/${PN}/9.9.9"; mkdir -p "${R%/*}"; cp -R "$MK/9.9.9" "$R"
  ln -s "$R" "$TMP/m$n14/Application Support"
  I="$TMP/i14-$n14"; mkdir -p "$I"; stamp "$TMP/m$n14/Application Support" "$I"
  ok "real path with ${d%%[[:space:]]*}…: no settings.local.json" "$(yn test -f "$I/.claude/settings.local.json")" no
  ok "real path with ${d%%[[:space:]]*}…: the warning names it" "$(grep -cF -- "\`${R%%"$NL"*}" "$TMP/out" | tr -d ' ')/$(grep -c 'holds whitespace, a shell metacharacter or a rule wildcard' "$TMP/out" | tr -d ' ')" 1/1
done

echo "== 15. a settings file that cannot be read is never replaced =="
for via in "python3" "jq only"; do
  if [ "$via" = "jq only" ] && ! (PATH="$STUB:$NOPY"; command -v jq >/dev/null 2>&1); then
    echo "  SKIP  no jq on this machine"; continue; fi
  I="$TMP/i15-${via% *}"; L="$I/.claude/settings.local.json"; mkfile "$L" "$OLD_SP1" "$HAND1"; cp "$L" "$TMP/before"
  chmod 000 "$L"
  if cat "$L" >/dev/null 2>&1; then chmod 644 "$L"; echo "  SKIP  a mode-000 file is readable here (root)"; continue; fi
  if [ "$via" = python3 ]; then stamp "$SP/9.9.9" "$I"; else stamp "$SP/9.9.9" "$I" "$STUB:$NOPY"; fi
  chmod 644 "$L"
  ok "unreadable, $via: file byte-identical" "$(yn cmp -s "$TMP/before" "$L")" yes
  ok "unreadable, $via: the stamp warns" "$(grep -c 'script allowlist not written: no safe edit' "$TMP/out" | tr -d ' ')" 1
done

echo "== 16. a rule under a gone root or version is removed; any other foreign rule is a note =="
GONE="/nonexistent-$$/.claude/plugins/cache/mk/${PN}/9.9.5"
OTH="$TMP/home/.claude/plugins/cache/other/${PN}"
SPG="$TMP/home/Library/Application Support/gone/plugins/cache/mk/${PN}"
U1="Bash($GONE/scripts/bundle-paths.sh *)"; U2="Bash(bash $GONE/scripts/bundle-paths.sh *)"
U3="Bash($OTH/9.9.1/scripts/bundle-paths.sh *)"; LIVE="Bash($OTH/9.9.2/scripts/bundle-paths.sh *)"
SPA="Bash($SPG/9.9.5/scripts/bundle-paths.sh *)"; SPW="Bash($SPG/*/scripts/*)"
QU="Bash(\"$OTH/9.9.1/scripts/bundle-paths.sh\" *)"; TI="Bash(~/.claude/plugins/cache/mk/${PN}/9.9.5/scripts/bundle-paths.sh *)"
HO="Bash(\$HOME/.claude/plugins/cache/mk/${PN}/9.9.5/scripts/bundle-paths.sh *)"; WL="Bash($OTH/*/scripts/bundle-paths.sh *)"
YO="Bash(/nonexistent-$$/.claude/plugins/cache/mk/${PN}-yolo/1.0.0/scripts/yolo-promote.sh *)"
I="$TMP/i16"; L="$I/.claude/settings.local.json"
mkfile "$L" "$U1" "$U2" "$U3" "$SPA" "$SPW" "$LIVE" "$QU" "$TI" "$HO" "$WL" "$YO" "$(rule 9.9.8 bundle-paths.sh)"
SR="$(allow "$L" | bash "$MK/9.9.9/scripts/script-rules.sh" "$MK/9.9.9")"
ok "script-rules.sh: gone = U1 U2 U3 spaced-absent spaced-wild" "$(printf '%s\n' "$SR" | grep -c '^gone	')" 5
ok "…gone carries its root/version path" "$(printf '%s\n' "$SR" | grep -cxF "$(printf 'gone\t%s\t%s' "$OTH/9.9.1" "$U3")")" 1
for r in "$QU" "$TI" "$HO" "$WL"; do
  ok "unowned, not gone: ${r#"$TMP"}" "$(printf '%s\n' "$SR" | awk -F'\t' -v r="$r" '$3 == r { print $1 }')" unowned
done
stamp "$MK/9.9.9" "$I"
NOTE='plugin rule(s) under %s/ match nothing: remove from permissions.allow in .claude/settings.local.json'
for r in "$U1" "$U2" "$U3" "$SPA" "$SPW"; do
  ok "removed, one line: ${r#"$TMP"}" "$(allow "$L" | grep -cxF -- "$r")/$(grep -cxF "  removed $r" "$TMP/out" | tr -d ' ')" 0/1
done
for r in "$LIVE" "$QU" "$TI" "$HO" "$WL" "$YO"; do ok "kept: ${r#"$TMP"}" "$(allow "$L" | grep -cxF -- "$r")" 1; done
ok "wild with a live version: a note" "$(grep -cxF "  note  1 $(printf "$NOTE" "$OTH/*")" "$TMP/out" | tr -d ' ')" 1
ok "own-prefix older version removed too" "$(allow "$L" | grep -cxF -- "$(rule 9.9.8 bundle-paths.sh)")/$(grep -c '^  removed ' "$TMP/out" | tr -d ' ')" 0/6
mkfile "$L" "$U3" "$WL" "$(rule 9.10.0 merge-queue.sh)"; stamp "$MK/9.9.9" "$I"
ok "beside a newer rule: note, keep, then the gone rule removed" \
  "$(grep -E -e '^  note  .*match nothing: remove' -e '^  keep  .*names a newer' -e '^  removed ' "$TMP/out" | awk '{ printf "%s,", $1 }')" "note,keep,removed,"
ok "…and the newer rule kept" "$(allow "$L" | grep -cxF -- "$(rule 9.10.0 merge-queue.sh)")/$(allow "$L" | grep -cxF -- "$U3")" 1/0
mkfile "$L" "$U3" "$WL"; cp "$LIST" "$TMP/list"; rm "$LIST"; stamp "$MK/9.9.9" "$I"; cp "$TMP/list" "$LIST"
ok "a missing list: the note prints and the gone rule is removed" "$(grep -c '^  note  .*match nothing: remove' "$TMP/out" | tr -d ' ')/$(grep -c 'script-classes.txt is missing' "$TMP/out" | tr -d ' ')/$(allow "$L" | grep -cxF -- "$U3")" 1/1/0
mkfile "$L" "$U3"; cp "$L" "$TMP/before"; stamp "$MK/9.9.9" "$I" "$STUB:$NOPJ"
ok "no python3 or jq: file byte-identical, the gone rule named for a by-hand removal" \
  "$(yn cmp -s "$TMP/before" "$L")/$(sed -n '/Remove from permissions.allow/,$p' "$TMP/out" | grep -cxF "          $U3" | tr -d ' ')" yes/1

echo "== 17. a script-rules.sh report far past a pipe buffer does not kill the stamp =="
# Cause of the intermittent `stamp exits 0 got 1` (task-055): 1e read the root line with an awk
# that exits at its first match, behind a printf of the whole report; under pipefail the printf's
# SIGPIPE (141 here, EPIPE and 1 on a CI runner) aborted the stamp whenever the report outran awk.
# The report must pass awk's read plus a 64 KB pipe (about 128 KB) while the allow list, one
# environment string inside the stamp, stays under Linux's 128 KB: a deep logical root makes the
# 61 wanted rules carry about 50 KB of it.
D17="$TMP/d17"; for s in 1 2 3; do D17="$D17/$(printf "s$s%0198d" 0)"; done
mkdir -p "$D17"; ln -s "$TMP/home/.claude/plugins" "$D17/plugins"; LG17="$D17/plugins/cache/mk/${PN}"
I="$TMP/i17"; L="$I/.claude/settings.local.json"; BIG=(); PAD="$(printf '%03300d' 0)"
for i in $(seq 1 28); do BIG+=("Bash($LG17/0.0.$i/scripts/s$PAD.sh *)"); done
mkfile "$L" "${BIG[@]}"; stamp "$LG17/9.9.9" "$I"; rc=$?
ok "stamp exits 0 over a report past 128 KB" "$rc" 0
ok "…removes every stale rule, one line each" "$(allow "$L" | grep -cF "$LG17/0.0." | tr -d ' ')/$(grep -c "^  removed Bash($LG17/0\.0\." "$TMP/out" | tr -d ' ')" 0/28
ok "…and writes every wanted rule on the deep root" "$(allow "$L" | grep -cF "Bash($LG17/9.9.9/scripts/" | tr -d ' ')" "$N_RO"
fi

echo
printf 'pass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
