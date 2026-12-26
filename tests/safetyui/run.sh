#!/bin/bash
# Windows' safety rules without a window: typing vs. shortcuts, ToolViewer keys, row bindings.   bash tests/safetyui/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-safetyui-test}"
mkdir -p "$OUT"
swiftc -O -swift-version 5 -strict-concurrency=complete -module-cache-path "$OUT/mcache" -o "$OUT/safetyui_test" Sources/App/UI/TypingKeys.swift \
  Sources/App/UI/SafeBinding.swift Sources/App/Engine/WindowKeys.swift Sources/App/Engine/UIRules.swift tests/safetyui/main.swift
"$OUT/safetyui_test"
