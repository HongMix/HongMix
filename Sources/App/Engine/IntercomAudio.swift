import AVFoundation
import os

/// The director's microphone and earphones. Nothing goes into the mixer: the microphone has its own subscription (or is a
/// copy of a bus) and goes only to the phones, the phones' sound goes only to the chosen output device.
final class IntercomAudio {
    static let inputKey = "intercomInput", outputKey = "intercomOutput"        // device UID, "" = the Mac's default; input also "bus:0" (Master) … "bus:7"
    static let inputChannelsKey = "intercomInputChannels", outputChannelsKey = "intercomOutputChannels"    // AudioChannelPick.label, "" = 1 and 1/2
    static let programBusKey = "intercomProgramBus"                            // what phones hear as program sound, 0 = Master
    static func bus(_ input: String) -> Int? {
        input.hasPrefix("bus:") ? Int(input.dropFirst(4)).flatMap { (0..<AudioMixer.busCount).contains($0) ? $0 : nil } : nil
    }
    static var programBus: Int { max(0, min(AudioMixer.busCount - 1, UserDefaults.standard.integer(forKey: programBusKey))) }
    static let micVolumeKey = "intercomMicVolume", outVolumeKey = "intercomOutVolume"     // 0…100, IntercomRoom.unity = unchanged

    private struct Shared {
        var talking = false, tail = 0
        var micGain: Float = 1, outGain: Float = 1
        var peak: Float = 0
        var mic = RealtimeAudioRing(seconds: 1)      // I/O thread → server queue; a new one per subscription
        var program: RealtimeAudioRing?              // nil = nobody listens to it
    }
    private let shared = OSAllocatedUnfairLock(uncheckedState: Shared())
    /// Main thread. The microphone goes out only while a talk key is open.
    func setTalking(_ on: Bool) { shared.withLockUnchecked { $0.talking = on } }
    /// A phone listens to the program sound.
    func setProgram(_ on: Bool, mixer: AudioMixer?) {
        guard shared.withLockUnchecked({ ($0.program != nil) != on }), let mixer else { return }
        let ring = on ? mixer.intercomRing : nil
        mixer.setIntercomAudio(bus: on ? Self.programBus : -1)
        shared.withLockUnchecked { $0.program = ring }
    }
    /// Another bus was chosen for the phones.
    func programBusChanged() { if shared.withLockUnchecked({ $0.program != nil }) { mixer?.setIntercomAudio(bus: Self.programBus) } }
    weak var mixer: AudioMixer?                  // main
    /// Loudest microphone sample since the last call (0…1), for the meter.
    func takePeak() -> Float { shared.withLockUnchecked { s in defer { s.peak = 0 }; return s.peak } }

    private(set) var micProblem: String?         // main
    private(set) var outProblem: String?         // main

    private let outRing = RealtimeAudioRing(seconds: 1)          // server queue → output device
    private let scratch = UnsafeMutablePointer<Float>.allocate(capacity: 9600 * 2)       // server queue
    private var sub: UUID?                       // main
    private var openedMic = ""
    private var micFailed = false
    private var out: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var observer: NSObjectProtocol?
    private var timer: DispatchSourceTimer?
    private weak var server: IntercomServer?
    private var running = false

    deinit { scratch.deallocate() }

    /// The two sliders of the sound page.
    func volumesChanged() {
        func gain(_ k: String) -> Float { IntercomRoom.Row(vol: UserDefaults.standard.object(forKey: k) as? Double ?? IntercomRoom.unity).gain }
        let m = gain(Self.micVolumeKey), o = gain(Self.outVolumeKey)
        shared.withLockUnchecked { $0.micGain = m; $0.outGain = o }
        player?.volume = o
    }

    // MARK: Start and stop (main thread)

    /// `server` nil = only a sound test.
    func start(server: IntercomServer?, queue: DispatchQueue) {
        guard !running else { return }
        running = true
        self.server = server
        volumesChanged()
        askMic()
        openOut()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 0.01, leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.pump() }
        t.resume()
        timer = t
    }

    func stop() {
        guard running else { return }
        running = false
        timer?.cancel(); timer = nil
        closeMic(); closeOut()
        micProblem = nil; outProblem = nil
        setTalking(false)
        server = nil
    }

    /// Once a second: devices that went away or came back.
    func check() {
        guard running else { return }
        let want = UserDefaults.standard.string(forKey: Self.inputKey) ?? ""
        if Self.bus(want) != nil { if openedMic != want { openMic() } } else if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            let uid = want.isEmpty ? AudioDeviceHub.defaultInputUID() ?? "" : want
            if sub == nil || micFailed || uid != openedMic || openedPick.map({ missing($0, uid) }) == true { openMic() }
        }
        if out?.isRunning != true { openOut() }
    }

    /// Another device was chosen.
    func devicesChanged() { if running { askMic(); openOut() } }

    private var wantsBus: Bool { Self.bus(UserDefaults.standard.string(forKey: Self.inputKey) ?? "") != nil }
    /// Opens the microphone, after permission. A bus needs none.
    private func askMic() {
        if wantsBus || AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { openMic(); return }
        closeMic()
        // tests on a Mac nobody sits at: no question on the screen, no director's microphone
        guard ProcessInfo.processInfo.environment["HONGMIX_NO_MIC"] == nil else { return }
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            DispatchQueue.main.async {
                guard self.running, !self.wantsBus else { return }       // a bus was chosen meanwhile
                if ok { self.openMic() } else { self.micProblem = L("마이크 권한이 거부됨 (시스템 설정 → 개인정보 보호)") }
            }
        }
    }

    private func openMic() {
        closeMic()
        let want = UserDefaults.standard.string(forKey: Self.inputKey) ?? ""
        if let b = Self.bus(want) {
            guard let mixer else { return }
            mixer.setIntercomTalk(bus: b)
            shared.withLockUnchecked { $0.mic = mixer.intercomTalkRing }
            openedMic = want; micFailed = false; micProblem = nil
            return
        }
        let uid = want.isEmpty ? AudioDeviceHub.defaultInputUID() ?? "" : want
        guard !uid.isEmpty else { micProblem = L("마이크가 없습니다"); return }
        let ring = RealtimeAudioRing(seconds: 1), id = UUID()
        // channel 1 unless another was chosen: a headset microphone is mono, and on an interface it is the first input
        let chosen = want.isEmpty ? nil : AudioChannelPick(label: UserDefaults.standard.string(forKey: Self.inputChannelsKey) ?? "")
        if let chosen, missing(chosen, uid) { micProblem = Lf("이 장치에 입력 %@번이 없습니다. 채널을 다시 고르세요.", chosen.label); return }
        micProblem = AudioDeviceHub.shared.subscribe(id: id, uid: uid, pick: chosen ?? AudioChannelPick(first: 0, mono: true), failed: { [weak self] in
            DispatchQueue.main.async { if self?.sub == id { self?.micFailed = true } }
        }, write: { p, n in ring.write(p, frames: n) })
        guard micProblem == nil else { return }
        sub = id; openedMic = uid; micFailed = false; openedPick = chosen
        shared.withLockUnchecked { $0.mic = ring }
    }
    /// The device has fewer inputs than were chosen (0 = not known): phones must not hear another one.
    private func missing(_ p: AudioChannelPick, _ uid: String) -> Bool {
        let n = AudioDeviceHub.inputChannels(uid: uid)
        return n > 0 && p.first + (p.mono ? 1 : 2) > n
    }
    private var openedPick: AudioChannelPick?
    private func closeMic() {
        openedPick = nil
        if let s = sub { AudioDeviceHub.shared.unsubscribe(id: s) }
        if Self.bus(openedMic) != nil {          // what is left of the bus must not be sent as the microphone
            mixer?.setIntercomTalk(bus: -1)
            shared.withLockUnchecked { $0.mic = RealtimeAudioRing(seconds: 1) }
        }
        sub = nil; openedMic = ""
    }

    private func openOut() {
        closeOut()
        let uid = UserDefaults.standard.string(forKey: Self.outputKey) ?? ""
        let dev = uid.isEmpty ? nil : CoreAudioOutputs.devices().first { $0.uid == uid }
        let pick = uid.isEmpty ? nil : AudioChannelPick(label: UserDefaults.standard.string(forKey: Self.outputChannelsKey) ?? "")
        // no sound rather than voices on other outputs, which may be loudspeakers
        func refuse(_ p: AudioChannelPick) { outProblem = Lf("이 장치에서 출력 %@번을 쓸 수 없어 소리를 내지 않습니다. 채널을 다시 고르세요.", p.label) }
        if let dev, let pick, pick.outputMap(channels: dev.channels) == nil { return refuse(pick) }
        let e = AVAudioEngine()
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2) else { return }
        if !uid.isEmpty {
            guard let dev, let unit = e.outputNode.audioUnit else {
                outProblem = L("선택한 오디오 출력 장치를 찾을 수 없습니다."); return
            }
            var id = dev.id
            guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id,
                                       UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else {
                outProblem = L("선택한 오디오 출력 장치를 찾을 수 없습니다."); return
            }
            if let pick {
                guard let map = pick.outputMap(channels: dev.channels), map.withUnsafeBytes({
                    AudioUnitSetProperty(unit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Global, 0, $0.baseAddress, UInt32($0.count))
                }) == noErr else { return refuse(pick) }
            }
        }
        let ring = outRing
        final class State {                                      // render thread only
            let buf = UnsafeMutablePointer<Float>.allocate(capacity: 8192 * 2)
            let drift = mc_audio_drift_create()
            var primed = false
            deinit { buf.deallocate(); if let d = drift { mc_audio_drift_destroy(d) } }
        }
        let st = State()
        let node = AVAudioSourceNode(format: fmt) { _, _, count, abl -> OSStatus in
            let list = UnsafeMutableAudioBufferListPointer(abl), n = min(Int(count), 8192)
            let have = ring.available, cushion = 1920            // 40 ms between the hub's clock and this device
            if have > n + 9600 { ring.skip(frames: have - n - cushion); if let d = st.drift { mc_audio_drift_reset(d, 1) } }
            if have >= n + cushion { st.primed = true } else if have == 0 { st.primed = false }
            var got = 0
            if st.primed {
                got = st.drift.map { ring.readDrift($0, into: st.buf, frames: n, target: cushion) } ?? ring.read(into: st.buf, frames: n)
            }
            for (c, b) in list.enumerated() {
                guard let p = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for i in 0..<Int(count) { p[i] = i < got ? st.buf[i * 2 + min(c, 1)] : 0 }
            }
            return noErr
        }
        let tones = AVAudioPlayerNode()
        e.outputNode.auAudioUnit.maximumFramesToRender = 8192
        e.attach(node); e.attach(tones)
        e.connect(node, to: e.mainMixerNode, format: fmt)
        e.connect(tones, to: e.mainMixerNode, format: fmt)
        do { try e.start() } catch { outProblem = Lf("오디오 출력을 시작할 수 없습니다: %@", error.localizedDescription); return }
        tones.play()
        out = e; player = tones; outProblem = nil
        volumesChanged()
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: .main) { [weak self] _ in
            // the device changed its rate or went away; not from inside the notification
            DispatchQueue.main.async { if let self, self.running, self.out === e { self.openOut() } }
        }
    }
    private func closeOut() {
        if let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
        player?.stop(); out?.stop()
        out = nil; player = nil
    }

    // MARK: Sound (server queue)

    private func pump() {
        let (talking, program, mic, gain) = shared.withLockUnchecked { s -> (Bool, RealtimeAudioRing?, RealtimeAudioRing, Float) in
            if s.talking { s.tail = 10 } else if s.tail > 0 { s.tail -= 1 }          // 100 ms: the end of a word
            return (s.talking || s.tail > 0, s.program, s.mic, s.micGain)
        }
        if mic.available > 9600 { mic.skip(frames: mic.available - 960) }             // late: from now on, not from then
        let n = mic.read(into: scratch, frames: min(mic.available, 4800))
        if n > 0 {
            if gain != 1 { for i in 0..<n * 2 { scratch[i] *= gain } }
            var peak: Float = 0
            for i in 0..<n * 2 { peak = max(peak, abs(scratch[i])) }
            shared.withLockUnchecked { $0.peak = max($0.peak, peak) }
            if talking { server?.sendBinary(pcm(1, frames: n)) }
        }
        guard let p = program else { return }
        if p.available > 9600 { p.skip(frames: p.available - 960) }
        let k = p.read(into: scratch, frames: min(p.available, 4800))
        if k > 0 { server?.sendBinary(pcm(2, frames: k)) }
    }

    /// Stereo floats in `scratch` as one byte + Int16 mono.
    private func pcm(_ kind: UInt8, frames: Int) -> Data {
        var d = Data(capacity: 1 + frames * 2)
        d.append(kind)
        for i in 0..<frames {
            let v = max(-1, min(1, (scratch[i * 2] + scratch[i * 2 + 1]) * 0.5))
            let s = UInt16(bitPattern: Int16(v * 32767))
            d.append(UInt8(s & 0xFF)); d.append(UInt8(s >> 8))
        }
        return d
    }

    /// The Mac's own mix from the hub page: Int16 mono.
    func play(_ b: UnsafeRawBufferPointer) {
        let n = min(b.count / 2, 4800)
        guard n > 0 else { return }
        let gain = shared.withLockUnchecked { $0.outGain }
        for i in 0..<n {
            let v = gain * Float(Int16(littleEndian: b.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768
            scratch[i * 2] = v; scratch[i * 2 + 1] = v
        }
        outRing.write(scratch, frames: n)
    }

    // MARK: Tones (main thread)

    enum Tone { case call, answered, test }
    /// Only in the director's earphones.
    func tone(_ t: Tone) {
        guard let p = player, out?.isRunning == true, let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2) else { return }
        let notes: [(hz: Double, s: Double)] = t == .call ? [(880, 0.15), (0, 0.08), (880, 0.15), (0, 0.08), (1175, 0.25)]
            : t == .answered ? [(1175, 0.1), (1568, 0.16)] : [(523, 0.3), (659, 0.3), (784, 0.5)]
        let total = Int(notes.reduce(0) { $0 + $1.s } * 48000)
        guard let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(total)), let ch = b.floatChannelData else { return }
        var at = 0
        for n in notes {
            let len = Int(n.s * 48000)
            for i in 0..<len where at + i < total {
                let edge = min(1, Double(min(i, len - i)) / 480)         // 10 ms, no clicks
                let v = n.hz == 0 ? 0 : Float(sin(2 * .pi * n.hz * Double(i) / 48000) * 0.2 * edge)
                ch[0][at + i] = v; ch[1][at + i] = v
            }
            at += len
        }
        b.frameLength = AVAudioFrameCount(min(at, total))
        p.scheduleBuffer(b, completionHandler: nil)
        if !p.isPlaying { p.play() }
    }
}
