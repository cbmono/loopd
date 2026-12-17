#!/usr/bin/env bash
#
# prune-docker.test.sh — plugin/scripts/prune-docker.sh, the Docker half of /loopd:prune-wt.
#
# A stubbed docker (tests/fixtures/docker-stub) holds containers, volumes, networks and images
# labelled for a worktree, a sibling-prefix worktree, a shared project, a project not named
# after its worktree (D494), a running one and another path. The worktree's own go; the rest
# stays. No docker, a daemon that is
# down or hangs: no output, exit 0. Then one reclaim hint per daemon kind.
set -uo pipefail

TPL="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="${PRUNE_DOCKER:-$TPL/plugin/scripts/prune-docker.sh}"
die() { printf 'prune-docker.test: %s\n' "$*" >&2; exit 2; }
[ -f "$SCRIPT" ] || die "script not found at $SCRIPT"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/prune-docker.XXXXXX")" || die "mktemp failed"
trap 'rm -rf "$TMP"' EXIT
BIN="$TMP/bin"; NOBIN="$TMP/nobin"; S="$TMP/state"; LOG="$TMP/docker.log"
mkdir -p "$BIN" "$NOBIN" "$S"
cp "$TPL/tests/fixtures/docker-stub/docker" "$BIN/docker"
printf '#!/bin/sh\necho "${UNAME_S:-Linux}"\n' > "$BIN/uname"; chmod +x "$BIN/docker" "$BIN/uname"
for t in perl mktemp rm awk sed sort grep wc tr xargs basename uname; do ln -s "$(command -v "$t")" "$NOBIN/$t"; done

W=/fx/wt/task-01; W2=/fx/wt/task-012; RUN=/fx/wt/task-run; OTHER=/fx/wt/other
reset() { # <info line>
  printf '%s\n' "$1" > "$S/info"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    c1 exited task-01-web-1   task-01   "$W"       "hostvol"          20000 sha256:aaa111 \
    c2 exited task-01-db-1    task-01   "$W/sub"   "task-01_data,pgdata" 5000 sha256:ddd444 \
    c3 exited task-012-web-1  task-012  "$W2"      ""                 1000 sha256:x3 \
    c4 exited shared-web-1    shared    "$W"       "shared_data"      1000 sha256:bbb222 \
    c5 exited shared-web-2    shared    "$OTHER"   "shared_data"      1000 sha256:bbb222 \
    c6 running task-run-web-1 task-run  "$RUN"     ""                 1000 sha256:ccc333 \
    c7 exited task-run-db-1   task-run  "$RUN"     ""                 1000 sha256:ddd444 \
    c8 exited otherp-web-1    otherp    "$OTHER"   ""                 1000 sha256:ggg888 \
    c9 exited fixed-web-1     fixed     "$W"       "fixed_data"       1000 sha256:fff666 > "$S/containers"
  printf '%s\t%s\n' task-01_data task-01 task-01_orphan task-01 hostvol "" shared_data shared otherp_data otherp \
    shared_extra shared fixed_data fixed pgdata task-01 > "$S/volumes"
  printf '%s\t%s\t%s\n' n1 task-01_default task-01 n2 shared_default shared n3 task-run_default task-run n4 bridge "" \
    n5 fixed_default fixed n6 sharednet task-01 > "$S/networks"
  printf '%s\t%s\t%s\t%s\t%s\n' task-01 sha256:aaa111 task-01-web latest 600MB task-01 sha256:eee555 '<none>' '<none>' 50MB \
    shared sha256:bbb222 shared-web latest 300MB task-run sha256:ccc333 task-run-web latest 100MB \
    fixed sha256:fff666 fixed-web latest 70MB task-01 sha256:abc777 org/api 1 90MB \
    task-01 sha256:ggg888 '<none>' '<none>' 80MB > "$S/images"
  printf '%s\t%s\n' task-01_data 48MB task-01_orphan 1GB > "$S/df"
  printf 'sha256:ddd444\tpostgres\t16\t400MB\n' > "$S/pulled"
}

pass=0; fail=0; OUT=""; RC=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
       else printf '  FAIL  %s — got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }
run() { : > "$LOG"; OUT="$(PATH="$BIN:$PATH" DOCKER_STATE="$S" DOCKER_LOG="$LOG" bash "$SCRIPT" "$@" 2>&1)"; RC=$?; }
lines() { grep -c -- "$1" <<<"$OUT" | tr -d ' '; }
has() { grep -q "^$2	" "$S/$1" && echo yes || echo no; }

echo "== no docker, a daemon that is down, a daemon that hangs: silence, exit 0 =="
reset '29.0|colima|Ubuntu 24.04 LTS'
OUT="$(PATH="$NOBIN" "$BASH" "$SCRIPT" "$W" 2>&1)"; RC=$?
ok "no docker CLI: no output, exit 0" "$RC:${#OUT}" "0:0"
rm -f "$S/info"; run "$W"
ok "docker info fails: no output, exit 0" "$RC:${#OUT}" "0:0"
printf '|colima|\n' > "$S/info"; run "$W"
ok "docker info exits 0 with no server version: no output, exit 0" "$RC:${#OUT}" "0:0"
reset '29.0|colima|Ubuntu 24.04 LTS'; start=$(date +%s)
OUT="$(PATH="$BIN:$PATH" DOCKER_STATE="$S" DOCKER_HANG=1 bash "$SCRIPT" --yes "$W" 2>&1)"; RC=$?
ok "docker info hangs: no output, exit 0" "$RC:${#OUT}" "0:0"
ok "…within the 5 s bound, though it ignores SIGALRM and SIGTERM" "$([ $(( $(date +%s) - start )) -lt 9 ] && echo yes || echo no)" yes
ok "…and nothing was removed" "$(has containers c1)" yes

echo "== the preview lists what the worktree owns, with sizes, and touches nothing =="
reset '29.0|colima|Ubuntu 24.04 LTS'; run "$W" "$RUN"
ok "preview exits 0" "$RC" 0
for c in task-01-web-1 task-01-db-1 shared-web-1 fixed-web-1; do
  ok "container $c (working_dir is $W or under it) would go" "$(lines "^docker: would remove: container $c  ([0-9.]* [kMG]B)  \[$W\]$")" 1; done
ok "network task-01_default (the owned default project name) would go" "$(lines "^docker: would remove: network task-01_default  \[$W\]$")" 1
ok "image task-01-web:latest (built by the owned project) would go, sized" "$(lines "^docker: would remove: image task-01-web:latest  (600.0 MB)  \[$W\]$")" 1
ok "an image tagged <none> is listed by its id" "$(lines "^docker: would remove: image eee555  (50.0 MB)  \[$W\]$")" 1
ok "volume task-01_data (mounted by an owned container, owned name) would go, sized" "$(lines "^docker: would remove: volume task-01_data  (48.0 MB)  \[$W\]$")" 1
ok "an orphan volume with the owned name is listed kept" "$(lines "^docker: keep: volume task-01_orphan — no container from the worktree mounts it")" 1
ok "a mounted volume with no project name is listed kept" "$(lines "^docker: keep: volume hostvol — it does not carry")" 1
ok "a volume compose was given by name (not task-01_<key>) is listed kept" "$(lines "^docker: keep: volume pgdata — its name is not task-01_<key>")" 1
ok "a network and an image compose was given by name are listed kept" \
   "$(lines "^docker: keep: network sharednet — its name is not task-01_<key>")$(lines "^docker: keep: image org/api:1 — its name is not task-01-<key>")" 11
ok "an untagged image a container from elsewhere uses is listed kept" "$(lines "^docker: keep: image ggg888 — a container from elsewhere uses it  \[$W\]$")" 1
ok "a volume another path's container mounts is listed kept" "$(lines "^docker: keep: volume shared_data — a container from elsewhere")" 1
for r in "volume fixed_data" "network fixed_default" "image fixed-web:latest"; do
  ok "$r (project 'fixed' is not the worktree's default name) is listed kept" "$(lines "^docker: keep: $r — project fixed is not the default name")" 1; done
ok "an unmounted volume of another project is not listed, and no keep row lacks its worktree" \
   "$(lines 'shared_extra'):$(lines '  \[\]$')" "0:0"
ok "a shared project's network and image are not listed" "$(lines 'shared_default\|shared-web:latest')" 0
ok "a sibling-prefix worktree's container is not listed" "$(lines 'task-012')" 0
ok "another path's resources are not listed" "$(lines 'otherp')" 0
ok "a pulled image is never listed" "$(lines 'postgres')" 0
ok "a running container is reported" "$(lines "^docker: running: $RUN  \[task-run-web-1\]$")" 1
ok "…and that worktree lists nothing else" "$(lines "would remove: .*\[$RUN\]")" 0
ok "the preview has its own summary line" "$(lines '^prune-docker: preview — 8 resources, .* · kept: 10 · 1 worktrees running\. Nothing was changed\.$')" 1
ok "one docker info probe per call" "$(grep -c '^info ' "$LOG" | tr -d ' ')" 1
ok "the preview removed nothing" "$(grep -cE '^(rm|rmi|network rm|volume rm) ' "$LOG" | tr -d ' ')" 0

echo "== --yes removes exactly the owned set; the rest stays =="
run --yes "$W"
ok "--yes exits 0" "$RC" 0
for r in "containers c1" "containers c2" "containers c4" "containers c9" "networks n1" "volumes task-01_data"; do
  ok "${r#* } goes" "$(has $r)" no; done
for r in "containers c3" "containers c5" "containers c6" "containers c7" "containers c8" "networks n2" "networks n3" \
         "networks n4" "networks n5" "volumes task-01_orphan" "volumes hostvol" "volumes shared_data" "volumes otherp_data" \
         "volumes fixed_data" "volumes pgdata" "networks n6" "images shared" "images fixed"; do
  ok "${r#* } stays" "$(has $r)" yes; done
ok "task-01-web and the dangling eee555 go; org/api:1 and ggg888 (in use elsewhere) stay" \
   "$(grep -c 'task-01-web\|eee555' "$S/images" | tr -d ' '):$(grep -c 'abc777\|ggg888' "$S/images" | tr -d ' ')" 0:2
ok "the pulled image was never handed to docker" "$(grep -c 'postgres\|ddd444' "$LOG" | tr -d ' ')" 0
ok "the build cache was never touched" "$(grep -c 'builder\|buildx\|system prune' "$LOG" | tr -d ' ')" 0
ok "containers go before the network, volume and image" "$(grep -E '^(rm|network rm|volume rm|rmi) ' "$LOG" | cut -d' ' -f1 | uniq | tr '\n' ' ')" "rm network volume rmi "
ok "no removal carries a force flag" "$(grep -cE -- ' (-f|--force)( |$)' "$LOG" | tr -d ' ')" 0
ok "a removed line per resource and a summary" \
   "$(lines '^docker: removed: ')$(lines '^prune-docker: 8 removed, .* 0 failed\.$')" 81

echo "== a running container under --yes: nothing of that worktree goes, exit 1 =="
run --yes "$RUN"
ok "exit 1, the running container reported" "$RC:$(lines "^docker: running: $RUN ")" "1:1"
ok "…its stopped container and network stay" "$(has containers c7)$(has networks n3)" yesyes
ok "…and nothing was handed to docker rm" "$(grep -cE '^(rm|rmi|network rm|volume rm) ' "$LOG" | tr -d ' ')" 0

echo "== a failed removal is reported, counted, and the rest of that worktree is left =="
reset '29.0|colima|Ubuntu 24.04 LTS'
: > "$LOG"; OUT="$(PATH="$BIN:$PATH" DOCKER_STATE="$S" DOCKER_LOG="$LOG" DOCKER_FAIL=c1 bash "$SCRIPT" --yes "$W" 2>&1)"; RC=$?
ok "exit 1 with a FAILED line naming the container" "$RC:$(lines '^FAILED: docker kept container task-01-web-1')" "1:1"
ok "…and its network stays" "$(has networks n1)" yes
ok "…and each resource left is named with its docker command" "$(lines '^FAILED: left: docker ')" 8
reset '29.0|colima|Ubuntu 24.04 LTS'
: > "$LOG"; OUT="$(PATH="$BIN:$PATH" DOCKER_STATE="$S" DOCKER_LOG="$LOG" DOCKER_FAIL=task-01_data bash "$SCRIPT" --yes "$W" 2>&1)"; RC=$?
ok "a volume that fails after its containers went: exit 1, it and the images after it are named" \
   "$RC:$(lines '^FAILED: left: ' | tr -d ' '):$(lines "^FAILED: left: docker volume rm task-01_data  \[$W\]$")$(lines "^FAILED: left: docker rmi task-01-web:latest  \[$W\]$")" "1:3:11"
LEFT="$(sed -n 's/^FAILED: left: \(docker .*\)  \[.*\]$/\1/p' <<<"$OUT")"
run --yes "$W"
ok "…which a re-run cannot find, since the containers are gone" "$RC:$(has volumes task-01_data)" "0:yes"
while IFS= read -r c; do PATH="$BIN:$PATH" DOCKER_STATE="$S" DOCKER_LOG="$LOG" eval "$c" >/dev/null 2>&1; done <<<"$LEFT"
ok "…so the named commands are what removes them" "$(has volumes task-01_data)$(grep -c 'task-01-web' "$S/images" | tr -d ' ')" no0

echo "== two worktrees at once: every container goes before any image =="
reset '29.0|colima|Ubuntu 24.04 LTS'; W3=/fx/wt/task-03
printf 'c10\texited\ttask-03-web-1\ttask-03\t%s\t\t1000\tsha256:eee555\n' "$W3" >> "$S/containers"
run --yes "$W" "$W3"
ok "task-03's container uses task-01's dangling image: both go, exit 0" "$RC:$(has containers c10):$(grep -c eee555 "$S/images" | tr -d ' ')" "0:no:0"

echo "== the reclaim hint follows a removal, per daemon, and is never run =="
reset '29.0|colima|Ubuntu 24.04 LTS'; run --yes "$W"
ok "Colima: the fstrim line" "$(lines '^docker: reclaim: .*run: colima ssh -- sudo fstrim -av$')" 1
reset '29.0|colima-work|Ubuntu 24.04 LTS'; run --yes "$W"
ok "a Colima profile: its -p flag" "$(lines '^docker: reclaim: .*run: colima ssh -p work -- sudo fstrim -av$')" 1
reset '29.0|docker-desktop|Docker Desktop'; run --yes "$W"
ok "Docker Desktop: one sentence, no command" "$(lines '^docker: reclaim: ')$(lines 'fstrim\|colima')" 10
reset '29.0|buildhost|Ubuntu 24.04 LTS'; run --yes "$W"
ok "native Linux: no hint" "$RC:$(lines 'reclaim')" "0:0"
reset '29.0|colima|Ubuntu 24.04 LTS'; OUT="$(PATH="$BIN:$PATH" DOCKER_STATE="$S" DOCKER_LOG="$LOG" UNAME_S=Darwin bash "$SCRIPT" --yes "$OTHER/none" 2>&1)"
ok "nothing removed: no hint, no output" "${#OUT}" 0
ok "the hint is never run" "$(grep -c 'fstrim\|ssh' "$LOG" | tr -d ' ')" 0

echo "== usage, and a forced removal is impossible by construction =="
ok "a relative path is a usage error" "$(bash "$SCRIPT" wt/x >/dev/null 2>&1; echo $?)" 2
ok "prune-docker.sh has no -f, --force or prune subcommand" \
   "$(grep -cE -- '(^|[[:space:]])(-f|--force)([[:space:]]|$)|(^|[[:space:]])prune([[:space:]]|$)' "$SCRIPT" | tr -d ' ')" 0

echo
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
