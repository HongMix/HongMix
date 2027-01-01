import AVFoundation
import Foundation

// 3.0.8: a clip file (from the sub Mac) on a Replay deck; tests/replayextclip. Everything that touches the disk or decodes runs on a
// thread of its own: a shared folder that went away can hold that thread for minutes, never a deck, the render or the main thread.
// The deck says where it is (ask) and takes what is in memory (picture, sound). Places are the file's own pictures, 0 = IN.

final class ReplayClipFile: @unchecked Sendable {
    let path: String
    let clip: ReplayDeckClip            // as the list knows it; count and rate: `count`, `rate`
    private(set) var count: Int64 = 0, rate = 0.0, hasSound = false        // set before `open` answers
    static let soundRate = 48_000.0

    private struct Want: Equatable { var frame: Int64 = 0, back = false, runs = true, sound = true }
    private let lock = NSLock()         // a leaf
    private let bell = DispatchSemaphore(value: 0)
    private var want = Want(), over = false, bad = false, gone = false
    private var pics: [CVPixelBuffer] = [], from: Int64 = 0            // pictures `from`, from + 1, …; a picture the recording lost is the one before it
    private var pcm: [Float] = [], heardFrom: Int64 = 0                // stereo, from this sample on
    private var bytes = 0

    init(path: String, clip: ReplayDeckClip) { self.path = path; self.clip = clip }

    /// Pictures the deck moves on for one Program tick at 100 %. A rate that only differs by rounding is the same rate.
    static func step(clip: Double, program: Double) -> Double {
        let s = clip / max(1, program)
        for n in [1.0, 2, 4, 5] where abs(s * n - (s * n).rounded()) < 0.0005 * n && (s * n).rounded() > 0 { return (s * n).rounded() / n }
        return s
    }

    // MARK: The deck

    func picture(_ f: Int64) -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        return f >= from && f - from < pics.count ? pics[Int(f - from)] : nil
    }
    /// `n` samples from sample `s` on, silence behind the end; nil = not there yet.
    func sound(_ s: Int64, _ n: Int) -> [Float]? {
        let end = Int64((Double(count) / rate * Self.soundRate).rounded())
        let need = max(0, min(n, Int(clamping: end - s)))
        lock.lock(); defer { lock.unlock() }
        let at = Int(s - heardFrom) * 2
        guard need == 0 || (at >= 0 && at + need * 2 <= pcm.count) else { return nil }
        return (need > 0 ? Array(pcm[at..<(at + need * 2)]) : []) + [Float](repeating: 0, count: (n - need) * 2)
    }
    /// Where the deck is or wants to be. `sound`: it plays at normal speed or would, once it is started.
    func ask(_ f: Int64, back: Bool, runs: Bool, sound: Bool) {
        let w = Want(frame: min(max(0, count - 1), max(0, f)), back: back, runs: runs, sound: sound)
        lock.lock(); let new = w != want; want = w; lock.unlock()
        if new { bell.signal() }
    }
    /// The file can't be read now (it is tried again).
    var unreadable: Bool { lock.lock(); defer { lock.unlock() }; return bad }
    /// Set by the deck: its picture stands because the file does not give the next one.
    var lost: Bool {
        get { lock.lock(); defer { lock.unlock() }; return gone }
        set { lock.lock(); gone = newValue; lock.unlock() }
    }
    /// Off the deck: the thread lets go of everything.
    func stop() { lock.lock(); over = true; lock.unlock(); bell.signal() }

    // MARK: The file's thread

    /// `ready` (that thread): the first pictures and their sound are in memory, or it is no movie.
    func open(_ ready: @escaping (Bool) -> Void) {
        let t = Thread { [weak self, bell, path] in
            let disk = Disk(path)
            guard disk.open(), let track = disk.video, self?.opened(track, sound: disk.audio != nil) == true else { return ready(false) }
            var answer: ((Bool) -> Void)? = ready, wait = 0.0
            while let more = autoreleasepool(invoking: { self?.work(disk) }) {
                switch more {
                case .busy: wait = 0
                case .idle: wait = 0.25
                case .failed:
                    if let a = answer { a(false); return }
                    disk.close(); wait = 1
                case .over: return
                }
                if let a = answer, self?.started == true { a(true); answer = nil }
                if wait > 0, bell.wait(timeout: .now() + wait) == .success, more == .failed { usleep(200_000) }      // no storm of attempts
            }
        }
        t.name = "replay.clipfile"; t.qualityOfService = .userInitiated
        t.start()
    }

    private func opened(_ v: Disk.Video, sound: Bool) -> Bool {
        guard v.rate.isFinite, v.rate >= 1, v.rate <= 1000, v.seconds.isFinite, v.seconds > 0, v.seconds < 86_400 else { return false }
        rate = v.rate; count = max(1, Int64((v.seconds * v.rate).rounded())); hasSound = sound
        return true
    }
    private var started: Bool {
        lock.lock(); defer { lock.unlock() }
        return Int64(pics.count) >= min(count, 5) && (!hasSound || Double(pcm.count / 2) >= min(Double(count) / rate, 0.1) * Self.soundRate - 1)
    }

    private enum Work { case busy, idle, failed, over }
    /// One step: the picture the deck needs, then its sound, then the reserve.
    private func work(_ disk: Disk) -> Work {
        lock.lock()
        let w = want, lo = from, hi = from + Int64(pics.count), sFrom = heardFrom, sTo = heardFrom + Int64(pcm.count / 2), size = bytes, stopped = over
        if stopped { pics = []; pcm = [] }
        lock.unlock()
        if stopped { return .over }
        let most = size == 0 ? 12 : Int64(max(12, min(45, 240_000_000 / size)))        // pictures in memory
        let part = most / 3
        let behind = w.runs ? (w.back ? most - part - 6 : 4) : part, ahead = w.runs && w.back ? 4 : most - behind - 1

        let f = w.frame
        if f < lo || f >= hi {
            let goesOn = disk.pictures?.at == hi && f >= hi && f - hi < most
            if !goesOn {
                let start = w.back ? max(0, f - part + 1) : f
                lock.lock(); pics = []; from = start; lock.unlock()
                guard disk.seek(start, count) else { return failed() }
            }
            return next(disk)
        }
        let s = Int64(Double(f) / rate * Self.soundRate), sEnd = Int64(Double(count) / rate * Self.soundRate)
        func soundUpTo(_ seconds: Double) -> Work? {
            guard w.sound, hasSound else { return nil }
            var at = sTo            // the sound in memory has no holes: also what the deck jumped over is read
            if s < sFrom || s > sTo + 24_000 {
                lock.lock(); pcm = []; heardFrom = s; lock.unlock()
                at = s
                guard disk.seekSound(s) else { return failed() }
            } else if sTo >= min(sEnd, s + Int64(seconds * Self.soundRate)) { return nil }
            guard let x = disk.nextSound(at, end: sEnd) else { return failed() }
            lock.lock()
            pcm += x
            if s - heardFrom > 96_000 { let n = Int(s - heardFrom - 48_000); pcm.removeFirst(n * 2); heardFrom += Int64(n) }
            lock.unlock()
            return .busy
        }
        if let r = soundUpTo(0.4) { return r }
        // out of reach for now
        lock.lock()
        let old = min(pics.count - 1, max(0, Int(f - behind - (w.runs && !w.back ? 0 : part) - from)))
        if old > 0 { pics.removeFirst(old); from += Int64(old) }
        let far = Int(from + Int64(pics.count) - (f + ahead + 1))
        if far > 0, far < pics.count { pics.removeLast(far) }
        let a = from, b = from + Int64(pics.count)
        lock.unlock()
        func forward() -> Work? {
            guard b < min(count, f + ahead + 1) else { return nil }
            if disk.pictures?.at != b, !disk.seek(b, count) { return failed() }
            return next(disk)
        }
        func backward() -> Work? {
            guard !w.runs || w.back, a > max(0, f - behind) else { return nil }
            let start = max(0, a - part)
            guard let new = disk.part(start, a, stale: { [self] in lock.lock(); defer { lock.unlock() }; return over || want.frame > a + most || want.frame < start - part }) else { return failed() }
            guard !new.isEmpty else { return .busy }
            lock.lock(); if from == a { pics = new + pics; from = start }; bad = false; lock.unlock()
            return .busy
        }
        if let r = w.back ? backward() ?? forward() : forward() ?? backward() { return r }
        return soundUpTo(2) ?? .idle
    }
    private func next(_ disk: Disk) -> Work {
        guard let new = disk.pictures?.next() else { return failed() }
        if let p = new.last {
            lock.lock()
            pics += new; bad = false
            if bytes == 0 { bytes = max(1, CVPixelBufferGetWidth(p) * CVPixelBufferGetHeight(p) * 3 / 2) }
            lock.unlock()
        }
        return .busy
    }
    private func failed() -> Work { lock.lock(); bad = true; lock.unlock(); return .failed }

    /// The movie itself. Its thread only.
    private final class Disk {
        struct Video: @unchecked Sendable { var track: AVAssetTrack, start: Double, seconds: Double, rate: Double }
        private let path: String
        private var asset: AVURLAsset?
        private(set) var video: Video?, audio: AVAssetTrack?
        private(set) var pictures: Strip?
        private var soundReader: AVAssetReader?, soundOut: AVAssetReaderTrackOutput?
        init(_ path: String) { self.path = path }
        deinit { close() }
        func close() {
            pictures = nil
            soundReader?.cancelReading(); soundReader = nil; soundOut = nil
            asset = nil         // made anew: this one remembers that its file was gone
        }

        func open() -> Bool {
            if asset != nil { return video != nil }
            final class Box: @unchecked Sendable { var video: Video?, audio: AVAssetTrack? }
            let a = AVURLAsset(url: URL(fileURLWithPath: path)), box = Box(), done = DispatchSemaphore(value: 0)
            Task.detached {
                if let v = try? await a.loadTracks(withMediaType: .video).first,
                   let (range, nominal, least) = try? await v.load(.timeRange, .nominalFrameRate, .minFrameDuration) {
                    // a clip with a lost picture has a lower average
                    let fps = Double(nominal), top = least.isValid && least.seconds > 0 ? Double(least.timescale) / Double(least.value) : fps
                    box.video = Video(track: v, start: range.start.seconds, seconds: range.duration.seconds, rate: top >= fps && top < fps * 1.5 ? top : fps)
                }
                box.audio = try? await a.loadTracks(withMediaType: .audio).first
                done.signal()
            }
            done.wait()
            video = box.video; audio = box.audio
            if video != nil { asset = a }
            return video != nil
        }

        /// The forward run starts at picture `f`.
        func seek(_ f: Int64, _ count: Int64) -> Bool {
            pictures = nil
            guard open(), let asset, let video else { return false }
            pictures = Strip(asset, video, from: f, to: count)
            return true
        }
        /// Pictures a ..< b in one go; empty = given up, the deck is somewhere else.
        func part(_ a: Int64, _ b: Int64, stale: () -> Bool) -> [CVPixelBuffer]? {
            guard open(), let asset, let video else { return nil }
            let s = Strip(asset, video, from: a, to: b)
            var out: [CVPixelBuffer] = []
            while out.count < Int(b - a) {
                if stale() { return [] }
                guard let new = s.next() else { return nil }
                out += new
            }
            return out
        }

        func seekSound(_ s: Int64) -> Bool {
            soundReader?.cancelReading(); soundReader = nil; soundOut = nil
            guard open(), let asset, let audio, let video, let r = try? AVAssetReader(asset: asset) else { return false }
            r.timeRange = CMTimeRange(start: CMTime(seconds: video.start + Double(s) / soundRate, preferredTimescale: 48_000), end: .positiveInfinity)
            let o = AVAssetReaderTrackOutput(track: audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
            o.alwaysCopiesSampleData = false
            guard r.canAdd(o) else { return false }
            r.add(o)
            guard r.startReading() else { return false }
            soundReader = r; soundOut = o
            return true
        }
        /// The sound from sample `s` on, as much as comes at once; silence up to `end` where the track has none.
        func nextSound(_ s: Int64, end: Int64) -> [Float]? {
            if soundOut == nil, !seekSound(s) { return nil }
            guard let o = soundOut, let r = soundReader, let video else { return nil }
            while let b = o.copyNextSampleBuffer() {
                guard let data = CMSampleBufferGetDataBuffer(b) else { continue }
                let n = CMBlockBufferGetDataLength(data) / 8
                let at = Int64(((CMSampleBufferGetPresentationTimeStamp(b).seconds - video.start) * soundRate).rounded())
                guard n > 0, at + Int64(n) > s else { continue }
                var x = [Float](repeating: 0, count: n * 2)
                let ok = x.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: n * 8, destination: $0.baseAddress!) }
                guard ok == noErr else { return nil }
                if at < s { return Array(x[(Int(s - at) * 2)...]) }
                return [Float](repeating: 0, count: Int(max(0, min(at, end) - s)) * 2) + x
            }
            return r.status == .failed ? nil : [Float](repeating: 0, count: Int(max(1, end - s)) * 2)
        }
    }

    /// Decoded pictures from one place on, in order, one for every place up to `end`.
    private final class Strip {
        private let asset: AVURLAsset, video: Disk.Video, end: Int64
        private var reader: AVAssetReader?, out: AVAssetReaderTrackOutput?, last: CVPixelBuffer?, early: Int64 = 0
        private(set) var at: Int64
        init(_ asset: AVURLAsset, _ video: Disk.Video, from: Int64, to end: Int64) { self.asset = asset; self.video = video; at = from; self.end = end }
        deinit { reader?.cancelReading() }

        private func begin() -> Bool {
            reader?.cancelReading()
            guard let r = try? AVAssetReader(asset: asset) else { return false }
            // a quarter into the picture: whether the first sample keeps its own time or gets this one, it is picture `at`
            let start = video.start + (Double(max(0, at - early)) + 0.25) / video.rate
            r.timeRange = CMTimeRange(start: at - early <= 0 ? CMTime(seconds: video.start, preferredTimescale: 600_000) : CMTime(seconds: start, preferredTimescale: 600_000), end: .positiveInfinity)
            let o = AVAssetReaderTrackOutput(track: video.track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](), kCVPixelBufferMetalCompatibilityKey as String: true])
            o.alwaysCopiesSampleData = false
            guard r.canAdd(o) else { return false }
            r.add(o)
            guard r.startReading() else { return false }
            reader = r; out = o
            return true
        }
        private func earlier() -> [CVPixelBuffer]? { early = early * 4 + 30; return begin() ? [] : nil }
        /// The next picture (with copies of the one before it for places that were lost); empty = go on asking; nil = it can't be read.
        func next() -> [CVPixelBuffer]? {
            if at >= end { return nil }
            if reader == nil, !begin() { return nil }
            guard let r = reader, let o = out else { return nil }
            guard let s = o.copyNextSampleBuffer() else {
                if r.status == .failed { return nil }
                if let last { let n = Int(end - at); at = end; return [CVPixelBuffer](repeating: last, count: n) }
                guard at - early > 0 else { return nil }        // lost pictures up to the end: the one before them is further back
                return earlier()
            }
            guard let pb = CMSampleBufferGetImageBuffer(s) else { return [] }
            let f = Int64(((CMSampleBufferGetPresentationTimeStamp(s).seconds - video.start) * video.rate).rounded(.toNearestOrAwayFromZero))
            if f > at, last == nil, at - early > 0 { return earlier() }
            defer { last = pb }
            if f < at { return [] }
            let lost = Int(min(f, end) - at)
            let new = [CVPixelBuffer](repeating: last ?? pb, count: lost) + (f < end ? [pb] : [])
            at += Int64(new.count)
            return new
        }
    }
}
