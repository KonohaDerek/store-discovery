#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

port=8080
base_url="http://127.0.0.1:${port}"
log="$(mktemp)"
headers="$(mktemp)"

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
trap 'kill "$api_pid" 2>/dev/null || true; wait "$api_pid" 2>/dev/null || true; rm -f "$log" "$headers"' EXIT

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

intent='附近適合帶小孩、現在還有開的咖啡店'
body="$(curl --silent --show-error --fail --get \
  --dump-header "$headers" \
  --data-urlencode "intent=${intent}" \
  --data lat=25.0478 --data lng=121.5170 \
  "${base_url}/api/v1/stores/discover")" ||
  fail "GET /api/v1/stores/discover with intent failed"
jq -e '
  [.items[].storeId] == ["sample-cafe-1"] and
  .interpretation.applied == {category: "food.cafe", openNow: true, radiusMeters: null, q: null} and
  .interpretation.unsupported == [{phrase: "適合帶小孩", reason: "noFactualField"}] and
  .ranking == {strategy: "openStateThenDistance"} and
  .items[0].reasons == [{signal: "categoryMatch", category: "food.cafe"}]
' <<<"$body" >/dev/null ||
  fail "GET /api/v1/stores/discover with intent returned '${body}'"
grep -qi '^cache-control: no-store' "$headers" ||
  fail "GET /api/v1/stores/discover with intent lacks Cache-Control: no-store"
echo "/api/v1/stores/discover?intent=${intent}: sample-cafe-1 (categoryMatch food.cafe), openStateThenDistance, unsupported 適合帶小孩 (noFactualField)"

echo "api smoke passed"
