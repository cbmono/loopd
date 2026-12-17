#!/usr/bin/env bash
#
# resolve-threads.test.sh — plugin/scripts/resolve-threads.sh against a gh stub: a fixed thread gets resolveReviewThread,
# a human thread one marker reply and no mutation (none again on a rerun), an already-resolved thread nothing, a declined
# thread resolves only for a bot outside requiredReviewers; a fix off the head, a failed mutation mid-list, an
# unreadable, moved or over-100 read; --audit over review-next.sh's thread record.
set -uo pipefail
unset CDPATH
REPO="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/resolve-threads.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %-66s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %-66s\n        got:  %s\n        want: %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}

S="$TMP/scripts"; FIX="$TMP/fix"; B="$TMP/bundle"; mkdir -p "$S" "$FIX" "$TMP/bin" "$B"
cp "$REPO/plugin/scripts/resolve-threads.sh" "$S/"; mkdir -p "$S/lib"; cp "$REPO/plugin/scripts/lib/thread-mark.jq" "$S/lib/"
printf '#!/usr/bin/env bash\necho "— example-user-007-dev"\n' > "$S/role-signature.sh"
printf '#!/usr/bin/env bash\n[ "$3" = --required ] || exit 9\n[ ! -f "%s/required_fail" ] || exit 2\ncat "%s/required" 2>/dev/null || exit 1\n' "$FIX" "$FIX" > "$S/resolve-reviewer.sh"
printf '{}\n' > "$B/instance.config.json"
H=1111111111111111111111111111111111111111; F=2222222; G=3333333
cat > "$TMP/bin/gh" <<EOF
#!/usr/bin/env bash
FIX="$FIX"
jqf=""; q=""; t=""; args=("\$@")
for ((i = 0; i < \$#; i++)); do
  case "\${args[i]}" in --jq) jqf="\${args[i+1]}" ;; query=*) q="\${args[i]#query=}" ;; t=*) t="\${args[i]#t=}" ;; esac
done
out() { if [ -n "\$jqf" ]; then jq -r "\$jqf"; else cat; fi; }
case "\$2" in
  graphql)
    case "\$q" in
      *resolveReviewThread*) echo "resolve \$t" >> "\$FIX/log"; [ ! -f "\$FIX/fail_\$t" ] || exit 1
        echo '{"data":{"resolveReviewThread":{"thread":{"isResolved":true}}}}' | out ;;
      *addPullRequestReviewThreadReply*) echo "reply \$t" >> "\$FIX/log"
        [ ! -f "\$FIX/failreply_\$t" ] || exit 1
        echo '{"data":{"addPullRequestReviewThreadReply":{"comment":{"id":"C1"}}}}' | out ;;
      *reviewThreads*) [ -f "\$FIX/threads" ] || exit 1; cat "\$FIX/threads" ;;
      *) exit 1 ;;
    esac ;;
  */compare/*) b="\${2##*/compare/}"; f="\$FIX/compare_\${b%%...*}"
    [ -f "\$f" ] || { echo '{"message":"Not Found","status":"404"}'; exit 1; }
    [ "\$(cat "\$f")" != unreadable ] || exit 1
    jq -n --arg s "\$(cat "\$f")" '{status:\$s}' | out ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$S"/*.sh "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"

thread() { # <id> <resolved> <login> <typename> [marker reply body] [comment total]
  jq -cn --arg i "$1" --argjson r "$2" --arg l "$3" --arg k "$4" --arg m "${5:-}" --arg c "${6:-}" '{id:$i, isResolved:$r,
    comments:{totalCount:(if $c != "" then ($c | tonumber) elif $m == "" then 1 else 2 end), nodes:([{url:("https://example.invalid/t/" + $i), body:"look",
      author:{__typename:$k, login:$l}}] + (if $m == "" then [] else [{url:("https://example.invalid/r/" + $i), body:$m,
      author:{__typename:"User", login:"dev"}}] end))}}'
}
threads() { # [head] [total] <thread-json>...
  local h="$H" n=""; case "${1:-}" in [0-9a-f]*[0-9a-f]) h="$1"; shift ;; esac
  case "${1:-}" in [0-9]*) n="$1"; shift ;; esac
  jq -n --arg h "$h" --arg n "$n" '{data:{repository:{pullRequest:{headRefOid:$h, author:{login:"dev"},
    reviewThreads:{totalCount:(if $n == "" then ($ARGS.positional | length) else ($n | tonumber) end),
    nodes:[$ARGS.positional[] | fromjson]}}}}}' --args "$@" > "$FIX/threads"
}
run() { rm -f "$FIX/log"; printf '%b' "$1" | "$S/resolve-threads.sh" 42 --repo acme/widgets --head "$H" --role software-engineer --instance "$B" 2>/dev/null; echo "rc=$?"; }
log() { [ -f "$FIX/log" ] && tr '\n' ' ' < "$FIX/log" | sed 's/ $//' || echo none; }
U=https://example.invalid/t

echo "== a fixed thread resolves; a human thread stays open =="
echo ahead > "$FIX/compare_$F"; echo diverged > "$FIX/compare_$G"
threads "$(thread T1 false coderabbitai Bot)" "$(thread T2 false example-user-008 User)"
ok "fixed, sha on the head -> resolveReviewThread" "$(run "$U/T1 fixed $F\n")/$(log)" "resolved $U/T1"$'\n'"rc=0/resolve T1"
ok "human -> one marker reply, no mutation, left open with its Q" "$(run "$U/T2 human Q2\n")/$(log)" "left-open $U/T2 Q2"$'\n'"rc=0/reply T2"
threads "$(thread T2 false example-user-008 User $'Left open.\n<!-- loopd-thread: Q2 -->')"
ok "…a rerun posts no second marker reply" "$(run "$U/T2 human Q2\n")/$(log)" "left-open $U/T2 Q2"$'\n'"rc=0/none"
threads "$(thread T2 false example-user-008 User $'<!-- loopd-thread: Q2 -->' | jq -c '.comments.nodes[1].author.login = "example-user-008"')"
ok "…a marker by anyone but the PR author is not one" "$(run "$U/T2 human Q2\n")/$(log)" "left-open $U/T2 Q2"$'\n'"rc=0/reply T2"
threads "$(thread T2 false example-user-008 User $'Left open.\n<!-- loopd-thread: Q2 -->')"
ok "…the marker reply's own URL names the thread too" "$(run "https://example.invalid/r/T2 human Q2\n")" "left-open https://example.invalid/r/T2 Q2"$'\n'"rc=0"

echo "== already resolved, off the head, not found =="
threads "$(thread T1 true coderabbitai Bot)" "$(thread T3 false coderabbitai Bot)"
ok "already resolved -> no mutation" "$(run "$U/T1 fixed $F\n")/$(log)" "resolved $U/T1"$'\n'"rc=0/none"
ok "fix sha not on the head -> left-open fix-not-on-head, exit 1" "$(run "$U/T3 fixed $G\n")/$(log)" "left-open $U/T3 fix-not-on-head"$'\n'"rc=1/none"
ok "a URL in no thread -> left-open not-found, exit 1" "$(run "$U/T9 fixed $F\n")" "left-open $U/T9 not-found"$'\n'"rc=1"

echo "== declined: a bot's resolves, a human's or a required login's stays open =="
threads "$(thread T4 false coderabbitai Bot)" "$(thread T5 false example-user-008 User)" "$(thread T6 false klaus[bot] Bot)"
ok "answered on a bot thread -> reply, resolve, resolved declined" "$(run "$U/T4 answered out of scope\n")/$(log)" "resolved $U/T4 declined"$'\n'"rc=0/reply T4 resolve T4"
ok "answered on a human thread -> reply, left-open declined" "$(run "$U/T5 answered out of scope\n")/$(log)" "left-open $U/T5 declined"$'\n'"rc=0/reply T5"
printf 'klaus\n' > "$FIX/required"
ok "answered on a requiredReviewers bot's thread -> left-open declined" "$(run "$U/T6 answered no\n")/$(log)" "left-open $U/T6 declined"$'\n'"rc=0/reply T6"
rm -f "$FIX/required"

echo "== a rerun, a pushback, a fix after a decline, an unpushed fix =="
threads "$(thread T5 false example-user-008 User $'Out of scope.\n<!-- loopd-thread: declined -->')"
ok "answered again, the decline still the newest reply -> no second reply" "$(run "$U/T5 answered out of scope\n")/$(log)" "left-open $U/T5 declined"$'\n'"rc=0/none"
threads "$(thread T5 false example-user-008 User $'Out of scope.\n<!-- loopd-thread: declined -->' | jq -c '.comments.nodes += [{url:"https://example.invalid/r2/T5", body:"I disagree", author:{__typename:"User", login:"example-user-008"}}] | .comments.totalCount = 3')"
ok "…the reviewer pushed back -> the new reason is posted" "$(run "$U/T5 answered still out of scope\n")/$(log)" "left-open $U/T5 declined"$'\n'"rc=0/reply T5"
threads "$(thread T4 false coderabbitai Bot $'Out of scope.\n<!-- loopd-thread: declined -->')"
ok "fixed after a decline -> a fixed marker reply, then resolved" "$(run "$U/T4 fixed $F\n")/$(log)" "resolved $U/T4"$'\n'"rc=0/reply T4 resolve T4"
threads "$(thread T4 false coderabbitai Bot)"
ok "a fix sha never pushed (compare 404) -> left-open fix-not-on-head" "$(run "$U/T4 fixed 4444444\n$U/T4 fixed $F\n")/$(log)" "left-open $U/T4 fix-not-on-head"$'\n'"resolved $U/T4"$'\n'"rc=1/resolve T4"

echo "== unknown is never resolved =="
threads "$(thread T1 false coderabbitai Bot)" "$(thread T7 false coderabbitai Bot)" "$(thread T8 false coderabbitai Bot)"
touch "$FIX/fail_T7"
ok "a mutation failing mid-list -> exit 2, earlier lines stand" "$(run "$U/T1 fixed $F\n$U/T7 fixed $F\n$U/T8 fixed $F\n")/$(log)" "resolved $U/T1"$'\n'"rc=2/resolve T1 resolve T7"
rm -f "$FIX/fail_T7" "$FIX/threads"
ok "an unreadable thread list -> exit 2, nothing written" "$(run "$U/T1 fixed $F\n")/$(log)" "rc=2/none"
threads 4444444444444444444444444444444444444444 "$(thread T1 false coderabbitai Bot)"
ok "the head moved -> exit 2" "$(run "$U/T1 fixed $F\n")/$(log)" "rc=2/none"
threads 101 "$(thread T1 false coderabbitai Bot)"
ok "over 100 threads -> exit 2" "$(run "$U/T1 fixed $F\n")/$(log)" "rc=2/none"
threads "$(thread T1 false coderabbitai Bot)"
ok "a malformed line -> exit 2 before any write" "$(run "$U/T1 fixed $F\n$U/T1 maybe\n")/$(log)" "rc=2/none"
ok "no --role -> exit 2" "$(printf '%s\n' "$U/T1 fixed $F" | "$S/resolve-threads.sh" 42 --repo acme/widgets --head "$H" --instance "$B" >/dev/null 2>&1; echo $?)" 2
echo unreadable > "$FIX/compare_5555555"
ok "an unreadable compare -> exit 2, no mutation" "$(run "$U/T1 fixed 5555555\n")/$(log)" "rc=2/none"
touch "$FIX/failreply_T1"
ok "a failed reply -> exit 2" "$(run "$U/T1 human Q4\n")/$(log)" "rc=2/reply T1"
rm -f "$FIX/failreply_T1"
threads "$(thread T1 false coderabbitai Bot "" 101)"
ok "a thread with over 100 comments -> exit 2" "$(run "$U/T1 fixed $F\n")/$(log)" "rc=2/none"
threads "$(thread T4 false coderabbitai Bot)"; touch "$FIX/required_fail"
ok "requiredReviewers unreadable -> exit 2 before the decline reply" "$(run "$U/T4 answered no\n")/$(log)" "rc=2/none"
rm -f "$FIX/required_fail"

echo "== --audit reads review-next.sh's thread record =="
R="$B/.loopd/.pr-cache"; mkdir -p "$R"
printf 'head %s\nthread: %s/T1 -\nthread: %s/T2 Q2\nthread: %s/T5 declined\n' "$H" "$U" "$U" "$U" > "$R/threads_acme_widgets_42.txt"
au() { "$S/resolve-threads.sh" --audit 42 --repo acme/widgets --head "$1" --instance "$B" 2>/dev/null; echo "rc=$?"; }
ok "one note line naming the unmarked thread only" "$(au "$H")" "note: 1 review thread(s) left open at 1111111 with no marker reply and no Q<n>: $U/T1"$'\n'"rc=0"
ok "a record at another head -> exit 2" "$(au 4444444444444444444444444444444444444444)" "rc=2"
printf 'head %s\nthread: %s/T2 Q2\n' "$H" "$U" > "$R/threads_acme_widgets_42.txt"
ok "every open thread marked -> no line" "$(au "$H")" "rc=0"

echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
