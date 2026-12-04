import Foundation

extension VideoAdjust {
    /// Position, size, crop, transparency and colour gains move from self to `b`; switches (mirror,
    /// fit mode, filters) take b's value at once — they can't be in between.
    func blend(to b: VideoAdjust, _ t: Float) -> VideoAdjust {
        func m(_ x: Float, _ y: Float) -> Float { x + (y - x) * t }
        var r = b
        r.zoom = m(zoom, b.zoom); r.zoomX = m(zoomX, b.zoomX); r.zoomY = m(zoomY, b.zoomY)
        r.panX = m(panX, b.panX); r.panY = m(panY, b.panY)
        r.cropL = m(cropL, b.cropL); r.cropT = m(cropT, b.cropT); r.cropR = m(cropR, b.cropR); r.cropB = m(cropB, b.cropB)
        r.alpha = m(alpha, b.alpha)
        r.gainR = m(gainR, b.gainR); r.gainG = m(gainG, b.gainG); r.gainB = m(gainB, b.gainB)
        return r
    }
}
