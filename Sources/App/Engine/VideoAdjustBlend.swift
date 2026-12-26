import Foundation

extension VideoAdjust {
    /// Position, size, crop, transparency and colour move from self to `b`; switches (mirror,
    /// fit mode, filters) take b's value at once — they can't be in between.
    func blend(to b: VideoAdjust, _ t: Float) -> VideoAdjust {
        func m(_ x: Float, _ y: Float) -> Float { x + (y - x) * t }
        var r = b
        r.zoom = m(zoom, b.zoom); r.zoomX = m(zoomX, b.zoomX); r.zoomY = m(zoomY, b.zoomY)
        r.panX = m(panX, b.panX); r.panY = m(panY, b.panY)
        r.cropL = m(cropL, b.cropL); r.cropT = m(cropT, b.cropT); r.cropR = m(cropR, b.cropR); r.cropB = m(cropB, b.cropB)
        r.alpha = m(alpha, b.alpha)
        r.gainR = m(gainR, b.gainR); r.gainG = m(gainG, b.gainG); r.gainB = m(gainB, b.gainB)
        r.gammaR = m(gammaR, b.gammaR); r.gammaG = m(gammaG, b.gammaG); r.gammaB = m(gammaB, b.gammaB)
        r.liftR = m(liftR, b.liftR); r.liftG = m(liftG, b.liftG); r.liftB = m(liftB, b.liftB)
        r.saturation = m(saturation, b.saturation)
        r.hue = m(hue, b.hue)
        r.exposure = m(exposure, b.exposure); r.contrast = m(contrast, b.contrast)
        r.highlights = m(highlights, b.highlights); r.shadows = m(shadows, b.shadows); r.blacks = m(blacks, b.blacks)
        r.temperature = m(temperature, b.temperature); r.tint = m(tint, b.tint)
        return r
    }
}
