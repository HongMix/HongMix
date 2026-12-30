#!/bin/bash
# OMT sender (mc_omt.c) against a fake libomt: what goes out (size, rate, sound), no receiver, a slow library never
# blocks the caller, start / stop 20 times. No network, no real libomt.
#   bash tests/omtout/run.sh [outdir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-${TMPDIR:-/tmp}/hongmix-omtout-test}"
mkdir -p "$OUT/bin" "$OUT/Frameworks"          # mc_omt.c looks in <program folder>/../Frameworks first
OUT="$(cd "$OUT" && pwd)"
cc -std=gnu11 -O1 -ISources/Core -dynamiclib -o "$OUT/Frameworks/libomt.dylib" tests/omtout/fake_libomt.c
cc -std=gnu11 -O1 -Wall -ISources/Core -o "$OUT/bin/omtout_test" tests/omtout/main.c Sources/Core/mc_omt.c \
  -framework CoreVideo -framework CoreFoundation -lpthread
"$OUT/bin/omtout_test" "$OUT/Frameworks/libomt.dylib"

# project files: OMT outputs stay out of "outputs" (3.0.6 and older refuse kinds they don't know)
E=Sources/App/Engine
grep -q 'ProjectOutputs.split(' $E/SwitcherEngine.swift && grep -q 'ProjectOutputs.merge(project.outputs, project.addedOutputs)' $E/SwitcherEngine.swift \
  || { echo "FAIL saving / loading does not use ProjectOutputs"; exit 1; }
{ echo 'import Foundation'
  echo 'func L(_ s: String) -> String { s }'
  echo 'enum AppLog { static var lines: [String] = []; static func info(_ s: String) { lines.append(s) } }'
  sed -n '/^enum OutputKind: /,/^}/p' $E/Outputs.swift
  echo 'struct OutputConfig: Codable { var kind: OutputKind; var name: String }'
  sed -n '/^extension OutputConfig: KindedOutput {/,/^}/p' $E/Outputs.swift
  echo 'struct ProjectFile: Codable {'
  grep -E '^    (@KnownKinds var outputs|var addedOutputs):' $E/SwitcherEngine.swift
  echo '}'
} > "$OUT/from_app.swift"
swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$OUT/bin/project_test" "$OUT/from_app.swift" $E/ProjectOutputs.swift tests/omtout/project/main.swift
"$OUT/bin/project_test"
