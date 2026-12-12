#!/usr/bin/env bash
#
# add-task.sh — write the next draft task into one open project, shaped like a seed task.
#   Usage: add-task.sh [--instance DIR] [--as <role>] [--no-push|--no-commit] [--imported <source>] [--imported-from <issue-url> --context-file <f>] <project-slug> <description | --text-file <f>> [kind=<build|research>]
#
# kind and target_repo come from project.md; the description (or the file's text) is original_request.
# --as commits as that role (default human); --no-push commits only, no push or snapshot (the tick's call); --no-commit
# writes only (review-propose.sh); --imported writes `imported: <source>`, which yolo-clean.sh refuses.
# --imported-from writes `imported: upstream` and `upstream_issue:`, and appends the file under # Context (upstream-import.sh).
# Exit: 0 written, committed and pushed (or no origin) · 1 empty description · 2 usage or I/O
#       3 slug is not one folder name · 4 written, but the commit or push failed · 5 no such project
#       6 project is done · 7 kind= differs from the project · 8 failed validate-bundle.sh, removed
# Reasoning: prefer-tasks-in-open-projects/task-001, task-003; learn-from-pr-reviews/task-006.
set -uo pipefail
unset CDPATH

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '4p' "$0" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "add-task: python3 is required" >&2; exit 2; }

inst="."; role=human; push=1; commit=1; imported=""; from=""; ctx=""
while [ $# -gt 0 ]; do
  case "$1" in
    --instance) [ $# -ge 2 ] || usage; inst="$2"; shift 2 ;;
    --as) [ $# -ge 2 ] && [[ "$2" =~ ^[a-z][a-z0-9-]*$ ]] || usage; role="$2"; shift 2 ;;
    --no-push) push=0; shift ;;
    --no-commit) commit=0; shift ;;
    --imported) [ $# -ge 2 ] && [[ "$2" =~ ^[a-z][a-z0-9-]*$ ]] || usage; imported="$2"; shift 2 ;;
    --imported-from) [ $# -ge 2 ] && [[ "$2" =~ ^https://[A-Za-z0-9./_-]+$ ]] || usage; from="$2"; shift 2 ;;
    --context-file) [ $# -ge 2 ] && [ -f "$2" ] && [ -r "$2" ] || usage; ctx="$2"; shift 2 ;;
    *) break ;;
  esac
done
[ $# -ge 2 ] && { [ -n "$from" ] || [ -z "$ctx" ]; } && { [ -z "$from" ] || [ -n "$ctx" ]; } || usage
[ -z "$from" ] || { [ -z "$imported" ] || [ "$imported" = upstream ] || usage; imported=upstream; }
slug="$1"; shift; want=""
if [ "$1" = "--text-file" ]; then
  [ $# -ge 2 ] || usage
  [ -f "$2" ] && [ -r "$2" ] || { echo "add-task: cannot read $2" >&2; exit 2; }
  desc="$(cat -- "$2")"; shift 2
else
  desc="$1"; shift
fi
[ $# -le 1 ] || usage
if [ $# -eq 1 ]; then
  case "$1" in kind=build|kind=research) want="${1#kind=}" ;; *) usage ;; esac
fi
[ -f "$inst/instance.config.json" ] || { echo "add-task: not a loopd bundle: $inst" >&2; exit 2; }
inst="$(cd "$inst" && pwd -P)"
[ -n "$(printf '%s' "$desc" | tr -d '[:space:]')" ] || { echo "add-task: the description is empty" >&2; exit 1; }
[[ "$slug" =~ ^[A-Za-z0-9._-]+$ ]] && [ "$slug" != . ] && [ "$slug" != .. ] ||
  { echo "add-task: '$slug' is not a project folder name" >&2; exit 3; }

made="$(python3 - "$inst/projects/$slug" "$desc" "$want" "$imported" "$from" "$ctx" <<'PY'
import datetime, glob, json, os, re, sys
base, desc, want, imported, src, ctx = sys.argv[1:7]
def out(code, msg):
    print("add-task: " + msg, file=sys.stderr); sys.exit(code)
if not os.path.isdir(base):
    out(5, "no project folder projects/%s" % os.path.basename(base))
try:
    text = open(os.path.join(base, "project.md"), encoding="utf-8").read()
except OSError:
    out(5, "projects/%s has no project.md" % os.path.basename(base))
lines = text.split("\n")
fm = lines[1:lines.index("---", 1)] if lines[0] == "---" and "---" in lines[1:] else []
def field(k):
    for l in fm:
        m = re.match(r"%s:\s*(.*)$" % k, l)
        if m:
            return re.sub(r"\s+#.*$", "", m.group(1)).strip().strip("\"'")
    return ""
if field("status") == "done":
    out(6, "projects/%s is done; a follow-up is a new project" % os.path.basename(base))
kind = field("kind") or "build"
if want and want != kind:
    out(7, "kind=%s, but projects/%s is %s" % (want, os.path.basename(base), kind))
one = " ".join(desc.split())
title = re.split(r"(?<=[.!?])\s", one, maxsplit=1)[0].rstrip(".") or one
fslug = re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-")[:40].strip("-") or "task"
nums = [0] + [int(re.match(r"task-(\d*)", os.path.basename(p)).group(1) or 0)
              for p in glob.glob(os.path.join(base, "tasks", "task-*.md"))]
tid = "task-%03d-%s" % (max(nums) + 1, fslug)
ts = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
q = lambda v: json.dumps(v, ensure_ascii=False)
repo = field("target_repo")
extra = ("target_repo: %s\npr: []\n" % repo if repo else "pr: []\n") if kind == "build" else "artifacts: []\n"
extra += "imported: %s\n" % imported if imported else ""
extra += "upstream_issue: %s\n" % src if src else ""
more = "\n" + open(ctx, encoding="utf-8").read() if ctx else ""
os.makedirs(os.path.join(base, "tasks"), exist_ok=True)
path = os.path.join(base, "tasks", tid + ".md")
with open(path, "x", encoding="utf-8") as fh:
    fh.write("---\ntype: Task\ntitle: %s\ndescription: %s\nkind: %s\nstatus: draft\nassignee:\n"
             "original_request: %s\nacceptance_criteria: []\nopen_questions: []\n%stimestamp: %s\n---\n\n"
             "# Context\n\nAdded to this project by /loopd:add-task. The project manager refines it;\n"
             "only a person promotes it.\n%s" % (q(title), q(one), kind, q(one), extra, ts, more))
print(tid)
PY
)"; rc=$?
case $rc in 0) ;; 5|6|7) exit $rc ;; *) exit 2 ;; esac

rel="projects/$slug/tasks/$made.md"
if ! ( cd "$inst" && bash "$HERE/validate-bundle.sh" "$rel" ) >/dev/null 2>&1; then
  rm -f "$inst/$rel"
  echo "add-task: $rel failed validate-bundle.sh, so nothing was kept" >&2
  exit 8
fi
echo "added $rel (draft)"
[ "$commit" -eq 1 ] || exit 0
root="$(git -C "$inst" rev-parse --show-toplevel 2>/dev/null)" || exit 0
( cd "$root" && bash "$HERE/commit-as.sh" "$role" "feat: add $(cut -d- -f1-2 <<<"$made") to $slug" --stage -- "$inst/$rel" >/dev/null ) ||
  { echo "add-task: written, but the commit failed — commit it by hand" >&2; exit 4; }
[ "$push" -eq 1 ] || exit 0
bash "$HERE/push-commit.sh" "$root"; rc=$?
[ ! -f "$inst/instance.config.json" ] || ( cd "$inst" && bash "$HERE/write-snapshot.sh" --quiet >/dev/null )
[ $rc -ne 3 ] || ! git -C "$root" remote get-url origin >/dev/null 2>&1 ||
  { echo "add-task: committed, but this branch has no upstream on origin, so not pushed" >&2; exit 4; }
case $rc in 0|3) exit 0 ;; *) exit 4 ;; esac
