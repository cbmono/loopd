#!/usr/bin/env bash
#
# pr-state-check.test.sh — plugin/scripts/pr-state-check.sh reads the PRs about to go into a
# task's `pr:` through one stubbed `gh api graphql` call (plugin/scripts/pr-states.sh --draft)
# and exits 0/1/2; plugin/seed/CONVENTIONS.md (detail: conventions/rounds.md), plugin/tick-steps/step-4-advance.md and
# plugin/agents/software-engineer.md run it before every `in-review` write.
#
# ok() compares actual to expected, in that argument order — this directory's convention.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)" || exit 2
S="$REPO/plugin/scripts"
CHK="$S/pr-state-check.sh"
command -v python3 >/dev/null 2>&1 || { echo "pr-state-check.test: python3 required" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/pr-state-check.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-64s (%s)\n' "$1" "$2"; pass=$((pass+1))
  else printf '  FAIL  %-64s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}

# `gh api graphql` answers from $STUB_DIR/prs (`<url> <STATE> <head> <merge> <draft|ready>`);
# isDraft only when the query asks. Any other call, or a URL with no row, fails. Calls are logged.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env python3
import json, os, re, sys
d = os.environ["STUB_DIR"]; a = sys.argv[1:]
open(os.path.join(d, "ghcalls"), "a").write(" ".join(a) + "\n")
if a[:2] != ["api", "graphql"]:
    sys.exit(1)
q = next(x[6:] for x in a if x.startswith("query="))
rows = dict((l.split()[0], l.split()[1:]) for l in open(os.path.join(d, "prs")) if l.strip())
data = {}
for k, o, r, n in re.findall(r'(p\d+): repository\(owner: "([^"]+)", name: "([^"]+)"\) \{ pullRequest\(number: (\d+)\)', q):
    st = rows.get("https://github.com/%s/%s/pull/%s" % (o, r, n))
    if not st:
        sys.exit(1)
    pr = {"state": st[0], "headRefOid": st[1], "mergeCommit": None if st[2] == "-" else {"oid": st[2]}}
    if "isDraft" in q:
        pr["isDraft"] = st[3] == "draft"
    data[k] = {"pullRequest": pr}
print(json.dumps({"data": data}))
STUB
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH" STUB_DIR="$TMP"
H=1111111111111111111111111111111111111111; M=2222222222222222222222222222222222222222
U=https://github.com/octo/demo/pull
printf '%s\n' "$U/1 OPEN $H - ready" "$U/2 MERGED $H $M ready" "$U/3 CLOSED $H - ready" \
  "$U/4 OPEN $H - draft" "$U/5 OPEN $H - ready" > "$TMP/prs"

task() { # <file> [<pr: list>] [<notes lines>]
  printf -- '---\ntype: Task\ntitle: "x"\nstatus: in-progress\npr: [ %s ]\n---\n\n# Context\n\npreview: %s/1\n\n# Notes\n\n%s' \
    "${2:-}" "$U" "${3:-}" > "$1"
}
run() { : > "$TMP/ghcalls"; out="$(bash "$CHK" "$@" 2>/dev/null)"; echo "rc=$? ${out//$'\n'/|}"; }
calls() { grep -c . "$TMP/ghcalls"; }

echo "== pr-states.sh: --draft is opt-in, the default line unchanged =="
: > "$TMP/ghcalls"
ok "default: four fields, byte-identical" "$(bash "$S/pr-states.sh" "$U/1" "$U/4" 2>/dev/null)" \
   "$U/1 OPEN $H -"$'\n'"$U/4 OPEN $H -"
ok "…the default query asks for no isDraft" "$(grep -c isDraft "$TMP/ghcalls")" 0
ok "--draft: a fifth field, draft or ready" "$(bash "$S/pr-states.sh" --draft "$U/1" "$U/4" 2>/dev/null)" \
   "$U/1 OPEN $H - ready"$'\n'"$U/4 OPEN $H - draft"
ok "…and the query asks for isDraft" "$(grep -c isDraft "$TMP/ghcalls")" 1
ok "an inherited PRS_DRAFT does not change the default" "$(PRS_DRAFT=1 bash "$S/pr-states.sh" "$U/1" 2>/dev/null)" "$U/1 OPEN $H -"

echo
echo "== pr-state-check.sh: one read, exit 0/1/2 =="
T="$TMP/t.md"; task "$T"
ok "OPEN -> 0, nothing printed"          "$(run "$T" "$U/1")" "rc=0 "
ok "…one graphql call, no gh pr view"    "$(calls)/$(grep -c '^api graphql' "$TMP/ghcalls")" 1/1
ok "MERGED -> 0 (pr: still recorded)"    "$(run "$T" "$U/2")" "rc=0 "
ok "CLOSED -> 1, names it"               "$(run "$T" "$U/3")" "rc=1 in-review not written: $U/3 CLOSED"
ok "multi-PR, one MERGED -> 0"           "$(run "$T" "$U/1" "$U/2")" "rc=0 "
ok "…both read in one call"              "$(calls)" 1
ok "multi-PR, one CLOSED -> 1, only it"  "$(run "$T" "$U/2" "$U/3")" "rc=1 in-review not written: $U/3 CLOSED"
ok "empty URL list -> 2, never a vacuous 0" "$(run "$T")" "rc=2 in-review not written: none UNKNOWN"
ok "…and reads nothing"                  "$(calls)" 0
ok "a failing read -> 2, every URL named" "$(run "$T" "$U/1" "$U/9")" "rc=2 in-review not written: $U/1 $U/9 UNKNOWN"
ok "a non-github.com URL -> 2, names the host, reads nothing" \
   "$(run "$T" "https://gitlab.example.com/o/r/pull/1"):$(calls)" \
   "rc=2 in-review not written: https://gitlab.example.com/o/r/pull/1 UNKNOWN (host gitlab.example.com):0"
ok "not a PR URL -> 2"                   "$(run "$T" "https://github.com/octo/demo/issues/1")" \
   "rc=2 in-review not written: https://github.com/octo/demo/issues/1 UNKNOWN"
ok "an unreadable task doc -> 2"         "$(run "$TMP/absent.md" "$U/1")" "rc=2 "
task "$TMP/old.md" "$U/3"
ok "pr: lists a CLOSED URL from an earlier round: the new OPEN one -> 0" "$(run "$TMP/old.md" "$U/5")" "rc=0 "
ok "…only the URL about to be written is read" "$(grep -c 'pull' "$TMP/ghcalls"):$(grep -c 'number: 3' "$TMP/ghcalls")" 1:0

echo
echo "== drafts: --preview only against a preview: <url> line in # Notes =="
ok "a draft -> 1"                        "$(run "$T" "$U/4")" "rc=1 in-review not written: $U/4 DRAFT"
ok "a draft with --preview, no preview: line -> 1" "$(run "$T" "$U/4" --preview)" "rc=1 in-review not written: $U/4 DRAFT"
task "$TMP/pv.md" "" "* 2026-12-05T00:00:00Z preview: $U/4"$'\n'
ok "a draft with --preview and its preview: line -> 0" "$(run "$TMP/pv.md" --preview "$U/4")" "rc=0 "
ok "…the same draft without --preview -> 1" "$(run "$TMP/pv.md" "$U/4")" "rc=1 in-review not written: $U/4 DRAFT"
task "$TMP/pv40.md" "" "* preview: $U/40"$'\n'
ok "a preview: line for another URL (…/40) does not cover …/4" "$(run "$TMP/pv40.md" "$U/4" --preview)" "rc=1 in-review not written: $U/4 DRAFT"
ok "a preview: line outside # Notes does not count" "$(run "$T" "$U/4" --preview | cut -c1-4)" "rc=1"

echo
echo "== the Notes line is printed once per <pr> <state> =="
task "$TMP/seen.md" "" "* 2026-12-05T00:00:00Z in-review not written: $U/3 CLOSED"$'\n'
ok "already noted: exit 1, nothing printed" "$(run "$TMP/seen.md" "$U/3")" "rc=1 "
ok "…a new state for another PR still prints" "$(run "$TMP/seen.md" "$U/3" "$U/4")" "rc=1 in-review not written: $U/4 DRAFT"
task "$TMP/seen2.md" "" "* in-review not written: $U/30 CLOSED"$'\n'
ok "a note for …/30 does not silence …/3" "$(run "$TMP/seen2.md" "$U/3")" "rc=1 in-review not written: $U/3 CLOSED"
ok "the script has no gh call of its own" "$(grep -cE '(^|[^-])gh ' "$CHK")" 0

echo
echo "== the check runs before every in-review write, and names exit 1/2 =="
flat() { tr '\n' ' ' | tr -s ' '; }
wbr() { awk '/^### Write back the result$/{on=1;next} /^### /{on=0} on' "$1" | flat; }
CORE="$(wbr "$REPO/plugin/seed/CONVENTIONS.md")"; CONV="$(wbr "$REPO/plugin/seed/conventions/rounds.md")"
S4="$(awk 'index($0, "4. **Advance") == 1 {on=1} on' "$REPO/plugin/tick-steps/step-4-advance.md" | sed -n '1,12p' | flat)"
STEP5="$(awk '/^5\. /{on=1} /^6\. /{on=0} on' "$REPO/plugin/agents/software-engineer.md" | flat)"
for want in '**Run `scripts/pr-state-check.sh <task-doc> <pr-url>...` first**: exit 0 writes `pr:` and `status: in-review`, **1 or 2 neither**' \
            'when the task carries `open_caveats:` or `pr-state-check.sh` refuses'; do
  ok "CONVENTIONS.md core says: $want" "$(grep -qF -- "$want" <<<"$CORE" && echo yes || echo no)" yes
done
ok "the four sections were extractable" "$([ -n "$CORE" ] && [ -n "$CONV" ] && [ -n "$S4" ] && [ -n "$STEP5" ] && echo yes)" yes
for want in '**Every `in-review` write runs `scripts/pr-state-check.sh <task-doc> <pr-url>...` first**' \
            'or 2 (unknown): write neither `status:` nor `pr:`**' '`in-review not written: <pr> <state>`' \
            'preview: <url>'; do
  ok "conventions/rounds.md says: $want" "$(grep -qF -- "$want" <<<"$CONV" && echo yes || echo no)" yes
done
ok "step 4: the check, then the write" \
   "$(grep -qF 'pr-state-check.sh <task-doc> <url>...` on them first, and only on exit 0 append them to the `pr` list and set `status: in-review`' <<<"$S4" && echo yes || echo no)" yes
ok "step 4: exit 1 or 2 writes neither, adds the Notes line" \
   "$(grep -qF 'On exit 1 or 2 write neither: add each line it prints as a `# Notes` line, `in-review not written: <pr> <state>`' <<<"$S4" && echo yes || echo no)" yes
ok "software-engineer: the check before pr: at gh pr ready" \
   "$(grep -qF '**Run `gh pr ready` only once install/build/lint/test are green** (check `package.json`, `Makefile`, CI config), **and only then, once `pr-state-check.sh <task-doc> <url>` exits 0, write the URL to `pr:`** (exit 1 or 2: neither `pr:` nor `status:`' <<<"$STEP5" && echo yes || echo no)" yes

echo
ok "exactly 40 assertions ran" "$((pass+fail))" 40
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
