import Foundation
import AVFoundation
import CoreImage
import MediaToolbox
import os

/// Plays a cue in the Video Cue inspector's preview (from the scrub position to the cue's end), without going on
/// air. The picture goes to the preview (same framing as the outputs); the sound is measured for the meter, gets
/// the cue's gain and is heard only with the headphones key on, on the mixer's Headphones device.
@MainActor final class CuePreviewPlayer: ObservableObject {
    @Published private(set) var playing = false
    @Published private(set) var time = 0.0
    @Published private(set) var image: CGImage?
    /// Heard on the Headphones device (on by default; off = silent, the meter still moves).
    @Published var listen = true { didSet { player?.isMuted = !listen } }

    private var player: AVPlayer?
    private var output: AVPlayerItemVideoOutput?
    private var timer: Timer?
    private var end = 0.0
    private let ci = CIContext(options: [.cacheIntermediates: false])
    fileprivate let tapState = TapState()

    /// Thread-safe values shared with the audio tap (its own thread).
    final class TapState: @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: (gain: Float(1), l: Float(0), r: Float(0)))
        var gain: Float {
            get { lock.withLock { $0.gain } }
            set { lock.withLock { $0.gain = newValue } }
        }
        var levels: (Float, Float) { lock.withLock { ($0.l, $0.r) } }
        func store(_ l: Float, _ r: Float) {
            lock.withLock { s in s.l = max(l, s.l * 0.8); s.r = max(r, s.r * 0.8) }
        }
        func decay() { lock.withLock { s in s.l *= 0.6; s.r *= 0.6 } }
    }

    var levels: (Float, Float) { tapState.levels }
    func setGain(_ g: Float) { tapState.gain = g }

    /// Plays `path` from `from` to `to` (0 = the file's end) on `deviceUID` ("" = the Mac's default output).
    func play(_ path: String, from: Double, to: Double, gain: Float, deviceUID: String) {
        stop()
        let item = AVPlayerItem(url: URL(fileURLWithPath: path))
        let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(out)
        output = out
        tapState.gain = gain
        let p = AVPlayer(playerItem: item)
        p.isMuted = !listen
        if !deviceUID.isEmpty { p.audioOutputDeviceUniqueID = deviceUID }
        player = p
        end = to
        Task { [weak self] in
            // the tap (gain + meter) needs the audio track, which loads asynchronously
            if let track = try? await item.asset.loadTracks(withMediaType: .audio).first, let tap = Self.makeTap(self?.tapState) {
                let params = AVMutableAudioMixInputParameters(track: track)
                params.audioTapProcessor = tap
                let mix = AVMutableAudioMix()
                mix.inputParameters = [params]
                item.audioMix = mix
            }
            await p.seek(to: CMTime(seconds: from, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            guard let self, self.player === p else { return }
            p.play()
            self.playing = true
            let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            RunLoop.main.add(t, forMode: .common)
            self.timer = t
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        player?.pause()
        player = nil
        output = nil
        playing = false
        tapState.decay(); tapState.decay(); tapState.decay()
    }

    private func tick() {
        guard let p = player else { return }
        time = p.currentTime().seconds
        if let out = output {
            let t = out.itemTime(forHostTime: CACurrentMediaTime())
            if out.hasNewPixelBuffer(forItemTime: t), let pb = out.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) {
                let img = CIImage(cvPixelBuffer: pb)
                image = ci.createCGImage(img, from: img.extent)
            }
        }
        let done = p.currentItem.map { $0.status == .readyToPlay && p.rate == 0 && $0.currentTime() >= $0.duration } ?? true
        if (end > 0 && time >= end) || done { stop() }
        if !playing { tapState.decay() }
    }

    // MARK: Audio tap: the cue's gain and the meter's peaks (runs on AVFoundation's audio thread)

    private static func makeTap(_ state: TapState?) -> MTAudioProcessingTap? {
        guard let state else { return nil }
        var cb = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(Unmanaged.passRetained(state).toOpaque()),
            init: { _, info, storage in storage.pointee = info },
            finalize: { tap in Unmanaged<TapState>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: nil, unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
                let st = Unmanaged<TapState>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                let g = st.gain
                var peaks: [Float] = [0, 0]
                let list = UnsafeMutableAudioBufferListPointer(buffers)
                // AVFoundation hands taps non-interleaved 32-bit float, one buffer per channel
                for (k, b) in list.enumerated() {
                    guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                    let n = Int(b.mDataByteSize) / MemoryLayout<Float>.size
                    var pk: Float = 0
                    for i in 0..<n { let v = d[i] * g; d[i] = v; pk = max(pk, abs(v)) }
                    peaks[min(k, 1)] = max(peaks[min(k, 1)], pk)
                }
                if list.count == 1 { peaks[1] = peaks[0] }
                st.store(peaks[0], peaks[1])
            })
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &cb, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr else {
            Unmanaged<TapState>.fromOpaque(cb.clientInfo!).release()
            return nil
        }
        return tap
    }
}
