#!/bin/bash
# Pixel regression for every built-in title template: renders each one (all In/Out effects, several animation
# points) with the renderer of two git revisions and compares the frames byte for byte.
#   bash tests/titlemedia/regress-templates.sh [base-rev] [outdir]     (default base: the 3.0.1 commit 57f763d)
set -e
cd "$(dirname "$0")/../.."
BASE="${1:-57f763d}"
OUT="${2:-${TMPDIR:-/tmp}/hongmix-title-regress}"
mkdir -p "$OUT"
build() {   # rev label
  local rev=$1 dir="$OUT/$2"
  rm -rf "$dir"; mkdir -p "$dir/src"
  for f in Sources/App/Engine/Titles.swift Sources/App/Engine/TitleTemplates.swift Sources/App/Engine/DataSourceFormats.swift \
           Sources/App/Engine/TitleTimeline.swift Sources/App/Engine/TitleInk.swift Sources/App/Engine/TitleTicker.swift Sources/App/Engine/TitleMedia.swift Sources/App/Engine/LottieModel.swift \
           Sources/App/Engine/LottieRenderer.swift tests/gtimport/stubs.swift; do
    if [ "$rev" = "WORK" ]; then [ -f "$f" ] && cp "$f" "$dir/src/"; else git show "$rev:$f" > "$dir/src/$(basename $f)" 2>/dev/null || rm -f "$dir/src/$(basename $f)"; fi
  done
  local T="$dir/src/Titles.swift"
  local A=$(grep -n '^// MARK: - Title input' $T | head -1 | cut -d: -f1)
  local B=$(grep -n '^/// Loads (and caches) title images' $T | head -1 | cut -d: -f1)
  sed -n "1,$((A-1))p" $T > "$dir/src/TitleModel.swift"
  { sed -n "1,/^\/\/ MARK: - Title model/p" $T | grep "^import"; sed -n "$B,\$p" $T; } > "$dir/src/TitleRendererPart.swift"
  rm "$T"
  cat > "$dir/src/main.swift" <<'SWIFT'
import Foundation
import CoreGraphics
let out = CommandLine.arguments[1]
var lines: [String] = []
let W = 640, H = 360
for t in TitleTemplate.allCases where t.rawValue != "blank" && t != .liveCaptions {
    for eff in TitleAnimation.allCases {
        for a in [0.0, 0.3, 0.7, 1.0] {
            var doc = TitleDocument(template: t)
            doc.inOutEffect = eff
            let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            TitleRenderer.draw(doc, in: ctx, width: CGFloat(W), height: CGFloat(H), anim: a, countdown: "05:00",
                               tickerTime: 1.5, images: TitleImageCache())
            let p = ctx.data!.bindMemory(to: UInt8.self, capacity: W * H * 4)
            var h: UInt64 = 1469598103934665603
            for i in 0..<(W * H * 4) { h = (h ^ UInt64(p[i])) &* 1099511628211 }
            lines.append("\(t.rawValue) \(eff.rawValue) \(a) \(String(h, radix: 16))")
        }
    }
}
try! lines.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8)
print("\(lines.count) frames")
SWIFT
  swiftc -O -swift-version 5 -module-cache-path "$OUT/mcache" -o "$dir/render" "$dir"/src/*.swift > "$dir/build.log" 2>&1 \
    || { grep error "$dir/build.log" | head; exit 1; }
  "$dir/render" "$dir/hashes.txt"
}
build "$BASE" base
build WORK work
# every frame the base draws must still be there (the work tree may have more effects)
if [ -z "$(grep -vxFf "$OUT/work/hashes.txt" "$OUT/base/hashes.txt")" ]; then
  echo "IDENTICAL: every built-in template renders byte for byte the same as $BASE"
else
  echo "DIFFERENT:"; diff "$OUT/base/hashes.txt" "$OUT/work/hashes.txt" | head -20; exit 1
fi
