# parked-note.sh — sourced, never run: a task's current `parked:` note (park-session.sh).
# A reader of its own so build-awaiting.sh and unblock.sh reach nothing park-session.sh calls.
# Current: the newest blocker after the last `unblocked —` stamp is a `parked:` note.

parked_note() { # <task-doc> -> the note; 1 none
  python3 - "$1" <<'PY'
import re, sys
lines = open(sys.argv[1], encoding="utf-8").read().rstrip("\n").split("\n")
at = next((i for i, l in enumerate(lines) if l.rstrip() == "# Notes"), None)
end = len(lines) if at is None else next((i for i in range(at + 1, len(lines)) if lines[i].startswith("# ")), len(lines))
PARK = re.compile(r"^[-*] (\S+) parked: ")
last = None
for l in ([] if at is None else lines[at + 1:end]):
    if re.match(r"^[-*] \S+ by [^:]+: unblocked — ", l) or PARK.match(l) or l.startswith("- **Stalled ") \
            or "resume launched; session id unresolved" in l:
        last = l
if last and PARK.match(last):
    print(last); sys.exit(0)
sys.exit(1)
PY
}
