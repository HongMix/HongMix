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
    /// the I/O thread) when the capture stops delivering: render errors, no callbacks, or a changed sample rate;
    /// subscribe again.
    /// `id` names this one subscription, not the input: use a new one per subscribe. A replaced input (the same
    /// input ID, e.g. other channels picked) subscribes before the old one has stopped, and the old one's
    /// unsubscribe must not take the new subscription with it.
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
            captures[key] = nil
            cap = Capture(device: dev)
            if let n = cap {
                captures[key] = n
                for (sid, s) in moved { n.add(sid, pick: s.pick.clamped(channels: n.channels), failed: s.failed, write: s.write) }
            } else if !moved.isEmpty {
                // they were still subscribed to the closed capture: without this they'd stay RUNNING and silent
                for (sid, _) in moved { owners[sid] = nil }
                let calls = moved.values.map(\.failed)
                DispatchQueue.global(qos: .userInitiated).async { calls.forEach { $0() } }
            }
        } else if cap == nil {
            cap = Capture(device: dev)
            if let n = cap { captures[key] = n }
        }
        guard let c = cap else { return L("오디오 장치를 열 수 없음 — 다시 시도 중") }
        c.add(id, pick: pick.clamped(channels: c.channels), failed: failed, write: write)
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

    /// Open interfaces and their subscriber counts (tests, diagnostics).
    var openCaptures: [String: Int] {
        lock.lock(); defer { lock.unlock() }
        return captures.mapValues(\.subscribers)
    }

    // MARK: One open interface

    final class Capture {
        typealias Sub = AudioHubRoute

        static let frameLimit = 16384
        let deviceID: AudioDeviceID
        private(set) var channels = 0
        private var rate: Double = 48000
        private var unit: AudioUnit?
        private var maxFrames = 4096
        private var bufferList: UnsafeMutableAudioBufferListPointer
        private var channelPtrs: [UnsafePointer<Float>] = []
        private let scratch: UnsafeMutablePointer<Float>     // one subscriber's stereo, 48 kHz path
        private let routes = AudioHubRoutes()
        /// Render errors in a row / callbacks so far (I/O thread writes, the health timer reads; raw pointers,
        /// no Swift exclusivity).
        private let errorRun = UnsafeMutablePointer<Int>.allocate(capacity: 1)
        private let ticks = UnsafeMutablePointer<Int>.allocate(capacity: 1)
        private var lastTicks = -1, quietSeconds = 0       // health queue
        private var health: DispatchSourceTimer?
        private var rateListener: AudioObjectPropertyListenerBlock?
        private static let healthQueue = DispatchQueue(label: "audio.hub.health", qos: .utility)
        private let brokenLock = NSLock()
        private var isBroken = false                       // brokenLock
        /// Stopped delivering (render errors in a row, no callbacks, or the interface's rate changed): reopen, don't reuse.
        var broken: Bool {
            brokenLock.lock(); defer { brokenLock.unlock() }
            return isBroken
        }
        var subscribers: Int { routes.count }

        var alive: Bool {
            var v: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsAlive,
                                                  mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            return AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &v) == noErr && v != 0
        }

        init?(device: AudioDeviceID) {
            deviceID = device
            errorRun.pointee = 0
            ticks.pointee = 0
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
            // An interface set to a bigger I/O buffer than the unit's slice (e.g. 8192 frames) asks for more frames
            // per callback than the buffers below hold: every render would fail. Size them for the device.
            var bf: UInt32 = 0
            var bs = u32
            var ba = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
                                                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            if AudioObjectGetPropertyData(device, &ba, 0, nil, &bs, &bf) == noErr, Int(bf) > maxFrames {
                var want = UInt32(min(Int(bf), Capture.frameLimit))
                if AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &want, u32) == noErr {
                    maxFrames = Int(want)
                }
            }
            free(bufferList.unsafeMutablePointer)
            bufferList = AudioBufferList.allocate(maximumBuffers: channels)
            for c in 0..<channels {
                let p = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
                p.initialize(repeating: 0, count: maxFrames)
                bufferList[c] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(maxFrames * 4), mData: p)
                channelPtrs.append(UnsafePointer(p))
            }
            var cb = AURenderCallbackStruct(inputProc: { refCon, flags, ts, bus, frames, _ in
                Unmanaged<Capture>.fromOpaque(refCon).takeUnretainedValue().render(flags, ts, bus, frames)
            }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
            guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &cb,
                                       UInt32(MemoryLayout<AURenderCallbackStruct>.size)) == noErr,
                  AudioUnitInitialize(unit) == noErr, AudioOutputUnitStart(unit) == noErr else { close(); return nil }
            watchHealth()
        }

        /// Without this a strip stays RUNNING while silent: another app changing the interface's rate, an
        /// overloaded device (AudioUnitRender fails on every callback), or a device that stopped calling back
        /// (replugged under the same ID, taken over in hog mode) and nothing reopened it.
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
                guard let self else { return }
                self.routes.prune()
                let n = self.ticks.pointee
                if n == self.lastTicks { self.quietSeconds += 1 } else { self.quietSeconds = 0; self.lastTicks = n }
                // ~0.2 s of failed callbacks, or none at all for 3 s (an input unit calls back while it runs)
                if self.errorRun.pointee > 20 || self.quietSeconds >= 3 { self.fail() }
            }
            t.resume()
            health = t
        }

        /// Health queue: tell every subscriber once; their reopen subscribes again and gets a fresh capture.
        private func fail() {
            brokenLock.lock()
            let first = !isBroken
            isBroken = true
            brokenLock.unlock()
            guard first else { return }
            AppLog.warn("Audio interface stopped delivering (render errors, no callbacks or a changed sample rate): reopening")
            routes.failedCalls.forEach { $0() }
        }

        deinit {
            close()
            errorRun.deallocate()
            ticks.deallocate()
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
            routes.set(id, Sub(pick: pick, failed: failed, write: write, resampler: rs))
        }

        /// Returns how many subscribers are left.
        func remove(_ id: UUID) -> Int { routes.remove(id) }

        func takeSubscribers() -> [UUID: Sub] { routes.takeAll() }

        /// CoreAudio I/O thread: no allocation, no waiting lock, no logging.
        private func render(_ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, _ ts: UnsafePointer<AudioTimeStamp>,
                            _ bus: UInt32, _ frames: UInt32) -> OSStatus {
            ticks.pointee &+= 1
            guard let u = unit else { return noErr }
            let n = Int(frames)
            // more than the buffers hold: count it as a failure so the health timer reopens with bigger buffers
            guard n <= maxFrames else { errorRun.pointee += 1; return noErr }
            for c in 0..<channels { bufferList[c].mDataByteSize = UInt32(n * 4) }
            let st = AudioUnitRender(u, flags, ts, bus, UInt32(n), bufferList.unsafeMutablePointer)
            guard st == noErr else { errorRun.pointee += 1; return st }
            errorRun.pointee = 0
            routes.deliver(channelPtrs, frames: n, scratch: scratch)
            return noErr
        }
    }
}
