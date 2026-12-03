# reply-ranges.awk — ranged(t): verb t and its numbers nums[t, 1..n[t]], sorted, three or more
# consecutive ones as `a-b` (`prom 6-9 12`). Read by whats-up.sh and build-awaiting.sh.
function ranged(t,   out, j, e, x, v) {
  for (j = 2; j <= n[t]; j++) {
    v = nums[t, j]; for (x = j - 1; x >= 1 && nums[t, x] + 0 > v + 0; x--) nums[t, x + 1] = nums[t, x]
    nums[t, x + 1] = v
  }
  out = t
  for (j = 1; j <= n[t]; j = e + 1) {
    e = j; while (e < n[t] && nums[t, e + 1] == nums[t, e] + 1) e++
    if (e - j >= 2) out = out " " nums[t, j] "-" nums[t, e]
    else for (x = j; x <= e; x++) out = out " " nums[t, x]
  }
  return out
}
