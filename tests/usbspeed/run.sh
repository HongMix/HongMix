#!/bin/bash
# USB speed of capture devices (USBSpeed): id parsing, and on this Mac every USB camera gets a speed.
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-usbspeed-test}"; mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/usbspeed_test" Sources/App/Engine/USBSpeed.swift Sources/App/Engine/CameraMatch.swift tests/usbspeed/main.swift
"$OUT/usbspeed_test"
