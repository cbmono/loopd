# transport_error.py — is a role session's `needs` line only the CLI's own transport or API
# error, so it holds no owner job? A whole line that starts with the CLI prefix (`API
# unavailable — retry`, `API Error:`) and whose text right after it IS a transport cause; a
# 401/403, `/login` or credit-balance line, a cause later in the line, or agent prose, is not one.
# Imported by session-handoff.sh (filing), handoff-evidence.py (closing) and tick-delta.sh.
#   python3 transport_error.py <hand-off text file>   exit 0 its `filed job` lines are all transport · 1 not
# Reasoning: docs/pm-design.md#step-4. Verified by tests/session-handoff.test.sh.
import re, sys

PREFIX = re.compile(r"\s*(?:API unavailable — retry\s*(?:·\s*)?)?(?:API Error:\s*)?")
CAUSE = re.compile(
    r"(?:5\d\d|429)(?:\s*$|\s*\{|\s+(?:Internal Server Error|Bad Gateway|Service Unavailable|Gateway Time-?out|Too Many Requests|overloaded)\b)"
    r"|(?:(?:getaddrinfo|connect|read)\s+)?(?:ENOTFOUND|ECONNRESET|ECONNREFUSED|ETIMEDOUT|EAI_AGAIN)\b"
    r"|overloaded|rate[ _-]?limit|can[’']t reach the API server|Request timed out|Connection error",
    re.I)
OWNER = re.compile(r"(?<!\d)40[13](?!\d)|/login|credit balance", re.I)


def transport(line):
    m = PREFIX.match(line)
    if not m or not m.group(0).strip() or OWNER.search(line):
        return False
    return bool(CAUSE.match(line, m.end()))


def transport_only(lines):
    lines = [l for l in lines if l.strip()]
    return bool(lines) and all(transport(l) for l in lines)


def stored_transport_only(path):
    try:
        lines = open(path, encoding="utf-8").read().split("\n")
    except OSError:
        return False
    return transport_only([l[len("filed job "):] for l in lines[1:] if l.startswith("filed job ")])


if __name__ == "__main__":
    sys.exit(0 if len(sys.argv) == 2 and stored_transport_only(sys.argv[1]) else 1)
