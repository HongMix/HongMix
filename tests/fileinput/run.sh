#!/bin/bash
# Builds and runs the file input test: the real FFmpegInput on a pretend decoder, OptimizedMedia, PageRetry (~8 s).
#   bash tests/fileinput/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-fileinput-test}"
mkdir -p "$OUT"
E=Sources/App/Engine
{ echo "import Foundation"; echo "import QuartzCore"; echo "import Combine"
  sed -n '/^final class FFmpegInput/,/^}/p' $E/Inputs.swift
  sed -n '/^enum PageRetry/,/^}/p' $E/CaptureInputs.swift; } > "$OUT/cut.swift"
clang -O1 -ISources/Core -Itests/fileinput -c tests/fileinput/fake.c -o "$OUT/fake.o"
swiftc -swift-version 5 -Onone -module-cache-path "$OUT/mcache" -import-objc-header tests/fileinput/fake.h -Xcc -ISources/Core \
  -o "$OUT/fileinput_test" "$OUT/cut.swift" $E/OptimizedMedia.swift tests/fileinput/main.swift "$OUT/fake.o"
"$OUT/fileinput_test"
