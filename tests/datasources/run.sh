#!/bin/bash
# Builds and runs the standalone data source test (formats, bindings, table model).
#   bash tests/datasources/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-datasources-test}"
mkdir -p "$OUT"
python3 -I tests/datasources/make_xlsx.py "$OUT/test.xlsx"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/datasources_test" \
  Sources/App/Engine/DataSourceFormats.swift tests/datasources/main.swift
"$OUT/datasources_test" "$OUT/test.xlsx"
# rows that vanish while their title is on air
swiftc -O -swift-version 5 ${OLD:+-DOLD} -module-cache-path "$OUT/mcache" -o "$OUT/rows_test" \
  "${OLD:-Sources/App/Engine}/DataSourceFormats.swift" "${OLD:-Sources/App/Engine}/DataSources.swift" tests/datasources/live/main.swift
"$OUT/rows_test"
