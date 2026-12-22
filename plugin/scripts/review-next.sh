#!/usr/bin/env bash
#
# review-next.sh — what the tick does next on one in-review PR. One answer on stdout:
# dispatch-qa · request-review · implementer-round · rebase-round · merge-path · hold.
#
#   Usage: review-next.sh <pr> [--repo <o>/<n>] [--head <sha>] [--record <task-doc>] [--instance <bundle>] [--clear | --merge-row <task-path>]
#          review-next.sh --decide rc=<0-8> class=<placeholder|declined|-> crr=<n> qar=<n> \
#                         crd=<n> qad=<n> qlast=<none|pass|fail|unknown> qhead=<yes|no> qrec=<yes|no|gone|spent> thr=<n|unknown> [thq=<n>] \
#                         rk=<coderabbit|configured|qa|list|required> rl=<login> req=<no|yes|expired> cr=<on|off> [mode=all|first rv=…] [rq=… hd=<sha>]
#          review-next.sh --verdict <login> <40-hex head>   (the reviews pages on stdin)
#
# Exit 0 decided · 2 unknown input (stdout still `hold`). The same answer under gated and yolo.
# rk, rl: resolve-reviewer.sh's kind and login. req (configured only): its trigger at this head is
# absent, younger or older than reviewerWaitMinutes, by host times; REVIEW_NEXT_NOW (epoch) overrides now.
# A `slack:#<channel>` trigger is never commented: its `trigger:` line on stderr is slack-trigger.sh's to run, and req is
# timed from that script's marker on the PR (slack-state.sh), across heads; a failed post holds (req yes) until its `do` entry is answered, in first mode until its wait has passed.
# crr: a configured non-CodeRabbit login's own cap — its `rounds`, else coderabbitRounds, else 1 where that is 0.
# rv=<login>:<rc>:<req> per listed reviewer, req `spent` past its own cap with no review at the head; in first mode only
# after a round ran, a cap of 0 with no round `expired`.
# mode=first (resolve-reviewer.sh --mode): any listed review at the head clears, and resolve-reviewer.sh --next picks
# whom to ask in list order, passing one expired, failed-and-expired (Slack `owed`) or `unrunnable` (--runnable `no`).
# rk=required (`requiredReviewers`), rq=<login>:<author|missing|unread|changes|capped|threads|fail|past|head> per login: holds with
# `waiting on review from <login>` until each has a round at any head, with no trigger, no wait-out and no QA. A login passes
# only where its latest APPROVED or CHANGES_REQUESTED by submitted_at is APPROVED at --head (`--verdict`; COMMENTED ignored,
# a tie refuses); none there is past, `waiting on <login> at <sha7>` (hd=). CHANGES_REQUESTED at the head is implementer-round;
# REQ_CAP (3) heads carrying one, with no pass at the head, is capped: hold for the owner. An open thread or failed okf-verdict there is implementer-round,
# else merge-path. --merge-row prints `--held <task-path>=review-missing <link>` and a `--note`: capped at once; missing or the
# author once reviewerWaitMinutes have passed since its last ready-for-review, else its createdAt; past since the head's
# push (exit 1, nothing before). --clear prints required-head and records each login's `verdict=review:<id>` on the receipt.
# `--verdict <login> <head>`: the /pulls/{n}/reviews pages on stdin -> `<pass|changes|older|none|tie> <id> <commit> <CR heads>`.
# cr (qa only): off where only the off rule made the repo qa — never an explicit "qa" entry. off never asks
# CodeRabbit, yet its review at the head clears and a PR it reviewed or is processing keeps its CodeRabbit state.
# A --head of 7-39 hex is expanded to the PR's head it prefixes; anything else not 40 hex is unknown.
# merge-path needs thr=0 (review-clearance.sh --threads; absent/unknown holds). A thread round (never one with a QA FAIL at the head)
# holds while thq, the open threads whose resolve-threads.sh marker is `declined` (a bot's only for a requiredReviewers login) or a
# Q<n> open in --record or the --merge-row task (fold-answers.sh --list),
# equals thr; --merge-row then prints `--held <task-path>=threads-waiting <link>` and a `--note` per thread. The default mode keeps
# the read for resolve-threads.sh --audit. --merge-row: build-awaiting.sh's
# arguments, one per line — `--merge`, `--held` (merge-hold.sh: 1 live or hand-off, 2 unknown) and `--note` — or nothing (1, 2);
# a `--merge` value is `<link> · head <sha judged>` (merge-line.sh pins it) and carries `pr-body-clearance.sh --tally`'s criteria line as a `--note`, `criteria: unknown` when it prints none,
# then each `dependent-prs.sh` line (`dependent PR <link> will be retargeted on merge`, `dependent PRs: unknown`), then each
# thread resolve-threads.sh resolved as declined (`declined, resolved without a fix: <url>`).
# `--clear` (required-checks.sh): may this head merge with no review at it? 0 yes — prints and
# records last-round|qa-head|qa-zero|zero-zero (required-head: a pass at it) — · 1 hold, the reason on stderr · 2 unknown.
# last-round measures the compare since the reviewed commit in the PR's own files only — its files at the head (pulls/<n>/files)
# and at the reviewed commit (compare <base>...<reviewed>), so a file the fix reverts counts: base-only files count 0.
# A hold from unread threads or reviewer state says `cause: threads-unread|reviewer-unread` on stderr; the default
# mode marks those and unread input with step4-hold.sh (`bound: …` on stderr at its bound), clearing on any other answer.
# qrec (qa-dispatch.sh state): a QA record at the head, live or unread (yes), its session ended with no verdict (gone: one more
# dispatch) or a 2nd one did (spent: hold; with --record, qa-dispatch.sh owe files its `do` entry, `owed Q<n>` on stderr).
# A merge-path whose base is not the default branch is never merge-path, in any mode (judge): hold while an open same-repo PR
# has that base as its head (a step4-hold.sh quota mark retries it), implementer-round once a merged one has (with --record
# counted by stall-counter.sh: the 2nd is `hold`, `stalled: commit …` on stderr), else hold for the owner; --merge-row then
# prints `--held <task-path>=base-open|base-not-default <link>` and the branch names as a `--note` (exit 1).
# Reasoning and the table: step-4-advance.md → "What next on a PR" and its merge-path row.
set -uo pipefail
unset CDPATH
REQ_CAP=3

verdict_of() { # <login> <head> — stdin: /pulls/{n}/reviews pages -> `<state> <review id> <commit> <CR heads>`, tab-separated
  jq -rs --arg l "$1" --arg h "$2" '
    if all(.[]; type == "array") then . else error("not review pages") end
    | [.[][] | objects | select((.user.login // "" | ascii_downcase | sub("\\[bot\\]$"; "")) == $l)
      | select(.state == "APPROVED" or .state == "CHANGES_REQUESTED")] as $v
    | ([$v[] | select(.state == "CHANGES_REQUESTED") | .commit_id] | unique | length) as $n
    | ($v | sort_by(.submitted_at // "")) as $s
    | if ($s | length) == 0 then ["none", "-", "-"]
      elif ($s | length) > 1 and ($s[-1].submitted_at // "") == ($s[-2].submitted_at // "") then ["tie", "-", "-"]
      elif $s[-1].commit_id != $h then ["older", ($s[-1].id | tostring), ($s[-1].commit_id // "-")]
      elif $s[-1].state == "APPROVED" then ["pass", ($s[-1].id | tostring), $h]
      else ["changes", ($s[-1].id | tostring), $h] end
    | . + [($n | tostring)] | @tsv'
}

decide() {
  local rc="" class="-" crr="" qar="" crd="" qad="" qlast="none" qhead="no" qrec="no" thr="unknown" thq=0 kv
  local rk="coderabbit" rl="" req="no" cr="on" noask="" rn rvs="" mode="all" rqs="" hd=""
  for kv in "$@"; do
    case "$kv" in
      rc=*) rc="${kv#*=}" ;; class=*) class="${kv#*=}" ;; crr=*) crr="${kv#*=}" ;;
      qar=*) qar="${kv#*=}" ;; crd=*) crd="${kv#*=}" ;; qad=*) qad="${kv#*=}" ;;
      qlast=*) qlast="${kv#*=}" ;; qhead=*) qhead="${kv#*=}" ;; qrec=*) qrec="${kv#*=}" ;;
      thr=*) thr="${kv#*=}" ;; thq=*) thq="${kv#*=}" ;; rk=*) rk="${kv#*=}" ;; rl=*) rl="${kv#*=}" ;; req=*) req="${kv#*=}" ;;
      cr=*) cr="${kv#*=}" ;; mode=*) mode="${kv#*=}" ;; hd=*) hd="${kv#*=}" ;;
      rv=*) rvs="$rvs ${kv#rv=}" ;;
      rq=*) rqs="$rqs ${kv#rq=}" ;;
      *) echo "review-next: unknown fact '$kv'" >&2; echo hold; return 2 ;;
    esac
  done
  case "$rc" in [0-8]) ;; *) echo "review-next: rc must be 0-8" >&2; echo hold; return 2 ;; esac
  local n
  for n in "$crr" "$qar" "$crd" "$qad" "$thq"; do
    case "$n" in ''|*[!0-9]*) echo "review-next: crr, qar, crd, qad and thq must be integers" >&2; echo hold; return 2 ;; esac
  done
  case "$thr" in unknown) ;; ''|*[!0-9]*) echo "review-next: thr must be an integer or unknown" >&2; echo hold; return 2 ;; esac
  case "$qrec" in yes|no|gone|spent) ;; *) echo "review-next: qrec must be yes|no|gone|spent" >&2; echo hold; return 2 ;; esac
  case "$rk:$req" in coderabbit:no|qa:no|list:no|required:no|configured:no|configured:yes|configured:expired) ;;
    *) echo "review-next: rk must be coderabbit|configured|qa|list|required, and req no|yes|expired (configured only)" >&2; echo hold; return 2 ;; esac
  local v nrv=0
  for v in $rvs; do
    [[ "$v" =~ ^[A-Za-z0-9-]+:[0-8]:(no|yes|expired|spent|unrunnable)$ ]] || nrv=-99; nrv=$((nrv + 1))
  done
  { [ "$rk" = list ] && { [ "$nrv" -ge 2 ] || case "$rc" in 2|7) [ "$nrv" -eq 0 ] ;; *) false ;; esac; }; } \
    || { [ "$rk" != list ] && [ "$nrv" -eq 0 ]; } || { echo "review-next: rk=list needs two or more rv=<login>:<0-8>:<no|yes|expired|spent>, and rv needs rk=list" >&2; echo hold; return 2; }
  local nrq=0
  for v in $rqs; do
    [[ "$v" =~ ^[A-Za-z0-9-]+:(author|missing|unread|changes|capped|threads|fail|past|head)$ ]] || nrq=-99; nrq=$((nrq + 1))
  done
  { [ "$rk" = required ] && { [ "$nrq" -ge 1 ] || case "$rc" in 2|7) [ "$nrq" -eq 0 ] ;; *) false ;; esac; }; } \
    || { [ "$rk" != required ] && [ "$nrq" -eq 0 ]; } || { echo "review-next: rk=required needs one or more rq=<login>:<state>, and rq needs rk=required" >&2; echo hold; return 2; }
  case "$rl" in *[!A-Za-z0-9-]*) echo "review-next: rl must be a login" >&2; echo hold; return 2 ;; esac
  [ -z "$hd" ] || [[ "$hd" =~ ^[0-9a-f]{7,40}$ ]] || { echo "review-next: hd must be 7-40 lowercase hex" >&2; echo hold; return 2; }
  case "$mode:$rk" in all:*|first:list) ;; *) echo "review-next: mode must be all, or first with rk=list" >&2; echo hold; return 2 ;; esac
  case "$rk:$cr" in *:on|qa:off|configured:off) ;;
    *) echo "review-next: cr must be on, or off with rk qa|configured" >&2; echo hold; return 2 ;; esac
  if [ "$rk:$cr" = qa:off ] && { [ "$crd" -ge 1 ] || case "$rc" in 0|1|5) true ;; *) false ;; esac; }; then
    rk=coderabbit; noask=yes
  fi
  rn="CodeRabbit"; [ "$rk" != configured ] || [ -z "$rl" ] || rn="$rl"

  # NEXT_KIND is the merge-path kind --clear acts on: review (at the head), qa-head (a QA pass at
  # the head), last-round-coderabbit, last-round-qa, qa-zero or zero-zero.
  say() {
    local a="$1" why="$2" k="${3:-}" c="${4:-}" t="${5:-}"
    if [ "$a" = merge-path ]; then
      case "$thr" in
        0) ;;
        unknown) a=hold; k=""; c=threads-unread; why="$why, but the review threads are unread (unknown)" ;;
        *) a=implementer-round; k=""; t=thread; why="$why, but $thr unresolved review thread(s) not by the PR author are open: fix or answer, then resolve each" ;;
      esac
    fi
    if [ "$a:$t" = implementer-round:thread ] && [ "$thr" != unknown ] && [ "$thr" -gt 0 ] && [ "$thq" -ge "$thr" ] \
       && [ "$qhead:$qlast" != yes:fail ]; then
      a=hold; k=""; THR_WAIT=yes; why="$why; every one of the $thr open thread(s) waits on an open Q<n> or its reviewer after a decline"
    fi
    echo "review-next: $why" >&2; [ -z "$c" ] || echo "review-next: cause: $c" >&2
    echo "$a"; NEXT_ANSWER="$a"; NEXT_KIND="$k"; NEXT_CAUSE="$c"
  }
  listed() {
    local v l r q t threads="" unread="" need="" waiting="" gone=""
    for v in $rvs; do
      l="${v%%:*}"; r="${v#*:}"; q="${r#*:}"; r="${r%%:*}"
      case "$r:$q" in
        0:*) ;;
        6:*) threads="$threads $l" ;;
        2:*) unread="$unread $l" ;;
        5:*|*:expired|*:spent|*:unrunnable) gone="$gone $l" ;;
        [348]:no) need="$need $l" ;;
        *) waiting="$waiting $l" ;;
      esac
    done
    [ -z "$threads" ] || { say implementer-round "threads of$threads are open at the head (exit 6): address them, then merge" "" "" thread; return; }
    [ -z "$unread" ] || { say hold "reviewer state of$unread is unreadable (exit 2)" "" reviewer-unread; return; }
    if [ -n "$need" ]; then
      for l in $need; do
        t="$(printf '%s\n' "${LIST_TRIG:-}" | awk -F '\t' -v l="$l" '$1 == l { print $2; exit }')"
        [ -z "$t" ] || echo "review-next: trigger: $t" >&2
      done
      say request-review "no review at this head from$need: post each one's trigger once"; return
    fi
    [ -z "$gone" ] || replaced "$gone" || return
    [ -z "$waiting" ] || { say hold "asked at this head and not reviewed yet:$waiting"; return; }
    if [ -n "$gone" ]; then say merge-path "every listed reviewer reviewed the head or QA passed it for$gone" qa-head
    else say merge-path "every listed reviewer reviewed the head" review; fi
  }
  replaced() { # <" login…"> — 0 once QA passed the head for them, else 1 after saying the answer
    [ "$qar" -gt 0 ] || { say hold "${1# } not reviewed at this head within its wait or rounds and qaRounds is 0: hold for the human"; return 1; }
    [ "$qlast" != unknown ] || { say hold "QA round $qad is inconclusive or unreadable (open threads?); surface it"; return 1; }
    if [ "$qhead" = yes ]; then
      [ "$qlast" = pass ] || { say implementer-round "QA round $qad found problems at the head, no fix yet"; return 1; }
      return 0
    elif [ "$qrec" = yes ]; then say hold "a QA round is in flight at this head"
    elif [ "$qrec" = spent ]; then QA_SPENT=yes; say hold "a second qa-reviewer session at this head ended with no verdict: hold for the human"
    elif [ "$qrec" = gone ]; then say dispatch-qa "the qa-reviewer session at this head ended with no verdict: one more round replaces${1}"
    elif [ "$qad" -ge "$qar" ]; then say hold "QA reached qaRounds ($qar) and$1 has no review at this head: hold for the human"
    else say dispatch-qa "${1# } not reviewed at this head within its wait or rounds: one qa-reviewer round replaces it"; fi
    return 1
  }
  needed() {
    local v author="" missing="" unread="" block="" past="" capped="" t=thread
    for v in $rqs; do
      case "${v#*:}" in
        author) author="$author, ${v%%:*}" ;; missing) missing="$missing, ${v%%:*}" ;; unread) unread="$unread, ${v%%:*}" ;;
        capped) capped="$capped, ${v%%:*}" ;;
        changes) block="$block, ${v%%:*} requested changes at the head"; t="" ;;
        threads) block="$block, ${v%%:*}'s threads are open" ;;
        fail) block="$block, ${v%%:*}'s last verdict at the head is not a pass"; t="" ;;
        past) past="$past, ${v%%:*}" ;;
      esac
    done
    if [ -n "$author" ]; then REQ_KIND=author
      REQ_HELD="required reviewer ${author#, } is the PR's author, and an author never reviews its own PR"; say hold "$REQ_HELD: hold for the owner"
    elif [ -n "$capped" ]; then REQ_KIND=capped
      REQ_HELD="required reviewer ${capped#, } requested changes at $REQ_CAP heads, the cap"; say hold "$REQ_HELD: hold for the owner"
    elif [ -n "$missing" ]; then REQ_KIND=missing; REQ_HELD="waiting on review from ${missing#, }"; say hold "$REQ_HELD"
    elif [ -n "$unread" ]; then say hold "reviewer state of ${unread#, } is unreadable" "" reviewer-unread
    elif [ -n "$block" ]; then say implementer-round "${block#, }: address it and every other open thread, then push" "" "" "$t"
    elif [ -n "$past" ]; then REQ_KIND=past
      REQ_HELD="no passing verdict from ${past#, }${hd:+ at ${hd:0:7}}"; say hold "waiting on ${past#, }${hd:+ at ${hd:0:7}}"
    else say merge-path "every required reviewer passed the head" required-head; fi
  }
  firsted() {
    local nx who t
    nx="$(bash "$HERE/resolve-reviewer.sh" --next $rvs 2>/dev/null)" \
      || { echo "review-next: resolve-reviewer.sh --next could not pick the next reviewer" >&2; echo hold; return 2; }
    who="${nx#*$'\t'}"
    case "$nx" in
      clear$'\t'*) say merge-path "$who reviewed the head" review ;;
      threads$'\t'*) say implementer-round "threads of $who are open at the head (exit 6): address them, then merge" "" "" thread ;;
      unread$'\t'*) say hold "reviewer state of $who is unreadable (exit 2)" "" reviewer-unread ;;
      last-round$'\t'*) say merge-path "past $who's last round" last-round-coderabbit ;;
      wait$'\t'*) say hold "asked and not reviewed yet: $who" ;;
      ask$'\t'*) t="$(printf '%s\n' "${LIST_TRIG:-}" | awk -F '\t' -v l="$who" '$1 == l { print $2; exit }')"
        [ -z "$t" ] || echo "review-next: trigger: $t" >&2
        say request-review "no review at this head; $who is the first available in list order: post its trigger once" ;;
      gone$'\t'*) ! replaced " $who" || say merge-path "QA passed the head for $who" qa-head ;;
      *) echo "review-next: reviewer --next answered '$nx'" >&2; echo hold; return 2 ;;
    esac
  }
  [ "$rc" = 7 ] && { say rebase-round "the PR conflicts (exit 7)"; return 0; }
  [ "$rc" = 2 ] && { say hold "reviewer state unreadable (exit 2)" "" reviewer-unread; return 0; }
  [ "$rk" != required ] || { needed; return 0; }
  [ "$rc" = 6 ] && { say implementer-round "$rn's threads are open at the head (exit 6): address them, then merge" "" "" thread; return 0; }
  [ "$rk" != list ] || [ "$mode" != first ] || { firsted; return; }
  [ "$rk" != list ] || { listed; return 0; }
  if [ "$rk" = qa ]; then
    [ "$qar" -eq 0 ] && { say hold "the repo resolves to qa-reviewer and qaRounds is 0: hold for the human"; return 0; }
  elif [ "$crr" -eq 0 ] && [ "$qar" -eq 0 ]; then say merge-path "coderabbitRounds and qaRounds are both 0" zero-zero; return 0
  fi

  local qa="" refused=""
  if [ "$rk" = qa ]; then qa="the repo resolves to qa-reviewer"
  elif [ "$crr" -eq 0 ] && [ "$qar" -ge 1 ]; then qa="coderabbitRounds is 0"
  elif [ "$rc" = 0 ]; then say merge-path "$rn reviewed the head (exit 0)" review; return 0
  elif { [ "$rc" = 5 ] || { [ "$rc" = 1 ] && [ "$class" = declined ]; }; } && [ "$crd" -lt "$crr" ]; then
    qa="$rn refused after $crd of $crr round(s)"; refused=yes
  elif [ "$req" = expired ] && [ "$crd" -lt "$crr" ] && case "$rc" in 3|4|8) true ;; *) false ;; esac; then
    [ "$qar" -eq 0 ] && [ "$qad" -eq 0 ] && { say hold "$rn has not reviewed within reviewerWaitMinutes of its trigger and qaRounds is 0: hold for the human"; return 0; }
    qa="$rn has not reviewed within reviewerWaitMinutes of its trigger at this head"
  elif [ -n "$noask" ] && [ "$crd" -lt "$crr" ] && case "$rc" in 3|4|8) true ;; *) false ;; esac; then
    qa="CodeRabbit is off, so its next round is not asked"
  elif [ "$qad" -ge 1 ] || [ "$qrec" != no ]; then qa="QA rounds already began on this PR"
  fi

  if [ -n "$qa" ]; then
    [ "$qlast" = unknown ] && { say hold "QA round $qad is inconclusive or unreadable (open threads?); surface it"; return 0; }
    if [ "$qhead" = yes ]; then
      [ "$qlast" = pass ] && { say merge-path "QA passed the head" qa-head; return 0; }
      say implementer-round "QA round $qad found problems at the head, no fix yet"; return 0
    fi
    [ "$qrec" = yes ] && { say hold "a QA round is in flight at this head"; return 0; }
    [ "$qrec" = spent ] && { QA_SPENT=yes; say hold "a second qa-reviewer session at this head ended with no verdict: hold for the human"; return 0; }
    [ "$qrec" = gone ] && { say dispatch-qa "the qa-reviewer session at this head ended with no verdict: one more round"; return 0; }
    [ "$qar" -eq 0 ] && [ -n "$refused" ] && [ "$qad" -eq 0 ] && { say merge-path "$qa and qaRounds is 0" qa-zero; return 0; }
    [ "$qad" -eq 0 ] && { say dispatch-qa "$qa"; return 0; }
    [ "$qlast" = pass ] && { say merge-path "QA stopped at its first pass" last-round-qa; return 0; }
    [ "$qad" -lt "$qar" ] && { say dispatch-qa "QA round $qad failed and a fix landed; round $((qad + 1)) of $qar"; return 0; }
    say merge-path "QA reached qaRounds ($qar)" last-round-qa; return 0
  fi

  if [ "$rk" = configured ]; then
    case "$rc" in 3|4|8)
      if [ "$crd" -ge "$crr" ]; then say merge-path "past $rn's last round ($crd of $crr)" last-round-coderabbit
      elif [ "$req" = yes ]; then say hold "$rn was asked at this head and has not reviewed yet (exit $rc)"
      else [ -z "${ONE_TRIG:-}" ] || echo "review-next: trigger: $ONE_TRIG" >&2
        say request-review "no $rn review at this head (exit $rc): post its trigger"; fi
      return 0 ;;
    esac
  fi
  case "$rc" in
    4|8) if [ "$crd" -lt "$crr" ]; then say request-review "no $rn review at this head (exit $rc)"
         else say merge-path "past $rn's last round ($crd of $crr)" last-round-coderabbit; fi ;;
    1) if [ "$class" = declined ] && [ "$crd" -ge 1 ]; then
         say merge-path "$rn refused after its last round ($crd of $crr)" last-round-coderabbit
       else say hold "$rn is still processing (exit 1, $class)"; fi ;;
    5) say merge-path "$rn refused after its last round ($crd of $crr)" last-round-coderabbit ;;
    *) say hold "no reviewer signal (exit $rc)" ;;
  esac
  return 0
}

HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
if [ "${1:-}" = "--decide" ]; then shift; decide "$@"; exit $?; fi
if [ "${1:-}" = "--verdict" ]; then
  [ $# = 3 ] && [[ "$2" =~ ^[a-z0-9-]+$ ]] && [[ "$3" =~ ^[0-9a-f]{40}$ ]] || { sed -n '6,10p' "$0" >&2; exit 2; }
  verdict_of "$2" "$3"; exit $?
fi

pr=""; repo=""; head=""; record=""; inst=""; clear=""; mrow=""
while [ $# -gt 0 ]; do
  case "$1" in
    --clear) clear=yes; shift ;;
    --repo|--head|--record|--instance|--merge-row)
      [ $# -ge 2 ] && [ -n "$2" ] || { sed -n '6,10p' "$0" >&2; exit 2; }
      case "$1" in --repo) repo="$2" ;; --head) head="$2" ;; --record) record="$2" ;; --instance) inst="$2" ;;
        --merge-row) mrow="$2" ;; esac
      shift 2 ;;
    -*) sed -n '6,10p' "$0" >&2; exit 2 ;;
    *) [ -z "$pr" ] || { sed -n '6,10p' "$0" >&2; exit 2; }; pr="$1"; shift ;;
  esac
done
[ -n "$pr" ] && { [ -z "$clear" ] || [ -z "$mrow" ]; } || { sed -n '6,10p' "$0" >&2; exit 2; }
hold_key() {
  local o="${nwo:-}" n="${num:-}"
  if [ -z "$n" ] || [ "$o" = "${url:-}" ]; then
    case "$pr" in
      http*/pull/*) o="$(printf '%s' "$pr" | sed -E 's#^https?://[^/]+/([^/]+/[^/]+)/pull/.*#\1#')"; n="${pr##*/pull/}"; n="${n%%[!0-9]*}" ;;
      *) o="$repo"; n="$pr" ;;
    esac
  fi
  printf '%s#%s' "$o" "$n" | grep -Eqx '[A-Za-z0-9._-]+/[A-Za-z0-9._-]+#[0-9]+' && printf '%s#%s' "$o" "$n"
}
mark() { # <cause|""> — the default mode only
  local k o
  [ -z "$clear$mrow" ] && [ -n "${D:-}" ] && k="$(hold_key)" || return 0
  if [ -n "$1" ]; then
    o="$("$D/step4-hold.sh" set unread "$k" --instance "$inst" 2>&1)"; [ -z "$o" ] || echo "review-next: $o" >&2
  else
    "$D/step4-hold.sh" clear unread "$k" --instance "$inst" 2>/dev/null
    "$D/step4-hold.sh" clear quota "$k" --instance "$inst" 2>/dev/null
  fi
  return 0
}
ref_text() { [[ "$1" =~ ^[A-Za-z0-9._/-]+$ ]] && printf '%s' "$1" || printf '(unprintable)'; }
based() { # <answer> <held reason> <why> — the answer in merge-path's place
  NEXT_ANSWER="$1"; NEXT_KIND=""; BASE_HELD="$2"; BASE_NOTE="$3"
  echo "review-next: $3" >&2
}
judge() { # <facts>... — decide(), then the base of a merge-path (D239, D240)
  local r base def cross b d q list n st mg ref hrepo open="" merged=""
  NEXT_ANSWER=""; NEXT_KIND=""; NEXT_CAUSE=""; REQ_HELD=""; REQ_KIND=""; BASE_HELD=""; BASE_NOTE=""; THR_WAIT=""
  decide "$@" >/dev/null; r=$?
  [ "$r" = 0 ] && [ "$NEXT_ANSWER" = merge-path ] || return "$r"
  base="$(printf '%s' "$meta" | cut -f6)"; cross="$(printf '%s' "$meta" | cut -f7)"
  [ -n "$base" ] || unknown "the PR's base branch is unreadable"
  def="$(gh api "repos/$nwo" --jq .default_branch 2>/dev/null)" && [ -n "$def" ] && [ "$def" != null ] \
    || unknown "the default branch of $nwo is unreadable"
  [ "$base" != "$def" ] || return 0
  b="$(ref_text "$base")"; d="$(ref_text "$def")"
  case "$cross" in
    true) based hold base-not-default "base is $b, not $d, and the head is in another repository: hold for the owner"; return 0 ;;
    false) ;;
    *) unknown "whether PR $num comes from another repository is unreadable" ;;
  esac
  q="$(jq -rn --arg o "${nwo%%/*}" --arg r "$base" '"\($o):\($r)" | @uri')" || unknown "the base branch name cannot be encoded"
  list="$(gh api "repos/$nwo/pulls?state=all&head=$q&per_page=100" --paginate \
          --jq '.[] | [(.number | tostring), (.state // ""), ((.merged_at // "") != "" | tostring),
                       (.head.ref // ""), (.head.repo.full_name // "" | ascii_downcase)] | @tsv' 2>/dev/null)" \
    || unknown "the PRs whose head is $b are unreadable"
  while IFS=$'\t' read -r n st mg ref hrepo; do
    [ "$ref" = "$base" ] && [ "$hrepo" = "$(printf '%s' "$nwo" | tr '[:upper:]' '[:lower:]')" ] && [ "$n" != "$num" ] || continue
    case "$n" in ''|*[!0-9]*) continue ;; esac
    case "$st:$mg" in open:*) open="${open:-$n}" ;; *:true) merged=yes ;; esac
  done <<<"$list"
  if [ -n "$open" ]; then
    based hold base-open "base is $b, not $d: stack in progress, waits for [${nwo##*/}#$open](${url%/pull/*}/pull/$open)"
  elif [ -n "$merged" ]; then
    based implementer-round base-not-default "base is $b, not $d: retarget to $d and rebase first"
  else
    based hold base-not-default "base is $b, not $d, and no merged PR has $b as its head: hold for the owner"
  fi
  return 0
}
decided() {
  local r k
  QA_SPENT=""; judge "$@"; r=$?
  [ "$r" = 0 ] || { NEXT_CAUSE=input-unread; NEXT_ANSWER=hold; }
  if [ "$BASE_HELD:$NEXT_ANSWER" = base-not-default:implementer-round ] && [ -n "$record" ]; then
    "$HERE/stall-counter.sh" record "$record" --blocker base-not-default >/dev/null 2>&1
    case $? in
      0) ;;
      1) NEXT_ANSWER=hold
         "$HERE/stall-counter.sh" escalate "$record" >/dev/null 2>&1 \
           && echo "review-next: stalled: a retarget round already ran at this base: commit $record" >&2 \
           || echo "review-next: stalled, and stall-counter.sh escalate could not write $record" >&2 ;;
      *) echo "review-next: the retarget round could not be counted in $record (stall-counter.sh)" >&2 ;;
    esac
  fi
  echo "$NEXT_ANSWER"
  mark "$NEXT_CAUSE"
  [ "$BASE_HELD" != base-open ] || ! k="$(hold_key)" || "$D/step4-hold.sh" set quota "$k" --instance "$inst" >/dev/null 2>&1
  if [ -n "$QA_SPENT" ] && [ -n "$record" ] && [ -z "$clear$mrow" ]; then
    local q
    q="$("$D/qa-dispatch.sh" owe --repo "$nwo" --pr "$num" --head "$head" --task "$record" --url "$url" --instance "$inst" 2>/dev/null)" \
      && echo "review-next: owed $q: commit $record" >&2 || echo "review-next: the do entry for the spent QA could not be written to $record" >&2
  fi
  exit "$r"
}
unknown() {
  echo "review-next: $1 — holding" >&2
  [ -n "$mrow" ] || { echo hold; mark input-unread; }
  exit 2
}
hold() { echo "review-next: hold for the human: $1" >&2; exit 1; }
[ -z "$head" ] || [[ "$head" =~ ^[0-9a-f]{7,40}$ ]] \
  || unknown "--head $(printf '%s' "$head" | tr -d '[:cntrl:]') is not 7-40 lowercase hex"

if [ -z "$inst" ]; then
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -f "$CLAUDE_PROJECT_DIR/instance.config.json" ]; then inst="$CLAUDE_PROJECT_DIR"
  else . "$HERE/bundle-paths.sh" && inst="$(ab_find_bundle "$PWD")" || inst="$PWD"; fi
fi
D="$HERE"
R=(); [ -n "$repo" ] && R=(--repo "$repo")

meta="$(gh pr view "$pr" ${R[@]+"${R[@]}"} --json url,number,headRefOid,headRefName,headRepository,headRepositoryOwner,baseRefName,isCrossRepository,author \
        --jq '[.url, (.number|tostring), .headRefOid, (.headRefName // "" | @uri),
               ((.headRepositoryOwner.login // "") + "/" + (.headRepository.name // "")),
               (.baseRefName // ""), (.isCrossRepository | tostring),
               (.author.login // "" | ascii_downcase | sub("^app/"; "") | sub("\\[bot\\]$"; ""))] | @tsv' 2>/dev/null)" || unknown "PR $pr is unreadable"
url="$(printf '%s' "$meta" | cut -f1)"; num="$(printf '%s' "$meta" | cut -f2)"
prhead="$(printf '%s' "$meta" | cut -f3)"
if [ -z "$head" ]; then head="$prhead"
elif [ "${#head}" -lt 40 ]; then
  case "$prhead" in "$head"?*) head="$prhead" ;; *) unknown "--head $head is not a prefix of the PR's head ${prhead:-(unread)}" ;; esac
fi
nwo="$(printf '%s' "$url" | sed -E 's#^https?://[^/]+/([^/]+/[^/]+)/pull/[0-9]+.*#\1#')"
[ -n "$num" ] && [ -n "$head" ] && [ "$nwo" != "$url" ] || unknown "PR $pr is unreadable"

crr="$(bash "$D/resolve-review-config.sh" --instance "$inst" coderabbitRounds)" || unknown "coderabbitRounds unreadable"
qar="$(bash "$D/resolve-review-config.sh" --instance "$inst" qaRounds)" || unknown "qaRounds unreadable"
rv="$(bash "$D/resolve-reviewer.sh" --instance "$inst" "$nwo" 2>/dev/null)" || {
  chans="$(bash "$D/slack-state.sh" channels --repo "$nwo" --instance "$inst" 2>/dev/null)"
  if [ -z "$clear$mrow" ] && [ -n "$chans" ]; then
    bash "$D/slack-state.sh" "$num" --repo "$nwo" --channel "${chans%%$'\n'*}" --instance "$inst" >/dev/null 2>&1
    if [ $? = 3 ]; then
      for c in $chans; do echo "review-next: trigger: slack:$c" >&2; done
      echo "review-next: the typed core cannot run here (no Python 3.15 or newer), so the Slack trigger of $nwo is slack-trigger.sh's do row" >&2
      echo request-review; exit 0
    fi
  fi
  unknown "the reviewer of $nwo is unresolved (resolve-reviewer.sh)"
}
IFS=$'\t' read -r rk rl trig wm rr <<<"$rv"
[ "$wm" != - ] || wm=""
cap() { # <login> <rounds field> -> the login's round cap
  case "$1" in coderabbit*) echo "$crr" ;; *) [ "${2:-$crr}" -ge 1 ] && echo "${2:-$crr}" || echo 1 ;; esac
}
NEED=""; [ "$rk" != required ] || NEED="$(printf '%s\n' "$rv" | awk -F '\t' '$1 == "required" { print $2 }')"
case "$rk" in coderabbit|qa|required) rl="" ;; configured) ;; *) unknown "resolve-reviewer.sh answered '$rk'" ;; esac
LIST_TRIG=""; MODE=all; RUN=""
if [ "$rk" != required ] && [ "$(printf '%s\n' "$rv" | grep -c .)" -gt 1 ]; then
  LIST_TRIG="$(printf '%s\n' "$rv" | awk -F '\t' '$1 == "configured" { print $2 "\t" $3 "\t" ($4 == "" ? "-" : $4) "\t" $5 }')"
  [ "$(printf '%s\n' "$LIST_TRIG" | grep -c .)" = "$(printf '%s\n' "$rv" | grep -c .)" ] \
    || unknown "resolve-reviewer.sh answered a list with a row that is not configured"
  rk=list; rl=""
  MODE="$(bash "$D/resolve-reviewer.sh" --instance "$inst" --mode "$nwo" 2>/dev/null)" || unknown "the order of $nwo's reviewers is unresolved (resolve-reviewer.sh --mode)"
  case "$MODE" in all) ;; first)
    RUN="$(bash "$D/resolve-reviewer.sh" --instance "$inst" --runnable "$nwo" 2>/dev/null)" \
      || unknown "whether $nwo's reviewers can run here is unresolved (resolve-reviewer.sh --runnable)" ;;
    *) unknown "resolve-reviewer.sh --mode answered '$MODE'" ;; esac
fi
ONE_TRIG=""; [ "$rk" != configured ] || case "$trig" in slack:*) ONE_TRIG="$trig" ;; esac
cr=on
if [ "$rk" = qa ]; then
  cr="$(bash "$D/resolve-reviewer.sh" --instance "$inst" --coderabbit "$nwo" 2>/dev/null)" \
    || unknown "whether CodeRabbit is off for $nwo is unresolved (resolve-reviewer.sh --coderabbit)"
  why="${cr#*$'\t'}"; cr="${cr%%$'\t'*}"
  case "$cr" in on|off) ;; *) unknown "resolve-reviewer.sh --coderabbit answered '$cr'" ;; esac
  if [ "$cr" = off ] && [ "$why" != "reviewers entry" ]; then
    bash "$D/resolve-reviewer.sh" --instance "$inst" --configured "$nwo" >/dev/null 2>&1
    case $? in 0) cr=on ;; 1) ;; *) unknown "the reviewers entry of $nwo is unreadable (resolve-reviewer.sh --configured)" ;; esac
  fi
fi

# On a configured repo a CodeRabbit review at the head still counts; its refusal does not.
REC=(); [ -n "$record" ] && REC=(--record "$record")
out="$(CLAUDE_PROJECT_DIR="$inst" "$D/review-clearance.sh" "$num" --repo "$nwo" --head "$head" ${REC[@]+"${REC[@]}"} 2>/dev/null)"; rc=$?
case "$rk" in list|required) case "$rc" in 2|7) ;; *) rc=3 ;; esac ;; esac
if [ "$rk" = configured ]; then case "$rc" in 0|2|7) ;; *)
  out="$(CLAUDE_PROJECT_DIR="$inst" "$D/review-clearance.sh" "$num" --repo "$nwo" --head "$head" --reviewer "$rl" 2>/dev/null)"; rc=$? ;; esac
fi
class="$(printf '%s\n' "$out" | sed -n 's/^class: //p' | head -n 1)"
case "$rc" in 7|2) [ -z "$mrow" ] || [ "$rc" = 7 ] || unknown "review-clearance.sh exit 2 at the head"
  [ -z "$clear$mrow" ] || hold "review-clearance.sh exit $rc at the head"
  decided rc="$rc" crr="$crr" qar="$qar" crd=0 qad=0 rk="$rk" rl="$rl" cr="$cr" ;; esac

RQS=(); VERDICTS=""
if [ "$rk" = required ]; then
  author="$(printf '%s' "$meta" | cut -f8)"
  [ -n "$author" ] || unknown "the PR's author is unreadable"
  REVS="$(gh api "/repos/$nwo/pulls/$num/reviews?per_page=100" --paginate 2>/dev/null)" || unknown "the review objects are unreadable"
  for l in $NEED; do
    [ "$l" != "$author" ] || { RQS+=("rq=$l:author"); continue; }
    v="$(printf '%s' "$REVS" | verdict_of "$l" "$head" 2>/dev/null)" || unknown "the review objects are unreadable"
    IFS=$'\t' read -r vs vid _ crn <<<"$v"
    case "$vs" in
      tie) echo "review-next: two verdicts of $l share one submitted_at" >&2; RQS+=("rq=$l:unread"); continue ;;
      changes) [ "$crn" -lt "$REQ_CAP" ] && RQS+=("rq=$l:changes") || RQS+=("rq=$l:capped"); continue ;;
      pass) out="$(CLAUDE_PROJECT_DIR="$inst" "$D/review-clearance.sh" "$num" --repo "$nwo" --head "$head" --reviewer "$l" 2>/dev/null)"
        case $? in
          0) case "$(printf '%s\n' "$out" | sed -n 's/^last-verdict: //p')" in ''|pass) st=head ;; *) st=fail ;; esac ;;
          6) st=threads ;; 1|3|4|5|8) st=past ;; *) st=unread ;;
        esac
        [ "$st" != head ] || VERDICTS="$VERDICTS$l review:$vid"$'\n' ;;
      older|none)
        [ "$crn" -lt "$REQ_CAP" ] || { RQS+=("rq=$l:capped"); continue; }
        seen="$("$D/review-rounds.sh" "$num" --for coderabbit --reviewer "$l" --commits --repo "$nwo" --instance "$inst" 2>/dev/null)"
        [ $? -le 1 ] || unknown "the reviews of $l are unreadable"
        st=past; [ -n "$seen" ] || [ "$vs" = older ] || { RQS+=("rq=$l:missing"); continue; }
        out="$(CLAUDE_PROJECT_DIR="$inst" "$D/review-clearance.sh" "$num" --repo "$nwo" --head "$head" --reviewer "$l" 2>/dev/null)"
        case $? in
          0) case "$(printf '%s\n' "$out" | sed -n 's/^last-verdict: //p')" in ''|pass) ;; *) st=fail ;; esac ;;
          6) st=threads ;; 2) st=unread ;;
        esac ;;
      *) unknown "the verdict of $l is unreadable" ;;
    esac
    RQS+=("rq=$l:$st")
  done
fi

crd=0
case "$rk" in list|required) ;; *)
  crd="$("$D/review-rounds.sh" "$num" --for coderabbit --repo "$nwo" --instance "$inst" 2>/dev/null)"
  [ $? -le 1 ] || unknown "${rl:-CodeRabbit} round count unreadable"
  [ "$rk" != configured ] || crr="$(cap "$rl" "$rr")" ;;
esac

# req: has the tick asked a configured reviewer at this head, and how long ago? Host times only:
# a trigger comment counts when posted no earlier than the head's first recorded push.
t0=""; cm=""; ex=""
head_pushed() { # sets t0: the head's first push on the host's record
  local iso='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z' ref hnwo pushed
  [ -z "$t0" ] || return 0
  ref="$(printf '%s' "$meta" | cut -f4)"; hnwo="$(printf '%s' "$meta" | cut -f5)"
  [ -n "$ref" ] && case "$hnwo" in ?*/?*) true ;; *) false ;; esac || unknown "the PR's head branch is unreadable"
  pushed="$(gh api "/repos/$hnwo/activity?ref=refs/heads/$ref&per_page=100" --paginate \
    --jq ".[] | select(.after == \"$head\") | .timestamp" 2>/dev/null)" || unknown "the push history of $head is unreadable"
  [ -n "$pushed" ] && ! grep -Evxq "$iso" <<<"$pushed" || unknown "no readable push of $head is on record"
  t0="$(printf '%s\n' "$pushed" | sort | head -n 1)"
}
asked() { # <trigger> <wait minutes, empty for reviewerWaitMinutes> [any: a trigger at any head] -> ASKED=no|yes|expired
  local w="$2" p st
  [ -n "$w" ] || { w="$(bash "$D/resolve-review-config.sh" --instance "$inst" reviewerWaitMinutes)" || unknown "reviewerWaitMinutes unreadable"; }
  case "$1" in slack:*)
    st="$(bash "$D/slack-state.sh" "$num" --repo "$nwo" --channel "${1#slack:}" --instance "$inst" ${record:+--task "$record"} 2>/dev/null)" \
      || unknown "the Slack trigger marker of ${1#slack:} on $nwo#$num is unreadable"
    case "$st" in
      none|answered) ASKED=no ;;
      owed) ASKED=yes ;;
      "owed "*[0-9]) ASKED=yes; [ "$MODE" != first ] || [ $(( ${REVIEW_NEXT_NOW:-$(date +%s)} - ${st#owed } )) -lt $((w * 60)) ] || ASKED=expired ;;
      "asked "*[0-9]) ASKED=expired; [ $(( ${REVIEW_NEXT_NOW:-$(date +%s)} - ${st#asked } )) -ge $((w * 60)) ] || ASKED=yes ;;
      *) unknown "slack-state.sh answered '$st'" ;;
    esac
    return ;;
  esac
  if [ -z "$cm" ]; then
    head_pushed
    ex="$(jq -c '[.reviewers // {} | objects | .[] | (arrays | .[]), (objects | .reviewers // . | if type == "array" then .[] else . end)
      | objects | .login | strings | ascii_downcase | sub("\\[bot\\]$"; "")]' \
      "$inst/instance.config.json" 2>/dev/null)" || unknown "the configured reviewer logins are unreadable"
    cm="$(gh api "/repos/$nwo/issues/$num/comments?per_page=100" --paginate 2>/dev/null)" || unknown "the PR's comments are unreadable"
  fi
  p="$t0"; [ "${3:-}" != any ] || p=""
  ASKED="$(printf '%s' "$cm" | jq -rs --arg t "$1" --arg p "$p" --argjson ex "$ex" --argjson w "$w" \
    --argjson now "${REVIEW_NEXT_NOW:-$(date +%s)}" '
    [.[][] | select((.body // "") | contains($t))
     | select((.user.login // "") as $u | ($u | test("coderabbit|\\[bot\\]$"; "i") | not)
              and ($ex | index($u | ascii_downcase)) == null)
     | .created_at // "" | select(. >= $p)] | sort
    | if length == 0 then "no" elif ($now - (.[0] | fromdateiso8601)) < $w * 60 then "yes" else "expired" end' 2>/dev/null)"
  case "$ASKED" in no|yes|expired) ;; *) unknown "the trigger comments at $head are unreadable" ;; esac
}
req=no
if [ "$rk" = configured ] && [ "$crd" -lt "$crr" ] && case "$rc" in 3|4|8) true ;; *) false ;; esac; then
  asked "$trig" "$wm"; req="$ASKED"
fi
RVS=()
if [ "$rk" = list ] && [ "$rc" = 3 ]; then
  while IFS=$'\t' read -r l t w lr; do
    CLAUDE_PROJECT_DIR="$inst" "$D/review-clearance.sh" "$num" --repo "$nwo" --head "$head" --reviewer "$l" >/dev/null 2>&1
    r=$?; ASKED=no; [ "$w" != - ] || w=""
    case "$r" in 3|4|8)
      n="$("$D/review-rounds.sh" "$num" --for coderabbit --reviewer "$l" --repo "$nwo" --instance "$inst" 2>/dev/null)"
      [ $? -le 1 ] && [[ "$n" =~ ^[0-9]+$ ]] || unknown "$l round count unreadable"
      c="$(cap "$l" "$lr")"
      if [ "$n" -ge "$c" ] && { [ "$MODE" != first ] || [ "$n" -ge 1 ]; }; then ASKED=spent
      elif [ "$MODE" = first ] && [ "$c" -eq 0 ]; then ASKED=expired
      elif [ "$MODE" = first ] && printf '%s\n' "$RUN" | grep -qx "$l"$'\t'"no"$'\t'".*"; then ASKED=unrunnable
      elif [ "$MODE" = first ] && [ "$n" = 0 ]; then asked "$t" "$w" any
      else asked "$t" "$w"; fi ;;
      1) asked "$t" "$w" ;;
    esac
    RVS+=("rv=$l:$r:$ASKED")
  done <<<"$LIST_TRIG"
fi
qad=0; qlast=none; qhead=no; qrec=no
qa_state() {
  qv="$("$D/review-rounds.sh" "$num" --for qa --verdicts --repo "$nwo" --instance "$inst" 2>/dev/null)"
  [ $? -le 1 ] || unknown "QA round count unreadable"
  qad="$(printf '%s' "$qv" | grep -c .)"
  last="$(printf '%s\n' "$qv" | tail -n 1)"
  if [ -n "$last" ]; then
    case "${last#* }" in pass) qlast=pass ;; changes-requested) qlast=fail ;; *) qlast=unknown ;; esac
    [ "${last%% *}" = "$head" ] && qhead=yes
  fi
  qall="$("$D/qa-dispatch.sh" state --repo "$nwo" --pr "$num" --head "$head" --instance "$inst" 2>&1)"; qrc=$?
  qst="$(printf '%s\n' "$qall" | grep -v '^qa-dispatch: ' | tail -n 1)"
  qmsg="$(printf '%s\n' "$qall" | grep '^qa-dispatch: ' | head -n 1 | tr -d '[:cntrl:]' | cut -c1-200)"
  [ "$qrc" = 0 ] || unknown "${qmsg:-qa-dispatch.sh exit $qrc}"
  case "$qst" in none) qrec=no ;; live) qrec=yes ;; unknown) qrec=yes; echo "review-next: QA record at the head read as in flight: $qmsg" >&2 ;;
    gone|spent) qrec="$qst" ;; *) unknown "qa-dispatch.sh state answered '$qst'" ;; esac
}
[ "$rk" = required ] || qa_state

tout="$("$D/review-clearance.sh" "$num" --repo "$nwo" --head "$head" --threads 2>/dev/null)"
case $? in 0|6) thr="$(printf '%s\n' "$tout" | sed -n 's/^threads: //p' | head -n 1)" ;; *) thr=unknown ;; esac
case "$thr" in ''|*[!0-9]*) thr=unknown ;; esac
thq=0; WAITN=""; trec="$inst/.loopd/.pr-cache/threads_${nwo%%/*}_${nwo##*/}_$num.txt"
OQ=""; f="${record:-$mrow}"; [ -n "$f" ] && { [ -f "$f" ] || f="$inst/$f"
  OQ="$("$D/fold-answers.sh" --list "$f" open_questions 2>/dev/null | grep -v ' --- ')"; }
if [ "$thr" != unknown ]; then
  while read -r _ u m; do
    case "$m" in Q[0-9]*) printf '%s\n' "$OQ" | grep -q "^$m:" || continue; w="waits on $m, open in the task" ;;
      declined) w="declined; waits on its reviewer to resolve it or reply" ;;
      declined@*) printf '%s\n' "$NEED" | grep -qixF "${m#declined@}" || continue
        w="declined; waits on its required reviewer to resolve it or reply" ;; *) continue ;; esac
    thq=$((thq + 1)); WAITN="$WAITN$u $w"$'\n'
  done < <(printf '%s\n' "$tout" | grep '^thread: ')
  [ -n "$clear$mrow" ] || { mkdir -p "${trec%/*}" && { echo "head $head"; printf '%s\n' "$tout" | grep '^thread: '; } > "$trec"; } 2>/dev/null
elif [ -z "$clear$mrow" ]; then rm -f "$trec"; fi

facts=(rc="$rc" class="${class:--}" crr="$crr" qar="$qar" crd="$crd" qad="$qad" \
       qlast="$qlast" qhead="$qhead" qrec="$qrec" thr="$thr" thq="$thq" rk="$rk" rl="$rl" req="$req" cr="$cr" mode="$MODE" ${RVS[@]+"${RVS[@]}"} ${RQS[@]+"${RQS[@]}"})
[ "$rk" != required ] || facts+=(hd="$head")
[ -n "$clear$mrow" ] || decided "${facts[@]}"

# --- --merge-row: the 🔀 row's whole --merge value, or nothing --------------------------------
if [ -n "$mrow" ]; then
  judge "${facts[@]}" || unknown "the review state is unreadable"
  held_row() { printf -- '--held\n%s=review-missing %s\n--note\n%s=%s\n' "$mrow" "[${nwo##*/}#$num]($url)" "$mrow" "$REQ_HELD"; }
  case "$REQ_KIND" in
  capped) held_row; exit 1 ;;
  past)
    wait_m="$(bash "$D/resolve-review-config.sh" --instance "$inst" reviewerWaitMinutes)" || unknown "reviewerWaitMinutes unreadable"
    head_pushed
    age="$(jq -nr --arg t "$t0" --argjson now "${REVIEW_NEXT_NOW:-$(date +%s)}" '$now - ($t | fromdateiso8601)' 2>/dev/null)" \
      || unknown "the push of $head is unreadable"
    [ "$age" -lt $((wait_m * 60)) ] || held_row
    exit 1 ;;
  missing|author)
    wait_m="$(bash "$D/resolve-review-config.sh" --instance "$inst" reviewerWaitMinutes)" || unknown "reviewerWaitMinutes unreadable"
    since="$(gh api graphql -F owner="${nwo%%/*}" -F name="${nwo##*/}" -F number="$num" -f query='query($owner:String!,$name:String!,$number:Int!){
        repository(owner:$owner,name:$name){pullRequest(number:$number){createdAt
          ready:timelineItems(last:1,itemTypes:[READY_FOR_REVIEW_EVENT]){nodes{... on ReadyForReviewEvent{createdAt}}}}}}' \
      --jq '.data.repository.pullRequest | .createdAt as $c | .ready.nodes | if type != "array" then error("no timeline") elif length > 0 then last.createdAt else $c end' 2>/dev/null)" \
      || unknown "when the PR became ready for review is unreadable"
    age="$(jq -nr --arg t "$since" --argjson now "${REVIEW_NEXT_NOW:-$(date +%s)}" '$now - ($t | fromdateiso8601)' 2>/dev/null)" \
      || unknown "when the PR became ready for review is unreadable"
    [ "$age" -lt $((wait_m * 60)) ] || held_row
    exit 1 ;;
  esac
  [ "$thr" != unknown ] || unknown "the review threads at $head are unread"
  link="[${nwo##*/}#$num]($url)"
  [ -z "$BASE_HELD" ] || { printf -- '--held\n%s=%s %s\n--note\n%s=%s\n' "$mrow" "$BASE_HELD" "$link" "$mrow" "$BASE_NOTE"; exit 1; }
  if [ -n "$THR_WAIT" ]; then
    printf -- '--held\n%s=threads-waiting %s\n' "$mrow" "$link"
    printf '%s' "$WAITN" | while IFS= read -r w; do [ -z "$w" ] || printf -- '--note\n%s=%s\n' "$mrow" "$w"; done
    exit 1
  fi
  [ "$NEXT_ANSWER" = merge-path ] || hold "no merge row ($NEXT_ANSWER)"
  "$D/required-checks.sh" "$num" --repo "$nwo" --head "$head" --checks-only >/dev/null 2>&1
  case $? in 0|3) ;; 1) hold "the required checks are not all green at $head" ;;
    *) unknown "the required checks at $head are unreadable" ;; esac
  why="$("$D/merge-hold.sh" check "$mrow" --head "$head" --instance "$inst" 2>/dev/null)"; hrc=$?
  case "$why" in
    clear) ;;
    "role session live") printf -- '--held\n%s=session-live %s\n' "$mrow" "$link"; exit 1 ;;
    "hand-off open") printf -- '--held\n%s=hand-off %s\n' "$mrow" "$link"; exit 1 ;;
    "session unknown") printf -- '--held\n%s=session-unknown %s\n' "$mrow" "$link"; exit 2 ;;
    *) unknown "merge-hold.sh exit $hrc for $mrow" ;;
  esac
  base="$(printf '%s' "$meta" | cut -f6)"
  [ -n "$base" ] || unknown "the PR's base branch is unreadable"
  tok="$("$D/merge-queue.sh" "$nwo" "$base" 2>/dev/null | sed -n 's/^merge-row: //p' | head -n 1)"
  crit="$("$D/pr-body-clearance.sh" "$num" --repo "$nwo" --head "$head" --tally 2>/dev/null)"; crc=$?
  [ "$crc" = 0 ] || [ -n "$crit" ] || crit="criteria: unknown (the PR body is unreadable)"
  printf -- '--merge\n%s=%s · head %s\n' "$mrow" "$link" "$head"
  [ -z "$tok" ] || printf -- '--note\n%s=%s\n' "$mrow" "$tok"
  [ -z "$crit" ] || printf -- '--note\n%s=%s\n' "$mrow" "${crit%%$'\n'*}"
  deps="$("$D/dependent-prs.sh" check "$num" --repo "$nwo" --head "$head" 2>/dev/null)"; drc=$?
  case "$drc" in 0) deps="" ;; *) [ -n "$deps" ] || deps="dependent PRs: unknown (dependent-prs.sh exit $drc)" ;; esac
  while IFS= read -r d; do [ -z "$d" ] || printf -- '--note\n%s=%s\n' "$mrow" "$d"; done <<<"$deps"
  printf '%s\n' "$tout" | sed -n 's/^declined: //p' | while IFS= read -r d; do
    printf -- '--note\n%s=declined, resolved without a fix: %s\n' "$mrow" "$d"; done
  exit 0
fi

# --- --clear: the merge gate's question, asked only where review-clearance.sh refused --------
[ "$head" = "$prhead" ] || hold "--head $head is not the PR's head"
[ "$thr" != unknown ] || unknown "the review threads at $head are unread"
judge "${facts[@]}" || unknown "the review state is unreadable"
[ -z "$BASE_HELD" ] || hold "$BASE_NOTE"
[ "$NEXT_ANSWER" = merge-path ] || hold "the review loop is not finished ($NEXT_ANSWER)"
kind="$NEXT_KIND"
measured() { # $reviewed, $who — holds unless the fix since $reviewed is small, real and not rebased
  cmp="$(gh api "/repos/$nwo/compare/$reviewed...$head" 2>/dev/null)" || unknown "compare $reviewed...$head is unreadable"
  st="$(printf '%s' "$cmp" | jq -r '.status // ""' 2>/dev/null)"
  case "$st" in
    ahead) ;;
    identical) hold "no fix has landed after the last round at $reviewed" ;;
    diverged|behind) hold "a rebase or force-push after the last round orphaned the reviewed commit $reviewed (compare: $st)" ;;
    *) unknown "compare $reviewed...$head answered no status" ;;
  esac
  nall="$(printf '%s' "$cmp" | jq -e '.files | arrays | length' 2>/dev/null)" || unknown "compare $reviewed...$head lists no files array"
  ownl="$(gh api "/repos/$nwo/pulls/$num/files?per_page=100" --paginate 2>/dev/null \
    | jq -sce 'select(length > 0 and all(.[]; type == "array")) | [.[][] | objects]' 2>/dev/null)" \
    || unknown "the PR's own file list is unreadable"
  nown="$(printf '%s' "$ownl" | jq length)"
  [ "$nown" -lt 3000 ] || hold "the PR lists $nown files, past what the host lists"
  now="$(gh pr view "$num" --repo "$nwo" --json headRefOid --jq .headRefOid 2>/dev/null)" || unknown "the PR's head is unreadable"
  [ "$now" = "$head" ] || hold "the PR's head moved from $head to ${now:-(unread)} while its file list was read"
  names='[.[] | .filename, .previous_filename | strings]'
  sel='.[0] as $o | [.[1].files[] | select(any(.filename, .previous_filename | strings; IN($o[])))]'
  own="$(printf '%s' "$ownl" | jq -c "$names | unique")"
  mine="$(printf '%s\n%s' "$own" "$cmp" | jq -sc "$sel" 2>/dev/null)" || unknown "compare files unreadable"
  if [ "$(printf '%s' "$mine" | jq length)" -lt "$nall" ]; then
    base="$(printf '%s' "$meta" | cut -f6)"
    [ -n "$base" ] || unknown "the PR's base branch is unreadable"
    was="$(gh api "/repos/$nwo/compare/$base...$reviewed" 2>/dev/null | jq -ce '.files | arrays' 2>/dev/null)" \
      || unknown "compare $base...$reviewed is unreadable"
    nwas="$(printf '%s' "$was" | jq length)"
    [ "$nwas" -lt 300 ] || hold "the PR's files at the reviewed commit $reviewed number $nwas, past what the host counts"
    own="$(printf '%s\n%s' "$own" "$was" | jq -sc "[.[0][], (.[1] | $names)[]] | unique")"
    mine="$(printf '%s\n%s' "$own" "$cmp" | jq -sc "$sel" 2>/dev/null)" || unknown "compare files unreadable"
  fi
  nf="$(printf '%s' "$mine" | jq length)"
  [ "$nf" -lt 300 ] || hold "the compare lists $nf of the PR's files, past what the host counts"
  miss="$(printf '%s\n%s' "$own" "$cmp" | jq -s '.[0] as $o | [.[1].files[] | .filename, .previous_filename | strings] as $c
    | [$o[] | select(IN($c[]) | not)] | length')"
  [ "$nall" -lt 300 ] || [ "$miss" = 0 ] \
    || hold "the compare lists $nall files, past what the host counts, and $miss of the PR's files may be missing from it"
  odd="$(printf '%s' "$mine" | jq -r '.[]
    | select((.status | IN("renamed","copied","changed")) or ((.patch // "") == "")
             or (((.additions // 0) + (.deletions // 0)) == 0)
             or ((.patch // "") | test("(^|\n)[-+]Subproject commit ")))
    | "\(.status) \(.filename)"' 2>/dev/null)" || unknown "compare files unreadable"
  [ -z "$odd" ] || hold "files with no countable lines (binary, rename, mode-only or submodule): $(printf '%s' "$odd" | tr '\n' ',' | sed 's/,$//')"
  lines="$(printf '%s' "$mine" | jq '[.[] | (.additions // 0) + (.deletions // 0)] | add // 0' 2>/dev/null)"
  case "$lines" in ''|*[!0-9]*) unknown "compare line counts unreadable" ;; esac
  merges="$(printf '%s' "$cmp" | jq '[.commits // [] | .[] | select((.parents // []) | length > 1)] | length' 2>/dev/null)"
  [ "$lines" -gt 0 ] || { [ "$who" = qa ] && [ "$qlast" = pass ] && [ "${merges:-0}" -gt 0 ]; } \
    || hold "no line of the PR's own files has changed since the last round at $reviewed, so no fix has landed"
  max="$(bash "$D/resolve-review-config.sh" --instance "$inst" reviewFixMaxLines)" || unknown "reviewFixMaxLines unreadable"
  [ "$lines" -le "$max" ] \
    || hold "the fix after the last round changes $lines lines in the PR's own files since $reviewed, over reviewFixMaxLines ($max)"
  # A QA FAIL posted at or after the push of this head was not what the fix answered. Both
  # times are host stamps: a commit's own dates are the author's to set (D3).
  if [ "$who" = qa ] && [ "$qlast" = fail ]; then
    rf="$("$D/clearance-receipt.sh" path --bundle "$inst" --repo "$nwo" --pr "$num" --head "$head" 2>/dev/null)"
    t1="$(awk '$1 == "fail" && $2 == "pr-verdict-clearance.sh" { print $3 }' "$rf" 2>/dev/null)"
    if [ -n "$t1" ]; then
      iso='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z'
      ! grep -Evxq "$iso" <<<"$t1" || unknown "the QA FAIL's time in the receipt is unreadable"
      t1="$(printf '%s\n' "$t1" | sort | tail -n 1)"
      ref="$(printf '%s' "$meta" | cut -f4)"
      [ -n "$ref" ] || unknown "the PR's head branch is unreadable"
      # The head branch lives in the head repository — a fork's pushes are on its own record.
      hnwo="$(printf '%s' "$meta" | cut -f5)"
      case "$hnwo" in ?*/?*) ;; *) unknown "the PR's head repository is unreadable" ;; esac
      pushed="$(gh api "/repos/$hnwo/activity?ref=refs/heads/$ref&per_page=100" --paginate \
        --jq ".[] | select(.after == \"$head\") | .timestamp" 2>/dev/null)" || unknown "the push history of $head is unreadable"
      [ -n "$pushed" ] && ! grep -Evxq "$iso" <<<"$pushed" || unknown "no readable push of $head is on record"
      t0="$(printf '%s\n' "$pushed" | sort | head -n 1)"
      [ "$t0" \> "$t1" ] || hold "the QA FAIL at $t1 is not later than the push of $head at $t0, so the fix did not answer it"
    fi
  fi
  echo "review-next: $lines of $max lines since the last reviewed commit $reviewed" >&2
}
case "$kind" in
  required-head)
    while read -r l v; do
      [ -z "$l" ] || "$D/clearance-receipt.sh" record review-next.sh --verdict "$v" --by "$l" \
        --bundle "$inst" --repo "$nwo" --pr "$num" --head "$head" >/dev/null 2>&1 || true
    done <<<"$VERDICTS"
    echo "$kind"; exit 0 ;;
  qa-zero|zero-zero) ;;
  qa-head)
    reviewed="$("$D/review-rounds.sh" "$num" --for qa --last --repo "$nwo" --instance "$inst" 2>/dev/null)"
    [ $? -le 1 ] || unknown "the last qa round is unreadable"
    [ "$reviewed" = "$head" ] || hold "the last QA round is not at the head" ;;
  last-round-coderabbit|last-round-qa)
    who="${kind#last-round-}"
    reviewed="$("$D/review-rounds.sh" "$num" --for "$who" --last --repo "$nwo" --instance "$inst" 2>/dev/null)"
    [ $? -le 1 ] || unknown "the last $who round is unreadable"
    printf '%s' "$reviewed" | grep -Eqx '[0-9a-f]{40}' || hold "no reviewed commit for the last $who round"
    # Route C pins by comment text the vendor edits, so only a review object's commit_id opens this.
    if [ "$who" = coderabbit ]; then
      logins="$(gh api "/repos/$nwo/pulls/$num/reviews?per_page=100" --paginate \
        --jq ".[] | select(.commit_id == \"$reviewed\") | .user.login // empty" 2>/dev/null)" \
        || unknown "the review objects are unreadable"
      pinned=""
      for l in $logins; do
        CLAUDE_PROJECT_DIR="$inst" "$D/review-clearance.sh" --match-reviewer "$l" --repo "$nwo" >/dev/null 2>&1 && pinned=yes
      done
      [ -n "$pinned" ] || hold "the last ${rl:-CodeRabbit} round ($reviewed) has no review object, only its edited summary comment"
    fi
    measured
    kind="last-round" ;;
  *) hold "nothing to waive: a review at the head decides (${kind:-none})" ;;
esac
"$D/clearance-receipt.sh" record review-next.sh --unreviewed "$kind" \
  --repo "$nwo" --pr "$num" --head "$head" >/dev/null 2>&1 || true
echo "$kind"
exit 0
