#!/usr/bin/env bash
#
# yolo-promote.test.sh — the loop's promotion of a yolo-clean draft: core's promote-permit.sh,
# yolo-clean.sh and yolo-promote-path.sh, the companion's plugin-yolo/scripts/yolo-promote.sh,
# commit-as.sh's two guards (an added `ready`, an `autonomy:` change), deny-destructive.sh's
# `yolo_promote` rule, build-awaiting.sh's promote row, and the allow rule: init-bundle.sh
# --yolo-grant, the carry of an older grant (yolo-promote-rules.sh) and welcome.sh check's row.
# Both directions for each.
#
# The plugins are COPIED into a fixture cache tree with a registry, so resolve-autonomy.sh reads
# them as installed; verified-facts.sh's network read is stubbed by $VF in the copied core.
# ok() compares actual to expected, in that argument order.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO/tests/tools/plugin-name.sh"
. "$REPO/plugin/scripts/bundle-paths.sh"
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not installed (the hook requires it)"; exit 0; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/yolopromote.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$2" <<<"$1" && echo yes || echo no; }

# ------------------------------------------------------------------------------ the fixture
CACHE="$TMP/cfg/plugins/cache/$PMK"
CORE="$CACHE/$PN/9.9.9"; CO="$CACHE/loopd-yolo/9.9.9"
mkdir -p "$CORE" "$CO" "$TMP/cfg/plugins"
cp -R "$REPO/plugin/." "$CORE/"; cp -R "$REPO/plugin-yolo/." "$CO/"
mv "$CORE/scripts/verified-facts.sh" "$CORE/scripts/verified-facts.real.sh"
cat > "$CORE/scripts/verified-facts.sh" <<'EOF'
#!/usr/bin/env bash
case " $* " in *" --presence "*) exec bash "$(dirname "$0")/verified-facts.real.sh" "$@" ;; esac
echo "${VF:-verified}"; [ "${VF:-verified}" = verified ]
EOF
# The registry records a profile spelling WITH A SPACE that symlinks to the real cache, as a
# profile install does (docs/spikes/yolo-unknowns.md §3).
mkdir -p "$TMP/Profile Dir"; ln -s "$TMP/cfg/plugins" "$TMP/Profile Dir/plugins"
SP="$TMP/Profile Dir/plugins/cache/$PMK"
registry() { # <companion installPath, or empty for none>
  { printf '{\n  "version": 2,\n  "plugins": {\n    "%s@%s": [\n      { "scope": "user",\n        "installPath": "%s" }\n    ]' "$PN" "$PMK" "$SP/$PN/9.9.9"
    [ -z "$1" ] || printf ',\n    "loopd-yolo@%s": [\n      { "scope": "user",\n        "installPath": "%s" }\n    ]' "$PMK" "$1"
    printf '\n  }\n}\n'; } > "$TMP/cfg/plugins/installed_plugins.json"
}
registry "$SP/loopd-yolo/9.9.9"
export CLAUDE_CONFIG_DIR="$TMP/cfg"
S="$CORE/scripts"; YP="$CO/scripts/yolo-promote.sh"

RAN='"2026-12-01T10:00:00Z · advisor: approach critique — no concerns"'
bundle() { # <dir> [autonomy] — a committed yolo bundle holding one yolo-clean build draft
  local d="$1"
  rm -rf "$d"; mkdir -p "$d/projects/demo/tasks" "$d/$AB_DIR"
  printf '{ "org": "demo" }\n' > "$d/instance.config.json"; printf '# SCHEMA\n' > "$d/$AB_SCHEMA"
  printf -- '---\ntype: Project\ntitle: "Demo"\nkind: build\nautonomy: %s\ntarget_repo: o/r\nstatus: active\n---\n' "${2:-yolo}" \
    > "$d/projects/demo/project.md"
  { printf -- '---\ntype: Task\ntitle: "Yolo draft"\nkind: build\ntarget_repo: o/r\nstatus: draft\n'
    printf 'acceptance_criteria: [ "x" ]\nopen_questions: [ ]\nadvisor_notes: [ %s ]\n---\n\n# Context\n' "$RAN"
    printf '\n## Verified facts (as of o/r@%s)\n\n- a.sh · exists\n' "$(printf 'a%.0s' $(seq 40))"
    printf '\n# Notes\n\n* 2026-12-01T09:00:00Z refine: drafted · trigger: none\n'; } > "$d/projects/demo/tasks/task-001-a.md"
  printf -- '---\ntype: Design\ninputs_hash: %s\n---\n' "$(bash "$S/design-inputs.sh" "$d/projects/demo")" > "$d/projects/demo/design.md"
  git -C "$d" init -q; git -C "$d" config user.name tester; git -C "$d" config user.email t@example.com
  git -C "$d" add -A; git -C "$d" commit -qm init
}
B="$TMP/b"; T=projects/demo/tasks/task-001-a.md
permit() { (cd "$B" && bash "$S/promote-permit.sh" --bundle "$B" --role "${ROLE:-project-manager}" "$T" 2>&1); }
prc() { permit >/dev/null; echo $?; }

echo "== promote-permit.sh: a yolo-clean draft is permitted, and every missing condition refuses =="
bundle "$B"
ok "a yolo-clean draft on a yolo project with promotes: yolo -> 0" "$(prc)" 0
ok "yolo-clean.sh clears it"                     "$(bash "$S/yolo-clean.sh" "$B/$T" >/dev/null; echo $?)" 0
ok "any role but project-manager -> 1"           "$(ROLE=software-engineer prc)" 1
grep -v '^promotes: yolo$' "$CO/companion/AUTONOMY.md" > "$TMP/a.md"; cp "$CO/companion/AUTONOMY.md" "$TMP/a.keep"; cp "$TMP/a.md" "$CO/companion/AUTONOMY.md"
ok "AUTONOMY.md without promotes: yolo -> 1"     "$(prc)" 1
ok "…naming the line"                            "$(has "$(permit)" 'promotes: yolo')" yes
cp "$TMP/a.keep" "$CO/companion/AUTONOMY.md"
registry ""
ok "no companion installed -> 1"                 "$(prc)" 1
registry "$SP/loopd-yolo/9.9.9"
mv "$YP" "$TMP/yp.keep"
ok "a companion that ships no yolo-promote.sh -> 1" "$(prc)" 1
mv "$TMP/yp.keep" "$YP"
cp "$CO/companion/AUTONOMY.md" "$B/AUTONOMY.md"
ok "a bundle-root AUTONOMY.md (no script ships with it) -> 1" "$(prc)" 1
rm -f "$B/AUTONOMY.md"
printf '{ "org": "demo", "yoloKeepGuards": ["gate"] }\n' > "$B/instance.config.json"; git -C "$B" commit -qam guards
ok "yoloKeepGuards lists gate -> 1"              "$(prc)" 1
printf '{ "org": "demo", "yoloKeepGuards": ["spend"] }\n' > "$B/instance.config.json"; git -C "$B" commit -qam guards2
ok "…another class only -> 0"                    "$(prc)" 0
bundle "$B" gated
ok "a gated project -> 1"                        "$(prc)" 1
bundle "$B"; sed -i.bak 's/^autonomy: yolo$/autonomy: gated/' "$B/projects/demo/project.md"; git -C "$B" commit -qam gated; mv "$B/projects/demo/project.md.bak" "$B/projects/demo/project.md"
ok "yolo only in the working tree, gated at HEAD -> 1" "$(prc)" 1
bundle "$B"; printf '{ "ownerGithubUser": "example-user-008" }\n' > "$B/instance.config.local.json"
sed -i.bak 's/^kind: build$/kind: build\nowner: example-user-007/' "$B/$T"; rm -f "$B/$T.bak"; git -C "$B" commit -qam owner
ok "a draft another human owns (task-owner.sh) -> 1" "$(prc)" 1
printf '{ "ownerGithubUser": "example-user-007" }\n' > "$B/instance.config.local.json"
ok "…and one this clone owns -> 0"               "$(prc)" 0
bundle "$B"; sed -i.bak 's/^advisor_notes: .*/advisor_notes: [ ]/' "$B/$T"; rm -f "$B/$T.bak"; git -C "$B" commit -qam nocrit
ok "no ran critique receipt (not yolo-clean) -> 1" "$(prc)" 1
ok "…named by yolo-clean.sh"                     "$(has "$(permit)" 'not yolo-clean: no ran critique receipt')" yes
bundle "$B"; cp "$B/$T" "$TMP/t.keep"; git -C "$B" rm -q "$T"; git -C "$B" commit -qm rm; mkdir -p "$B/${T%/*}"
sed 's/^kind: build$/kind: build\nimported: review-causes/' "$TMP/t.keep" > "$B/$T"; git -C "$B" add "$T"; git -C "$B" commit -qm imp
ok "an imported: draft (review-propose.sh's, D14) -> 1" "$(prc)" 1
ok "…and yolo-clean.sh refuses it by name"       "$(has "$(bash "$S/yolo-clean.sh" "$B/$T")" 'not yolo-clean: imported: review-causes')" yes
sed -i.bak '/^imported: /d' "$B/$T"; rm -f "$B/$T.bak"; git -C "$B" commit -qam unmark
ok "…the line removed in a later commit -> still 1" "$(prc)" 1
ok "…named from its history"                     "$(has "$(permit)" 'its history carries `imported: review-causes`')" yes
git -C "$B" config color.ui always
ok "…with color.ui=always -> still named from its history" "$(has "$(permit)" 'its history carries `imported: review-causes`')" yes
git -C "$B" config --unset color.ui; printf '*.md -diff\n' > "$B/.gitattributes"; git -C "$B" add .gitattributes; git -C "$B" commit -qm attr
ok "…with a *.md -diff attribute -> still named from its history" "$(has "$(permit)" 'its history carries `imported: review-causes`')" yes
git -C "$B" rm -q .gitattributes; git -C "$B" commit -qm noattr
git -C "$B" rm -q "$T"; git -C "$B" commit -qm rm2; mkdir -p "$B/${T%/*}"; cp "$TMP/t.keep" "$B/$T"; git -C "$B" add "$T"; git -C "$B" commit -qm readd
ok "…deleted and re-added without it -> refused for its history" "$(has "$(permit)" 'its history carries `imported: review-causes`')" yes
git -C "$B" mv "$T" projects/demo/tasks/task-002-b.md; git -C "$B" commit -qm mv
ok "…renamed -> refused for its history"         "$(has "$(cd "$B" && bash "$S/promote-permit.sh" --bundle "$B" --role project-manager projects/demo/tasks/task-002-b.md 2>&1)" 'its history carries `imported: review-causes`')" yes
bundle "$B"; mkdir -p "$B/.loopd/review-ledger"
printf 'fp-other\t2026-12-01T09:00:00Z\tcheck\tprojects/demo/tasks/task-009-z.md\n' > "$B/.loopd/review-ledger/proposed.txt"
git -C "$B" add .loopd; git -C "$B" commit -qm ledger
ok "proposed.txt naming another draft -> 0"      "$(prc)" 0
printf 'fp-this\t2026-12-01T09:00:00Z\tcheck\t%s\n' "$T" >> "$B/.loopd/review-ledger/proposed.txt"
ok "…naming this draft, uncommitted -> still 0 (HEAD is the record)" "$(prc)" 0
git -C "$B" commit -qam ledger2
ok "a proposed draft first committed without imported: (refined before the close) -> 1" "$(prc)" 1
ok "…named from proposed.txt at HEAD"            "$(has "$(permit)" 'proposed.txt records it as review-propose.sh'"'"'s draft (cluster fp-this)')" yes
sed -i.bak '/fp-this/d' "$B/.loopd/review-ledger/proposed.txt"; rm -f "$B/.loopd/review-ledger/proposed.txt.bak"; git -C "$B" commit -qam unledger
ok "…its row deleted in a later commit -> still named from the ledger's history" "$(has "$(permit)" '(cluster fp-this)')" yes
git -C "$B" mv "$T" projects/demo/tasks/task-003-c.md; git -C "$B" commit -qm mv3
ok "…renamed -> still named, by any path it has had" "$(has "$(cd "$B" && bash "$S/promote-permit.sh" --bundle "$B" --role project-manager projects/demo/tasks/task-003-c.md 2>&1)" '(cluster fp-this)')" yes
bundle "$B"; U=projects/demo/tasks/task-001-é.md; git -C "$B" mv "$T" "$U"; git -C "$B" commit -qm mvu; mkdir -p "$B/.loopd/review-ledger"
printf 'fp-u\t2026-12-01T09:00:00Z\tcheck\t%s\n' "$U" > "$B/.loopd/review-ledger/proposed.txt"; git -C "$B" add .loopd; git -C "$B" commit -qm ledgeru
git -C "$B" mv "$U" projects/demo/tasks/task-004-d.md; git -C "$B" commit -qm mvd
ok "…a ledger row naming a non-ASCII path, renamed to ASCII -> still named (no quoted path)" "$(has "$(cd "$B" && bash "$S/promote-permit.sh" --bundle "$B" --role project-manager projects/demo/tasks/task-004-d.md 2>&1)" '(cluster fp-u)')" yes
bundle "$B"; sed -i.bak 's/^open_questions: .*/open_questions: [ "Q1: which?" ]/' "$B/$T"; rm -f "$B/$T.bak"; git -C "$B" commit -qam q
ok "an open question -> 1"                       "$(prc)" 1
bundle "$B"; sed -i.bak 's/^status: draft$/status: draft\nimported: upstream/' "$B/$T"; rm -f "$B/$T.bak"; git -C "$B" commit -qam imp
ok "yolo-clean.sh refuses imported: upstream (upstream-import.sh's) -> 1" "$(bash "$S/yolo-clean.sh" "$B/$T")|$?" "not yolo-clean: imported: upstream, so the owner promotes it|1"
sed -i.bak '/^imported: upstream$/d' "$B/$T"; rm -f "$B/$T.bak"; git -C "$B" commit -qam unimp
git -C "$B" mv "$T" projects/demo/tasks/task-009-renamed.md; git -C "$B" commit -qm mv
ok "…dropped, then renamed -> promote-permit.sh refuses it for its history" "$(cd "$B" && bash "$S/promote-permit.sh" --bundle "$B" --role project-manager projects/demo/tasks/task-009-renamed.md 2>&1)|$?" "task-009-renamed: its history carries \`imported: upstream\`, so the owner promotes it|1"
bundle "$B"; sed -i.bak 's/^status: draft$/status: blocked/' "$B/$T"; rm -f "$B/$T.bak"; git -C "$B" commit -qam blk
ok "status at HEAD is not draft -> 1"            "$(prc)" 1
bundle "$B"
ok "stale Verified facts -> 1 (the permit checks them)" "$(VF=stale prc)" 1
sed -i.bak 's/^open_questions: .*/open_questions: [ "Q1: which?" ]/' "$B/$T"; rm -f "$B/$T.bak"; git -C "$B" add "$T"; git -C "$B" show HEAD:"$T" > "$B/$T"
ok "an open question staged, a clean working tree -> 1 (it reads the index)" "$(prc)" 1
git -C "$B" reset -q -- "$T"
ok "…unstaged again -> 0"                        "$(prc)" 0
mv "$S/yolo-clean.sh" "$TMP/yc.keep"
ok "a core missing yolo-clean.sh -> 1"           "$(prc)" 1
mv "$TMP/yc.keep" "$S/yolo-clean.sh"

echo "== yolo-promote-path.sh: the pwd -P spelling, never the registry's =="
LOC="$(bash "$S/yolo-promote-path.sh" --bundle "$B")"
ok "it prints the companion script on the space-free real path" "$(sed -n 1p <<<"$LOC")" "$YP"
ok "…and core's root on that spelling"           "$(sed -n 2p <<<"$LOC")" "$CORE"
cp "$CO/companion/AUTONOMY.md" "$B/AUTONOMY.md"
ok "a bundle-root AUTONOMY.md -> exit 1"         "$(bash "$S/yolo-promote-path.sh" --bundle "$B" >/dev/null; echo $?)" 1
rm -f "$B/AUTONOMY.md"

echo "== yolo-promote.sh: promotes through the permit, stamps without by <login> =="
bundle "$B"
out="$(cd "$B" && bash "$YP" --core "$CORE" "$T" 2>&1)"; rc=$?
ok "a yolo-clean draft is promoted -> 0"         "$rc" 0
ok "…status: ready is committed"                 "$(git -C "$B" show HEAD:"$T" | grep -c '^status: ready$')" 1
ok "…as project-manager"                         "$(git -C "$B" log -1 --format=%an)" project-manager
ok "…with a promoted stamp and no by <login>"    "$(grep -cE '^\* promoted [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z · yolo-promote\.sh$' "$B/$T")" 1
ok "…the stamp sits in # Notes after the refine line" "$(tail -n1 "$B/$T" | cut -c1-11)" "* promoted "
ok "…and the tree is clean"                      "$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" 0
promote_rc() { (cd "$B" && bash "${2:-$YP}" --core "${1:-$CORE}" "$T" >/dev/null 2>&1); echo $?; }
bundle "$B"
ok "a missing core -> 1, nothing written"        "$(promote_rc "$TMP/nowhere")|$(grep -c '^status: draft$' "$B/$T")" "1|1"
mkdir -p "$B/local/scripts" "$B/local/companion"; cp "$YP" "$B/local/scripts/"; cp "$CO/companion/AUTONOMY.md" "$B/local/companion/"
ok "a bundle-local copy -> 1, nothing written"   "$(promote_rc "$CORE" "$B/local/scripts/yolo-promote.sh")|$(grep -c '^status: draft$' "$B/$T")" "1|1"
rm -rf "$B/local"
mv "$YP" "$TMP/yp.keep"
ok "a missing script: the tick has nothing to run" "$(bash "$S/yolo-promote-path.sh" --bundle "$B" >/dev/null; echo $?)" 1
mv "$TMP/yp.keep" "$YP"
ok "stale Verified facts -> 1, nothing written"  "$(VF=stale promote_rc)|$(grep -c '^status: draft$' "$B/$T")" "1|1"
bundle "$B" gated
ok "a gated project -> 1, nothing written"       "$(promote_rc)|$(grep -c '^status: draft$' "$B/$T")|$(git -C "$B" status --porcelain | wc -l | tr -d ' ')" "1|1|0"

echo "== commit-as.sh: an added ready from an agent role only where the permit says so =="
CA="$S/commit-as.sh"
PROMOTED='* promoted 2026-12-10T20:00:00Z · yolo-promote.sh'
bundle "$B"; sed -i.bak 's/^status: draft$/status: ready/' "$B/$T"; rm -f "$B/$T.bak"
ok "project-manager, status: ready with no promoted note -> 3" "$(cd "$B" && bash "$CA" project-manager m --stage -- "$T" >/dev/null 2>&1; echo $?)" 3
printf '%s\n' "$PROMOTED" >> "$B/$T"; printf 'x\n' >> "$B/$T"
ok "…with the note and another added line -> 3"  "$(cd "$B" && bash "$CA" project-manager m --stage -- "$T" >/dev/null 2>&1; echo $?)" 3
sed -i.bak '$d' "$B/$T"; rm -f "$B/$T.bak"
ok "project-manager, a permitted yolo-clean draft -> committed" "$(cd "$B" && bash "$CA" project-manager m --stage -- "$T" >/dev/null 2>&1; echo $?)" 0
bundle "$B" gated; sed -i.bak 's/^status: draft$/status: ready/' "$B/$T"; rm -f "$B/$T.bak"
ok "project-manager on a gated project -> 3"     "$(cd "$B" && bash "$CA" project-manager m --stage -- "$T" >/dev/null 2>&1; echo $?)" 3
ok "…naming the permit's reason"                 "$(has "$(cd "$B" && bash "$CA" project-manager m --stage -- "$T" 2>&1)" 'promote-permit.sh: task-001-a: its project is `gated`')" yes
ok "…and human commits it"                       "$(cd "$B" && bash "$CA" human m --stage -- "$T" >/dev/null 2>&1; echo $?)" 0
bundle "$B"; sed -i.bak 's/^status: draft$/status: ready/' "$B/$T"; rm -f "$B/$T.bak"
ok "software-engineer, even on a clean yolo draft -> 3" "$(cd "$B" && bash "$CA" software-engineer m --stage -- "$T" >/dev/null 2>&1; echo $?)" 3
git -C "$B" add "$T"
ok "project-manager --all-staged from a project subdirectory -> 3" "$(cd "$B/projects/demo" && bash "$CA" project-manager m --all-staged >/dev/null 2>&1; echo $?)|$(git -C "$B" show HEAD:"$T" | grep -c '^status: ready$')" "3|0"
printf '%s\n' "$PROMOTED" >> "$B/$T"; git -C "$B" add "$T"
mv "$S/promote-permit.sh" "$TMP/pp.keep"; printf '#!/usr/bin/env bash\nexit 1\n' > "$S/promote-permit.sh"
ok "a permit refusing with no output -> 3"       "$(cd "$B" && bash "$CA" project-manager m --stage -- "$T" >/dev/null 2>&1; echo $?)" 3
mv "$TMP/pp.keep" "$S/promote-permit.sh"; git -C "$B" reset -q
bundle "$B"; sed -i.bak 's/^status: draft$/status: ready/' "$B/$T"; rm -f "$B/$T.bak"; printf '%s\n' "$PROMOTED" >> "$B/$T"
ok "software-engineer passing -a to git commit -> 3, not committed" "$(echo a >> "$B/$AB_SCHEMA"; cd "$B" && bash "$CA" software-engineer m -a --stage -- "$B/$AB_SCHEMA" >/dev/null 2>&1; echo $?)|$(git -C "$B" show HEAD:"$T" | grep -c '^status: ready$')" "3|0"
ok "…or the task as a path before -- -> 3, not committed" "$(echo b >> "$B/$AB_SCHEMA"; cd "$B" && bash "$CA" software-engineer m "$T" --stage -- "$B/$AB_SCHEMA" >/dev/null 2>&1; echo $?)|$(git -C "$B" show HEAD:"$T" | grep -c '^status: ready$')" "3|0"
ok "…but -q and --allow-empty still commit"      "$(cd "$B" && bash "$CA" software-engineer m -q --allow-empty --all-staged >/dev/null 2>&1; echo $?)" 0
printf '++ x\n' >> "$B/$T"
ok "project-manager, the promotion plus a '++ x' line -> 3" "$(cd "$B" && bash "$CA" project-manager m --stage -- "$T" >/dev/null 2>&1; echo $?)" 3
git -C "$B" reset -q; bundle "$B"; printf -- '-- x\n' >> "$B/$T"; git -C "$B" commit -qam dashes
sed -i.bak -e 's/^status: draft$/status: ready/' -e '/^-- x$/d' "$B/$T"; rm -f "$B/$T.bak"; printf '%s\n' "$PROMOTED" >> "$B/$T"
ok "…or minus a '-- x' line -> 3"               "$(cd "$B" && bash "$CA" project-manager m --stage -- "$T" >/dev/null 2>&1; echo $?)" 3
git -C "$B" reset -q

echo "== commit-as.sh: autonomy: is a human-only write =="
P=projects/demo/project.md
bundle "$B" gated; sed -i.bak 's/^autonomy: gated$/autonomy: yolo/' "$B/$P"; rm -f "$B/$P.bak"
ok "project-manager raising gated to yolo -> 3"  "$(cd "$B" && bash "$CA" project-manager m --stage -- "$P" >/dev/null 2>&1; echo $?)" 3
git -C "$B" add "$P"
ok "…--all-staged from a project subdirectory -> 3, not committed" "$(cd "$B/projects/demo" && bash "$CA" project-manager m --all-staged >/dev/null 2>&1; echo $?)|$(git -C "$B" show HEAD:"$P" | grep -c '^autonomy: gated$')" "3|1"
git -C "$B" reset -q
ok "…and human -> 0"                             "$(cd "$B" && bash "$CA" human m --stage -- "$P" >/dev/null 2>&1; echo $?)" 0
sed -i.bak 's/^autonomy: yolo$/autonomy: gated/' "$B/$P"; rm -f "$B/$P.bak"
ok "project-manager lowering yolo to gated -> 3" "$(cd "$B" && bash "$CA" project-manager m --stage -- "$P" >/dev/null 2>&1; echo $?)" 3
bundle "$B"; sed -i.bak 's/^title: "Demo"$/title: "Demo 2"/' "$B/$P"; rm -f "$B/$P.bak"
ok "project-manager editing another line -> 0"   "$(cd "$B" && bash "$CA" project-manager m --stage -- "$P" >/dev/null 2>&1; echo $?)" 0
mkdir -p "$B/projects/new"; printf -- '---\ntype: Project\ntitle: "N"\nautonomy: yolo\n---\n' > "$B/projects/new/project.md"
ok "project-manager adding a yolo project -> 3"  "$(cd "$B" && bash "$CA" project-manager m --stage -- projects/new/project.md >/dev/null 2>&1; echo $?)" 3
printf -- '---\ntype: Project\ntitle: "N"\nautonomy: gated\n---\n' > "$B/projects/new/project.md"
ok "…a gated one -> 0"                           "$(cd "$B" && bash "$CA" project-manager m --stage -- projects/new/project.md >/dev/null 2>&1; echo $?)" 0
mkdir -p "$B/projects/owed"; printf -- '---\ntype: Project\ntitle: "O"\n---\n' > "$B/projects/owed/project.md"
ok "the scaffold: project-manager adding one with no autonomy: -> 0" "$(cd "$B" && bash "$CA" project-manager m --stage -- projects/owed/project.md >/dev/null 2>&1; echo $?)" 0
printf -- '---\ntype: Project\ntitle: "O"\nautonomy: yolo\n---\n' > "$B/projects/owed/project.md"
ok "…its owed autonomy: yolo from project-manager -> 3" "$(cd "$B" && bash "$CA" project-manager m --stage -- projects/owed/project.md >/dev/null 2>&1; echo $?)" 3
ok "…and from human -> 0"                        "$(cd "$B" && bash "$CA" human m --stage -- projects/owed/project.md >/dev/null 2>&1; echo $?)" 0
bundle "$B" gated; printf -- '--- \ntype: Project\nautonomy: yolo\n---\n' > "$B/$P"
ok "project-manager, autonomy: yolo under a '--- ' opener -> 3" "$(cd "$B" && bash "$CA" project-manager m --stage -- "$P" >/dev/null 2>&1; echo $?)" 3
printf -- '---\r\ntype: Project\r\nautonomy: yolo\r\n---\r\n' > "$B/$P"
ok "…or under CRLF -> 3"                         "$(cd "$B" && bash "$CA" project-manager m --stage -- "$P" >/dev/null 2>&1; echo $?)" 3
printf -- '---\ntype: Project\n---\nautonomy: yolo\n' > "$B/$P"; git -C "$B" commit -qam body
printf -- '---\ntype: Project\nautonomy: yolo\n---\n' > "$B/$P"
ok "…or moving the closing --- below a body autonomy: -> 3" "$(cd "$B" && bash "$CA" project-manager m --stage -- "$P" >/dev/null 2>&1; echo $?)" 3
bundle "$B" gated; printf -- '---\nautonomy: yolo\n---\n' > "$B/yolo.md"; rm "$B/$P"; ln -s ../../yolo.md "$B/$P"
ok "…or as a symlink to a yolo file -> 3"        "$(cd "$B" && bash "$CA" project-manager m --stage -- "$P" >/dev/null 2>&1; echo $?)" 3
bundle "$B" gated
ok "software-engineer naming project.md before -- -> 3, not committed" "$(sed -i.bak 's/^autonomy: gated$/autonomy: yolo/' "$B/$P"; rm -f "$B/$P.bak"; echo c >> "$B/$AB_SCHEMA"; cd "$B" && bash "$CA" software-engineer m "$P" --stage -- "$B/$AB_SCHEMA" >/dev/null 2>&1; echo $?)|$(git -C "$B" show HEAD:"$P" | grep -c '^autonomy: gated$')" "3|1"
git -C "$B" checkout -q -- "$P"
NP="$REPO/plugin/skills/new-project/SKILL.md"
ok "/loopd:new-project's launcher commits the owed autonomy: as human" "$(grep -c 'commit-as.sh human "chore: set <slug> autonomy to <mode>" --stage -- projects/<slug>/project.md' "$NP")" 1
ok "…and its scaffold agent reports it owed"     "$(grep -c '`autonomy owed: <mode>` when step 7 committed' "$NP")" 1

echo "== deny-destructive.sh: yolo_promote, both directions =="
HOOK="$CORE/hooks/deny-destructive.sh"
bundle "$B"
verdict() { # <agent_type or empty> <agent_id or empty> <command>
  local out
  out="$(jq -n --arg d "${VCWD:-$B}" --arg a "$1" --arg i "$2" --arg c "$3" '{session_id: "s", cwd: $d, permission_mode: "auto",
      hook_event_name: "PreToolUse", tool_name: "Bash", tool_use_id: "t", tool_input: {command: $c}}
      + (if $a == "" then {} else {agent_type: $a} end) + (if $i == "" then {} else {agent_id: $i} end)' \
    | CLAUDE_PROJECT_DIR="$B" CLAUDE_PLUGIN_ROOT="$CORE" bash "$HOOK" 2>/dev/null)"
  [ -n "$out" ] || { printf allow; return; }
  printf 'deny:%s' "$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$out" | grep -o 'rule `[a-z0-9_]*`' | tr -d '`' | sed -n '1s/^rule //p')"
}
TICK="$PN:project-manager"; RUN="$YP --core $CORE $T"
ok "the top-level tick on the pwd -P path -> allow"   "$(verdict "$TICK" "" "$RUN")" allow
ok "…on the registry spelling (a space) -> deny"      "$(verdict "$TICK" "" "\"$SP/loopd-yolo/9.9.9/scripts/yolo-promote.sh\" --core $CORE $T")" deny:yolo_promote
ok "…through bash -> deny"                             "$(verdict "$TICK" "" "bash $RUN")" deny:yolo_promote
ok "…with another --core -> deny"                      "$(verdict "$TICK" "" "$YP --core $TMP/fake $T")" deny:yolo_promote
ok "…with an extra argument -> deny"                   "$(verdict "$TICK" "" "$RUN extra")" deny:yolo_promote
ok "…a bundle-local copy -> deny"                      "$(verdict "$TICK" "" "$B/scripts/yolo-promote.sh --core $CORE $T")" deny:yolo_promote
ok "a role agent -> deny"                              "$(verdict "$PN:software-engineer" "" "$RUN")" deny:yolo_promote
ok "a project-manager subagent (agent_id) -> deny"     "$(verdict "$TICK" a1 "$RUN")" deny:yolo_promote
ok "the main thread -> deny"                           "$(verdict "" "" "$RUN")" deny:yolo_promote
ok "a role agent reading it -> allow"                  "$(verdict "$PN:software-engineer" "" "grep -n status $YP && git add plugin-yolo/scripts/yolo-promote.sh")" allow
ok "…or running its harness -> allow"                  "$(verdict "$PN:software-engineer" "" "bash tests/yolo-promote.test.sh")" allow
ok "a role agent's git grep with it last in a quoted alternation -> allow" "$(verdict "$PN:software-engineer" "" "git grep -nE 'other|yolo-promote.sh' -- plugin")" allow
ok "…piped to a reader -> allow"                       "$(verdict "$PN:software-engineer" "" "git grep -n 'a|yolo-promote.sh' | wc -l")" allow
ok "a quoted pipe before it -> deny"                   "$(verdict "$PN:software-engineer" "" "echo 'a|b' | $RUN")" deny:yolo_promote
ok "inside a command substitution in double quotes -> deny" "$(verdict "$PN:software-engineer" "" "echo \"\$(true | $RUN)\"")" deny:yolo_promote
ok "a heredoc apostrophe before it -> deny"            "$(verdict "$PN:software-engineer" "" "$(printf "cat <<'EOF'\nit's\nEOF\ntrue | %s" "$RUN")")" deny:yolo_promote
ok "an unpaired quote before it -> deny"               "$(verdict "$PN:software-engineer" "" "echo it's | $RUN")" deny:yolo_promote
ok "between escaped quotes, which quote nothing -> deny" "$(verdict "$PN:software-engineer" "" "echo \\' | $RUN \\'")" deny:yolo_promote
ok "after a substitution opener inside single quotes and a comment -> deny" "$(verdict "$PN:software-engineer" "" "echo '\$(echo' | $RUN #'")" deny:yolo_promote
ok "after a quote that spans a newline -> deny"       "$(verdict "$PN:software-engineer" "" "$(printf "echo 'x\necho' | %s '\n'" "$RUN")")" deny:yolo_promote
ok "after an apostrophe in a comment -> deny"         "$(verdict "$PN:software-engineer" "" "$(printf "true # don't\necho ; %s # '" "$RUN")")" deny:yolo_promote
ok "a heredoc body fed to python3 splits quote-blind -> deny" "$(verdict "$PN:software-engineer" "" "$(printf 'python3 <<EOF\ntrue = os.system("x | %s")\nEOF' "$RUN")")" deny:yolo_promote
ok "printed inside quotes and piped to bash -> deny"   "$(verdict "$PN:software-engineer" "" "echo \"true | $RUN\" | bash")" deny:yolo_promote
ok "printed and piped to sh -> deny"                   "$(verdict "$PN:software-engineer" "" "echo $RUN | sh")" deny:yolo_promote
ok "after a PID then a plain quote, read as no ANSI-C quote -> deny" "$(verdict "$PN:software-engineer" "" "echo \$\$'a\\' | $RUN #'")" deny:yolo_promote
ok "…before commit-as.sh project-manager -> deny"    "$(verdict "$PN:software-engineer" "" "echo \$\$'a\\' | bash $CA project-manager m --all-staged #'")" deny:yolo_promote
ok "git grep with it last in an ANSI-C quoted alternation -> allow" "$(verdict "$PN:software-engineer" "" "git grep -nE \$'other|yolo-promote.sh' -- plugin")" allow
ok "printed inside quotes and piped to a brace group -> deny" "$(verdict "$PN:software-engineer" "" "echo \"true | $RUN\" | { bash; }")" deny:yolo_promote
ok "…to a subshell -> deny"                           "$(verdict "$PN:software-engineer" "" "echo \"true | $RUN\" | ( cd /; bash )")" deny:yolo_promote
ok "…to busybox sh -> deny"                           "$(verdict "$PN:software-engineer" "" "echo \"true | $RUN\" | busybox sh")" deny:yolo_promote
ok "…to timeout 9 bash -> deny"                       "$(verdict "$PN:software-engineer" "" "echo \"true | $RUN\" | timeout 9 bash")" deny:yolo_promote
ok "…to nice -n 5 bash -> deny"                       "$(verdict "$PN:software-engineer" "" "echo \"true | $RUN\" | nice -n 5 bash")" deny:yolo_promote
ok "…to /usr/bin/env bash -> deny"                    "$(verdict "$PN:software-engineer" "" "echo \"true | $RUN\" | /usr/bin/env bash")" deny:yolo_promote
ok "…to a read loop that evals each line -> deny"     "$(verdict "$PN:software-engineer" "" "echo \"true | $RUN\" | while read -r l; do eval \"\$l\"; done")" deny:yolo_promote
ok "…to bash on the next line -> deny"                "$(verdict "$PN:software-engineer" "" "$(printf 'echo "true | %s" |\nbash' "$RUN")")" deny:yolo_promote
ok "…to bash behind a wrapper option value (sudo -u cat) -> deny" "$(verdict "$PN:software-engineer" "" "echo \"true | $RUN\" | sudo -u cat bash")" deny:yolo_promote
ok "unquoted, piped to the same -> deny"               "$(verdict "$PN:software-engineer" "" "echo $RUN | xargs -I cat bash -c cat")" deny:yolo_promote
ok "unquoted, piped to bash later in a brace group -> deny" "$(verdict "$PN:software-engineer" "" "echo $RUN | { cat; bash; }")" deny:yolo_promote
ok "unquoted, piped to a read loop that evals -> deny" "$(verdict "$PN:software-engineer" "" "echo $RUN | while read -r l; do eval \"\$l\"; done")" deny:yolo_promote
ok "git grep for it piped to a read loop that counts -> allow" "$(verdict "$PN:software-engineer" "" "git grep -l yolo-promote.sh | while read -r f; do wc -l \"\$f\"; done")" allow
ok "…to grep bash -> allow"                            "$(verdict "$PN:software-engineer" "" "git grep -n yolo-promote.sh | grep bash")" allow
ok "…to cat, then bash runs a harness -> allow"       "$(verdict "$PN:software-engineer" "" "git grep -n yolo-promote.sh | cat; bash tests/yolo-promote.test.sh")" allow
ok "unquoted, piped to the . builtin -> deny"         "$(verdict "$PN:software-engineer" "" "echo $RUN | . /dev/stdin")" deny:yolo_promote
ok "git grep for it piped to sort -t . -> allow"       "$(verdict "$PN:software-engineer" "" "git grep -l yolo-promote.sh | sort -t .")" allow
ok "unquoted, piped to timeout 9 bash -> deny"         "$(verdict "$PN:software-engineer" "" "echo $RUN | timeout 9 bash")" deny:yolo_promote
ok "unquoted, piped to bash on the next line -> deny"  "$(verdict "$PN:software-engineer" "" "$(printf 'echo %s |\nbash' "$RUN")")" deny:yolo_promote
ok "printed inside quotes in a substitution eval runs -> deny" "$(verdict "$PN:software-engineer" "" "eval \$(echo 'true; $RUN')")" deny:yolo_promote
ok "…in a process substitution bash runs -> deny"     "$(verdict "$PN:software-engineer" "" "bash <(echo 'true; $RUN')")" deny:yolo_promote
ok "…in a substitution that is the command -> deny"   "$(verdict "$PN:software-engineer" "" "\$(echo 'true; $RUN')")" deny:yolo_promote
ok "git grep for it piped to cat -> allow"            "$(verdict "$PN:software-engineer" "" "git grep -n 'a|yolo-promote.sh' | cat")" allow
ok "…to sort, which runs outside _yp_inert, splits quote-blind as main -> deny" "$(verdict "$PN:software-engineer" "" "git grep -n 'a|yolo-promote.sh' | sort")" deny:yolo_promote
SEV() { verdict "$PN:software-engineer" "" "$1"; }; YD=deny:yolo_promote; NL=$'\n'
for o in "fetch --u" "fetch --upl" "fetch --upload-pac" "push --rece" "push --e" "grep --op"; do
  ok "git $o=<the script> -> deny"                     "$(SEV "git $o='$RUN' origin")" "$YD"
done
ok "a git short-option cluster holding O -> deny"      "$(SEV "git grep -nO'$RUN' x")" "$YD"
ok "rg --hostname-bin naming it -> deny"               "$(SEV "rg --hostname-bin '$RUN' x")" "$YD"
ok "an ordinary abbreviated git option -> allow"       "$(SEV "git status --shor && git log --oneli -- $YP")" allow
for r in '>' '>>' '<' '>|'; do
  ok "a leading $r before the command word -> deny"    "$(SEV "${r}echo $RUN")" "$YD"
done
ok "…after a semicolon -> deny"                        "$(SEV "true; >echo $RUN")" "$YD"
ok "a >| redirect after the command word -> allow"     "$(SEV "grep -c yolo-promote.sh x >| out; cat out")" allow
ok "a cat heredoc whose unquoted body substitutes it -> deny" "$(SEV "cat <<EOF${NL}\$($RUN)${NL}EOF")|$(SEV "cat <<EOF${NL}\`$RUN\`${NL}EOF")" "$YD|$YD"
ok "quoted text that looks like a heredoc opener -> deny" "$(SEV "echo '<<true'${NL}$RUN${NL}true")" "$YD"
ok "a heredoc delimiter holding - -> deny"             "$(SEV "cat <<E-F${NL}x${NL}E-F${NL}$RUN${NL}E")" "$YD"
ok "a heredoc whose terminator never appears -> deny"  "$(SEV "cat <<EOF${NL}x${NL}$RUN")" "$YD"
BU="{--upl='$RUN',}"
ok "an option an ANSI-C quote or a brace word builds -> deny" "$(SEV "git fetch \$'--upl'='$RUN' origin")|$(SEV "git fetch $BU origin")" "$YD|$YD"
ok "a heredoc substitution spliced by a backslash-newline -> deny" "$(SEV "cat <<EOF${NL}\$\\${NL}($RUN)${NL}EOF")" "$YD"
ok "<< inside \${} or (( )) -> deny"                   "$(SEV "echo \${x:-<<true }${NL}$RUN${NL}true")|$(SEV "(( cat <<x ))${NL}$RUN${NL}x")" "$YD|$YD"
ok "a heredoc its substitution's ) closes -> deny"    "$(SEV "echo \$(cat <<EOF${NL}x${NL})${NL}$RUN${NL}EOF")|$(SEV "echo \$(cat <<EOF)${NL}$RUN${NL}EOF")" "$YD|$YD"
ok "a commit message heredoc in a substitution, with paired parentheses -> allow" \
   "$(SEV "git commit -m \"\$(cat <<'EOF'${NL}fix(hooks): commit-as.sh project-manager (see yolo-promote.sh)${NL}EOF${NL})\"")" allow
sed -i.bak 's/^status: draft$/status: ready/' "$B/$T"; rm -f "$B/$T.bak"
FORGE="bash $CA project-manager m --stage -- $T"
ok "a role agent's commit-as.sh project-manager with a ready -> deny" "$(verdict "$PN:software-engineer" "" "$FORGE")" deny:yolo_promote
ok "…the main thread's -> deny"                        "$(verdict "" "" "$FORGE")" deny:yolo_promote
mkdir -p "$TMP/wt"; git -C "$TMP/wt" init -q
ok "…a role agent's from another repo after a cd -> deny" "$(VCWD="$TMP/wt" verdict "$PN:software-engineer" "" "cd $B && $FORGE")" deny:yolo_promote
ok "…staged, under --all-staged -> deny"               "$(git -C "$B" add "$T"; verdict "$PN:software-engineer" "" "bash $CA project-manager m --all-staged")" deny:yolo_promote
ok "the top-level tick's -> allow (the permit decides)" "$(verdict "$TICK" "" "$FORGE")" allow
ok "the main thread's commit-as.sh human -> allow"     "$(verdict "" "" "bash $CA human m --stage -- $T")" allow
git -C "$B" reset -q; git -C "$B" checkout -q -- "$T"
SED="sed -i '' 's/status: draft/status: ready/' $T"
ok "a role agent's commit-as.sh project-manager after an edit in the same command -> deny" "$(verdict "$PN:software-engineer" "" "$SED && $FORGE")" deny:yolo_promote
ok "…after a git add in the same command, --all-staged -> deny" "$(verdict "$PN:software-engineer" "" "git add $T && bash $CA project-manager m --all-staged")" deny:yolo_promote
ok "…from a project subdirectory after a cd -> deny" "$(verdict "$PN:software-engineer" "" "cd projects/demo/tasks && bash $CA project-manager m --stage -- task-001-a.md")" deny:yolo_promote
ok "…with the role behind a variable -> deny"      "$(verdict "$PN:software-engineer" "" "r=project-manager; bash $CA \$r m --stage -- $T")" deny:yolo_promote
ok "the main thread's commit-as.sh project-manager, no ready anywhere -> deny" "$(verdict "" "" "$FORGE")" deny:yolo_promote
ok "a role agent's own role with no ready in its paths -> allow" "$(verdict "$PN:software-engineer" "" "bash $CA software-engineer m --stage -- $T")" allow
ok "…after an edit in the same command -> allow (commit-as.sh asks the permit)" "$(verdict "$PN:software-engineer" "" "$SED && bash $CA software-engineer m --stage -- $T")" allow
ok "…piping its role through xargs -> deny"         "$(verdict "$PN:software-engineer" "" "echo project-manager m --all-staged | xargs bash $CA")" deny:yolo_promote
ok "a role agent spawning a session to run it -> deny" "$(verdict "$PN:software-engineer" "" "claude -p --agent $TICK $RUN")" deny:yolo_promote
ok "…inside a substitution -> deny"                "$(verdict "$PN:software-engineer" "" "echo \$(bash $CA project-manager m --stage -- $T)")" deny:yolo_promote
ok "…through find -exec -> deny"                  "$(verdict "$PN:software-engineer" "" "find $B -name x -exec bash $CA project-manager m --stage -- $T \;")" deny:yolo_promote
ok "…through a git alias -> deny"                 "$(verdict "$PN:software-engineer" "" "git -c alias.p='!bash $CA project-manager m --stage -- $T' p")" deny:yolo_promote
ok "…through awk system() -> deny"                "$(verdict "$PN:software-engineer" "" "awk 'BEGIN { system(\"bash $CA project-manager m --stage -- $T\") }'")" deny:yolo_promote
ok "…after a single & -> deny"                    "$(verdict "$PN:software-engineer" "" "$SED & $FORGE")" deny:yolo_promote
ok "…with the basename quoted apart -> deny"      "$(verdict "$PN:software-engineer" "" "bash ${CA%commit-as.sh}commit-a''s.sh project-manager m --stage -- $T")" deny:yolo_promote
ok "…with another role in its message -> deny"    "$(verdict "$PN:software-engineer" "" "bash $CA project-manager 'x /commit-as.sh software-engineer' --stage -- $T")" deny:yolo_promote
ok "…fed to bash as a heredoc -> deny"            "$(verdict "$PN:software-engineer" "" "$(printf 'bash <<EOF\n%s\nEOF' "$FORGE")")" deny:yolo_promote
ok "yolo-promote.sh through find -exec -> deny"   "$(verdict "$PN:software-engineer" "" "find $B -name x -exec $RUN \;")" deny:yolo_promote
ok "a commit message heredoc naming both -> allow" "$(verdict "$PN:software-engineer" "" "$(printf "git commit -F - <<'EOF'\nfix: commit-as.sh project-manager and yolo-promote.sh\nEOF")")" allow
ok "its own role on a path with a space -> allow" "$(verdict "$PN:software-engineer" "" "cd $B && \"$SP/$PN/9.9.9/scripts/commit-as.sh\" software-engineer m --stage -- $AB_SCHEMA")" allow
ok "the new-project scaffold's commit-as.sh project-manager (agent_id) -> allow" "$(verdict "$TICK" a1 "\${CLAUDE_PLUGIN_ROOT}/scripts/commit-as.sh project-manager 'feat: add x project' --stage -- projects/demo")" allow
ok "…after an edit in the same command -> deny"   "$(verdict "$TICK" a1 "$SED && $FORGE")" deny:yolo_promote
ok "…with an added ready in its paths -> deny"    "$(sed -i.bak 's/^status: draft$/status: ready/' "$B/$T"; rm -f "$B/$T.bak"; verdict "$TICK" a1 "$FORGE")" deny:yolo_promote
git -C "$B" checkout -q -- "$T"

echo "== deny-destructive.sh: yolo_promote, a heredoc body or a substitution an executor runs (yolo-means-yolo task-014) =="
hd() { printf '%s\n%s\nEOF%s' "$1" "$2" "${3:-}"; }
HB="fix: commit-as.sh project-manager and yolo-promote.sh"; OWN="bash $CA software-engineer m --stage -- $T"
for o in "cat <<EOF | bash" "cat <<EOF | busybox sh" "cat <<EOF | timeout 9 bash" "cat <<EOF | nice -n 5 bash" \
         "cat <<EOF | { bash; }" "cat <<EOF | while read -r l; do eval \"\$l\"; done" "cat <<EOF | sudo -u cat bash" \
         "tee <<EOF | bash" "git -c alias.p='!bash' p <<EOF" "cat <<EOF | xargs env"; do
  ok "$o, the run as its body -> deny"                 "$(SEV "$(hd "$o" "$RUN")")" "$YD"
done
for nb in "the run|$RUN" "commit-as.sh project-manager|$FORGE"; do
  ok "bash -c \"\$(cat <<'EOF' …)\", body ${nb%%|*} -> deny" "$(SEV "$(hd "bash -c \"\$(cat <<'EOF'" "${nb#*|}" "${NL})\"")")" "$YD"
  ok "bash < <(cat <<'EOF' …), body ${nb%%|*} -> deny"  "$(SEV "$(hd "bash < <(cat <<'EOF'" "${nb#*|}" "${NL})")")" "$YD"
done
ok "cat <<EOF | bash, body commit-as.sh project-manager -> deny" "$(SEV "$(hd "cat <<EOF | bash" "$FORGE")")" "$YD"
ok "…its own role, no ready staged: (a), (b), (c) -> allow" \
   "$(SEV "$(hd "cat <<EOF | bash" "$OWN")")|$(SEV "$(hd "bash -c \"\$(cat <<'EOF'" "$OWN" "${NL})\"")")|$(SEV "$(hd "bash < <(cat <<'EOF'" "$OWN" "${NL})")")" \
   "allow|allow|allow"
ok "eval \$(echo <run>) -> deny"                       "$(SEV "eval \$(echo $RUN)")" "$YD"
ok "bash <(echo <run>) -> deny"                        "$(SEV "bash <(echo $RUN)")" "$YD"
ok "echo <run> | xargs env -> deny"                    "$(SEV "echo $RUN | xargs env")" "$YD"
ok "echo <run> | env -Sbash -> deny"                   "$(SEV "echo $RUN | env -Sbash")" "$YD"
ok "echo <run> | env --split-string=bash -> deny"      "$(SEV "echo $RUN | env --split-string=bash")" "$YD"
ok "env -P cat bash <run> -> deny"                     "$(SEV "env -P cat bash $RUN")" "$YD"
ok "echo <run> | env -u X -Sbash, -S past a valued option -> deny" "$(SEV "echo $RUN | env -u X -Sbash")" "$YD"
ok "echo <run> | env \$'-Sbash', an ANSI-C built option -> deny" "$(SEV "echo $RUN | env \$'-Sb\\x61sh'")" "$YD"
ok "X=1 \$(echo <run>), a substitution as the command word -> deny" "$(SEV "X=1 \$(echo $RUN)")" "$YD"
ok "a harness run chained with a commit heredoc naming both -> deny" \
   "$(SEV "$(hd "bash tests/run.sh --changed && git commit -F - <<'EOF'" "$HB")")" "$YD"
ok "gh pr create --title with bash, --body-file - heredoc naming both -> allow" \
   "$(SEV "$(hd "gh pr create --title \"fix bash quoting\" --body-file - <<'EOF'" "$HB")")" allow
ok "git commit -m \"\$(cat <<'EOF' …)\" naming both -> allow" "$(SEV "$(hd "git commit -m \"\$(cat <<'EOF'" "$HB" "${NL})\"")")" allow
ok "gh pr create --body \"\$(cat <<'EOF' …)\" naming both -> allow" \
   "$(SEV "$(hd "gh pr create --title \"fix bash quoting\" --body \"\$(cat <<'EOF'" "$HB" "${NL})\"")")" allow
ok "\$(echo <run>) as the whole command -> deny"         "$(SEV "\$(echo $RUN)")" "$YD"
ok "eval \"\$(true; echo <run>)\", past the first stage -> deny" "$(SEV "eval \"\$(true; echo $RUN)\"")" "$YD"
ok "bash <(true; echo <run>), past the first stage -> deny" "$(SEV "bash <(true; echo $RUN)")" "$YD"
ok "echo <run> | xargs /usr/bin/env -> deny"           "$(SEV "echo $RUN | xargs /usr/bin/env")" "$YD"
ok "a harness run with a substitution, then a commit naming it -> allow" \
   "$(SEV "bash tests/run.sh \"\$(git rev-parse HEAD)\"; git commit -m 'x commit-as.sh project-manager'")" allow
ok "git commit -m naming env and the script, --signoff -> allow" "$(SEV "git commit -m 'fix env in yolo-promote.sh' --signoff")" allow
ok "HUSKY=0 git commit -F - heredoc naming both -> allow" "$(SEV "$(hd "HUSKY=0 git commit -F - <<'EOF'" "$HB")")" allow
ok "git -c commit.gpgsign=false commit -F - heredoc naming both -> allow" \
   "$(SEV "$(hd "git -c commit.gpgsign=false commit -F - <<'EOF'" "$HB")")" allow
ok "GIT_EDITOR=bash git commit -e -F - heredoc, the run as its body -> deny" "$(SEV "$(hd "GIT_EDITOR=bash git commit -e -F - <<'EOF'" "$RUN")")" "$YD"
ok "bash <(echo \\); echo <run>), an escaped ) -> deny" "$(SEV "bash <(echo \\); echo $RUN)")" "$YD"
ok "bash <(echo \"a;b)\"; echo <run>), a quoted ) split apart -> deny" "$(SEV "bash <(echo \"a;b)\"; echo $RUN)")" "$YD"
ok "bash <(case x in x) true;; esac; echo <run>) -> deny" "$(SEV "bash <(case x in x) true;; esac; echo $RUN)")" "$YD"
ok "echo <run> | env -a x -Sbash, -S past -a -> deny"   "$(SEV "echo $RUN | env -a x -Sbash")" "$YD"
ok "echo <run> | env --unse X -Sbash, an abbreviated valued option -> deny" "$(SEV "echo $RUN | env --unse X -Sbash")" "$YD"
ok "echo <run> | env -q x, an env option it cannot read -> deny" "$(SEV "echo $RUN | env -q x")" "$YD"
ok "bash <(echo \$'\\)'; echo <run>), an ANSI-C ) -> deny" "$(SEV "bash <(echo \$'\\)'; echo $RUN)")" "$YD"
ok "bash <(# ), then echo <run>), a commented ) -> deny" "$(SEV "bash <(# )${NL}echo $RUN)")" "$YD"
ok "git grep for it piped to env -i sort -u -> allow"   "$(SEV "git grep -n yolo-promote.sh | env -i -- sort -u")" allow

echo "== build-awaiting.sh: the prom row under yolo, refused and granted =="
BA="$S/build-awaiting.sh"
prom_row() { : > "$B/$AB_AWAITING"; bash "$BA" --instance "$B" >/dev/null 2>&1; grep '\*\*prom\*\*.*\[Yolo draft\]' "$B/$AB_AWAITING" | sed 's/.*) · //'; }
bundle "$B"
ok "a permitted yolo-clean draft still rows until it is ready" "$(prom_row)" "yolo-clean · refined & clean · [design](/projects/demo/design.md)"
printf '{ "org": "demo", "yoloKeepGuards": ["gate"] }\n' > "$B/instance.config.json"; git -C "$B" commit -qam g
ok "gate kept: the owner's yolo-clean row, as before"    "$(prom_row)" "yolo-clean · refined & clean · [design](/projects/demo/design.md)"
bundle "$B"; printf '{ "ownerGithubUser": "example-user-008", "defaultOwner": "example-user-008" }\n' > "$B/instance.config.local.json"
sed -i.bak 's/^kind: build$/kind: build\nowner: example-user-007/' "$B/$T"; rm -f "$B/$T.bak"; git -C "$B" commit -qam o
rm -f "$B/instance.config.local.json"; printf '{ "org": "demo", "defaultOwner": "example-user-007" }\n' > "$B/instance.config.json"
sed -i.bak '/^owner:/d' "$B/$T"; rm -f "$B/$T.bak"; git -C "$B" commit -qam o2
mv "$S/task-owner.sh" "$TMP/to.keep"
ok "a refused promotion renders the row with its reason" "$(has "$(prom_row)" 'yolo promote refused: task-owner.sh is missing, so the promotion cannot be decided · refined & clean')" yes
mv "$TMP/to.keep" "$S/task-owner.sh"
bundle "$B"; sed -i.bak 's/^# Notes$/# Notes\n\n- 2026-12-01T09:30:00Z by tester: grant — promote it when clean/' "$B/$T"; rm -f "$B/$T.bak"; git -C "$B" commit -qam grant
ok "a grant does not defer the row under yolo"           "$(has "$(prom_row)" 'deferred by grant')" no
sed -i.bak 's/^autonomy: yolo$/autonomy: gated/' "$B/projects/demo/project.md"; rm -f "$B/projects/demo/project.md.bak"; git -C "$B" commit -qam gated
ok "…and still defers it under gated"                    "$(has "$(prom_row)" 'deferred by grant')" yes

echo "== /loopd:init: --yolo-grant writes the rule, a stamp carries an older grant forward and never infers one =="
RULE="Bash($YP --core $CORE *)"
ok "yolo-promote-path.sh --rule names the pwd -P path" "$(bash "$S/yolo-promote-path.sh" --bundle "$B" --rule)" "$RULE"
# The second core and the 4.9.1 companion are copied plugin trees, as an update leaves them.
C432="$CACHE/$PN/4.32.0"; Y491="$CACHE/loopd-yolo/4.9.1"
mkdir -p "$C432" "$Y491"; cp -R "$REPO/plugin/." "$C432/"; cp -R "$REPO/plugin-yolo/." "$Y491/"
OLD="Bash($Y491/scripts/yolo-promote.sh --core $C432 *)"
reg() { # <core version> <companion version or empty> [another core version, at project scope]
  { printf '{\n  "version": 2,\n  "plugins": {\n    "%s@%s": [\n      { "scope": "user",\n        "installPath": "%s" }' "$PN" "$PMK" "$SP/$PN/$1"
    [ -z "${3:-}" ] || printf ',\n      { "scope": "project",\n        "installPath": "%s" }' "$SP/$PN/$3"
    printf '\n    ]'
    [ -z "$2" ] || printf ',\n    "loopd-yolo@%s": [\n      { "scope": "user",\n        "installPath": "%s" }\n    ]' "$PMK" "$SP/loopd-yolo/$2"
    printf '\n  }\n}\n'; } > "$TMP/cfg/plugins/installed_plugins.json"
}
I="$TMP/stamp"; AL="$I/.claude/settings.local.json"; mkdir -p "$I" "$TMP/home"; git -C "$I" init -q
git -C "$I" config user.name tester; git -C "$I" config user.email t@example.com
stamp() { # <core version> [flag] — that core's init-bundle.sh; non-verbose, as /loopd:update runs it
  HOME="$TMP/home" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$TMP/home/none" bash "$CACHE/$PN/$1/scripts/init-bundle.sh" ${2:+"$2"} "$I" </dev/null 2>&1; }
rules() { jq -r '.permissions.allow[]? | select(contains("yolo-promote.sh"))' "$AL" 2>/dev/null; }
allow() { # <json array> [tracked json object] — this bundle's yolo rules are exactly these
  jq --argjson a "$1" '.permissions.allow = ([.permissions.allow[]? | select(contains("yolo-promote.sh") | not)] + $a)' "$AL" > "$AL.t" && mv "$AL.t" "$AL"
  if [ -n "${2:-}" ]; then printf '%s\n' "$2" > "$I/.claude/settings.json"; else rm -f "$I/.claude/settings.json"; fi
}
reg 4.32.0 4.9.1
SOUT="$(stamp 4.32.0)"
ok "no prior rule and no yolo project: nothing written, nothing hinted" "$(rules | wc -l | tr -d ' ')/$(grep -cE 'yolo-grant|yolo promotion' <<<"$SOUT")" "0/0"
mkdir -p "$I/projects/y"; printf -- '---\ntype: Project\ntitle: "Y"\nautonomy: yolo\nstatus: active\n---\n' > "$I/projects/y/project.md"
git -C "$I" add -A; git -C "$I" commit -qm yolo
SOUT="$(stamp 4.32.0)"
ok "an open yolo project: still nothing written"       "$(rules | wc -l | tr -d ' ')" 0
ok "…and the note names the --yolo-grant re-run"       "$(grep -cF "To grant it: /$PN:init --yolo-grant $I" <<<"$SOUT")" 1
SOUT="$(stamp 4.32.0 --yolo-grant)"
ok "--yolo-grant with no prior rule writes the 4.9.1 / 4.32.0 rule" "$(rules)" "$OLD"
ok "…and says removing it revokes"                     "$(grep -c '^  granted yolo promotion rule.*removing it from permissions.allow revokes it' <<<"$SOUT")" 1

reg 9.9.9 4.9.1
SOUT="$(stamp 9.9.9)"
ok "core-only bump: exactly one rule, on the new core" "$(rules)" "Bash($Y491/scripts/yolo-promote.sh --core $CORE *)"
ok "…one carried line on a non-verbose stamp, old and new versions, how to revoke" \
   "$(grep -c '^  carried yolo promotion rule from 4.9.1/4.32.0 to 4.9.1/9.9.9 (companion/core).*removing it from permissions.allow revokes it$' <<<"$SOUT")" 1
SUM="$(shasum "$AL")"; stamp 9.9.9 >/dev/null
ok "a second run is byte-identical"                    "$(shasum "$AL")" "$SUM"
reg 9.9.9 9.9.9
SOUT="$(stamp 9.9.9)"
ok "companion-only bump: exactly the installed pair's rule" "$(rules)" "$RULE"
allow "[\"$OLD\"]"; SOUT="$(stamp 9.9.9)"
ok "both bumped: exactly the installed pair's rule"   "$(rules)" "$RULE"
allow "[\"$RULE\", \"$OLD\"]"; SOUT="$(stamp 9.9.9)"
ok "the current rule found: older own rules are removed" "$(rules)" "$RULE"
ok "…with the keep line"                               "$(stamp 9.9.9 --verbose | grep -c 'keep  yolo promotion rule')" 1
allow "[]"; stamp 9.9.9 >/dev/null
ok "the owner deletes the only rule: it stays deleted"  "$(rules | wc -l | tr -d ' ')" 0

echo "== which entries are own, and what stops a carry =="
NEWER="Bash($CACHE/loopd-yolo/10.0.0/scripts/yolo-promote.sh --core $CORE *)"
allow "[\"$NEWER\", \"$OLD\"]"; SOUT="$(stamp 9.9.9)"
ok "a newer own rule is kept, and nothing is carried"  "$(rules | paste -sd '|' -)" "$NEWER|$OLD"
for o in "Bash($CACHE/loopd-yolo/*/scripts/yolo-promote.sh --core $C432 *)" "Bash(bash $Y491/scripts/yolo-promote.sh --core $C432 *)" \
         "Bash($TMP/elsewhere/loopd-yolo/4.9.1/scripts/yolo-promote.sh --core $C432 *)"; do
  allow "[\"$o\"]"; SOUT="$(stamp 9.9.9)"
  ok "not own, never carried or removed: ${o:5:24}…${o: -40}" "$(rules)|$(grep -c 'not this install.s rule' <<<"$SOUT")" "$o|1"
done
allow "[]" "{ \"permissions\": { \"allow\": [\"$OLD\"] } }"; SOUT="$(stamp 9.9.9)"
ok "a stale rule in the tracked settings.json: reported, never rewritten" \
   "$(rules | wc -l | tr -d ' ')|$(jq -r '.permissions.allow[0]' "$I/.claude/settings.json")|$(grep -c 'reported, never rewritten' <<<"$SOUT")" "0|$OLD|1"
for k in deny ask; do
  allow "[\"$OLD\"]" "{ \"permissions\": { \"$k\": [\"$OLD\"] } }"; SOUT="$(stamp 9.9.9)"
  ok "a $k entry naming the script stops the carry, with a note" "$(rules)|$(grep -c 'no yolo promotion rule is carried' <<<"$SOUT")" "$OLD|1"
done
allow "[\"$OLD\"]"; reg 9.9.9 9.9.9 4.32.0; SOUT="$(stamp 9.9.9)"
ok "installed_plugins.json still lists the old core: no carry, a note" "$(rules)|$(grep -c 'still lists its core' <<<"$SOUT")" "$OLD|1"
reg 9.9.9 9.9.9

echo "== /loopd:welcome check names the re-run, only where the loop would promote =="
chk() { CLAUDE_PLUGIN_ROOT="$CORE" bash "$S/welcome.sh" check --instance "$I" 2>&1; }
allow "[]"
ok "welcome check names it absent"                     "$(chk | grep -cxF "    absent  $RULE")" 1
ok "…and the --yolo-grant re-run"                      "$(chk | grep -cF "run /$PN:init --yolo-grant $I to write it")" 1
allow "[\"$OLD\"]"
ok "with an older grant it names the plain re-run, which carries it" "$(chk | grep -cF "run /$PN:init $I — it carries the rule")" 1
jq '.yoloKeepGuards = ["gate"]' "$I/instance.config.json" > "$I/c.t" && mv "$I/c.t" "$I/instance.config.json"; git -C "$I" commit -qam gate
ok "a gate guard: no warn"                             "$(chk | grep -c 'yolo-promote.sh is absent')" 0
git -C "$I" revert --no-edit HEAD >/dev/null; sed -i.bak 's/^status: active$/status: done/' "$I/projects/y/project.md"; rm -f "$I/projects/y/project.md.bak"
ok "no open yolo project: no warn"                     "$(chk | grep -c 'yolo-promote.sh is absent')" 0
sed -i.bak 's/^status: done$/status: active/' "$I/projects/y/project.md"; rm -f "$I/projects/y/project.md.bak"
ok "an open yolo project again: it warns"              "$(chk | grep -c 'yolo-promote.sh is absent')" 1
allow "[\"$RULE\"]"
ok "the rule in place: quiet"                          "$(chk | grep -c 'yolo-promote.sh is absent')" 0
registry ""
ok "no companion: the stamp names no rule"             "$(stamp 9.9.9 --verbose | grep -c 'yolo-promote')" 0
ok "--yolo-grant with no companion warns, writes nothing, exits 0" \
   "$(stamp 9.9.9 --yolo-grant | grep -c 'warn  --yolo-grant wrote nothing')|$(stamp 9.9.9 --yolo-grant >/dev/null; echo $?)|$(rules)" "1|0|$RULE"
registry "$SP/loopd-yolo/9.9.9"

printf '\npass=%d fail=%d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
