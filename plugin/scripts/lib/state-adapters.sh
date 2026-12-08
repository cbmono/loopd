# state-adapters.sh — sourced. One function per ported frontmatter reader: its quirk (input, output, exit code)
# over one `plugin/core state` parse. Each reads that parse of one document on stdin — `s <shape>`, `e no` when
# its last line has no newline, `h <head line>`, `b <body line>`, `f <key><TAB><raw value>`, `c <key><TAB>
# <continuation line>`, `i <key><TAB><item>` — takes the reader's other arguments, and must print and exit
# exactly as the reader it is named after.
# The shadow runner's batch form runs them after the script returns; lib/core-state.sh names one per call.
# Reasoning: docs/loopd-core-adr.md, loopd-core task-005.

sa_block_strict() { # fm_block: exit 3 unopened, 4 unclosed or empty
  awk '/^s /{s=substr($0,3); next} /^h /{print substr($0,3)}
    END { if (s=="unopened") exit 3; if (s!="ok") exit 4 }'
}

sa_block_open() { # ledger.sh frontmatter, session-handoff.sh $fm: the head of an opened document, exit 0
  awk '/^h /{print substr($0,3)}'
}

sa_kb_block() { # kb-apply.sh fm: sed -n '2,/^---$/p', line 2 through the first later fence
  awk '/^s /{s=substr($0,3); next} /^e no$/{cut=1} /^h /{h[++nh]=substr($0,3)} /^b /{b[++nb]=substr($0,3)}
    END {
      if (s=="ok" || s=="unclosed") { l[++n]="---"; for (i=1;i<=nh;i++) l[++n]=h[i]; if (s=="ok") l[++n]="---" }
      for (i=1;i<=nb;i++) l[++n]=b[i]
      for (i=2;i<=n;i++) { printf "%s%s", l[i], (cut && i==n ? "" : "\n"); if (i>=3 && l[i]=="---") exit }
    }'
}

sa_kb_field() { # kb-apply.sh fmfield <key>
  sa_kb_block | sed -n "s/^$1:[[:space:]]*\([^[:space:]].*\)/\1/p" | head -n1 |
    sed 's/[[:space:]]*#.*//;s/[[:space:]]*$//'
}

sa_value() { # <key> — the first key's raw value, nothing when absent
  awk -v k="$1" 'index($0, "f " k "\t")==1 { print substr($0, length(k)+4); exit }'
}

sa_sweep_field() { # question-sweep.sh fm <key>: an opened document, one quote off each end
  awk -v k="$1" '/^s /{ on = ($0 == "s ok" || $0 == "s unclosed"); next }
    on && index($0, "f " k "\t")==1 { v = substr($0, length(k)+4); gsub(/^["\047]|["\047][ \t]*$/, "", v)
      sub(/[ \t]+$/, "", v); print v; exit }'
}

sa_reclaim_scalar() { # reclaim-worktree.sh fm_scalar <key>, over fm_block output
  sa_value "$1" | awk '{ v=$0; sub(/[[:space:]]*#.*$/, "", v); sub(/^["'"'"']/, "", v); sub(/["'"'"']$/, "", v)
    sub(/[[:space:]]+$/, "", v); print v }'
}

sa_reclaim_urls() { # reclaim-worktree.sh fm_list_urls <key>, over fm_block output
  awk -v k="$1" 'index($0, "f " k "\t")==1 { print substr($0, length(k)+4); on=1; next }
    on && index($0, "c " k "\t")==1 { v=substr($0, length(k)+4); if (v=="") on=0; else print v; next }
    on { on=0 }' | grep -oE 'https?://[^][:space:],"'"'"']+' || true
}

sa_handoff_val() { # session-handoff.sh fmval <key>, over $fm
  sa_value "$1" | sed 's/[[:space:]]#.*$//' | tr -d '"'"'"' '
}
