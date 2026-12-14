#!/usr/bin/env bash
# core-state-guard.test.sh — the core.state timing guard: the median of 20 `question-sweep.sh` runs, a shadowed
# reader of every live task, on the committed synthetic bundle tests/fixtures/bundle/ with core.state off,
# against 20 with it at shadow, run in alternation, each after the last run's detached batch is done: the median of
# the 20 per-pair shadow-minus-off differences may be 15 percent of the off median or less (task-005 Q21: the seam's
# cost scales with the runner; task-055 D253: paired). Prints both medians. Needs a Python 3.15 (plugin/scripts/loopd-python)
# for the clock: without one it prints a SKIP line locally and fails in CI.
# serial — a timing measurement, run beside no other harness.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
pass=0; fail=0
ok() { # <name> <actual> <expected>
  if [ "$2" = "$3" ]; then printf '  PASS  %s\n' "$1"; pass=$((pass+1))
  else printf '  FAIL  %s — got [%s], want [%s]\n' "$1" "$2" "$3"; fail=$((fail+1)); fi
}
if ! PY="$("$REPO/plugin/scripts/loopd-python" --no-write 2>/dev/null)"; then
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "  FAIL  no Python 3.15 or newer — required in CI"; exit 1; fi
  echo "  SKIP  no Python 3.15 or newer (plugin/scripts/loopd-python exit 3)"; echo "pass=0 fail=0"; exit 0
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/core-state-guard.XXXXXX")" || exit 2
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export XDG_CACHE_HOME="$TMP/xdg" TMPDIR="$TMP/t"
mkdir -p "$TMPDIR"
B="$TMP/bundle"; cp -R "$REPO/tests/fixtures/bundle" "$B"
git -C "$B" init -q && git -C "$B" add -A \
  && git -C "$B" -c user.email=t@example.com -c user.name=Test -c commit.gpgsign=false commit -qm fixture || exit 2

out="$("$PY" -I - "$REPO/plugin/scripts/question-sweep.sh" "$B" <<'PY'
import json, os, pathlib, statistics, subprocess, sys, time
script, bundle = sys.argv[1:]
config = pathlib.Path(bundle, "instance.config.json")
base = json.loads(config.read_text())
spool = pathlib.Path(os.environ["TMPDIR"], f"loopd-core-state.{os.getuid()}")
runs = {"off": [], "shadow": []}
answers = set()
for _ in range(20):
    for mode in ("off", "shadow"):
        config.write_text(json.dumps(base | {"core": {"state": mode}}))
        start = time.perf_counter()
        done = subprocess.run(["bash", script, "--instance", bundle], capture_output=True, text=True)
        runs[mode].append((time.perf_counter() - start) * 1000)
        answers.add((done.returncode, done.stdout))
        for _ in range(100):
            if not spool.is_dir() or not any(spool.iterdir()):
                break
            time.sleep(0.05)
before, after = statistics.median(runs["off"]), statistics.median(runs["shadow"])
paired = statistics.median(s - o for o, s in zip(runs["off"], runs["shadow"]))
print(round(before), round(after), f"{paired:+.1f}", len(answers))
PY
)"
read -r before after rise answers <<<"$out"
ok "40 sweeps ran, and off and shadow printed one answer" "$answers" 1
echo "        question-sweep.sh: median ${before} ms off, ${after} ms shadow, paired median ${rise} ms ($("$PY" -c "print(f'{100 * $rise / $before:+.1f}')") percent), 20 pairs"
# Two medians taken apart failed once at +15.7 percent against a usual +7.4 to +11.6 (task-055): runner load
# that lands on a few runs moves one arm's median alone. Each pair runs back to back, so load shared by a pair cancels.
ok "the paired shadow-minus-off median is 15 percent of the off median or less" "$("$PY" -c "print('yes' if $rise <= 0.15 * $before else 'no')")" yes
echo "pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
