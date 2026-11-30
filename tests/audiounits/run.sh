#!/bin/bash
# Builds and runs the standalone Audio Unit slot test (IDs, saving).   bash tests/audiounits/run.sh [outdir]
# The test compiles only the pure part of AUPlugins.swift (up to the library).
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-audiounits-test}"
mkdir -p "$OUT"
sed -n '1,/^\/\/ MARK: - Library/p' Sources/App/Engine/AUPlugins.swift | grep -v "^import SwiftUI\|^import AppKit\|^import CoreAudioKit" > "$OUT/AUPluginsPure.swift"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/audiounits_test" "$OUT/AUPluginsPure.swift" tests/audiounits/main.swift
"$OUT/audiounits_test"
