#!/bin/bash
# Builds and runs the standalone Telestrator test (clock, messages; with a video file also the fragment files and AI frames).
#   bash tests/telestrator/run.sh [outdir] [video file]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-telestrator-test}"
mkdir -p "$OUT"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/telestrator_test" Sources/App/Engine/TelestratorModel.swift \
  Sources/App/Engine/TelestratorClip.swift Sources/App/Engine/ReplayAI.swift tests/telestrator/stubs.swift tests/telestrator/main.swift
"$OUT/telestrator_test" "$OUT" ${2:+"$2"}
# the page's connections on loopback (port 18260)
E=Sources/App/Engine
cp tests/telestrator/links.swift "$OUT/main.swift"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/telestrator_links" $E/TelestratorModel.swift $E/TelestratorClip.swift \
  $E/ReplayAI.swift $E/TelestratorRemote.swift $E/WebStream.swift $E/WebServer.swift $E/APIRules.swift $E/APIStateDiff.swift \
  tests/telestrator/stubs.swift "$OUT/main.swift"
"$OUT/telestrator_links"
