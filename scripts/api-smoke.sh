#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

port=8080
base_url="http://127.0.0.1:${port}"
log="$(mktemp)"

fail() {
  echo "$1; API log:" >&2
  cat "$log" >&2
  exit 1
}

if curl --silent --output /dev/null "${base_url}/"; then
  echo "port ${port} is already in use; stop the running API first" >&2
  exit 1
fi

ASPNETCORE_HTTP_PORTS="$port" dotnet run \
  --project backend/src/StoreDiscovery.Api \
  --configuration Release > "$log" 2>&1 &
api_pid=$!
trap 'kill "$api_pid" 2>/dev/null || true; wait "$api_pid" 2>/dev/null || true; rm -f "$log"' EXIT

for _ in $(seq 120); do
  kill -0 "$api_pid" 2>/dev/null || fail "API exited before it became reachable"
  curl --silent --output /dev/null "${base_url}/health/live" && break
  sleep 1
done

for path in /health/live /health/ready; do
  body="$(curl --silent --show-error --fail "${base_url}${path}")" ||
    fail "GET ${path} failed"
  [[ "$body" == "Healthy" ]] ||
    fail "GET ${path} returned '${body}', expected 'Healthy'"
  echo "${path}: ${body}"
done

echo "api smoke passed"
