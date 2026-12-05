import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation
import os

/// One CoreAudio capture per audio interface, shared by every audio input that uses channels of it
/// (for example 3 strips for 1/2, 3/4 and 5/6 of a 6-channel interface, or only 13/14 of a USB mixer).
/// The interface is opened once with all its input channels (AUHAL); each subscriber gets its pair or mono
/// channel as 48 kHz interleaved stereo. Interfaces running at another rate are converted per subscriber
/// (StereoResampler).
/// Channel 1/2 without a pick keeps using AVCaptureSession in AudioDeviceInput (unchanged path).
final class AudioDeviceHub {
    static let shared = AudioDeviceHub()
    private let lock = NSLock()
    private var captures: [String: Capture] = [:]      // device UID → capture
    private var owners: [UUID: String] = [:]           // subscriber → device UID

    // MARK: Device info (CoreAudio)

    static func deviceID(uid: String) -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var cfUID = uid as CFString
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let st = withUnsafeMutablePointer(to: &cfUID) { p in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                       UInt32(MemoryLayout<CFString>.size), p, &size, &id)
        }
        return st == noErr && id != 0 ? id : nil
    }

    /// UID of the Mac's default input (an audio input without a chosen device).
    static func defaultInputUID() -> String? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        var uid: CFString = "" as CFString
        var us = UInt32(MemoryLayout<CFString>.size)
        var ua = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
                                            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(id, &ua, 0, nil, &us, &uid) == noErr else { return nil }
        return uid as String
    }

    static func nominalRate(_ id: AudioDeviceID) -> Double? {
        var r = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &r) == noErr && r > 0 ? r : nil
    }

    /// Number of input channels of a device (0 = unknown / not connected).
    static func inputChannels(uid: String) -> Int {
        guard let id = deviceID(uid: uid.isEmpty ? (defaultInputUID() ?? "") : uid) else { return 0 }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                              mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    // MARK: Subscribing

    /// Delivers `pick` of device `uid` ("" = default input) to `write` as 48 kHz interleaved stereo
    /// (called on the CoreAudio I/O thread). Returns an error text, or nil when running. `failed` is called (not on
    /// the I/O thread) when the capture stops delivering: render errors or a changed sample rate; subscribe again.
    func subscribe(id: UUID, uid: String, pick: AudioChannelPick, failed: @escaping () -> Void,
                   write: @escaping (UnsafePointer<Float>, Int) -> Void) -> String? {
        let key = uid.isEmpty ? (Self.defaultInputUID() ?? "") : uid
        guard let dev = Self.deviceID(uid: key) else { return L("장치가 연결되지 않음") }
        lock.lock(); defer { lock.unlock() }
        unsubscribeLocked(id)
        var cap = captures[key]
        if let c = cap, c.deviceID != dev || !c.alive || c.broken {      // the interface was unplugged / replugged: open again
            let moved = c.takeSubscribers()
            c.close()
            cap = nil
            captures[key] = nil
            if let n = Capture(device: dev) {
                for (sid, s) in moved { n.add(sid, pick: s.pick, failed: s.failed, write: s.write) }
                captures[key] = n
                cap = n
            }
        }
        if cap == nil {
            guard let n = Capture(device: dev) else { return L("오디오 장치를 열 수 없음 — 다시 시도 중") }
            captures[key] = n
            cap = n
        }
        cap!.add(id, pick: pick.clamped(channels: cap!.channels), failed: failed, write: write)
        owners[id] = key
        return nil
    }

    func unsubscribe(id: UUID) {
        lock.lock(); defer { lock.unlock() }
        unsubscribeLocked(id)
    }

    private func unsubscribeLocked(_ id: UUID) {
        guard let key = owners.removeValue(forKey: id), let c = captures[key] else { return }
        if c.remove(id) == 0 {
            c.close()
            captures[key] = nil
        }
    }

    // MARK: One open interface

    final class Capture {
        struct Sub {
            let pick: AudioChannelPick
            let failed: () -> Void
            let write: (UnsafePointer<Float>, Int) -> Void
            let resampler: StereoResampler?           // device rate → 48 kHz (nil: already 48 kHz)
        }

        static let frameLimit = 16384
        let deviceID: AudioDeviceID
        private(set) var channels = 0
        private var rate: Double = 48000
        private var unit: AudioUnit?
        private var maxFrames = 4096
        private var bufferList: UnsafeMutableAudioBufferListPointer
        private var channelPtrs: [UnsafePointer<Float>] = []
        private let scratch: UnsafeMutablePointer<Float>     // one subscriber's stereo, 48 kHz path
        private var subs: [UUID: Sub] = [:]
        private var subLock = os_unfair_lock()
        /// Render errors in a row (I/O thread writes, the health timer reads; a raw pointer, no Swift exclusivity).
        private let errorRun = UnsafeMutablePointer<Int>.allocate(capacity: 1)
        private var health: DispatchSourceTimer?
        private var rateListener: AudioObjectPropertyListenerBlock?
        private static let healthQueue = DispatchQueue(label: "audio.hub.health", qos: .utility)
        /// Stopped delivering (render errors in a row, or the interface's rate changed): reopen, don't reuse.
        private(set) var broken = false

        var alive: Bool {
            var v: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsAlive,
                                                  mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            return AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &v) == noErr && v != 0
        }

        init?(device: AudioDeviceID) {
            deviceID = device
            scratch = UnsafeMutablePointer<Float>.allocate(capacity: Capture.frameLimit * 2)
            bufferList = AudioBufferList.allocate(maximumBuffers: 1)
            var desc = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
                                                 componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
            guard let comp = AudioComponentFindNext(nil, &desc) else { return nil }
            var u: AudioUnit?
            guard AudioComponentInstanceNew(comp, &u) == noErr, let unit = u else { return nil }
            self.unit = unit
            var one: UInt32 = 1, zero: UInt32 = 0
            let u32 = UInt32(MemoryLayout<UInt32>.size)
            var dev = device
            guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &one, u32) == noErr,
                  AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &zero, u32) == noErr,
                  AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &dev,
                                       UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else { close(); return nil }
            var devFmt = AudioStreamBasicDescription()
            var sz = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            guard AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &devFmt, &sz) == noErr,
                  devFmt.mChannelsPerFrame > 0, devFmt.mSampleRate > 0 else { close(); return nil }
            rate = devFmt.mSampleRate
            channels = Int(devFmt.mChannelsPerFrame)
            var client = AudioStreamBasicDescription(
                mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: UInt32(channels),
                mBitsPerChannel: 32, mReserved: 0)
            guard AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &client, sz) == noErr else {
                close(); return nil
            }
            var mf: UInt32 = 0
            var ms = u32
            if AudioUnitGetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &mf, &ms) == noErr, mf > 0 {
                maxFrames = min(Int(mf), Capture.frameLimit)
            }
            free(bufferList.unsafeMutablePointer)
            bufferList = AudioBufferList.allocate(maximumBuffers: channels)
            for c in 0..<channels {
                let p = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
                bufferList[c] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(maxFrames * 4), mData: p)
                channelPtrs.append(UnsafePointer(p))
            }
            var cb = AURenderCallbackStruct(inputProc: { refCon, flags, ts, bus, frames, _ in
                Unmanaged<Capture>.fromOpaque(refCon).takeUnretainedValue().render(flags, ts, bus, frames)
            }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
            guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &cb,
                                       UInt32(MemoryLayout<AURenderCallbackStruct>.size)) == noErr,
                  AudioUnitInitialize(unit) == noErr, AudioOutputUnitStart(unit) == noErr else { close(); return nil }
            errorRun.pointee = 0
            watchHealth()
        }

        /// Without this a strip stays RUNNING while silent: another app changing the interface's rate, or an
        /// overloaded device, makes AudioUnitRender fail on every callback and nothing reopened it.
        private func watchHealth() {
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                  mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            let opened = rate
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                guard let self, let now = AudioDeviceHub.nominalRate(self.deviceID), abs(now - opened) > 0.5 else { return }
                self.fail()
            }
            if AudioObjectAddPropertyListenerBlock(deviceID, &addr, Self.healthQueue, block) == noErr { rateListener = block }
            let t = DispatchSource.makeTimerSource(queue: Self.healthQueue)
            t.schedule(deadline: .now() + 1, repeating: 1)
            t.setEventHandler { [weak self] in
                guard let self, self.errorRun.pointee > 20 else { return }      // ~0.2 s of failed callbacks
                self.fail()
            }
            t.resume()
            health = t
        }

        /// Health queue: tell every subscriber once; their reopen subscribes again and gets a fresh capture.
        private func fail() {
            os_unfair_lock_lock(&subLock)
            let first = !broken
            broken = true
            let calls = subs.values.map(\.failed)
            os_unfair_lock_unlock(&subLock)
            guard first else { return }
            AppLog.warn("Audio interface stopped delivering (render errors or a changed sample rate): reopening")
            calls.forEach { $0() }
        }

        deinit {
            close()
            errorRun.deallocate()
            scratch.deallocate()
            for p in channelPtrs { UnsafeMutablePointer(mutating: p).deallocate() }
            free(bufferList.unsafeMutablePointer)
        }

        func close() {
            health?.cancel()
            health = nil
            if let b = rateListener {
                var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
                AudioObjectRemovePropertyListenerBlock(deviceID, &addr, Self.healthQueue, b)
                rateListener = nil
            }
            guard let u = unit else { return }
            unit = nil
            AudioOutputUnitStop(u)
            AudioUnitUninitialize(u)
            AudioComponentInstanceDispose(u)
        }

        func add(_ id: UUID, pick: AudioChannelPick, failed: @escaping () -> Void,
                 write: @escaping (UnsafePointer<Float>, Int) -> Void) {
            let rs = abs(rate - 48000) > 0.5 ? StereoResampler(from: rate, maxFrames: maxFrames) : nil
            os_unfair_lock_lock(&subLock)
            subs[id] = Sub(pick: pick, failed: failed, write: write, resampler: rs)
            os_unfair_lock_unlock(&subLock)
        }

        /// Returns how many subscribers are left.
        func remove(_ id: UUID) -> Int {
            os_unfair_lock_lock(&subLock)
            subs[id] = nil
            let n = subs.count
            os_unfair_lock_unlock(&subLock)
            return n
        }

        func takeSubscribers() -> [UUID: Sub] {
            os_unfair_lock_lock(&subLock)
            let s = subs
            subs = [:]
            os_unfair_lock_unlock(&subLock)
            return s
        }

        /// CoreAudio I/O thread.
        private func render(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, _ ts: UnsafePointer<AudioTimeStamp>,
                            _ bus: UInt32, _ frames: UInt32) -> OSStatus {
            guard let u = unit else { return noErr }
            let n = min(Int(frames), maxFrames)
            for c in 0..<channels { bufferList[c].mDataByteSize = UInt32(n * 4) }
            let st = AudioUnitRender(u, flags, ts, bus, UInt32(n), bufferList.unsafeMutablePointer)
            guard st == noErr else { errorRun.pointee += 1; return st }
            errorRun.pointee = 0
            // trylock: the I/O thread never waits on add/remove (a skipped callback is one dropout, not a stall)
            guard os_unfair_lock_trylock(&subLock) else { return noErr }
            for s in subs.values {
                if let rs = s.resampler {
                    s.pick.fill(rs.input, from: channelPtrs, frames: n)
                    rs.process(frames: n, write: s.write)
                } else {
                    s.pick.fill(scratch, from: channelPtrs, frames: n)
                    s.write(scratch, n)
                }
            }
            os_unfair_lock_unlock(&subLock)
            return noErr
        }
    }
}
