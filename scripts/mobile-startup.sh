#!/usr/bin/env bash
# Measures cold start on an attached device with a profile build, three times,
# and compares the medians to budgets.mobile in perf/budgets.json. Exits 1 on
# a breach. Usage: DEVICE=<flutter device id> [API_BASE_URL=...] scripts/mobile-startup.sh
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
device="${DEVICE:?set DEVICE to a flutter device id from 'flutter devices'}"
budgets="$(cd "$(dirname "${PERF_BUDGETS:-$repo_root/perf/budgets.json}")" && pwd)/$(basename "${PERF_BUDGETS:-$repo_root/perf/budgets.json}")"
runs=3
app_id=tw.konoha.store_discovery

defines=()
[[ -n "${API_BASE_URL:-}" ]] && defines+=("--dart-define=API_BASE_URL=${API_BASE_URL}")

cd "$repo_root/mobile"
first_frame=()
rasterized=()
for run in $(seq "$runs"); do
  if adb -s "$device" get-state > /dev/null 2>&1; then
    adb -s "$device" shell am force-stop "$app_id"
  fi
  rm -f build/start_up_info.json
  flutter run --profile --trace-startup -d "$device" ${defines[@]+"${defines[@]}"}
  frame_ms="$(jq '.timeToFirstFrameMicros / 1000' build/start_up_info.json)"
  raster_ms="$(jq '.timeToFirstFrameRasterizedMicros / 1000' build/start_up_info.json)"
  first_frame+=("$frame_ms")
  rasterized+=("$raster_ms")
  echo "run ${run}: first frame ${frame_ms} ms, first frame rasterized ${raster_ms} ms"
done

median() { printf '%s\n' "$@" | sort -n | sed -n "$(( ($# + 1) / 2 ))p"; }
first_frame_ms="$(median "${first_frame[@]}")"
rasterized_ms="$(median "${rasterized[@]}")"
first_frame_budget="$(jq '.mobile.timeToFirstFrameMs' "$budgets")"
rasterized_budget="$(jq '.mobile.timeToFirstFrameRasterizedMs' "$budgets")"

echo "median of ${runs}: first frame ${first_frame_ms} ms (budget ${first_frame_budget}), first frame rasterized ${rasterized_ms} ms (budget ${rasterized_budget})"
jq -en --argjson a "$first_frame_ms" --argjson b "$first_frame_budget" \
  --argjson c "$rasterized_ms" --argjson d "$rasterized_budget" '$a <= $b and $c <= $d' > /dev/null || {
  echo "mobile startup budget breached" >&2
  exit 1
}
echo "mobile startup within budget"
