import CoreImage

/// The outline of a person for AI background removal (3.0.7). The mask is small (512 x 384): enlarged and blurred it left a
/// rim of the old background and steps. Now the outline follows the picture's own edges, lies a few pixels further in, and
/// what is left of the old background in the rim takes the color of the person beside it. Same cost as before.
enum PersonOutline {
    /// `mask` of any size; `softness` 0…1. Returns the cleaned picture and its alpha, both as large as `picture`.
    static func make(_ picture: CIImage, mask small: CIImage, softness: Double) -> (picture: CIImage, alpha: CIImage) {
        let ext = picture.extent, k = ext.height / 1080
        func blur(_ i: CIImage, _ s: Double) -> CIImage { s < 0.05 ? i : i.clampedToExtent().applyingGaussianBlur(sigma: s).cropped(to: ext) }
        let whole = small.transformed(by: CGAffineTransform(scaleX: ext.width / small.extent.width, y: ext.height / small.extent.height))
        let fine = picture.applyingFilter("CIEdgePreserveUpsampleFilter",
                                          parameters: ["inputSmallImage": small, "inputSpatialSigma": 3, "inputLumaSigma": 0.12]).cropped(to: ext)
        // inside, everything the mask is even half sure of stays (a far player's arm); only its rim is taken off
        let kept = whole.clampedToExtent().applyingFilter("CIMorphologyMinimum", parameters: ["inputRadius": 5 * k]).cropped(to: ext)
        let both = ramp(fine, 0.45, 0.95).applyingFilter("CILightenBlendMode", parameters: [kCIInputBackgroundImageKey: ramp(kept, 0.05, 0.6)])
        let alpha = blur(both, softness * softness * 6 * k)
        // the person's own color near the rim: blurred from surely inside
        let solid = ramp(blur(kept, 3 * k), 0.3, 0.8)
        let inside = picture.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: solid])
        let clean = rimKernel?.apply(extent: ext, arguments: [blur(inside, 9 * k), blur(solid, 9 * k), picture, solid])
        return (clean ?? picture, alpha)
    }

    /// 0 below `lo`, 1 above `hi`.
    private static func ramp(_ m: CIImage, _ lo: Double, _ hi: Double) -> CIImage {
        let k = 1 / (hi - lo), v = CIVector(x: k, y: 0, z: 0, w: 0)
        return m.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": v, "inputGVector": v, "inputBVector": v, "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: -lo * k, y: -lo * k, z: -lo * k, w: 0),
        ]).applyingFilter("CIColorClamp")
    }

    /// Rim pixels may differ from the person's color beside them only so far: keeps hair detail, drops a white or green wall.
    private static let rimKernel = CIColorKernel(source: """
        kernel vec4 personRim(__sample n, __sample d, __sample f, __sample s) {
            vec3 c = n.rgb / max(d.r, 0.02);
            float t = d.r > 0.02 ? 1.0 - s.r : 0.0;
            return vec4(mix(f.rgb, clamp(f.rgb, c * 0.7 - 0.02, c * 1.25 + 0.02), t), f.a);
        }
        """)
}
