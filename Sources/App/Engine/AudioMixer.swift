import Foundation
import os
import AVFoundation
import QuartzCore
import CoreAudio
import AudioToolbox
import Combine
import Accelerate

struct AudioOutputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let channels: Int
}

struct AudioOutputRoute: Codable, Equatable {
    var enabled = false
    var deviceUID = ""       // empty = system default
    var firstChannel = 0      // zero based; stereo pair firstChannel + 1/2
}

struct AudioOutputRingStats {
    var name: String
    var shortReads: UInt64
    var shortFrames: UInt64
    var primingSilenceFrames: UInt64
    var availableFrames: Int
}

enum CoreAudioOutputs {
    static func devices() -> [AudioOutputDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                     mScope: kAudioDevicePropertyScopeOutput,
                                                     mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr, streamSize > 0,
                  let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return AudioOutputDevice(id: id, uid: uid, name: name, channels: outputChannels(id))
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: CFString? = nil
        var size = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value as String?
    }

    private static func outputChannels(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: kAudioDevicePropertyScopeOutput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr else { return 2 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 2 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return max(1, list.reduce(0) { $0 + Int($1.mNumberChannels) })
    }
}

/// Settings of one bus (index 0 = Master, 1…7 = A…G).
struct BusSettings: Codable, Equatable {
    var volume: Float = 1          // fader 0...1 (gain = volume²)
    var muted = false
    var sendToMaster = false       // aux buses only
    var solo = false               // aux buses only (headphones)
    var enabled = false            // aux buses: shown in the mixer (vMix: buses appear once enabled/used)
    var name = ""                  // own label, e.g. "IEM drums" ("" = "Bus A"); the letter stays visible
    var color = ""                 // #RRGGBB label colour ("" = the bus's default colour)
    /// Plugins on the bus (gate, EQ, compressor; the input-only settings in AudioFX are not used here)
    var fx = AudioFX()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        volume = c.value(.volume, Float(1))
        muted = c.value(.muted, false)
        sendToMaster = c.value(.sendToMaster, false)
        solo = c.value(.solo, false)
        enabled = c.value(.enabled, false)
        name = c.value(.name, "")
        color = c.value(.color, "")
        fx = c.value(.fx, AudioFX())
    }

    /// Label colours to choose from (name key, hex). Buses A–G default to these in order.
    static let palette: [(String, String)] = [("파랑", "#3B82F6"), ("초록", "#22C55E"), ("주황", "#F97316"), ("보라", "#A855F7"),
                                              ("분홍", "#EC4899"), ("청록", "#14B8A6"), ("노랑", "#EAB308"), ("빨강", "#EF4444")]
    /// The bus's colour (index 1…7 = A…G).
    func colorHex(_ index: Int) -> String {
        !color.isEmpty ? color : Self.palette[max(0, index - 1) % Self.palette.count].1
    }
    /// "IEM drums", or "Bus A" when it has no name of its own.
    func title(_ index: Int) -> String {
        let n = name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? (index == 0 ? "Master" : "Bus " + AudioBus.all[index]) : n
    }
}

/// Auto ducking (global): while any 'trigger' input is above the threshold, 'ducked' inputs drop by `amountDB`.
struct DuckSettings: Codable, Equatable {
    var enabled = true
    var amountDB: Float = -15        // how far ducked inputs go down
    var thresholdDB: Float = -38     // trigger level (post-fader peak, dBFS)
    var attackMs: Float = 60
    var holdMs: Float = 400
    var releaseMs: Float = 900

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DuckSettings()
        enabled = c.value(.enabled, d.enabled)
        amountDB = c.value(.amountDB, d.amountDB)
        thresholdDB = c.value(.thresholdDB, d.thresholdDB)
        attackMs = c.value(.attackMs, d.attackMs)
        holdMs = c.value(.holdMs, d.holdMs)
        releaseMs = c.value(.releaseMs, d.releaseMs)
    }
}

/// Per-tick audio mixer: pulls each input's ring buffer, applies trim / balance / fader / audio-follow-video,
/// routes to Master and buses A–G, keeps peak meters, ISO feeds for MultiCorder and the headphone mix.
final class AudioMixer: ObservableObject {
    static let rate = 48000
    static let busCount = 8
    /// Screen-capture, HDMI and aggregate CoreAudio devices can request 32768+ frames in one render
    /// callback. The old 8192 cap filled only the beginning and left the rest silent.
    private static let maxOutputCallbackFrames = 131072
    private let maxFrames = 48000
    private var busBufs: [UnsafeMutablePointer<Float>] = []
    private let tmpBuf: UnsafeMutablePointer<Float>
    private let soloBuf: UnsafeMutablePointer<Float>
    /// Plugin state per bus (Master + A–G), render thread only
    private let busDSP = (0..<AudioMixer.busCount).map { _ in let s = InputDSPState(); s.allowsDenoise = false; return s }
    /// Detailed EQ window: which bus's sound its spectrum shows (EQSpectrumTap.watched).
    func busTapID(_ b: Int) -> Int { busDSP[max(0, min(AudioMixer.busCount - 1, b))].tapID }
    /// Audio Unit plugins per bus (0 = Master).
    let busAU = (0..<AudioMixer.busCount).map { _ in AUChainBox() }
    private var isoBufs: [UUID: UnsafeMutablePointer<Float>] = [:]   // render thread
    /// Master without one input (the return to a remote studio, so it does not hear itself). Render thread.
    private var minusBufs: [UUID: UnsafeMutablePointer<Float>] = [:]
    private var minusMeters: [UUID: (Float, Float)] = [:]   // lock
    /// Per minus: aux buses its excluded inputs feed (those buses stay out of it, and 2 s after, even when sent to Master). Render thread.
    private var minusBuses: [UUID: ReturnBuses] = [:]
    private var minusPeakScratch: [UUID: (Float, Float)] = [:]   // render thread, reused every tick
    /// 2.8.10: frames still to fade in after a lip-sync correction (render thread; reserved, so no allocation
    /// on insert; an entry is removed when its fade ends).
    private var syncFadeIn: [UUID: Int] = Dictionary(minimumCapacity: 64)
    /// 2.8.10: 5 ms linear fade out before / in after a file lip-sync jump (it stepped from full level: a click).
    static let syncRampFrames = 240

    /// Linear fade on interleaved stereo frames: frame `i` of `buf` gets ((offset + i + 1) / total), or its
    /// complement when `out` (so a fade out ends at exactly 0 and a fade in reaches exactly 1).
    static func syncRamp(_ buf: UnsafeMutablePointer<Float>, frames: Int, offset: Int, total: Int, out: Bool) {
        guard frames > 0, total > 0 else { return }
        let t = Float(total)
        for i in 0..<frames {
            let x = Float(offset + i + 1) / t
            let g = out ? 1 - x : x
            buf[i * 2] *= g
            buf[i * 2 + 1] *= g
        }
    }
    /// File lip sync: the sample mixed now is the one due this much later (measured, see 2.8.9 notes).
    static let fileSyncOffset = 0.0
    /// Render thread: when this tick started picking input frames (set before `mix`), and the tick length.
    /// 2.9.5: under a lock, because with `audioOwnClock` the mix reads it on the audio clock thread.
    private let videoPick = OSAllocatedUnfairLock(initialState: (time: CFTimeInterval(0), tick: 0.0))
    func setVideoPick(_ t: CFTimeInterval, tickSeconds: Double) { videoPick.withLock { $0 = (t, tickSeconds) } }

    /// 2.8.9 lip sync: how much earlier (> 0) or later (< 0) than its picture a file's next sample would play,
    /// or nil when this tick cannot tell (no due time yet, or the picture did not change this tick).
    private func fileSyncError(_ input: InputSource, _ ring: AudioRing, frames n: Int, delay: Int, now: CFTimeInterval,
                               ownClock: Bool = false, first: Bool = false) -> Double? {
        guard let due = ring.headPresentation else { return nil }
        var ref = now
        var shown = input.video.arrivalOfRendered
        if now - shown >= 0.25 { shown = input.video.lastArrival }      // not drawn lately (off air)
        // `first`: nothing is known yet (off air). One picture alone is up to half a tick off the average of a 24 or 25 fps clip; half a tick
        // before the tick is right on average for every clip, so the sound starts there and need not be put right later, perhaps on air.
        if !first, shown > 0 && now - shown < 0.25 {
            let pick = videoPick.withLock { $0 }
            /// The picture that was new on an earlier tick already. It says nothing, but one that came less than 2 ms before its tick got
            /// through the limits below on the next tick too, a whole tick off: a 23.976 clip on 59.94 then looked half a tick off for its
            /// whole length, was put back and forth off air, and a cut to it began with a hole of one or two blocks.
            let last = input.mixSyncPicture, held = last.shown == shown && last.pick != pick.time
            // own clock: a picture newer than the pick belongs to the next pick, which is about to be noted
            if last.shown != shown, !ownClock || pick.time >= shown { input.mixSyncPicture = (shown, pick.time) }
            if held { return nil }
            if ownClock {
                // 2.9.5 audioOwnClock: this block is mixed `now`, not when the render picked. The picture on air
                // now is the one picked at `pick.time` (due `shown`), held since: the sample due with it is
                // `shown` plus the time since the pick. Judged only while that pick showed a new frame.
                guard pick.time - shown < pick.tick + 0.002 else { return nil }
                ref = shown + max(0, now - pick.time)
            } else {
                // the picture is moving: judge only on a tick that shows a new frame (a held one says nothing)
                guard pick.time - shown < Double(n) / 48000 + 0.002 else { return nil }
                ref = shown
            }
        } else {
            // its picture has been standing (cued on the first one, a still in the file), or its first one is still to come. The next one comes half way between two
            // ticks (mc_input.c), so that is where the sound belongs. Judged against now it started half a tick off and was put
            // right 0.4 s later, with a hole (every clip started from its cue). Up to half a Program frame off is left as it is.
            let pick = videoPick.withLock { $0 }
            if now - pick.time < 0.25 { ref = (ownClock ? now : pick.time) - pick.tick / 2 }
        }
        return due - (ref + Self.fileSyncOffset - Double(delay) / 48000)
    }
    /// What a network stream's sound does in this block (LiveSoundSync). `.old`: no time stamps or no pictures: the fixed cushion.
    private func stampedSound(_ input: InputSource, _ ring: AudioRing, frames n: Int, available: Int, delay: Int, quick: Bool, now: CFTimeInterval,
                              ownClock: Bool, onAir: Bool) -> LiveSoundSync.Act {
        guard let head = ring.headStamp else { return .old }
        let pick = videoPick.withLock { $0 }
        let on = input.video.pictureOnAir(at: ownClock ? now : VideoSlot.renderTickAt, tick: pick.tick)
        return input.liveSync.block(now: now, frames: n, available: available, head: head.at, lead: head.lead, picture: on?.stamp, clock: on?.offset ?? 0,
                                    delay: Double(delay) / 48000, least: quick ? LiveSoundSync.quickLeast : LiveSoundSync.least,
                                    most: on?.most ?? LiveSoundSync.most, pictures: input.video.lastArrival > 0, run: head.run, primed: input.mixPrimed, onAir: onAir)
    }
    static let liveInputCushion = 5760 // 120 ms for capture/HDMI/aggregate clock jitter (also the Test Signal lead)
    private let fileInputCushion = 2400 // 50 ms; file audio feeder schedules 100 ms ahead
    /// 2.9.2: Chromium (Web Browser input) hands over steady 10 ms packets and shows its picture at once, so the
    /// 120 ms capture cushion only made page sound late (measured: ~140 ms behind the same clip as a file input)
    static let browserInputCushion = 2400
    private let maxLatency = 14400   // files: cap excess source latency at 300 ms; trim back to the cushion
    private let liveSkipExcess = 24000   // live: hard-skip only beyond 500 ms over target (gross error, not drift)
    private let liveRetargetStep = 2400  // live: delay changes > 50 ms re-prime / trim instead of slow resampling

    private let lock = NSLock()
    private var meters: [UUID: (Float, Float)] = [:]
    // Per input, last tick: bit 0 = reaching Master now, bit 1 = on air via Follow (lock).
    private var audioFlags: [UUID: UInt8] = [:]
    private var flagsScratch: [UUID: UInt8] = [:]    // render thread
    // Reuse this render-thread scratch map instead of allocating a fresh dictionary every video tick.
    private var meterScratch: [UUID: (Float, Float)] = [:]
    private var busMeters = [(Float, Float)](repeating: (0, 0), count: AudioMixer.busCount)
    private var buses = [BusSettings](repeating: BusSettings(), count: AudioMixer.busCount)
    private var lastBusGain = [Float](repeating: 1, count: AudioMixer.busCount)
    private var lastBusSend = [Float](repeating: 0, count: AudioMixer.busCount)     // send to Master in the last block
    private let sends = AudioSends(maxFrames: 48000)     // inputs onto the buses, and the end of removed ones
    private var headphonesGain: Float = 1
    private var duck = DuckSettings()
    // ducking state (render thread)
    private var duckGain: Float = 1
    private var triggerPeakPrev: Float = 0
    private var duckHoldLeft: Float = 0
    /// Current ducking gain reduction in dB (0 = not ducking), for the UI.
    private(set) var duckReductionDB: Float = 0

    let monitorRing = RealtimeAudioRing(seconds: 3)
    // diagnostics (render thread): seconds spent in the last mix call
    var diagDSP: Double = 0, diagFrames = 0
    var diagIn: Double = 0, diagBus: Double = 0, diagLockWait: Double = 0
    /// Headphone monitor requested and not given up on (it may be waiting for its device to return).
    private(set) var monitoring = false
    private var monitorDeviceUID = ""      // outputQueue
    private var monitorFirstChannel = 0    // outputQueue
    private(set) var monitorError: String?
    private let routeRings = (0..<8).map { _ in RealtimeAudioRing(seconds: 3) }
    /// Video Call return feed (what the guests hear): -1 = off, 0…busCount-1 = that bus, busCount = mix-minus
    /// (inputs on master except the Video Call inputs, at the master fader). Under `lock`.
    private var returnMode = -1
    let returnRing = RealtimeAudioRing(seconds: 2)
    private let minusBuf = UnsafeMutablePointer<Float>.allocate(capacity: 48000 * 2)   // maxFrames stereo
    func setReturnAudio(_ mode: Int) { lock.lock(); returnMode = mode; lock.unlock() }
    /// Phone intercom: a copy of Master or a bus for phones that listen to the program sound, and of the one the director
    /// speaks through. -1 = off. Only read, nothing comes back.
    private var intercomBus = -1, intercomTalkBus = -1          // lock
    let intercomRing = RealtimeAudioRing(seconds: 1), intercomTalkRing = RealtimeAudioRing(seconds: 1)
    func setIntercomAudio(bus: Int) { lock.lock(); intercomBus = min(bus, AudioMixer.busCount - 1); lock.unlock() }
    func setIntercomTalk(bus: Int) { lock.lock(); intercomTalkBus = min(bus, AudioMixer.busCount - 1); lock.unlock() }
    private var routeActive = [Bool](repeating: false, count: 8)   // lock; render thread writes these rings
    /// 2.9.6 options (AudioUnderflow: concealment on by default since 248, adaptive buffer off; LiveLipSync):
    /// under `lock`, read once per mix.
    private var concealOn = true
    private var adaptiveJitterOn = false
    private var lipSyncNetworkOn = true
    private var lipSyncCaptureOn: UInt8 = 0      // LiveLipSync.captureKinds
    private var soundStampsOn = LiveSoundSync.enabled
    private var devicesFadeOn = false, delayStripOn = false
    private(set) var delayFollowsStrip = false      // the same, for the mixing thread after the mix (SwitcherEngine.delayFeed)
    private var soloTails = FeedTails(), isoTails = FeedTails(), lastBusSolo = [Float](repeating: 0, count: 8), lastAnySolo: Float = 0      // mixing thread
    private var deviceFade = DeviceFade(), returnBuses = ReturnBuses()      // mixing thread
    /// Mixing thread, after the mix: how far each bus is faded to black (DeviceFade).
    func setBlack(_ gain: (Int) -> Float) { deviceFade.set(gain) }
    private var defaultsObserver: NSObjectProtocol?
    private struct MixOptions: Equatable {
        var conceal, jitter, lipNetwork, stamps, devicesFade, delayStrip: Bool
        var lipCapture: UInt8
        static func read() -> MixOptions {
            MixOptions(conceal: AudioUnderflow.concealEnabled,
                       jitter: UserDefaults.standard.bool(forKey: AudioUnderflow.jitterKey),
                       lipNetwork: LiveLipSync.networkEnabled, stamps: LiveSoundSync.enabled,
                       devicesFade: UserDefaults.standard.bool(forKey: DeviceFade.key),
                       delayStrip: UserDefaults.standard.bool(forKey: SwitcherEngine.delayFollowsStripKey), lipCapture: LiveLipSync.captureKinds)
        }
    }
    /// Main thread / any thread: picks up Settings › Engine changes (UserDefaults), no restart needed.
    func refreshUnderflowOptions() {
        let o = MixOptions.read()
        seenUnderflowOptions = o
        lock.lock()
        concealOn = o.conceal; adaptiveJitterOn = o.jitter
        lipSyncNetworkOn = o.lipNetwork; lipSyncCaptureOn = o.lipCapture; soundStampsOn = o.stamps; devicesFadeOn = o.devicesFade; delayStripOn = o.delayStrip
        lock.unlock()
    }

    /// 2.9.6: UserDefaults.didChangeNotification comes on whatever thread wrote any key (a render, network or
    /// audio queue may write defaults). Hop to main first, and take the mixer lock only when one of the
    /// mixer's option keys really changed.
    private var seenUnderflowOptions: MixOptions?     // main (and init)
    private var underflowRefreshQueued = false          // main
    private func defaultsChanged() {
        guard !underflowRefreshQueued else { return }
        underflowRefreshQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.underflowRefreshQueued = false
            if let seen = self.seenUnderflowOptions, seen == MixOptions.read() { return }
            self.refreshUnderflowOptions()
        }
    }

    // Output devices (8 bus routes + headphone monitor). AVAudioEngine stops for good on a device
    // unplug or sample-rate change, so every engine is supervised: configuration-change notifications
    // and CoreAudio device-list changes rebuild it, and outputs whose device is gone wait (with a
    // visible status) and come back by themselves. All engine work runs on `outputQueue`.
    private final class OutputSlot {
        let name: String
        let ring: RealtimeAudioRing
        var route = AudioOutputRoute()   // device + channel pair to play on
        var wanted = false               // user has this output on
        var engine: AVAudioEngine?
        var observer: NSObjectProtocol?
        var generation = 0               // bumps on every stop; stale notifications are ignored
        var debounce = 0
        var waiting = false              // wanted but not running; retried on device changes / poll
        var status: String?
        var lastError: String?           // reason of the last failed start
        init(name: String, ring: RealtimeAudioRing) { self.name = name; self.ring = ring }
    }
    private static let monitorSlot = 8
    private static let slotNames = ["Master", "Bus A", "Bus B", "Bus C", "Bus D", "Bus E", "Bus F", "Bus G", "Headphones"]
    private let outputQueue = DispatchQueue(label: "HongMix.AudioOutputs", qos: .userInitiated)
    private let slots: [OutputSlot]
    private var slotWanted = [Bool](repeating: false, count: 9)          // lock (UI snapshot)
    private var slotStatus = [String?](repeating: nil, count: 9)         // lock (UI snapshot)
    private var deviceListener: AudioObjectPropertyListenerBlock?        // outputQueue
    private var deviceDebounce = 0                                       // outputQueue
    private var retryTimer: DispatchSourceTimer?                         // outputQueue
    /// Outputs that stopped and are waiting to recover ("Bus A: …"), empty when all are fine. Main thread.
    @Published private(set) var outputStatus = ""

    /// Snapshot of the final realtime rings feeding CoreAudio devices, distinct from each
    /// input's PCM buffer and from the software mixer underflow counters. Outputs waiting for their
    /// device are listed too, with the reason after the name.
    var outputRingStats: [AudioOutputRingStats] {
        var rows: [AudioOutputRingStats] = []
        lock.lock(); let wanted = slotWanted; let status = slotStatus; lock.unlock()
        for i in [AudioMixer.monitorSlot] + Array(0..<8) where wanted[i] {
            var name = AudioMixer.slotNames[i]
            if let s = status[i] { name += " — " + s }
            rows.append(Self.outputStats(name: name, ring: slots[i].ring))
        }
        return rows
    }

    func resetOutputDiagnostics() {
        monitorRing.resetDiagnostics()
        routeRings.forEach { $0.resetDiagnostics() }
    }

    private static func outputStats(name: String, ring: RealtimeAudioRing) -> AudioOutputRingStats {
        let d = ring.diagnostics
        return AudioOutputRingStats(name: name, shortReads: d.shortReads, shortFrames: d.shortFrames,
                                    primingSilenceFrames: d.primingSilenceFrames, availableFrames: d.availableFrames)
    }

    init() {
        for _ in 0..<AudioMixer.busCount {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames * 2)
            p.initialize(repeating: 0, count: maxFrames * 2)
            busBufs.append(p)
        }
        tmpBuf = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames * 2)
        soloBuf = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames * 2)
        var outs: [OutputSlot] = []
        for i in 0..<8 { outs.append(OutputSlot(name: AudioMixer.slotNames[i], ring: routeRings[i])) }
        outs.append(OutputSlot(name: AudioMixer.slotNames[AudioMixer.monitorSlot], ring: monitorRing))
        slots = outs
        refreshUnderflowOptions()
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) {
            [weak self] _ in
            if Thread.isMainThread { self?.defaultsChanged() }
            else { DispatchQueue.main.async { self?.defaultsChanged() } }
        }
    }

    deinit {
        if let o = defaultsObserver { NotificationCenter.default.removeObserver(o) }
        // No outputQueue.sync here: the last reference may be dropped on that queue.
        retryTimer?.cancel()
        if let block = deviceListener {
            var address = Self.devicesAddress
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, outputQueue, block)
        }
        for slot in slots {
            if let o = slot.observer { NotificationCenter.default.removeObserver(o) }
            slot.engine?.stop()
        }
        busBufs.forEach { $0.deallocate() }
        isoBufs.values.forEach { $0.deallocate() }
        minusBufs.values.forEach { $0.deallocate() }
        tmpBuf.deallocate()
        soloBuf.deallocate()
    }

    // MARK: Settings (any thread)

    func setBus(_ index: Int, _ s: BusSettings) {
        guard (0..<AudioMixer.busCount).contains(index) else { return }
        lock.lock()
        buses[index] = s
        lock.unlock()
        let box = busAU[index], slots = s.fx.au
        if Thread.isMainThread { AUHost.shared.sync(box, slots) } else { DispatchQueue.main.async { AUHost.shared.sync(box, slots) } }
    }

    func setDucking(_ d: DuckSettings) {
        lock.lock()
        duck = d
        lock.unlock()
    }

    func setHeadphones(volume: Float) {
        lock.lock()
        headphonesGain = volume * volume
        lock.unlock()
    }

    func setMonitoringDevice(uid: String, firstChannel: Int = 0) {
        outputQueue.sync {
            guard uid != monitorDeviceUID || firstChannel != monitorFirstChannel else { return }
            monitorDeviceUID = uid
            monitorFirstChannel = firstChannel
            let slot = slots[Self.monitorSlot]
            slot.route = AudioOutputRoute(enabled: true, deviceUID: uid, firstChannel: firstChannel)
            if slot.wanted { startSlot(Self.monitorSlot) }
            publishOutputStatus()
        }
    }

    func setOutputRoutes(_ routes: [AudioOutputRoute]) {
        outputQueue.sync {
            for bus in 0..<8 {
                let slot = slots[bus]
                if bus < routes.count && routes[bus].enabled {
                    // This runs for every route edit (including the headphone row); leave an
                    // unchanged, running route alone — a restart is an audible gap.
                    if slot.wanted && slot.route == routes[bus] && slot.engine?.isRunning == true { continue }
                    slot.wanted = true
                    slot.route = routes[bus]
                    startSlot(bus)
                } else if slot.wanted || slot.engine != nil {
                    slot.wanted = false
                    stopSlot(bus)
                    slot.waiting = false
                    slot.status = nil
                }
            }
            publishOutputStatus()
        }
    }

    /// Input reached the Master bus in the last mix tick.
    func reachesMaster(_ id: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return (audioFlags[id] ?? 0) & 1 != 0
    }

    func meter(for id: UUID) -> (Float, Float) {
        lock.lock()
        defer { lock.unlock() }
        return meters[id] ?? (0, 0)
    }

    /// Level of "Master without that input" (Remote Studio send meter).
    func minusMeter(_ id: UUID) -> (Float, Float) {
        lock.lock()
        defer { lock.unlock() }
        return minusMeters[id] ?? (0, 0)
    }

    func busMeter(_ index: Int) -> (Float, Float) {
        lock.lock()
        defer { lock.unlock() }
        return (0..<AudioMixer.busCount).contains(index) ? busMeters[index] : (0, 0)
    }

    var master: (Float, Float) { busMeter(0) }

    // MARK: Mix (render thread)

    /// 2.9.5 B-4: true while an AudioBlockClock (not the render loop) ticks the mix. Off by default.
    private let ownClockState = OSAllocatedUnfairLock(initialState: false)
    var ownClockActive: Bool { ownClockState.withLock { $0 } }
    func setOwnClockActive(_ on: Bool) { ownClockState.withLock { $0 = on } }

    /// Mixes `frames` samples into all buses. `weights` = program contribution per input for audio-follow-video.
    /// Returns the number of frames produced; read buses with `bus(_:)` and ISO feeds with `iso(_:)`.
    /// `minus`: key = mix-minus id (its main excluded input), value = a second input excluded too (or the key itself).
    /// 2.9.5 B-4 (`audioOwnClock`): `fromOwnClock` = called by the AudioBlockClock thread. While that clock is
    /// active (setOwnClockActive), a call from the render loop mixes nothing and returns 0, so the mix can never
    /// be ticked twice (two threads draining the input rings) even if both still call it.
    @discardableResult
    func mix(inputs: [InputSource], weights: [UUID: Float], me2: (bus: Int, weights: [UUID: Float])? = nil,
             frames requested: Int, isoIDs: Set<UUID>, minus: [UUID: UUID] = [:],
             fromOwnClock: Bool = false) -> Int {
        if ownClockActive != fromOwnClock {
            // render loop while the own clock runs: nothing (no double tick). Own clock while it is off
            // (a block in flight as it stops): nothing either.
            return 0
        }
        let mixNow = CACurrentMediaTime()
        let n = min(requested, maxFrames)
        diagDSP = 0
        let tm0 = CACurrentMediaTime()
        AUChainBox.beginTick(blockSeconds: Double(n) / AUHost.sampleRate)
        for b in busBufs { b.initialize(repeating: 0, count: n * 2) }
        soloBuf.initialize(repeating: 0, count: n * 2)
        lock.lock()
        let retMode = returnMode, intercom = intercomBus, intercomTalk = intercomTalkBus
        if retMode == AudioMixer.busCount { minusBuf.initialize(repeating: 0, count: n * 2) }   // Remote Guests only
        let busSet = buses
        let hpGain = headphonesGain
        let dk = duck
        let activeRoutes = routeActive
        let conceal = concealOn
        let adaptiveJitter = adaptiveJitterOn
        let lipNetwork = lipSyncNetworkOn, lipCapture = lipSyncCaptureOn, soundStamps = soundStampsOn, devicesFade = devicesFadeOn
        delayFollowsStrip = delayStripOn
        lock.unlock()
        // 2.9.6 lip sync: the adaptive buffer may hold sound back by one output frame at most (248: live lip sync delays
        // the picture by the same extra, but the cap stays: it also bounds the added latency)
        let jitterCap = adaptiveJitter ? AudioUnderflow.frameCap(tickSeconds: videoPick.withLock { $0.tick }) : 0
        // auto ducking: decide from the trigger inputs' level of the previous tick (≈10–20 ms behind)
        let dt = Float(n) / Float(AudioMixer.rate) * 1000
        if dk.enabled {
            let thr = powf(10, dk.thresholdDB / 20)
            if triggerPeakPrev > thr { duckHoldLeft = dk.holdMs }
            else { duckHoldLeft = max(0, duckHoldLeft - dt) }
            let floor = powf(10, min(0, dk.amountDB) / 20)
            let want: Float = duckHoldLeft > 0 ? floor : 1
            let tc = want < duckGain ? max(1, dk.attackMs) : max(1, dk.releaseMs)
            duckGain += (want - duckGain) * min(1, dt / tc * 2.5)
        } else {
            duckGain = 1
        }
        duckReductionDB = duckGain < 0.999 ? 20 * log10f(max(duckGain, 1e-4)) : 0
        var triggerPeak: Float = 0
        var anySolo = busSet.dropFirst().contains { $0.solo }
        meterScratch.removeAll(keepingCapacity: true)
        flagsScratch.removeAll(keepingCapacity: true)

        // drop ISO buffers no longer needed
        for (id, p) in isoBufs where !isoIDs.contains(id) {
            p.deallocate()
            isoBufs.removeValue(forKey: id)
        }
        for (id, p) in minusBufs where minus[id] == nil {
            p.deallocate()
            minusBufs.removeValue(forKey: id)
            minusBuses.removeValue(forKey: id)
        }
        for id in minus.keys {
            let p = minusBufs[id] ?? UnsafeMutablePointer<Float>.allocate(capacity: maxFrames * 2)
            minusBufs[id] = p
            p.initialize(repeating: 0, count: n * 2)
            minusBuses[id, default: ReturnBuses()].begin(frames: n)
        }

        sends.begin()
        returnBuses.begin(frames: n); soloTails.begin(); isoTails.begin()
        for input in inputs {
            sends.saw(input.id, &input.sends)
            let ring = input.audio
            let params = input.audioParams
            if !minus.isEmpty {   // aux buses an excluded input is routed to (whether or not it sounds this tick: no flapping)
                for (id, also) in minus where id == input.id || also == input.id { minusBuses[id]?.guest(on: (params.busMask | (input.sends.continues(sends.block) ? input.sends.mask : 0)) & 0xFE) }
            }
            if input.kind == .videoCall { returnBuses.guest(on: params.busMask | (input.sends.continues(sends.block) ? input.sends.mask : 0)) }
            // A file input being cued for a transition must be allowed to fill its PCM
            // ring before it becomes audible. Keep the queued samples instead of draining
            // them into zero-gain preview blocks.
            let w1 = weights[input.id] ?? 0, w2 = me2?.weights[input.id] ?? 0
            let hold = input.audioMixHold
            var held = hold != nil
            if let hold, input.steady.needsNoHold(sends.block, generation: ring.mixSnapshot.generation) {
                input.releaseAudioMixHold(hold)      // runs already: the cut that waits for it goes on
                held = false
            }
            if held && params.followsVideo && w1 <= 0 && w2 <= 0 {
                meterScratch[input.id] = (0, 0)
                if let iso = isoBufs[input.id] { iso.initialize(repeating: 0, count: n * 2) }
                input.auChain.skipBlock()      // Audio Units fade back in from dry
                continue
            }
            if params.solo { anySolo = true }
            // Live sources run on their own clock and are read through the drift-compensating
            // resampler; transport-driven inputs (files, replay) keep the plain read.
            let live = Self.isLiveClocked(input.kind)
            // 2.9.6: judge earlier underflows (source sent no audio / ring starved); a lock only every 0.5 s
            let us = input.underflow
            if us.judge.wantsWritten(at: mixNow), let v = us.judge.update(at: mixNow, written: ring.writtenFrames) {
                input.recordUnderflowVerdict(silent: v.silent, starved: v.starved)
                us.jitter.judged(silent: v.silent, starved: v.starved)
            }
            // 2.9.6 adaptive jitter buffer (option, off): NDI and network streams only
            // network streams: sound by its time stamps (LiveSoundSync); "Shortest delay" of one input needs them too
            let byStamps = input.kind == .stream && LivePictureClock.enabled && (params.quick || (soundStamps && lipNetwork)) && ring.hasStamps
            let adaptiveHere = adaptiveJitter && live && !byStamps && (input.kind == .ndi || input.kind == .stream)
            if !adaptiveHere && us.jitter.extra > 0 { us.jitter.reset() }   // option turned off: back to the plain target
            // When audio follows video and this source is fully off-air, skip the
            // per-sample DSP. Keep the first block after a live fade in the normal path so the
            // gain ramp reaches zero cleanly; ISO recording and transition pre-roll also
            // retain their existing full processing paths.
            let offAir = params.followsVideo && w1 <= 0 && w2 <= 0
                && input.sends.silent
                && !isoIDs.contains(input.id) && !held
            if offAir && !live {
                input.mixSyncWait.cancel()
                if syncFadeIn[input.id] != nil { syncFadeIn.removeValue(forKey: input.id) }
                // Off air: no DSP, but still show the input level (dimmed in the UI) so the operator
                // can see the source has sound before taking it.
                // 2.8.9: a playing file is kept in step here too (silently), so a cut to it is in sync at once
                if input.kind == .media {
                    let g = ring.mixSnapshot.generation
                    if input.mixBufferGeneration != g {      // paused, moved or restarted off air: judged anew
                        input.mixBufferGeneration = g
                        input.mixPrimed = false
                        input.mixSyncOff = 0; input.mixSyncAvg = nil
                    }
                }
                var late = 0          // frames of this block the sound stands still
                if input.kind == .media,
                   let e = fileSyncError(input, ring, frames: n, delay: AudioFX.clampedDelayMs(params.fx.delayMs, file: true) * 48, now: mixNow, ownClock: fromOwnClock, first: input.mixSyncAvg == nil) {
                    // smoothed: a raw error jitters by up to a tick when the clip and program rates differ
                    let avg = input.mixSyncAvg.map { $0 + 0.06 * (e - $0) } ?? e
                    input.mixSyncAvg = avg
                    if abs(avg) > max(0.005, Double(n) / 96000) || abs(e) > 0.25 {
                        let c = abs(e) > 0.25 ? e : avg, k = Int((abs(c) * 48000).rounded())
                        // Moved by what it is off, and the estimate with it. It stood still for a whole block, and was then judged on the next
                        // picture alone: at 24 fps every other one says half a tick more, so it was put back and forth from then on, never counted
                        // as running, and most cuts to it began with a hole.
                        input.mixSyncAvg = abs(e) <= 0.25 && (c < 0 || k < n) ? 0 : nil
                        if c < 0 { ring.skip(frames: k) }
                        else if k < n { late = k }
                        else if k > n, k < 2 * n { late = k - n }      // the rest of the wait is one whole block: ends on the sample, not up to half a block off
                        else {
                            meterScratch[input.id] = (0, 0)
                            flagsScratch[input.id] = 0
                            input.auChain.skipBlock()
                            continue
                        }
                    }
                }
                let generation = ring.mixSnapshot.generation
                let got = ring.read(into: tmpBuf, frames: n - late, diagnose: false)
                input.steady.read(got + late, of: n, block: sends.block, generation: generation)
                if got > 0 {
                    let pk = peaks(tmpBuf, got)
                    let g = params.gain
                    meterScratch[input.id] = (pk.0 * g, pk.1 * g)
                } else {
                    meterScratch[input.id] = (0, 0)
                }
                flagsScratch[input.id] = 0
                input.auChain.skipBlock()      // Audio Units fade back in from dry
                continue
            }
            // mc_input.c releases file audio 100 ms ahead of its media PTS. A 120 ms
            // priming requirement exceeds that lookahead and can make file inputs starve.
            // Use 50 ms for files while preserving the larger live-device safety margin.
            // Video Cue: its ring gets exactly one block right before each mix, so no cushion (no added delay)
            // 3.0.2: Replay hands over each frame's sound with its picture, plus a small reserve (ReplayEngine.sound):
            // the 120 ms capture cushion it got before put replay and Simple Delay sound ~130 ms behind the picture
            let cushion = input.kind == .media || input.kind == .telestrator ? fileInputCushion : input.kind == .videoCue || (input.kind == .replay && !ReplayEngine.qcTimerOnly) ? 0
                : input.kind == .browser ? Self.browserInputCushion : Self.liveInputCushion
            let sourceBuffer = ring.mixSnapshot
            if input.mixBufferGeneration != sourceBuffer.generation {
                // Pause, seek, or source reset cleared the PCM ring. Discard the stale
                // primed state so playback waits for fresh audio instead of emitting
                // repeated short reads while the decoder refills the buffer.
                input.mixBufferGeneration = sourceBuffer.generation
                input.mixPrimed = false
                input.mixSyncOff = 0; input.mixSyncAvg = nil
                input.liveSync.restarted()
                input.mixSyncWait.cancel()
                input.mixFresh = !live             // the drift reader fades a live source in
                if syncFadeIn[input.id] != nil { syncFadeIn.removeValue(forKey: input.id) }
                // A reset source may come back on a different clock: relearn the rate.
                if live { ring.resetDrift(keepRate: false) }
            }
            var avail = sourceBuffer.available
            // audio delay = extra buffering. 2.8.10: a file may also go negative (sound ahead of picture): mc_input
            // then releases its audio up to 1 s early and the lip-sync target below moves by the same amount.
            let signedDelay = AudioFX.clampedDelayMs(params.fx.delayMs, file: input.kind == .media) * 48
            let delay = max(0, signedDelay)
            if adaptiveHere && input.mixPrimed {
                // shrinking slowly through the drift resampler: the settled target moves with it, so the delay
                // re-align below still reacts only to the operator's own delay (lip-sync compensation in step)
                let taken = us.jitter.tick(at: mixNow, frames: n) + us.jitter.clamp(to: jitterCap)
                if taken > 0 { input.mixSettledTarget -= taken }
            } else if adaptiveHere {
                _ = us.jitter.clamp(to: jitterCap)
            }
            let fillTarget = cushion + delay + (adaptiveHere ? us.jitter.extra : 0)
            var stampAct = LiveSoundSync.Act.old
            // 2.9.6 (248) live lip sync: the picture waits as long as the sound does in this ring (the cushion and
            // the adaptive extra; not the operator's own audio delay). Only for a source that has sent sound.
            if live {
                let on = LiveLipSync.applies(to: input.kind, network: lipNetwork, capture: lipCapture)
                if ring.writtenFrames > 0 { input.mixHeardSound = true }
                var want = on && input.mixHeardSound ? fillTarget - delay : 0
                if byStamps, input.mixHeardSound {
                    stampAct = stampedSound(input, ring, frames: n, available: avail, delay: delay, quick: params.quick, now: mixNow, ownClock: fromOwnClock, onAir: !offAir)
                    // the pictures' clock runs only while they are held: also with the lip sync switched off
                    if stampAct != .old || want == 0 { want = Int(input.liveSync.hold * 48000) }
                }
                // 3.0.2 (3.0.8 also OMT): a network stream, NDI or OMT source without any sound had no pictures in reserve: when they arrived right at the render
                // tick, up to every third one was shown twice and the next one skipped. Two frames in reserve, from its first
                // picture on: after 3 s, as at first, the picture stood for two frames, perhaps on air.
                if on, !input.mixHeardSound, input.kind == .stream || input.kind == .ndi || input.kind == .omt, LivePictureClock.enabled {
                    if input.video.lastArrival > 0 { want = 2 * n }
                }
                if want != input.mixVideoDelayFrames {
                    input.mixVideoDelayFrames = want
                    // a virtual input has no sound: its pictures wait as long as its original's (VideoSlot mirrors)
                    if !(input is VirtualInput) { input.video.setAVDelay(Double(want) / 48000) }
                }
            }
            if us.jitter.extra / 48 != us.publishedExtraMs {
                us.publishedExtraMs = us.jitter.extra / 48
                input.publishJitterExtra(ms: us.publishedExtraMs)
            }
            // 2.8.10: an on-air re-align plays this block faded out, then skips `syncSkip` frames (1) or
            // re-primes (2) after it; the next sound fades in. Samples per tick stay n, so timing is unchanged.
            var syncAction = 0
            var syncSkip = 0
            var rate: Double?              // the resampler's, from the time stamps (nil: it holds the fill)
            if stampAct != .old {
                input.mixSettledTarget = fillTarget; ring.driftTarget = fillTarget
                switch stampAct {
                case .play(let r): rate = r
                case .skip(let k):
                    rate = 0
                    if input.mixPrimed { syncAction = 1; syncSkip = k } else { ring.skip(frames: k); avail = ring.available }
                default: if input.mixPrimed { syncAction = 2; rate = 0 }
                }
            } else if live {
                // The resampler corrects only ±0.5 %, far too slow for a delay-knob change:
                // re-prime to build up extra delay, drop the excess when it shrinks.
                // 2.8.10: done through the faded re-align below (5 ms out, 5 ms in), not as a hard jump (a click).
                let settled = input.mixSettledTarget
                ring.driftTarget = fillTarget
                if input.mixPrimed && abs(fillTarget - settled) > liveRetargetStep {
                    if fillTarget > settled {
                        syncAction = 2
                    } else if avail > n + fillTarget {
                        syncAction = 1
                        syncSkip = avail - n - fillTarget
                        input.mixSettledTarget = fillTarget
                    }
                }
            }
            // 2.8.9 lip sync: a file's sound starts on the sample due with the picture it is mixed with (before,
            // whatever the ring held when it primed: up to a frame early or late), and is put back only after
            // a lasting error of more than half a frame (one frame picked early or late must not cost a gap).
            var fileSync = false
            if input.kind == .media, ring.timed {
                fileSync = true
                let err = fileSyncError(input, ring, frames: n, delay: signedDelay, now: mixNow, ownClock: fromOwnClock)
                var wait = false
                if !input.mixPrimed, let avg = input.mixSyncAvg, SteadySource.inStep(avg, frames: n),
                   input.steady.needsNoHold(sends.block, generation: sourceBuffer.generation) {
                    // runs already and was kept in step off air: goes on, as on every later cut. The wait below started it
                    // a block or two after its picture (a clip at another rate has no new picture on every tick).
                    input.mixPrimed = true
                    input.mixSettledTarget = fillTarget
                    input.recordMixPrime()
                } else if !input.mixPrimed {
                    let put = input.mixSyncWait.block(n)
                    if put == .wait { wait = true }
                    else if case .skip(let k) = put { ring.skip(frames: min(avail, k)); avail = ring.available }
                    else if let e = err {
                        if e < -0.002 {
                            ring.skip(frames: min(avail, Int((-e * 48000).rounded())))
                            avail = ring.available
                        } else if e > 0.002 { wait = true }
                    } else if ring.headPresentation != nil || avail < n + fillTarget + 4800 {
                        wait = true             // the next tick with a new frame (or a known due time) decides
                    }                           // else: sound without timestamps keeps coming: old rule
                } else if let raw = err {
                    // judged on the smoothed error (~0.6 s): a clip at another rate than the program swings the
                    // raw one across a whole tick, which is not drift
                    let avg = input.mixSyncAvg.map { $0 + 0.06 * (raw - $0) } ?? raw
                    input.mixSyncAvg = avg
                    let e = abs(raw) > 0.25 ? raw : avg
                    if abs(raw) > 0.25 { input.mixSyncOff = 12 }      // gross (held while cued): at once
                    else { input.mixSyncOff = abs(avg) > max(0.005, Double(n) / 96000) ? input.mixSyncOff + 1 : 0 }
                    if input.mixSyncOff >= 12 {
                        input.mixSyncOff = 0; input.mixSyncAvg = nil
                        if !offAir {      // rare (a re-align is heard): say why, for the skip counter
                            let name = input.nameSnapshot
                            AppLog.info(String(format: "Audio re-align %@: %@ %.1f ms (raw %.1f, avg %.1f ms)", name,
                                               e < 0 ? "skip" : "wait", abs(e) * 1000, raw * 1000, avg * 1000))
                        }
                        // the error is relative to now: reading this block first moves the head and the
                        // picture on by the same n frames, so the same skip / wait applies after it
                        if e < 0 {
                            syncAction = 1
                            syncSkip = Int((-e * 48000).rounded())
                        } else {
                            syncAction = 2
                            if abs(raw) <= 0.25 { input.mixSyncWait.start(Int((e * 48000).rounded())) }      // gross: judged anew every block
                        }
                    }
                }
                if wait {
                    meterScratch[input.id] = (0, 0)
                    if let iso = isoBufs[input.id] { iso.initialize(repeating: 0, count: n * 2) }
                    if offAir { flagsScratch[input.id] = 0 }
                    continue
                }
            }
            // 2.9.6 concealment (option): a live source re-priming after an underflow keeps sounding the
            // fading echo of its last sound until that has died away (40 ms), instead of a hard silence
            var concealOnly = false
            if !input.mixPrimed {
                if stampAct == .old ? avail >= n + fillTarget || (fileSync && avail >= n) : stampAct != .wait {
                    input.mixPrimed = true
                    input.mixSettledTarget = fillTarget
                    input.mixSyncOff = 0; input.mixSyncAvg = nil
                    input.recordMixPrime()
                    // the ring filled while the time stamps were waited for: 0.4 s too much would take the resampler over a minute
                    if byStamps, stampAct == .old, avail > n + fillTarget { ring.skip(frames: avail - n - fillTarget); avail = ring.available }
                    if live { ring.resetDrift(keepRate: true) }
                } else if conceal && us.concealed > 0 && us.concealed < AudioUnderflow.concealMax {
                    concealOnly = true
                } else {
                    meterScratch[input.id] = (0, 0)
                    if let iso = isoBufs[input.id] { iso.initialize(repeating: 0, count: n * 2) }
                    if offAir { flagsScratch[input.id] = 0 }
                    continue
                }
            }
            let got: Int
            if concealOnly {
                AudioUnderflow.conceal(into: tmpBuf, frames: n, state: us)
                got = n
            } else if live {
                // Last-resort safety net only (source burst / stall recovery): normal drift never
                // gets here because the resampler holds the fill at `fillTarget`.
                // 2.9.5: through the faded re-align below (this block fades out, the excess is skipped after
                // it, the next block fades in), not a hard skip before the read (a click on air).
                if syncAction == 0 && rate == nil && avail > n + fillTarget + liveSkipExcess {
                    syncAction = 1
                    syncSkip = avail - n - fillTarget
                }
                if let rate { ring.steer(rate) }
                got = ring.readAdaptive(into: tmpBuf, frames: n, target: fillTarget)
            } else {
                // 2.8.10: not for a timed file in lip sync: it trimmed to the cushion and the sync then jumped
                // back (a second jump); the sync already corrects a gross error (> 0.25 s) at once
                // 2.9.5: faded like the live safety net (skip after this block, which fades out)
                if syncAction == 0 && avail > n + maxLatency + delay && !(fileSync && ring.headPresentation != nil) {
                    syncAction = 1
                    syncSkip = avail - n - cushion - delay
                }
                got = ring.read(into: tmpBuf, frames: n)
                input.steady.read(got, of: n, block: sends.block, generation: sourceBuffer.generation)
            }
            Self.dropNonFinite(tmpBuf, got * 2)
            if conceal && got == n && !concealOnly { AudioUnderflow.remember(tmpBuf, frames: n, into: us) }
            // 2.9.5: a file that runs dry mid-block stepped from full level to silence (and back when it
            // resumed): fade the last sound out and the next sound in. Live sources: the drift reader does it.
            let underrunFade = got < n && !live && syncAction == 0
            if got < n {
                // 2.9.6: silence, or with the option the concealment of the missing part
                if conceal { AudioUnderflow.conceal(into: tmpBuf + got * 2, frames: n - got, state: us) }
                else { (tmpBuf + got * 2).initialize(repeating: 0, count: (n - got) * 2) }
                input.recordMixUnderflow()
                us.judge.underflow(at: mixNow, written: ring.writtenFrames)
                // adaptive buffer: a bigger target now costs nothing (a live ring re-primes below anyway)
                if adaptiveHere { _ = us.jitter.underflow(at: mixNow, maxExtra: jitterCap) }
                if rate != nil { input.liveSync.ranDry() }
                // Files: keep the stream primed after a brief underrun; requiring another
                // cushion turns a one-block decoder hiccup into a longer dropout.
                // Live: the drift-controlled cushion was fully drained, so the source really
                // stalled — re-prime to the cushion instead of streaming zeros (the resampler
                // faded the tail out and fades the restart in).
                if live { input.mixPrimed = false }
            }
            if input.mixFresh, got > 0 {
                // starts again in the middle of a sound (moved, restarted at a mark): a click at full level. A file that begins at
                // silence is left as it is, its first beat too.
                input.mixFresh = false
                if max(abs(tmpBuf[0]), abs(tmpBuf[1])) > 0.003, syncFadeIn.count < 48 { syncFadeIn[input.id] = Self.syncRampFrames }
            }
            if syncAction != 0 {
                let k = min(Self.syncRampFrames, got)
                Self.syncRamp(tmpBuf + (got - k) * 2, frames: k, offset: 0, total: k, out: true)
                if syncAction == 1 {
                    let skipped = min(ring.available, syncSkip)
                    ring.skip(frames: skipped)
                    if live { ring.resetDrift(keepRate: true) }
                    if !offAir && skipped > 0 { input.recordAudioSkip(frames: skipped) }    // 248: heard as a jump
                } else {
                    input.mixPrimed = false        // the next ticks wait for the due sample (as before)
                    if !offAir { input.recordAudioRealignWait() }                         // 248: heard as a gap
                }
                // 2.8.10: entries of removed inputs never clear themselves; drop all (a lost 5 ms fade-in is harmless) before the reserved capacity could grow
                if syncFadeIn.count >= 48 { syncFadeIn.removeAll(keepingCapacity: true) }
                syncFadeIn[input.id] = Self.syncRampFrames
            } else {
                if let left = syncFadeIn[input.id], got > 0 {
                    let total = Self.syncRampFrames
                    let k = min(left, got)
                    Self.syncRamp(tmpBuf, frames: k, offset: total - left, total: total, out: false)
                    if left - k > 0 { syncFadeIn[input.id] = left - k } else { syncFadeIn.removeValue(forKey: input.id) }
                }
                if underrunFade {
                    // fade out what this block still had (nothing: the last block already ended, nothing to do)
                    let k = min(Self.syncRampFrames, got)
                    Self.syncRamp(tmpBuf + (got - k) * 2, frames: k, offset: 0, total: k, out: true)
                    if syncFadeIn.count >= 48 { syncFadeIn.removeAll(keepingCapacity: true) }
                    syncFadeIn[input.id] = Self.syncRampFrames      // the sound fades back in when it resumes
                }
            }
            if offAir {
                // Live source off air: consumed at the controlled rate (not drained to zero) so the
                // cushion and lip-sync are intact when it is cut back to air. Meter only, no DSP.
                if got > 0 {
                    let pk = peaks(tmpBuf, got)
                    meterScratch[input.id] = (pk.0 * params.gain, pk.1 * params.gain)
                } else {
                    meterScratch[input.id] = (0, 0)
                }
                flagsScratch[input.id] = 0
                input.auChain.skipBlock()      // Audio Units fade back in from dry (not the stale tail they kept)
                continue
            }
            // channel mode, noise gate, EQ, compressor (before gain, as in the Audio Settings order)
            let td = CACurrentMediaTime()
            let goesOn = input.sends.continues(sends.block)      // not after a pause: settings changed meanwhile are not faded from
            input.dsp.process(params.fx, tmpBuf, frames: n, goesOn: goesOn)
            input.auChain.process(tmpBuf, frames: n)     // Audio Unit plugins (returns at once without any)
            diagDSP += CACurrentMediaTime() - td
            // trim + balance / channel volume (pre-fader)
            // ramped across the block when it changed (dragging Gain / Balance on air stepped per block: zipper clicks)
            let tl = params.trim * params.leftGain, tr = params.trim * params.rightGain
            let (l0, r0) = goesOn ? input.mixLastTrim ?? (tl, tr) : (tl, tr)
            if l0 != tl || r0 != tr {
                let sl = (tl - l0) / Float(n), sr = (tr - r0) / Float(n)
                for i in 0..<n {
                    tmpBuf[i * 2] *= l0 + sl * Float(i + 1)
                    tmpBuf[i * 2 + 1] *= r0 + sr * Float(i + 1)
                }
            } else if tl != 1 || tr != 1 {
                for i in 0..<n {
                    tmpBuf[i * 2] *= tl
                    tmpBuf[i * 2 + 1] *= tr
                }
            }
            input.mixLastTrim = (tl, tr)
            if isoIDs.contains(input.id) {
                let iso: UnsafeMutablePointer<Float>
                if let p = isoBufs[input.id] {
                    iso = p
                } else {
                    iso = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames * 2)
                    isoBufs[input.id] = iso
                }
                iso.update(from: tmpBuf, count: n * 2)
                isoTails.note(input.id, tmpBuf, frames: n, loudest: peaks(tmpBuf, n))
            }
            // Meter = input level after the fader (not after Follow/Mute), so off-air sources still show.
            let inPeak = peaks(tmpBuf, n)
            var target = params.muted ? 0 : params.gain
            if params.followsVideo { target *= weights[input.id] ?? 0 }
            if params.fx.ducked && !params.fx.duckTrigger { target *= duckGain }
            var own: Float = params.muted ? 0 : 1
            if params.followsVideo { own *= weights[input.id] ?? 0 }
            if params.fx.ducked && !params.fx.duckTrigger { own *= duckGain }
            // ownMask: sends with their own level; mute (2.9.6, #131): muted on one bus only (option), the routing stays as it is
            var to = SendTarget(fader: target, own: own, mask: params.busMask, ownMask: params.sendOwn, mute: params.busMute, level: params.sendGain,
                                guest: input.kind == .videoCall)
            if let m = me2, params.followsVideo, (1..<AudioMixer.busCount).contains(m.bus) {
                to.me2Bus = m.bus
                to.me2 = (params.muted ? 0 : params.gain) * w2
                if params.fx.ducked && !params.fx.duckTrigger { to.me2 *= duckGain }
            }
            let ((m0, m1), (peakL, peakR)) = sends.add(tmpBuf, frames: n, loudest: inPeak, id: input.id, memory: &input.sends, to: to, buses: busBufs)
            soloTails.add(input.id, tmpBuf, into: soloBuf, frames: n, on: params.solo, loudest: (peakL, peakR))
            let masterOn = !(m0 == 0 && m1 == 0)
            if retMode == AudioMixer.busCount && masterOn && input.kind != .videoCall {
                AudioSends.addRamped(tmpBuf, into: minusBuf, n, m0, m1)
            }
            if masterOn {
                for (id, p) in minusBufs where id != input.id && minus[id] != input.id {
                    AudioSends.addRamped(tmpBuf, into: p, n, m0, m1)
                }
            }
            meterScratch[input.id] = (inPeak.0 * params.gain, inPeak.1 * params.gain)
            var fl: UInt8 = 0
            if target > 0.0001 && params.busMask & 1 != 0 && params.busMute & 1 == 0 { fl |= 1 }
            if params.followsVideo && (w1 > 0 || w2 > 0) { fl |= 2 }
            flagsScratch[input.id] = fl
            if params.fx.duckTrigger && !params.muted { triggerPeak = max(triggerPeak, peakL, peakR) }
        }
        triggerPeakPrev = triggerPeak
        // an input that stopped (removed, replaced, paused, restarted) fades out, in the mix-minus feeds too (its own never had it), in the
        // headphones' solo, and in its own ISO recording as long as that runs.
        soloTails.end(replaced: sends.isNew, frames: n) { _ in soloBuf }
        isoTails.end(replaced: sends.isNew, frames: n) { id in isoIDs.contains(id) && sends.isListed(id) ? isoBufs[id] : nil }
        sends.endRemoved(frames: n, buses: busBufs) { t in
            if retMode == AudioMixer.busCount && !t.guest { t.end(bus: 0, into: minusBuf, frames: n) }
            for (id, p) in minusBufs where id != t.id && minus[id] != t.id { t.end(bus: 0, into: p, frames: n) }
        }

        let tm1 = CACurrentMediaTime()
        // aux buses: fader, mute, optional send to master, solo to headphones
        var busPeaks = [(Float, Float)](repeating: (0, 0), count: AudioMixer.busCount)
        for b in 1..<AudioMixer.busCount {
            let s = busSet[b]
            if s.fx.anyPlugin || busDSP[b].running { busDSP[b].process(s.fx.pluginsOnly, busBufs[b], frames: n) }   // plugins before the bus fader
            else { busDSP[b].tapOnly(busBufs[b], frames: n) }   // detailed EQ window's spectrum (one compare when closed)
            busAU[b].process(busBufs[b], frames: n)
            let target: Float = s.muted ? 0 : s.volume * s.volume
            applyGain(busBufs[b], n, from: lastBusGain[b], to: target)
            lastBusGain[b] = target
            busPeaks[b] = peaks(busBufs[b], n)
            // ramped when it is switched on or off, like a fader (a click before)
            let send: Float = s.sendToMaster ? 1 : 0, lastSend = lastBusSend[b]
            lastBusSend[b] = send
            let (r0, r1) = returnBuses.ramp(b, send: send, me2Bus: me2?.bus)
            if send != 0 || lastSend != 0 {
                let src = busBufs[b]
                AudioSends.addRamped(src, into: busBufs[0], n, lastSend, send)
                // a microphone that reaches Master through a bus is in the guests' return too
                if retMode == AudioMixer.busCount && (r0 != 0 || r1 != 0) { AudioSends.addRamped(src, into: minusBuf, n, r0, r1) }
                // subgroups reach the mix-minus too, unless an excluded input is on that bus
                // (the bus is processed as a whole, so its voice cannot be taken back out)
                for (id, p) in minusBufs {
                    guard let (m0, m1) = minusBuses[id]?.ramp(b, send: send, me2Bus: nil), m0 != 0 || m1 != 0 else { continue }
                    AudioSends.addRamped(src, into: p, n, m0, m1)
                }
            }
            let solo: Float = s.solo ? 1 : 0, lastSolo = lastBusSolo[b]
            lastBusSolo[b] = solo
            if solo != 0 || lastSolo != 0 { AudioSends.addRamped(busBufs[b], into: soloBuf, n, lastSolo, solo) }
        }
        let ms = busSet[0]
        if ms.fx.anyPlugin || busDSP[0].running { busDSP[0].process(ms.fx.pluginsOnly, busBufs[0], frames: n) }   // Master plugins, before its fader
        else { busDSP[0].tapOnly(busBufs[0], frames: n) }
        busAU[0].process(busBufs[0], frames: n, sharedBudget: false)   // Master: its own deadline, never "out of budget"
        let mTarget: Float = ms.muted ? 0 : ms.volume * ms.volume
        applyGain(busBufs[0], n, from: lastBusGain[0], to: mTarget)
        lastBusGain[0] = mTarget
        for b in 0..<AudioMixer.busCount {
            let p = busBufs[b]
            for i in 0..<(n * 2) { p[i] = max(-1, min(1, p[i])) }
        }
        busPeaks[0] = peaks(busBufs[0], n)
        diagFrames = n

        let tm2 = CACurrentMediaTime()
        lock.lock()
        let tm3 = CACurrentMediaTime()
        for (id, peak) in meterScratch {
            let old = meters[id] ?? (0, 0)
            meters[id] = smoothMeter(old, toward: peak, frames: n)
        }
        if meters.count > meterScratch.count {
            for key in Array(meters.keys) where meterScratch[key] == nil { meters.removeValue(forKey: key) }
        }
        audioFlags = flagsScratch
        for b in 0..<AudioMixer.busCount {
            busMeters[b] = smoothMeter(busMeters[b], toward: busPeaks[b], frames: n)
        }
        lock.unlock()

        let tm4 = CACurrentMediaTime()
        diagIn = tm1 - tm0; diagBus = tm2 - tm1; diagLockWait = tm3 - tm2; _ = tm4
        let soloNow: Float = anySolo ? 1 : 0, soloWas = lastAnySolo
        lastAnySolo = soloNow
        if monitoring {
            // Master <-> solo over one block (a click before)
            let step = (soloNow - soloWas) / Float(n)
            for i in 0..<n {
                let g = soloNow == soloWas ? soloNow : soloWas + step * Float(i + 1)
                for c in (i * 2)...(i * 2 + 1) {
                    tmpBuf[c] = max(-1, min(1, (g == 0 ? busBufs[0][c] : g == 1 ? soloBuf[c] : soloBuf[c] * g + busBufs[0][c] * (1 - g)) * hpGain))
                }
            }
            monitorRing.write(tmpBuf, frames: n)
        }
        for b in 0..<8 {
            let p = deviceFade.block(b, busBufs[b], frames: n, scratch: tmpBuf, on: devicesFade)
            if activeRoutes[b] { routeRings[b].write(p, frames: n) }
        }
        if !minusBufs.isEmpty || !minusMeters.isEmpty {
            minusPeakScratch.removeAll(keepingCapacity: true)   // no dictionary allocated per tick
            for (id, p) in minusBufs {   // at the Master fader, like Master itself
                for i in 0..<(n * 2) { p[i] = max(-1, min(1, p[i] * mTarget)) }
                minusPeakScratch[id] = peaks(p, n)
            }
            lock.lock()
            for (id, pk) in minusPeakScratch { minusMeters[id] = smoothMeter(minusMeters[id] ?? (0, 0), toward: pk, frames: n) }
            if minusMeters.count > minusPeakScratch.count {
                for key in Array(minusMeters.keys) where minusPeakScratch[key] == nil { minusMeters.removeValue(forKey: key) }
            }
            lock.unlock()
        }
        if retMode == AudioMixer.busCount {
            for i in 0..<(n * 2) { minusBuf[i] = max(-1, min(1, minusBuf[i] * mTarget)) }
            returnRing.write(minusBuf, frames: n)
        } else if retMode >= 0 && retMode < AudioMixer.busCount {
            returnRing.write(busBufs[retMode], frames: n)
        }
        if intercom >= 0 { intercomRing.write(busBufs[intercom], frames: n) }
        if intercomTalk >= 0 { intercomTalkRing.write(busBufs[intercomTalk], frames: n) }
        return n
    }

    /// Sources clocked by their own hardware/network sender (drift against the mixer's 48 kHz).
    /// Files and replay are paced by the engine itself and keep the plain read path.
    private static func isLiveClocked(_ kind: InputKind) -> Bool {
        switch kind {
        case .camera, .stream, .ndi, .omt, .decklink, .screen, .browser, .videoCall, .audio: return true
        case .media, .replay, .videoCue, .audioPlayer, .color, .image, .title, .photos, .pdfSlides, .virtualSet, .multiLayout, .clock, .prompter, .telestrator: return false
        }
    }

    /// Broadcast-style meter ballistics. The old fixed `peak or old * 0.85` rule decayed by roughly
    /// 85 dB per second at 60 fps, making speech meters chatter even though the audio itself was fine.
    /// These coefficients are derived from the actual audio block duration, so the visual response is
    /// stable at every project frame rate: quick enough to catch consonants, slow enough to read.
    private func smoothMeter(_ old: (Float, Float), toward target: (Float, Float), frames: Int) -> (Float, Float) {
        let dt = Float(max(1, frames)) / Float(AudioMixer.rate)
        let attack = expf(-dt / 0.025)    // ~25 ms rise
        let release = expf(-dt / 0.450)   // ~450 ms fall
        func channel(_ previous: Float, _ next: Float) -> Float {
            let coefficient = next > previous ? attack : release
            let value = next + (previous - next) * coefficient
            return value < 0.00001 ? 0 : value
        }
        return (channel(old.0, target.0), channel(old.1, target.1))
    }

    /// Bus output for the last mix (0 = Master, 1…7 = A…G).
    func bus(_ index: Int) -> UnsafeMutablePointer<Float> {
        busBufs[max(0, min(AudioMixer.busCount - 1, index))]
    }

    /// Master's fader and mute in the last mix. Mixing thread.
    var masterGain: Float { lastBusGain[0] }

    /// Master without that input for the last mix, if requested via `minusIDs`. Render thread.
    func minus(_ id: UUID) -> UnsafeMutablePointer<Float>? { minusBufs[id] }

    /// Pre-fader feed of one input for the last mix (MultiCorder), if requested.
    /// After 3.0.2 also a bus, by its feed ID (Replay: a CAM that records Master or a bus as its sound).
    func iso(_ id: UUID) -> UnsafePointer<Float>? {
        if let p = isoBufs[id] { return UnsafePointer(p) }
        return ReplayCamSound.bus(of: id).map { UnsafePointer(bus($0)) }
    }

    private func applyGain(_ p: UnsafeMutablePointer<Float>, _ n: Int, from g0: Float, to g1: Float) {
        if g0 == 1 && g1 == 1 { return }
        let step = (g1 - g0) / Float(n)
        for i in 0..<n {
            let g = g0 + step * Float(i)
            p[i * 2] *= g
            p[i * 2 + 1] *= g
        }
    }

    /// A broken float source: NaN / Inf samples become silence, or they stay in the bus and the compressor. One sum when all is well.
    private static func dropNonFinite(_ p: UnsafeMutablePointer<Float>, _ n: Int) {
        guard n > 0 else { return }
        var sum: Float = 0
        vDSP_svesq(p, 1, &sum, vDSP_Length(n))
        if sum.isFinite { return }
        for i in 0..<n where !p[i].isFinite { p[i] = 0 }
    }

    private func peaks(_ p: UnsafeMutablePointer<Float>, _ n: Int) -> (Float, Float) {
        var l: Float = 0, r: Float = 0
        for i in 0..<n {
            l = max(l, abs(p[i * 2]))
            r = max(r, abs(p[i * 2 + 1]))
        }
        return (l, r)
    }

    // MARK: Headphone monitoring (selectable CoreAudio output device)

    func setMonitoring(_ on: Bool) {
        outputQueue.sync {
            let slot = slots[Self.monitorSlot]
            if on == slot.wanted { return }
            if on {
                slot.route = AudioOutputRoute(enabled: true, deviceUID: monitorDeviceUID, firstChannel: monitorFirstChannel)
                slot.wanted = true
                if !startSlot(Self.monitorSlot) {
                    // Switching the monitor on fails right away (the UI turns it back off) rather than
                    // waiting; only a monitor that was already playing waits for its device.
                    slot.wanted = false
                    slot.waiting = false
                    slot.status = slot.lastError
                }
            } else {
                slot.wanted = false
                stopSlot(Self.monitorSlot)
                slot.waiting = false
                slot.status = nil
            }
            publishOutputStatus()
        }
    }

    // MARK: Output supervision (outputQueue)

    private static var devicesAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private func setRouteActive(_ i: Int, _ active: Bool) {
        guard i < 8 else { return }
        lock.lock(); routeActive[i] = active; lock.unlock()
    }

    /// (Re)builds the engine of one output. On failure the slot waits and is retried on device
    /// changes and every 2 s. Returns whether the output is playing.
    @discardableResult
    private func startSlot(_ i: Int) -> Bool {
        let slot = slots[i]
        stopSlot(i)
        installDeviceListener()
        switch makeOutputEngine(ring: slot.ring, route: slot.route) {
        case .success(let engine):
            slot.engine = engine
            let generation = slot.generation
            slot.observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                   object: engine, queue: nil) { [weak self] _ in
                self?.outputQueue.async { self?.outputConfigurationChanged(i, generation: generation) }
            }
            slot.waiting = false
            slot.status = nil
            setRouteActive(i, true)
            return true
        case .failure(let failure):
            slot.lastError = failure.message
            slot.waiting = true
            slot.status = Lf("%@ 장치가 돌아오면 자동으로 다시 연결합니다.", failure.message)
            startRetryTimer()
            return false
        }
    }

    private func stopSlot(_ i: Int) {
        let slot = slots[i]
        slot.generation &+= 1
        if let o = slot.observer { NotificationCenter.default.removeObserver(o) }
        slot.observer = nil
        setRouteActive(i, false)   // the mixer stops feeding this ring first
        slot.engine?.stop()
        slot.engine = nil
    }

    /// AVAudioEngineConfigurationChange: device unplugged, sample rate / channel layout changed.
    /// Debounced 0.5 s because a replug or rate change posts a burst of notifications.
    private func outputConfigurationChanged(_ i: Int, generation: Int) {
        let slot = slots[i]
        guard slot.wanted, slot.generation == generation else { return }
        slot.debounce &+= 1
        let token = slot.debounce
        outputQueue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, slot.debounce == token, slot.wanted, slot.generation == generation else { return }
            // Spurious notification (e.g. posted while the device was being assigned): leave a running
            // engine on a present device alone, otherwise rebuild it on the new configuration.
            if slot.engine?.isRunning == true, self.deviceIsPresent(slot.route.deviceUID) { return }
            self.startSlot(i)
            self.publishOutputStatus()
        }
    }

    private func deviceIsPresent(_ uid: String) -> Bool {
        uid.isEmpty || CoreAudioOutputs.devices().contains { $0.uid == uid }
    }

    /// CoreAudio device list changes (plug/unplug): notices a vanished device even when the engine
    /// posts no configuration change, and brings waiting outputs back as soon as their device returns.
    private func installDeviceListener() {
        guard deviceListener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.deviceDebounce &+= 1
            let token = self.deviceDebounce
            self.outputQueue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.deviceDebounce == token else { return }
                self.checkOutputs()
            }
        }
        var address = Self.devicesAddress
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, outputQueue, block) == noErr {
            deviceListener = block
        }
    }

    /// Poll every 2 s while any output waits (covers devices that come back busy or late).
    private func startRetryTimer() {
        guard retryTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: outputQueue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.checkOutputs() }
        timer.resume()
        retryTimer = timer
    }

    /// Restarts outputs whose device vanished or whose engine stopped; retries waiting ones whose
    /// device is present again.
    private func checkOutputs() {
        let present = Set(CoreAudioOutputs.devices().map(\.uid))
        for i in slots.indices where slots[i].wanted {
            let slot = slots[i]
            let deviceHere = slot.route.deviceUID.isEmpty || present.contains(slot.route.deviceUID)
            if slot.waiting {
                if deviceHere { startSlot(i) }
            } else if !deviceHere || slot.engine?.isRunning != true {
                startSlot(i)   // marks it waiting, with a status, if the device is gone
            }
        }
        if !slots.contains(where: { $0.wanted && $0.waiting }) {
            retryTimer?.cancel()
            retryTimer = nil
        }
        publishOutputStatus()
    }

    private func publishOutputStatus() {
        let monitor = slots[Self.monitorSlot]
        monitoring = monitor.wanted
        monitorError = monitor.status
        lock.lock()
        for i in slots.indices {
            slotWanted[i] = slots[i].wanted
            slotStatus[i] = slots[i].wanted ? slots[i].status : nil
        }
        lock.unlock()
        var lines: [String] = []
        for i in slots.indices where slots[i].wanted {
            if let s = slots[i].status { lines.append("\(Self.slotNames[i]): \(s)") }
        }
        let summary = lines.joined(separator: " · ")
        DispatchQueue.main.async { [weak self] in
            guard let self, self.outputStatus != summary else { return }
            self.outputStatus = summary
        }
    }

    private enum OutputStartError: Error {
        case deviceMissing
        case openFailed(OSStatus)
        case startFailed(String)

        var message: String {
            switch self {
            case .deviceMissing: return L("선택한 오디오 출력 장치를 찾을 수 없습니다.")
            case .openFailed(let code): return Lf("오디오 출력 장치를 열 수 없습니다 (%@).", "\(code)")
            case .startFailed(let reason): return Lf("오디오 출력을 시작할 수 없습니다: %@", reason)
            }
        }
    }

    private func makeOutputEngine(ring: RealtimeAudioRing, route: AudioOutputRoute) -> Result<AVAudioEngine, OutputStartError> {
        ring.clear()
        let engine = AVAudioEngine()
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: Double(AudioMixer.rate), channels: 2) else {
            return .failure(.startFailed("format"))
        }
        if !route.deviceUID.isEmpty {
            guard let device = CoreAudioOutputs.devices().first(where: { $0.uid == route.deviceUID }),
                  let unit = engine.outputNode.audioUnit else { return .failure(.deviceMissing) }
            var deviceID = device.id
            let result = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                              &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size))
            guard result == noErr else { return .failure(.openFailed(result)) }
            let count = max(2, device.channels)
            var map = [Int32](repeating: -1, count: count)
            let first = max(0, min(count - 1, route.firstChannel))
            map[first] = 0
            if first + 1 < count { map[first + 1] = 1 }
            map.withUnsafeBytes { bytes in
                _ = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Global, 0,
                                         bytes.baseAddress, UInt32(bytes.count))
            }
        }
        let scratch = UnsafeMutablePointer<Float>.allocate(capacity: AudioMixer.maxOutputCallbackFrames * 2)
        engine.outputNode.auAudioUnit.maximumFramesToRender = AUAudioFrameCount(AudioMixer.maxOutputCallbackFrames)
        final class State {
            var primed = false
            let scratch: UnsafeMutablePointer<Float>
            let drift: OpaquePointer?          // the device's own clock vs the mixer (mc_audio_drift); nil = 2.6.0 read
            init(_ p: UnsafeMutablePointer<Float>) {
                scratch = p
                drift = AudioDeviceClock.follows ? mc_audio_drift_create() : nil   // read when the device (re)starts
            }
            deinit { scratch.deallocate(); if let d = drift { mc_audio_drift_destroy(d) } }
        }
        let state = State(scratch)
        let node = AVAudioSourceNode(format: fmt) { _, _, frameCount, ablPtr -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(ablPtr)
            let n = min(Int(frameCount), AudioMixer.maxOutputCallbackFrames)
            let avail = ring.available
            // CoreAudio commonly asks for 4096–8192 frames on aggregate/HDMI devices: keep at least
            // ~50 ms queued, scaling up for large device callbacks (see outputCushion).
            let cushion = Self.outputCushion(for: n)
            if !state.primed && avail >= n + cushion { state.primed = true }
            if avail > n + max(9600, cushion * 3) {
                ring.skip(frames: avail - n - cushion)
                if let d = state.drift { mc_audio_drift_reset(d, 1) }
            }
            let wasPrimed = state.primed
            let got: Int
            if !wasPrimed { got = 0 }
            // about as much as the plain read had at the start (it stops at the cushion right after a write): 10 ms more, not 43 as in
            // 3.0.4 (tests/outputclock compares both)
            else if let d = state.drift { got = ring.readDrift(d, into: state.scratch, frames: n, target: cushion + 512) }
            else { got = ring.read(into: state.scratch, frames: n) }
            if !wasPrimed { ring.notePrimingSilence(frames: n) }
            // Don't re-enter the long startup-prime state after a short device-side
            // underrun. Emit silence only for the missing part of this callback and
            // resume consuming as soon as the producer has written more audio.
            guard abl.count >= 2,
                  let l = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = abl[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            for i in 0..<Int(frameCount) {
                l[i] = i < got ? state.scratch[i * 2] : 0
                r[i] = i < got ? state.scratch[i * 2 + 1] : 0
            }
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: fmt)
        // `scratch` is owned by `state` (freed in its deinit when the engine/node go away) — freeing it here
        // as well was a double free → crash when an output route's device was busy or missing.
        do {
            try engine.start()
            return .success(engine)
        } catch {
            return .failure(.startFailed(error.localizedDescription))
        }
    }

    /// CoreAudio callback sizes vary by device and aggregate configuration. A fixed
    /// 50 ms cushion can be drained in one large callback; scale it while respecting
    /// the 3 second ring's actual capacity.
    private static func outputCushion(for frames: Int) -> Int {
        let desired = max(2400, min(12000, frames / 2))
        return max(0, min(desired, 144000 - frames))
    }
}

/// PR #62 as an option (Settings › General › Audio), off by default (tests/outputclock): audio outputs follow the device's own clock
/// (a slowly adapted resample, at most ±0.5 %). Off = the plain read of 2.6.0. Applies when an output device starts.
enum AudioDeviceClock {
    static let key = "audioOutputsFollowDeviceClock"
    static var follows: Bool { UserDefaults.standard.bool(forKey: key) }
}

/// 2.9.6 (248) live input lip sync. A live source's sound is mixed from a ring that holds the 120 ms cushion
/// (plus the adaptive buffer's extra), while its picture went on air the moment it arrived: measured 120 ms
/// (7 frames at 59.94) sound behind picture on an NDI loopback. The input's picture is now held back by the same
/// time (VideoSlot.setAVDelay), so both leave together.
/// - `liveLipSyncNetwork` (on): NDI, OMT and network streams (SRT/RTMP/UDP), measured on loopback.
/// - `liveLipSyncCapture` (off, untested hardware): DeckLink, cameras/capture cards, screen capture; each can be left out.
/// Browser and Video Call inputs keep their own (shorter) cushion and are not delayed.
enum LiveLipSync {
    static let networkKey = "liveLipSyncNetwork"
    static let captureKey = "liveLipSyncCapture"
    static let deckLinkKey = "liveLipSyncDeckLink", cameraKey = "liveLipSyncCamera", screenKey = "liveLipSyncScreen"      // on = as before
    static var networkEnabled: Bool { UserDefaults.standard.object(forKey: networkKey) as? Bool ?? true }
    /// 1 DeckLink, 2 cameras and capture cards, 4 screen
    static var captureKinds: UInt8 {
        let d = UserDefaults.standard
        guard d.bool(forKey: captureKey) else { return 0 }
        func on(_ key: String) -> Bool { d.object(forKey: key) as? Bool ?? true }
        return (on(deckLinkKey) ? 1 : 0) | (on(cameraKey) ? 2 : 0) | (on(screenKey) ? 4 : 0)
    }

    static func applies(to kind: InputKind, network: Bool, capture: UInt8) -> Bool {
        switch kind {
        case .ndi, .omt, .stream: return network
        case .decklink: return capture & 1 != 0
        case .camera: return capture & 2 != 0
        case .screen: return capture & 4 != 0
        default: return false
        }
    }
}
