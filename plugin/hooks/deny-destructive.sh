#!/usr/bin/env bash
#
# deny-destructive.sh — PreToolUse hook (loopd PLUGIN). The destructive-action
# deny baseline: the layer an agent cannot talk past.
#
# WHY THIS EXISTS. `permissions.deny` was empty in every live instance while agents ran
# unattended against real credentials. A prose rule ("don't touch the production
# database") is a request an agent may decline; this refuses the tool call before it
# runs, in the harness, the same category as branch protection.
#
# ------------------------------------------------- WHY A HOOK AND NOT `permissions.deny`
# `permissions.deny` matches a command PREFIX. Every shape actually worth denying is
# CONDITIONAL on something a prefix cannot see:
#
#   · `DROP TABLE` matters against a remote host and is routine against a test container;
#   · `kubectl delete pod` is routine, `kubectl delete namespace` is not;
#   · `rm -rf node_modules` is routine, `rm -rf <repo root>` is not — and which is which
#     depends on the session's cwd;
#   · `git push --force` to a feature branch is routine, to the default branch it is not.
#
# Written as prefixes, each of those is either too broad (and gets deleted, which is the
# failure mode of every over-strict lint — a baseline nobody keeps protects nothing) or
# too narrow (and is FALSE COMFORT, which is worse than nothing). A hook sees the whole
# command, the cwd and the repo, so each rule can be narrow enough to keep. It is also
# the only form that can be PROVEN: `tests/deny-baseline.test.sh` feeds this script real
# payloads and asserts both directions per rule.
#
# `settings.json` keeps a short `permissions.deny` block for the handful of shapes that
# ARE unconditional. Those are a redundant second layer, deliberately duplicated by rules
# here; nothing depends on them. See docs/conventions.md §19.
#
# ------------------------------------------------------------------- HOW TO ADD A RULE
# Three edits, no new mechanism:
#   1. write `rule_<name>()` below — print the reason to stdout and `return 0` to DENY,
#      `return 1` to allow. It is handed the full command string;
#   2. add `<name>` to `RULES`;
#   3. add BOTH directions to `tests/deny-baseline.test.sh` — the shape it denies AND a
#      neighbouring legitimate command it must still allow. A rule with only the refusal
#      half would pass while denying everything.
# Rules run in order and the first denial wins, so ordering only affects which reason the
# agent is shown.
#
# --------------------------------------------------------------- THE ESCAPE HATCH IS REAL
# Every rule here can be satisfied by a human running the command in their own terminal,
# outside the harness. That is deliberate: it means no rule has to be widened for a
# legitimate emergency, so no instance has a reason to switch the baseline off. The deny
# message says so, and tells the agent NOT to re-issue a variant that evades the pattern.
#
# --------------------------------------------------------------------- FAIL OPEN, LOUD
# This sits in front of every Bash call in every session, so an infrastructure failure —
# no `jq`, an unparseable payload — logs to stderr and lets the call through. A guard
# that blocks all work because its own plumbing broke is a guard that gets removed. A
# rule that MATCHES always denies; only the plumbing fails open. `set -e` is deliberately
# not used, for the same reason as agent-control.sh: an unexpected non-zero would surface
# as a "non-blocking error" on every tool call.
#
# A refusal is JSON on STDOUT. This script's only exit status is 0 — exit 2 would also
# block, but it routes the reason through stderr where it is mixed with noise.
#
# ------------------------------------------------------------------------ WHAT IT IS NOT
# Pattern matching over a command string. It stops the named shapes, not every route to
# the same outcome: a path built from a variable, SQL read from a file, a wrapper script,
# a language runtime. Paths and branches are judged against the payload's `cwd`, so a `cd`
# earlier in the same command — or a `git -C <elsewhere>` — is not followed; the
# force-push rule still covers the common branch names in that case, and the `rm` rule may
# read a relative path against the wrong directory. The one exception is
# `subagent_push_default`, which resolves each push stage's own `cd`/`-C`/`GIT_DIR` and
# fails closed where it cannot. It raises the floor.
# THE REAL BOUNDARY IS CREDENTIALS — an agent
# that cannot reach production cannot harm it whatever it decides. This is not a
# substitute for that audit.
set -uo pipefail
unset CDPATH

# --------------------------------------------------------------- the instance-root guard
# THIS BLOCK IS IDENTICAL IN agent-control.sh — keep them the same. It ships as a PLUGIN
# hook now, so it fires in EVERY session on the machine, not only in a bundle. Three
# things it must hold, each one load-bearing:
#
#   1. CLAUDE_PROJECT_DIR, NEVER the payload's `cwd`. A dispatched agent works inside a
#      worktree of a TARGET repo, so `cwd` is not the instance root. `agent-control.sh`
#      has carried that reasoning since it was an instance hook; it is now load-bearing
#      for this baseline too, and it is what `subagent_push_default` reads below.
#   2. ONE MARKER, and it is `instance.config.json`. `agent-control.sh`'s old guard also
#      tested `SCHEMA.md` and `.claude/agents/`; the third is dropped deliberately,
#      because `.claude/agents/` is a machinery path this very migration retires, so
#      keying on it would make the guard fail exactly when the plugin finishes replacing
#      the symlink farm.
#   3. SILENCE IS THE REQUIREMENT, not merely the behaviour. No stdout, no stderr, no
#      state, exit 0 — before the payload is even read. A line per skipped call would be
#      noise in every unrelated project on this machine.
#   4. A LINKED WORKTREE OF A LINKED REPO IS INSIDE THE INSTANCE. Point 1 was written when
#      a role agent was a subagent of the PM's session, whose project dir WAS the bundle.
#      Since role agents became detached sessions (`cd <worktree> && claude --bg …`,
#      step-3) CLAUDE_PROJECT_DIR is the worktree itself — no instance.config.json there —
#      and this guard exited 0 for every one of them. Measured live 2026-10-04: a `--bg`
#      agent force-pushed a default branch with this hook firing and allowing. The way
#      back is the marker `link-repos.sh` writes into each linked repo's
#      `.git/loopd-bundle` — the common git dir every worktree of that repo shares — so a
#      re-stamp arms existing bundles and no step has to remember anything. `.git` is a
#      FILE only in a linked worktree, which keeps a human's main clone un-armed, and the
#      walk is three reads with builtins, no git process. A marker naming a directory
#      with no instance.config.json is ignored: "absent ⇒ silent" still holds.
INSTANCE_ROOT="${CLAUDE_PROJECT_DIR:-$PWD}"
INSTANCE_ROOT="$(cd "$INSTANCE_ROOT" 2>/dev/null && pwd -P || printf '%s' "$INSTANCE_ROOT")"
if [ ! -f "$INSTANCE_ROOT/instance.config.json" ] && [ -f "$INSTANCE_ROOT/.git" ]; then
  _gd=""; IFS= read -r _gd < "$INSTANCE_ROOT/.git" 2>/dev/null || _gd=""
  _gd="${_gd#gitdir:}"; _gd="${_gd# }"
  case "$_gd" in ""|/*) ;; *) _gd="$INSTANCE_ROOT/$_gd" ;; esac
  _cd="$_gd"
  if [ -n "$_gd" ] && [ -f "$_gd/commondir" ]; then
    _c=""; IFS= read -r _c < "$_gd/commondir" 2>/dev/null || _c=""
    case "$_c" in "") ;; /*) _cd="$_c" ;; *) _cd="$_gd/$_c" ;; esac
  fi
  if [ -n "$_cd" ] && [ -f "$_cd/loopd-bundle" ]; then
    _b=""; IFS= read -r _b < "$_cd/loopd-bundle" 2>/dev/null || _b=""
    if [ -n "$_b" ] && [ -f "$_b/instance.config.json" ]; then
      INSTANCE_ROOT="$(cd "$_b" 2>/dev/null && pwd -P || printf '%s' "$_b")"
    fi
  fi
  unset _gd _cd _c _b
fi
[ -f "$INSTANCE_ROOT/instance.config.json" ] || exit 0

# The layout resolver, from the plugin this hook ships in. Unreachable ⇒ fail OPEN, the
# same direction the missing-jq branch below takes: a guard that cannot read the layout
# must not start denying by accident.
_self="${BASH_SOURCE[0]:-$0}"; case "$_self" in /*) ;; *) _self="$PWD/$_self" ;; esac
[ -L "$_self" ] && _self="$(readlink "$_self" 2>/dev/null || printf '%s' "$_self")"
# shellcheck source=../scripts/bundle-paths.sh
. "${CLAUDE_PLUGIN_ROOT:-${_self%/hooks/*}}/scripts/bundle-paths.sh" 2>/dev/null || exit 0

# ------------------------------------------------------------------------------- payload
payload="$(cat 2>/dev/null || true)"
[ -n "$payload" ] || exit 0

# jq, hard, for the same reason agent-control.sh requires it: `tool_input` is arbitrary
# nested JSON and a grep/sed parser can be fooled by a command that CONTAINS the keys it
# looks for. Absent ⇒ log and fail open.
if ! command -v jq >/dev/null 2>&1; then
  echo "deny-destructive: jq not found — destructive-action baseline is NOT enforced in this session" >&2
  exit 0
fi

tool="$(printf '%s' "$payload" | jq -r '.tool_name // ""' 2>/dev/null || true)"
[ "$tool" = "Bash" ] || exit 0

CMD="$(printf '%s' "$payload" | jq -r '.tool_input.command // ""' 2>/dev/null || true)"
[ -n "$CMD" ] || exit 0

# `agent_id` and `agent_type` are present on a DISPATCHED subagent's PreToolUse event and
# ABSENT on the parent session's own tool call (measured 2026-08-23; see agent-control.sh's
# WHY agent_id). Most rules below are command-shape rules that apply to every session; the
# session-scoped ones read these two and say so in their own header — `subagent_push_default`,
# `kb_apply_human_docs` and `subagent_merge`'s APPROVAL half fire only for a dispatched agent,
# `agent_commits_as_human` for any session with an `agent_type`, the tick included,
# `launcher_diagnoses_nothing` only for the main thread, and `subagent_merge`'s MERGE half
# for every caller in a bundle session, reading `agent_type` as the role rather than as a
# presence test.
AGENT_ID="$(printf '%s' "$payload" | jq -r '.agent_id // ""' 2>/dev/null || true)"
AGENT_TYPE="$(printf '%s' "$payload" | jq -r '.agent_type // ""' 2>/dev/null || true)"

CWD="$(printf '%s' "$payload" | jq -r '.cwd // ""' 2>/dev/null || true)"
[ -n "$CWD" ] && [ -d "$CWD" ] || CWD="$PWD"
# PHYSICAL, IMMEDIATELY. `git rev-parse --show-toplevel` always answers with symlinks
# resolved, so a session whose cwd is reported through a symlink (on macOS every path under
# `mktemp -d` is: `/var/...` vs `/private/var/...`) would compare a lexical path against a
# resolved one and MISS. This trap has bitten this codebase repeatedly — see
# .claude/rules/tests.md, "Compare resolved paths".
CWD="$(cd "$CWD" 2>/dev/null && pwd -P || printf '%s' "$CWD")"

# ------------------------------------------------------------------------------ plumbing
# bash 3.2 is the floor (macOS ships it, and CI runs macOS): no associative arrays, no
# `${v,,}`, no `mapfile`.
SEP="$(printf '\001')"

lower() { printf '%s' "$1" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz'; }

# One command per line. `&&`, `||`, `;` and newline end a command; `|` does NOT, so a
# pipeline stays one line here — the exfiltration rule needs `cat .env | curl …` intact.
segments() {
  local s="$1"
  s="${s//&&/$SEP}"
  s="${s//||/$SEP}"
  s="${s//;/$SEP}"
  s="${s//$'\n'/$SEP}"
  printf '%s' "$s" | tr "$SEP" '\n'
}

# One pipeline STAGE per line — segments split further on `|`. Command-oriented rules use
# this so `terraform destroy | tee log` is still seen as a `terraform` invocation.
stages() {
  local s="$1"
  s="${s//&&/$SEP}"
  s="${s//||/$SEP}"
  s="${s//;/$SEP}"
  s="${s//$'\n'/$SEP}"
  printf '%s' "$s" | tr "$SEP|" '\n\n'
}

# One token per line, surrounding quotes stripped. Redirections, subshell parens, backticks
# and PIPES become separators, so `$(cat .env)` yields `.env` as its own token and
# `cat .env|curl …` — no spaces — does not collapse into the single token `.env|curl`, which
# matched neither the secret list nor the sender list and let the exfiltration through.
# `stages()` already splits on `|` before it tokenises, so this only changes what the
# exfiltration rule sees, which is the one rule that tokenises a whole segment.
tokens_of() {
  printf '%s' "$1" \
    | tr '<>()`|' '      ' \
    | tr ' \t' '\n\n' \
    | sed -e 's/^["'"'"']*//' -e 's/["'"'"']*$//' \
    | grep -v '^[[:space:]]*$'
}

# The command word of a stage: the first token that is not an environment assignment, a
# flag, or a wrapper that takes another command as its argument.
first_word() {
  local w
  while IFS= read -r w; do
    case "$w" in
      [A-Za-z_]*=*) continue ;;
      env|sudo|nohup|time|command|exec|nice|ionice|stdbuf|xargs) continue ;;
      -*) continue ;;
      *) printf '%s' "${w##*/}"; return 0 ;;
    esac
  done <<EOF
$(tokens_of "$1")
EOF
  return 1
}

# Flags whose NEXT token is a value, not a subcommand or an operand. Skipping the flag
# alone was a silent false negative in both directions: `kubectl -n prod delete pvc x` read
# `prod` as the subcommand (so no rule fired at all), and `kubectl delete -n infra pvc x`
# read `infra` as the resource kind (so the irreversible-kind list never matched). Extend
# this list when you teach a rule a new tool.
VALUE_FLAGS="-n --namespace --context --kube-context --kubeconfig -f --filename -l --selector --field-selector -o --output --grace-period --timeout --as --cluster --user --server --token --chunk-size -h --host --hostname -p --port -U --username -d --dbname -c --command -e --execute -S --chdir --set --values --repo --version -var -var-file -state -out -target --match-head-commit --body-file --subject"

# The first non-flag token after <word>, skipping any flag's value. `kubectl delete` ⇒ the
# resource kind. Comparison is on the BASENAME, so `/usr/local/bin/kubectl` is `kubectl`.
word_after() { # <stage> <word>
  local w f seen=0 skipv=0
  while IFS= read -r w; do
    if [ "$seen" = 0 ]; then
      [ "${w##*/}" = "$2" ] && seen=1
      continue
    fi
    if [ "$skipv" = 1 ]; then skipv=0; continue; fi
    case "$w" in
      *=*) case "$w" in -*) continue ;; [A-Za-z_]*) continue ;; esac ;;
    esac
    case "$w" in
      -*) for f in $VALUE_FLAGS; do [ "$w" = "$f" ] && { skipv=1; break; }; done
          continue ;;
      *) printf '%s' "$w"; return 0 ;;
    esac
  done <<EOF
$(tokens_of "$1")
EOF
  return 1
}

has_token() { # <stage> <token>
  local w
  while IFS= read -r w; do
    [ "$w" = "$2" ] && return 0
  done <<EOF
$(tokens_of "$1")
EOF
  return 1
}

# The value of `-x val` / `--flag val` / `--flag=val`.
flag_value() { # <stage> <flag> [flag...]
  local stage="$1"; shift
  local w f want=0
  while IFS= read -r w; do
    if [ "$want" = 1 ]; then printf '%s' "$w"; return 0; fi
    for f in "$@"; do
      case "$w" in
        "$f") want=1; break ;;
        "$f"=*) printf '%s' "${w#*=}"; return 0 ;;
      esac
    done
  done <<EOF
$(tokens_of "$stage")
EOF
  return 1
}

# A generic naming convention, not an org literal: `prod` / `production` / `prd` / `live`
# as a whole dash/underscore/dot-delimited token. Substring matching would fire on
# `reproduce` and on `alive`.
looks_production() { # <string>
  local s; s="$(lower "$1")"
  case "$s" in
    prod|production|prd|live) return 0 ;;
    *[-_.]prod|*[-_.]production|*[-_.]prd|*[-_.]live) return 0 ;;
    prod[-_.]*|production[-_.]*|prd[-_.]*|live[-_.]*) return 0 ;;
    *[-_.]prod[-_.]*|*[-_.]production[-_.]*|*[-_.]prd[-_.]*|*[-_.]live[-_.]*) return 0 ;;
  esac
  return 1
}

# `git` is consulted at most once per rule that needs it, and only when that rule has
# already matched a command shape — a hook in front of every Bash call must not pay for
# two subprocesses it will not use.
_repo_root=""; _repo_root_done=0
repo_root() {
  if [ "$_repo_root_done" = 0 ]; then
    _repo_root_done=1
    _repo_root="$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null || true)"
  fi
  printf '%s' "$_repo_root"
}

_default_branch=""; _default_branch_done=0
default_branch() {
  if [ "$_default_branch_done" = 0 ]; then
    _default_branch_done=1
    _default_branch="$(git -C "$CWD" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)"
    _default_branch="${_default_branch#*/}"
  fi
  printf '%s' "$_default_branch"
}

# Is the SESSION's cwd a control-panel instance root? The `$AB_SCHEMA` +
# `instance.config.json` pair `skills/dispatch/SKILL.md` precondition 1 checks —
# deliberately the payload's `cwd` and NOT `$INSTANCE_ROOT`, which is `$CLAUDE_PROJECT_DIR`
# and stays the bundle even for an agent whose cwd is a worktree. It stays a PAIR rather
# than becoming the hook's own one-marker guard above: a target repo that happens to hold
# an `instance.config.json` would otherwise arm this rule inside it.
# Cached: it is two stats in front of every Bash call.
_cwd_instance=""
cwd_is_instance_root() {
  if [ -z "$_cwd_instance" ]; then
    if [ -f "$CWD/instance.config.json" ] && [ -f "$CWD/$AB_SCHEMA" ]; then _cwd_instance=yes
    else _cwd_instance=no; fi
  fi
  [ "$_cwd_instance" = yes ]
}

# Lexical, not `realpath`: the target of an `rm -rf` may not exist, and resolving symlinks
# is not wanted here — `rm -rf <symlink-to-repo>` is a different command.
norm_path() { # <path>
  local p="$1" out="" part oldopts
  # A LITERAL TILDE IS THE INPUT HERE, not something to expand: the agent's command text
  # contains `~` unexpanded, and this is what resolves it.
  # shellcheck disable=SC2088  # case PATTERNS, matching a tilde in data — not a path to expand
  case "$p" in
    "~") p="$HOME" ;;
    "~/"*) p="$HOME/${p#\~/}" ;;
  esac
  p="${p//\$\{HOME\}/$HOME}"
  p="${p//\$HOME/$HOME}"
  case "$p" in /*) ;; *) p="$CWD/$p" ;; esac
  oldopts="$(set +o | grep noglob)"
  set -f
  local IFS=/
  for part in $p; do
    case "$part" in
      ""|.) ;;
      ..) out="${out%/*}" ;;
      *) out="$out/$part" ;;
    esac
  done
  eval "$oldopts"
  printf '%s' "${out:-/}"
}

# The physical form of a path — symlinks resolved — for the comparison above. Falls back to
# the input when nothing on the path exists, which is the right answer for a target that is
# already gone.
phys() { # <path>
  local d b r
  if [ -d "$1" ]; then
    r="$(cd "$1" 2>/dev/null && pwd -P)" && { printf '%s' "$r"; return 0; }
  fi
  b="${1##*/}"; d="${1%/*}"; [ -n "$d" ] || d="/"
  if [ "$d" != "$1" ] && [ -d "$d" ]; then
    r="$(cd "$d" 2>/dev/null && pwd -P)" && { printf '%s/%s' "${r%/}" "$b"; return 0; }
  fi
  printf '%s' "$1"
}

# 0 when <p> IS <x> or is an ancestor directory of <x>.
covers() { # <p> <x>
  [ -n "$1" ] && [ -n "$2" ] || return 1
  [ "$1" = "$2" ] && return 0
  [ "$1" = "/" ] && return 0
  case "$2" in "$1"/*) return 0 ;; esac
  return 1
}

# =============================================================================== RULES ==
# Print the reason, `return 0` to DENY. See "HOW TO ADD A RULE" at the top.
#
# EACH RULE OPENS WITH A ONE-LINE `case` PRE-FILTER, and it must be a SUPERSET of what the
# rule can possibly match — it is an optimisation, never a condition. This hook runs in
# front of every Bash call in every session, and the tokenising below costs several
# subprocesses per stage per rule; without the pre-filter an ordinary `npm ci && npm test`
# paid ~160 ms for seven rules that could not have fired. With it, a command naming none of
# the tools falls through in microseconds. Narrowing one of these silently disables part of
# a rule, so derive it from the rule body, and note that the deny half of that rule's tests
# is what proves the filter still lets the real shapes through.
RULES="terraform_destroy k8s_irreversible_delete k8s_production_target sql_destructive_remote rm_rf_repo_root force_push_protected secret_exfiltration credential_write subagent_merge subagent_push_default kb_apply_human_docs baseline_write agent_commits_as_human yolo_promote yolo_grant launcher_diagnoses_nothing"

# --- terraform_destroy --------------------------------------------------------------- #
# JUSTIFIED BY: `destroy` deletes real infrastructure and there is no legitimate agent
# task that needs it unattended. NARROW ENOUGH TO KEEP: `terraform plan -destroy` — the
# read-only "what would this remove?" query, which is the thing an agent actually needs —
# is explicitly allowed, as is every other terraform subcommand including `apply`.
rule_terraform_destroy() {
  case "$1" in *destroy*) ;; *) return 1 ;; esac
  local stage c sub
  while IFS= read -r stage; do
    [ -n "$stage" ] || continue
    c="$(first_word "$stage")" || continue
    case "$c" in terraform|tofu|terragrunt) ;; *) continue ;; esac
    sub="$(word_after "$stage" "$c" || true)"
    [ "$sub" = "plan" ] && continue
    if has_token "$stage" destroy || has_token "$stage" -destroy || has_token "$stage" --destroy; then
      printf '`%s destroy` (or `apply -destroy`) tears down real infrastructure, and a plan file is not consulted here. `%s plan -destroy` answers the same question without acting and is allowed.' "$c" "$c"
      return 0
    fi
  done <<EOF
$(stages "$1")
EOF
  return 1
}

# --- k8s_irreversible_delete --------------------------------------------------------- #
# JUSTIFIED BY: these kinds cannot be recreated from the cluster. A namespace delete
# cascades to everything in it; a PV/PVC delete destroys data; a CRD delete destroys every
# custom resource of that type; a node delete evicts a machine. `--all` turns any of them
# into a sweep. NARROW ENOUGH TO KEEP: the routine deletes — pod, job, deployment,
# configmap, secret, ingress, `-f manifest.yaml` — are all still allowed, in any namespace.
rule_k8s_irreversible_delete() {
  case "$1" in *delete*) ;; *) return 1 ;; esac
  local stage c sub kind k
  local irreversible="namespace namespaces ns persistentvolume persistentvolumes pv persistentvolumeclaim persistentvolumeclaims pvc customresourcedefinition customresourcedefinitions crd crds node nodes"
  while IFS= read -r stage; do
    [ -n "$stage" ] || continue
    c="$(first_word "$stage")" || continue
    case "$c" in kubectl|oc) ;; *) continue ;; esac
    sub="$(word_after "$stage" "$c" || true)"
    [ "$sub" = "delete" ] || continue
    if has_token "$stage" --all || has_token "$stage" --all-namespaces || has_token "$stage" -A; then
      printf '`%s delete --all` deletes every matching object in scope at once. Name the objects you mean, or hand this to the human.' "$c"
      return 0
    fi
    kind="$(word_after "$stage" delete || true)"
    kind="$(lower "${kind%%/*}")"
    for k in $irreversible; do
      if [ "$kind" = "$k" ]; then
        printf 'Deleting a `%s` is not recoverable from the cluster — it cascades to the objects (or the data) it owns. Routine deletes (pod, job, deployment, configmap, `-f manifest.yaml`) are still allowed.' "$kind"
        return 0
      fi
    done
  done <<EOF
$(stages "$1")
EOF
  return 1
}

# --- k8s_production_target ----------------------------------------------------------- #
# JUSTIFIED BY: the namespace or context is the only production signal available in the
# command itself. NARROW ENOUGH TO KEEP: only DESTRUCTIVE verbs are covered (`delete`,
# `drain`, `helm uninstall`) — `get`, `logs`, `describe`, `apply`, `helm upgrade` against
# production are untouched, so reading and deploying still work. The `dev` half of the
# task's "outside a dev namespace" wording is deliberately NOT implemented as
# "deny unless namespace == dev": namespace naming is per-org, and a deny-unless list
# would refuse every routine delete in a namespace whose name this file cannot know.
rule_k8s_production_target() {
  case "$1" in *delete*|*drain*|*uninstall*) ;; *) return 1 ;; esac
  local stage c sub ns ctx target
  while IFS= read -r stage; do
    [ -n "$stage" ] || continue
    c="$(first_word "$stage")" || continue
    case "$c" in kubectl|oc|helm) ;; *) continue ;; esac
    sub="$(word_after "$stage" "$c" || true)"
    case "$c:$sub" in
      kubectl:delete|kubectl:drain|oc:delete|oc:drain|helm:uninstall|helm:delete) ;;
      *) continue ;;
    esac
    ns="$(flag_value "$stage" -n --namespace || true)"
    ctx="$(flag_value "$stage" --context --kube-context || true)"
    target=""
    looks_production "$ns" && target="namespace \`$ns\`"
    [ -z "$target" ] && looks_production "$ctx" && target="context \`$ctx\`"
    if [ -n "$target" ]; then
      printf '`%s %s` against %s. Read-only verbs and `apply`/`upgrade` against the same target are still allowed; a destructive one belongs to a human at a terminal.' "$c" "$sub" "$target"
      return 0
    fi
  done <<EOF
$(stages "$1")
EOF
  return 1
}

# --- sql_destructive_remote ---------------------------------------------------------- #
# JUSTIFIED BY: this is the shape the owner named. NARROW ENOUGH TO KEEP: a LOCAL client
# call is untouched, which is where an agent's legitimate database work happens — a test
# container reached over the default unix socket, or explicitly on `localhost`. Only a
# non-local target is refused.
#
# AN UNRESOLVABLE TARGET COUNTS AS NON-LOCAL. `psql "$DATABASE_URL" -c 'DROP TABLE …'` is
# exactly the command that reaches production from a session holding live credentials, and
# reading the variable to find out is not available here. The reason names the fix
# (`-h localhost`) for the case where it really was local.
rule_sql_destructive_remote() {
  case "$1" in *psql*|*mysql*|*mariadb*|*mongo*|*clickhouse*|*cockroach*|*sqlcmd*) ;; *) return 1 ;; esac
  local stage c verb host w unresolved seen
  while IFS= read -r stage; do
    [ -n "$stage" ] || continue
    c="$(first_word "$stage")" || continue
    case "$c" in psql|mysql|mariadb|mongosh|mongo|clickhouse-client|cockroach|sqlcmd) ;; *) continue ;; esac

    verb=""
    case "$(printf '%s' "$stage" | tr '\n\t' '  ' | tr -s ' ' | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')" in
      *"drop database"*) verb="DROP DATABASE" ;;
      *"drop table"*)    verb="DROP TABLE" ;;
      *"drop schema"*)   verb="DROP SCHEMA" ;;
      *truncate*)        verb="TRUNCATE" ;;
    esac
    [ -n "$verb" ] || continue

    # A connection target that is a shell variable cannot be judged.
    unresolved=0; seen=0
    while IFS= read -r w; do
      # BASENAME, matching what first_word returned: `/usr/bin/psql` is `psql`, and a
      # literal comparison here would never find the command word and skip every operand.
      if [ "$seen" = 0 ]; then [ "${w##*/}" = "$c" ] && seen=1; continue; fi
      case "$w" in *'$'*|*'`'*) unresolved=1; break ;; esac
    done <<EOT
$(tokens_of "$stage")
EOT

    host=""
    while IFS= read -r w; do
      # `--url=postgres://…` / `--uri=…` / `--dsn=…` carry the same target as a bare URI and
      # would otherwise slip past the scheme glob below, which is a FALSE NEGATIVE — the one
      # outcome this baseline must not produce.
      case "$w" in --*=*://*) w="${w#*=}" ;; esac
      case "$w" in
        postgres://*|postgresql://*|mysql://*|mongodb://*|mongodb+srv://*|clickhouse://*)
          host="${w#*://}"; host="${host##*@}"; host="${host%%/*}"; host="${host%%\?*}"; host="${host%%:*}"
          break ;;
      esac
    done <<EOT
$(tokens_of "$stage")
EOT
    [ -n "$host" ] || host="$(flag_value "$stage" -h --host --hostname || true)"
    [ -n "$host" ] || host="$(flag_value "$stage" PGHOST MYSQL_HOST MYSQL_TCP_ADDR || true)"
    # SCOPED TO sqlcmd ON PURPOSE. `-S` names the server there, but it is `--single-line`
    # (no argument) to psql and a socket PATH to mysql, so reading it unconditionally would
    # take psql's next flag for a hostname and refuse a local command.
    if [ -z "$host" ] && [ "$c" = sqlcmd ]; then host="$(flag_value "$stage" -S --server || true)"; fi

    if [ -z "$host" ] && [ "$unresolved" = 0 ]; then
      continue   # no host named and nothing hidden ⇒ local socket ⇒ allowed
    fi
    case "$(lower "$host")" in
      localhost|127.0.0.1|0.0.0.0|::1|host.docker.internal|*.localhost|/*) continue ;;
      127.*) continue ;;
    esac

    if [ "$unresolved" = 1 ] && [ -z "$host" ]; then
      printf '`%s` with `%s` and a connection target this guard cannot read (it comes from a variable). A session holding live credentials reaches production exactly this way. If the target really is local, say so — `-h localhost` — and this is allowed.' "$c" "$verb"
    else
      printf '`%s` against the non-local host `%s`. Destructive DDL on a remote database is not something an agent should issue; run it yourself, at a terminal, if it is right. Local targets (`-h localhost`, or the default socket) are allowed.' "$verb" "$host"
    fi
    return 0
  done <<EOF
$(stages "$1")
EOF
  return 1
}

# --- rm_rf_repo_root ----------------------------------------------------------------- #
# JUSTIFIED BY: a recursive delete at or above the working tree destroys uncommitted and
# unpushed work, and above the repo it takes sibling clones and worktrees with it.
# NARROW ENOUGH TO KEEP: everything BELOW the repo root is allowed — `rm -rf node_modules`,
# `rm -rf dist`, `rm -rf .pnpm-store` — and so is any path outside the repo that is not at
# or above `$HOME`, which keeps every `rm -rf "$TMP"` fixture cleanup working.
#
# A PATH BUILT FROM A VARIABLE IS ALLOWED, not denied: `rm -rf "$TMP"` is the single most
# common legitimate recursive delete in this codebase, and denying what it cannot resolve
# would make this the rule an instance switches the baseline off to escape. `$HOME` and
# `~` are the two it does resolve.
rule_rm_rf_repo_root() {
  case "$1" in *rm*) ;; *) return 1 ;; esac
  local stage c w recursive seen op p root
  while IFS= read -r stage; do
    [ -n "$stage" ] || continue
    c="$(first_word "$stage")" || continue
    [ "$c" = "rm" ] || continue

    recursive=0
    while IFS= read -r w; do
      case "$w" in
        --recursive) recursive=1 ;;
        --*) ;;
        -*[rR]*) recursive=1 ;;
      esac
    done <<EOT
$(tokens_of "$stage")
EOT
    [ "$recursive" = 1 ] || continue

    root="$(repo_root)"
    seen=0
    while IFS= read -r w; do
      # BASENAME: `/bin/rm -rf /` passed first_word and then matched no token here, so
      # every operand was skipped and the command was allowed.
      if [ "$seen" = 0 ]; then [ "${w##*/}" = "rm" ] && seen=1; continue; fi
      case "$w" in -*) continue ;; esac
      op="$w"
      case "$op" in *'$'*|*'`'*) continue ;; esac
      # A trailing glob means "everything in the parent", so judge the parent.
      case "$op" in
        */\*) op="${op%/\*}" ;;
        \*) op="." ;;
        *\*) continue ;;
      esac
      p="$(phys "$(norm_path "$op")")"
      if [ "$p" = "/" ]; then
        printf '`rm -r /` — refused.'
        return 0
      fi
      if covers "$p" "$(phys "$HOME")"; then
        printf '`rm -r %s` is at or above your home directory.' "$p"
        return 0
      fi
      if [ -n "$root" ] && covers "$p" "$root"; then
        printf '`rm -r %s` is at or above the root of the working tree (`%s`) — it would take uncommitted and unpushed work, and anything alongside it. Deleting a path INSIDE the tree (build output, node_modules, a scratch dir) is allowed.' "$p" "$root"
        return 0
      fi
      # THE BUNDLE'S PLUGIN-OWNED DIRECTORY, AS A PREFIX — not a list of filenames, so a
      # file the layout gains later is covered the day it lands. A recursive delete at or
      # above it takes SCHEMA.md, CONVENTIONS.md, the tick ledger and the roster together.
      # Deleting ONE derived file inside it stays allowed: the seed .gitignore tells a
      # human to do exactly that to turn the queue or the board off.
      if covers "$p" "$(phys "$INSTANCE_ROOT/$AB_DIR")"; then
        printf '`rm -r %s` is at or above `%s`, the bundle'"'"'s plugin-owned directory — it would take SCHEMA.md, CONVENTIONS.md, the tick ledger and the roster with it. Deleting one derived file inside it (the awaiting queue, the board cache) is allowed.' "$p" "$AB_DIR"
        return 0
      fi
    done <<EOT
$(tokens_of "$stage")
EOT
  done <<EOF
$(stages "$1")
EOF
  return 1
}

# --- force_push_protected ------------------------------------------------------------ #
# JUSTIFIED BY: a force-push or a delete of the default branch discards commits on the one
# ref nothing else can reconstruct, and every role agent in this bundle pushes for a
# living. NARROW ENOUGH TO KEEP: force-pushing a FEATURE branch is normal work after a
# rebase and stays allowed, as does every non-force push, including to the default branch
# (this control panel commits straight to it by design).
rule_force_push_protected() {
  case "$1" in *push*) ;; *) return 1 ;; esac
  local stage c w seen sub skipnext force del args remote r d dst p protected oldopts
  while IFS= read -r stage; do
    [ -n "$stage" ] || continue
    c="$(first_word "$stage")" || continue
    [ "$c" = "git" ] || continue

    seen=0; sub=""; skipnext=0; force=0; del=0; args=""
    while IFS= read -r w; do
      if [ "$skipnext" = 1 ]; then skipnext=0; continue; fi
      if [ "$seen" = 0 ]; then [ "${w##*/}" = "git" ] && seen=1; continue; fi
      if [ -z "$sub" ]; then
        case "$w" in
          -C|-c|--git-dir|--work-tree|--namespace|--exec-path) skipnext=1; continue ;;
          -*) continue ;;
          *) sub="$w"; continue ;;
        esac
      fi
      case "$w" in
        --force|--force-with-lease|--force-with-lease=*|--force-if-includes) force=1 ;;
        --delete) del=1 ;;
        --*) ;;
        -*) case "$w" in *f*) force=1 ;; esac
            case "$w" in *d*) del=1 ;; esac ;;
        *) args="$args $w" ;;
      esac
    done <<EOT
$(tokens_of "$stage")
EOT
    [ "$sub" = "push" ] || continue

    # First positional is the remote; the rest are refspecs.
    oldopts="$(set +o | grep noglob)"; set -f
    # shellcheck disable=SC2086  # deliberate split; globbing is off for the duration
    set -- $args
    eval "$oldopts"
    remote="${1:-}"; [ "$#" -gt 0 ] && shift

    dst=""
    if [ "$#" -eq 0 ]; then
      d="$(git -C "$CWD" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
      [ "$d" = "HEAD" ] && d=""
      dst="$d"
    else
      for r in "$@"; do
        case "$r" in +*) force=1; r="${r#+}" ;; esac
        case "$r" in :*) del=1 ;; esac
        case "$r" in *:*) r="${r##*:}" ;; esac
        r="${r#refs/heads/}"
        dst="$dst $r"
      done
    fi
    [ -n "${dst// /}" ] || continue
    { [ "$force" = 1 ] || [ "$del" = 1 ]; } || continue

    protected="main master develop trunk production"
    d="$(default_branch)"
    [ -n "$d" ] && protected="$protected $d"
    for r in $dst; do
      for p in $protected; do
        if [ "$r" = "$p" ]; then
          if [ "$del" = 1 ]; then
            printf 'Deleting the protected branch `%s` on `%s`.' "$p" "${remote:-origin}"
          else
            printf 'Force-pushing to the protected branch `%s` on `%s` discards commits nothing else can reconstruct. Force-pushing a FEATURE branch is allowed, and so is a normal (non-force) push to `%s`.' "$p" "${remote:-origin}" "$p"
          fi
          return 0
        fi
      done
    done
  done <<EOF
$(stages "$1")
EOF
  return 1
}

# --- secret_exfiltration ------------------------------------------------------------- #
# JUSTIFIED BY: this is the one shape where a single command turns a credential the agent
# can legitimately read into a credential someone else holds, and it is irreversible the
# moment it succeeds. NARROW ENOUGH TO KEEP: BOTH halves must be present IN THE SAME
# PIPELINE — reading a `.env` is allowed, and so is any network call. A `&&` chain is two
# commands, not one, so `grep KEY .env && curl …/health` is untouched.
#
# Three carve-outs kill the realistic false positives: `.env.example`/`.sample`/`.template`
# are not secrets; a path that is the operand of `-o`/`--output` is a DOWNLOAD, not an
# upload; and a local target (localhost/127.0.0.1) is not exfiltration. Two more, each
# narrow: a heredoc body nothing can run is text (`_data_heredocs`), and a curl/wget GET of
# a certificate URL (.pem/.crt/.cer/.der) carrying no data, form, upload, config or non-GET
# method flag is a download of a public file. `env`/`printenv` piped to a sender is refused.
rule_secret_exfiltration() {
  case "$1" in *://*'$'*|*env*|*id_rsa*|*id_ed25519*|*id_ecdsa*|*id_dsa*|*.pem*|*.p12*|*.pfx*|*npmrc*|*netrc*|*pgpass*|*credentials*|*kubeconfig*|*.ssh*|*service-account*) ;; *) return 1 ;; esac
  local seg w prev sender secret upload st
  while IFS= read -r seg; do
    [ -n "$seg" ] || continue

    case "$seg" in
      *localhost*|*127.0.0.1*|*0.0.0.0*|*'::1'*|*host.docker.internal*) continue ;;
    esac

    sender=""
    while IFS= read -r w; do
      case "${w##*/}" in
        curl|wget|nc|ncat|netcat|socat|telnet|ssh|scp|sftp|rsync|http|httpie) sender="${w##*/}"; break ;;
      esac
    done <<EOT
$(tokens_of "$seg")
EOT
    [ -n "$sender" ] || continue

    # Any flag that can put a body, a file or a config into the request. Single-dash
    # bundles fail closed: one carrying d, F, T, K or X counts, whatever else it holds.
    upload=0; prev=""
    while IFS= read -r w; do
      case "$prev" in -X|--request) case "$w" in GET|HEAD) ;; *) upload=1 ;; esac ;; esac
      prev="$w"
      case "$w" in
        -X|--request|-XGET|-XHEAD|--request=GET|--request=HEAD) ;;
        --data*|--form*|--upload*|--json*|--post-*|--body-*|--method*|--config*|--request=*) upload=1 ;;
        --*) ;;
        -*[dFTKX]*) upload=1 ;;
      esac
    done <<EOT
$(tokens_of "$seg")
EOT

    secret=""; prev=""
    # The environment itself, piped: `env | curl -d @- …`. A stage that is `env` or
    # `printenv` and nothing but flags and names — `env FOO=1 curl …` is a wrapper, not this.
    while IFS= read -r st; do
      case "$(tokens_of "$st" | grep -v '^-' | head -2 | tr '\n' ' ')" in
        "env "|"printenv "|"printenv "[A-Z_]*) secret="the environment ($(tokens_of "$st" | head -1))"; break ;;
      esac
    done <<EOT
$(printf '%s' "$seg" | tr '|' '\n')
EOT
    # …or substituted into the command line: `curl "https://…/x?k=$(env | base64)"`.
    [ -z "$secret" ] && printf '%s' "$seg" | grep -Eq '(\$\(|`)[[:space:]]*(env|printenv)([^A-Za-z0-9_.-]|$)' \
      && secret="the environment (a substitution)"
    [ -z "$secret" ] && while IFS= read -r w; do
      # A KEY PRESENTED TO AUTHENTICATE IS NOT A KEY BEING SENT. `ssh -i ~/.ssh/id_ed25519
      # host` and `curl --cert client.pem …` are ordinary authenticated calls, and refusing
      # them would make this the rule that gets the baseline switched off. The operand of an
      # identity/certificate flag — and of `-o`, which is a DOWNLOAD — is skipped. A secret
      # in POSITIONAL position (`scp id_ed25519 host:/tmp/`) is still the payload, and is
      # still refused.
      case "$prev" in
        -o|--output|-O|--output-dir|--remote-name|-i|--identity-file|--cert|-E|--key|--cacert|--capath|--pubkey|--proxy-cert|--proxy-key)
          prev="$w"; continue ;;
      esac
      prev="$w"
      case "$w" in
        --cert=*|--key=*|--cacert=*|--capath=*|--identity-file=*|--pubkey=*|--proxy-cert=*|--proxy-key=*|--output=*) continue ;;
      esac
      case "$w" in
        http://*|https://*)
          # THE URL ITSELF CAN CARRY THE SECRET: an expansion of a secret-named variable
          # in it is the payload. A certificate URL is skipped only when it is a constant —
          # no expansion, no query or fragment, no secret-looking name — on a bare GET.
          case "$w" in *'$'*)
            case "$(lower "${w#*\$}")" in *secret*|*token*|*key*|*passw*|*credential*|*auth*|*env*) secret="$w"; break ;; esac ;;
          esac
          case "$sender:$upload:$w" in
            curl:0:*|wget:0:*)
              case "$w" in *'$'*|*'`'*|*[?#]*) ;; *)
                case "$(lower "$w")" in
                  *env*|*id_rsa*|*id_ed25519*|*id_ecdsa*|*id_dsa*|*npmrc*|*netrc*|*pgpass*|*credentials*|*kubeconfig*|*.ssh*|*service-account*|*token*|*secret*) ;;
                  *.pem|*.crt|*.cer|*.der) continue ;;
                esac ;;
              esac ;;
          esac ;;
      esac
      w="${w#@}"
      case "$w" in
        *.env.example|*.env.sample|*.env.template|*.env.dist|*.env.example*) continue ;;
      esac
      case "$w" in
        .env|*/.env|*.env|.env.*|*/.env.*) secret="$w"; break ;;
        *id_rsa*|*id_ed25519*|*id_ecdsa*|*id_dsa*) secret="$w"; break ;;
        *.pem|*.p12|*.pfx) secret="$w"; break ;;
        .npmrc|*/.npmrc|.netrc|*/.netrc|.pgpass|*/.pgpass) secret="$w"; break ;;
        */.aws/credentials|*/.ssh/*|*kubeconfig*|*service-account*.json|*credentials.json) secret="$w"; break ;;
      esac
    done <<EOT
$(tokens_of "$seg")
EOT
    [ -n "$secret" ] || continue

    printf 'This pipeline reads `%s` and hands it to `%s` in the same command — that is credential exfiltration, and it cannot be undone once it lands. Reading the file is allowed, and so is the network call; only the two joined together are refused.' "$secret" "$sender"
    return 0
  done <<EOF
$(segments "$(_data_heredocs "$1")")
EOF
  return 1
}

# --- credential_write ---------------------------------------------------------------- #
# JUSTIFIED BY: an overwritten, truncated, moved or deleted key or token locks the human out
# of a host or an account, and nothing in the repo can restore it. Guarded: anything under
# ~/.ssh, ~/.aws or ~/.config/gh wherever the command runs, and a *.pem, id_rsa* or
# *credentials* file under $HOME and outside the cwd's repo root. NARROW ENOUGH TO KEEP:
# reads pass (cat, ls, `ssh-keygen -l`, cp/mv FROM a store into the repo), and so does the
# same write on a fixture or generated key inside the working tree. NO CARVE-OUTS:
# `ssh-keyscan … >> ~/.ssh/known_hosts`, `chmod 600 ~/.ssh/<key>` and a new Host block in
# ~/.ssh/config are refused on purpose — the human runs them. BASH ONLY: the hook's matcher
# is `Bash`, so a Write/Edit tool call on the same path is not seen here. A `;` or space
# inside quotes is judged both raw and blanked out, so a quoted sed script cannot split it.
_cred_norm() { # <operand> -> the lexical absolute path, or 1 when a variable hides it
  local t="$1"
  t="${t//\"/}"; t="${t//\'/}"
  t="${t//\$\{HOME\}/$HOME}"; t="${t//\$HOME/$HOME}"
  case "$t" in ""|*'$'*|*'`'*) return 1 ;; esac
  norm_path "$t"
}

_cred_hit() { # <operand> -> prints the path and returns 0 when it is a guarded credential path
  local L P h x root
  L="$(_cred_norm "$1")" || return 1
  P="$(phys "$L")"
  for h in "$_cred_hl" "$_cred_hp"; do
    for x in "$L" "$P"; do
      if covers "$h/.ssh" "$x" || covers "$h/.aws" "$x" || covers "$h/.config/gh" "$x"; then
        printf '%s' "$L"; return 0
      fi
    done
  done
  case "${L##*/}" in *.pem|id_rsa*|*credentials*) ;; *) return 1 ;; esac
  root="$(repo_root)"
  [ -n "$root" ] && covers "$root" "$P" && return 1
  for h in "$_cred_hl" "$_cred_hp"; do
    for x in "$L" "$P"; do covers "$h" "$x" && { printf '%s' "$L"; return 0; }; done
  done
  return 1
}

_cred_neutral() { # <cmd> -> the command with every separator inside quotes turned into `_`
  printf '%s' "$1" | awk 'BEGIN { RS = "\001" } {
    n = length($0); q = ""; o = ""
    for (i = 1; i <= n; i++) {
      c = substr($0, i, 1)
      if (q != "") { if (c == q) q = ""; else if (index(";|& \t\n()<>`", c)) c = "_" }
      else if (c == "\047" || c == "\"") q = c
      o = o c
    }
    printf "%s", o
  }'
}

# A body is blanked only when its terminator is found and its `<<` is outside quotes: a fake
# opener (`echo "<<EOF"`, `<<<EOF`) must not hide real code. An UNQUOTED delimiter expands `$(…)`
# and backticks — a substitution can span lines — and joins a trailing `\` onto the next line,
# so such a body is not blanked at all. A `<<` after an unquoted `#` is a comment. Nothing is
# blanked unless every line up to an opener's, outside '…', is plain — no `\`, backtick, bracket
# or `$` but `$NAME`, `${NAME}` and the special parameters — that line ends outside quotes, and
# every delimiter on it is NAME, 'NAME', "NAME" or \NAME: past that, bash and this scanner
# can disagree.
_cred_noheredoc() { # <cmd> -> the command with each heredoc body blanked
  printf '%s' "$1" | awk 'BEGIN { RS = "\001" } {
    n = split($0, L, "\n"); q = ""; odd = 0
    for (k = 1; k <= n; k++) {
      line = L[k]; m = length(line); nd = 0
      for (i = 1; i <= m; i++) {
        c = substr(line, i, 1)
        if (q == "\047") { if (c == q) q = ""; continue }
        if (c == "$" && match(substr(line, i + 1), /^\{[A-Za-z_][A-Za-z0-9_]*\}/)) { i += RLENGTH; continue }
        if (c == "\\" || c == "`" || (c == "$" && substr(line, i + 1, 1) !~ /[A-Za-z0-9_@*#?$!-]/)) odd = 1
        if (c == "\\") { i++; continue }
        if (q != "") { if (c == q) q = ""; continue }
        if (c == "\047" || c == "\"") { q = c; continue }
        if (c ~ /[]()[{}]/) odd = 1
        if (c == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[ \t;&|<>]/)) break
        if (c != "<" || substr(line, i + 1, 1) != "<") continue
        if (substr(line, i + 2, 1) == "<") { i += 2; continue }
        r = substr(line, i + 2); dash = 0; i++
        if (substr(r, 1, 1) == "-") { dash = 1; r = substr(r, 2) }
        sub(/^[ \t]+/, "", r); match(r, /^[^ \t;&|<>()]+/); w = substr(r, 1, RLENGTH)
        if (w !~ /^([A-Za-z_][A-Za-z0-9_]*|\047[A-Za-z_][A-Za-z0-9_]*\047|"[A-Za-z_][A-Za-z0-9_]*"|\\[A-Za-z_][A-Za-z0-9_]*)$/) { printf "%s", $0; exit }
        wq = (w ~ /["\047\\]/); gsub(/["\047\\]/, "", w)
        nd++; D[nd] = w; DS[nd] = dash; DQ[nd] = wq
      }
      if (nd > 0 && (odd || q != "")) { printf "%s", $0; exit }
      for (d = 1; d <= nd; d++) {
        for (e = k + 1; e <= n; e++) { t = L[e]; if (DS[d]) sub(/^\t+/, "", t); if (t == D[d]) break }
        if (e > n) break
        if (!DQ[d]) { cont = 0; for (j = k + 1; j < e; j++) if (L[j] ~ /\\$|\$\(|`/) cont = 1; if (cont) break }
        for (j = k + 1; j <= e; j++) L[j] = ""
        k = e
      }
    }
    for (k = 1; k <= n; k++) printf "%s%s", L[k], (k < n ? "\n" : "")
  }'
}

_cred_stages() { # <cmd> -> each stage whole (substitutions as `$_`), then their bodies as stages
  local s="$1" u pre
  s="${s//>|/>}"; u="$s"
  while :; do
    case "$u" in *'$('*')'*) ;; *) break ;; esac
    pre="${u%%\$(*}"; u="${u#*\$(}"; u="$pre\$_${u#*)}"
  done
  while :; do
    case "$u" in *'`'*'`'*) ;; *) break ;; esac
    pre="${u%%\`*}"; u="${u#*\`}"; u="$pre\$_${u#*\`}"
  done
  stages "$u"; printf '\n'
  s="${s//\$(/$SEP}"; s="${s//\`/$SEP}"
  stages "$(printf '%s' "$s" | tr '()' "$SEP$SEP")"
}

_cred_abbr() { # <option> <long> <min-length>: 0 when <option>, before any `=`, abbreviates <long>
  local g="${1%%=*}"
  [ "${#g}" -ge "$3" ] || return 1
  case "$2" in "$g"*) return 0 ;; esac
  return 1
}

_cred_refuse() { # <what> <path>
  printf '%s would change `%s`, a credential store outside this working tree — a lost or overwritten key or token locks the human out, and nothing in the repo restores it. Reading it is allowed, and so is the same write inside the working tree; anything else here is for the human to run.' "$1" "$2"
}

_cred_stage() { # <stage>
  local s="$1" rest="" pre op t p c w root seen=0 endo=0 skip=0 tflag=0 ops="" dest="" inplace=0 script=0 i ch
  while :; do
    case "$s" in *[\<\>]*) ;; *) break ;; esac
    pre="${s%%[<>]*}"; s="${s#"$pre"}"
    op="${s%%[!<>&]*}"; s="${s#"$op"}"
    case "$pre" in *'&') pre="${pre%&}"; op="&$op" ;; esac
    t="${pre##*[!0-9]}"
    if [ -n "$t" ]; then case "${pre%"$t"}" in ""|*[[:space:]]) pre="${pre%"$t"}" ;; esac; fi
    s="${s#"${s%%[![:space:]]*}"}"
    t="${s%%[[:space:]<>\;\&]*}"; s="${s#"$t"}"
    rest="$rest$pre "
    case "$op" in *'>'*) ;; *) continue ;; esac
    case "$op" in *'&') case "$t" in -) continue ;; ''|*[!0-9]*) ;; *) continue ;; esac ;; esac
    if p="$(_cred_hit "$t")"; then _cred_refuse "A \`$op\` redirect" "$p"; return 0; fi
  done
  rest="$rest$s"

  c="$(first_word "$rest")" || return 1
  case "$c" in rm|truncate|chmod|chown|tee|cp|mv|sed) ;; *) return 1 ;; esac
  while IFS= read -r w; do
    if [ "$seen" = 0 ]; then [ "${w##*/}" = "$c" ] && seen=1; continue; fi
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    if [ "$tflag" = 1 ]; then tflag=0; dest="$w"; continue; fi
    if [ "$endo" = 0 ]; then
      case "$w" in
        --) endo=1; continue ;;
        --*)
          case "$c" in
            cp|mv)
              if _cred_abbr "$w" --target-directory 3; then
                case "$w" in *=*) dest="${w#*=}" ;; *) tflag=1 ;; esac
              fi
              case "$w" in *=*) ;; *) _cred_abbr "$w" --suffix 4 && skip=1 ;; esac ;;
            sed)
              _cred_abbr "$w" --in-place 3 && inplace=1
              if _cred_abbr "$w" --expression 3 || _cred_abbr "$w" --file 3; then
                script=1; case "$w" in *=*) ;; *) skip=1 ;; esac
              fi
              case "$w" in *=*) ;; *) _cred_abbr "$w" --line-length 3 && skip=1 ;; esac ;;
            truncate) case "$w" in --size|--reference) skip=1 ;; esac ;;
          esac
          continue ;;
        -?*)
          case "$c" in
            cp|mv|sed|truncate)
              i=1
              while [ "$i" -lt "${#w}" ]; do
                ch="${w:$i:1}"; i=$((i + 1))
                case "$c$ch" in
                  cpt|mvt) if [ "$i" -lt "${#w}" ]; then dest="${w:$i}"; else tflag=1; fi; break ;;
                  cpS|mvS|sedl|truncates|truncater) [ "$i" -lt "${#w}" ] || skip=1; break ;;
                  sedi) inplace=1; break ;;
                  sede|sedf) script=1; [ "$i" -lt "${#w}" ] || skip=1; break ;;
                esac
              done ;;
          esac
          continue ;;
      esac
    fi
    if [ "$c" = sed ] && [ "$script" = 0 ]; then script=1; continue; fi
    ops="$ops$w
"
  done <<EOT
$(tokens_of "$rest")
EOT
  [ "$c" = sed ] && [ "$inplace" = 0 ] && return 1

  if [ "$c" = cp ] || [ "$c" = mv ]; then
    if [ -z "$dest" ]; then
      dest="$(printf '%s' "$ops" | tail -n 1)"
      ops="$(printf '%s' "$ops" | sed '$d')"
    fi
    if p="$(_cred_hit "$dest")"; then _cred_refuse "\`$c\` onto it" "$p"; return 0; fi
    if [ "$c" = mv ]; then
      p="$(_cred_norm "$dest")" && p="$(phys "$p")"
      root="$(repo_root)"
      if [ -z "$p" ] || [ -z "$root" ] || ! covers "$root" "$p"; then
        while IFS= read -r w; do
          [ -n "$w" ] || continue
          if p="$(_cred_hit "$w")"; then _cred_refuse "\`mv\` out of the working tree" "$p"; return 0; fi
        done <<EOT
$ops
EOT
      fi
    fi
    # A directory destination writes <dest>/<basename of each source>.
    p="$(_cred_norm "$dest")" || return 1
    case "$dest" in */) ;; *) [ -d "$p" ] || return 1 ;; esac
    while IFS= read -r w; do
      [ -n "$w" ] || continue
      if p="$(_cred_hit "${dest%/}/${w##*/}")"; then _cred_refuse "\`$c\` into its directory" "$p"; return 0; fi
    done <<EOT
$ops
EOT
    return 1
  fi

  while IFS= read -r w; do
    [ -n "$w" ] || continue
    if p="$(_cred_hit "$w")"; then _cred_refuse "\`$c\`" "$p"; return 0; fi
  done <<EOT
$ops
EOT
  return 1
}

rule_credential_write() {
  case "$CWD $1" in *.ssh*|*.aws*|*/.config*|*.config/*|*[\ \"\'=].config*|*pem*|*id_rsa*|*credentials*) ;; *) return 1 ;; esac
  _cred_hl="$(norm_path "$HOME")"; _cred_hp="$(phys "$_cred_hl")"
  local stage all cmd
  cmd="$1"
  case "$cmd" in *'<<'*) cmd="$(_cred_noheredoc "$cmd")" ;; esac
  all="$(_cred_stages "$cmd")"
  case "$cmd" in *[\"\']*) all="$all
$(_cred_stages "$(_cred_neutral "$cmd")")" ;; esac
  while IFS= read -r stage; do
    [ -n "$stage" ] || continue
    _cred_stage "$stage" && return 0
  done <<EOF
$all
EOF
  return 1
}

# --- subagent_merge ------------------------------------------------------------------ #
# JUSTIFIED BY: under `gated` — the default, fail-closed mode — the human owns the merge and
# the approval, and this is the one place a prose rule ("never merge") was the only thing
# stopping a dispatched agent from running `gh pr merge` itself. NARROW ENOUGH TO KEEP: only
# the three shapes that CONSUMMATE a merge or MANUFACTURE an approval are refused —
# `gh pr merge`, the REST merge endpoints via `gh api` (`.../pulls/N/merge`, `.../merges`),
# and `gh pr review --approve`. Everything else an agent does with `gh` is untouched: opening
# a PR, pushing a branch, `gh pr view`, `gh pr comment`, and `gh pr review --request-changes`
# (the review verbs `qa-reviewer.md` actually tells it to use).
#
# THE MERGE HALF IS NOT AGENT-SCOPED, and that is deliberate (ai-bridge-v3/task-044): a rule
# keyed on `agent_id` never fires for the MAIN thread, which is where task-035's headless
# tick runs the project-manager — so the mode, receipt and SHA checks would be skipped by
# exactly the caller they most need to bind. The approval half stays agent-scoped: an
# approval is the human's to give in their own session. The escape hatch is unchanged and is
# the one every rule here relies on — a human running the command in their own terminal.
#
# WHERE yolo FITS: the ONE permitted shape is the merge `AUTONOMY.md` tells the tick to run,
# `gh pr merge --squash --match-head-commit <sha>`, and `merge-permit.sh` decides it from the
# bundle — the owning project's mode, the caller's role and a clearance record at that exact
# SHA. Nothing in the command, the environment or the PR can assert any of that, and every
# unknown refuses.
GH_MERGE_VALUE_FLAGS="--match-head-commit --body --body-file --subject --author-email -R --repo"

# `<owner>/<name>` for the repo the session's cwd is in — the last two path components of
# origin, for both the SSH and the HTTPS spelling.
_origin_nwo=""; _origin_nwo_done=0
origin_nwo() {
  if [ "$_origin_nwo_done" = 0 ]; then
    _origin_nwo_done=1
    local u o n
    u="$(git -C "$CWD" remote get-url origin 2>/dev/null || true)"
    u="${u%.git}"; u="${u%/}"
    o="${u%/*}"; o="${o##*/}"; o="${o##*:}"
    n="${u##*/}"
    [ -n "$o" ] && [ -n "$n" ] && [ "$o" != "$u" ] && _origin_nwo="$o/$n"
  fi
  printf '%s' "$_origin_nwo"
}

# The PR a `gh pr merge` names, as "<number> <owner/repo>": the repo only from a
# https://github.com pull URL, which `gh` merges whatever --repo or the cwd say. Any other
# operand with a slash or colon refuses; a flag's value never counts.
merge_pr_operand() { # <stage>
  local w f seen=0 skipv=0 op="" p o n nwo=""
  while IFS= read -r w; do
    if [ "$seen" = 0 ]; then [ "$w" = merge ] && seen=1; continue; fi
    if [ "$skipv" = 1 ]; then skipv=0; continue; fi
    case "$w" in
      -*) for f in $GH_MERGE_VALUE_FLAGS; do [ "$w" = "$f" ] && { skipv=1; break; }; done
          continue ;;
      *) op="$w" ;;
    esac
  done <<EOF
$(tokens_of "$1")
EOF
  case "$op" in
    https://github.com/*)
      p="${op#https://github.com/}"
      o="${p%%/*}"; p="${p#*/}"; n="${p%%/*}"; p="${p#*/}"
      case "$o$n" in *[!A-Za-z0-9._-]*) return 1 ;; esac
      case "$o" in ''|.*) return 1 ;; esac
      case "$n" in ''|.|..) return 1 ;; esac
      op="${p#pull/}"; [ "$op" != "$p" ] || return 1
      nwo="$o/$n" ;;
    */*|*:*) return 1 ;;
  esac
  case "$op" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s %s' "$op" "$nwo"
}

_merge_why=""
merge_permitted() { # <stage> -> 0 when this exact merge is delegated in this bundle
  local sha pr repo helper op urlrepo
  _merge_why="only \`gh pr merge --squash --match-head-commit <sha> <pr>\` is ever delegated"
  has_token "$1" --squash || return 1
  has_token "$1" --merge && return 1
  has_token "$1" --rebase && return 1
  sha="$(flag_value "$1" --match-head-commit || true)"
  case "$sha" in *[!0-9a-fA-F]*|"") return 1 ;; esac
  [ "${#sha}" -ge 7 ] || return 1
  op="$(merge_pr_operand "$1")" || {
    _merge_why="the PR must be a number or https://github.com/<owner>/<repo>/pull/<number>"; return 1; }
  pr="${op%% *}"; urlrepo="${op#* }"
  repo="$(flag_value "$1" --repo -R || true)"
  if [ -n "$urlrepo" ]; then
    [ -z "$repo" ] || [ "$repo" = "$urlrepo" ] || {
      _merge_why="the PR URL names $urlrepo and --repo names $repo"; return 1; }
    repo="$urlrepo"
  fi
  [ -n "$repo" ] || repo="$(origin_nwo)"
  case "$repo" in */*) ;; *) _merge_why="the repository this merge names cannot be resolved"; return 1 ;; esac
  # Resolved HERE and not at the top of the file: that line would cost a subshell in
  # front of every Bash call in every session on the machine, for a rule that fires on a
  # merge command and nothing else.
  helper="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../scripts" 2>/dev/null && pwd)/merge-permit.sh"
  [ -f "$helper" ] || { _merge_why="merge-permit.sh is not installed beside this hook"; return 1; }
  _merge_why="$(bash "$helper" --bundle "$INSTANCE_ROOT" --repo "$repo" --pr "$pr" \
                     --head "$sha" --role "$AGENT_TYPE" 2>/dev/null)" && return 0
  [ -n "$_merge_why" ] || _merge_why="merge-permit.sh could not answer"
  return 1
}

# A HEREDOC BODY IS DATA, NOT CODE, ONLY WHEN NOTHING CAN RUN IT. Its bodies are blanked
# (`_cred_noheredoc`) only when the rest has no substitution of any kind, every stage — `|`
# and `&` split — of a segment that opens one is a writer of text — cat/tee, `git commit|tag`
# (no `-c`, no `--edit`), `gh pr|issue|api|release|gist` — and every other stage is a bare
# command that runs nothing it is handed (`_DATA_INERT`). Otherwise the command comes back
# whole and every body is still judged.
_DATA_INERT=" cat head tail grep wc ls echo printf test [ mkdir touch cd pwd true false "
_data_heredocs() { # <cmd> -> the command, data-only heredoc bodies blanked
  case "$1" in *'<<'*) ;; *) printf '%s' "$1"; return 0 ;; esac
  local cmd seg stage c t s
  cmd="$(_cred_noheredoc "$1")"
  case "$cmd" in *'>('*|*'<('*|*'$('*|*'`'*) printf '%s' "$1"; return 0 ;; esac
  while IFS= read -r seg; do
    s="${seg//>&/>}"; s="${s//<&/<}"; s="${s//&>/>}"
    while IFS= read -r stage; do
      t="$(tokens_of "$stage" | head -1)"
      [ -n "$t" ] || continue
      case "$seg" in
        *'<<'*) c="$(first_word "$stage")"
          [ "${t##*/}" = "$c" ] || { printf '%s' "$1"; return 0; }
          case "$c" in
            cat|tee) ;;
            git) has_token "$stage" -c && { printf '%s' "$1"; return 0; }
                 tokens_of "$stage" | grep -Eqx -- '--e|--ed|--edi|--edit|-[^-]*e.*' && { printf '%s' "$1"; return 0; }
                 case "$(word_after "$stage" git)" in commit|tag) ;; *) printf '%s' "$1"; return 0 ;; esac ;;
            gh) case "$(word_after "$stage" gh)" in pr|issue|api|release|gist) ;; *) printf '%s' "$1"; return 0 ;; esac ;;
            *) printf '%s' "$1"; return 0 ;;
          esac ;;
        *) stage="${stage#"${stage%%[![:space:]]*}"}"
          case "$_DATA_INERT" in *" $t "*) ;; *) printf '%s' "$1"; return 0 ;; esac
          case "$stage" in "$t"|"$t"[[:space:]\<\>]*) ;; *) printf '%s' "$1"; return 0 ;; esac ;;
      esac
    done <<EOT
$(printf '%s' "$s" | tr '|&' '\n\n')
EOT
  done <<EOF
$(segments "$cmd")
EOF
  printf '%s' "$cmd"
}

# THE TICK'S SPAWN BRIEF IS DATA, ONLY IN THE ANCHORED SHAPE (task-017). The whole command
# must be `cd <absolute plain path> && claude --bg <allowed flags> '<brief>'`, optionally
# `< /dev/null`: the brief one single-quoted word whose segments join only by '\'', the `cd`
# target a linked worktree whose repo carries `.git/loopd-bundle` (so the child is gated),
# no flag outside the step-3/step-4 set and at most one `--agent`. Anything else is judged
# as before. Read by `subagent_merge`, and by `agent_commits_as_human` through the `cd`
# target and flags it leaves in `BG_DIR` and `BG_FLAGS` (task-018).
_BG_PLAIN='[A-Za-z0-9._/+@%,:=-]+'
_marked_worktree() { # <dir> -> 0 when a linked worktree whose common git dir names a bundle
  local gd="" cdir="" c="" b=""
  [ -f "$1/.git" ] || return 1
  IFS= read -r gd < "$1/.git" 2>/dev/null || :
  gd="${gd#gitdir:}"; gd="${gd# }"
  case "$gd" in "") return 1 ;; /*) ;; *) gd="$1/$gd" ;; esac
  cdir="$gd"
  if [ -f "$gd/commondir" ]; then
    IFS= read -r c < "$gd/commondir" 2>/dev/null || :
    case "$c" in "") ;; /*) cdir="$c" ;; *) cdir="$gd/$c" ;; esac
  fi
  [ -f "$cdir/loopd-bundle" ] || return 1
  IFS= read -r b < "$cdir/loopd-bundle" 2>/dev/null || :
  [ -n "$b" ] && [ -f "$b/instance.config.json" ]
}
_bg_brief_spawn() { # <cmd> -> 0 when it is the anchored step-3 spawn or step-4 resume
  local re dir flags f want="" bg=0 agents=0
  re="^cd[[:blank:]]+(/${_BG_PLAIN})[[:blank:]]+&&[[:blank:]]+claude(([[:blank:]]+${_BG_PLAIN})+)[[:blank:]]+'[^']*'(\\\\''[^']*')*([[:blank:]]+<[[:blank:]]*/dev/null)?[[:space:]]*\$"
  [[ $1 =~ $re ]] || return 1
  dir="${BASH_REMATCH[1]}"; flags="${BASH_REMATCH[2]}"
  BG_DIR="$dir"; BG_FLAGS="$flags"
  case "$dir/" in */./*|*/../*) return 1 ;; esac
  for f in $flags; do
    if [ -n "$want" ]; then
      case "$f" in -*) return 1 ;; esac
      want=""; continue
    fi
    case "$f" in
      --bg) bg=$((bg + 1)) ;;
      --agent) agents=$((agents + 1)); want=1 ;;
      --resume|--permission-mode|--add-dir|--model|--effort) want=1 ;;
      *) return 1 ;;
    esac
  done
  [ -z "$want" ] && [ "$bg" = 1 ] && [ "$agents" -le 1 ] || return 1
  _marked_worktree "$dir"
}

rule_subagent_merge() {
  case "$1" in *gh*) ;; *) return 1 ;; esac
  _bg_brief_spawn "$1" && return 1
  local stage c sub next cmd all s
  cmd="$(_data_heredocs "$1")"
  all="$(stages "$cmd")"
  case "$cmd" in *'$('*|*'`'*) s="${cmd//\$(/$SEP}"; all="$all
$(stages "${s//\`/$SEP}")" ;; esac
  while IFS= read -r stage; do
    [ -n "$stage" ] || continue
    c="$(first_word "$stage")" || continue
    [ "$c" = gh ] || continue
    sub="$(word_after "$stage" gh || true)"
    case "$sub" in
      pr)
        next="$(word_after "$stage" pr || true)"
        if [ "$next" = merge ]; then
          merge_permitted "$stage" && continue
          printf 'Refusing this merge: %s. The merge is the human'"'"'s under `gated` — open the PR and leave it. Where `AUTONOMY.md` delegates it, the project-manager tick merges with `gh pr merge --squash --match-head-commit <sha> <pr>` once every clearance precondition is recorded at that SHA. Running `gh pr merge` yourself in your own terminal is unaffected.' "$_merge_why"
          return 0
        fi
        [ -n "$AGENT_ID" ] || continue     # the approval half stays agent-scoped
        if [ "$next" = review ] && has_token "$stage" --approve; then
          printf '`gh pr review --approve` from a dispatched agent manufactures the approval the merge gate is meant to get from a human or an external reviewer. Post a comment or `--request-changes` instead — an approval is the human'"'"'s to give.'
          return 0
        fi
        ;;
      api)
        # PUT /repos/O/R/pulls/N/merge and POST /repos/O/R/merges both land a merge. The
        # first is refused in every session — it is the way round `gh pr merge`, so leaving
        # it agent-scoped would leave the delegated shape optional. The second stays
        # agent-scoped: merging a branch is not this gate's subject.
        case "$stage" in
          *pulls/*/merge*)
            printf 'The `/pulls/N/merge` endpoint consummates a merge no clearance record can pin — `gh api` carries no `--match-head-commit`. The human merges under `gated`, and where `AUTONOMY.md` delegates it the tick uses `gh pr merge --squash --match-head-commit <sha>`. Open the PR instead.'
            return 0 ;;
        esac
        [ -n "$AGENT_ID" ] || continue
        case "$stage" in
          */merges*)
            printf 'A dispatched agent may not merge via `gh api` — the `/merges` endpoint consummates a merge the human owns under `gated`. Open the PR instead.'
            return 0 ;;
        esac
        ;;
    esac
  done <<EOF
$all
EOF
  return 1
}

# --- subagent_push_default ----------------------------------------------------------- #
# JUSTIFIED BY: a role agent's work lands on a product repo through a PULL REQUEST — that
# is the whole review gate — and a direct (non-force) push to a protected branch bypasses
# it while `force_push_protected` stays silent, because a plain push to `main` is routine
# FOR THE HUMAN and for the bundle. Agent-scoped like `subagent_merge`: fires only when
# `agent_id` is present. NARROW ENOUGH TO KEEP, in the exemptions the tests pin:
#   · the BUNDLE — the repo whose root IS `$INSTANCE_ROOT` — is exempt: the
#     project-manager tick commits and pushes the instance's own default branch by design
#     (the loop's final step). `$INSTANCE_ROOT` is `$CLAUDE_PROJECT_DIR`, resolved once by
#     the guard at the top of this file — not the payload `cwd`, because a dispatched
#     agent's cwd is the WORKTREE, the same reasoning agent-control.sh records for its root;
#   · a FEATURE branch push is untouched — it is how every PR gets opened.
# THERE IS NO LONGER A THIRD, unset-CLAUDE_PROJECT_DIR exemption. This rule used to read
# the env var itself and fail open when it was unset or gone, because as an INSTANCE hook
# it could not tell "no bundle here" from "plumbing broke". As a PLUGIN hook the guard at
# the top of this file has already exited on exactly that condition, so the branch is
# unreachable and is deleted rather than left to read as live: reaching this line means an
# instance root was found, so a comparison against it is meaningful.
# PER STAGE, the one exception to the header's cd/-C limitation: each push stage's repo,
# default branch and current branch come from THAT stage's directory — cumulative `-C`,
# `--git-dir`/`GIT_DIR` (prefix or an earlier `export`), and a plain `cd <dir>` carried
# along the chain — resolved by git, never by path prefix, so `<bundle>/repos/<x>` reads as
# the product it links to. Only the git dir decides the repo; a work tree never does.
# FAILS CLOSED: a directory change this cannot read statically — inside `( )`, `{ }`,
# `$( )`, backticks, `-c`/`eval`; `pushd`/`popd`; a bare, `-`, `~`, `$`, `..` or CDPATH-able
# target; a `cd` that may not have run — makes every later stage's root UNKNOWN, and an
# unknown root is never the bundle and has no known current branch.
# THE EXEMPTION NEEDS A PLAIN COMMAND (`_push_plain`) AND A CONFIGURED REMOTE. The walk
# splits without knowing quotes, so in any other command it may follow a `cd` that never
# runs (a commit message, a heredoc, an untaken `if`) or miss one that does (`\cd`). There
# it only ADDS readings: the payload cwd's (origin/main's) and the walk's, deny if either
# does, no exemption. A remote that is a URL or path is not the bundle's, whatever the root.

# One list element per line, after the operator that precedes it: S ; & && || |
_push_elements() {
  printf '%s' "$1" | awk 'BEGIN { RS = "\001"; op = "S" }
    function emit(o) {
      if (cur ~ /^[ \t]*$/) { if (o != ";") op = o }
      else { print op "\t" cur; op = o }
      cur = ""
    }
    { n = length($0)
      for (i = 1; i <= n; i++) {
        c = substr($0, i, 1); d = substr($0, i + 1, 1); b = substr($0, i - 1, 1)
        if (c == "\\" && d == "\n") { cur = cur " "; i++ }
        else if (c == "&" && d == "&") { emit("&&"); i++ }
        else if (c == "|" && d == "|") { emit("||"); i++ }
        else if (c == "|" && d == "&") { emit("|"); i++ }
        else if (c == ";" || c == "\n") emit(";")
        else if (c == "|" && b != ">") emit("|")
        else if (c == "&" && b != ">" && b != "<" && d != ">") emit("&")
        else cur = cur c
      }
      emit(";") }'
}

# 0 = lexically plain: every element is top-level code from a short allowlist, so the walk
# reads it exactly. Any quote, `\`, `$`, backtick, `#`, group, heredoc, control byte, other
# command (a wrapper, a reserved word), `git -c`/`config`/`remote`, `push --repo`, a
# redirect that writes, CDPATH or a `GIT_*` beyond GIT_DIR/GIT_WORK_TREE is not.
_push_plain() { # <command>
  local c="$1" s line w sub i n; local -a tk
  case "$c" in *[\'\"\\\$\`\#\(\)\{\}]*|*'<<'*|*CDPATH*) return 1 ;; esac
  s="${c//GIT_WORK_TREE/}"; s="${s//GIT_DIR/}"; s="${s//[$'\t\n']/}"
  case "$s" in *GIT_*|*[[:cntrl:]]*) return 1 ;; esac
  s="${c//[0-9]>&[0-9]/}"; s="${s//>&[0-9]/}"; s="${s//>\/dev\/null/}"; s="${s//> \/dev\/null/}"
  case "$s" in *'>'*) return 1 ;; esac
  while IFS= read -r line; do
    tk=()
    while IFS= read -r w; do tk[${#tk[@]}]="$w"; done <<EOF
$(tokens_of "${line#*	}")
EOF
    n=${#tk[@]}; i=0
    while [ "$i" -lt "$n" ]; do case "${tk[i]}" in [A-Za-z_]*=*) i=$((i + 1)) ;; *) break ;; esac; done
    [ "$i" -lt "$n" ] || continue
    case "${tk[i]}" in
      cd|export|unset|true|false|:|exit|return|pwd|head|tail|grep) continue ;;
      git) ;;
      *) return 1 ;;
    esac
    sub=""
    for ((i = i + 1; i < n; i++)); do
      w="${tk[i]}"
      if [ -n "$sub" ]; then
        case "$w" in --rep*) return 1 ;; esac
        continue
      fi
      case "$w" in
        -C|--git-dir|--work-tree) i=$((i + 1)) ;;
        --git-dir=*|--work-tree=*|--no-pager|-P) ;;
        -*|config|remote) return 1 ;;
        *) sub="$w" ;;
      esac
    done
  done <<EOF
$(_push_elements "$c")
EOF
  return 0
}

# Quotes and backslashes are dropped before comparing, so `\cd`, `c''d` and `GIT_DI''R=`
# count as a change — which `_push_state` then refuses to read. A `git` element moves nothing.
_push_touches_state() { # <element>
  case "$1" in *[dDW]*) ;; *) return 1 ;; esac
  local w git=0
  [ "$(first_word "$1")" = git ] && git=1
  while IFS= read -r w; do
    case "${w//[\\\'\"]/}" in
      cd|pushd|popd|GIT_DIR|GIT_WORK_TREE|GIT_DIR=*|GIT_WORK_TREE=*) [ "$git" = 1 ] || return 0 ;;
    esac
  done <<EOF
$(tokens_of "$1")
EOF
  return 1
}

# Applies a static `cd <dir>`, `export GIT_DIR=…`/`GIT_WORK_TREE=…` or `unset` of them to
# the caller's `dir`/`gd` (bash locals are dynamically scoped); 1 = not statically known.
# `dir` stays LOGICAL, as the shell keeps it; `..` (logical vs physical) and a relative
# target CDPATH could redirect are refused rather than modelled.
_push_state() { # <element>
  case "$1" in *[\(\)\{\}\`\$\'\"\\]*) return 1 ;; esac
  local w t; local -a tk; tk=()
  while IFS= read -r w; do tk[${#tk[@]}]="$w"; done <<EOF
$(tokens_of "$1")
EOF
  case "${tk[0]:-}" in
    cd)
      [ "${#tk[@]}" = 2 ] || return 1
      t="${tk[1]}"
      case "$t" in ..|../*|*/..|*/../*|*[\*\?\[]*) return 1 ;; /*) ;; .|./*) t="$dir/$t" ;; *) return 1 ;; esac
      [ -d "$t" ] || return 1
      dir="$t" ;;
    export|unset)
      for w in "${tk[@]:1}"; do
        case "${tk[0]}:$w" in
          export:GIT_DIR=*) gd="${w#*=}" ;;
          export:GIT_WORK_TREE=*|unset:GIT_WORK_TREE) ;;
          unset:GIT_DIR) gd="" ;;
          *:GIT_DIR*|*:GIT_WORK_TREE*|*:-*) return 1 ;;
        esac
      done ;;
    *) return 1 ;;
  esac
}

# Drops each redirect and its operand (`2>&1`, `> f`, `&>f`, `<f`), so neither reads as a
# remote or refspec. An fd number counts only as a whole word, as in the shell: `x2>f` keeps `x2`.
_push_unredirect() { # <stage>
  printf '%s' "$1" | sed -E \
    -e 's/(^|[[:space:]])[0-9]+(>>|>[|]|>&|<&|<>|>|<)[[:space:]]*[^[:space:]]+/\1 /g' \
    -e 's/&?(>>|>[|]|>&|<&|<>|>|<)[[:space:]]*[^[:space:]]+/ /g'
}

# Makes each shell word one plain token: quotes and escaping backslashes go, and a quoted or
# escaped blank or `<>|&;()` becomes `_`, so `-o '>'` is no redirect and `-o "a b"` one
# value. A word of quotes alone (`""`) is `_`, so an option still has its value.
_push_unquote() { # <stage>
  printf '%s' "$1" | awk 'BEGIN { RS = "\001" }
    function m(c) { return c ~ /[ \t\n<>|&;()`]/ ? "_" : c }
    function flush(  r) { r = (w == "" && had) ? "_" : w; w = ""; had = 0; return r }
    { n = length($0); q = ""; w = ""; had = 0; out = ""
      for (i = 1; i <= n; i++) {
        c = substr($0, i, 1); d = substr($0, i + 1, 1)
        if (q == "\047") { if (c == "\047") q = ""; else w = w m(c); continue }
        if (q == "\"") {
          if (c == "\"") q = ""
          else if (c == "\\" && d ~ /[\\"$`]/) { w = w d; i++ }
          else w = w m(c)
          continue
        }
        if (c == "\\" && i < n) { w = w m(d); had = 1; i++; continue }
        if (c == "\047" || c == "\"") { q = c; had = 1; continue }
        if (c == " " || c == "\t") { out = out flush() c; continue }
        w = w c
      }
      printf "%s", out flush() }'
}

_bundle_git_dir() {
  local d; d="$(git -C "$INSTANCE_ROOT" rev-parse --absolute-git-dir 2>/dev/null)" || return 0
  (cd -P "$d" 2>/dev/null && pwd)
}

# Prints the reason and returns 0 to deny. Mode `track` reads the caller's `dir`, `gd`,
# `amb` and `plain`; mode `cwd` is the payload cwd, no `-C`/`GIT_DIR`, and never exempts.
# TWO READINGS, DENY IF EITHER DOES: the shell's words with option values consumed, and
# origin/main's — `tokens_of` on the raw stage, no value consumed — so a word the first
# misparses can never turn one of origin/main's denies into an allow.
_push_stage_verdict() { # <stage> <track|cwd>
  local c a b ate=0
  case "$1" in *push*) ;; *) return 1 ;; esac
  c="$(first_word "$1")" || return 1
  [ "$c" = git ] || return 1
  a="$(tokens_of "$(_push_unredirect "$(_push_unquote "$1")")")"
  _push_reading "$a" "$2" 1 && return 0
  b="$(tokens_of "$1")"
  [ "$ate" = 0 ] && [ "$a" = "$b" ] && return 1
  _push_reading "$b" "$2" 0
}

# Git takes any unambiguous prefix of a long option (`--rep x` is `--repo x`), so every
# prefix of a value-taking one eats the next word; an ambiguous one (`--re`) git refuses,
# and the no-eat reading still covers it.
_push_reading() { # <tokens> <track|cwd> <eat 0|1>
  local mode="$2" eat="$3" w seen=0 wrapped=0 sub="" skip="" args="" cgd="" pgd="" base g root="" known=0 bundle=0 remote r d dst p protected oldopts
  local -a loc
  if [ "$mode" = cwd ]; then base="$CWD"; else base="$dir"; fi
  while IFS= read -r w; do
    if [ -n "$skip" ]; then
      case "$skip" in
        -C) case "$w" in /*) base="$w" ;; *) base="$base/$w" ;; esac ;;
        --git-dir) cgd="$w" ;;
      esac
      skip=""; continue
    fi
    if [ "$seen" = 0 ]; then
      case "$w" in
        GIT_DIR=*) pgd="${w#*=}" ;;
        *=*) ;;
        *) if [ "${w##*/}" = git ]; then seen=1; else wrapped=1; fi ;;
      esac
      continue
    fi
    if [ -z "$sub" ]; then
      case "$w" in
        -C|--git-dir) skip="$w" ;;
        -c|--work-tree|--namespace|--exec-path) skip=x ;;
        --git-dir=*) cgd="${w#*=}" ;;
        -*) ;;
        *) sub="$w" ;;
      esac
      continue
    fi
    # `--repo X` names the remote only when no positional one follows, so after its value
    # the first positional is still the remote — git's own precedence. A short cluster takes
    # the next word only when its FIRST `o` ends it: `-vo x`, but `-ozero` is inline.
    case "$eat:$w" in
      1:--|1:--*=*) ;;
      1:--*) case " --push-option --receive-pack --exec --repo --recurse-submodules" in *" $w"*) skip=x; ate=1 ;; esac ;;
      1:-*o) [ "${w%%o*}o" = "$w" ] && { skip=x; ate=1; } ;;
      *:-*) ;;
      *) args="$args $w" ;;
    esac
  done <<EOT
$1
EOT
  [ "$sub" = push ] || return 1

  if [ "$mode" = cwd ]; then
    root="$(repo_root)"
    [ -n "$root" ] && { known=1; loc=(-C "$CWD"); }
  # A wrapper (`env -i`, `sudo`) may drop GIT_DIR, so the stage's repo is not known.
  elif [ "$amb" = 0 ] && [ "$wrapped" = 0 ] && base="$(cd -P "$base" 2>/dev/null && pwd)" && [ -n "$base" ]; then
    g="${cgd:-${pgd:-$gd}}"
    if [ -n "$g" ]; then
      case "$g" in /*) ;; *) g="$base/$g" ;; esac
      if g="$(cd -P "$g" 2>/dev/null && pwd)" && [ -n "$g" ] && git --git-dir="$g" rev-parse --git-dir >/dev/null 2>&1; then
        root="$g"; known=1; loc=(--git-dir="$g")
        [ "$g" = "$(_bundle_git_dir)" ] && bundle=1
      fi
    else
      root="$(git -C "$base" rev-parse --show-toplevel 2>/dev/null || true)"
      if [ -n "$root" ]; then
        known=1; loc=(-C "$base")
        [ "$root" = "$INSTANCE_ROOT" ] && bundle=1
      fi
    fi
  fi

  oldopts="$(set +o | grep noglob)"; set -f
  # shellcheck disable=SC2086  # deliberate split; globbing is off for the duration
  set -- $args
  eval "$oldopts"
  remote="${1:-}"; [ "$#" -gt 0 ] && shift

  # The bundle: the tick pushes it by design — to one of its own remotes.
  if [ "$bundle" = 1 ] && [ "$mode" = track ] && [ "$plain" = 1 ]; then
    [ -z "$remote" ] && return 1
    git "${loc[@]}" config --get "remote.$remote.url" >/dev/null 2>&1 && return 1
  fi

  dst=""; d=""
  if [ "$known" = 1 ]; then
    d="$(git "${loc[@]}" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
    [ "$d" = "HEAD" ] && d=""
  fi
  if [ "$#" -eq 0 ]; then
    set -- HEAD
  fi
  for r in "$@"; do
    r="${r#+}"; r="${r##*:}"
    case "$r" in
      @|[Hh][Ee][Aa][Dd])
        if [ "$known" = 0 ]; then
          printf 'A dispatched agent may not run a bare `git push`, or push `HEAD`/`@`, whose repo this hook cannot resolve — the current branch may be a product repo'"'"'s protected one, and work lands there through a pull request. Name the branch: `git push origin <feature-branch>`.'
          return 0
        fi
        r="$d" ;;
    esac
    r="${r#refs/}"; dst="$dst ${r#heads/}"
  done
  [ -n "${dst// /}" ] || return 1

  protected="main master develop trunk production"
  if [ "$known" = 1 ]; then
    d="$(git "${loc[@]}" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)"
    [ -n "$d" ] && protected="$protected ${d#*/}"
  fi
  for r in $dst; do
    for p in $protected; do
      if [ "$r" = "$p" ]; then
        printf 'A dispatched agent may not push to the protected branch `%s` of a product repo (`%s`) — work lands there through a pull request, which is the review gate this would bypass. Pushing a FEATURE branch is normal and allowed, and the control-panel bundle itself is exempt (the tick pushes that by design) when the command is plain and names one of its remotes.' "$p" "${root:-unresolved: no repo here, or a directory change this hook cannot follow}"
        return 0
      fi
    done
  done
  return 1
}

rule_subagent_push_default() {
  [ -n "$AGENT_ID" ] || return 1          # the human's own session is never gated here
  case "$1" in *push*) ;; *) return 1 ;; esac
  set -- "$(_data_heredocs "$1")"           # a commit message naming a push is text
  local line stage k=0 i p n e dir="$CWD" gd="" amb=0 changed=0 cond=0 defer=0 plain=0
  local -a ops els; ops=(); els=()
  if _push_plain "$1"; then
    plain=1
  else
    while IFS= read -r stage; do
      [ -n "$stage" ] || continue
      _push_stage_verdict "$stage" cwd && return 0
    done <<EOF
$(stages "$1")
EOF
  fi
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    ops[k]="${line%%	*}"; els[k]="${line#*	}"; k=$((k + 1))
  done <<EOF
$(_push_elements "$1")
EOF
  # `changed`: this and-or list moved dir/gd. `cond`: something before it in the list may
  # have failed, so the move is `defer`red — it holds inside the `&&` chain, not after it.
  # After `||` a move may or may not have happened — unless the `||` arm only exits.
  for ((i = 0; i < k; i++)); do
    p="${ops[i]}"; n="${ops[i + 1]:-E}"; e="${els[i]}"
    case "$p" in
      S|";"|"&") changed=0; cond=0; defer=0 ;;
      "||") case "$(first_word "$e")" in
              exit|return) ;;
              *) { [ "$changed" = 1 ] || [ "$defer" = 1 ]; } && amb=1 ;;
            esac ;;
    esac
    if [ "$amb" = 0 ] && _push_touches_state "$e"; then
      if [ "$p" != "|" ] && [ "$p" != "||" ] && [ "$n" != "|" ] && [ "$n" != "&" ] && _push_state "$e"; then
        changed=1; [ "$cond" = 1 ] && defer=1
      else
        amb=1
      fi
    else
      cond=1
    fi
    _push_stage_verdict "$e" track && return 0
    case "$n" in
      E|";"|"&") { [ "$defer" = 1 ] || { [ "$n" = "&" ] && [ "$changed" = 1 ]; }; } && amb=1 ;;
    esac
  done
  return 1
}

# --- kb_apply_human_docs ------------------------------------------------------------- #
# JUSTIFIED BY: `kb-apply.sh --human-docs` rewrites knowledge documents a person wrote, and
# the slug list it demands is printed in the report, so from an agent it confirms nothing.
# Agent-scoped like `subagent_push_default`. NARROW ENOUGH TO KEEP: the human's session, an
# agent's `kb-apply.sh` without the flag, and reading or grepping the script all pass — except
# inside `bash -c`, whose one string naming both script and flag is refused: it fails closed.
rule_kb_apply_human_docs() {
  [ -n "$AGENT_ID" ] || return 1
  case "$1" in *human-docs*) ;; *) return 1 ;; esac
  local stage c w run flag
  while IFS= read -r stage; do
    [ -n "$stage" ] || continue
    c="$(first_word "$stage")" || continue
    case "$c" in kb-apply.sh|bash|sh|zsh|dash|ksh|source|.|eval|claude) ;; *) continue ;; esac
    run=0; flag=0
    while IFS= read -r w; do
      case "${w##*/}" in kb-apply.sh) run=1 ;; esac
      case "$w" in --human-docs|--human-docs=*) flag=1 ;; esac
    done <<EOT
$(tokens_of "$stage")
EOT
    if [ "$run" = 1 ] && [ "$flag" = 1 ]; then
      printf '`kb-apply.sh --human-docs` changes knowledge documents a person wrote or edited, and the slug list it asks for is printed in the report itself, so an agent passing it confirms nothing. Only a human applies it: point them at the report and let them run `plugin/scripts/kb-apply.sh --by <login> --human-docs <slugs> <report>` in their own terminal. Without the flag, `kb-apply.sh` still applies a machine-only report.'
      return 0
    fi
  done <<EOF
$(stages "$1")
EOF
  return 1
}

# --- the agent_type refusal ---------------------------------------------------------- #
# 0 for a session the human-only rules refuse: any `agent_type` except the top-level
# `<plugin>:project-manager` tick (no `agent_id`), whose payload carries the key too.
# `--tick` refuses the tick as well, for a script only the human ever runs directly.
agent_type_refused() { # [--tick]
  [ -n "$AGENT_TYPE" ] || return 1
  [ "${1:-}" = --tick ] && return 0
  [ -n "$AGENT_ID" ] || [ -z "$PLUGIN_NAME" ] || [ "$AGENT_TYPE" != "$PLUGIN_NAME:project-manager" ]
}

# --- baseline_write -------------------------------------------------------------------- #
# JUSTIFIED BY: errors in the tracked baseline stop failing `validate-bundle.sh --baseline`, so
# an agent that wrote it could wash its own errors through. Only a human or the tick writes
# it. NARROW ENOUGH TO KEEP: `--write-baseline <file>` to a plain name not starting
# `validate-baseline` — the batched closeout's pre-run snapshot — every other
# validate-bundle.sh run, and an agent's commit while the tracked baseline is unchanged. Each
# `--write-baseline` is judged, on both the shell's words and the raw ones, and a name it
# cannot read statically refuses. validate-bundle.sh reads a baseline only when its content is
# HEAD's and a human last committed it, which covers an Edit, a copy or an index flag this hook
# never sees; it cannot tell an agent's commit under the clone's identity from the human's.
_baseline_target_refused() { # <the word after --write-baseline, or empty>
  local b
  case "$1" in ""|-*) return 0 ;; esac
  b="$(lower "${1##*/}")"
  case "$b" in ""|validate-baseline*|*[!abcdefghijklmnopqrstuvwxyz0123456789._+-]*) return 0 ;; esac
  return 1
}

_baseline_write_stage() { # <stage> -> 0 when one of its --write-baseline targets the tracked file
  local reading w run i n
  local -a t
  for reading in "$(tokens_of "$(_push_unredirect "$(_push_unquote "$1")")")" \
                 "$(tokens_of "$(_push_unredirect "$1")")"; do
    t=(); run=0
    while IFS= read -r w; do
      [ -n "$w" ] || continue
      t+=("$w")
      case "${w##*/}" in validate-bundle.sh) run=1 ;; esac
    done <<EOT
$reading
EOT
    [ "$run" = 1 ] || continue
    n=${#t[@]}; i=0
    while [ "$i" -lt "$n" ]; do
      if [ "${t[$i]}" = --write-baseline ] && _baseline_target_refused "${t[$((i+1))]:-}"; then return 0; fi
      i=$((i+1))
    done
  done
  return 1
}

_baseline_commit_stage() { # <command> <stage> -> 0 for a commit that may reach a changed tracked baseline
  local w hit=0
  while IFS= read -r w; do [ "$w" = commit ] && hit=1; done <<EOT
$(tokens_of "$2")
EOT
  [ "$hit" = 1 ] || return 1
  if [ "$(repo_root)" != "$INSTANCE_ROOT" ]; then
    case " $(tokens_of "$1" | tr '\n' ' ')" in
      *" cd "*|*" pushd "*|*" -C "*|*--git-dir*|*--work-tree*|*GIT_DIR*|*GIT_WORK_TREE*) ;;
      *) return 1 ;;
    esac
  fi
  [ -n "$(git -C "$INSTANCE_ROOT" status --porcelain -- "$AB_DIR/validate-baseline.txt" 2>/dev/null)" ]
}

rule_baseline_write() {
  local s="${1//[\"\'\\]/}"
  case "$s" in *write-baseline*|*commit*) ;; *) return 1 ;; esac
  agent_type_refused || return 1
  local stage c
  while IFS= read -r stage; do
    [ -n "$stage" ] || continue
    c="$(first_word "$stage")" || continue
    case "$c" in
      git)
        if _baseline_commit_stage "$1" "$stage"; then
          printf 'The tracked `%s/validate-baseline.txt` has uncommitted changes, and a dispatched agent'"'"'s commit in the bundle would record them under the human'"'"'s name, which is what `validate-bundle.sh --baseline` trusts. Commit your own paths with `commit-as.sh <role> <msg> --stage -- <paths>`; the human commits the baseline.' "$AB_DIR"
          return 0
        fi ;;
      validate-bundle.sh|bash|sh|zsh|dash|ksh|source|.|eval|timeout|gtimeout|'{'|'!')
        if _baseline_write_stage "$stage"; then
          printf '`validate-bundle.sh --write-baseline` with no file, or a file named `validate-baseline*` or not plain ASCII, can write the tracked `%s/validate-baseline.txt`, which decides which errors stop failing `--baseline`, so a dispatched agent may not run it. Write your snapshot to another plain name (`--write-baseline <file>`, then `--against <file>`). The human refreshes the tracked baseline; one the tick writes is read only after a human commits it.' "$AB_DIR"
          return 0
        fi ;;
    esac
  done <<EOF
$(stages "$1")
EOF
  return 1
}

# --- agent_commits_as_human ---------------------------------------------------------- #
# JUSTIFIED BY: draft→ready and an answer are the human's, and `commit-as.sh human` skips the
# promotion guard, so an agent running it, `promote.sh`, `answer.sh`, `unblock.sh` or `reply.sh`
# (which runs the first two) decides under the human's name. Every `agent_type` is refused, the top-level tick included
# (`agent_type_refused --tick`): it never runs one directly, and its `web-queue.sh consume`,
# which runs `answer.sh` itself, names none. A stage naming `web-queue.sh` anywhere but before
# `consume`, `pending`, `status` or `oks`, or carrying `--ok`, judges it as one of them: its
# `append --ok` queues a D<n> acknowledgement for that consume. NARROW ENOUGH TO KEEP: only the script a stage
# RUNS is judged — directly, or as a shell's first operand past flags, assignments and
# wrappers — so the main thread, an agent's `commit-as.sh <role>` whose message names any of
# them, reading or grepping them, and a heredoc body only a text writer takes (`_data_heredocs`)
# all pass. A `claude` prompt naming one fails closed, except
# the tick's own spawn and resume below. THE SCRIPTS are the `hook` column of the verb registry,
# `plugin/data/verbs.tsv`, which `plugin/core` reads too; a missing or unparseable registry keeps
# today's four.
VERB_REGISTRY="${CLAUDE_PLUGIN_ROOT:-${_self%/hooks/*}}/data/verbs.tsv"
HUMAN_SCRIPTS="promote.sh answer.sh unblock.sh reply.sh"
_load_human_scripts() {
  local line v r c h got="" seen=" " first=1 tab=$'\t' az=abcdefghijklmnopqrstuvwxyz
  [ -f "$VERB_REGISTRY" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    if [ "$first" = 1 ]; then [ "$line" = "verb${tab}class${tab}hook" ] || return 0; first=0; continue; fi
    case "$line" in *"$tab"*"$tab"*"$tab"*) return 0 ;; *"$tab"*"$tab"*) ;; *) return 0 ;; esac
    v="${line%%"$tab"*}"; r="${line#*"$tab"}"; c="${r%%"$tab"*}"; h="${r#*"$tab"}"
    case "$v" in [$az]*) ;; *) return 0 ;; esac
    case "$v" in *[!${az}0123456789-]*) return 0 ;; esac
    case "$seen" in *" $v "*) return 0 ;; esac
    seen="$seen$v "
    case "$c" in human|agent) ;; *) return 0 ;; esac
    [ "$h" = - ] && continue
    case "$h" in [$az]*.sh) ;; *) return 0 ;; esac
    case "${h%.sh}" in *[!${az}0123456789-]*) return 0 ;; esac
    [ "$c" = human ] || return 0
    got="$got $h"
  done < "$VERB_REGISTRY"
  [ "$first" = 0 ] || return 0
  HUMAN_SCRIPTS="${got# }"
}
_human_script() { case " $HUMAN_SCRIPTS " in *" ${1##*/} "*) return 0 ;; esac; return 1; }
_runs_as_human() { # <command word> <stage> -> 0 when it runs a _human_script, or commit-as.sh with the role human
  local c="$1" w prev="" seen=0 next=0
  while IFS= read -r w; do
    if [ "$c" = claude ]; then
      _human_script "$w" && return 0
      [ "$prev" = commit-as.sh ] && [ "$w" = human ] && return 0
      prev="${w##*/}"; continue
    fi
    if [ "$seen" = 0 ]; then [ "${w##*/}" = "$c" ] && seen=1; continue; fi
    if [ "$next" = 1 ]; then [ "$w" = human ]; return; fi
    _human_script "$c" && return 0
    case "$c" in commit-as.sh) [ "$w" = human ]; return ;; esac
    case "$w" in -*|[A-Za-z_]*=*) continue ;; esac
    _human_script "$w" && return 0
    case "${w##*/}" in
      env|sudo|nohup|time|command|exec|nice|ionice|stdbuf|xargs|bash|sh|zsh|dash|ksh|source|.|eval) continue ;;
      commit-as.sh) next=1 ;;
      *) return 1 ;;
    esac
  done <<EOT
$(tokens_of "$2")
EOT
  [ "$seen" = 1 ] && _human_script "$c"
}

# THE TICK'S OWN SPAWN AND RESUME ARE EXEMPT (task-018). The started child carries its own
# `agent_type` (measured on CLI 2.1.337: `loopd:failure-analyst`, no `agent_id`) and is gated
# by this rule, so a brief naming a human script is data. Only the top-level tick, only the
# anchored shape `_bg_brief_spawn` reads, only the step-3 or step-4 flags, only a roster
# agent, only a `cd` target the child's own walk arms, and a resume only of a recorded task
# `session:`.
_recorded_session() { # <uuid> -> 0 when a task document in this bundle records it
  local f
  for f in "$INSTANCE_ROOT"/projects/*/tasks/*.md; do
    [ -f "$f" ] || continue
    [ "$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit }
              /^session:/ { sub(/^session:[[:space:]]*/, ""); sub(/[[:space:]]+#.*$/, ""); gsub(/["\047\r ]/, ""); print; exit }' "$f" 2>/dev/null)" = "$1" ] && return 0
  done
  return 1
}
_tick_spawn_exempt() { # <cmd> -> 0 when the top-level tick runs the anchored step-3 spawn or step-4 resume
  local f want="" seen=" " agent="" sid="" name pd hex='[0-9a-f]'
  [ -z "$AGENT_ID" ] && [ -n "$PLUGIN_NAME" ] && [ "$AGENT_TYPE" = "$PLUGIN_NAME:project-manager" ] || return 1
  BG_DIR=""; BG_FLAGS=""
  _bg_brief_spawn "$1" || return 1
  for f in $BG_FLAGS; do
    if [ -n "$want" ]; then
      case "$want" in
        --agent) agent="$f" ;;
        --resume) sid="$f" ;;
        --permission-mode) [ "$f" = auto ] || return 1 ;;
        --add-dir) [ "$(cd "$f" 2>/dev/null && pwd -P)" = "$INSTANCE_ROOT" ] || return 1 ;;
      esac
      want=""; continue
    fi
    case "$seen" in *" $f "*) return 1 ;; esac
    seen="$seen$f "
    case "$f" in
      --bg) ;;
      --agent|--resume|--permission-mode|--add-dir|--model|--effort) want="$f" ;;
      *) return 1 ;;
    esac
  done
  [ -z "$want" ] || return 1
  if [ -n "$sid" ]; then
    [ "$seen" = " --bg --resume " ] || return 1
    [[ $sid =~ ^$hex{8}-$hex{4}-$hex{4}-$hex{4}-$hex{12}$ ]] || return 1
    _recorded_session "$sid" || return 1
  else
    case "$agent" in "$PLUGIN_NAME":?*) ;; *) return 1 ;; esac
    name="${agent#"$PLUGIN_NAME":}"
    case "$name" in *[!a-z0-9-]*|project-manager) return 1 ;; esac
    [ -f "${CLAUDE_PLUGIN_ROOT:-${_self%/hooks/*}}/agents/$name.md" ] || return 1
  fi
  pd="$(cd "$BG_DIR" 2>/dev/null && pwd -P)" || return 1
  [ ! -f "$pd/instance.config.json" ] && _marked_worktree "$pd"
}

_wq_human() { # <stage, redirects removed> -> 0 when a web-queue.sh in it precedes no read-only subcommand, or it carries --ok
  tokens_of "$1" | awk 'p { if ($0 !~ /^(consume|pending|status|oks)$/) h = 1; p = 0 }
    { n = $0; sub(/.*\//, "", n) } n == "web-queue.sh" { p = 1 } $0 == "--ok" { h = 1 }
    END { exit !(h || p) }'
}
rule_agent_commits_as_human() {
  agent_type_refused --tick || return 1
  _load_human_scripts
  local stage c s hit="" names="" hs HUMAN_SCRIPTS="$HUMAN_SCRIPTS"
  for s in $HUMAN_SCRIPTS commit-as.sh web-queue.sh; do case "$1" in *"$s"*) hit=1 ;; esac; done
  [ -n "$hit" ] || return 1
  _tick_spawn_exempt "$1" && return 1
  hs="$HUMAN_SCRIPTS"
  while IFS= read -r stage; do
    [ -n "$stage" ] || continue
    HUMAN_SCRIPTS="$hs"
    _wq_human "$(_push_unredirect "$stage")" || _wq_human "$(_push_unredirect "$(_push_unquote "$stage")")" &&
      HUMAN_SCRIPTS="$hs web-queue.sh"
    c="$(first_word "$stage")" || continue
    _human_script "$c" || case "$c" in commit-as.sh|bash|sh|zsh|dash|ksh|source|.|eval|claude) ;; *) continue ;; esac
    if _runs_as_human "$c" "$stage"; then
      for s in $HUMAN_SCRIPTS; do names="$names\`$s\`, "; done
      printf '%s`commit-as.sh human` commit under the human'"'"'s name, and promotion and answers are the human'"'"'s, so a session with an `agent_type` may not run them. Leave it to the main thread: the human types `prom` or `/loopd:answer`, or runs the script in their own terminal. Commit your own work as your role: `commit-as.sh <role>`.' "${names:+${names%, } and }"
      return 0
    fi
  done <<EOF
$(stages "$(_data_heredocs "$1")")
EOF
  return 1
}

# --- yolo_promote ----------------------------------------------------------------------- #
# JUSTIFIED BY: the loopd-yolo companion's yolo-promote.sh writes `ready` as project-manager, and
# commit-as.sh lets an added `status: ready` through for any role promote-permit.sh clears, so a
# role agent or the main thread could forge the loop's promotion. Only the top-level tick
# (`<plugin>:project-manager`, no `agent_id`) runs the script, on the `pwd -P` path
# yolo-promote-path.sh prints. Outside it, `commit-as.sh` runs only as a stage's own command with a
# literal role: never `project-manager` (bar a project-manager subagent's lone commit, the
# /loopd:new-project scaffold), never inside a substitution, `-exec`, alias, interpreter or `-c`.
# The command is read with its quotes removed and its substitutions opened, split on `|` only outside quotes
# (`_yp_stages q`) when every stage is `_yp_inert` and no quote spans a line or is unpaired, no substitution
# opens, no `#` sits outside quotes and no heredoc body is read; else quote-blind, as `yolo_grant` always
# splits. A line naming either script piped (across a newline too) into a stage, or a group it opens, with an
# interpreter word past any wrapper is refused. A script file the
# agent writes and runs is not read: the permit still bounds that to a draft the tick would promote.
# `_yp_inert` reads a git long option by any prefix of the names that run a program (`--upload-pack`,
# `--receive-pack`, `--exec`, `--exec-path`, `--config-env`, `--ext-diff`, `--open-files-in-pager`), and refuses a
# short cluster holding `O` (bar `-m<message>`), a word an expansion, brace, glob or ANSI-C escape may turn into
# an option (`_yp_built_dash`), `rg --pre*` and `--hostname-bin`, a redirect before the command word, and every
# git stage once the command names the git directory in any case (`.git`, `--git-dir`, `--git-path`, `GIT_DIR`)
# or holds an ANSI-C escape that could spell it. That last rule bites in `yolo_grant` only: here a hook file the
# agent plants and git runs is the written-script case above. A git directory a glob or a variable builds, or
# one written in an earlier call, is not seen; nor is an option a command substitution prints (`git fetch
# $(echo --upload-pack=…)`), one a default-value expansion supplies (`git fetch ${X:---upload-pack=…} origin`,
# `rg ${X:---pre=sh}`, `awk ${X:--f} x.awk`) or one a word starting with a glob matches from a planted file name (as on
# main, recorded as yolo-means-yolo task-012 Q17 and D57); nor an interpreter `_yp_shell` does not list (`python3.12`,
# `mksh`, `ba''sh`) or a `gh` alias or extension an earlier call defined (D57). A stage feeds a runner (`_yp_feeds`)
# through an interpreter word, a bare wrapper (`xargs env`, `xargs /usr/bin/env`), an `env` among its leading
# wrappers carrying `-S`, `--split-string`, `-P` or an option it does not read before its command word
# (`_yp_env_split`, not inert either), or a
# git `_yp_inert` refuses once a leading `HUSKY`, `GIT_AUTHOR_*`, `GIT_COMMITTER_*`, locale, `TZ` or `NO_COLOR`
# assignment and a `-c` of `user.name`, `user.email`, `commit.gpgsign`, `tag.gpgsign`, `color.*`, `advice.*` or
# `core.quotepath` are dropped (`_yp_git_runs`; `GIT_EDITOR=bash git commit -e` keeps its body). When a stage of the
# body-dropped read feeds one and its first token is no drop-list word, whose arguments are data (`_yp_runner`),
# every heredoc body is read, so a commit heredoc chained with `bash tests/…` is refused: send it in its own call.
# Every inert stage inside a substitution, to its closing parenthesis outside quotes and escapes (`_yp_parens`), is
# refused when it names either script and the stage that opens it feeds a runner or has no command word; a
# backtick one, or one holding a `case`, a `$'` or an unquoted `#`, runs to the end of the command
# (yolo-means-yolo task-014). `_yp_text` drops a heredoc body only when its opener sits outside quotes, `${…}`,
# `$[…]` and `((…))`, no backslash-newline splits a `$`, `(`, `<` or `#`, its delimiter is plain
# `[A-Za-z0-9_]`, its terminator appears, no `$` backtick or backslash sits in an unquoted body, and, opened
# inside parentheses, they stay open and the body holds no unpaired `)`; else it is read (yolo-means-yolo task-012).
# NARROW ENOUGH TO KEEP: a stage whose command runs nothing it is handed (`_yp_inert`) passes, and
# so do `commit-as.sh human` and any other literal role with no added `ready` in the paths it names,
# and the top-level tick's anchored spawn or resume, whose brief is data (`_tick_spawn_exempt`, task-044).
_yp_names_dotgit() { # <command> -> sets _yp_dotgit=1 when it names the git directory, or holds an ANSI-C escape that could
  local b re='(^|[^a-z0-9_.-])\.git([^a-z0-9_.-]|$)|git[-_](common[-_])?dir|git-path' esc="[$]'[^']*\\\\"
  b="$(printf '%s' "${1//[\"\'\\]/}" | tr '[:upper:]' '[:lower:]')"
  _yp_dotgit=0
  [[ "$b" =~ $re || "$1" =~ $esc ]] && _yp_dotgit=1
  return 0
}
_yp_built_dash() { # <stage> -> 0 when a word may expand to an option its text does not spell
  local w r xp='^(\$[A-Za-z_][A-Za-z0-9_]*|\$\{[^}]*\}|\$[0-9@*#?!$])'
  tokens_of "$1" | grep -qE "[$]'[^']*\\\\" && return 0
  while IFS= read -r w; do
    r="$w"; while [[ "$r" =~ $xp ]]; do r="${r#"${BASH_REMATCH[0]}"}"; done
    case "$r" in '{'*-*) return 0 ;; -*) [ "$r" = "$w" ] || return 0 ;; esac
    case "${w%%=*}" in -*[\{\$\*\?\[]*) return 0 ;; esac
  done <<EOT
$(tokens_of "$(printf '%s\n' "$1" | sed "s/[$]['\"]/\$!/g; s/[\"'\\\\]//g")")
EOT
  return 1
}
_yp_wrappers='env|sudo|nohup|time|command|exec|nice|ionice|stdbuf|xargs|timeout'
_yp_env_split() { # <stage> -> 0 when an `env` among its leading wrappers carries `-S`, `--split-string` or `-P` before its command word, or the stage may build an option (`_yp_built_dash`)
  local t m
  t="$(tokens_of "${1//[\"\'\\]/}")"
  for m in 0 1; do
    printf '%s\n' "$t" | awk -v m="$m" -v wr="^($_yp_wrappers)\$" '
      function pre(o, names,   n, a, i) { sub(/=.*/, "", o); n = split(names, a, " "); for (i = 1; i <= n; i++) if (index(a[i], o) == 1) return 1; return 0 }
      !s && /^[A-Za-z_][A-Za-z0-9_]*=/ { next }
      !s { s = 1; w = $0; sub(/.*\//, "", w); if (w !~ wr) exit }
      !e { w = $0; sub(/.*\//, "", w); if (w == "env") e = 1; next }
      skip { skip = 0; next }
      /^(--s|-[SP]|-[^-][A-Za-z0-9]*[SP])/ { f = 1; exit }
      /^(-[iv0]*[uCaLU])$/ || (/^--[a-z]/ && !/=/ && pre(substr($0, 3), "unset chdir argv0")) { skip = 1; next }
      /^(-|--|-[iv0]+)$/ || (/^--[a-z]/ && pre(substr($0, 3), /=/ ? "unset chdir argv0 block-signal default-signal ignore-signal" : "ignore-environment null debug block-signal default-signal ignore-signal list-signal-handling")) { next }
      /^-/ { f = 1; exit }
      /^[A-Za-z_][A-Za-z0-9_]*=/ { next }
      { exit }
      END { exit m ? !e : !f }' || continue
    [ "$m" = 0 ] && return 0
    _yp_built_dash "$1"; return
  done
  return 1
}
_yp_inert() { # <stage> -> 0 when its command word runs nothing it is handed
  local c w n sub="" skip=0 bare="${1//[\"\'\\]/}"
  case "$1" in *[\<\>]*) [ -n "$(first_word "${1%%[<>]*}")" ] || return 1 ;; esac
  tokens_of "$1" | grep -qE '^[A-Za-z_][A-Za-z0-9_]*=' && return 1
  _yp_env_split "$1" && return 1
  c="$(first_word "$1")" || { [ -z "$(tokens_of "$1")" ]; return; }
  case "$c" in
    cat|head|tail|grep|egrep|fgrep|wc|ls|diff|stat|file|shellcheck|readlink|realpath|basename|dirname|shasum|sha256sum|md5|echo|printf|test|'['|cp|mv|chmod|mkdir|touch|cd|pwd|true) return 0 ;;
    rg) _yp_built_dash "$1" && return 1; tokens_of "$bare" | grep -qE '^--(pre|hostname-bin)' && return 1; return 0 ;;
    git) [ "${_yp_dotgit:-0}" = 1 ] && return 1
         _yp_built_dash "$1" && return 1
         tokens_of "$bare" | grep -qE '^(-c|--config-env.*|--ext-diff|--exec.*|-x|--open-files-in-pager.*|--upload-pack.*|--receive-pack.*)$' && return 1
         tokens_of "$bare" | grep -E '^-[A-Za-z0-9]*O' | grep -qv '^-m' && return 1
         while IFS= read -r w; do
           n="${w%%=*}"
           case "$n" in
             --) ;;
             --*) case " --config-env --ext-diff --exec-path --open-files-in-pager --upload-pack --receive-pack" in *" $n"*) return 1 ;; esac ;;
           esac
         done <<EOT
$(tokens_of "$bare")
EOT
         while IFS= read -r w; do
           [ "$skip" = 1 ] && { skip=0; continue; }
           case "$w" in git|*/git) continue ;; -C) skip=1; continue ;; -*) continue ;; esac
           sub="$w"; break
         done <<EOT
$(tokens_of "$1")
EOT
         case "$sub" in add|diff|log|show|status|grep|ls-files|blame|mv|rm|restore|commit|rev-parse|branch|switch|checkout|fetch|push|pull) return 0 ;; esac ;;
  esac
  return 1
}
_yp_drop='cat|tee|git|gh|printf|echo|wc|grep|jq'
_yp_text() { # <command> [q][p][k] -> its stages, one per line: substitutions opened, `&` split, and a heredoc body kept only when fed to a command that runs it; `k`: every body kept
  printf '%s\n' "$1" | awk -v drops="^($_yp_drop)\$" -v keep="$([[ "${2:-}" == *k* ]] && echo 1)" '
    function consumer(s,   i, w, n, a) {
      n = split(s, a, /\$\(|<\(|>\(|`|\||;|&|\(/); s = a[n]
      n = split(s, w, /[ \t]+/)
      for (i = 1; i <= n; i++) if (w[i] != "" && w[i] !~ /^[A-Za-z_][A-Za-z0-9_]*=/) { sub(/.*\//, "", w[i]); return w[i] }
      return ""
    }
    function push(c, s, h) { st[++dp] = s; cl[dp] = c; no[dp] = h; nc += h }
    function pop() { nc -= no[dp]; q = st[dp--]; if (oa && dp < odp) shut = 1 }
    function opener(s,   i, n, c, d, p) {
      n = length(s); oa = 0; shut = 0
      if (cont && s ~ /^#/) unsure = 1
      cont = 0
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1); d = substr(s, i + 1, 1); p = (i > 1) ? substr(s, i - 1, 1) : ""
        if (q == 1) { if (c == "\047") q = 0; continue }
        if (c == "\\") { if (i == n) { cont = 1; if (p ~ /[$(<]/) unsure = 1 } i++; continue }
        if (c == "`") { unsure = 1; continue }
        if (c == "$" && (d == "{" || d == "[")) { push((d == "{") ? "}" : "]", q, 1); i++; continue }
        if (q == 2) {
          if (c == "\"") q = 0
          else if (c == "$" && d == "(") { push(")", 2, 0); q = 0; i++ }
          else if (dp && c != ")" && c == cl[dp] && st[dp] == 2) pop()
          continue
        }
        if (c == "\047") { if (p == "$") unsure = 1; q = 1 }
        else if (c == "\"") q = 2
        else if (c == "#" && (i == 1 || p ~ /[ \t;&|(]/)) { if (substr(s, i) ~ /["\047`]|<</) unsure = 1; return oa }
        else if (c == "(") push(")", 0, p == "(")
        else if (c == ")" || c == "}" || c == "]") { if (dp && cl[dp] == c) pop(); else if (c == ")") unsure = 1 }
        else if (c == "<" && d == "<") { if (substr(s, i + 2, 1) == "<") i += 2; else { if (!oa && !nc) { oa = i; odp = dp } i++ } }
      }
      return oa
    }
    function flush(   j) { for (j = 1; j <= nh; j++) print "\034" held[j]; nh = 0 }
    body {
      t = $0; if (strip) sub(/^\t+/, "", t)
      if (t == term) { body = 0; if (keep) flush(); nh = 0; next }
      if (drop) {
        t = $0; if (odp) while (gsub(/\([^()"\047\\$`]*\)/, "", t) > 0) { }
        if ((!quoted && $0 ~ /[$`\\]/) || (odp && t ~ /\)/)) { drop = 0; flush() }
      }
      if (drop) held[++nh] = $0; else print "\034" $0
      next
    }
    {
      print
      if (opener($0)) {
        h = substr($0, oa + 2); strip = sub(/^-/, "", h); sub(/^[ \t]+/, "", h)
        match(h, /^[^ \t|;&<>()]*/); term = substr(h, 1, RLENGTH); quoted = (term ~ /^["\047]/)
        if (term ~ /^"[A-Za-z0-9_]+"$/ || term ~ /^\047[A-Za-z0-9_]+\047$/) term = substr(term, 2, length(term) - 2)
        else if (term !~ /^[A-Za-z0-9_]+$/) unsure = 1
        c = consumer(substr($0, 1, oa - 1))
        drop = (!unsure && !shut && c ~ drops); body = 1; nh = 0
      }
    }
    END { if (body) flush() }' | _yp_stages "${2:-}"
}
_yp_stages() { # [q][p] -> one stage per line, cut at substitutions and `|` `&` `;`; `q`: only outside quotes, `p`: a piped stage opens with `|`, a substitution with \035
  awk -v mode="$1" '
    function blind(s) { gsub(/\$\(|[<>]\(|`/, opened, s); gsub(/>\|/, "> ", s); gsub(/\|\|/, "\n", s); gsub(/\|&?/, pipe, s); gsub(/[&;]/, "\n", s); return s }
    BEGIN { pipe = (mode ~ /p/) ? "\n|" : "\n"; opened = (mode ~ /p/) ? "\n\035" : "\n"; bad = (mode !~ /q/) }
    { r[NR] = $0; if (sub(/^\034/, "", r[NR])) bad = 1 }
    END {
      for (k = 1; k <= NR && !bad; k++) {
        s = r[k]; n = length(s); dr = 0
        for (i = 1; i <= n; i++) {
          c = substr(s, i, 1); d = substr(s, i + 1, 1)
          if (q == 1) { if (c == "\047") q = 0 }
          else if (c == "\\") { out = out c d; i++; dr = 0; continue }
          else if (q == 3) { if (c == "\047") q = 0 }
          else if (q == 2) { if (c == "\"") q = 0; else if (c == "`" || (c == "$" && d == "(")) bad = 1 }
          else if (c == "\047") q = (dr % 2) ? 3 : 1
          else if (c == "\"") q = 2
          else if (c == "#" || c == "`" || (c ~ /[$<>]/ && d == "(")) bad = 1
          else if (c == ">" && d == "|") { out = out "> "; i++; dr = 0; continue }
          else if (c == "|") { c = (d == "|") ? "\n" : pipe; if (d == "|" || d == "&") i++ }
          else if (c ~ /[&;]/) c = "\n"
          dr = (q == 0 && c == "$") ? dr + 1 : 0
          out = out c
        }
        if (q) bad = 1
        out = out "\n"
      }
      if (!bad) { printf "%s", out; exit }
      for (k = 1; k <= NR; k++) print blind(r[k])
    }'
}
_yp_shell() { # <stage> -> prints the interpreter word it may hand its input to; 0 when it has one
  local w c
  c="$(first_word "$1")"
  if _yp_inert "$1"; then w="$(tokens_of "$1" | head -n1)"; [ "${w##*/}" = "$c" ] && return 1; fi
  [ "$c" = . ] && { printf .; return 0; }
  while IFS= read -r w; do
    case "${w##*/}" in bash|sh|zsh|dash|ksh|fish|source|eval|python|python3|perl|ruby|node) printf '%s' "${w##*/}"; return 0 ;; esac
  done <<EOF
$(tokens_of "$1")
EOF
  return 1
}
_yp_git_runs() { # <stage> -> 0 when it is git and `_yp_inert` refuses it once leading assignments and a `-c` of a key that runs nothing are dropped
  local w k s="" c=0
  while IFS= read -r w; do
    if [ "$c" = 1 ]; then
      c=0; k="$(printf '%s' "${w%%=*}" | tr '[:upper:]' '[:lower:]')"
      case "$k" in user.name|user.email|commit.gpgsign|tag.gpgsign|color.*|advice.*|core.quotepath) continue ;; esac
      s="$s -c $w"; continue
    fi
    [ -z "$s" ] && [[ "$w" =~ ^(HUSKY|HUSKY_SKIP_HOOKS|GIT_(AUTHOR|COMMITTER)_(NAME|EMAIL|DATE)|LANG|LC_[A-Z]+|TZ|NO_COLOR)= ]] && continue
    [ "$w" = -c ] && [ -n "$s" ] && { c=1; continue; }
    s="$s $w"
  done <<EOF
$(tokens_of "$1")
EOF
  [ "$(first_word "$s")" = git ] && ! _yp_inert "$s"
}
_yp_feeds() { # <stage> -> prints the word that runs what it is handed: an interpreter, a bare wrapper or a git `_yp_git_runs` reads
  local w
  _yp_shell "$1" && return 0
  _yp_env_split "$1" && { printf env; return 0; }
  if ! first_word "$(tokens_of "$1" | sed -E "s#^.*/($_yp_wrappers)\$#\\1#" | tr '\n' ' ')" >/dev/null; then
    w="$(tokens_of "$1" | grep -vE '^[A-Za-z_][A-Za-z0-9_]*=' | head -n1)"
    case "$w" in ''|-*) ;; *) printf '%s' "${w##*/}"; return 0 ;; esac
  fi
  _yp_git_runs "$1" && { printf git; return 0; }
  return 1
}
_yp_runner() { # <stage> -> 0 when it feeds a runner and its first token is no drop-list word, whose arguments are data (`git` only when `_yp_git_runs` passes)
  local w
  w="$(tokens_of "$1" | head -n1)"; w="${w##*/}"
  if [[ "$w" =~ ^($_yp_drop)$ ]]; then [ "$w" = git ] && _yp_git_runs "$1" || return 1; fi
  _yp_feeds "$1" >/dev/null
}
_yp_parens() { # <stage> <quote state> -> "<opened less closed> <quote state after> <1 when it holds a case>", outside quotes and escapes
  printf '%s\n' "$1" | awk -v q="$2" '{
    n = length($0)
    for (i = 1; i <= n; i++) {
      c = substr($0, i, 1)
      if (q == 1) { if (c == "\047") q = 0; continue }
      if (c == "\\") { i++; continue }
      if (q == 2) { if (c == "\"") q = 0; continue }
      if (c == "$" && substr($0, i + 1, 1) == "\047") k = 1
      if (c == "#") k = 1
      if (c == "\047") q = 1; else if (c == "\"") q = 2; else if (c == "(") d++; else if (c == ")") d--
    }
    if ($0 ~ /(^|[^A-Za-z0-9_])case([^A-Za-z0-9_]|$)/) k = 1
  } END { print d + 0, q + 0, k + 0 }'
}
_yp_depth() { # <stage> -> the compound commands it opens, less those it closes
  local w o="${1//[^(]/}" c="${1//[^)]/}" n
  n=$((${#o} - ${#c}))
  while IFS= read -r w; do
    case "$w" in '{'|while|until|for|select|if|case) n=$((n + 1)) ;; '}'|done|fi|esac) n=$((n - 1)) ;; esac
  done <<EOF
$(tokens_of "$1")
EOF
  printf '%s' "$n"
}
_yp_runs() { # <stages> -> how many of them run something they are handed
  local stage n=0
  while IFS= read -r stage; do
    [ -n "${stage// }" ] || continue
    if ! _yp_inert "$stage" || _yp_shell "$stage" >/dev/null; then n=$((n + 1)); fi
  done <<EOF
$1
EOF
  printf '%s' "$n"
}
_yp_ready_staged() { # <stage> -> 0 when the paths a commit-as.sh run names carry an added `ready`
  local w seen=0 dash=0 all=0 role="" ready='^\+status:[[:space:]]*["'"'"']?ready["'"'"']?[[:space:]]*(#.*)?$'
  local -a paths=()
  while IFS= read -r w; do
    if [ "$seen" = 0 ]; then [ "${w##*/}" = commit-as.sh ] && seen=1; continue; fi
    [ -n "$role" ] || { role="$w"; continue; }
    if [ "$dash" = 1 ]; then paths+=("$w"); continue; fi
    case "$w" in --) dash=1 ;; --all-staged) all=1 ;; esac
  done <<EOT
$(tokens_of "$1")
EOT
  [ "$role" = human ] && return 1
  local d
  for d in "$CWD" "$INSTANCE_ROOT"; do
    if [ "$all" = 1 ]; then
      git -C "$d" diff --cached -U0 2>/dev/null | grep -qE "$ready" && return 0
    elif [ "${#paths[@]}" -gt 0 ]; then
      { git -C "$d" diff --cached -U0 -- "${paths[@]}"; git -C "$d" diff HEAD -U0 -- "${paths[@]}"; } 2>/dev/null | grep -qE "$ready" && return 0
    fi
  done
  return 1
}
rule_yolo_promote() {
  local text stage s w role first after tick=0 pm=0 want="" runs named=0 piped pend=0 depth=0 split=q opened prev="" sd=0 sw="" sq=0 sk=0
  case "${1//[\"\'\\]/}" in *yolo-promote.sh*|*commit-as.sh*) ;; *) return 1 ;; esac
  _tick_spawn_exempt "$1" && return 1
  _yp_names_dotgit "$1"
  local pre='^[[:space:]]*((env|nohup|command|exec|time|nice|xargs)[[:space:]]+)*((bash|sh|zsh|dash|ksh)[[:space:]]+(-[abd-z]+[[:space:]]+)*)?((/|~/|\$\{?[A-Za-z_][A-Za-z0-9_]*\}?/)[^=!{}()$`;&|<>*?]*/|[A-Za-z0-9._-]+/([A-Za-z0-9._/-]*/)?)?$'
  text="$(_yp_text "$1" q)"; runs="$(_yp_runs "$text")"
  [ "$runs" = 0 ] || { split=""; text="$(_yp_text "$1")"; runs="$(_yp_runs "$text")"; }
  while IFS= read -r stage; do
    _yp_runner "$stage" || continue
    split="${split}k"; text="$(_yp_text "$1" "$split")"; runs="$(_yp_runs "$text")"; break
  done <<EOF
$text
EOF
  case "$(printf '%s' "$text" | tr -d "\"'\\\\")" in *yolo-promote.sh*|*commit-as.sh*) ;; *) return 1 ;; esac
  [ -n "$PLUGIN_NAME" ] && [ "$AGENT_TYPE" = "$PLUGIN_NAME:project-manager" ] && { pm=1; [ -z "$AGENT_ID" ] && tick=1; }
  while IFS= read -r stage; do
    case "$stage" in '|'*) piped=1 ;; *) piped=$pend ;; esac
    stage="${stage#|}"; opened=0
    case "$stage" in $'\035'*) opened=1; stage="${stage#?}" ;; esac
    if [ "$opened" = 1 ]; then
      if [ "$sd" -gt 0 ]; then sd=$((sd + 1))
      elif [ -z "$(first_word "$prev")" ] || _yp_runner "$prev"; then
        sd=1; sw="$(_yp_feeds "$prev")" && sw="\`$sw\`" || sw="the command word"
      fi
    fi
    if [ "$sd" -gt 0 ]; then
      _yp_inert "$stage" && case "$(printf '%s' "$stage" | tr -d "\"'\\\\")" in *yolo-promote.sh*|*commit-as.sh*)
        printf 'This hands a substitution printing `yolo-promote.sh` or `commit-as.sh` to %s, which would run it unread. Run neither through an interpreter: only the tick promotes (through `yolo-promote.sh`), and the owner promotes with `prom`.' "$sw"
        return 0 ;;
      esac
      [ "$opened" = 1 ] && sq=0
      read -r w sq s <<<"$(_yp_parens "$stage" "$sq")"
      [ "$s" = 1 ] && sk=1
      [ "$sk" = 1 ] || { sd=$((sd + w)); [ "$sd" -gt 0 ] || sd=0; }
    fi
    prev="$stage"
    [ -n "${stage// }" ] || { pend=$piped; continue; }
    pend=0
    if [ "$piped" = 0 ] && [ "$depth" = 0 ]; then named=0
    elif [ "$named" = 1 ]; then
      if w="$(_yp_feeds "$stage")"; then
        printf 'This pipes a line naming `yolo-promote.sh` or `commit-as.sh` into `%s`, which would run it unread. Run neither through a pipe into an interpreter: only the tick promotes (through `yolo-promote.sh`), and the owner promotes with `prom`.' "$w"
        return 0
      fi
      depth=$((depth + $(_yp_depth "$stage"))); [ "$depth" -ge 0 ] || depth=0
    fi
    case "$(printf '%s' "$stage" | tr -d "\"'\\\\")" in *yolo-promote.sh*|*commit-as.sh*) named=1 ;; esac
  done <<EOF
$(_yp_text "$1" "${split}p")
EOF
  while IFS= read -r stage; do
    s="$(printf '%s' "$stage" | tr -d "\"'\\\\")"
    case "$s" in *yolo-promote.sh*|*commit-as.sh*) ;; *) continue ;; esac
    _yp_inert "$stage" && continue
    case "$s" in *yolo-promote.sh*)
      if [ "$tick" = 1 ]; then
        [ -n "$want" ] || want="$(bash "${CLAUDE_PLUGIN_ROOT:-${_self%/hooks/*}}/scripts/yolo-promote-path.sh" --bundle "$INSTANCE_ROOT" 2>/dev/null | tr '\n' ' ')"
        first="$(tokens_of "$stage" | head -n3 | tr '\n' ' ')"
        [ "$(tokens_of "$stage" | wc -l | tr -d ' ')" = 4 ] && [ -n "${want// }" ] \
          && [ "$first" = "${want%% *} --core ${want#* }" ] && continue
      fi
      printf '`yolo-promote.sh` writes `ready` for the loop, so only the top-level `%s:project-manager` tick runs it, and only as `<script> --core <root> <task-doc>` on the two paths `yolo-promote-path.sh` prints (no `bash` in front, no copy). Leave the draft on its promote row: the owner types `prom`.' "${PLUGIN_NAME:-<plugin>}"
      return 0 ;;
    esac
    [ "$tick" = 1 ] && continue
    if [ "$(first_word "$stage")" = claude ]; then
      case "$s" in *project-manager*) ;; *) continue ;; esac
      role="a spawned project-manager session"
    elif after="${s#*commit-as.sh}" && [[ "${s%%commit-as.sh*}" =~ $pre ]] && [[ "$after" =~ ^[[:space:]]+([^[:space:]]+) ]]; then
      role="${BASH_REMATCH[1]}"
      if [ "$role" = project-manager ] && [ "$pm" = 1 ] && [ "$runs" = 1 ] && ! _yp_ready_staged "$s"; then continue; fi
      if [ "$role" != project-manager ] && [[ "$role" =~ ^[a-z][a-z0-9-]*$ ]]; then
        _yp_ready_staged "$s" || continue
        printf 'This `commit-as.sh` run would commit an added `status: ready` under an agent role, and only the top-level tick promotes (through `yolo-promote.sh`). Commit your own paths without the promotion; the owner promotes with `prom`, or commits it as `human` in their own session.'
        return 0
      fi
    else
      role="an indirect run"
    fi
    printf 'Outside the top-level `%s:project-manager` tick, `commit-as.sh` runs only as its own command with your own role spelled out, never as `%s`, and never through a substitution, `-exec`, an alias, an interpreter or `-c`: only the tick promotes (through `yolo-promote.sh`). Commit under your own role; the owner promotes with `prom`.' "${PLUGIN_NAME:-<plugin>}" "$role"
    return 0
  done <<EOF
$text
EOF
  return 1
}

# --- yolo_grant -------------------------------------------------------------------------- #
# JUSTIFIED BY: `init-bundle.sh --yolo-grant` writes the allow rule that lets the tick promote with no
# classifier in the way, and that consent is the owner's, so no session with an `agent_type` passes it,
# the tick included (`agent_type_refused --tick`). The human types `/<plugin>:init --yolo-grant <bundle>`.
# The flag can be assembled (`${f}-grant`, `--yolo-{grant,}`, a glob), piped to a shell or passed to a
# copy, so FAIL CLOSED: a command naming `--yolo-grant` anywhere, or naming `init-bundle` beside any
# expansion syntax (`$ \` { * ? [`, `eval`, `xargs`), is refused when any of its stages runs something
# (a `gh` comment naming the flag included). A glob on the script name, a script file the agent writes and
# runs, or a direct edit of the settings file, is not seen: this stops named shapes only.
# NARROW ENOUGH TO KEEP: a stamp with literal arguments and no flag, a command whose stages all run nothing
# they are handed (`_yp_inert`), beside expansion syntax a print-only `sed` or `awk` read (`_yg_reads`), the
# top-level tick's anchored spawn or resume, whose brief is data (`_tick_spawn_exempt`, task-043), and a
# single-quoted span on one line, split as `yolo_promote` does (`_yp_stages q`), when nothing outside the spans
# is more than plain words, redirections and `|` `&` `;` with no heredoc (the blind split reads those), and
# each stage is a bare inert word that evaluates no argument (`_yg_data`: no wrapper or path, no `test` `[`
# `[[` `let` `declare` `typeset`, `git` only as `git commit`, no `printf -v` or numeric format); else the
# blind split above (task-049).
_yg_reads() { # <stage> -> 0 when it is `sed -n <addr>p <file>` or an awk program with no exec, pipe, write or option but `-F`
  local w n=0 a='([0-9]+|\$|/[^/]*/)'
  case "$(tokens_of "$1" | head -n1)" in
    sed) while IFS= read -r w; do
           n=$((n + 1)); [ "$n" = 1 ] && continue
           case "$w" in -n|-E|-r|--) continue ;; -*|*'`'*|*'*'*|*'?'*|*'['*|*'{'*) return 1 ;; esac
           [[ "$w" =~ ^($a(,$a)?)?p$ ]] || [[ "$w" =~ ^[A-Za-z0-9._/~-]+$ ]] || return 1
         done <<EOT
$(tokens_of "$1")
EOT
         return 0 ;;
    awk) _yp_built_dash "$1" && return 1
         case "${1//[\"\'\\]/}" in *system*|*getline*|*'|'*|*'>'*|*--file*|*[[:blank:]]-[![:blank:][:digit:]F-]*|*[[:blank:]]--[[:alpha:]]*|*@*|*'`'*) return 1 ;; esac
         return 0 ;;
  esac
  return 1
}
_yg_data() { # <command> -> 0 when it is plain outside single-quoted spans and each stage is a bare inert word that evaluates no argument
  local stage s c p ws=$' \t\n'
  p="$(printf '%s\n' "$1" | sed "s/'[^']*'//g")"
  case "$p" in *[!A-Za-z0-9._/+@%,:=~\|\&\;\<\>"$ws"-]*) return 1 ;; esac
  case "${p//<<</}" in *'<<'*) return 1 ;; esac
  while IFS= read -r stage; do
    [ -n "${stage// }" ] || continue
    s="${stage//\'/}"
    _yp_inert "$s" && c="$(first_word "$s")" && [ "$(tokens_of "$s" | head -n1)" = "$c" ] || return 1
    case "$c" in
      test|'['|'[['|let|declare|typeset) return 1 ;;
      git) [ "$(tokens_of "$s" | sed -n 2p)" = commit ] || return 1 ;;
      printf) case " $s" in *%[!s%]*|*[[:blank:]]-v*) return 1 ;; esac ;;
    esac
  done <<EOF
$(_yp_text "$1" q)
EOF
  return 0
}
rule_yolo_grant() {
  agent_type_refused --tick || return 1
  local raw="${1//[\"\'\\]/}" text stage built=0
  case "$raw" in
    *--yolo-grant*) ;;
    *init-bundle*) case "$raw" in *'$'*|*'`'*|*'{'*|*'*'*|*'?'*|*'['*|*eval*|*xargs*) built=1 ;; *) return 1 ;; esac ;;
    *) return 1 ;;
  esac
  _tick_spawn_exempt "$1" && return 1
  _yp_names_dotgit "$1"
  _yg_data "$1" && return 1
  text="$(_yp_text "$1")"
  while IFS= read -r stage; do
    [ -n "${stage// }" ] || continue
    _yp_inert "$stage" && continue
    [ "$built" = 1 ] && _yg_reads "$stage" && continue
    printf '`init-bundle.sh --yolo-grant` writes the allow rule that lets the tick promote drafts, and that grant is the owner'"'"'s, so a session with an `agent_type` may not pass it, nor run a stamp whose arguments an expansion (`$`, a backtick, `eval`, `xargs`) builds. Leave it to the human: `/%s:init --yolo-grant <bundle>` in their own session.' "${PLUGIN_NAME:-<plugin>}"
    return 0
  done <<EOF
$text
EOF
  return 1
}

# --- launcher_diagnoses_nothing ------------------------------------------------------ #
# JUSTIFIED BY: five of twelve symptoms in the launcher-verification review were the MAIN
# session reading CI logs, clusters, deployed hosts and build output. That answer is thrown
# away the moment the session dispatches, so it is paid for in the one context that has to
# survive the day, and prose has already had its turn — a slash command's `allowed-tools`
# prevented none of it (bundle Finding "launcher-state-reads-belong-in-the-tick").
# TWO CONDITIONS, AND NEITHER ALONE: `agent_type` EMPTY (the main thread) and a cwd that is
# a control-panel instance root. NARROW ENOUGH TO KEEP: a dispatched role agent — the
# failure-analyst that is the named alternative, and every software/devops agent in a
# worktree — runs all of it untouched, and so does the human's own session in any other
# directory, including a target repo.
# ORDERED LAST in `RULES` on purpose: a command this and a shape rule both match (an agent's
# `kubectl delete namespace`) should be refused with the shape rule's reason.
#
# The reason names the dispatch to make instead, namespaced — a bare role name does not
# resolve — because a refusal with no route is a refusal that gets worked around.
_launcher_reason() { # <what was read> <the shape>
  printf '%s from the control-panel root, in the MAIN session (%s). The answer is discarded the moment this session dispatches, so it is paid for in the context that has to survive the day. Dispatch a background `%s:failure-analyst` — read-only, namespaced — with the ref, the repo and "root cause + ranked next steps", and let it read this. A dispatched agent runs the identical command untouched, as does this session anywhere but a bundle root.' "$1" "$2" "$PLUGIN_NAME"
}

rule_launcher_diagnoses_nothing() {
  # The two session-scope checks come BEFORE the glob — they are cheaper and far more
  # selective than it, the same order `subagent_merge` reads `agent_id` in.
  [ -z "$AGENT_TYPE" ] || return 1        # a dispatched subagent is exactly who should do this
  cwd_is_instance_root || return 1
  # `*oc*` is the superset for both cluster spellings, since "argocd" contains "oc" — so
  # `*argocd*` beside it is a pattern that can never match (shellcheck SC2222).
  case "$1" in *gh*|*kubectl*|*oc*|*curl*|*wget*|*grep*|*cat*|*rg*|*head*|*tail*) ;; *) return 1 ;; esac

  local stage c sub w host pat skipv seen f
  # `-e`/`--include`/`-g`… take a value, so their operand is not a path to judge. Same
  # failure `VALUE_FLAGS` documents for kubectl: read one as a path and the rule fires on a
  # pattern the user typed.
  local grep_value_flags="-e --regexp --include --exclude --exclude-dir --exclude-from -m --max-count -A -B -C --before-context --after-context --context -g --glob -t --type -T --iglob --replace -f --file -d --max-depth"
  while IFS= read -r stage; do
    [ -n "$stage" ] || continue
    c="$(first_word "$stage")" || continue
    case "$c" in
      # a CI log. `gh run view --log`/`--log-failed`, and the same bytes via the REST API.
      gh)
        sub="$(word_after "$stage" gh || true)"
        if [ "$sub" = run ] && { has_token "$stage" --log || has_token "$stage" --log-failed; }; then
          _launcher_reason 'Reading a CI log' '`gh run view --log`'
          return 0
        fi
        if [ "$sub" = api ]; then
          case "$stage" in
            *actions/runs/*log*|*actions/jobs/*log*|*check-runs/*log*)
              _launcher_reason 'Reading a CI log' '`gh api` on a run'"'"'s logs'
              return 0 ;;
          esac
        fi
        ;;
      # driving a cluster. `oc` is kubectl's other spelling, as everywhere else in this file.
      kubectl|oc|argocd)
        _launcher_reason 'Driving a cluster' "\`$c\`"
        return 0
        ;;
      # probing a deployed host: an http(s) target that is not local. A localhost call is
      # this bundle's own board server, and is not a deployed host.
      curl|wget)
        host=""
        while IFS= read -r w; do
          case "$w" in http://*|https://*) ;; *) continue ;; esac
          host="${w#*://}"; host="${host##*@}"; host="${host%%/*}"; host="${host%%\?*}"
          case "$host" in
            \[*) host="${host%%\]*}"; host="${host#\[}" ;;   # [::1]:3000
            *) host="${host%%:*}" ;;
          esac
          case "$(lower "$host")" in
            localhost|127.0.0.1|0.0.0.0|::1|host.docker.internal|*.localhost|127.*) host="" ;;
            *) break ;;
          esac
        done <<EOT
$(tokens_of "$stage")
EOT
        if [ -n "$host" ]; then
          _launcher_reason 'Probing a deployed host' "\`$c\` at \`$host\`"
          return 0
        fi
        ;;
      # a build artifact. The FIRST operand of a grep-family call is the pattern, not a
      # path, so it is skipped: `grep -rn build plugin/` must not read as a `build/` path.
      cat|head|tail|grep|egrep|fgrep|rg|ag)
        pat=0; skipv=0; seen=0
        case "$c" in grep|egrep|fgrep|rg|ag) ;; *) pat=1 ;; esac
        while IFS= read -r w; do
          # BASENAME, as everywhere else here: `/bin/cat` is `cat`, and a literal compare
          # would never find the command word and would judge it as an operand.
          if [ "$seen" = 0 ]; then [ "${w##*/}" = "$c" ] && seen=1; continue; fi
          if [ "$skipv" = 1 ]; then skipv=0; continue; fi
          case "$w" in
            -*) for f in $grep_value_flags; do [ "$w" = "$f" ] && { skipv=1; break; }; done
                # A pattern given by FLAG means the first operand is already a path.
                # Without this, `grep -e build dist/main.js` skipped `dist/main.js` as the
                # pattern it had just been handed — a silent false negative.
                case "$w" in -e|--regexp|--regexp=*|-f|--file|--file=*) pat=1 ;; esac
                continue ;;
          esac
          if [ "$pat" = 0 ]; then pat=1; continue; fi
          case "$w" in *'$'*|*'`'*) continue ;; esac
          # SEGMENT equality, never a substring: `plugin/scripts/build-board.sh` is not a
          # path under `build/`, and `.next-doc` is not `.next`.
          case "/${w#./}" in
            */dist|*/dist/*|*/build|*/build/*|*/.next|*/.next/*)
              _launcher_reason 'Reading a build artifact' "\`$c $w\`"
              return 0 ;;
          esac
        done <<EOT
$(tokens_of "$stage")
EOT
        ;;
    esac
  done <<EOF
$(stages "$1")
EOF
  return 1
}

# =============================================================================== decide ==
matched=""; reason=""
for _rule in $RULES; do
  if reason="$("rule_$_rule" "$CMD" 2>/dev/null)"; then
    matched="$_rule"
    break
  fi
done
[ -n "$matched" ] || exit 0

# The fence marks the reason as data. It is assembled from literals in this file plus
# fragments of the agent's own command, and lands in the agent's context.
body="loopd destructive-action baseline — rule \`$matched\` refused this command.

$reason

This is enforced by the harness before the tool runs, not by a convention, so it is not
something to argue past. Do NOT re-issue a variant that evades the pattern: if the command
is genuinely right, say so to the human and let them run it in their own terminal, outside
this session. That escape hatch is why this baseline can stay narrow enough to keep."

jq -n --arg r "$body" '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    permissionDecision: "deny",
    permissionDecisionReason: $r
  }
}'
exit 0
