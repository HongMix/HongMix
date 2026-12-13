#!/bin/bash
# NDI receive health (NDIHealth.swift): green / yellow / red thresholds and the format text.
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-ndihealth-test}"; mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/ndihealth_test" Sources/App/Engine/NDIHealth.swift tests/ndihealth/main.swift
"$OUT/ndihealth_test"
