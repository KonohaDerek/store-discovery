#!/usr/bin/env bash
# Runs one integration test file on an iOS simulator and retries it once if
# it hangs. On CI, flutter test sometimes never finishes its handshake with
# the app: the app logs that the Dart VM service is listening, then the test
# never starts and flutter waits forever (run 47439372802). A test that
# fails or crashes is not retried.
#
# Run from mobile/. Usage: scripts/ios-integration-test.sh TEST_FILE UDID
set -uo pipefail

test_file="$1"
udid="$2"
attempt_seconds="${ATTEMPT_SECONDS:-600}"

for attempt in 1 2; do
  echo "Attempt $attempt: flutter test $test_file"
  flutter test "$test_file" -d "$udid" &
  test_pid=$!
  (
    sleep "$attempt_seconds"
    echo "Attempt $attempt hung for ${attempt_seconds}s; stopping flutter test."
    touch "$RUNNER_TEMP/ios-test-hung"
    kill "$test_pid"
  ) &
  watchdog_pid=$!
  wait "$test_pid"
  status=$?
  kill "$watchdog_pid" 2>/dev/null
  wait "$watchdog_pid" 2>/dev/null

  if [ ! -e "$RUNNER_TEMP/ios-test-hung" ]; then
    exit "$status"
  fi
  rm -f "$RUNNER_TEMP/ios-test-hung"
  xcrun simctl terminate "$udid" tw.konoha.storeDiscovery 2>/dev/null || true
done

echo "flutter test $test_file hung on both attempts."
exit 1
