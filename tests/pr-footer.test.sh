#!/usr/bin/env bash
#
# pr-footer.test.sh — plugin/scripts/pr-footer.sh (loopd-core/task-024): the prFooter value
# domain, idempotent signing (CRLF, no final newline, a trailing CodeRabbit block), bundle
# resolution by --instance and by the .git/loopd-bundle marker, and --label against a gh stub.
set -uo pipefail
unset CDPATH
REPO="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$REPO/plugin/scripts/pr-footer.sh"
LINE="$REPO/plugin/scripts/pr-footer-line.sh"
CLASSES="$REPO/plugin/data/script-classes.txt"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/pr-footer.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq not installed"; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "FAIL: python3 not installed"; exit 1; }

DEF='supported by **loopd** :space_invader:'
B="$TMP/bundle"; mkdir -p "$B"
cfg() { printf '{"org": "acme", "prFooter": %s}\n' "$1" > "$B/instance.config.json"; }
body() { printf '## Description\n\nAdds a retry.\n' > "$TMP/body.md"; }
run() { bash "$SCRIPT" "$TMP/body.md" --instance "$B" 2>"$TMP/err"; echo $?; }
last() { tail -n 1 "$TMP/body.md"; }
fromend() { awk -v k="$1" '{ l[NR] = $0 } END { print l[NR - k + 1] }' "$TMP/body.md"; }
sum() { cksum < "$TMP/body.md"; }

echo "== the value domain =="
printf '{"org": "acme"}\n' > "$B/instance.config.json"; body
ok "absent -> exit 0"                                   "$(run)" 0
ok "…the default is the last line"                      "$(last)" "$DEF"
ok "…after exactly one blank line"                      "$(fromend 2)" ""
ok "…and the line above that is the body's"             "$(fromend 3)" "Adds a retry."
cfg null; body
ok "null -> the default"                                "$(run; last)" "$(printf '0\n%s' "$DEF")"
cfg '"signed by acme-bot"'; body
ok "a custom value is appended"                         "$(run; last)" "$(printf '0\nsigned by acme-bot')"
for v in '"none"' '"  NoNe  "' '""' '"   "'; do
  cfg "$v"; body; before="$(sum)"
  ok "$v -> exit 0, nothing appended"                   "$(run; sum)" "$(printf '0\n%s' "$before")"
done
for v in '42' 'true' '["x"]' "\"$(printf 'x%.0s' $(seq 121))\"" '"two\nlines"' '"none of it"' \
         '"- a bullet"' '"* a bullet"' '"1. a step"' '"# a heading"' '"| a | row |"' \
         '"```fence"' '"~~~fence"' '" leading space"' '"\tleading tab"'; do
  cfg "$v"; body; before="$(sum)"
  ok "${v:0:24} -> exit 2, file unchanged"              "$(run; sum)" "$(printf '2\n%s' "$before")"
done
ok "…and says why on stderr"                            "$(grep -c 'prFooter refused' "$TMP/err")" 1
cfg "\"$(printf 'x%.0s' $(seq 120))\""; body
ok "exactly 120 characters is allowed"                  "$(run)" 0

echo "== signing is idempotent =="
cfg null; body; bash "$SCRIPT" "$TMP/body.md" --instance "$B" 2>/dev/null; once="$(sum)"
ok "a second run is byte-identical"                     "$(run; sum)" "$(printf '0\n%s' "$once")"
printf '## Description\n\nAdds a retry.' > "$TMP/body.md"
ok "no final newline -> one added first"                "$(run; fromend 3)" "$(printf '0\nAdds a retry.')"
printf '## Description\n\nAdds a retry.\n\n\n\n' > "$TMP/body.md"
ok "trailing blank lines collapse to one before it"     "$(run; fromend 3)" "$(printf '0\nAdds a retry.')"
printf '## Description\r\n\r\nAdds a retry.\r\n\r\n%s  \r\n' "$DEF" > "$TMP/body.md"; before="$(sum)"
ok "CRLF and trailing blanks still count as signed"     "$(run; sum)" "$(printf '0\n%s' "$before")"
OPEN='<!-- This is an auto-generated comment: release notes by coderabbit.ai -->'
CLOSE='<!-- end of auto-generated comment: release notes by coderabbit.ai -->'
printf '## Description\n\nAdds a retry.\n\n%s\n\n%s\n## Summary\n- retries\n%s\n' "$DEF" "$OPEN" "$CLOSE" > "$TMP/body.md"; before="$(sum)"
ok "signed above a trailing CodeRabbit block -> unchanged" "$(run; sum)" "$(printf '0\n%s' "$before")"
printf '## Description\n\nAdds a retry.\n\n%s\n## Summary\n- retries\n%s\n' "$OPEN" "$CLOSE" > "$TMP/body.md"
ok "unsigned with a CodeRabbit block -> footer after it" "$(run; last)" "$(printf '0\n%s' "$DEF")"
cfg null; body; bash "$SCRIPT" "$TMP/body.md" --instance "$B" 2>/dev/null
cfg '"signed by acme-bot"'; before="$(sum)"
ok "a value changed since signing appends nothing"      "$(run; sum)" "$(printf '0\n%s' "$before")"

echo "== the harness's PR attribution line stays, the footer below it (task-036) =="
HARNESS='🤖 Generated with [Claude Code](https://claude.com/claude-code)'
cfg null; printf '## Description\n\nAdds a retry.\n\n%s\n' "$HARNESS" > "$TMP/body.md"
ok "a body ending in the harness line -> exit 0"        "$(run)" 0
ok "…the footer is the last line"                       "$(last)" "$DEF"
ok "…after one blank line"                              "$(fromend 2)" ""
ok "…directly below the harness line"                   "$(fromend 3)" "$HARNESS"
once="$(sum)"
ok "a second run is byte-identical"                     "$(run; sum)" "$(printf '0\n%s' "$once")"
printf '## Description\n\nAdds a retry.\n\n%s\n\n%s\n' "$DEF" "$HARNESS" > "$TMP/body.md"; before="$(sum)"
ok "footer above the harness line -> unchanged, exit 0" "$(run; sum)" "$(printf '0\n%s' "$before")"
ok "no script matches the harness line's text" \
   "$(grep -rlF -e 'Generated with' -e 'claude.com/claude-code' "$REPO/plugin/scripts" "$REPO/plugin/hooks" "$REPO/plugin/core" | wc -l | tr -d ' ')" 0

echo "== the bundle =="
cfg '"signed by acme-bot"'
git init -q "$TMP/repo"; printf '%s\n' "$B" > "$TMP/repo/.git/loopd-bundle"; body
ok "no --instance: the cwd repo's marker"               "$(cd "$TMP/repo" && bash "$SCRIPT" "$TMP/body.md" 2>/dev/null; echo $?; tail -n 1 "$TMP/body.md")" "$(printf '0\nsigned by acme-bot')"
git init -q "$TMP/bare"; body; before="$(sum)"
ok "unmarked repo -> exit 0, nothing appended"          "$(cd "$TMP/bare" && bash "$SCRIPT" "$TMP/body.md" 2>"$TMP/err"; echo $?; sum)" "$(printf '0\n%s' "$before")"
ok "…and one 'footer: unknown' line"                    "$(cat "$TMP/err")" "footer: unknown"
ok "an --instance with no config -> footer: unknown"    "$(bash "$SCRIPT" "$TMP/body.md" --instance "$TMP/nowhere" 2>&1; echo $?)" "$(printf 'footer: unknown\n0')"
ok "no body file -> usage, exit 2"                      "$(bash "$SCRIPT" --instance "$B" 2>/dev/null; echo $?)" 2
ok "a missing body file -> exit 2"                      "$(bash "$SCRIPT" "$TMP/missing.md" --instance "$B" 2>/dev/null; echo $?)" 2

echo "== it reads config through resolve-config.sh alone =="
ok "no cfg() of its own"                                "$(cat "$SCRIPT" "$LINE" | grep -c '^ *cfg()')" 0
ok "no frontmatter reader"                              "$(cat "$SCRIPT" "$LINE" | grep -ciE 'frontmatter|^---')" 0
ok "pr-footer-line.sh calls resolve-config.sh --instance" "$(grep -c 'resolve-config.sh" --instance' "$LINE")" 1
ok "pr-footer.sh reads the value through pr-footer-line.sh" "$(grep -c 'resolve-config' "$SCRIPT")" 0

echo "== pr-footer-line.sh prints the line =="
line() { bash "$LINE" "$@" 2>/dev/null; echo "rc=$?"; }
printf '{"org": "acme"}\n' > "$B/instance.config.json"
ok "absent -> the default, exit 0"                      "$(line --instance "$B")" "$(printf '%s\nrc=0' "$DEF")"
cfg '"signed by acme-bot  "'
ok "a custom value, trailing blanks kept"               "$(line --instance "$B")" "$(printf 'signed by acme-bot  \nrc=0')"
cfg '"none"'
ok "none -> nothing printed, exit 3"                    "$(line --instance "$B")" "rc=3"
cfg '42'
ok "a refused value -> exit 2"                          "$(line --instance "$B")" "rc=2"
ok "no bundle -> exit 1"                                "$(cd "$TMP" && line --instance "$TMP/nowhere")" "rc=1"
ok "--default reads no bundle"                          "$(cd "$TMP" && line --default)" "$(printf '%s\nrc=0' "$DEF")"
ok "a stray argument -> exit 2"                         "$(line --instance "$B" extra)" "rc=2"

echo "== --label =="
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"
case "$1" in
  api) case "$GH_LABEL" in
         200) printf 'HTTP/2.0 200 OK\r\nContent-Type: application/json\r\n\r\n{"name":"loopd","color":"ededed"}\n' ;;
         200other) printf 'HTTP/2.0 200 OK\r\n\r\n{"name":"bug"}\n' ;;
         404) printf 'HTTP/2.0 404 Not Found\r\n\r\n{"message":"Not Found"}\n'; echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
         500) printf 'HTTP/2.0 500 Internal Server Error\r\n\r\n{}\n'; exit 1 ;;
         *) echo 'error connecting to api.github.com' >&2; exit 1 ;;
       esac ;;
  pr) [ "${GH_ADD:-ok}" = ok ] || exit 1 ;;
esac
STUB
chmod +x "$TMP/bin/gh"
lab() { : > "$TMP/gh.log"; GH_LOG="$TMP/gh.log" GH_LABEL="$1" GH_ADD="${2:-ok}" PATH="$TMP/bin:$PATH" \
        bash "$SCRIPT" --label --repo acme/widgets --pr 7 2>"$TMP/err"; echo $?; }
added() { grep -c '^pr edit 7 --repo acme/widgets --add-label loopd$' "$TMP/gh.log"; }
ok "200 named loopd -> exit 0"                          "$(lab 200)" 0
ok "…the label is added once"                           "$(added)" 1
ok "…reads the one label, never the list"               "$(grep -c '^api -i repos/acme/widgets/labels/loopd$' "$TMP/gh.log")" 1
ok "…and says nothing"                                  "$(wc -c < "$TMP/err" | tr -d ' ')" 0
ok "404 -> exit 0"                                      "$(lab 404)" 0
ok "…adds nothing, says nothing"                        "$(added; wc -c < "$TMP/err" | tr -d ' ')" "$(printf '0\n0')"
for a in 500 200other offline; do
  ok "$a -> exit 0, nothing added, label: unknown"      "$(lab "$a"; added; cat "$TMP/err")" "$(printf '0\n0\nlabel: unknown')"
done
ok "a failed add -> exit 0, label: unknown"             "$(lab 200 fail; cat "$TMP/err")" "$(printf '0\nlabel: unknown')"
ok "it never creates a label"                           "$(grep -cE 'label (create|edit)|-X *POST|--method' "$SCRIPT")" 0
ok "--label with a body file -> usage, exit 2"          "$(bash "$SCRIPT" --label --repo acme/widgets --pr 7 "$TMP/body.md" 2>/dev/null; echo $?)" 2
ok "--label without --pr -> usage, exit 2"              "$(bash "$SCRIPT" --label --repo acme/widgets 2>/dev/null; echo $?)" 2
ok "its class line is writing and names both effects" \
   "$(grep -E '^pr-footer\.sh writing .*body.*label|^pr-footer\.sh writing .*label.*body' "$CLASSES" | wc -l | tr -d ' ')" 1

echo "== the agents are told to run it =="
for f in plugin/seed/CONVENTIONS.md plugin/seed/conventions/pr-body.md; do
  ok "$f: sign before the final check"    "$(grep -qF 'pr-footer.sh <file> --instance <bundle>' "$REPO/$f" && grep -qE 'before the (final|last)|--instance <bundle>`, then `scripts/pr-body-clearance.sh' "$REPO/$f" && echo yes || echo no)" yes
  ok "$f: --label once after create"      "$(grep -qF 'pr-footer.sh --label --repo <o>/<r> --pr <n>' "$REPO/$f" && echo yes || echo no)" yes
  ok "$f: a non-zero exit never blocks"   "$(grep -qF 'never blocks' "$REPO/$f" && echo yes || echo no)" yes
  flat="$(tr -s ' \n' '  ' < "$REPO/$f")"
  ok "$f: the harness's PR line, footer below it" "$(grep -qF 'PR attribution line' <<<"$flat" && grep -qF 'directly below it' <<<"$flat" && grep -qF 'never composed' <<<"$flat" && echo yes || echo no)" yes
done
for f in plugin/agents/software-engineer.md plugin/agents/devops-engineer.md; do
  ok "$f points at the rule"              "$(grep -qF 'pr-footer.sh' "$REPO/$f" && grep -qF '"Run the shape reader on your draft"' "$REPO/$f" && echo yes || echo no)" yes
done

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
