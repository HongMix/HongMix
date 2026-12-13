#!/bin/bash
# 2.9.5: WebKit snapshot fallback memory (minimal repro). Not part of --quick (90 s, opens a hidden window).
#   bash tests/websnapshot_soak/soak.sh [--old] [--seconds N]
set -e
cd "$(dirname "$0")/../.."
OUT="${TMPDIR:-/tmp}/hongmix-websnapshot"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/websnapshot_soak" tests/websnapshot_soak/main.swift
"$OUT/websnapshot_soak" "$@"
