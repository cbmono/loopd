# reply-ranges.awk — ranged(t): verb t and its numbers nums[t, 1..n[t]], three or more
# consecutive ones as `a-b` (`prom 6-9 12`). Read by whats-up.sh and build-awaiting.sh.
function ranged(t,   out, j, e, x) {
  out = t
  for (j = 1; j <= n[t]; j = e + 1) {
    e = j; while (e < n[t] && nums[t, e + 1] == nums[t, e] + 1) e++
    if (e - j >= 2) out = out " " nums[t, j] "-" nums[t, e]
    else for (x = j; x <= e; x++) out = out " " nums[t, x]
  }
  return out
}
