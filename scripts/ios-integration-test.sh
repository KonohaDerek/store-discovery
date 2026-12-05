#!/usr/bin/env bash
# Runs one integration test file on an iOS simulator. Each attempt gets
# ATTEMPT_SECONDS (default 600).
#
# Retried once: an attempt that runs out of time before flutter test reports
# any test starting. On CI, flutter test sometimes never starts the test: the
# app logs that the Dart VM service is listening, then flutter waits forever
# (run 47439372802, and attempt 1 of the launch test in run 47442984640).
# No test code has run, so the retry cannot hide a test failure. The retry is
# printed as a GitHub warning.
#
# Not retried: a test that fails, or a test that starts and then runs out of
# time. Both are real failures.
#
# The expanded reporter prints a "MM:SS +N: <test name>" line when a test
# starts; before that it prints only "+0: loading <file>". Each attempt's
# output is kept in $RUNNER_TEMP/ios-diagnostics.
#
# flutter test exits 0 on SIGTERM, so an attempt that runs out of time is
# stopped with SIGKILL. Exit status 137 then means the kill ended it. Any
# other status is flutter's own, even when flutter exits as time runs out.
#
# Run from mobile/. Usage: scripts/ios-integration-test.sh TEST_FILE UDID
set -uo pipefail

test_file="$1"
udid="$2"
attempt_seconds="${ATTEMPT_SECONDS:-600}"
log_dir="$RUNNER_TEMP/ios-diagnostics"
mkdir -p "$log_dir"

for attempt in 1 2; do
  log="$log_dir/$(basename "$test_file" .dart)-attempt-$attempt.log"
  echo "Attempt $attempt: flutter test $test_file"
  flutter --no-color test "$test_file" -d "$udid" --reporter expanded > >(tee "$log") 2>&1 &
  test_pid=$!
  elapsed=0
  while kill -0 "$test_pid" 2>/dev/null && [ "$elapsed" -lt "$attempt_seconds" ]; do
    sleep 1
    elapsed=$((elapsed + 1))
  done
  if [ "$elapsed" -ge "$attempt_seconds" ]; then
    echo "Attempt $attempt ran ${attempt_seconds}s; killing flutter test."
    kill -KILL "$test_pid" 2>/dev/null
  fi
  wait "$test_pid"
  status=$?

  if [ "$status" -ne 137 ] || [ "$elapsed" -lt "$attempt_seconds" ]; then
    exit "$status"
  fi
  if awk '/^[0-9]+:[0-9][0-9] \+[0-9]+/ && !/: loading / { found = 1; exit } END { exit !found }' "$log"; then
    echo "::error file=mobile/$test_file::A test started and did not finish within ${attempt_seconds}s on attempt $attempt."
    exit 1
  fi
  if [ "$attempt" -eq 1 ]; then
    echo "::warning file=mobile/$test_file::Attempt 1 ran ${attempt_seconds}s and flutter test never started a test; retrying once. Output: $log"
  fi
  xcrun simctl terminate "$udid" tw.konoha.storeDiscovery 2>/dev/null || true
done

echo "::error file=mobile/$test_file::flutter test never started a test on either attempt."
exit 1
