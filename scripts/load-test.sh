#!/usr/bin/env bash
# Load-tests the Release API with the keyless sample provider. Exits with
# k6's code: 0 when every budget in perf/budgets.json holds, 99 on a breach.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

if ! command -v k6 > /dev/null; then
  echo "k6 is not on PATH; install it with 'brew install k6' or see https://grafana.com/docs/k6/latest/set-up/install-k6/" >&2
  exit 1
fi

port="${PERF_PORT:-8090}"
base_url="http://127.0.0.1:${port}"
budgets="$(cd "$(dirname "${PERF_BUDGETS:-perf/budgets.json}")" && pwd)/$(basename "${PERF_BUDGETS:-perf/budgets.json}")"
results="${PERF_RESULTS:-perf/results/latest.json}"
mkdir -p "$(dirname "$results")"
results="$(cd "$(dirname "$results")" && pwd)/$(basename "$results")"
log="$(mktemp)"
api_pid=""
trap '[[ -n "$api_pid" ]] && { kill "$api_pid" 2>/dev/null || true; wait "$api_pid" 2>/dev/null || true; }; rm -f "$log"' EXIT

fail() {
  echo "$1; API log:" >&2
  cat "$log" >&2
  exit 1
}

if curl --silent --output /dev/null "${base_url}/"; then
  echo "port ${port} is already in use; stop that process or set PERF_PORT" >&2
  exit 1
fi

dotnet build backend/src/StoreDiscovery.Api --configuration Release > "$log" 2>&1 ||
  fail "Release build failed"

ASPNETCORE_HTTP_PORTS="$port" \
  StoreDiscovery__Provider=sample \
  StoreDiscovery__PublicApiPermitLimit=1000000 \
  dotnet run --project backend/src/StoreDiscovery.Api \
  --configuration Release --no-build > "$log" 2>&1 &
api_pid=$!

for _ in $(seq 60); do
  kill -0 "$api_pid" 2>/dev/null || fail "API exited before it became reachable"
  curl --silent --fail --output /dev/null "${base_url}/health/live" && break
  sleep 1
done
curl --silent --fail --output /dev/null "${base_url}/health/live" ||
  fail "API did not become reachable"

status=0
k6 run --quiet \
  -e BASE_URL="$base_url" \
  -e PERF_BUDGETS="$budgets" \
  -e PERF_RESULTS="$results" \
  -e PERF_COMMIT="$(git rev-parse HEAD)" \
  -e PERF_ENV="${PERF_ENV:-local $(uname -sm)}" \
  perf/load-test.js || status=$?
exit "$status"
