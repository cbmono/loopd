#!/usr/bin/env bash
#
# session-store-write.test.sh — plugin/hooks/session-store-write.sh: a Write, an Edit or a Bash
# write under a Claude config directory's projects/ is refused, direct or through a symlink, and
# so is any Bash command naming a tool-results/ path there; projects/<slug>/memory/, other reads
# and every write elsewhere pass. Runs the command hooks.json registers; no probed command is
# executed. Reasoning: loopd-core/task-076, D371, D372.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
HOOKSJSON="$REPO/plugin/hooks/hooks.json"
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not installed (the hook requires it)"; exit 0; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/sessstore.XXXXXX")" || { echo "session-store-write.test: mktemp failed" >&2; exit 2; }
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok() { if [ "$2" = "$3" ]; then printf '  PASS  %-66s (%s)\n' "$1" "$2"; pass=$((pass+1))
       else printf '  FAIL  %-66s got %s, want %s\n' "$1" "$2" "$3"; fail=$((fail+1)); fi; }

H="$TMP/home"; CFG="$TMP/Application Support/profile"; B="$TMP/bundle"; PLAIN="$TMP/plain"
S="$H/.claude/projects/-slug"; TR="$S/sess/tool-results"
mkdir -p "$TR" "$S/memory" "$CFG" "$B/tmp" "$PLAIN" "$TMP/elsewhere"
: > "$TR/a.txt"; : > "$S/memory/MEMORY.md"
ln -s "$H/.claude/projects" "$CFG/projects"
ln -s "$TR/a.txt" "$B/tmp/link.txt"; ln -s "$TR" "$B/tmp/dir"; ln -s "$TMP/elsewhere" "$B/tmp/out"
echo '{}' > "$B/instance.config.json"
PT="$CFG/projects/-slug/sess/tool-results/a.txt"; LOG="$CFG/projects/-slug/sess.jsonl"; : > "$S/sess.jsonl"
G="$TMP/repo"; git init -q -b main "$G"
git -C "$G" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
WT="$TMP/wt"; git -C "$G" worktree add -q "$WT" -b feat/a >/dev/null 2>&1
printf '%s\n' "$B" > "$G/.git/loopd-bundle"

REGCMD="$(jq -r '.hooks.PreToolUse[] | select(.hooks[].command | test("session-store-write.sh")) | .hooks[].command' "$HOOKSJSON")"
DIR="$B"
AGENT=""
run() { # <tool> <path or command> -> the hook's output
  jq -cn --arg t "$1" --arg v "$2" --arg c "$DIR" --arg a "$AGENT" '{hook_event_name: "PreToolUse", tool_name: $t, cwd: $c,
    agent_type: $a, tool_input: (if $t == "Bash" then {command: $v} else {file_path: $v} end)}' \
    | HOME="$H" CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PLUGIN_ROOT="$REPO/plugin" CLAUDE_PROJECT_DIR="$DIR" bash -c "exec $REGCMD" 2>&1
}
verdict() { local o; o="$(run "$@")"; [ -n "$o" ] || { echo allow; return; }
  jq -r '.hookSpecificOutput.permissionDecision // "bad"' <<<"$o" 2>/dev/null || echo "bad:$o"; }
deny() { ok "refused: $1" "$(verdict "$2" "$3")" deny; }
allow() { ok "allowed: $1" "$(verdict "$2" "$3")" allow; }

echo "== registration"
ok "hooks.json registers it on Bash, Write and Edit" \
   "$(jq -r '.hooks.PreToolUse[] | select(.hooks[].command | test("session-store-write.sh")) | .matcher' "$HOOKSJSON")" "Bash|Write|Edit"

echo "== Write and Edit"
deny  "Edit on a spilled tool result, direct"      Edit  "$TR/a.txt"
deny  "Edit through the profile's projects symlink" Edit "$PT"
deny  "Write of a new file under projects/"        Write "$S/new/deep/x.md"
deny  "Write through a symlinked file"             Write "$B/tmp/link.txt"
deny  "Write through a symlinked directory"        Write "$B/tmp/dir/new.txt"
deny  "a relative path that resolves there"        Edit  "tmp/link.txt"
deny  "\`..\` out of memory/"                      Write "$S/memory/../x.md"
allow "Write in the auto-memory directory"         Write "$S/memory/new.md"
allow "…and through the profile symlink"           Edit  "$CFG/projects/-slug/memory/MEMORY.md"
deny  "a memory/ directory deeper than the slug"   Write "$S/sess/memory/x.md"
allow "Write in the bundle's tmp/"                 Write "$B/tmp/a.txt"
allow "a symlink out of the bundle to elsewhere"   Write "$B/tmp/out/a.txt"
allow "the bundle's own projects/ directory"       Edit  "$B/projects/p/tasks/task-001.md"
allow "another path of the config directory"       Write "$CFG/settings.json"

echo "== Bash writes"
deny  "sed -i, direct"                     Bash "sed -i 's/a/b/' $TR/a.txt"
deny  "sed -i, the quoted profile path with a space" Bash "sed -i '' -e 's/a b/c;d/' \"$PT\" | head"
deny  "…and the escaped spelling"          Bash "sed -E -i.bak 's/a/b/' ${PT// /\\ }"
deny  "sed --in-place through a symlink"   Bash "cd tmp && sed --in-place 's/a/b/' link.txt"
deny  "a redirect"                         Bash "echo x > $TR/b.txt"
deny  "an append with no space, from a variable" Bash "f=~/.claude/projects/-slug/x.jsonl; echo x >>\"\$f\""
deny  "a \$CLAUDE_CONFIG_DIR default"      Bash 'echo x > "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/-slug/x"'
deny  "&> in a command substitution"       Bash "x=\"\$(ls &> $TR/b.txt)\""
deny  "tee at the end of a pipe"           Bash "cat tmp/a.txt | tee -a $TR/a.txt"
deny  "cp into it"                         Bash "cp tmp/a.txt $TR/"
deny  "mv out of it"                       Bash "mv $TR/a.txt tmp/"
deny  "rm in a loop"                       Bash "for f in $TR/*; do rm -f \"\$f\"; done"
deny  "perl -i"                            Bash "perl -i -pe 's/a/b/' \"$LOG\""
deny  "perl -pi.bak"                       Bash "perl -pi.bak -e 's/a/b/' \"$LOG\""
deny  "dd of="                             Bash "dd if=tmp/a.txt of=$S/b.txt"
deny  "cp -t"                              Bash "cp -t $S tmp/a.txt"
deny  "cp -vt, combined"                   Bash "cp -vt $S tmp/a.txt"
deny  "cp --target-directory="             Bash "cp --target-directory=$S tmp/a.txt"
deny  "mv -t"                              Bash "mv -t $S tmp/a.txt"
deny  "mv --target-directory"              Bash "mv --target-directory $S tmp/a.txt"
deny  "mv of a source with -t elsewhere"   Bash "mv -t tmp $S/sess.jsonl"
deny  "a write inside bash -c"             Bash "bash -c 'cd tmp; echo x > $S/b.txt'"
deny  "a write after a heredoc"            Bash "$(printf 'cat > tmp/n <<EOF\nit'"'"'s\nEOF\nsed -i s/a/b/ %s' "$TR/a.txt")"

echo "== a spilled tool result: no Bash command names one, read or write (D371)"
STALL="sed 's/\\x1b\\[[0-9;]*[A-Za-z]//g' \"$PT\" | tr -s ' ' | grep -iE 'trust|permission|denied|blocked|waiting|allow|refus' | tail -10"
deny  "the pipeline that stopped three ticks" Bash "$STALL"
deny  "sed -n"                             Bash "sed -n '1,20p' \"$PT\""
deny  "cp out of it to tmp/"               Bash "cp \"$PT\" tmp/a.txt"
deny  "an input redirect"                  Bash "wc -l < $TR/a.txt"
deny  "a variable"                         Bash "f=\"$PT\"; tail -5 \"\$f\""
deny  "a symlink to the file"              Bash "cat tmp/link.txt"
deny  "its directory, after cd"            Bash "cd $S/sess && ls tool-results"
deny  "an option's value"                  Bash "jq --from-file=$TR/a.txt ."
deny  "a multi-line \$( ) in an unquoted heredoc" Bash "$(printf 'cat <<EOF\n$(true\nsed -n 1p %s\n)\nEOF' "$TR/a.txt")"
deny  "after a # inside backticks"         Bash "x=\`date # y\`; cat $TR/a.txt"
deny  "after env with a name no shell variable has" Bash "env a-b=1 rm $S/sess.jsonl"
deny  "in a heredoc a shell reads"         Bash "$(printf 'bash <<'"'EOF'"'\ncat %s\nEOF' "$TR/a.txt")"

echo "== Bash reads and writes elsewhere"
allow "cp of a transcript to tmp/"         Bash "cp \"$LOG\" tmp/a.txt"
allow "cat of one into tmp/"               Bash "cat $S/sess.jsonl > tmp/a.txt 2>&1"
allow "sed -n of one"                      Bash "sed -n '1,20p' \"$LOG\""
allow "perl without -i"                    Bash "perl -ne 'print' \"$LOG\""
allow "dd if="                             Bash "dd if=$S/sess.jsonl of=tmp/a.txt"
allow "cp -t tmp/"                         Bash "cp -t tmp $S/sess.jsonl"
allow "grep with its errors dropped"       Bash "grep -rn tool-results $S 2>/dev/null | head"
allow "a subshell's cd ends with it"       Bash "(cd $S && ls) > tmp/list.txt"
allow "the bundle's own tool-results/"     Bash "cat tmp/tool-results/a.txt"
allow "sed -i in auto memory"              Bash "sed -i 's/a/b/' $S/memory/MEMORY.md"
allow "mkdir of auto memory"               Bash "mkdir -p $S/memory"
allow "sed -i whose script names the path" Bash "sed -i '/projects/d; s#x#$TR/a.txt#' tmp/a.txt"
allow "a heredoc body naming the command"  Bash "$(printf 'cat > tmp/n <<'"'EOF'"'\nsed -i s/a/b/ %s\necho > %s\nEOF' "$TR/a.txt" "$TR/a.txt")"
allow "a commit message naming it"         Bash "git commit -m \"never echo x > $TR/a.txt\""
allow "a write after a cd in backticks"    Bash "x=\`cd $S && pwd\`; echo x > out.txt"
allow "a write after cd -"                 Bash "cd $S && ls; cd - && echo x > out.txt"
allow "a comment naming it"                Bash "ls # don't rm $TR/a.txt"

echo "== the refusal says what to do"
R="$(run Edit "$TR/a.txt" | jq -r '.hookSpecificOutput.permissionDecisionReason')"
says() { case "$R" in *"$1"*) echo yes ;; *) echo no ;; esac; }
ok "copy to the bundle's tmp/"             "$(says "$B/tmp/")" yes
ok "never a second command over the file"  "$(says 'Never run a second command over a spilled tool-result file')" yes

R="$(run Bash "$STALL" | jq -r '.hookSpecificOutput.permissionDecisionReason')"
ok "the stalled pipeline gets criterion 4's text" \
   "$(says 'Never run a second command over a spilled tool-result file: narrow the first command, or use the Read tool.')" yes
ok "…and no word about copying"            "$(says 'Copy what you need')" no

echo "== who it fires for (D372): session-store-write.sh decides for Bash, Write and Edit"
for AGENT in loopd:project-manager loopd:software-engineer; do
  case "$AGENT" in *manager) DIR="$B" ;; *) DIR="$WT" ;; esac
  deny  "$AGENT, the stalled pipeline"     Bash  "$STALL"
  deny  "$AGENT, a Write"                  Write "$S/x.md"
  deny  "$AGENT, an Edit"                  Edit  "$PT"
  allow "$AGENT, a transcript read"        Bash  "tail -5 \"$LOG\""
done
AGENT=""

echo "== where it runs"
DIR="$WT"
deny  "a worktree link-repos.sh marked"    Edit "$TR/a.txt"
ok "…is pointed at the bundle's tmp/"      "$(R="$(run Edit "$TR/a.txt")"; says "$B/tmp/")" yes
DIR="$PLAIN"
allow "a session outside an instance"      Edit "$TR/a.txt"
DIR="$G"
allow "the marked repo's main clone"       Edit "$TR/a.txt"

echo
echo "session-store-write: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
