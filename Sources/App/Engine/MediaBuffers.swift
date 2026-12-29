import Foundation
import CoreVideo
import QuartzCore
import VideoToolbox
import CoreGraphics
import CoreText
import os

/// Program/output video format.
struct VideoFormat: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var width: Int
    var height: Int
    var fpsNum: Int
    var fpsDen: Int

    var frameDuration: Double { Double(fpsDen) / Double(fpsNum) }
    var fps: Double { Double(fpsNum) / Double(fpsDen) }

    static let presets: [VideoFormat] = [
        VideoFormat(id: "1080p2997", name: "1080p29.97", width: 1920, height: 1080, fpsNum: 30000, fpsDen: 1001),
        VideoFormat(id: "1080p30", name: "1080p30", width: 1920, height: 1080, fpsNum: 30, fpsDen: 1),
        VideoFormat(id: "1080p25", name: "1080p25", width: 1920, height: 1080, fpsNum: 25, fpsDen: 1),
        VideoFormat(id: "1080p50", name: "1080p50", width: 1920, height: 1080, fpsNum: 50, fpsDen: 1),
        VideoFormat(id: "1080p5994", name: "1080p59.94", width: 1920, height: 1080, fpsNum: 60000, fpsDen: 1001),
        VideoFormat(id: "1080p60", name: "1080p60", width: 1920, height: 1080, fpsNum: 60, fpsDen: 1),
        VideoFormat(id: "720p50", name: "720p50", width: 1280, height: 720, fpsNum: 50, fpsDen: 1),
        VideoFormat(id: "720p5994", name: "720p59.94", width: 1280, height: 720, fpsNum: 60000, fpsDen: 1001),
        VideoFormat(id: "2160p25", name: "2160p25", width: 3840, height: 2160, fpsNum: 25, fpsDen: 1),
        VideoFormat(id: "2160p2997", name: "2160p29.97", width: 3840, height: 2160, fpsNum: 30000, fpsDen: 1001),
        VideoFormat(id: "2160p30", name: "2160p30", width: 3840, height: 2160, fpsNum: 30, fpsDen: 1),
        VideoFormat(id: "2160p50", name: "2160p50", width: 3840, height: 2160, fpsNum: 50, fpsDen: 1),
    ]

    static let defaultFormat = presets[0]

    static func preset(id: String) -> VideoFormat {
        if let p = presets.first(where: { $0.id == id }) { return p }
        if let c = CanvasFormat.parse(id) { return make(width: c.w, height: c.h, fpsNum: c.num, fpsDen: c.den) }
        return defaultFormat
    }

    /// Any canvas + frame rate (Settings › Video). A combination that is a classic preset keeps its id.
    static func make(width: Int, height: Int, fpsNum: Int, fpsDen: Int) -> VideoFormat {
        let (w, h) = CanvasFormat.fit(width, height)
        if let p = presets.first(where: { $0.width == w && $0.height == h && $0.fpsNum == fpsNum && $0.fpsDen == fpsDen }) { return p }
        return VideoFormat(id: CanvasFormat.id(width: w, height: h, num: fpsNum, den: fpsDen),
                           name: CanvasFormat.name(width: w, height: h, num: fpsNum, den: fpsDen),
                           width: w, height: h, fpsNum: fpsNum, fpsDen: fpsDen)
    }
}

/// Creates IOSurface-backed, Metal-compatible BGRA pixel buffer pools.
enum PixelBufferFactory {
    static func makePool(width: Int, height: Int, minimumCount: Int = 3,
                         format: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBufferPool? {
        let pixelAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: format,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
        ]
        let poolAttrs: [String: Any] = [kCVPixelBufferPoolMinimumBufferCountKey as String: minimumCount]
        var pool: CVPixelBufferPool?
        let r = CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, pixelAttrs as CFDictionary, &pool)
        return r == kCVReturnSuccess ? pool : nil
    }

    static func makeBuffer(pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let r = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb)
        return r == kCVReturnSuccess ? pb : nil
    }
}

/// Holds the most recent frame of a source ("frame sync": the mixer always takes the newest frame).
/// Settings › General › Playback: how often input tiles redraw (6 / 15 / 30 fps). Only the grid thumbnails —
/// Program, Preview and every output always run at the full program rate.
enum InputTileRate {
    static let key = "inputTileFPS"
    static let choices = [6, 15, 30]
    private(set) static var fps: Int = {
        let v = UserDefaults.standard.integer(forKey: key)
        return choices.contains(v) ? v : 6
    }()
    static func set(_ v: Int) {
        guard choices.contains(v) else { return }
        fps = v
        UserDefaults.standard.set(v, forKey: key)
    }
}

/// 2.9.5 (A17): the per-frame locks (VideoSlot, AudioRing) are os_unfair_lock instead of NSLock: no Objective-C
/// message per lock, and the kernel boosts the holder (no priority inversion against the render / mixer thread).
/// Same semantics as before: not recursive, always unlocked on the thread that locked it.
typealias FrameLock = OSAllocatedUnfairLock<Void>

/// 2.9.5 B-6: optional input frame sync (see VideoSlot.pickSyncedLocked). Read once at launch.
enum InputFrameSync {
    static let key = "inputFrameSync"
    static let enabled = UserDefaults.standard.bool(forKey: key)
    /// 3.0.2: cameras and USB capture cards have a switch of their own: a card's pictures were handed over 10-33 ms apart instead of
    /// every 16.7 ms, and about three a second were shown twice. 3.0.6: on by default. Worked out for 60, 59.94, 50, 30, 29.97 and 25 into every
    /// program rate: uneven arrivals skipped 62-384 pictures a minute without it and 0-14 with it, never more than before. The general one's own value counts.
    static let captureKey = "inputFrameSyncCapture"
    static var captureDefault: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var captureEnabled: Bool { UserDefaults.standard.object(forKey: captureKey) as? Bool ?? captureDefault }

    struct Decision: Equatable {
        var minAge: Double      // 0 = newest frame (unchanged behaviour)
        var danger: Double
        var guarding: Bool
    }

    /// Pure decision for one render pick. `age`: how long ago the newest frame arrived; `tick`: program frame
    /// duration; `inputInterval`: smoothed source frame interval (0 = unknown). Two pick boundaries: a frame
    /// is taken once it is 0 old (as without the option) or half a tick old (`guarding`). When most recent
    /// arrivals fall within 20 % of a tick of the boundary in use, it switches to the other one (one repeated
    /// or skipped frame, then stable again), so the pick never flips with every bit of jitter.
    static func decide(age: Double, tick: Double, inputInterval: Double, danger: Double, guarding: Bool) -> Decision {
        // only sources not faster than the program (60 fps into 30 always has a fresh frame) and still live
        guard tick > 0, inputInterval >= tick * 0.9, age >= 0, age < max(inputInterval, tick) * 1.5 else {
            return Decision(minAge: 0, danger: 0, guarding: false)
        }
        var phase = age.truncatingRemainder(dividingBy: tick) / tick       // 0…1 of a tick
        if guarding { phase = (phase + 0.5).truncatingRemainder(dividingBy: 1) }   // relative to the boundary in use
        let near = phase < 0.2 || phase > 0.8
        var d = danger + 0.1 * ((near ? 1 : 0) - danger)
        var g = guarding
        if d > 0.5 { g.toggle(); d = 0 }
        return Decision(minAge: g ? tick / 2 : 0, danger: d, guarding: g)
    }

    /// Cameras and capture cards: `unseen` pictures came since the one shown last. Two between two ticks (USB hands them over unevenly):
    /// the first is shown now and the newest at the next tick; without this the first is never seen. One picture waits at most, and
    /// nothing waits for an even source. A source faster than the program has to skip: the newest, as without the option.
    static func back(unseen: UInt64, inputInterval: Double, tick: Double) -> Int {
        unseen >= 2 && tick > 0 && inputInterval >= tick * 0.9 ? 1 : 0
    }
}

/// 3.0.2: live pictures by their own time stamps (option `livePictureClock`, on). A live input with sound already keeps
/// 120 ms of pictures (LiveLipSync), but the one shown was counted back from the newest: a picture that came a few ms late, or right
/// at the render tick, was repeated and the next one skipped although it lay there in time. With the option the slot learns how far the
/// source's time stamps are from this Mac's clock and shows the picture whose time has come. No delay is added.
enum LivePictureClock {
    static let key = "livePictureClock"
    /// On since it was measured (12-22, SRT over Wi-Fi: 302 and 73 repeated pictures in 3 minutes without it, 0 with it); an unset key reads as on.
    static let enabled = UserDefaults.standard.object(forKey: key) as? Bool ?? true
}

/// Source time stamps against arrival. Pictures only ever come late, never early, so the earliest arrivals show the true distance.
struct PictureClock {
    private(set) var offset = 0.0          // arrival - time stamp of a picture that was on time
    private(set) var interval = 0.0        // source picture length by its time stamps
    private var good = 0
    private var last = -1.0
    private var lowNow = Double.infinity, lowBefore = Double.infinity, lowAt = 0.0
    private var moving = false
    private var odd = 0
    private var followedAt = 0.0
    private var line = 0.0                 // the last picture's place on the even time line
    var ready: Bool { good >= 30 }

    /// The time to show it by. NDI stamps a picture when it is sent, some ms early or late every time: such stamps are laid on an even
    /// line. Exact ones (SRT, RTMP) are taken as they are, also after a lost picture.
    mutating func arrived(pts: Double, at now: Double) -> Double {
        var d = now - pts
        let step = pts - last
        guard pts >= 0 else { self = PictureClock(); return -1 }
        if last < 0 || step <= 0 || step > 1 || abs(d - offset) > 0.5 {      // first picture, reconnect, another stream
            self = PictureClock()
            offset = d; last = pts; lowNow = d; lowAt = now; line = pts
            return pts
        }
        last = pts
        if good < 1_000_000 { good += 1 }
        if interval == 0 { interval = step }
        else if abs(step - interval) < interval * 0.9 { interval += (good < 60 ? 0.1 : 0.01) * (step - interval); odd = 0 }
        else { odd += 1; if odd >= 8 { interval = step; odd = 0 } }          // a lost picture is not another rate, eight in a row are
        let next = line + interval, off = pts - next, lost = (off / interval).rounded()
        var t = pts
        if abs(off) <= 4 * interval, abs(off - max(0, lost) * interval) >= 0.06 * interval { t = next + (good < 60 ? 0.2 : 0.03) * off }
        // never further than 10 ms from the stamp: when the source changes its rate the old interval would run away from it
        t = max(min(max(t, pts - 0.010), pts + 0.010), line + 0.05 * interval)
        line = t; d = now - t
        lowNow = min(lowNow, d)
        if !ready { offset = min(offset, d) }
        else if now - followedAt > 1 {          // not shown anywhere: nobody follows, so keep up with the source's clock here
            let e = min(lowNow, lowBefore); if e.isFinite { offset = e }
        }
        if now - lowAt >= 2 { lowBefore = lowNow; lowNow = .infinity; lowAt = now }
        return t
    }

    /// Once per render tick: follow the source slowly (0.1 ms a tick; 0.8 ms when more than 40 ms off).
    mutating func follow(at now: Double) {
        followedAt = now
        let e = min(lowNow, lowBefore) - offset
        guard e.isFinite else { return }
        moving = abs(e) > (moving ? 0.0005 : 0.004)
        guard moving else { return }
        let most = abs(e) > 0.04 ? 0.0008 : 0.0001
        offset += max(-most, min(most, e))
    }

    /// `next`: the picture after the one shown, `want`: the source time due now. At equal rates the pictures go on one by one until they
    /// are 3/4 of a tick off, so a picture due right at the tick does not flip.
    func goesOn(next: Double, want: Double, tick: Double) -> Bool {
        guard tick > 0, abs(interval / tick - 1) < 0.02 else { return false }
        return next - want > -1.25 * tick && next - want < 0.25 * tick
    }
}

final class VideoSlot {
    private let lock = FrameLock()
    private let monitorLock = FrameLock()
    private let monitorQueue = DispatchQueue(label: "hongmix.monitor-proxy", qos: .userInitiated)
    private var buffer: CVPixelBuffer?
    private var pool: CVPixelBufferPool?
    private var poolWidth = 0
    private var poolHeight = 0
    /// 2.9.6 NDI UYVY: its own '422v' pool, so a sender switching to alpha (BGRA) doesn't thrash the BGRA pool.
    private var yuvPool: CVPixelBufferPool?
    private var yuvPoolWidth = 0
    private var yuvPoolHeight = 0
    private var frames: UInt64 = 0
    private var lastTime: CFTimeInterval = 0
    /// 2.8.9 lip sync: when the frame a render that picked frames at `t` showed arrived (file frames arrive when
    /// due). nil before two frames. Mixer thread.
    private var renderedArrival: CFTimeInterval = 0
    /// When the frame the last `latestForRender()` returned arrived (0 = none). Render/mixer thread.
    var arrivalOfRendered: CFTimeInterval { lock.lock(); defer { lock.unlock() }; return renderedArrival }
    /// When the newest frame arrived (what a render of an input not drawn lately would pick).
    var lastArrival: CFTimeInterval { lock.lock(); defer { lock.unlock() }; return lastTime }
    /// `latest()` for the render thread: also notes when that frame arrived (file frames arrive when due).
    func latestForRender() -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        if let s = _substitute { renderedArrival = 0; return s }
        if pinTick == VideoSlot.renderTickID { renderedArrival = pinned?.at ?? 0; return pinned?.pb }
        return pickForRenderLocked()
    }

    /// 3.0.2: one picture per render tick for a Replay camera, taken at the start of the tick. Replay asked for it a few
    /// ms into the tick, at a moment that moves with the load: a source frame arriving around then was recorded twice
    /// or not at all, although Program showed every one. Render thread.
    private var pinned: (pb: CVPixelBuffer, at: CFTimeInterval)?
    private var pinTick: UInt64 = .max
    func pinForTick() {
        lock.lock(); defer { lock.unlock() }
        guard _substitute == nil else { pinned = nil; pinTick = .max; return }
        onAirAt = CACurrentMediaTime()
        // nothing there yet: nothing for the whole tick, or an output drawn later in it took the first picture a tick early
        // and showed it twice
        pinned = pickForRenderLocked().map { ($0, renderedArrival) }; pinTick = VideoSlot.renderTickID
    }

    /// QC picture trace (mc_pic_trace): network streams only, set by FFmpegInput when the trace is on.
    var picTrace = false
    private func pickForRenderLocked() -> CVPixelBuffer? {
        let pb = choosePictureLocked()
        if picTrace { mc_pic_trace_write(5, Int64(VideoSlot.renderTickID), Int64(renderedArrival * 1e9), 0) }
        return pb
    }

    private func choosePictureLocked() -> CVPixelBuffer? {
        if avDelay > 0, !followsProgramRate, let picked = pickDelayedLocked() {
            renderedArrival = picked.at
            return picked.pb
        }
        if frameSync, !followsProgramRate, let picked = pickSyncedLocked() {
            renderedArrival = picked.at
            return picked.pb
        }
        if let late = pickForLateTickLocked() { renderedArrival = late.at; return late.pb }
        renderedArrival = buffer == nil ? 0 : lastTime
        return buffer
    }

    // MARK: 3.0.6 a tick that runs late
    // When the GPU or the Mac holds the render thread up, the ticks after it run back to back. They all took the newest picture:
    // the ones in between were skipped and the last one shown again, in every recording and stream. An input on air keeps its
    // last pictures for a moment, and a late tick takes the one it would have taken on time. On time nothing changes.
    private var recent: [(pb: CVPixelBuffer, at: CFTimeInterval)] = []
    private var onAirAt: CFTimeInterval = 0
    /// Only inputs whose pictures come from HongMix's own buffers (files, network streams, NDI, OMT, DeckLink). A camera or a screen capture
    /// has a few buffers and stops when they are all kept; Replay's decks hand each picture over for one certain tick, late or not.
    var keepsRecent = false
    private var pickDelay = 0.0, pickDelayTick: UInt64 = .max       // how long after its due time a tick usually asks (smoothed)
    static let lateTickPick = !UserDefaults.standard.bool(forKey: "lateTickNewest")      // QC comparison only

    /// Render thread: the pictures of this input go out now (directly, in a layer, in ME 2, on Output 2-4).
    func markOnAir(_ now: CFTimeInterval) { lock.lock(); onAirAt = now; lock.unlock() }

    /// lock held (store), before the new picture replaces `buffer`.
    private func noteRecentLocked(now: CFTimeInterval) {
        guard VideoSlot.lateTickPick, keepsRecent, let pb = buffer, now - onAirAt < 0.5, !followsProgramRate, !frameSync, avDelay == 0 else {
            if !recent.isEmpty { recent.removeAll() }
            return
        }
        recent.append((pb, lastTime))
        // four ticks are enough: after more than three the clock starts anew
        while let f = recent.first, recent.count > 4 || now - f.at > 5 / max(1, VideoSlot.programFPS) { recent.removeFirst() }
    }

    /// lock held (render thread). nil = on time, or the newest picture is the right one.
    private func pickForLateTickLocked() -> (pb: CVPixelBuffer, at: CFTimeInterval)? {
        guard keepsRecent, VideoSlot.renderTickAt > 0 else { return nil }
        let tick = 1 / max(1, VideoSlot.programFPS), asked = CACurrentMediaTime() - VideoSlot.renderTickAt, usual = pickDelay
        if pickDelayTick != VideoSlot.renderTickID {
            pickDelayTick = VideoSlot.renderTickID
            pickDelay += 0.05 * (max(0, min(asked, tick / 2)) - pickDelay)
        }
        let due = VideoSlot.renderTickAt + usual
        guard !recent.isEmpty, VideoSlot.renderTickLate > 0.1 * tick || asked > usual + 0.35 * tick, lastTime > due else { return nil }
        // never back to one from before the picture shown last
        return recent.last { $0.at <= due && $0.at >= renderedArrival } ?? recent.first { $0.at >= renderedArrival }
    }

    // MARK: 2.9.6 (248) live input lip sync (LiveLipSync)
    // A live input's sound waits in its ring for the 120 ms capture/network cushion before it is mixed, while its
    // picture went on air the moment it arrived: sound 120 ms (7 frames at 59.94) behind picture. With a delay
    // set, the slot keeps its last frames and the render shows the one `avDelay` × source rate frames behind the
    // newest: the picture is held back as long as the sound (to the nearest source frame).
    // Thumbnails, snapshots and the signal-loss check keep using the newest frame.
    private var avDelay: Double = 0
    private var delayFrames: [CVPixelBuffer?] = Array(repeating: nil, count: VideoSlot.delayCapacity)
    private var delayTimes: [CFTimeInterval] = Array(repeating: 0, count: VideoSlot.delayCapacity)
    private var delayPTS: [Double] = Array(repeating: -1, count: VideoSlot.delayCapacity)      // seconds, -1 = none
    private var clock = PictureClock()
    private var shownPTS = -1.0, shownAt = 0.0      // ... and the tick it was picked for
    /// When the tick being rendered was due (CACurrentMediaTime's clock), set by the render loop. Render thread only.
    nonisolated(unsafe) static var renderTickAt: Double = 0
    /// ... and how long after that it began (seconds). Render thread only.
    nonisolated(unsafe) static var renderTickLate: Double = 0
    private var delayIndex = 0
    private var delayPickTick: UInt64 = .max
    private var delayPick: (pb: CVPixelBuffer, at: CFTimeInterval)?
    private var delayK = -1          // source frames behind the newest (-1 = rate not known yet)
    /// 0.5 s at 60 fps: room for the cushion plus the adaptive buffer's extra (never allocated per frame).
    static let delayCapacity = 32

    /// Seconds the picture is held back (0 = newest frame, as before). Mixer thread; changes rarely.
    /// Virtual inputs of this one are held back with it: their pictures are the same frames.
    func setAVDelay(_ seconds: Double) {
        let d = max(0, min(seconds, 0.45))
        lock.lock()
        let changed = d != avDelay
        if changed {
            // 3.0.2: only when it starts or ends. The adaptive buffer changes it every tick while it shrinks; the newest picture,
            // 7 ahead, was then on air for one tick, and the picture went back after it.
            if d == 0 || avDelay == 0 { delayPickTick = .max; delayPick = nil; delayK = -1 }
            avDelay = d
            if d == 0 { clearDelayLocked() }
        }
        lock.unlock()
        guard changed else { return }
        mirrorLock.lock()
        for m in mirrors.values { m.slot?.setAVDelay(currentAVDelay) }
        mirrorLock.unlock()
    }
    /// Arrival - time stamp of a picture that is on time (nil: not known yet).
    var pictureClockOffset: Double? { lock.lock(); defer { lock.unlock() }; return clock.ready ? clock.offset : nil }
    /// LiveSoundSync: time stamp of what is on air at `now` (the picture picked last, plus the time since), and that offset. Not drawn lately
    /// (off air): where it would be.
    func pictureOnAir(at now: Double, tick: Double) -> (stamp: Double, offset: Double, most: Double)? {
        lock.lock(); defer { lock.unlock() }
        guard clock.ready, avDelay > 0 else { return nil }
        let due = now - avDelay - clock.offset - tick / 2
        // the one on air, unless it stands (pictures stopped, a source with few of them): the sound goes on
        let on = shownPTS + now - shownAt
        let most = Double(VideoSlot.delayCapacity - 4) * clock.interval      // longer than that the pictures are gone (100, 120 fps)
        if shownPTS >= 0, abs(now - shownAt) < tick * 1.5, abs(on - due) < tick { return (on, clock.offset, most) }
        return (due, clock.offset, most)
    }
    var currentAVDelay: Double { lock.lock(); defer { lock.unlock() }; return avDelay }

    /// lock held (store). The delay is kept as a whole number of source frames (`delayK` behind the newest), not
    /// as an age: an age threshold flips between two frames whenever arrivals sit near it (measured: a doubled
    /// then a skipped frame every few seconds on NDI). Counting frames keeps the newest-frame cadence exactly.
    private func noteDelayFrameLocked(_ pb: CVPixelBuffer, at now: CFTimeInterval, ptsUs: Int64) {
        delayIndex = (delayIndex + 1) % delayFrames.count
        delayFrames[delayIndex] = pb
        delayTimes[delayIndex] = now
        delayPTS[delayIndex] = ptsUs >= 0 ? Double(ptsUs) / 1e6 : -1
        if LivePictureClock.enabled { delayPTS[delayIndex] = clock.arrived(pts: delayPTS[delayIndex], at: now) }
        let interval = averageInterval()
        if interval > 0.002 {
            let exact = avDelay / interval
            // hysteresis: a source whose rate wobbles around the half frame doesn't hop between two delays
            if delayK < 0 || abs(exact - Double(delayK)) > 0.6 {
                delayK = min(delayFrames.count - 3, max(0, Int(exact.rounded())))
            }
        }
        // frames older than the one `delayK` back are never needed again: release them (pool buffers go back)
        let keep = min(delayFrames.count - 2, max(0, delayK) + (LivePictureClock.enabled ? 4 : frameSync ? 2 : 1))
        for k in (keep + 1)..<delayFrames.count {
            let i = (delayIndex - k + delayFrames.count) % delayFrames.count
            guard delayFrames[i] != nil else { break }
            delayFrames[i] = nil; delayTimes[i] = 0
        }
    }

    /// lock held (render thread): one decision per render tick (Program, Preview and MultiView show the same frame).
    private func pickDelayedLocked() -> (pb: CVPixelBuffer, at: CFTimeInterval)? {
        let t = VideoSlot.renderTickID
        if t == delayPickTick { return delayPick }
        delayPickTick = t
        if let i = pickByClockLocked(), let pb = delayFrames[i] {
            delayPick = (pb, delayTimes[i])
            return delayPick
        }
        guard delayK >= 0 else { delayPick = nil; return nil }     // rate not known yet: newest frame
        var pick: Int?
        for k in 0...(delayK + syncBackLocked()) {
            let i = (delayIndex - k + delayFrames.count) % delayFrames.count
            guard delayFrames[i] != nil else { break }
            pick = i                      // `delayK` back, or the oldest kept while the queue fills
        }
        guard let i = pick, let pb = delayFrames[i] else { delayPick = nil; return nil }
        delayPick = (pb, delayTimes[i])
        return delayPick
    }

    /// lock held (render thread): the picture due at this tick by the source's own time stamps. nil = not usable (option off, no time
    /// stamps, the first half second): count back from the newest as before.
    private func pickByClockLocked() -> Int? {
        guard LivePictureClock.enabled, clock.ready, VideoSlot.renderTickAt > 0 else { shownPTS = -1; return nil }
        clock.follow(at: VideoSlot.renderTickAt)
        let want = VideoSlot.renderTickAt - avDelay - clock.offset, n = delayFrames.count
        var due: Int?, next: Int?, shown: Int?, oldest: Int?
        for k in 0..<n {                                   // newest to oldest
            let i = (delayIndex - k + n) % n
            guard delayFrames[i] != nil else { break }
            oldest = i
            let p = delayPTS[i]
            if due == nil, p <= want { due = i }
            if p > shownPTS { next = i } else if p == shownPTS { shown = i }
        }
        guard var pick = due ?? oldest else { return nil }
        if shownPTS >= 0 {
            if let i = next, clock.goesOn(next: delayPTS[i], want: want, tick: 1 / max(1, VideoSlot.programFPS)) { pick = i }
            else if let i = shown, delayPTS[pick] < shownPTS { pick = i }      // never back
        }
        shownPTS = delayPTS[pick]; shownAt = VideoSlot.renderTickAt
        for k in 1..<n {                                   // older ones are done with: their buffers go back to the pool
            let i = (pick - k + n) % n
            guard i != delayIndex, delayFrames[i] != nil else { break }
            delayFrames[i] = nil; delayTimes[i] = 0; delayPTS[i] = -1
        }
        return pick
    }

    /// lock held.
    private func clearDelayLocked() {
        clock = PictureClock(); shownPTS = -1
        for i in 0..<delayFrames.count { delayFrames[i] = nil; delayTimes[i] = 0; delayPTS[i] = -1 }
        delayPick = nil; delayPickTick = .max; delayK = -1
    }

    // MARK: 2.9.5 B-6 input frame sync (off by default: defaults `inputFrameSync`)
    // A source on its own clock whose frames arrive right around the render tick flips between "this tick"
    // and "next tick" with every bit of arrival jitter: a doubled frame followed by a skipped one (judder).
    // With the option on, the slot keeps its last 3 frames with their arrival times; while the arrival phase
    // sits within 20 % of a tick of the pick time, a frame must be at least half a tick old to be picked, so
    // the choice is stable (the same frame age every tick). Costs up to one program frame of extra video
    // latency only while that is the case; otherwise the newest frame is picked exactly as before.
    private var syncFrames: [CVPixelBuffer?] = [nil, nil, nil]
    private var syncTimes: [CFTimeInterval] = [0, 0, 0]
    private var syncIndex = 0
    private var syncInterval: Double = 0      // smoothed arrival interval
    private var syncDanger: Double = 0        // smoothed share of ticks whose newest frame is near the pick time
    private var syncGuard = false
    /// 2.9.5: the pick is decided once per render tick (Program, Preview, MultiView all get the same frame and
    /// the hysteresis advances once a tick, not once per call).
    private var syncPickTick: UInt64 = .max
    private var syncPick: (pb: CVPixelBuffer, at: CFTimeInterval)?
    private var syncShown: UInt64 = 0         // showsInOrder: number of the picture shown last (lastStoredSequence), 0 = none
    /// Render tick number, set by the render loop at the start of each tick (render thread only).
    nonisolated(unsafe) static var renderTickID: UInt64 = 0

    /// lock held (store).
    private func noteSyncFrameLocked(_ pb: CVPixelBuffer, at now: CFTimeInterval, previous: CFTimeInterval) {
        if previous > 0 {
            let d = now - previous
            if d > 0 && d < 1 { syncInterval = syncInterval == 0 ? d : syncInterval + 0.05 * (d - syncInterval) }
        }
        syncIndex = (syncIndex + 1) % syncFrames.count
        syncFrames[syncIndex] = pb
        syncTimes[syncIndex] = now
    }

    /// lock held (render thread). nil = use the newest frame (option has nothing to add here).
    private func pickSyncedLocked() -> (pb: CVPixelBuffer, at: CFTimeInterval)? {
        let t = VideoSlot.renderTickID
        if t == syncPickTick { return syncPick }
        let last = syncPickTick
        syncPickTick = t
        syncPick = showsInOrder ? inOrderLocked(sinceLast: t &- last) : decidePickLocked()
        return syncPick
    }

    /// lock held (render thread, once a tick).
    private func inOrderLocked(sinceLast ticks: UInt64) -> (pb: CVPixelBuffer, at: CFTimeInterval)? {
        // not drawn at the tick before (it comes on air now): the newest
        let unseen = ticks == 1 && syncShown > 0 ? lastStoredSequence &- syncShown : 1
        let back = unseen < 2 ? 0 : InputFrameSync.back(unseen: unseen, inputInterval: averageInterval(), tick: 1 / max(1, VideoSlot.programFPS))
        let i = (syncIndex - back + syncFrames.count) % syncFrames.count
        guard let pb = syncFrames[i] else { return nil }
        syncShown = lastStoredSequence &- UInt64(back)
        return (pb, syncTimes[i])
    }

    /// With lip sync the picture is a number of frames behind the newest one; frame sync counts from the newest one that is old enough
    /// instead. Before, lip sync chose first and frame sync never had a say: the uneven arrivals went on air. Render thread, once a tick.
    private func syncBackLocked() -> Int {
        guard frameSync, syncFrames[syncIndex] != nil else { return 0 }
        let now = CACurrentMediaTime()
        let d = InputFrameSync.decide(age: now - syncTimes[syncIndex], tick: 1 / max(1, VideoSlot.programFPS), inputInterval: syncInterval,
                                      danger: syncDanger, guarding: syncGuard)
        syncDanger = d.danger; syncGuard = d.guarding
        return d.minAge > 0 && now - syncTimes[syncIndex] < d.minAge ? 1 : 0
    }

    private func decidePickLocked() -> (pb: CVPixelBuffer, at: CFTimeInterval)? {
        guard buffer != nil, syncFrames[syncIndex] != nil else { return nil }
        let tick = 1 / max(1, VideoSlot.programFPS)
        let now = CACurrentMediaTime()
        let age = now - syncTimes[syncIndex]
        let decision = InputFrameSync.decide(age: age, tick: tick, inputInterval: syncInterval,
                                             danger: syncDanger, guarding: syncGuard)
        syncDanger = decision.danger
        syncGuard = decision.guarding
        guard decision.minAge > 0 else { return nil }
        // newest kept frame at least `minAge` old; none old enough: the oldest kept one
        var best: Int?
        var oldest: Int?
        for k in 0..<syncFrames.count {
            let i = (syncIndex - k + syncFrames.count) % syncFrames.count
            guard syncFrames[i] != nil else { break }
            oldest = i
            if now - syncTimes[i] >= decision.minAge { best = i; break }
        }
        guard let i = best ?? oldest, let pb = syncFrames[i] else { return nil }
        return (pb, syncTimes[i])
    }

    /// lock held.
    private func clearSyncLocked() {
        for i in 0..<syncFrames.count { syncFrames[i] = nil; syncTimes[i] = 0 }
        syncPick = nil; syncPickTick = .max; syncShown = 0
        syncGuard = false
        syncDanger = 0
    }
    // Low-resolution frame used only by input thumbnails. Program/Preview keep `buffer` untouched.
    private var monitorBuffer: CVPixelBuffer?
    private var monitorPool: CVPixelBufferPool?
    private var monitorPoolSize = (0, 0)
    private var monitorTransfer: VTPixelTransferSession?
    private var monitorLastSchedule: CFTimeInterval = 0
    private var monitorJobPending = false
    /// 2.9.6: thumbnails picked by frame count (every k-th source frame), not by a 2 ms-tolerance clock, so a
    /// 59.94 source gives an even 29.97 / 5.99 instead of 33 / 50 ms steps. srcInterval = smoothed frame spacing.
    private var monitorFrameCount = 0
    private var monitorLastArrival: CFTimeInterval = 0
    private var monitorSrcInterval: Double = 1.0 / 30
    private var monitorGeneration: UInt64 = 0
    private var monitorConsumers = 0
    /// AVFoundation camera/capture NV12 IOSurfaces can turn black when resized by
    /// VTPixelTransferSession on some macOS/device combinations.  Those sources
    /// keep their native IOSurface for the operator tile and Metal scales it.
    var useNativeMonitorFrame = false

    // Frame-arrival history for the frame-rate label and the Statistics window (vMix "Video" column).
    private var arrivals = [CFTimeInterval](repeating: 0, count: 128)
    private var arrivalIndex = 0
    private var lateFrames = 0          // gaps longer than 1.5 frame periods (≈ vMix "Source Dropped")
    private var lastWidth = 0, lastHeight = 0
    private var latestPTSUs: Int64 = -1
    private var lastPTSStepUs: Int64 = 0
    private var lastStoredSequence: UInt64 = 0
    private var lastProgramSequence: UInt64 = 0
    private var lastProgramArrival: CFTimeInterval = 0
    private var repeatedProgramTicks: UInt64 = 0
    // Sample the age of the frame actually consumed by Program. Keep a rolling window so
    // a single old frame can be diagnosed without carrying a stale lifetime maximum forever.
    private var programFrameAgeTimes = [CFTimeInterval](repeating: 0, count: 256)
    private var programFrameAgesMs = [Double](repeating: 0, count: 256)
    private var programFrameAgeIndex = 0
    private var programFrameAgeCount = 0
    /// Sources rendered on demand (web pages, titles, images): they only produce a frame when something
    /// changes, and the mixer re-uses the last one every program frame — so, like vMix, their rate is the
    /// program rate rather than the (variable) update rate.
    var followsProgramRate = false
    /// Frame sync for this source (InputFrameSync); set before its first frame.
    var frameSync = InputFrameSync.enabled
    /// With `frameSync`: cameras and capture cards show every picture in order (InputFrameSync.back) instead of moving the pick time.
    var showsInOrder = false
    /// Declared rate of the source stream (0 = unknown → use the measured rate for the label).
    var nominalFPS: Double = 0
    /// Current program frame rate (set by the engine).
    static var programFPS: Double = 29.97

    func store(_ pb: CVPixelBuffer, ptsUs: Int64 = -1) {
        let now = CACurrentMediaTime()
        lock.lock()
        if !followsProgramRate, lastTime > 0, arrivalIndex >= 2 {
            let avg = averageInterval()
            if avg > 0, now - lastTime > avg * 1.5, now - lastTime < 1 { lateFrames += 1 }
        }
        if frameSync && !followsProgramRate { noteSyncFrameLocked(pb, at: now, previous: lastTime) }
        if avDelay > 0 && !followsProgramRate { noteDelayFrameLocked(pb, at: now, ptsUs: ptsUs) }
        noteRecentLocked(now: now)
        buffer = pb
        frames &+= 1
        lastStoredSequence &+= 1
        if ptsUs >= 0 {
            if latestPTSUs >= 0 { lastPTSStepUs = ptsUs - latestPTSUs }
            latestPTSUs = ptsUs
        }
        lastTime = now
        arrivals[arrivalIndex % arrivals.count] = now
        arrivalIndex += 1
        lastWidth = CVPixelBufferGetWidth(pb)
        lastHeight = CVPixelBufferGetHeight(pb)
        if picTrace { mc_pic_trace_write(4, ptsUs, Int64(now * 1e9), 0) }
        lock.unlock()
        scheduleMonitorProxy(pb)
        for m in currentMirrors() { m.store(pb, ptsUs: ptsUs) }
    }

    // MARK: Virtual inputs (vMix Virtual Input): the same decoded frame, no second decoder

    private let mirrorLock = FrameLock()
    private var mirrors: [ObjectIdentifier: WeakSlot] = [:]
    private struct WeakSlot { weak var slot: VideoSlot? }

    /// `slot` receives every frame stored here (the same CVPixelBuffer — no copy, no decode).
    func addMirror(_ slot: VideoSlot) {
        guard slot !== self else { return }
        mirrorLock.lock()
        mirrors[ObjectIdentifier(slot)] = WeakSlot(slot: slot)
        slot.setAVDelay(currentAVDelay)         // under the lock: a change right now must not be overwritten with the old value
        mirrorLock.unlock()
        slot.followsProgramRate = followsProgramRate
        slot.frameSync = frameSync
        slot.showsInOrder = showsInOrder
        slot.keepsRecent = keepsRecent
        slot.nominalFPS = nominalFPS
        if let pb = latest() { slot.store(pb) }
    }

    func removeMirror(_ slot: VideoSlot) {
        mirrorLock.lock()
        if mirrors.removeValue(forKey: ObjectIdentifier(slot)) != nil { slot.setAVDelay(0) }
        mirrorLock.unlock()
    }

    private func currentMirrors() -> [VideoSlot] {
        mirrorLock.lock(); defer { mirrorLock.unlock() }
        if mirrors.isEmpty { return [] }
        mirrors = mirrors.filter { $0.value.slot != nil }
        return mirrors.values.compactMap { $0.slot }
    }

    /// Called by the program render thread for inputs actually contributing to the on-air frame.
    /// This measures source-frame reuse and age at consumption, separately from decode arrival.
    func markProgramFrameUse() {
        let now = CACurrentMediaTime()
        lock.lock()
        onAirAt = now
        if lastStoredSequence > 0 {
            // 3.0.2: with the pictures held (lip sync, frame sync, a late tick) the one shown counts, not whether a newer one came in
            let held = (avDelay > 0 || frameSync || !recent.isEmpty) && !followsProgramRate && renderedArrival > 0
            if held ? renderedArrival == lastProgramArrival : lastProgramSequence == lastStoredSequence { repeatedProgramTicks &+= 1 }
            lastProgramSequence = lastStoredSequence
            lastProgramArrival = held ? renderedArrival : 0
            // Static/event-driven inputs (titles, graphics, browser pages) intentionally reuse
            // frames and have no meaningful frame age. Their update rate is reported separately.
            if !followsProgramRate {
                programFrameAgeTimes[programFrameAgeIndex] = now
                programFrameAgesMs[programFrameAgeIndex] = max(0, now - lastTime) * 1000
                programFrameAgeIndex = (programFrameAgeIndex + 1) % programFrameAgeTimes.count
                programFrameAgeCount = min(programFrameAgeCount + 1, programFrameAgeTimes.count)
            }
        }
        lock.unlock()
    }

    /// 480x270 monitor proxy at 6 fps; the full-resolution frame remains the source for the
    /// switcher and Program output. Scaling is done by VideoToolbox asynchronously. This is an
    /// operator-grid preview only, so spending half the conversion/Metal work is preferable to
    /// refreshing tiny thumbnails at a rate that is hard to distinguish visually.
    private func scheduleMonitorProxy(_ source: CVPixelBuffer) {
        let width = CVPixelBufferGetWidth(source), height = CVPixelBufferGetHeight(source)
        // Browser, title, still and generated graphic sources are BGRA and may carry alpha.
        // VTPixelTransferSession's BGRA downscale can return a black/empty proxy on some macOS
        // versions even though the full-resolution frame renders correctly in Preview/Program.
        // Keep that frame as the thumbnail source and let the monitor's Metal sampler scale it.
        // Decoded NV12 video still uses the inexpensive 480x270 proxy below.
        let format = CVPixelBufferGetPixelFormatType(source)
        guard !useNativeMonitorFrame, format != kCVPixelFormatType_32BGRA, width > 480 || height > 270 else {
            monitorLock.lock(); monitorGeneration &+= 1; monitorBuffer = source; monitorLock.unlock()
            return
        }
        let now = CACurrentMediaTime()
        monitorLock.lock()
        if monitorLastArrival > 0 {
            let d = min(0.2, max(1.0 / 240, now - monitorLastArrival))
            monitorSrcInterval += (d - monitorSrcInterval) * 0.05
        }
        monitorLastArrival = now
        monitorFrameCount &+= 1
        let tileFPS = Double(max(1, InputTileRate.fps))
        let k = max(1, Int((1.0 / monitorSrcInterval / tileFPS).rounded()))
        // every k-th frame; a frame long overdue (source slowed or stalled) goes at once
        let due = monitorFrameCount >= k || now - monitorLastSchedule >= 1.5 / tileFPS
        guard monitorConsumers > 0, !monitorJobPending, due else {
            monitorLock.unlock(); return
        }
        monitorFrameCount = 0
        monitorJobPending = true
        monitorLastSchedule = now
        let generation = monitorGeneration
        monitorLock.unlock()

        monitorQueue.async { [weak self] in
            guard let self else { return }
            let scale = min(480 / Double(width), 270 / Double(height))
            let outW = max(2, Int((Double(width) * scale / 2).rounded()) * 2)
            let outH = max(2, Int((Double(height) * scale / 2).rounded()) * 2)
            if self.monitorTransfer == nil {
                var session: VTPixelTransferSession?
                if VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &session) == noErr,
                   let session {
                    VTSessionSetProperty(session, key: kVTPixelTransferPropertyKey_RealTime, value: kCFBooleanTrue)
                    VTSessionSetProperty(session, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Normal)
                    self.monitorTransfer = session
                }
            }
            if self.monitorPool == nil || self.monitorPoolSize.0 != outW || self.monitorPoolSize.1 != outH {
                self.monitorPool = PixelBufferFactory.makePool(width: outW, height: outH, minimumCount: 3)
                self.monitorPoolSize = (outW, outH)
            }
            var result: CVPixelBuffer?
            if let session = self.monitorTransfer, let pool = self.monitorPool,
               let dst = PixelBufferFactory.makeBuffer(pool: pool),
               VTPixelTransferSessionTransferImage(session, from: source, to: dst) == noErr {
                CVBufferPropagateAttachments(source, dst)
                result = dst
            }
            self.monitorLock.lock()
            if self.monitorGeneration == generation, let result { self.monitorBuffer = result }
            self.monitorJobPending = false
            self.monitorLock.unlock()
        }
    }

    func monitorLatest() -> CVPixelBuffer? {
        monitorLock.lock()
        let proxy = monitorBuffer
        monitorLock.unlock()
        return proxy ?? latest()
    }

    /// Only generate scaled input-grid frames while a tile is actually visible in a window.
    /// Program and Preview use `latest()` and are not governed by this demand counter.
    func setMonitorDemand(_ active: Bool) {
        monitorLock.lock()
        if active {
            monitorConsumers += 1
            if monitorConsumers == 1 { monitorLastSchedule = 0 }
        } else {
            monitorConsumers = max(0, monitorConsumers - 1)
            if monitorConsumers == 0 {
                // 2.9.5: keep the last thumbnail (a scrolled-off tile of a paused file, a still or a stopped input
                // comes back with its picture at once, never black); a job still running is dropped
                monitorGeneration &+= 1
            }
        }
        monitorLock.unlock()
    }

    /// lock held
    private func averageInterval(window: CFTimeInterval = 2) -> Double {
        let n = min(arrivalIndex, arrivals.count)
        guard n >= 2 else { return 0 }
        let newest = arrivals[(arrivalIndex - 1) % arrivals.count]
        var oldest = newest
        var count = 0
        for k in 1..<n {
            let t = arrivals[(arrivalIndex - 1 - k) % arrivals.count]
            if newest - t > window { break }
            oldest = t
            count = k
        }
        return count > 0 ? (newest - oldest) / Double(count) : 0
    }

    struct Stats {
        var fps: Double            // measured over the last ~2 s, 0 = no live video
        var width: Int
        var height: Int
        var intervalsMs: [Double]  // newest last
        var maxGapMs: Double = 0   // maximum source-frame arrival interval in the rolling 2 s window
        var late: Int
        var updateFPS: Double = 0   // measured arrival rate (on-demand sources: how often it changed)
        var jitterMs: Double = 0    // std-dev of frame intervals over the last ~2 s (cadence evenness)
        var latestPTSUs: Int64 = -1
        var lastPTSStepMs: Double = 0
        var repeatedProgramTicks: UInt64 = 0
        var maxProgramFrameAgeMs: Double = 0
    }

    var stats: Stats {
        lock.lock()
        defer { lock.unlock() }
        let now = CACurrentMediaTime()
        let live = lastTime > 0 && now - lastTime < 2
        let avg = averageInterval()
        var iv: [Double] = []
        let n = min(arrivalIndex, arrivals.count)
        if n >= 2 {
            for k in stride(from: min(4, n - 1), through: 1, by: -1) {
                let a = arrivals[(arrivalIndex - 1 - k) % arrivals.count]
                let b = arrivals[(arrivalIndex - k) % arrivals.count]
                iv.append((b - a) * 1000)
            }
        }
        let measured = live && avg > 0 ? 1 / avg : 0
        var jitter = 0.0
        var maxGap = 0.0
        if live && n >= 4 {
            let newest = arrivals[(arrivalIndex - 1) % arrivals.count]
            var sum = 0.0, sum2 = 0.0, c = 0.0
            for k in 1..<n {
                let b = arrivals[(arrivalIndex - k) % arrivals.count]
                let a = arrivals[(arrivalIndex - 1 - k) % arrivals.count]
                if newest - a > 2 { break }
                let d = (b - a) * 1000
                sum += d; sum2 += d * d; c += 1
            }
            if c >= 3 { jitter = (max(0, sum2 / c - (sum / c) * (sum / c))).squareRoot() }
        }
        if live && n >= 2 {
            let newestArrival = arrivals[(arrivalIndex - 1) % arrivals.count]
            for offset in 0..<(n - 1) {
                let newer = arrivals[(arrivalIndex - 1 - offset) % arrivals.count]
                let older = arrivals[(arrivalIndex - 2 - offset) % arrivals.count]
                if newestArrival - older > 2 { break }
                maxGap = max(maxGap, (newer - older) * 1000)
            }
        }
        var maxProgramFrameAge = 0.0
        if !followsProgramRate {
            for offset in 0..<programFrameAgeCount {
                let index = (programFrameAgeIndex - 1 - offset + programFrameAgeTimes.count) % programFrameAgeTimes.count
                if now - programFrameAgeTimes[index] > 2 { break }
                maxProgramFrameAge = max(maxProgramFrameAge, programFrameAgesMs[index])
            }
        }
        if followsProgramRate && frames > 0 {
            return Stats(fps: VideoSlot.programFPS, width: lastWidth, height: lastHeight,
                         intervalsMs: iv, maxGapMs: maxGap, late: 0, updateFPS: measured, jitterMs: jitter,
                         latestPTSUs: latestPTSUs, lastPTSStepMs: Double(lastPTSStepUs) / 1000,
                         repeatedProgramTicks: repeatedProgramTicks, maxProgramFrameAgeMs: 0)
        }
        // a live stream that declares its rate: label it with that (vMix shows the source format),
        // unless delivery is clearly far off (then the measured rate is the useful truth)
        let shown = nominalFPS > 0 && measured > 0 && abs(measured - nominalFPS) / nominalFPS < 0.1 ? nominalFPS : measured
        return Stats(fps: shown, width: lastWidth, height: lastHeight,
                     intervalsMs: iv, maxGapMs: maxGap, late: lateFrames, updateFPS: measured, jitterMs: jitter,
                     latestPTSUs: latestPTSUs, lastPTSStepMs: Double(lastPTSStepUs) / 1000,
                     repeatedProgramTicks: repeatedProgramTicks, maxProgramFrameAgeMs: maxProgramFrameAge)
    }

    func resetStats() {
        lock.lock()
        lateFrames = 0
        sourceDrops = 0
        repeatedProgramTicks = 0
        arrivals = [CFTimeInterval](repeating: 0, count: arrivals.count)
        arrivalIndex = 0
        lastPTSStepUs = 0
        latestPTSUs = -1
        programFrameAgeTimes = [CFTimeInterval](repeating: 0, count: programFrameAgeTimes.count)
        programFrameAgesMs = [Double](repeating: 0, count: programFrameAgesMs.count)
        programFrameAgeIndex = 0
        programFrameAgeCount = 0
        lock.unlock()
    }

    private var sourceDrops = 0
    func countSourceDrop() {
        lock.lock()
        sourceDrops += 1
        lock.unlock()
    }
    var sourceDropped: Int {
        lock.lock()
        defer { lock.unlock() }
        return sourceDrops
    }

    /// "1080p59.94" style label, snapped to broadcast rates when close.
    /// `ntsc`: prefer 29.97/59.94-style rates when the measurement can't tell them apart from 30/60
    /// (they differ by only 0.1 %; arrival times jitter more than that).
    static func formatLabel(_ s: Stats, ntsc: Bool = true) -> String? {
        guard s.fps > 0.5, s.height > 0 else { return nil }
        let standard: [(Double, String)] = [(23.976, "23.976"), (24, "24"), (25, "25"), (29.97, "29.97"), (30, "30"),
                                            (48, "48"), (50, "50"), (59.94, "59.94"), (60, "60"), (100, "100"),
                                            (119.88, "119.88"), (120, "120")]
        var rate = String(format: "%.2f", s.fps)
        let close = standard.filter { abs($0.0 - s.fps) / $0.0 < 0.015 }
        if let exact = standard.first(where: { abs($0.0 - s.fps) < 0.0015 * $0.0 / 30 }) {
            rate = exact.1          // declared stream rate (exact) — no NTSC guessing
        } else if !close.isEmpty {
            let isNTSC: (Double) -> Bool = { $0 != $0.rounded() }   // 23.976, 29.97, 59.94, 119.88
            let family = close.filter { isNTSC($0.0) == ntsc }
            let pool = family.isEmpty ? close : family
            rate = pool.min(by: { abs($0.0 - s.fps) < abs($1.0 - s.fps) })!.1
        } else if s.fps < 10 {
            rate = String(format: "%.1f", s.fps)
        }
        return "\(s.height)p\(rate)"
    }

    /// Shown instead of the (frozen) last frame while the input has lost its signal.
    var substitute: CVPixelBuffer? {
        get { lock.lock(); defer { lock.unlock() }; return _substitute }
        set { lock.lock(); _substitute = newValue; lock.unlock() }
    }
    private var _substitute: CVPixelBuffer?

    func latest() -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        return _substitute ?? buffer
    }

    var frameCount: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return frames
    }

    /// Seconds since the last frame arrived (infinity if never).
    var age: CFTimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return lastTime == 0 ? .infinity : CACurrentMediaTime() - lastTime
    }

    var size: (Int, Int)? {
        guard let pb = latest() else { return nil }
        return (CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb))
    }

    func clear() {
        lock.lock()
        buffer = nil
        recent.removeAll()
        clearSyncLocked()
        clearDelayLocked()
        lock.unlock()
        for m in currentMirrors() { m.clear() }
        monitorLock.lock()
        monitorGeneration &+= 1
        monitorBuffer = nil
        monitorLock.unlock()
    }

    private var transfer: VTPixelTransferSession?

    /// Hardware-decoded frame (NV12 IOSurface from VideoToolbox) → pooled BGRA IOSurface, converted on the
    /// GPU by VTPixelTransferSession. No CPU copy, no CPU colour conversion. Called on the decoder thread.
    func ingest(pixelBuffer src: CVPixelBuffer, ptsUs: Int64 = -1) {
        let width = CVPixelBufferGetWidth(src), height = CVPixelBufferGetHeight(src)
        guard width > 0, height > 0 else { return }
        let fmt = CVPixelBufferGetPixelFormatType(src)
        // BGRA or NV12 IOSurfaces go straight to the GPU (the shaders read NV12 natively):
        // no per-frame conversion, however many inputs are open.
        if CVPixelBufferGetIOSurface(src) != nil &&
            (fmt == kCVPixelFormatType_32BGRA || fmt == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
             fmt == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
            if fmt != kCVPixelFormatType_32BGRA && CVBufferCopyAttachment(src, kCVImageBufferYCbCrMatrixKey, nil) == nil {
                CVBufferSetAttachment(src, kCVImageBufferYCbCrMatrixKey,
                                      height >= 720 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4,
                                      .shouldPropagate)
            }
            store(src, ptsUs: ptsUs)
            return
        }
        if transfer == nil {
            var t: VTPixelTransferSession?
            guard VTPixelTransferSessionCreate(allocator: kCFAllocatorDefault, pixelTransferSessionOut: &t) == noErr,
                  let t = t else { return }
            VTSessionSetProperty(t, key: kVTPixelTransferPropertyKey_RealTime, value: kCFBooleanTrue)
            transfer = t
        }
        if pool == nil || poolWidth != width || poolHeight != height {
            pool = PixelBufferFactory.makePool(width: width, height: height, minimumCount: 4)
            poolWidth = width
            poolHeight = height
        }
        // Streams often carry no colour tags: assume BT.709 for HD, BT.601 for SD (same rule as the CPU path).
        if CVBufferCopyAttachment(src, kCVImageBufferYCbCrMatrixKey, nil) == nil {
            CVBufferSetAttachment(src, kCVImageBufferYCbCrMatrixKey,
                                  height >= 720 ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4,
                                  .shouldPropagate)
        }
        guard let pool = pool, let t = transfer, let dst = PixelBufferFactory.makeBuffer(pool: pool) else { return }
        if VTPixelTransferSessionTransferImage(t, from: src, to: dst) == noErr {
            store(dst, ptsUs: ptsUs)
        }
    }

    deinit {
        if let t = transfer { VTPixelTransferSessionInvalidate(t) }
        if let t = monitorTransfer { VTPixelTransferSessionInvalidate(t) }
    }

    /// 2.9.6 NDI receive as UYVY (option): packed 4:2:2 from C memory → pooled bi-planar 4:2:2 IOSurface ('422v',
    /// 2 bytes/pixel instead of BGRA's 4). The shaders read it like NV12 (luma + CbCr planes, normalized
    /// sampling), so there is no extra GPU pass. Video range; BT.709 from 720 lines up, BT.601 below (NDI's rule).
    /// Called on the producer thread.
    func ingest(uyvy: UnsafePointer<UInt8>, width: Int, height: Int, stride: Int, ptsUs: Int64 = -1) {
        guard width > 1, height > 0, width % 2 == 0 else { return }
        if yuvPool == nil || yuvPoolWidth != width || yuvPoolHeight != height {
            yuvPool = PixelBufferFactory.makePool(width: width, height: height,
                                                  format: kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange)
            yuvPoolWidth = width
            yuvPoolHeight = height
        }
        guard let pool = yuvPool, let pb = PixelBufferFactory.makeBuffer(pool: pool) else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        if let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0), let c = CVPixelBufferGetBaseAddressOfPlane(pb, 1) {
            mc_uyvy_to_422bi(uyvy, Int32(stride),
                             y.assumingMemoryBound(to: UInt8.self), Int32(CVPixelBufferGetBytesPerRowOfPlane(pb, 0)),
                             c.assumingMemoryBound(to: UInt8.self), Int32(CVPixelBufferGetBytesPerRowOfPlane(pb, 1)),
                             Int32(width), Int32(height))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        let hd = height >= 720
        CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey,
                              hd ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey,
                              hd ? kCVImageBufferColorPrimaries_ITU_R_709_2 : kCVImageBufferColorPrimaries_SMPTE_C, .shouldPropagate)
        CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        store(pb, ptsUs: ptsUs)
    }

    /// Copies a BGRA frame from C memory into a pooled pixel buffer. Called on the producer thread.
    func ingest(bgra: UnsafePointer<UInt8>, width: Int, height: Int, stride: Int, ptsUs: Int64 = -1) {
        guard width > 0, height > 0 else { return }
        if pool == nil || poolWidth != width || poolHeight != height {
            pool = PixelBufferFactory.makePool(width: width, height: height)
            poolWidth = width
            poolHeight = height
        }
        guard let pool = pool, let pb = PixelBufferFactory.makeBuffer(pool: pool) else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        if let dst = CVPixelBufferGetBaseAddress(pb) {
            let dstStride = CVPixelBufferGetBytesPerRow(pb)
            let rowBytes = width * 4
            if dstStride == stride {
                memcpy(dst, bgra, stride * height)
            } else {
                for y in 0..<height {
                    memcpy(dst + y * dstStride, bgra + y * stride, rowBytes)
                }
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        store(pb, ptsUs: ptsUs)
    }
}

/// Thread-safe interleaved stereo float ring buffer (48 kHz).
final class AudioRing {
    private let lock = FrameLock()
    private var capacity: Int  // frames (grows with a long audio delay: ensureCapacity)
    private var data: UnsafeMutablePointer<Float>
    private var readPos = 0
    private var count = 0
    private var written: Int64 = 0
    private var readFrames: Int64 = 0
    private var shortReads: Int64 = 0
    private var minAvailableAtRead: Int?
    private var clearGeneration: UInt64 = 0
    /// Clock-drift resampler state for live sources (mixer thread only, see mc_audio_drift_read).
    private let drift: OpaquePointer
    /// Fill level the drift reader was last steered to (mixer thread only).
    var driftTarget = 0

    init(seconds: Double = 2.0) {
        capacity = Int(48000 * seconds)
        data = UnsafeMutablePointer<Float>.allocate(capacity: capacity * 2)
        data.initialize(repeating: 0, count: capacity * 2)
        guard let d = mc_audio_drift_create() else { fatalError("Could not allocate audio drift state") }
        drift = d
    }

    deinit {
        data.deallocate()
        mc_audio_drift_destroy(drift)
    }

    /// 2.8.10: room for a long audio delay (up to 6 s). Only grows; never called on the mixer or an audio I/O
    /// thread (the input's settings call it). The new buffer is allocated outside the lock; the queued
    /// sound is copied over under it (≤ a few hundred µs), so nothing already buffered is lost.
    func ensureCapacity(seconds: Double) {
        let want = Int(48000 * seconds)
        lock.lock(); let cur = capacity; lock.unlock()
        guard want > cur else { return }
        let p = UnsafeMutablePointer<Float>.allocate(capacity: want * 2)
        p.initialize(repeating: 0, count: want * 2)
        lock.lock()
        let old: UnsafeMutablePointer<Float>
        if want > capacity {
            let n = min(count, want)
            var r = readPos
            for i in 0..<n {
                p[i * 2] = data[r * 2]
                p[i * 2 + 1] = data[r * 2 + 1]
                r += 1
                if r == capacity { r = 0 }
            }
            old = data
            data = p
            capacity = want
            readPos = 0
            count = n
        } else {
            old = p
        }
        lock.unlock()
        old.deallocate()
    }

    var available: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    /// Snapshot used by the audio mixer to notice a pause/seek clear and re-prime safely.
    var mixSnapshot: (available: Int, generation: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        return (count, clearGeneration)
    }

    func write(_ src: UnsafePointer<Float>, frames: Int) {
        guard frames > 0 else { return }
        lock.lock()
        let now = CACurrentMediaTime()
        if lastWriteAt > 0 { maxWriteGapMs = max(maxWriteGapMs, (now - lastWriteAt) * 1000) }
        lastWriteAt = now
        var n = frames
        var s = src
        if n > capacity {
            s = s + (n - capacity) * 2
            n = capacity
        }
        if count + n > capacity {
            let over = count + n - capacity
            readPos = (readPos + over) % capacity
            count -= over
        }
        var w = (readPos + count) % capacity
        for i in 0..<n {
            data[w * 2] = s[i * 2]
            data[w * 2 + 1] = s[i * 2 + 1]
            w += 1
            if w == capacity { w = 0 }
        }
        count += n
        written += Int64(n)
        lock.unlock()
    }

    /// `diagnose: false` = a meter-only read of an off-air input: an empty ring there (paused clip,
    /// file without audio) is not an underrun and must not show up in Statistics.
    @discardableResult
    func read(into dst: UnsafeMutablePointer<Float>, frames: Int, diagnose: Bool = true) -> Int {
        lock.lock()
        if diagnose { minAvailableAtRead = min(minAvailableAtRead ?? count, count) }
        let n = min(frames, count)
        var r = readPos
        for i in 0..<n {
            dst[i * 2] = data[r * 2]
            dst[i * 2 + 1] = data[r * 2 + 1]
            r += 1
            if r == capacity { r = 0 }
        }
        readPos = r
        count -= n
        readFrames += Int64(n)
        if n < frames && diagnose { shortReads += 1 }
        lock.unlock()
        return n
    }

    /// Live-source read: produces `frames` frames at a slowly adapted rate so the queue stays near
    /// `target` frames despite the source clock drifting against the mixer. Returns frames produced;
    /// fewer than `frames` is a true underrun (the tail is faded out and zero-filled).
    /// Mixer thread only. The lock is held only for the copy, as in `read`.
    @discardableResult
    func readAdaptive(into dst: UnsafeMutablePointer<Float>, frames: Int, target: Int) -> Int {
        lock.lock()
        minAvailableAtRead = min(minAvailableAtRead ?? count, count)
        var consumed: Int32 = 0
        let got = Int(mc_audio_drift_read(drift, data, Int32(capacity), Int32(readPos), Int32(count),
                                          Int32(target), dst, Int32(frames), &consumed))
        let c = max(0, min(Int(consumed), count))
        readPos = (readPos + c) % capacity
        count -= c
        readFrames += Int64(c)
        if got < frames { shortReads += 1 }
        lock.unlock()
        return got
    }

    /// The next read's rate (input frames per output frame - 1) from the time stamps (LiveSoundSync). Mixer thread only.
    func steer(_ dev: Double) { mc_audio_drift_steer(drift, dev) }

    /// Forget the resampler phase and fill history (after a prime or skip). `keepRate` keeps the learned
    /// clock offset so a re-prime doesn't have to re-converge. Mixer thread only.
    func resetDrift(keepRate: Bool) {
        mc_audio_drift_reset(drift, keepRate ? 1 : 0)
    }

    func skip(frames: Int) {
        lock.lock()
        let n = min(frames, count)
        readPos = (readPos + n) % capacity
        count -= n
        lock.unlock()
    }

    func clear() {
        lock.lock()
        readPos = 0
        count = 0
        clearGeneration &+= 1
        hasDue = false
        stamped = false; leadNow = .infinity; leadBefore = .infinity
        lock.unlock()
    }

    /// 2.8.9 lip sync for file inputs: mc_input.c says when each chunk it releases is due (on_audio_due, right
    /// before the chunk). Host time the oldest queued sample is due, or nil without one. Decoder thread writes.
    private var dueAnchor: Double = 0
    private var dueIndex: Int64 = 0
    private var hasDue = false
    /// True once the source said anything about due times: it is a timed file (wait for a known one).
    private(set) var timed = false
    func noteDue(in seconds: Double?) {
        lock.lock()
        timed = true
        if let seconds {
            dueAnchor = CACurrentMediaTime() + seconds
            dueIndex = written
            hasDue = true
        } else {
            hasDue = false
        }
        lock.unlock()
    }
    var headPresentation: Double? {
        lock.lock(); defer { lock.unlock() }
        guard hasDue else { return nil }
        return dueAnchor + Double(written - Int64(count) - dueIndex) / 48000
    }

    /// LiveSoundSync: the source's time stamp of the next chunk, and how long before its picture it came (the least of the last 2-4 s).
    /// Decoder thread writes, mixer thread reads.
    private var stamp = 0.0, stampIndex: Int64 = 0, stamped = false
    private var leadNow = Double.infinity, leadBefore = Double.infinity, leadAt = 0.0, stampRun = 0
    func noteStamp(_ pts: Double, pictureOffset: Double?) {
        let now = CACurrentMediaTime()
        lock.lock(); defer { lock.unlock() }
        // new time stamps (the sender started again; a live reconnect does not empty the ring): what was learnt from the old ones is over
        if stamped, abs(pts - stamp - Double(written - stampIndex) / 48000) > 0.5 { leadNow = .infinity; leadBefore = .infinity; leadAt = now; stampRun &+= 1 }
        stamp = pts; stampIndex = written; stamped = true
        // the pictures' clock may still be the one from before: more than 1 s late means nothing. Early is real: a server's backlog at the start.
        guard let pictureOffset, pts - now + pictureOffset > -1 else { return }
        if now - leadAt > 2 { leadBefore = now - leadAt > 4 ? .infinity : leadNow; leadNow = .infinity; leadAt = now }
        leadNow = min(leadNow, pts - now + pictureOffset)
    }
    /// The source gives its sound time stamps.
    var hasStamps: Bool { lock.lock(); defer { lock.unlock() }; return stamped }
    /// Time stamp of the oldest sample here; `run` counts the times the stamps started anew.
    var headStamp: (at: Double, lead: Double?, run: Int)? {
        lock.lock(); defer { lock.unlock() }
        guard stamped else { return nil }
        let l = min(leadNow, leadBefore)
        return (stamp + Double(written - Int64(count) - stampIndex) / 48000, l.isFinite ? l : nil, stampRun)
    }

    /// 2.9.6: frames written since the ring was made (AudioUnderflow.Judge; mixer thread, every 0.5 s).
    var writtenFrames: Int64 { lock.lock(); defer { lock.unlock() }; return written }

    var diagnostics: (available: Int, written: Int64, read: Int64, shortReads: Int64, minReadAvailable: Int?) {
        lock.lock(); defer { lock.unlock() }
        return (count, written, readFrames, shortReads, minAvailableAtRead)
    }

    func resetDiagnostics() {
        lock.lock(); shortReads = 0; minAvailableAtRead = nil; lock.unlock()
    }

    /// Diagnostics: the longest time between two writes since the last call (how late a live source's sound
    /// arrived at worst), then reset. A gap longer than the live cushion (120 ms) drains it: an underflow.
    private var lastWriteAt: Double = 0
    private var maxWriteGapMs: Double = 0
    func takeMaxWriteGapMs() -> Double {
        lock.lock(); defer { lock.unlock() }
        let g = maxWriteGapMs
        maxWriteGapMs = 0
        return g
    }
}

/// 2.9.5 B-4 (off by default: defaults `audioOwnClock`): a clock of its own for the audio mix, so a stalled
/// video render (more than ~3 frames) no longer starves the DeckLink / NDI audio. A real-time thread wakes
/// every `blockFrames` at 48 kHz on absolute deadlines (no drift: block k is due at start + k × block) and calls
/// `body(frames)`. Late by more than `maxCatchUp` blocks (machine asleep, debugger) it resyncs instead of
/// bursting. No allocation, lock or Objective-C call per block in the loop itself.
final class AudioBlockClock {
    static let key = "audioOwnClock"
    /// Read once at launch (as the other engine switches): changing it needs a restart.
    static let enabled = UserDefaults.standard.bool(forKey: key)

    /// Pure scheduling (tested in tests/audioclock): which blocks are due at `now` (seconds since start).
    struct Schedule: Equatable {
        let blockSeconds: Double
        let maxCatchUp: Int
        private(set) var next: Int64 = 0        // index of the next block to produce
        private(set) var resyncs = 0
        init(blockFrames: Int, rate: Int = 48000, maxCatchUp: Int = 4) {
            blockSeconds = Double(blockFrames) / Double(rate)
            self.maxCatchUp = maxCatchUp
        }
        /// Blocks to run now (0…maxCatchUp); advances the schedule. A gap longer than `maxCatchUp` blocks
        /// skips the missed ones (counted in `resyncs`): the outputs' own cushions absorb the rest.
        mutating func due(at now: Double) -> Int {
            let reached = Int64((now / blockSeconds).rounded(.down)) + 1     // blocks whose start time passed
            var count = Int(max(0, reached - next))
            if count > maxCatchUp {
                resyncs += 1
                next = reached - Int64(maxCatchUp)
                count = maxCatchUp
            }
            next += Int64(count)
            return count
        }
        /// Seconds since start when the next block is due.
        var nextDeadline: Double { Double(next) * blockSeconds }
    }

    let blockFrames: Int
    private let body: (Int) -> Void
    private var thread: Thread?
    private let state = OSAllocatedUnfairLock(initialState: (running: false, generation: 0))

    init(blockFrames: Int = 480, body: @escaping (Int) -> Void) {
        self.blockFrames = max(16, blockFrames)
        self.body = body
    }

    var isRunning: Bool { state.withLock { $0.running } }

    func start() {
        let gen: Int? = state.withLock { s in
            guard !s.running else { return nil }
            s.running = true; s.generation += 1
            return s.generation
        }
        guard let gen else { return }
        let t = Thread { [self] in self.run(generation: gen) }
        t.name = "HongMix audio clock"
        t.qualityOfService = .userInteractive
        t.stackSize = 1 << 20
        thread = t
        t.start()
    }

    /// Stops and waits (up to 0.5 s) until the thread has left its current block, so no block runs after this.
    func stopAndWait() {
        let t = thread
        stop()
        var waited = 0
        while let t, !t.isFinished, waited < 250 { usleep(2000); waited += 1 }
    }

    /// Returns at once; the thread ends after its current block.
    func stop() {
        state.withLock { $0.running = false; $0.generation += 1 }
        thread = nil
    }

    private static let gate = OSAllocatedUnfairLock()

    private func run(generation: Int) {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        let ticksPerSecond = 1e9 * Double(tb.denom) / Double(tb.numer)
        Self.makeRealtime(periodSeconds: Double(blockFrames) / 48000, ticksPerSecond: ticksPerSecond)
        let start = mach_absolute_time()
        var schedule = Schedule(blockFrames: blockFrames)
        while state.withLock({ $0.running && $0.generation == generation }) {
            let now = Double(mach_absolute_time() - start) / ticksPerSecond
            let n = schedule.due(at: now)
            for _ in 0..<n {
                // One block at a time in the whole app, and never one from a clock already stopped: a clock that
                // outlived stopAndWait's 0.5 s finishes its block before a new clock's first (2.9.5 review).
                let ran = Self.gate.withLock { () -> Bool in
                    guard state.withLock({ $0.running && $0.generation == generation }) else { return false }
                    body(blockFrames)
                    return true
                }
                if !ran { break }
            }
            mach_wait_until(start + UInt64(schedule.nextDeadline * ticksPerSecond))
        }
    }

    /// Mach time-constraint policy (as CoreAudio's I/O threads): the scheduler runs it on time even when
    /// every core is busy with video. Falls back silently to the QoS above.
    private static func makeRealtime(periodSeconds: Double, ticksPerSecond: Double) {
        var policy = thread_time_constraint_policy_data_t(
            period: UInt32(periodSeconds * ticksPerSecond),
            computation: UInt32(periodSeconds * 0.25 * ticksPerSecond),
            constraint: UInt32(periodSeconds * 0.75 * ticksPerSecond),
            preemptible: 1)
        let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &policy) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_policy_set(pthread_mach_thread_np(pthread_self()), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count)
            }
        }
    }
}

/// SPSC queue dedicated to CoreAudio render callbacks. Unlike AudioRing (which allows
/// occasional UI/transport clears), this ring uses C11 atomics so the realtime reader never
/// waits on a mutex. Its lifecycle guarantees one mixer writer and one CoreAudio reader.
final class RealtimeAudioRing {
    private let handle: OpaquePointer

    init(seconds: Double = 3.0) {
        let frames = max(2, Int((48000 * seconds).rounded()))
        guard let ring = mc_audio_ring_create(Int32(frames)) else {
            fatalError("Could not allocate realtime audio ring")
        }
        handle = ring
    }

    deinit { mc_audio_ring_destroy(handle) }

    var available: Int { Int(mc_audio_ring_available(handle)) }

    @discardableResult
    func write(_ src: UnsafePointer<Float>, frames: Int) -> Int {
        Int(mc_audio_ring_write(handle, src, Int32(clamping: frames)))
    }

    @discardableResult
    func read(into dst: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        Int(mc_audio_ring_read(handle, dst, Int32(clamping: frames)))
    }

    @discardableResult
    func skip(frames: Int) -> Int {
        Int(mc_audio_ring_skip(handle, Int32(clamping: frames)))
    }

    func clear() { mc_audio_ring_clear(handle) }

    /// Consumer thread: read at a slowly adapted rate that keeps `target` frames queued (device clock drift).
    @discardableResult
    func readDrift(_ drift: OpaquePointer, into dst: UnsafeMutablePointer<Float>, frames: Int, target: Int) -> Int {
        Int(mc_audio_ring_read_drift(handle, drift, Int32(clamping: target), dst, Int32(clamping: frames)))
    }

    var diagnostics: (shortReads: UInt64, shortFrames: UInt64, primingSilenceFrames: UInt64, availableFrames: Int) {
        (mc_audio_ring_short_reads(handle), mc_audio_ring_short_frames(handle),
         mc_audio_ring_priming_silence_frames(handle), available)
    }

    func notePrimingSilence(frames: Int) {
        mc_audio_ring_note_priming_silence(handle, UInt64(max(0, frames)))
    }

    func resetDiagnostics() { mc_audio_ring_reset_diagnostics(handle) }
}


/// Pre-rendered slates for signal loss (made once, shared).
enum Slates {
    static let black: CVPixelBuffer? = make(width: 64, height: 36) { _, _, _ in }

    static let noSignal: CVPixelBuffer? = make(width: 1920, height: 1080) { ctx, w, h in
        // SMPTE-style bars + "NO SIGNAL"
        let bars: [(CGFloat, CGFloat, CGFloat)] = [(0.75, 0.75, 0.75), (0.75, 0.75, 0), (0, 0.75, 0.75), (0, 0.75, 0),
                                                   (0.75, 0, 0.75), (0.75, 0, 0), (0, 0, 0.75)]
        let bw = CGFloat(w) / CGFloat(bars.count)
        for (i, c) in bars.enumerated() {
            ctx.setFillColor(CGColor(red: c.0, green: c.1, blue: c.2, alpha: 1))
            TitleInk.paint { ctx.fill(CGRect(x: CGFloat(i) * bw, y: CGFloat(h) * 0.25, width: bw + 1, height: CGFloat(h) * 0.75)) }
        }
        ctx.setFillColor(CGColor(gray: 0.08, alpha: 1))
        TitleInk.paint { ctx.fill(CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h) * 0.25)) }
        let box = CGRect(x: CGFloat(w) * 0.25, y: CGFloat(h) * 0.42, width: CGFloat(w) * 0.5, height: CGFloat(h) * 0.16)
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.85))
        TitleInk.paint { ctx.fill(box) }
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, CGFloat(h) * 0.09, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "NO SIGNAL", attributes: attrs))
        let b = CTLineGetBoundsWithOptions(line, [])
        ctx.textPosition = CGPoint(x: box.midX - b.width / 2, y: box.midY - b.height / 2 - b.minY)
        TitleInk.line(line, ctx)
    }

    private static func make(width: Int, height: Int, draw: (CGContext, Int, Int) -> Void) -> CVPixelBuffer? {
        guard let pool = PixelBufferFactory.makePool(width: width, height: height, minimumCount: 1),
              let pb = PixelBufferFactory.makeBuffer(pool: pool) else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        memset(base, 0, CVPixelBufferGetBytesPerRow(pb) * height)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: base, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: info) else { return nil }
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        TitleInk.paint { ctx.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
        draw(ctx, width, height)
        return pb
    }
}

