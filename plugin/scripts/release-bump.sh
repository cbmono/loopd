#!/usr/bin/env bash
# release-bump.sh <major|minor|patch> — move the version ON THE DEFAULT BRANCH, after a merge.
# The ONLY writer of the five places that carry it: VERSION, plugin/VERSION, the two plugin
# manifests, and every tracked doc that DISPLAYS it (its `─` rule resized to the header) — never
# docs/releases/. The commit also carries `docs/releases/v<new>.md`, the one path accepted dirty.
# Refuses on a feature branch or any other dirty path, commits, prints the push. Companions
# (every non-core marketplace source, the alias included): `major` moves each to <new major>.0.0;
# `minor`/`patch` move by the same field each whose SHIPPED tree changed since the commit that
# set its current version (pickaxe), where `tests/` and `*.test.*` ship nothing.
# Exit: 0 bumped · 1 refused (branch, dirty tree, missing file, no version commit, unverifiable,
# a deprecation window the new version reaches — deprecation-windows.sh) · 2 usage.
# Reasoning: ai-bridge-next/task-026, task-028; interactive-board/task-014; conventions §20. Tests: tests/release-bump.test.sh.
set -uo pipefail
unset CDPATH

usage() { sed -n '2,12p' "$0" >&2; exit 2; }
die() { printf 'release-bump: %s\n' "$1" >&2; exit 1; }

FIELD=""; ROOT=""; ROOT_GIVEN=0; COMMIT=1; DRY=0
while [ $# -gt 0 ]; do
  case "$1" in
    major|minor|patch) FIELD="$1"; shift ;;
    --repo)       shift; ROOT="${1:-}"; ROOT_GIVEN=1; shift || true ;;
    --repo=*)     ROOT="${1#--repo=}"; ROOT_GIVEN=1; shift ;;
    --no-commit)  COMMIT=0; shift ;;
    --dry-run)    DRY=1; COMMIT=0; shift ;;
    -h|--help)    usage ;;
    *) printf 'release-bump: unknown argument: %s\n' "$1" >&2; usage ;;
  esac
done
[ -n "$FIELD" ] || usage
# An empty `--repo` must not fall back to the script's own checkout: that would bump a repo
# the caller never named.
[ "$ROOT_GIVEN" = 0 ] || [ -n "$ROOT" ] || usage

_d="$(dirname "$0")"; if [ -L "$_d" ] && [ ! -f "$(dirname "$_d")/VERSION" ]; then _t="$(readlink "$_d")"; case "$_t" in /*) _d="$_t" ;; *) _d="$(dirname "$_d")/$_t" ;; esac; fi
[ -n "$ROOT" ] || ROOT="$(cd "$_d/../.." && pwd)"
[ -f "$ROOT/VERSION" ] || die "no VERSION under $ROOT — pass --repo <checkout>"
command -v python3 >/dev/null 2>&1 || die "python3 is required: the manifests are JSON, and the banner rule is counted in CHARACTERS"
git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1 || die "$ROOT is not a git checkout"

# The bump belongs to the merge, so it belongs to the branch the merge landed on. This is a
# WRITER, so an unresolvable default branch is a refusal, never a pass.
BRANCH="$(git -C "$ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null)"
DEFAULT="$(git -C "$ROOT" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null)"; DEFAULT="${DEFAULT#origin/}"
[ -n "$DEFAULT" ] || die "no origin/HEAD in $ROOT, so the default branch is unknown — 'git remote set-head origin -a' first"
[ "$BRANCH" = "$DEFAULT" ] \
  || die "on '$BRANCH', not the default branch '$DEFAULT' — the bump lands after the merge, never inside a PR"

OLD="$(head -n 1 "$ROOT/VERSION" | tr -d '[:space:]')"
printf '%s' "$OLD" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' || die "VERSION is not MAJOR.MINOR.PATCH: '$OLD'"
IFS=. read -r MA MI PA <<EOF
$OLD
EOF
case "$FIELD" in
  major) NEW="$((MA + 1)).0.0" ;;
  minor) NEW="$MA.$((MI + 1)).0" ;;
  patch) NEW="$MA.$MI.$((PA + 1))" ;;
esac

# PRs carry no bump, so only this line can cross an `until <x.y.z>`; refusing here keeps main green.
WINDOWS="$(bash "$_d/deprecation-windows.sh" --root "$ROOT" --version "$NEW" 2>&1)" \
  || die "$NEW would reach an open deprecation window — close it first:
$WINDOWS"

# The release note for the version being cut is the ONE path allowed to be dirty: the bump
# commit carries it, and a dirty tree is otherwise refused, so there is no other route by
# which it could ride along.
NOTE="docs/releases/v$NEW.md"
DIRTY="$(git -C "$ROOT" status --porcelain | cut -c4- | grep -vFx "$NOTE")"
[ -z "$DIRTY" ] \
  || die "the working tree is dirty beyond $NOTE — the bump is its own commit, that note, and nothing else"

# One writer, one verifier: python3 PLANS every file first (in situ, no reformatting), so a
# missing or unparseable target refuses before the first write, then re-reads all five.
CHANGED="$(python3 - "$ROOT" "$NEW" "$DRY" "$FIELD" <<'PY'
import io, json, os, re, subprocess, sys

root, new, dry, field = sys.argv[1], sys.argv[2], sys.argv[3] == "1", sys.argv[4]
SHIPS_NOTHING = re.compile(r'(^|/)tests/|\.test\.[^/]*$')
HDR = re.compile(r'(loopd v?)(\d+\.\d+\.\d+)')
RULE = u"─"
changed = []

def read(path):
    try:
        return io.open(path, encoding="utf-8").read()
    except IOError as e:
        refuse("cannot read %s: %s" % (path, e))

def write(path, text, rel):
    changed.append(rel)
    if dry:
        return
    tmp = path + ".release-bump.tmp"
    io.open(tmp, "w", encoding="utf-8").write(text)
    os.replace(tmp, path)

def refuse(msg):
    sys.stderr.write("release-bump: %s\n" % msg)
    sys.exit(1)

def git(*args):
    return subprocess.check_output(["git", "-C", root] + list(args)).decode("utf-8")

def bumped(v):
    if not re.match(r'^\d+\.\d+\.\d+$', v):
        return None
    ma, mi, pa = [int(x) for x in v.split(".")]
    return "%d.%d.0" % (ma, mi + 1) if field == "minor" else "%d.%d.%d" % (ma, mi, pa + 1)

def set_version(text, where, value=None):
    value = new if value is None else value
    out, n = re.subn(r'("version"\s*:\s*)"[^"]*"', lambda m: m.group(1) + '"%s"' % value, text, count=1)
    if n != 1:
        refuse("%s carries no \"version\" key" % where)
    return out

def entry_span(text, source):
    """The offsets of the marketplace object with this `source` — found by balancing braces
    outwards, so an edit can never land on the neighbouring entry."""
    m = re.search(r'"source"\s*:\s*"%s"' % re.escape(source), text)
    if not m:
        refuse("marketplace.json has no entry with source %s" % source)
    i, depth = m.start() - 1, 0
    while i >= 0:
        if text[i] == "}":
            depth += 1
        elif text[i] == "{":
            if depth == 0:
                break
            depth -= 1
        i -= 1
    j, depth = i, 0
    while j < len(text):
        if text[j] == "{":
            depth += 1
        elif text[j] == "}":
            depth -= 1
            if depth == 0:
                break
        j += 1
    if i < 0 or j >= len(text):
        refuse("marketplace.json: the %s entry's braces do not balance" % source)
    return i, j + 1

planned = []

for rel in ("VERSION", "plugin/VERSION"):
    read(os.path.join(root, rel))
    planned.append((rel, new + "\n"))

rel = "plugin/.claude-plugin/plugin.json"
planned.append((rel, set_version(read(os.path.join(root, rel)), rel)))

rel = ".claude-plugin/marketplace.json"
text = read(os.path.join(root, rel))
try:
    sources = [p.get("source", "") for p in json.loads(text).get("plugins", [])]
except ValueError as e:
    refuse("%s is not JSON: %s" % (rel, e))

# The boundary commit of a shallow clone LOOKS like the one that set every version: a miss.
shallow = git("rev-parse", "--git-path", "shallow").strip()
try:
    shallow = set(io.open(os.path.join(root, shallow)).read().split())
except IOError:
    shallow = set()
names = dict((p.get("source", ""), p.get("name", "")) for p in json.loads(text).get("plugins", []))
companion_new, moved = {}, []
for src in [s for s in sources if s != "./plugin"]:
    d = os.path.normpath(src)
    man = os.path.join(d, ".claude-plugin", "plugin.json")
    mtext = read(os.path.join(root, man))
    try:
        old = str(json.loads(mtext).get("version", ""))
    except ValueError as e:
        refuse("%s is not JSON: %s" % (man, e))
    if field == "major":
        want = new.split(".")[0] + ".0.0"
    else:
        m = re.search(r'"version"\s*:\s*"%s"' % re.escape(old), mtext)
        sha = git("log", "-1", "--format=%H", "-S", m.group(0), "--", man).strip() if m else ""
        if not sha or sha in shallow:
            refuse("no commit in this history sets the version %s of %s (shallow clone or rewritten history?) — fetch the full history and re-run" % (old, names.get(src) or src))
        # A rename lists only its new path, so a shipped file moved into tests/ would vanish.
        if not [f for f in git("diff", "--no-renames", "--name-only", sha, "HEAD", "--", d).split("\n")
                if f and not SHIPS_NOTHING.search(f[len(d) + 1:])]:
            continue
        want = bumped(old)
        if not want:
            refuse("%s is not MAJOR.MINOR.PATCH: '%s'" % (man, old))
    companion_new[src] = want
    moved.append("companion %s %s -> %s" % (names.get(src) or src, old, want))

for src in ["./plugin"] + list(companion_new):
    want = new if src == "./plugin" else companion_new[src]
    i, j = entry_span(text, src)
    text = text[:i] + set_version(text[i:j], "the %s entry" % src, want) + text[j:]
planned.append((rel, text))

for src, want in companion_new.items():
    rel = os.path.join(os.path.normpath(src), ".claude-plugin", "plugin.json")
    planned.append((rel, set_version(read(os.path.join(root, rel)), rel, want)))

# docs/releases/ is a RECORD, not a display: rewriting the header of a shipped note to the
# new number makes v3.0.0.md claim it is 3.1.0. The note for the version being cut carries
# its own number already and needs no rewrite either.
docs = [d for d in subprocess.check_output(
    ["git", "-C", root, "ls-files", "*.md"]).decode("utf-8").split()
    if not d.startswith("tests/") and not d.startswith("docs/releases/")]
for rel in docs:
    lines, hit = read(os.path.join(root, rel)).splitlines(True), False
    for k, line in enumerate(lines):
        body = line.rstrip("\n")
        if not HDR.search(body):
            continue
        hit = True
        header = HDR.sub(lambda m: m.group(1) + new, body)
        lines[k] = header + ("\n" if line.endswith("\n") else "")
        nxt = lines[k + 1].rstrip("\n") if k + 1 < len(lines) else ""
        # The header may sit beside the logo; its rule then starts in the same column below.
        col = HDR.search(header).start()
        if nxt[col:] and set(nxt[col:]) == set(RULE):
            lines[k + 1] = nxt[:col] + RULE * len(header[col:]) + "\n"
    if hit:
        planned.append((rel, "".join(lines)))

for rel, text in planned:
    write(os.path.join(root, rel), text, rel)

if not dry:
    if read(os.path.join(root, "VERSION")).strip() != new or read(os.path.join(root, "plugin/VERSION")).strip() != new:
        refuse("a VERSION file did not take the new number")
    own = json.load(io.open(os.path.join(root, "plugin/.claude-plugin/plugin.json"), encoding="utf-8"))
    mkt = json.load(io.open(os.path.join(root, ".claude-plugin/marketplace.json"), encoding="utf-8"))
    core = [p for p in mkt.get("plugins", []) if p.get("source") == "./plugin"]
    if own.get("version") != new or len(core) != 1 or core[0].get("version") != new:
        refuse("a manifest did not take the new number — `git checkout -- .` to undo")
    for p in mkt.get("plugins", []):
        src = p.get("source", "")
        if src not in companion_new:
            continue
        man = os.path.join(root, os.path.normpath(src), ".claude-plugin", "plugin.json")
        if p.get("version") != companion_new[src] or json.loads(read(man)).get("version") != companion_new[src]:
            refuse("companion %s is not on %s — `git checkout -- .` to undo" % (p.get("name", src), companion_new[src]))
    for rel in docs:
        lines = read(os.path.join(root, rel)).splitlines()
        for k, line in enumerate(lines):
            m = HDR.search(line)
            if not m:
                continue
            nxt = lines[k + 1] if k + 1 < len(lines) else ""
            if m.group(2) != new:
                refuse("%s still displays %s" % (rel, m.group(2)))
            col = m.start()
            if nxt[col:] and set(nxt[col:]) == set(RULE) and len(nxt) != len(line):
                refuse("%s: the rule under the banner is %d wide, the header is %d" % (rel, len(nxt) - col, len(line) - col))

print("\n".join(changed + moved))
PY
)" || die "the bump did not complete — check 'git -C $ROOT status', then 'git -C $ROOT checkout -- .'"

FILES="$(printf '%s\n' "$CHANGED" | grep -v '^companion ')"
MOVED="$(printf '%s\n' "$CHANGED" | grep '^companion ')"
if [ "$DRY" = 1 ]; then
  printf 'release-bump: %s -> %s (dry run) would write:\n%s\n%s\n' "$OLD" "$NEW" "$FILES" "$MOVED"
  exit 0
fi
if [ "$COMMIT" = 0 ]; then
  printf 'release-bump: %s -> %s written, not committed:\n%s\n%s\n' "$OLD" "$NEW" "$FILES" "$MOVED"
  exit 0
fi

git -C "$ROOT" add -A || die "git add failed"
git -C "$ROOT" commit -q -m "chore: VERSION $OLD -> $NEW (bumped on $BRANCH after the merge)" ${MOVED:+-m "$MOVED"} \
  || die "git commit failed"
printf 'release-bump: %s -> %s committed on %s. Now push it:\n  git -C %s push origin %s\n' \
  "$OLD" "$NEW" "$BRANCH" "$ROOT" "$BRANCH"
