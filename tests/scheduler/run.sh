#!/bin/bash
# Standalone Scheduler test (2.9.2): an action that removes schedules while the list is walked must not crash.
#   bash tests/scheduler/run.sh
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-scheduler-test}"
mkdir -p "$OUT"
cp tests/scheduler/scheduler_test.swift "$OUT/main.swift"
xcrun swiftc -swift-version 5 -O -D SCHEDULER_STANDALONE_TEST -target arm64-apple-macos14.0 \
  -module-cache-path "$OUT/module-cache" \
  Sources/App/Engine/Scheduler.swift "$OUT/main.swift" -o "$OUT/scheduler_test"
"$OUT/scheduler_test"
