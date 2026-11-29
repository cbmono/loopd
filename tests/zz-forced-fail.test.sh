#!/usr/bin/env bash
#
# zz-forced-fail.test.sh — TEMPORARY, removed in the next commit: one red harness, to show
# the `harness suite` check fails when a single shard does.
set -uo pipefail
echo "  FAIL  a deliberately failed shard"
echo "pass=0 fail=1"
exit 1
