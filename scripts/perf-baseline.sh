#!/usr/bin/env bash
# Builds perf/baseline.json from three or more load-test result files and
# rewrites the route ceilings in perf/budgets.json from it. The baseline is the
# run with the median discover p95. Each ceiling is
# max(4 x baseline, baseline + 10 ms), rounded up to a 5 ms step.
# Usage: scripts/perf-baseline.sh results1.json results2.json results3.json ...
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if (( $# < 3 )); then
  echo "pass at least 3 result files" >&2
  exit 1
fi

jq -s '
  sort_by(.routes.discover.p95) as $runs
  | $runs[($runs | length - 1) / 2 | floor] + {
      runs: ($runs | length),
      spread: ($runs[0].routes | keys | map({
        key: .,
        value: (. as $route | [$runs[].routes[$route].p95] | {min: min, max: max})
      }) | from_entries)
    }
' "$@" > "$repo_root/perf/baseline.json"

jq --slurpfile baseline "$repo_root/perf/baseline.json" '
  def ceiling: ([4 * ., . + 10] | max) / 5 | ceil * 5;
  .routes |= with_entries(
    .key as $route
    | .value |= with_entries(.value = ($baseline[0].routes[$route][.key] | ceiling))
  )
' "$repo_root/perf/budgets.json" > "$repo_root/perf/budgets.json.tmp"
mv "$repo_root/perf/budgets.json.tmp" "$repo_root/perf/budgets.json"

jq -r '"baseline from \(.runs) runs, commit \(.commit[0:7]), \(.environment)",
  (.spread | to_entries[] | "\(.key) p95 across runs: \(.value.min) to \(.value.max) ms")' \
  "$repo_root/perf/baseline.json"
jq -c .routes "$repo_root/perf/budgets.json"
