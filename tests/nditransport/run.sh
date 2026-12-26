#!/bin/bash
# Settings › Network › NDI connection "TCP only": the config merge and NDI_CONFIG_DIR (NDITransport.swift; pure,
# no app, no libndi, writes only in a temporary folder).
#   bash tests/nditransport/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-nditransport-test}"
mkdir -p "$OUT"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/nditransport_test" \
  Sources/App/Engine/NDITransport.swift tests/nditransport/main.swift
"$OUT/nditransport_test"
