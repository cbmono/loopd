# required-verdict.sh — sourced, never run: the one rule for a `requiredReviewers` login's verdict at a head.
# Its latest APPROVED or CHANGES_REQUESTED by submitted_at decides; COMMENTED is ignored, DISMISSED and
# PENDING never match, and two in one second are a tie. Callers: review-next.sh,
# merge-permit.sh. Verified by tests/required-reviewers.test.sh and tests/subagent-merge-yolo.test.sh.

verdict_of() { # <login> <head> — stdin: /pulls/{n}/reviews pages -> `<state> <review id> <commit> <CR heads> <latest state>`, tab-separated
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
    | . + [($n | tostring), (if ($s | length) == 0 then "-" else $s[-1].state end)] | @tsv'
}
