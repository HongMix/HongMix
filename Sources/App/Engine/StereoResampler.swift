import AudioToolbox
import Foundation

/// Interleaved stereo float from an interface's rate to 48 kHz, one CoreAudio callback at a time
/// (tests/resampler). Everything is allocated in init: `process` runs on the I/O thread and must not allocate
/// (AVAudioConverter's input block did, per callback, which can click under memory pressure).
final class StereoResampler {
    /// Fill `frames` interleaved stereo samples here, then call `process`.
    let input: UnsafeMutablePointer<Float>
    private let output: UnsafeMutablePointer<Float>
    private let outCapacity: Int
    private var converter: AudioConverterRef?
    private var pending = 0                            // frames in `input` not yet handed to the converter

    private static let noMoreInput: OSStatus = 1       // our own "ran dry for this callback" (not an error)

    init?(from rate: Double, maxFrames: Int) {
        func stereo(_ r: Double) -> AudioStreamBasicDescription {
            AudioStreamBasicDescription(mSampleRate: r, mFormatID: kAudioFormatLinearPCM,
                                        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                        mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
                                        mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        }
        var src = stereo(rate), dst = stereo(48000)
        var conv: AudioConverterRef?
        guard AudioConverterNew(&src, &dst, &conv) == noErr, let conv else { return nil }
        converter = conv
        input = .allocate(capacity: maxFrames * 2)
        outCapacity = Int(Double(maxFrames) * 48000 / rate) + 64
        output = .allocate(capacity: outCapacity * 2)
    }

    deinit {
        if let c = converter { AudioConverterDispose(c) }
        input.deallocate()
        output.deallocate()
    }

    /// I/O thread: converts the `frames` in `input` and hands the 48 kHz result to `write` (may be 0 frames).
    func process(frames: Int, write: (UnsafePointer<Float>, Int) -> Void) {
        guard let conv = converter, frames > 0 else { return }
        pending = frames
        var packets = UInt32(outCapacity)
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2,
                                   mDataByteSize: UInt32(outCapacity * 8), mData: output))
        let st = AudioConverterFillComplexBuffer(conv, { _, ioPackets, ioData, _, user in
            let me = Unmanaged<StereoResampler>.fromOpaque(user!).takeUnretainedValue()
            guard me.pending > 0 else { ioPackets.pointee = 0; return StereoResampler.noMoreInput }
            ioData.pointee.mBuffers = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(me.pending * 8), mData: me.input)
            ioPackets.pointee = UInt32(me.pending)
            me.pending = 0
            return noErr
        }, Unmanaged.passUnretained(self).toOpaque(), &packets, &list, nil)
        guard st == noErr || st == Self.noMoreInput, packets > 0 else { return }
        write(output, Int(packets))
    }
}
