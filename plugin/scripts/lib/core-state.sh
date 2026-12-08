# core-state.sh — sourced. The call-site half of core.state's shadow; the adapters are state-adapters.sh.
# cs_begin <caller> [<instance>] once per script run, at top level: reads core.state through core-shim.sh --flag
# (off, or no plugin/core, or loopd-python exit 3: nothing more happens, silently) and sets an EXIT trap that
# calls cs_flush; a script with its own EXIT trap calls cs_flush in it. <instance> defaults to the nearest
# directory above $PWD holding instance.config.json. cs_read <adapter> file|text <input> [<arg>...] -- <cmd>...
# runs <cmd>, passes its stdout and exit code through, and in shadow keeps a copy of <input>, the output and the
# code. cs_flush hands the run's captures to core-shadow.sh batch, detached. Never fails its caller.
# Reasoning: docs/loopd-core-adr.md, loopd-core task-005.
unset CDPATH
CS_BIN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CS_DIR=""; CS_N=0

cs_begin() {
  local d mode found
  CS_DIR=""; CS_N=0; CS_SCRIPT="$1"; CS_INST="${2:-}"
  if [ -z "$CS_INST" ]; then
    d="$PWD"
    while [ -n "$d" ] && [ ! -f "$d/instance.config.json" ]; do d="${d%/*}"; done
    CS_INST="$d"
  fi
  [ -n "$CS_INST" ] && [ -f "$CS_BIN/../core/__main__.py" ] || return 0
  mode="$(bash "$CS_BIN/core-shim.sh" --instance "$CS_INST" --flag state)"
  [ "$mode" = off ] && return 0
  CS_PY="$("$CS_BIN/loopd-python" 2>/dev/null)"; found=$?
  if [ "$found" -ne 0 ]; then
    [ "$found" -eq 3 ] || nohup bash "$CS_BIN/core-shadow.sh" "$CS_INST" "$CS_SCRIPT" resolver "$found" </dev/null >/dev/null 2>&1 &
    return 0
  fi
  CS_DIR="$(mktemp -d "${TMPDIR:-/tmp}/core-state.XXXXXX" 2>/dev/null)" || CS_DIR=""
  [ -z "$CS_DIR" ] || trap cs_flush EXIT
}

cs_read() {
  local adapter="$1" kind="$2" input="$3" f rc args=()
  shift 3
  while [ $# -gt 0 ] && [ "$1" != -- ]; do args+=("$1"); shift; done
  shift
  [ -n "$CS_DIR" ] || { "$@"; return; }
  cs_claim || { "$@"; return; }
  f="$CS_F"
  "$@" > "$f.out" && rc=0 || rc=$?
  cs_copy < "$f.out"
  case "$kind" in
    file) [ -f "$input" ] && [ -r "$input" ] || return "$rc"; cs_copy < "$input" > "$f.in" ;;
    *)    printf '%s' "$input" > "$f.in" ;;
  esac
  printf '%s\n' "$adapter" "$kind" "$rc" ${args[@]+"${args[@]}"} >| "$f"
  return "$rc"
}

cs_claim() {
  local opts="$-" i=0
  set -C
  while [ "$i" -lt 1000 ]; do
    CS_N=$((CS_N + 1)); printf -v CS_F '%s/c.%06d' "$CS_DIR" "$CS_N"
    if { : > "$CS_F"; } 2>/dev/null; then break; fi
    [ -d "$CS_DIR" ] || i=1000
    i=$((i + 1))
  done
  case "$opts" in *C*) ;; *) set +C ;; esac
  [ "$i" -lt 1000 ]
}

cs_copy() {
  local line=""
  while IFS= read -r line; do printf '%s\n' "$line"; done
  [ -z "$line" ] || printf '%s' "$line"
}

cs_flush() {
  [ -n "$CS_DIR" ] && [ -d "$CS_DIR" ] || return 0
  if [ ! -e "$CS_DIR/c.000001" ]; then rmdir "$CS_DIR" 2>/dev/null
  else
    nohup bash "$CS_BIN/core-shadow.sh" "$CS_INST" "$CS_SCRIPT" batch "$CS_PY" \
      "${XDG_CACHE_HOME:-${HOME:-}/.cache}/loopd/pycache" "$CS_DIR" state </dev/null >/dev/null 2>&1 &
  fi
  CS_DIR=""
}
