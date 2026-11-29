import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation
import os

/// One CoreAudio capture per audio interface, shared by every audio input that uses channels of it
/// (for example 3 strips for 1/2, 3/4 and 5/6 of a 6-channel interface, or only 13/14 of a USB mixer).
/// The interface is opened once with all its input channels (AUHAL); each subscriber gets its pair or mono
/// channel as 48 kHz interleaved stereo. Interfaces running at another rate are converted per subscriber.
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
    /// (called on the CoreAudio I/O thread). Returns an error text, or nil when running.
    func subscribe(id: UUID, uid: String, pick: AudioChannelPick,
                   write: @escaping (UnsafePointer<Float>, Int) -> Void) -> String? {
        let key = uid.isEmpty ? (Self.defaultInputUID() ?? "") : uid
        guard let dev = Self.deviceID(uid: key) else { return L("장치가 연결되지 않음") }
        lock.lock(); defer { lock.unlock() }
        unsubscribeLocked(id)
        var cap = captures[key]
        if let c = cap, c.deviceID != dev || !c.alive {      // the interface was unplugged / replugged: open again
            let moved = c.takeSubscribers()
            c.close()
            cap = nil
            captures[key] = nil
            if let n = Capture(device: dev) {
                for (sid, s) in moved { n.add(sid, pick: s.pick, write: s.write) }
                captures[key] = n
                cap = n
            }
        }
        if cap == nil {
            guard let n = Capture(device: dev) else { return L("오디오 장치를 열 수 없음 — 다시 시도 중") }
            captures[key] = n
            cap = n
        }
        cap!.add(id, pick: pick.clamped(channels: cap!.channels), write: write)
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
            let write: (UnsafePointer<Float>, Int) -> Void
            let converter: AVAudioConverter?          // device rate → 48 kHz (nil: already 48 kHz)
            let inBuf: AVAudioPCMBuffer?
            let outBuf: AVAudioPCMBuffer?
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
        }

        deinit {
            close()
            scratch.deallocate()
            for p in channelPtrs { UnsafeMutablePointer(mutating: p).deallocate() }
            free(bufferList.unsafeMutablePointer)
        }

        func close() {
            guard let u = unit else { return }
            unit = nil
            AudioOutputUnitStop(u)
            AudioUnitUninitialize(u)
            AudioComponentInstanceDispose(u)
        }

        func add(_ id: UUID, pick: AudioChannelPick, write: @escaping (UnsafePointer<Float>, Int) -> Void) {
            var conv: AVAudioConverter?, inBuf: AVAudioPCMBuffer?, outBuf: AVAudioPCMBuffer?
            if abs(rate - 48000) > 0.5,
               let fi = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: true),
               let fo = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: true) {
                conv = AVAudioConverter(from: fi, to: fo)
                inBuf = AVAudioPCMBuffer(pcmFormat: fi, frameCapacity: AVAudioFrameCount(maxFrames))
                outBuf = AVAudioPCMBuffer(pcmFormat: fo, frameCapacity: AVAudioFrameCount(Double(maxFrames) * 48000 / rate + 64))
            }
            os_unfair_lock_lock(&subLock)
            subs[id] = Sub(pick: pick, write: write, converter: conv, inBuf: inBuf, outBuf: outBuf)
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
            guard st == noErr else { return st }
            os_unfair_lock_lock(&subLock)
            for s in subs.values {
                if let conv = s.converter, let inBuf = s.inBuf, let outBuf = s.outBuf, let ip = inBuf.floatChannelData?[0] {
                    s.pick.fill(ip, from: channelPtrs, frames: n)
                    inBuf.frameLength = AVAudioFrameCount(n)
                    outBuf.frameLength = 0
                    var given = false
                    _ = conv.convert(to: outBuf, error: nil) { _, status in
                        if given { status.pointee = .noDataNow; return nil }
                        given = true
                        status.pointee = .haveData
                        return inBuf
                    }
                    if outBuf.frameLength > 0, let op = outBuf.floatChannelData?[0] { s.write(op, Int(outBuf.frameLength)) }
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
