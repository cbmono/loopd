#!/usr/bin/env bash
#
# update-plugin.test.sh — plugin/scripts/update-plugin.sh, the engine behind /<plugin>:update.
#
# A stubbed `claude` first on PATH logs every call and swaps in an "after" registry on a
# plugin update; CLAUDE_CONFIG_DIR is a temp dir, so the real registry is never read. Each
# fixture install carries an init-bundle.sh stub that logs its own path and arguments.
set -uo pipefail

TPL="$(cd "$(dirname "$0")/.." && pwd)"
. "$TPL/tests/tools/plugin-name.sh"
SCRIPT="$TPL/plugin/scripts/update-plugin.sh"
[ -f "$SCRIPT" ] || { echo "update-plugin.test: missing $SCRIPT" >&2; exit 2; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/update-plugin.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
BIN="$TMP/bin" CFG="$TMP/cfg" CALLS="$TMP/calls" BUNDLE="$TMP/bundle" AFTER="$TMP/after.json"
REG="$CFG/plugins/installed_plugins.json" CACHE="$CFG/plugins/cache/$PMK"
mkdir -p "$BIN" "$CFG/plugins" "$BUNDLE/sub"
echo '{}' > "$BUNDLE/instance.config.json"

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1))
       [ -z "${SHOW_OUT:-}" ] || printf '%s\n' "$OUT" | sed 's/^/    | /'; fi
}
has() { grep -qF -- "$1" <<<"$2" && echo yes || echo no; }

cat > "$BIN/claude" <<STUB
#!/usr/bin/env bash
printf 'claude %s\n' "\$*" >> "$CALLS"
case "\$1 \$2" in
  "plugin marketplace") [ -z "\${MKT_FAIL:-}" ] || { echo "marketplace unreachable"; exit 1; } ;;
  "plugin update") [ "\$3" != "\${FAIL_KEY:-}" ] || { echo "update of \$3 broke"; exit 1; }
                   [ ! -f "$AFTER" ] || cp "$AFTER" "$REG" ;;
esac
exit 0
STUB
chmod +x "$BIN/claude"

install_at() { # <plugin> <version> — a cache dir whose init-bundle.sh logs and exits $INIT_RC
  mkdir -p "$CACHE/$1/$2/scripts"
  printf '#!/usr/bin/env bash\nprintf "init %%s %%s\\n" "$0" "$*" >> "%s"\nprintf "root %%s\\n" "$CLAUDE_PLUGIN_ROOT" >> "%s"\nexit "${INIT_RC:-0}"\n' "$CALLS" "$CALLS" \
    > "$CACHE/$1/$2/scripts/init-bundle.sh"
}
install_at "$PN" 1.0.0; install_at "$PN" 1.0.1; install_at "$PN-yolo" 4.4.0
mkdir -p "$CACHE/$PN/2.0.0"   # recorded in a registry below, carries no init

registry() { # <file> <line>… — each line key|scope|version|installPath|projectPath
  local f="$1"; shift
  printf '%s\n' "$@" | awk -F'|' '
    { if (!($1 in seen)) { seen[$1] = 1; order[++n] = $1 }
      e = "      {\n        \"scope\": \"" $2 "\",\n"
      if ($5 != "") e = e "        \"projectPath\": \"" $5 "\",\n"
      e = e "        \"installPath\": \"" $4 "\",\n        \"version\": \"" $3 "\"\n      }"
      body[$1] = ($1 in body) ? body[$1] ",\n" e : e }
    END { print "{\n  \"version\": 2,\n  \"plugins\": {"
          for (i = 1; i <= n; i++) printf "    \"%s\": [\n%s\n    ]%s\n", order[i], body[order[i]], (i < n ? "," : "")
          print "  }\n}" }' > "$f"
}
U_OLD="$PN@$PMK|user|1.0.0|$CACHE/$PN/1.0.0|"
U_NEW="$PN@$PMK|user|1.0.1|$CACHE/$PN/1.0.1|"
Y="$PN-yolo@$PMK|user|4.4.0|$CACHE/$PN-yolo/4.4.0|"
P_HERE="$PN@$PMK|project|1.0.0|$CACHE/$PN/1.0.0|$BUNDLE"
P_WT1="$PN@$PMK|project|1.0.0|$CACHE/$PN/1.0.0|$TMP/wt1"
P_WT2="$PN-yolo@$PMK|project|4.4.0|$CACHE/$PN-yolo/4.4.0|$TMP/wt2"
L_WT3="$PN@$PMK|local|1.0.0|$CACHE/$PN/1.0.0|$TMP/wt3"
OTHER="lsp@elsewhere|user|1.0.0|$TMP/elsewhere|"

run() { # [dir] — runs the script there; OUT, RC, LOG
  : > "$CALLS"
  OUT="$(cd "${1:-$BUNDLE}" && PATH="$BIN:$PATH" CLAUDE_CONFIG_DIR="$CFG" \
         CLAUDE_PLUGIN_ROOT="$CACHE/$PN/1.0.0" bash "$SCRIPT" ${ARGS:-} 2>&1)"; RC=$?
  LOG="$(cat "$CALLS")"
}
last1() { printf '%s\n' "$OUT" | tail -1; }
RELOAD='Now run /reload-plugins'

echo "== update available =="
registry "$REG" "$U_OLD" "$Y" "$P_HERE" "$OTHER"; registry "$AFTER" "$U_NEW" "$Y" "$P_HERE" "$OTHER"
run
ok "exit 0"                                     "$RC" 0
ok "the marketplace update is the first call"   "$(sed -n 1p <<<"$LOG")" "claude plugin marketplace update $PMK"
ok "core updated at user scope"                 "$(has "claude plugin update $PN@$PMK -s user" "$LOG")" yes
ok "…and the companion"                         "$(has "claude plugin update $PN-yolo@$PMK -s user" "$LOG")" yes
ok "another marketplace's plugin is not touched" "$(has 'lsp@elsewhere' "$LOG")" no
ok "nothing is installed"                       "$(has 'plugin install' "$LOG")" no
ok "exactly two plugin updates"                 "$(grep -c '^claude plugin update' <<<"$LOG")" 2
ok "prints old → new"                           "$(has "$PN 1.0.0 → 1.0.1" "$OUT")" yes
ok "prints up to date for the unchanged one"    "$(has "$PN-yolo up to date" "$OUT")" yes
ok "the project-scope install is not listed by default" "$(has 'listed, not updated' "$OUT")" no
ok "no marketplace or init step line by default" "$(grep -c '^marketplace: \|^init: ' <<<"$OUT")" 0
ok "…and warned about, older than user scope"   "$(has "this bundle's project-scope $PN is 1.0.0, older than the user-scope 1.0.1" "$OUT")" yes
ok "init runs from the NEW user-scope version"  "$(grep '^init ' <<<"$LOG")" "init $CACHE/$PN/1.0.1/scripts/init-bundle.sh $BUNDLE"
ok "…never from CLAUDE_PLUGIN_ROOT"             "$(has "$CACHE/$PN/1.0.0/scripts" "$LOG")" no
ok "…and hands init the NEW root as CLAUDE_PLUGIN_ROOT" "$(grep '^root ' <<<"$LOG")" "root $CACHE/$PN/1.0.1"
ok "…with no flag"                              "$(grep -c -- '--spawn-grant\|--normalise-config\|--owner\|--email\|--repos-root\|--verbose' <<<"$LOG")" 0
ok "the last line is the reload, no restart line" "$(last1)" "$RELOAD"
ok "no summary line with no install elsewhere"  "$(has 'installs elsewhere' "$OUT")" no

echo "== installs elsewhere: silent by default, --verbose lists them =="
registry "$REG" "$U_OLD" "$P_HERE" "$P_WT1" "$P_WT2" "$L_WT3" "$Y"
registry "$AFTER" "$U_NEW" "$P_HERE" "$P_WT1" "$P_WT2" "$L_WT3" "$Y"
run
ok "exit 0"                                     "$RC" 0
ok "no install is listed by default"            "$(grep -c -- '— listed, not updated' <<<"$OUT")" 0
ok "…this bundle's is still warned about"       "$(has "this bundle's project-scope $PN is 1.0.0, older than the user-scope 1.0.1" "$OUT")" yes
ok "no elsewhere path is printed"               "$(has "$TMP/wt" "$OUT")" no
ARGS=--verbose run
ok "--verbose: exit 0"                          "$RC" 0
ok "--verbose lists all four"                   "$(grep -c -- '— listed, not updated' <<<"$OUT")" 4
ok "…the local one with its dir"                "$(has "$PN 1.0.0 (local scope, $TMP/wt3) — listed, not updated" "$OUT")" yes
ok "…and prints no summary"                     "$(has 'installs elsewhere' "$OUT")" no
ok "…warns only for this bundle"                "$(grep -c 'warn' <<<"$OUT")" 1
ok "--verbose hands init --verbose"             "$(grep '^init ' <<<"$LOG")" "init $CACHE/$PN/1.0.1/scripts/init-bundle.sh --verbose $BUNDLE"
WANT="marketplace: claude plugin marketplace update $PMK
$PN up to date
$PN-yolo up to date
$PN 1.0.0 (project scope, $BUNDLE) — listed, not updated
  warn  this bundle's project-scope $PN is 1.0.0, older than the user-scope 1.0.1 it is stamped from
$PN 1.0.0 (project scope, $TMP/wt1) — listed, not updated
$PN 1.0.0 (local scope, $TMP/wt3) — listed, not updated
$PN-yolo 4.4.0 (project scope, $TMP/wt2) — listed, not updated
init: $CACHE/$PN/1.0.1/scripts/init-bundle.sh $BUNDLE
$RELOAD"
ok "--verbose prints the full output, line for line" "$(diff <(printf '%s\n' "$WANT") <(printf '%s\n' "$OUT") >/dev/null && echo same || echo differs)" same
ARGS=--bogus run
ok "an unknown argument: exit 2"                "$RC" 2
ok "…and nothing ran"                           "$LOG" ""

echo "== already up to date =="
registry "$REG" "$U_OLD" "$Y"; rm -f "$AFTER"
run
ok "exit 0"                                     "$RC" 0
ok "core up to date"                            "$(has "$PN up to date" "$OUT")" yes
ok "init from the version installed"            "$(grep '^init ' <<<"$LOG")" "init $CACHE/$PN/1.0.0/scripts/init-bundle.sh $BUNDLE"
ok "no warning without a project install"       "$(has 'warn' "$OUT")" no
ok "reload line last"                           "$(last1)" "$RELOAD"

echo "== the marketplace update fails =="
MKT_FAIL=1 run
ok "exit non-zero"                              "$([ "$RC" -ne 0 ] && echo yes || echo no)" yes
ok "no plugin update ran"                       "$(grep -c '^claude plugin update' <<<"$LOG")" 0
ok "no init ran"                                "$(grep -c '^init ' <<<"$LOG")" 0
ok "the failure is relayed"                     "$(has 'marketplace unreachable' "$OUT")" yes

echo "== one plugin's update fails (D2) =="
registry "$REG" "$U_OLD" "$Y"; registry "$AFTER" "$U_NEW" "$Y"
FAIL_KEY="$PN-yolo@$PMK" run
ok "exit 1"                                     "$RC" 1
ok "the other plugin still updated"             "$(has "$PN 1.0.0 → 1.0.1" "$OUT")" yes
ok "the failure is named"                       "$(has "$PN-yolo update failed: update of $PN-yolo@$PMK broke" "$OUT")" yes
ok "init still ran, from the new version"       "$(grep '^init ' <<<"$LOG")" "init $CACHE/$PN/1.0.1/scripts/init-bundle.sh $BUNDLE"
ok "reload line last"                           "$(last1)" "$RELOAD"

echo "== outside a bundle =="
registry "$REG" "$U_OLD"; rm -f "$AFTER"
run "$BUNDLE/sub"
ok "exit 0"                                     "$RC" 0
ok "a subdirectory is outside: no init"         "$(grep -c '^init ' <<<"$LOG")" 0
ok "one skip line"                              "$(grep -c '^init: skipped' <<<"$OUT")" 1
ok "reload line last"                           "$(last1)" "$RELOAD"

echo "== no usable registry (D5) =="
rm -f "$REG"; run
ok "missing registry: exit 2"                   "$RC" 2
ok "…no init"                                   "$(grep -c '^init ' <<<"$LOG")" 0
ok "…reload line still last"                    "$(last1)" "$RELOAD"
echo 'not json at all' > "$REG"; run
ok "unparseable registry: exit 2"               "$RC" 2
ok "…no init"                                   "$(grep -c '^init ' <<<"$LOG")" 0
registry "$REG" "$PN@$PMK|user|2.0.0|$CACHE/$PN/2.0.0|"; run
ok "user entry with no init-bundle.sh: exit 2"  "$RC" 2
ok "…no init"                                   "$(grep -c '^init ' <<<"$LOG")" 0
ok "…and CLAUDE_PLUGIN_ROOT is not the fallback" "$(has "$CACHE/$PN/1.0.0" "$LOG")" no

echo "== init's own exit propagates =="
registry "$REG" "$U_OLD"
INIT_RC=3 run
ok "exit 3"                                     "$RC" 3
ok "reload line last"                           "$(last1)" "$RELOAD"

echo "== a routine update with the real init: at most 15 lines =="
REAL="$TMP/real"
cp -R "$TPL/plugin" "$CACHE/$PN/1.0.2"
CLAUDE_CONFIG_DIR="$CFG" bash "$CACHE/$PN/1.0.2/scripts/init-bundle.sh" "$REAL" --spawn-grant >/dev/null 2>&1 </dev/null
registry "$REG" "$U_OLD"; registry "$AFTER" "$PN@$PMK|user|1.0.2|$CACHE/$PN/1.0.2|"
run "$REAL"
ok "exit 0"                                     "$RC" 0
ok "at most 15 lines"                           "$([ "$(printf '%s\n' "$OUT" | wc -l)" -le 15 ] && echo yes || echo no)" yes
ok "the version line"                           "$(has "$PN 1.0.0 → 1.0.2" "$OUT")" yes
ok "init's one count line"                      "$(grep -c '^init: [0-9]* written, [0-9]* removed' <<<"$OUT")" 1
ok "no check heading, no keep line"             "$(grep -c '^── \|^  keep ' <<<"$OUT")" 0
ok "reload line last"                           "$(last1)" "$RELOAD"
INIT_OUT="$(CLAUDE_CONFIG_DIR="$CFG" bash "$CACHE/$PN/1.0.2/scripts/init-bundle.sh" "$REAL" 2>&1 </dev/null)"
ok "init alone on the stamped bundle: at most 15 lines" "$([ "$(printf '%s\n' "$INIT_OUT" | wc -l)" -le 15 ] && echo yes || echo no)" yes
ok "…with its count line"                       "$(grep -c '^init: [0-9]* written, [0-9]* removed' <<<"$INIT_OUT")" 1
INIT_OUT="$(CLAUDE_CONFIG_DIR="$CFG" bash "$CACHE/$PN/1.0.2/scripts/init-bundle.sh" --verbose "$REAL" 2>&1 </dev/null)"
ok "init --verbose: the full report, no count line" "$([ "$(grep -c '^── \|^  keep ' <<<"$INIT_OUT")" -gt 15 ] && ! grep -q '^init: [0-9]* written' <<<"$INIT_OUT" && echo yes || echo no)" yes
ARGS=--verbose run "$REAL"
ok "--verbose: the full report, well past 15"   "$([ "$(printf '%s\n' "$OUT" | wc -l)" -gt 15 ] && echo yes || echo no)" yes
ok "…with the check headings and keep lines"    "$([ "$(grep -c '^── \|^  keep ' <<<"$OUT")" -gt 15 ] && echo yes || echo no)" yes

echo "== two clones update: init commits the stamp, adopts upstream's .gitattributes, both push =="
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$TMP/gitconfig"
git config --global user.name tester; git config --global user.email tester@example.com; git config --global init.defaultBranch main
for v in 3.0.0 3.0.1; do cp -R "$TPL/plugin" "$CACHE/$PN/$v"; echo "$v" >"$CACHE/$PN/$v/VERSION"; done
SEED="$TMP/seed" RMT="$TMP/remote.git" OLD4='.loopd/log/*.md merge=union
.loopd/log.md merge=union
knowledge/log/*.md merge=union
knowledge/log.md merge=union'
git init -q --bare "$RMT"; mkdir -p "$SEED"; git init -q "$SEED"; echo '{ "group": "acme" }' >"$SEED/instance.config.json"
OUT="$(CLAUDE_CONFIG_DIR="$CFG" bash "$CACHE/$PN/3.0.0/scripts/init-bundle.sh" "$SEED" 2>&1 </dev/null)"; RC=$?
# The clone rows below failed intermittently (task-055) when this stamp died in step 1e's SIGPIPE
# race and left .gitignore unwritten for the next stamp to commit; init-script-allowlist §17 pins it.
SHOW_OUT=1; ok "the seed stamp exits 0" "$RC" 0
rm -f "$SEED/.gitattributes"; git -C "$SEED" add -A; git -C "$SEED" commit -qm seed; git -C "$SEED" push -q "$RMT" HEAD:main
git clone -q "$RMT" "$TMP/ca"; git clone -q "$RMT" "$TMP/cb"
printf '%s\n' "$OLD4" >"$TMP/cb/.gitattributes"
up() { registry "$REG" "$PN@$PMK|user|3.0.0|$CACHE/$PN/3.0.0|"; registry "$AFTER" "$PN@$PMK|user|${1:-3.0.1}|$CACHE/$PN/${1:-3.0.1}|"; run "$2"; }
up 3.0.1 "$TMP/ca"
ok "clone A: one stamp commit, not pushed"      "$(grep -c '^  commit  2 stamp file(s), not pushed$' <<<"$OUT")|$(git -C "$TMP/ca" log -1 --format='%an %s')" "1|project-manager chore: stamp $PN 3.0.1"
ok "…it carries .gitattributes and VERSION"     "$(git -C "$TMP/ca" show --name-only --format= HEAD | sort | tr '\n' ' ')" ".gitattributes .loopd/seed-base/VERSION "
ok "…the tree is clean"                         "$(git -C "$TMP/ca" status --porcelain)" ""
ok "…a created file opens with the append-only note" "$(head -1 "$TMP/ca/.gitattributes")" "# merge=union keeps every clone's lines; safe only for append-only files."
ok "clone A pushes"                             "$(bash "$TPL/plugin/scripts/push-commit.sh" "$TMP/ca" 2>&1; echo $?)" 0
up 3.0.1 "$TMP/cb"
ok "clone B adopts the upstream's file over its older lines" "$(cmp -s "$TMP/ca/.gitattributes" "$TMP/cb/.gitattributes" && echo same)|$(grep -c '^  commit  2 stamp file(s)' <<<"$OUT")" "same|1"
ok "…and its push-commit.sh exits 0, not 4"     "$(bash "$TPL/plugin/scripts/push-commit.sh" "$TMP/cb" 2>&1; echo $?)" 0
ok "…level with the remote"                     "$(git -C "$TMP/cb" rev-list --count '@{u}...HEAD')" 0
h="$(git -C "$TMP/cb" rev-parse HEAD)"; up 3.0.1 "$TMP/cb"
ok "a re-run that writes nothing commits nothing" "$(git -C "$TMP/cb" rev-parse HEAD)|$(grep -c 'committed\|  commit ' <<<"$OUT")" "$h|0"
grep -vxF '/.loopd/.tick-lock.claim' "$TMP/cb/.gitignore" >"$TMP/gi" && cp "$TMP/gi" "$TMP/cb/.gitignore"; echo mine >>"$TMP/cb/CLAUDE.md"
echo 0 >"$TMP/cb/.loopd/seed-base/VERSION"; git -C "$TMP/cb" commit -qm "test: an older stamp" -- .loopd/seed-base/VERSION
h="$(git -C "$TMP/cb" rev-parse HEAD)"; up 3.0.1 "$TMP/cb"
ok "a path the human had dirty before is refused, by name" "$(grep -c '^  not committed: .gitignore (dirty before the stamp)$' <<<"$OUT")|$(git -C "$TMP/cb" show --name-only --format= HEAD | tr '\n' ' ')" "1|.loopd/seed-base/VERSION "
ok "…a dirty file the stamp did not touch is left alone" "$(git -C "$TMP/cb" status --porcelain -- CLAUDE.md .gitignore | tr '\n' ' ')" " M .gitignore  M CLAUDE.md "
h="$(git -C "$TMP/cb" rev-parse HEAD)"; registry "$REG" "$PN@$PMK|user|3.0.0|$CACHE/$PN/3.0.0|"; registry "$AFTER" "$PN@$PMK|user|3.0.0|$CACHE/$PN/3.0.0|"; run "$TMP/cb"
ok "an older plugin never commits its VERSION"  "$(grep -c "^  not committed: .loopd/seed-base/ — VERSION 3.0.0 is older than HEAD's 3.0.1$" <<<"$OUT")|$(git -C "$TMP/cb" rev-parse HEAD)" "1|$h"
git -C "$TMP/cb" checkout -q -- .loopd/seed-base .gitignore CLAUDE.md
echo 0 >"$TMP/cb/.loopd/seed-base/VERSION"; git -C "$TMP/cb" commit -qm "test: an older stamp" -- .loopd/seed-base/VERSION
h="$(git -C "$TMP/cb" rev-parse HEAD)"; git -C "$TMP/cb" checkout -q --detach; up 3.0.1 "$TMP/cb"
ok "a detached HEAD: one not-committed line, exit 0" "$RC|$(grep -c '^  not committed: 1 stamp file(s), HEAD is detached$' <<<"$OUT")|$(git -C "$TMP/cb" rev-parse HEAD)" "0|1|$h"
git -C "$TMP/cb" checkout -q main; mkdir "$TMP/cb/.git/rebase-merge"; up 3.0.1 "$TMP/cb"
ok "a rebase in progress: not committed, exit 0" "$RC|$(grep -c '^  not committed: 1 stamp file(s), a rebase is in progress$' <<<"$OUT")|$(git -C "$TMP/cb" rev-parse HEAD)" "0|1|$h"
rmdir "$TMP/cb/.git/rebase-merge"; bash "$TPL/plugin/scripts/tick-lock.sh" acquire --instance "$TMP/cb" >/dev/null 2>&1
OWED="$(git -C "$TMP/cb" rev-parse --path-format=absolute --git-path loopd-stamp-owed)"; up 3.0.1 "$TMP/cb"
ok "a live tick: not committed, owed to its close" "$RC|$(grep -c '^  not committed: 1 stamp file(s), a tick is running; its close commits them$' <<<"$OUT")|$(git -C "$TMP/cb" rev-parse HEAD)|$(cat "$OWED")" "0|1|$h|.loopd/seed-base/VERSION"
U="$TMP/unborn"; mkdir -p "$U"; git init -q "$U"; echo '{}' >"$U/instance.config.json"
up 3.0.1 "$U"
ok "an unborn HEAD: not committed, nothing staged" "$RC|$(grep -c '^  not committed: [0-9]* stamp file(s), no commit yet$' <<<"$OUT")|$(git -C "$U" diff --cached --name-only | wc -l | tr -d ' ')" "0|1|0"

echo
echo "update-plugin.test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
