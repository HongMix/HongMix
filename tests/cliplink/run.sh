#!/bin/bash
# Clip Studio over the Mac link: host and mirror in one program, and the search for the shared folder.
#   bash tests/cliplink/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-cliplink-test}"
mkdir -p "$OUT"
E=Sources/App/Engine
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/cliplink_test" \
  $E/MacLinkAPI.swift $E/ClipStudioModel.swift $E/ClipLink.swift tests/cliplink/main.swift
"$OUT/cliplink_test" "$OUT/files"
