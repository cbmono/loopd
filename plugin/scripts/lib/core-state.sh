# core-state.sh — sourced. The call-site half of core.state's shadow; the adapters are state-adapters.sh.
# cs_begin <caller> [<instance>] once per script run, at top level: reads core.state through core-shim.sh --flag
# (off, or no plugin/core, or loopd-python exit 3: nothing more happens, silently; a cached interpreter path is
# taken as found and core-shadow.sh re-resolves it) and sets an EXIT trap that
# calls cs_flush; a script with its own EXIT trap calls cs_flush in it. <instance> defaults to the nearest
# directory above $PWD holding instance.config.json. cs_read <adapter> file|text <input> [<arg>...] -- <cmd>...
# runs <cmd>, passes its stdout and exit code through, and in shadow keeps the output, the code and <input> (a
# file by its path) under $TMPDIR/loopd-core-state.$UID. cs_flush hands them to core-shadow.sh batch, detached.
# Reasoning: docs/loopd-core-adr.md, loopd-core task-005.
unset CDPATH
CS_BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CS_RUN=""

cs_begin() {
  local d mode found spool cache
  CS_RUN=""; CS_SCRIPT="$1"; CS_INST="${2:-}"
  if [ -z "$CS_INST" ]; then
    d="$PWD"
    while [ -n "$d" ] && [ ! -f "$d/instance.config.json" ]; do d="${d%/*}"; done
    CS_INST="$d"
  fi
  [ -n "$CS_INST" ] && [ -f "$CS_BIN/../core/__main__.py" ] || return 0
  mode="$(bash "$CS_BIN/core-shim.sh" --instance "$CS_INST" --flag state)"
  [ "$mode" = off ] && return 0
  CS_PY=""
  if [ -z "${LOOPD_PYTHON:-}" ] && [ -n "${XDG_CACHE_HOME:-}${HOME:-}" ]; then
    cache="${XDG_CACHE_HOME:-$HOME/.cache}/loopd/python"
    read -r CS_PY 2>/dev/null < "$cache" || CS_PY=""
  fi
  if [ -z "$CS_PY" ] || [ ! -x "$CS_PY" ]; then
    CS_PY="$("$CS_BIN/loopd-python" 2>/dev/null)"; found=$?
    if [ "$found" -ne 0 ]; then
      [ "$found" -eq 3 ] || nohup bash "$CS_BIN/core-shadow.sh" "$CS_INST" "$CS_SCRIPT" resolver "$found" </dev/null >/dev/null 2>&1 &
      return 0
    fi
  fi
  spool="${TMPDIR:-/tmp}"; spool="${spool%/}/loopd-core-state.${UID:-0}"
  [ -d "$spool" ] || mkdir -m 700 "$spool" 2>/dev/null
  [ -d "$spool" ] && [ -O "$spool" ] && [ ! -L "$spool" ] || return 0
  CS_RUN="$spool/$$.$RANDOM"
  trap cs_flush EXIT
}

cs_read() {
  local adapter="$1" kind="$2" input="$3" f rc args=()
  shift 3
  while [ $# -gt 0 ] && [ "$1" != -- ]; do args+=("$1"); shift; done
  shift
  [ -n "$CS_RUN" ] || { "$@"; return; }
  cs_claim || { "$@"; return; }
  f="$CS_F"
  "$@" > "$f.out" && rc=0 || rc=$?
  cs_copy < "$f.out"
  case "$kind" in
    file) [ -f "$input" ] || return "$rc"; printf '%s' "$input" > "$f.src" ;;
    *)    printf '%s' "$input" > "$f.in" ;;
  esac
  printf '%s\n' "$adapter" "$kind" "$rc" ${args[@]+"${args[@]}"} >| "$f"
  return "$rc"
}

cs_claim() {
  local opts="$-" i=0 n=""
  read -r n 2>/dev/null < "$CS_RUN.c.n"
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  set -C
  while [ "$i" -lt 1000 ]; do
    n=$((10#$n + 1)); printf -v CS_F '%s.c.%06d' "$CS_RUN" "$n"
    if { : > "$CS_F"; } 2>/dev/null; then break; fi
    [ -d "${CS_RUN%/*}" ] || i=1000
    i=$((i + 1))
  done
  case "$opts" in *C*) ;; *) set +C ;; esac
  [ "$i" -lt 1000 ] || return 1
  printf '%s\n' "$n" 2>/dev/null >| "$CS_RUN.c.n"
  return 0
}

cs_copy() {
  local line=""
  while IFS= read -r line; do printf '%s\n' "$line"; done
  [ -z "$line" ] || printf '%s' "$line"
}

cs_flush() {
  [ -n "$CS_RUN" ] && [ -e "$CS_RUN.c.000001" ] || { CS_RUN=""; return 0; }
  nohup bash "$CS_BIN/core-shadow.sh" "$CS_INST" "$CS_SCRIPT" batch \
    "${XDG_CACHE_HOME:-${HOME:-}/.cache}/loopd/pycache" "$CS_RUN" state </dev/null >/dev/null 2>&1 &
  CS_RUN=""
}
