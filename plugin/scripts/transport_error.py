# transport_error.py — is a role session's `needs` line only the CLI's own transport or API
# error, so it holds no owner job? A whole line that starts with the CLI prefix (`API
# unavailable — retry`, `API Error:`) and names a transport cause; a 401/403, `/login` or
# credit-balance line, or the same tokens in agent prose, is not one. Imported by
# session-handoff.sh (filing), handoff-evidence.py (closing) and tick-delta.sh (waking step 4).
#   python3 transport_error.py <hand-off text file>   exit 0 its `filed job` lines are all transport · 1 not
# Reasoning: docs/pm-design.md#step-4. Verified by tests/session-handoff.test.sh.
import re, sys

PREFIX = re.compile(r"\s*(?:API unavailable — retry|API Error:)")
CAUSE = re.compile(r"ENOTFOUND|ECONNRESET|ETIMEDOUT|overloaded|(?<!\d)5\d\d(?!\d)|rate[ _-]?limit|can[’']t reach the API server", re.I)
OWNER = re.compile(r"(?<!\d)40[13](?!\d)|/login|credit balance", re.I)


def transport(line):
    return bool(PREFIX.match(line) and CAUSE.search(line) and not OWNER.search(line))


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
