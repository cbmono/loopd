# board-switch.sh — sourced after bundle-paths.sh: the one board switch, twin of register.ts boardSwitch().
# On is SNAPSHOT.json present and no leftover `"board": false`, read jq-free so a broken config still says off.
BOARD_STAMPED="$AB_DIR/.clone-stamped"

board_key_off() { # <bundle-root> -> 0 the tracked config says `"board": false` · 1 not
  tr '\n' ' ' 2>/dev/null < "$1/instance.config.json" | grep -q '"board"[[:space:]]*:[[:space:]]*false'
}

board_on() { # <bundle-root> -> 0 on · 1 off
  [ -f "$1/$AB_SNAPSHOT" ] && ! board_key_off "$1"
}
