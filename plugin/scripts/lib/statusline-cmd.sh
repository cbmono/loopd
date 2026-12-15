# statusline-cmd.sh — sourced, never run: the one statusLine command a stamp pins, and the
# one recogniser of loopd's shim, shared by init-bundle.sh and migrate-bundle.sh.
# The command takes the bundle from stdin's workspace.project_dir, else CLAUDE_PROJECT_DIR,
# and replays stdin to the shim; with neither it prints nothing and runs nothing.
# It holds no absolute path, so the tracked settings.json is the same on every clone.
# Reasoning: loopd-core/task-056.

SL_COMMAND='i=$(cat); d=$(printf %s "$i" | sed -n '\''s/.*"project_dir"[[:space:]]*:[[:space:]]*"//p'\'' | sed '\''s/".*//'\''); [ -n "$d" ] || d=${CLAUDE_PROJECT_DIR:-}; [ -n "$d" ] && [ -f "$d/.claude/loopd-statusline.sh" ] && printf %s "$i" | bash "$d/.claude/loopd-statusline.sh"'
SL_OLD_RE='^bash .*/\.claude/(ai-bridge|loopd)-statusline\.sh$'

sl_form() { # <command> -> new · old (an absolute loopd or ai-bridge pin) · nothing: not loopd's
  if [ "$1" = "$SL_COMMAND" ]; then echo new
  elif [[ "$1" =~ $SL_OLD_RE ]]; then echo old
  fi
  return 0
}

sl_json() { # <string> -> its body as a JSON string
  sed 's/["\\]/\\&/g' <<<"$1"
}
