#!/usr/bin/env bash
#
# counts.sh — THE one definition of the bundle's numbers: in progress, in review, sessions
# working/idle/dead, need you. Sourced, after bundle-paths.sh:
#   ab_counts <root>        sets CNT_IN_PROGRESS CNT_IN_REVIEW CNT_WORKING CNT_IDLE CNT_DEAD
#                           CNT_TICK (working sessions that are the tick) CNT_NEED_YOU (`?`
#                           unknown), CNT_QUEUE (on|off|unreadable) and
#                           CNT_TASKS (`<word> TAB <json task path>` lines, or `?`) and
#                           CNT_STATUS (the same, `in-progress`/`in-review`, or `?`)
#                           CNT_OWNERS (`<login> TAB <json task path>` per listed task that is
#                           another owner's, `?` for a login it cannot read), CNT_MINE_PROGRESS
#                           and CNT_MINE_REVIEW (the two counts less those), CNT_BY_PROGRESS and
#                           CNT_BY_REVIEW (`+1 by @login, …`): THE owner rule of the bar and the
#                           pane, task-owner.sh's four steps (tests/status-line.test.sh)
#                           CNT_IN_SESSION (in-session Agent-tool subagents whose newest
#                           transcript entry is recent, never `?`) and CNT_IN_SESSION_ROWS (`<agentType>
#                           TAB <description>` lines) — DISPLAY ONLY, kept out of CNT_WORKING
#   ab_need_you <root> [-] prints CNT_NEED_YOU: one per AWAITING.md row, a run of one project's
#                           `review` rows on `D<n>:` decisions once, as register.ts collapses
#                           them; `-` reads the rows on stdin (build-awaiting.sh's new body)
#   ab_all_at_once <root>   prints AWAITING.md's all-at-once tokens (`prom 1 2; ok 3`), or
#                           nothing unless every number names one of two or more rows: its
#                           stored id (lib/row-id.awk), or its position on a page without ids
#   ab_write_counts <root>  writes them to AB_COUNTS (mktemp in .loopd/tmp/ + mv), `?` as null, no free text
#                           but the in-session agents' one-line descriptions,
#                           plus plugin_version (this plugin's VERSION; omitted unless x.y.z)
#                           and latest_version (check-template-version.sh's last marketplace
#                           answer, from the plugin's data dir; omitted unless x.y.z)
# status-line.sh prints them and the pane reads AB_COUNTS. No `gh`, no network, no `jq`.
# Reasoning: loopd-retirement-followups/task-004 (D4, D6).

unset CDPATH

ab_counts() {
  local root="$1" out a_cache a_ep a_rest agents l t
  local here; here="$(dirname "${BASH_SOURCE[0]:-$0}")"
  CNT_IN_PROGRESS='?'; CNT_IN_REVIEW='?'; CNT_NEED_YOU='?'; CNT_QUEUE=off
  CNT_WORKING='?'; CNT_IDLE='?'; CNT_DEAD='?'; CNT_TICK='?'; CNT_TASKS='?'; CNT_STATUS='?'
  CNT_OWNERS='?'; CNT_MINE_PROGRESS='?'; CNT_MINE_REVIEW='?'; CNT_BY_PROGRESS=""; CNT_BY_REVIEW=""
  CNT_IN_SESSION=0; CNT_IN_SESSION_ROWS=""
  read -r CNT_EPOCH CNT_AT <<<"$(date -u '+%s %Y-%m-%dT%H:%M:%SZ')"

  # Task frontmatter, directly — never SNAPSHOT.json, which no redraw writes. One awk pass,
  # first frontmatter block of each task document.
  if [ -d "$root/projects" ]; then
    set -- "$root"/projects/*/tasks/*.md
    if [ -e "$1" ]; then
      # A path is listed only in a shape that is JSON as it stands — nothing to escape.
      out="$(awk -v root="$root" '
        function cfg(file, key,   l, v) {
          v = ""
          while ((getline l < file) > 0)
            if (v == "" && match(l, "\"" key "\"[[:space:]]*:[[:space:]]*\"[^\"]*\"")) { v = substr(l, RSTART, RLENGTH - 1); sub(/.*"/, "", v) }
          close(file); return v
        }
        function val(v) { sub(/^owner:[[:space:]]*/, "", v); sub(/[[:space:]]*#.*$/, "", v); sub(/^["\047]/, "", v); sub(/["\047]$/, "", v); sub(/[[:space:]]+$/, "", v); return v }
        function valid(u) { return length(u) >= 1 && length(u) <= 39 && u ~ /^[A-Za-z0-9]+(-[A-Za-z0-9]+)*$/ }
        function powner(slug,   f, l, n, v) {
          if (slug in po) return po[slug]
          f = root "/projects/" slug "/project.md"; v = ""; n = 0
          while ((getline l < f) > 0) {
            if (++n == 1) { if (l != "---") { v = "?"; break } continue }
            if (l == "---") { n = 0; break }
            if (v == "" && l ~ /^owner:[[:space:]]*/) v = val(l)
          }
          close(f); if (n > 1) v = "?"
          return po[slug] = v
        }
        function whose(o, slug) {
          if (self != "" && !valid(self)) return "?"
          if (o == "") o = powner(slug)
          if (o == "") o = dflt
          if (o == "") return ""
          if (!valid(o)) return "?"
          return tolower(o) == tolower(self) ? "" : o
        }
        function flush(   path, slug, o) {
          if (st != "" && match(file, /projects\/[A-Za-z0-9][A-Za-z0-9._-]*\/tasks\/[A-Za-z0-9][A-Za-z0-9._-]*\.md$/)) {
            path = substr(file, RSTART); slug = path; sub(/^projects\//, "", slug); sub(/\/.*/, "", slug)
            s = s st "\t\"" path "\"\n"
            o = fm ? "?" : whose(own, slug)
            if (o == "") mine[st]++
            else { w = w o "\t\"" path "\"\n"; if (!((st, o) in by)) ord[st, ++nb[st]] = o; by[st, o]++ }
          }
          st = ""; own = ""
        }
        function others(k,   i, o, t) {
          for (i = 1; i <= nb[k]; i++) { o = ord[k, i]; t = t (i > 1 ? ", " : "") "+" by[k, o] " by " (o == "?" ? "another owner" : "@" o) }
          return t
        }
        BEGIN { self = cfg(root "/instance.config.local.json", "ownerGithubUser"); if (self == "") self = cfg(root "/instance.config.json", "ownerGithubUser")
                dflt = cfg(root "/instance.config.json", "defaultOwner") }
        FNR == 1 { flush(); file = FILENAME; fm = 0; if ($0 == "---") { fm = 1; next } }
        fm && $0 == "---" { fm = 0; next }
        fm && st == "" && $0 ~ /^status:[[:space:]]*in-progress[[:space:]]*$/ { p++; st = "in-progress" }
        fm && st == "" && $0 ~ /^status:[[:space:]]*in-review[[:space:]]*$/   { r++; st = "in-review" }
        fm && own == "" && $0 ~ /^owner:[[:space:]]*/ { own = val($0) }
        END { flush(); printf "%d %d %d %d\036%s\036%s\036%s\036%s\036", p, r, mine["in-progress"], mine["in-review"], s, w, others("in-progress"), others("in-review") }
      ' "$@" 2>/dev/null)" && { IFS=$'\036' read -r -d '' l CNT_STATUS CNT_OWNERS CNT_BY_PROGRESS CNT_BY_REVIEW t <<<"$out"
        read -r CNT_IN_PROGRESS CNT_IN_REVIEW CNT_MINE_PROGRESS CNT_MINE_REVIEW <<<"$l"; }
      [ -n "$CNT_IN_PROGRESS" ] && [ -n "$CNT_MINE_REVIEW" ] || { CNT_IN_PROGRESS='?'; CNT_IN_REVIEW='?'; CNT_STATUS='?'; CNT_OWNERS='?'
        CNT_MINE_PROGRESS='?'; CNT_MINE_REVIEW='?'; CNT_BY_PROGRESS=""; CNT_BY_REVIEW=""; }
    else
      CNT_IN_PROGRESS=0; CNT_IN_REVIEW=0; CNT_STATUS=""; CNT_OWNERS=""; CNT_MINE_PROGRESS=0; CNT_MINE_REVIEW=0
    fi
  fi

  # Sessions: PROCESSES behind this bundle's background sessions, not the registry's word.
  # `agent-sessions.sh view --counts` runs `claude agents --json` (~150 ms), so its answer is
  # cached per bundle for 10 s and every open session shares it. A failed read caches `?`,
  # never `0 working`. `v3` is the format; anything else in the file is unknown. CNT_FRESH=1
  # reads past the cache and refills it: refresh-state.sh, right after a session's turn.
  a_cache="${XDG_CACHE_HOME:-$HOME/.cache}/loopd/counts-$(printf '%s' "$root" | cksum | cut -d' ' -f1)"
  a_ep=""; a_rest=""; agents=""
  if [ -r "$a_cache" ]; then
    { read -r a_ep a_rest
      while IFS= read -r l; do agents="$agents$l"$'\n'; done; } < "$a_cache" 2>/dev/null
  fi
  case "$a_ep" in ''|*[!0-9]*) a_ep=0 ;; esac
  if [ -n "${CNT_FRESH:-}" ] || [ $((CNT_EPOCH - a_ep)) -lt 0 ] || [ $((CNT_EPOCH - a_ep)) -ge 10 ]; then
    agents="$(bash "$here/agent-sessions.sh" view "$root" --counts </dev/null 2>/dev/null)" || agents='?'
    a_rest="v3 ${agents%%$'\n'*}"
    case "$agents" in *$'\n'*) agents="${agents#*$'\n'}"$'\n' ;; *) agents="" ;; esac
    # In-session subagents ride the same cache as `in-session TAB <type> TAB <description>`
    # rows, whatever the listing said: `claude agents` never lists them (agent-sessions.sh).
    while IFS= read -r l; do
      [ -n "$l" ] && agents="${agents}in-session"$'\t'"$l"$'\n'
    done <<<"$(bash "$here/agent-sessions.sh" in-session "$root" </dev/null 2>/dev/null)"
    if mkdir -p "${a_cache%/*}" 2>/dev/null && t="$(mktemp "$a_cache.XXXXXX" 2>/dev/null)"; then
      printf '%s %s\n%s' "$CNT_EPOCH" "$a_rest" "$agents" > "$t" 2>/dev/null \
        && mv -f "$t" "$a_cache" 2>/dev/null
      rm -f "$t" 2>/dev/null
    fi
  fi
  case "$a_rest" in
    "v3 "*)
      read -r CNT_WORKING CNT_IDLE CNT_DEAD l <<<"${a_rest#v3 }"
      case "$CNT_WORKING:$CNT_IDLE:$CNT_DEAD:$l" in
        *[!0-9:]*|:*|*::*|*[0-9]) CNT_WORKING='?'; CNT_IDLE='?'; CNT_DEAD='?' ;;
        *) CNT_TASKS="" ;;
      esac ;;
  esac
  while IFS= read -r l; do
    case "$l" in "in-session"$'\t'*)
      CNT_IN_SESSION=$((CNT_IN_SESSION + 1)); CNT_IN_SESSION_ROWS="$CNT_IN_SESSION_ROWS${l#in-session$'\t'}"$'\n' ;;
    esac
  done <<<"$agents"
  if [ "$CNT_TASKS" != '?' ]; then
    while IFS= read -r l; do
      t="${l#*$'\t'}"
      case "${l%%$'\t'*}" in
        working|idle|dead) ;;
        tick) case "$t" in ''|*[!0-9]*) ;; *) CNT_TICK="$t" ;; esac; continue ;;
        *) continue ;;
      esac
      case "$t" in \"*\") CNT_TASKS="$CNT_TASKS$l"$'\n' ;; esac
    done <<<"$agents"
  fi

  # Need you: AWAITING.md's rows as the pane draws them (ab_need_you). OFF is chosen
  # (`awaiting: false`, or the file deleted); UNREADABLE is arrived at, and the bar says so.
  if ab_awaiting_on "$root" && [ -e "$root/$AB_AWAITING" ]; then
    CNT_QUEUE=unreadable
    if [ -r "$root/$AB_AWAITING" ]; then
      CNT_QUEUE=on
      CNT_NEED_YOU="$(ab_need_you "$root" 2>/dev/null)" || CNT_NEED_YOU='?'
      [ -n "$CNT_NEED_YOU" ] || CNT_NEED_YOU='?'
    fi
  fi
  [ "$CNT_QUEUE" = on ] || CNT_NEED_YOU='?'
}

ab_need_you() {
  local f="$1/$AB_AWAITING" b=0
  [ "${2:-}" = - ] && { f=-; b=1; }
  awk -v inblk="$b" -v body="$b" -v root="$1" '
    !body && /^##[[:space:]].*Awaiting you/ { inblk = 1; next }
    !body && inblk && /^##[[:space:]]/      { exit }
    inblk && /^[[:space:]]*\* / {
      k = ""; v = ""
      if (match($0, /\*\*[a-z]+\*\*/)) v = substr($0, RSTART + 2, RLENGTH - 4)
      if (v == "review" && match($0, /\]\(\/projects\/[A-Za-z0-9._-]+\/(tasks\/[A-Za-z0-9._-]+\.md|project\.md)\)/)) {
        t = substr($0, RSTART + 12, RLENGTH - 13); r = substr($0, RSTART + RLENGTH)
        if (t ~ /^[A-Za-z0-9][A-Za-z0-9._-]*\/project\.md$/ && t !~ /\.\./ && r ~ /^ · D[0-9]+:/) {
          k = root "/projects/" t
          if ((getline l < k) < 0) k = ""; else close(k)
        }
      }
      if (k == "" || k != prev) n++
      prev = k
    }
    END { print n + 0 }
  ' "$f"
}

AB_ALL_AT_ONCE='All items at once, with the recommendations: '
ab_all_at_once() { # <root> -> the tokens of AWAITING.md's all-at-once line, or nothing when unshaped
  awk -v pre="$AB_ALL_AT_ONCE" "$(cat "$(dirname "${BASH_SOURCE[0]:-$0}")/lib/row-id.awk")"'
    /^##[[:space:]].*Awaiting you/ { inblk = 1; next }
    inblk && /^##[[:space:]]/      { exit }
    inblk && /^[[:space:]]*\* /    { rows++; id = rowid($0); if (id != "") { ids++; has[id + 0] = 1 }; next }
    inblk && line == "" && index($0, pre "`") == 1 { line = substr($0, length(pre) + 2); sub(/`$/, "", line) }
    END {
      if (rows < 2 || line !~ /^(prom|mrg|ok|ans)( [0-9]+(-[0-9]+)?)+(; (prom|mrg|ok|ans)( [0-9]+(-[0-9]+)?)+)*$/) exit
      if (ids && ids != rows) exit
      s = line; gsub(/[^0-9]+/, " ", s); k = split(s, x, " ")
      for (i = 1; i <= k; i++) if (ids ? !((x[i] + 0) in has) : (x[i] + 0 < 1 || x[i] + 0 > rows)) exit
      print line }' "$1/$AB_AWAITING"
}

_ab_jnum() { case "$2" in ''|*[!0-9]*) printf -v "$1" null ;; *) printf -v "$1" '%s' "$2" ;; esac; }

# `<word> TAB <json path>` lines to a JSON object; `?` is null.
_ab_jmap() {
  local l sep="" m="{"
  if [ "$2" = '?' ]; then printf -v "$1" null; return; fi
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    m="$m$sep${l#*$'\t'}:\"${l%%$'\t'*}\""; sep=","
  done <<<"$2"
  printf -v "$1" '%s}' "$m"
}

# `<type> TAB <description>` lines to a JSON array of {type, description}. The helper already
# took out every control character, so a backslash and a quote are all there is to escape.
_ab_jagents() {
  local l t x sep="" m="["
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    t="${l%%$'\t'*}"; x="${l#*$'\t'}"
    t="${t//\\/\\\\}"; t="${t//\"/\\\"}"; x="${x//\\/\\\\}"; x="${x//\"/\\\"}"
    m="$m$sep{\"type\":\"$t\",\"description\":\"$x\"}"; sep=","
  done <<<"$2"
  printf -v "$1" '%s]' "$m"
}

ab_write_counts() {
  local f="$1/$AB_COUNTS" tasks status owners agents p r w i d k n s v="" ver="" pr pd mk ca pl t="$1/$AB_DIR/tmp" tf
  [ -d "${f%/*}" ] || return 0
  # Until /loopd:init adds the ignore line, a broad `git add` would commit this per-clone file.
  # Read .gitignore rather than ask git: the status line never runs git.
  if [ -e "$1/.git" ] && ! grep -qxE "/?${AB_COUNTS//./\\.}" "$1/.gitignore" 2>/dev/null; then return 0; fi
  mkdir -p "$t" 2>/dev/null && [ ! -L "$t" ] && [ ! -L "$t/.gitignore" ] || return 0
  [ -e "$t/.gitignore" ] || printf '*\n' > "$t/.gitignore" 2>/dev/null || return 0
  tf="$(mktemp "$t/counts.json.XXXXXX" 2>/dev/null)" || return 0
  _ab_jnum p "$CNT_IN_PROGRESS"; _ab_jnum r "$CNT_IN_REVIEW"; _ab_jnum n "$CNT_NEED_YOU"
  _ab_jnum w "$CNT_WORKING"; _ab_jnum i "$CNT_IDLE"; _ab_jnum d "$CNT_DEAD"; _ab_jnum k "$CNT_TICK"
  _ab_jmap tasks "$CNT_TASKS"; _ab_jmap status "$CNT_STATUS"; _ab_jmap owners "$CNT_OWNERS"
  _ab_jnum s "${CNT_IN_SESSION:-0}"; _ab_jagents agents "${CNT_IN_SESSION_ROWS:-}"
  { IFS= read -r v < "$(dirname "${BASH_SOURCE[0]:-$0}")/../VERSION"; } 2>/dev/null
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && ver="\"plugin_version\":\"$v\","
  # <plugins>/cache/<mkt>/<name>/<version> ⇒ <plugins>/data/<name>-<mkt>, as check-template-version.sh derives it.
  pr="$(cd -P "$(dirname "${BASH_SOURCE[0]:-$0}")/.." 2>/dev/null && pwd)"; pd="${pr%/*}"; mk="${pd%/*}"; ca="${mk%/*}"; pl="${ca%/*}"
  if [ -n "$pr" ] && [ "${ca##*/}" = cache ] && [ "${pl##*/}" = plugins ]; then
    v=""; { IFS= read -r v < "$pl/data/${pd##*/}-${mk##*/}/latest-version"; } 2>/dev/null
    [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && ver="$ver\"latest_version\":\"$v\","
  fi
  printf '{"in_progress":%s,"in_review":%s,"sessions":{"working":%s,"idle":%s,"dead":%s,"tick_working":%s,"in_session":%s},"need_you":%s,"queue":"%s","task_sessions":%s,"task_status":%s,"task_owner":%s,"in_session_agents":%s,%s"written_at":"%s"}\n' \
    "$p" "$r" "$w" "$i" "$d" "$k" "$s" "$n" "$CNT_QUEUE" "$tasks" "$status" "$owners" "$agents" "$ver" "$CNT_AT" > "$tf" 2>/dev/null && mv -f "$tf" "$f" 2>/dev/null
  rm -f "$tf" 2>/dev/null
  return 0
}
