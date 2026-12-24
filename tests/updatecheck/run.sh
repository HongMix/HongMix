#!/bin/bash
# Builds and runs the standalone update-check version test.
#   bash tests/updatecheck/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-updatecheck-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/updatecheck_test" Sources/App/Engine/UpdateCheck.swift Sources/App/Engine/UpdatePackage.swift Sources/App/Engine/UpdatePlan.swift tests/updatecheck/main.swift
"$OUT/updatecheck_test"
