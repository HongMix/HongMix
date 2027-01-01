#!/bin/bash
# Video Cue over the Mac link: host and mirror against each other (loop-back through JSON), hostile values, path rules.
#   bash tests/videocuelink/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-videocuelink-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/videocuelink_test" \
  Sources/App/Engine/VideoCueLogic.swift Sources/App/Engine/VideoCueLinkModel.swift Sources/App/Engine/RemotePaths.swift \
  tests/videocuelink/main.swift
"$OUT/videocuelink_test" "$OUT"
