# thread-mark.jq — resolve-threads.sh's marker reply, read by review-clearance.sh and resolve-threads.sh so the two
# cannot drift. A marker is the line `<!-- loopd-thread: Q<n>|declined|fixed -->` in a comment by login $a.
#   thread_mark($a)   over an array of comment nodes: the last marker $a wrote, or "-"
#   newest_mark($a)   the newest comment's marker when $a wrote it, or "-"
#   open_mark($a)     an open thread's wait: `declined` while that reply is the newest, a Q<n>, else "-"
def thread_login: .author.login // "" | ascii_downcase | sub("\\[bot\\]$"; "") | sub("^app/"; "");
def thread_mark($a):
  [ .[]? | select(thread_login == ($a | ascii_downcase)) | .body // "" | gsub("\r"; "") | split("\n")[]
    | capture("^<!-- loopd-thread: (?<m>Q[0-9]+|declined|fixed) -->$").m ] | last // "-";
def newest_mark($a): [ (. // [])[-1:][] ] | thread_mark($a);
def open_mark($a): if newest_mark($a) == "declined" then "declined" else thread_mark($a) | if test("^Q") then . else "-" end end;
