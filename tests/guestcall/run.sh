#!/bin/bash
# Builds and runs the standalone Guest Call (VDO.Ninja) logic test.
#   bash tests/guestcall/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-guestcall-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/guestcall_test" \
  Sources/App/Engine/GuestCallLogic.swift tests/guestcall/main.swift
"$OUT/guestcall_test"
