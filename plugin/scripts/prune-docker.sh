#!/usr/bin/env bash
#
# prune-docker.sh [--yes] <worktree>... — the Docker resources each worktree's compose project made, behind /loopd:prune-wt.
# Owned: a container whose com.docker.compose.project.working_dir is <wt> or under <wt>/; a project name whose every
# container is owned and that is compose's default for basename(<wt>); its networks called <name>_<key> and built
# images called <name>-<service>, or untagged, that no container from elsewhere uses; a volume an owned container
# mounts that carries the name and is called <name>_<key>. What else those containers touch is printed `keep:`.
# Never a pulled image or the build cache; never a forced removal. A running container prints `docker: running: <wt>`
# and skips that worktree whole. --yes removes every worktree's containers first, then networks, volumes and images,
# and prints the VM's reclaim hint, never running it. A failed removal prints `FAILED: left: docker <cmd> <ref>` for it
# and each later resource of that worktree, since a re-run finds none once its containers are gone. No docker CLI, or
# no answer to `docker info` within 5 s: no output, exit 0. PRUNE_DOCKER_INFO names a file that holds that answer, even
# an empty one, for a caller's later calls: absent, it is written; present, it is read and Docker is not asked again.
# Exit: 0 done · 1 a Docker read or removal failed, or --yes met a running container · 2 usage. Reasoning: loopd-core/task-091.
set -uo pipefail
unset CDPATH

fatal() { printf 'error: %s\n' "$*" >&2; exit 2; }
YES=0
[ "${1:-}" = --yes ] && { YES=1; shift; }
[ "$#" -gt 0 ] || fatal "usage: $(basename "$0") [--yes] <worktree>..."
WTS=""
for a in "$@"; do
  case "$a" in /*) ;; *) fatal "not an absolute path: $a" ;; esac
  WTS="$WTS${a%/}"$'\n'
done

command -v docker >/dev/null 2>&1 || exit 0
bounded() { # <seconds> <cmd>... — killed at the bound; SIGALRM alone does not stop the Go docker CLI
  local s=$1 pid dog rc; shift
  "$@" </dev/null 2>/dev/null & pid=$!
  ( sleep "$s"; kill "$pid" 2>/dev/null; sleep 1; kill -9 "$pid" 2>/dev/null ) >/dev/null 2>&1 & dog=$!
  wait "$pid"; rc=$?
  kill "$dog" 2>/dev/null; wait "$dog" 2>/dev/null
  return "$rc"
}
if [ -n "${PRUNE_DOCKER_INFO:-}" ] && [ -e "$PRUNE_DOCKER_INFO" ]; then INFO="$(cat "$PRUNE_DOCKER_INFO")"
else
  INFO="$(bounded 5 docker info --format '{{.ServerVersion}}|{{.Name}}|{{.OperatingSystem}}')" || INFO=""
  [ -z "${PRUNE_DOCKER_INFO:-}" ] || printf '%s\n' "$INFO" > "$PRUNE_DOCKER_INFO"
fi
[ -n "${INFO%%|*}" ] || exit 0

work="$(mktemp -d "${TMPDIR:-/tmp}/prune-docker.XXXXXX")" && [ -d "$work" ] || fatal "mktemp failed."
trap 'rm -rf "$work"' EXIT
T=$'\t'; U=$'\037'
LBL='{{.Label "com.docker.compose.project"}}'
unreadable() { printf 'FAILED: docker cannot list its %s, so nothing owned can be told apart. Nothing was removed.\n' "$1" >&2; exit 1; }

: > "$work/c"
bounded 30 docker ps -a --no-trunc --format "{{.ID}}$T{{.State}}$T{{.Names}}$T$LBL$T{{.Label \"com.docker.compose.project.working_dir\"}}$T{{.Mounts}}" \
  > "$work/ps" 2>/dev/null || unreadable containers

PRUNE_DOCKER_WTS="$WTS" awk -F'\t' -v out="$work" '
  BEGIN { n = split(ENVIRON["PRUNE_DOCKER_WTS"], W, "\n") }
  function default_name(wt,   b) { b = tolower(wt); sub(/.*\//, "", b); gsub(/[^a-z0-9_-]/, "", b); sub(/^[_-]+/, "", b); return b }
  function owner(d,   i, best) {
    best = ""
    for (i = 1; i <= n; i++)
      if (W[i] != "" && d != "" && (d == W[i] || index(d, W[i] "/") == 1) && length(W[i]) > length(best)) best = W[i]
    return best
  }
  { o = owner($5)
    if (o != "") print o "\t" $1 "\t" $3 "\t" $2 > (out "/c"); else print $1 > (out "/oc")
    if ($4 != "") { if (!($4 in po)) po[$4] = o; else if (po[$4] != o) po[$4] = "" }
    k = split($6, M, ",")
    for (i = 1; i <= k; i++) {
      if (o == "") { mx[M[i]] = 1; continue }
      if (!(M[i] in mo)) mo[M[i]] = o; else if (mo[M[i]] != o) mx[M[i]] = 1
    }
  }
  END {
    printf "" > (out "/p"); printf "" > (out "/m"); printf "" >> (out "/oc")
    for (p in po) if (po[p] != "") print po[p] "\t" p "\t" (p == default_name(po[p]) ? 1 : 0) > (out "/p")
    for (v in mo) print v "\t" mo[v] "\t" ((v in mx) ? 1 : 0) > (out "/m")
  }' "$work/ps"

: > "$work/cs"; : > "$work/v"; : > "$work/n"; : > "$work/i"; : > "$work/df"; : > "$work/u"
if [ -s "$work/c" ]; then
  bounded 30 docker inspect --size --format "{{.Id}}$T{{.SizeRw}}" $(awk -F'\t' '{ print $2 }' "$work/c") > "$work/cs" || unreadable "container sizes"
  [ -s "$work/oc" ] && { bounded 30 docker inspect --format '{{.Image}}' $(cat "$work/oc") > "$work/u" || unreadable "containers' images"; }
  bounded 30 docker volume ls --format "{{.Name}}$T$LBL" > "$work/v" || unreadable volumes
  bounded 30 docker network ls --no-trunc --format "{{.ID}}$T{{.Name}}$T$LBL" > "$work/n" || unreadable networks
  while IFS="$T" read -r _ p _; do
    bounded 30 docker images --no-trunc --filter "label=com.docker.compose.project=$p" --format "{{.ID}}$T{{.Repository}}$T{{.Tag}}$T{{.Size}}" \
      > "$work/i1" || unreadable images
    sed "s/^/$p$T/" "$work/i1" >> "$work/i"
  done < "$work/p"
  [ -s "$work/m" ] && bounded 15 docker system df -v --format '{{range .Volumes}}{{.Name}} {{.Size}} {{end}}' \
    | awk '{ for (i = 1; i < NF; i += 2) print $i "\t" $(i + 1) }' > "$work/df"
fi

awk -F'\t' -v out="$work" '
  function bytes(s,   u, b) {
    b = s + 0; u = s; sub(/^[0-9.]+/, "", u)
    if (u == "kB" || u == "KB") b *= 1e3; else if (u == "MB") b *= 1e6; else if (u == "GB") b *= 1e9; else if (u == "TB") b *= 1e12
    return b
  }
  function human(b) {
    if (b >= 1e9) return sprintf("%.1f GB", b / 1e9)
    if (b >= 1e6) return sprintf("%.1f MB", b / 1e6)
    return sprintf("%d kB", (b + 999) / 1000)
  }
  function row(wt, rank, kind, ref, shown, sz, b) { printf "%s\037%d\037%s\037%s\037%s\037%s\037%.0f\n", wt, rank, kind, ref, shown, sz, b }
  function keep(wt, what, why) { row(wt, 5, "keep", "", what " — " why, "", 0) }
  FILENAME == out "/p"  { pc[$2] = $1; pown[$2] = $3; next }
  FILENAME == out "/cs" { csz[$1] = $2; next }
  FILENAME == out "/u"  { used[$1] = 1; next }
  FILENAME == out "/df" { vsz[$1] = $2; next }
  FILENAME == out "/m"  { mo[$1] = $2; mx[$1] = $3; next }
  FILENAME == out "/c"  { if ($4 !~ /^(exited|created|dead)$/) { if (!($1 in run)) row($1, 0, "running", "", $3, "", 0); run[$1] = 1 }
                          row($1, 1, "container", $2, $3, human(csz[$2]), csz[$2]); next }
  function named(p, sep) { return "its name is not " p sep "<key>, so compose was given it by name and another checkout may use it" }
  function shared(p) { return "project " p " is not the default name for this worktree, so another checkout may share it" }
  FILENAME == out "/n"  {
    if ($3 != "" && ($3 in pc)) {
      if (!pown[$3]) keep(pc[$3], "network " $2, shared($3))
      else if (index($2, $3 "_") != 1) keep(pc[$3], "network " $2, named($3, "_"))
      else row(pc[$3], 2, "network", $1, $2, "", 0)
    }
    next
  }
  FILENAME == out "/v"  {
    mine = ($2 != "" && ($2 in pc))
    if ($1 in mo) {
      if (mx[$1]) keep(mo[$1], "volume " $1, "a container from elsewhere mounts it")
      else if (mine && pc[$2] == mo[$1] && !pown[$2]) keep(mo[$1], "volume " $1, shared($2))
      else if (mine && pc[$2] == mo[$1] && index($1, $2 "_") != 1) keep(mo[$1], "volume " $1, named($2, "_"))
      else if (mine && pc[$2] == mo[$1]) row(mo[$1], 3, "volume", $1, $1, ($1 in vsz) ? human(bytes(vsz[$1])) : "?", bytes(vsz[$1]))
      else keep(mo[$1], "volume " $1, "it does not carry a project name only this worktree uses")
    } else if (mine) keep(pc[$2], "volume " $1, "no container from the worktree mounts it")
    next
  }
  FILENAME == out "/i"  {
    untagged = ($3 == "<none>" || $4 == "<none>")
    ref = untagged ? $2 : $3 ":" $4
    if (seen[ref]++) next
    shown = untagged ? substr($2, index($2, ":") + 1, 12) : ref
    if (!pown[$1]) keep(pc[$1], "image " shown, shared($1))
    else if ($2 in used) keep(pc[$1], "image " shown, "a container from elsewhere uses it")
    else if ($3 != "<none>" && index($3, $1 "-") != 1 && index($3, $1 "_") != 1) keep(pc[$1], "image " shown, named($1, "-"))
    else row(pc[$1], 4, "image", ref, shown, human(bytes($5)), (img[$2]++) ? 0 : bytes($5))
  }
' "$work/p" "$work/cs" "$work/u" "$work/df" "$work/m" "$work/c" "$work/n" "$work/v" "$work/i" \
  | sort -t "$U" -k1,1 -k2,2n -s > "$work/plan"

awk -F"$U" '$2 == 0 { print $1 }' "$work/plan" > "$work/running"
human() { awk -v b="$1" 'BEGIN { if (b >= 1e9) printf "%.1f GB", b / 1e9; else if (b >= 1e6) printf "%.1f MB", b / 1e6; else printf "%d kB", (b + 999) / 1000 }'; }
label() { printf '%s %s%s' "$1" "$2" "${3:+  ($3)}"; }

n=0; b=0; kept=0; failed=0; bad=""
while IFS="$U" read -r wt rank kind ref shown sz by; do
  if [ "$kind" = running ]; then
    printf 'docker: running: %s  [%s]\n' "$wt" "$shown"; [ "$YES" -eq 0 ] || failed=$((failed + 1)); continue
  fi
  grep -qxF -- "$wt" "$work/running" && continue
  if [ "$kind" = keep ]; then printf 'docker: keep: %s  [%s]\n' "$shown" "$wt"; kept=$((kept + 1)); continue; fi
  if [ "$YES" -eq 0 ]; then
    printf 'docker: would remove: %s  [%s]\n' "$(label "$kind" "$shown" "$sz")" "$wt"; n=$((n + 1)); b=$((b + by)); continue
  fi
  case "$kind" in container) cmd=(rm) ;; network) cmd=(network rm) ;; volume) cmd=(volume rm) ;; image) cmd=(rmi) ;; esac
  if grep -qxF -- "$wt" <<<"$bad"; then printf 'FAILED: left: docker %s %q  [%s]\n' "${cmd[*]}" "$ref" "$wt" >&2; continue; fi
  if ! out="$(docker "${cmd[@]}" "$ref" 2>&1)"; then
    printf 'FAILED: docker kept %s; the rest of this worktree is left too. %s  [%s]\n' "$(label "$kind" "$shown")" "$out" "$wt" >&2
    printf 'FAILED: left: docker %s %q  [%s]\n' "${cmd[*]}" "$ref" "$wt" >&2
    failed=$((failed + 1)); bad="$bad$wt"$'\n'; continue
  fi
  printf 'docker: removed: %s  [%s]\n' "$(label "$kind" "$shown" "$sz")" "$wt"; n=$((n + 1)); b=$((b + by))
done < <(if [ "$YES" -eq 1 ]; then sort -t "$U" -k2,2n -s "$work/plan"; else cat "$work/plan"; fi)

[ -s "$work/plan" ] || exit 0
if [ "$YES" -eq 0 ]; then
  printf 'prune-docker: preview — %d resources, %s would go · kept: %d · %d worktrees running. Nothing was changed.\n' \
    "$n" "$(human "$b")" "$kept" "$(wc -l < "$work/running" | tr -d ' ')"
  exit 0
fi
printf 'prune-docker: %d removed, %s · kept: %d · %d failed.\n' "$n" "$(human "$b")" "$kept" "$failed"
if [ "$n" -gt 0 ]; then
  rest=${INFO#*|}; name=${rest%%|*}; os=${rest#*|}
  case "$name" in
    colima)   hint="colima ssh -- sudo fstrim -av" ;;
    colima-*) hint="colima ssh -p ${name#colima-} -- sudo fstrim -av" ;;
    *)        hint="" ;;
  esac
  if [ -n "$hint" ]; then
    printf 'docker: reclaim: Colima does not shrink its disk on its own; to hand the space back to the host, run: %s\n' "$hint"
  elif [ "$(uname -s)" != Linux ] || case "$os" in *"Docker Desktop"*) true ;; *) false ;; esac; then
    printf 'docker: reclaim: this Docker VM does not shrink its disk on its own; reclaim the space with its own settings.\n'
  fi
fi
[ "$failed" -eq 0 ] || exit 1
exit 0
