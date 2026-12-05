#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

base_url="http://127.0.0.1:8080"
log="$(mktemp)"

dotnet run --project backend/src/StoreDiscovery.Api > "$log" 2>&1 &
api_pid=$!
trap 'kill "$api_pid" 2>/dev/null || true; wait "$api_pid" 2>/dev/null || true; rm -f "$log"' EXIT

for path in /health/live /health/ready; do
  body="$(curl --silent --show-error --fail \
    --retry 60 --retry-delay 2 --retry-all-errors \
    "${base_url}${path}")" || {
    echo "GET ${path} failed; API log:" >&2
    cat "$log" >&2
    exit 1
  }
  if [[ "$body" != "Healthy" ]]; then
    echo "GET ${path} returned '${body}', expected 'Healthy'; API log:" >&2
    cat "$log" >&2
    exit 1
  fi
  echo "${path}: ${body}"
done

echo "api smoke passed"
