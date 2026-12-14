import Foundation
import CoreGraphics
import CoreVideo

// Title Desk ↔ AR follow (PR #125). Add this file once both the Title Desk (pF) and AR follow (pD) are in:
// Swift then prefers `titleDeskARHost(_: Int)` over the fallback in TitleDeskEngine.swift, and the desk's
// experimental AR option appears. Nothing else needs to change.

func titleDeskARHost(_ zero: Int) -> TitleDeskARHost? { TitleDeskARFollowHost() }

final class TitleDeskARFollowHost: TitleDeskARHost {
    /// The desk calls this on a background queue (never ARFinder.queue): wait for the finder's own queue there.
    func find(_ frame: CVPixelBuffer) -> (people: [CGRect], other: [CGRect]) { ARFinder.queue.sync { ARFinder.find(frame) } }

    func again(_ last: CGRect, in boxes: [CGRect]) -> CGRect? { ARPick.again(last, in: boxes) }

    func pick(at p: CGPoint, in boxes: [CGRect]) -> CGRect? { ARPick.at(p, in: boxes) }

    func follow(graphic: InputSource, camera: InputSource, box: CGRect, anchor: String, gap: Double) -> Bool {
        let s = ARFollowSettings(camera: camera.id, anchor: ARAnchor(rawValue: anchor) ?? .above, gap: CGFloat(gap))
        return ARFollowEngine.shared.follow(graphic: graphic, camera: camera, box: box, settings: s)
    }

    func stop(graphic: UUID) { ARFollowEngine.shared.stop(graphic: graphic) }

    func isFollowing(_ graphic: UUID) -> Bool { ARFollowEngine.shared.follows[graphic] != nil }

    func previewShift(content: CGRect, zoomX: CGFloat, zoomY: CGFloat, panX: CGFloat, panY: CGFloat,
                      box: CGRect, anchor: String, gap: Double) -> CGVector {
        let shown = ARPlace.shown(content, zoomX: zoomX, zoomY: zoomY, panX: panX, panY: panY)
        return ARPlace.shift(content: shown, box: box, anchor: ARAnchor(rawValue: anchor) ?? .above, gap: CGFloat(gap))
    }
}
