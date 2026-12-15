#!/bin/bash
# Builds and runs the New Project choices test.   bash tests/newproject/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-newproject-test}"
mkdir -p "$OUT"
swiftc -O -module-cache-path "$OUT/mcache" -o "$OUT/newproject_test" Sources/App/Engine/ModuleLayout.swift Sources/App/Engine/NewProjectSetup.swift tests/newproject/main.swift
"$OUT/newproject_test"
