#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

port="${ASPNETCORE_HTTP_PORTS:-8080}"
log="$(mktemp)"
dotnet run --project backend/src/StoreDiscovery.Api > "$log" 2>&1 &
api_pid=$!
trap 'kill "$api_pid" 2>/dev/null || true' EXIT

for path in /health/live /health/ready; do
  if ! body="$(curl --fail --silent --show-error --retry 60 --retry-delay 2 \
    --retry-all-errors "http://127.0.0.1:${port}${path}")"; then
    cat "$log"
    exit 1
  fi
  test "$body" = "Healthy"
  echo "${path} ${body}"
done

echo "api smoke passed"
