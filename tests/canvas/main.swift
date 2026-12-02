// Standalone check of the project canvas / frame-rate choices (bash tests/canvas/run.sh).
import Foundation
var failures = 0
func check(_ ok: Bool, _ m: String) { if !ok { failures += 1; print("FAIL: \(m)") } }

check(CanvasFormat.parse("1080x1920@25/1")! == (1080, 1920, 25, 1), "parse a vertical canvas")
check(CanvasFormat.parse("1921x1081@25/1")! == (1920, 1080, 25, 1), "odd sizes become even")
check(CanvasFormat.parse("99999x10@25/1")! == (7680, 160, 25, 1), "sizes clamped to 160…7680")
if let big = CanvasFormat.parse("7680x7680@25/1") {
    check(big.w * big.h <= CanvasFormat.maxPixels && big.w == big.h && big.w % 2 == 0, "huge canvas capped to UHD pixels, same shape")
} else { check(false, "huge canvas parses") }
check(CanvasFormat.fit(3840, 2160) == (3840, 2160) && CanvasFormat.fit(2160, 3840) == (2160, 3840), "UHD fits as is")
check(CanvasFormat.parse("1920x1080@1000/1") == nil && CanvasFormat.parse("1920x1080@1/2") == nil, "frame rate outside 1…120")
check(CanvasFormat.parse("1080p25") == nil && CanvasFormat.parse("1920x1080@0/1") == nil, "not a canvas id")
check(CanvasFormat.id(width: 1080, height: 1920, num: 50, den: 1) == "1080x1920@50/1", "id")
check(CanvasFormat.name(width: 1080, height: 1920, num: 30000, den: 1001) == "Vertical 9:16 29.97", "name of a listed size and rate")
check(CanvasFormat.name(width: 1600, height: 900, num: 25, den: 1) == "1600×900 25", "name of a custom size")
check(CanvasFormat.sizes.joined().allSatisfy { $0.width % 2 == 0 && $0.height % 2 == 0 }, "every listed size is even")
check(CanvasFormat.size(width: 1024, height: 576)?.name == "PAL Anamorphic", "PAL anamorphic listed")
check(CanvasFormat.rates.count == 8 && CanvasFormat.rate(num: 60000, den: 1001)?.name == "59.94", "frame rates")

if failures > 0 { print("canvas: \(failures) failed"); exit(1) }
print("canvas: all checks passed")
