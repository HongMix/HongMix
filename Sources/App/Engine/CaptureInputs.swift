import Foundation
import AppKit
import AVFoundation
import CoreVideo
import CoreMedia
import ScreenCaptureKit
import WebKit
import Metal
import IOSurface
import os

// MARK: - Desktop / window capture (ScreenCaptureKit)

/// Shareable displays and windows for the Add Input window.
struct CaptureTargets {
    struct Display: Identifiable, Hashable {
        let id: UInt32
        let name: String
    }
    struct Window: Identifiable, Hashable {
        let id: UInt32
        let app: String
        let title: String
    }
    var displays: [Display] = []
    var windows: [Window] = []

    /// QC only (HONGMIX_QC_NO_SCREEN_CAPTURE=1, set by test launches of the QC copy): no ScreenCaptureKit call and
    /// no permission request anywhere, so a test copy never shows the Screen Recording alert. The shipped app never sets it.
    static let qcNoScreenCapture = ProcessInfo.processInfo.environment["HONGMIX_QC_NO_SCREEN_CAPTURE"] == "1"

    static func load(_ done: @escaping (CaptureTargets, String?) -> Void) {
        if qcNoScreenCapture { DispatchQueue.main.async { done(CaptureTargets(), nil) }; return }
        // onScreenWindowsOnly must be false: windows on another desktop or in a full-screen Space
        // (e.g. Chrome in full screen) are not "on screen" and were missing from the list.
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: false) { content, error in
            var t = CaptureTargets()
            if let c = content {
                t.displays = c.displays.enumerated().map { item in
                    Display(id: item.element.displayID,
                            name: Lf("디스플레이 %@ (%@×%@)", "\(item.offset + 1)", "\(item.element.width)", "\(item.element.height)"))
                }
                // Normal app windows only (layer 0): drops menu bar items, widgets, Notification Center.
                t.windows = c.windows
                    .filter { $0.windowLayer == 0 && ($0.title ?? "").isEmpty == false
                              && ($0.owningApplication?.applicationName ?? "").isEmpty == false
                              && $0.frame.width > 80 && $0.frame.height > 60 }
                    .sorted { a, b in
                        if a.isOnScreen != b.isOnScreen { return a.isOnScreen }
                        return (a.owningApplication?.applicationName ?? "")
                            .localizedCaseInsensitiveCompare(b.owningApplication?.applicationName ?? "") == .orderedAscending
                    }
                    .map { Window(id: $0.windowID, app: $0.owningApplication?.applicationName ?? "", title: $0.title ?? "") }
            }
            DispatchQueue.main.async {
                done(t, error.map { _ in L("화면 기록 권한이 필요합니다: 시스템 설정 → 개인정보 보호 및 보안 → 화면 및 시스템 오디오 녹음") })
            }
        }
    }
}

private final class ScreenStreamOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    weak var owner: ScreenCaptureInput?

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]],
           let raw = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: raw), status != .complete {
            return
        }
        if let pb = CMSampleBufferGetImageBuffer(sampleBuffer) { owner?.video.store(pb) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        owner?.streamStopped(stream, error: error)
    }
}

/// Sound of a Desktop Capture input. Runs on its own SCStream (audio only, tiny ignored video) so a
/// sound problem never interrupts the picture, and the filter can be app-based rather than window-based.
/// All state is touched only on the stream's audio queue.
private final class ScreenAudioOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    weak var owner: ScreenCaptureInput?
    /// Reused AudioBufferList storage and interleaved scratch: grown on the first buffers only,
    /// then no allocation in steady state.
    private var ablStorage: UnsafeMutableRawPointer?
    private var ablCapacity = 0
    private var scratch: UnsafeMutablePointer<Float>?
    private var scratchFrames = 0
    private var reportedFormat = false

    deinit {
        ablStorage?.deallocate()
        scratch?.deallocate()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        // The audio stream also delivers (2×2, 1 fps) screen frames; they are only there to keep SCK quiet.
        guard type == .audio, sampleBuffer.isValid, let owner = owner,
              let fmt = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee else { return }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        let channels = Int(asbd.mChannelsPerFrame)
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let bits = Int(asbd.mBitsPerChannel)
        guard frames > 0, channels > 0, asbd.mFormatID == kAudioFormatLinearPCM,
              (isFloat && bits == 32) || (!isFloat && bits == 16),
              abs(asbd.mSampleRate - 48000) < 1 else {
            // The mixer runs at 48 kHz float; SCK honours the requested format, so this is only a guard.
            if !reportedFormat {
                reportedFormat = true
                owner.audioFormatUnsupported(Lf("오디오 형식을 지원하지 않음 (%@ Hz)", "\(Int(asbd.mSampleRate))"))
            }
            return
        }

        // Ask for the needed AudioBufferList size once per layout (non-interleaved = one buffer per channel).
        var needed = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: &needed, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
        guard needed > 0 else { return }
        if needed > ablCapacity {
            ablStorage?.deallocate()
            ablStorage = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: 16)
            ablCapacity = needed
        }
        guard let storage = ablStorage else { return }
        let abl = storage.bindMemory(to: AudioBufferList.self, capacity: 1)
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: abl, bufferListSize: needed,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &block) == noErr
        else { return }

        if frames > scratchFrames {
            scratch?.deallocate()
            scratch = UnsafeMutablePointer<Float>.allocate(capacity: frames * 2)
            scratchFrames = frames
        }
        guard let out = scratch else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(abl)
        let interleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        // Sample `ch` of frame `i`, whatever the layout. Channels beyond 2 are dropped, mono is doubled.
        func sample(_ ch: Int, _ i: Int) -> Float {
            let c = min(ch, channels - 1)
            let buf: AudioBuffer
            let index: Int
            if interleaved {
                guard buffers.count > 0 else { return 0 }
                buf = buffers[0]; index = i * channels + c
            } else {
                guard c < buffers.count else { return 0 }
                buf = buffers[c]; index = i
            }
            guard let data = buf.mData, (index + 1) * (bits / 8) <= Int(buf.mDataByteSize) else { return 0 }
            return isFloat ? data.assumingMemoryBound(to: Float.self)[index]
                           : Float(data.assumingMemoryBound(to: Int16.self)[index]) / 32768
        }
        if isFloat && !interleaved && channels >= 2 && buffers.count >= 2,
           let l = buffers[0].mData?.assumingMemoryBound(to: Float.self),
           let r = buffers[1].mData?.assumingMemoryBound(to: Float.self),
           Int(buffers[0].mDataByteSize) >= frames * 4, Int(buffers[1].mDataByteSize) >= frames * 4 {
            // Common SCK case: planar Float32 stereo.
            for i in 0..<frames { out[i * 2] = l[i]; out[i * 2 + 1] = r[i] }
        } else {
            for i in 0..<frames { out[i * 2] = sample(0, i); out[i * 2 + 1] = sample(1, i) }
        }
        owner.noteAudioFrame()
        owner.audio.write(out, frames: frames)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        owner?.audioStreamStopped(stream, error: error)
    }
}

final class ScreenCaptureInput: InputSource {
    private var stream: SCStream?
    private let output = ScreenStreamOutput()
    private let queue = DispatchQueue(label: "screen.capture", qos: .userInteractive)
    /// The input is supposed to be capturing (cleared by stop()) — drives the permission retry.
    private var active = false
    private var retryScheduled = false
    /// Capture is running: ScreenCaptureKit only sends frames when the picture changes, so a still
    /// screen must not count as "signal lost" (that showed black / No Signal until the screen moved).
    private let runLock = NSLock()
    private var _running = false
    private var running: Bool {
        get { runLock.lock(); defer { runLock.unlock() }; return _running }
        set { runLock.lock(); _running = newValue; runLock.unlock() }
    }
    override var linkAlive: Bool { running }
    /// macOS shows its own Screen Recording prompt once per launch at most.
    private static var askedThisLaunch = false

    // Sound (config.captureAudio). Separate stream, guarded by `queue` like `stream`.
    private var audioStream: SCStream?
    private let audioOutput = ScreenAudioOutput()
    private let audioQueue = DispatchQueue(label: "screen.capture.audio", qos: .userInteractive)
    private var audioRetryScheduled = false              // main
    /// Status shown while the picture runs (main); audio notes are appended to it.
    private var videoLabel = ""
    private var audioLabel = ""                          // main: "Sound: …" while the sound runs
    /// Bundle ID of the captured window's app ("" for display capture), for the UI's
    /// "Relaunch Chrome" hint (see ChromeKeepAlive.needsRelaunch). Set on main.
    private(set) var capturedAppBundleID = ""

    /// Without Screen Recording permission: ask macOS once (prompt + adds HongMix to the list),
    /// then keep retrying, so the input starts by itself as soon as the operator switches it on —
    /// no need to delete and re-add the input.
    private func waitForPermission(_ detail: String?) {
        if !ScreenCaptureInput.askedThisLaunch && !CaptureTargets.qcNoScreenCapture {
            ScreenCaptureInput.askedThisLaunch = true
            DispatchQueue.main.async { _ = CGRequestScreenCaptureAccess() }
        }
        var msg = L("화면 기록 권한이 필요합니다 (시스템 설정 → 개인정보 보호 및 보안 → 화면 및 시스템 오디오 녹음 → HongMix 켜기). 켠 뒤 HongMix를 다시 실행하세요.")
        if let d = detail, !d.isEmpty { msg += " · " + d }
        postStatus(Int32(MC_STATE_ERROR), msg)
        scheduleRetry()
    }

    /// macOS stopped the stream (screen locked, display changed, "Stop" in the menu-bar sharing item,
    /// capture service restarted …). Before, the input stayed dead until it was removed and re-added.
    fileprivate func streamStopped(_ s: SCStream, error: Error) {
        let mine = queue.sync { () -> Bool in
            guard stream === s else { return false }
            stream = nil
            return true
        }
        guard mine else { return }
        running = false
        postStatus(Int32(MC_STATE_ERROR), Lf("캡처 중지됨: %@ — 다시 시작합니다", "\(error.localizedDescription)"))
        scheduleRetry(after: 2)
    }

    private func scheduleRetry(after delay: Double = 3) {
        DispatchQueue.main.async {
            guard self.active, !self.retryScheduled else { return }
            self.retryScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self else { return }
                self.retryScheduled = false
                if self.active && self.queue.sync(execute: { self.stream == nil }) { self.begin(retry: true) }
            }
        }
    }

    override func start() {
        active = true
        begin()
    }

    private func begin(retry: Bool = false) {
        guard queue.sync(execute: { stream == nil }) else { return }
        // Check silently first: every ScreenCaptureKit call without permission makes macOS show
        // its "would like to record" alert again. Retries only poll this (no alert).
        // (QC flag: as without permission, even when this copy has it, so no ScreenCaptureKit call is made)
        guard !CaptureTargets.qcNoScreenCapture, CGPreflightScreenCaptureAccess() else {
            waitForPermission(nil)
            return
        }
        output.owner = self
        let wantDisplay = config.screenDisplayID
        let wantWindow = config.screenWindowID
        let fps = max(1, min(60, config.captureFPS))
        let cursor = config.showCursor
        if !retry { postStatus(Int32(MC_STATE_CONNECTING), L("화면 캡처 준비 중")) }     // a retry keeps the reason on the input
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [weak self] content, error in
            guard let self = self else { return }
            guard let content = content else {
                // Permission missing (or not yet effective): show the real reason and keep retrying.
                let granted = CGPreflightScreenCaptureAccess()
                let reason = error.map { "\($0.localizedDescription)" }
                if granted {
                    self.postStatus(Int32(MC_STATE_ERROR), Lf("화면 목록을 가져오지 못함: %@ — 다시 시도 중", reason ?? "-"))
                    self.scheduleRetry()
                } else {
                    self.waitForPermission(reason)
                }
                return
            }
            let filter: SCContentFilter
            var pixelW = 1920, pixelH = 1080
            var label = ""
            // 3.0.2: the chosen window or display is not there: never another one instead (the operator's screen went on air)
            if wantWindow != 0 ? !content.windows.contains(where: { $0.windowID == wantWindow })
                               : wantDisplay != 0 && !content.displays.contains(where: { $0.displayID == wantDisplay }) {
                self.postStatus(Int32(MC_STATE_ERROR), L("캡처할 화면/창을 찾을 수 없음"))
                self.scheduleRetry()
                return
            }
            if wantWindow != 0, let w = content.windows.first(where: { $0.windowID == wantWindow }) {
                filter = SCContentFilter(desktopIndependentWindow: w)
                pixelW = Int(w.frame.width * 2)
                pixelH = Int(w.frame.height * 2)
                label = "\(w.owningApplication?.applicationName ?? "") — \(w.title ?? "")"
                let owner = w.owningApplication?.bundleIdentifier ?? ""
                DispatchQueue.main.async { self.capturedAppBundleID = owner }
            } else if let d = content.displays.first(where: { $0.displayID == wantDisplay }) ?? content.displays.first {
                filter = SCContentFilter(display: d, excludingWindows: [])
                if let mode = CGDisplayCopyDisplayMode(d.displayID) {
                    pixelW = mode.pixelWidth
                    pixelH = mode.pixelHeight
                } else {
                    pixelW = d.width * 2
                    pixelH = d.height * 2
                }
                label = Lf("디스플레이 %@×%@", "\(d.width)", "\(d.height)")
            } else {
                self.postStatus(Int32(MC_STATE_ERROR), L("캡처할 화면/창을 찾을 수 없음"))
                self.scheduleRetry()        // no display now (asleep, unplugged): one may come back
                return
            }
            // keep within 4K to bound GPU/memory cost
            let scale = min(1.0, 3840.0 / Double(max(pixelW, 1)), 2160.0 / Double(max(pixelH, 1)))
            let cfg = SCStreamConfiguration()
            cfg.width = max(2, Int(Double(pixelW) * scale) & ~1)
            cfg.height = max(2, Int(Double(pixelH) * scale) & ~1)
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            cfg.showsCursor = cursor
            cfg.queueDepth = 5
            let s = SCStream(filter: filter, configuration: cfg, delegate: self.output)
            do {
                try s.addStreamOutput(self.output, type: .screen, sampleHandlerQueue: self.queue)
            } catch {
                self.postStatus(Int32(MC_STATE_ERROR), Lf("캡처 출력 추가 실패: %@", "\(error.localizedDescription)"))
                return
            }
            self.queue.sync { self.stream = s }     // recorded before start so a fast failure can clear it
            s.startCapture { err in
                if let err = err {
                    self.postStatus(Int32(MC_STATE_ERROR), Lf("캡처 시작 실패: %@", "\(err.localizedDescription)"))
                    self.queue.async { if self.stream === s { self.stream = nil } }
                    if !CGPreflightScreenCaptureAccess() { self.waitForPermission(err.localizedDescription) } else { self.scheduleRetry() }
                } else {
                    self.running = true
                    self.postStatus(Int32(MC_STATE_RUNNING), label)
                    DispatchQueue.main.async {
                        self.videoLabel = label
                        guard self.config.captureAudio else { return }
                        // The picture restarted on its own: the sound stream may still be running.
                        if self.queue.sync(execute: { self.audioStream != nil }), !self.audioLabel.isEmpty {
                            self.postStatus(Int32(MC_STATE_RUNNING), label + " · " + self.audioLabel)
                        } else {
                            self.beginAudio()
                        }
                    }
                }
            }
        }
    }

    // MARK: Sound

    /// Starts the audio-only stream (main thread). SCK's audio filtering is per application
    /// (WWDC22 "Meet ScreenCaptureKit": a single-window filter yields all audio of the window's app),
    /// so the filter is built from apps, not windows:
    ///  • display capture → every app except HongMix (plus excludesCurrentProcessAudio) = whole Mac;
    ///  • window capture  → only the window's owning app, on any display, so the sound keeps flowing
    ///    while the window is minimised, covered or on another Space.
    private func beginAudio() {
        guard active, config.captureAudio, !CaptureTargets.qcNoScreenCapture, queue.sync(execute: { audioStream == nil }) else { return }
        audioOutput.owner = self
        let wantDisplay = config.screenDisplayID
        let wantWindow = config.screenWindowID
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [weak self] content, error in
            guard let self = self else { return }
            guard let content = content else {
                self.audioNote(Lf("오디오 캡처 시작 실패: %@", error?.localizedDescription ?? "-"), retry: true)
                return
            }
            let me = Bundle.main.bundleIdentifier ?? "com.hongseunghoon.HongMix"
            let display = content.displays.first(where: { $0.displayID == wantDisplay }) ?? content.displays.first
            let filter: SCContentFilter
            let what: String
            if wantWindow != 0 {
                guard let w = content.windows.first(where: { $0.windowID == wantWindow }),
                      let app = w.owningApplication else {
                    self.audioNote(L("오디오: 이 창의 앱을 알 수 없어 소리를 캡처할 수 없음"), retry: false)
                    return
                }
                if app.bundleIdentifier == me {
                    self.audioNote(L("HongMix 자신의 창은 소리를 캡처하지 않습니다 (되먹임 방지)"), retry: false)
                    return
                }
                if let d = display {
                    filter = SCContentFilter(display: d, including: [app], exceptingWindows: [])
                } else {
                    // No SCDisplay (all displays asleep/locked): the window filter is also app-level audio.
                    filter = SCContentFilter(desktopIndependentWindow: w)
                }
                what = Lf("소리: %@", app.applicationName)
            } else {
                guard let d = display else {
                    self.audioNote(L("오디오: 디스플레이를 찾을 수 없음"), retry: true)
                    return
                }
                // HongMix and its helper processes (embedded browser) must never be captured → no feedback.
                let ours = content.applications.filter { $0.bundleIdentifier == me || $0.bundleIdentifier.hasPrefix(me + ".") }
                filter = SCContentFilter(display: d, excludingApplications: ours, exceptingWindows: [])
                what = L("소리: Mac 전체 (HongMix 제외)")
            }
            let cfg = SCStreamConfiguration()
            cfg.capturesAudio = true
            cfg.sampleRate = 48000
            cfg.channelCount = 2
            cfg.excludesCurrentProcessAudio = true
            // Video can't be switched off on macOS 14; keep it negligible.
            cfg.width = 2
            cfg.height = 2
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            cfg.queueDepth = 3
            cfg.showsCursor = false
            let s = SCStream(filter: filter, configuration: cfg, delegate: self.audioOutput)
            do {
                try s.addStreamOutput(self.audioOutput, type: .audio, sampleHandlerQueue: self.audioQueue)
                // Without a screen output SCK logs "stream output NOT found" for every dropped frame.
                try s.addStreamOutput(self.audioOutput, type: .screen, sampleHandlerQueue: self.audioQueue)
            } catch {
                self.audioNote(Lf("오디오 캡처 시작 실패: %@", "\(error.localizedDescription)"), retry: false)
                return
            }
            let claimed = self.queue.sync { () -> Bool in
                guard self.active, self.audioStream == nil else { return false }
                self.audioStream = s
                return true
            }
            guard claimed else { return }
            s.startCapture { err in
                if let err = err {
                    self.queue.async { if self.audioStream === s { self.audioStream = nil } }
                    self.audioNote(Lf("오디오 캡처 시작 실패: %@", "\(err.localizedDescription)"), retry: true)
                    return
                }
                // stop() may have run while starting.
                if !self.queue.sync(execute: { self.audioStream === s }) { s.stopCapture { _ in }; return }
                self.noteAudioTrack(true)
                DispatchQueue.main.async {
                    self.audioLabel = what
                    if self.running { self.postStatus(Int32(MC_STATE_RUNNING), self.videoLabel + " · " + what) }
                }
            }
        }
    }

    /// Audio problems never stop the picture: show them next to the running label and retry the sound only.
    private func audioNote(_ message: String, retry: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.active else { return }
            if self.running { self.postStatus(Int32(MC_STATE_RUNNING), self.videoLabel + " · " + message) }
            guard retry, !self.audioRetryScheduled else { return }
            self.audioRetryScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self = self else { return }
                self.audioRetryScheduled = false
                self.beginAudio()
            }
        }
    }

    fileprivate func audioStreamStopped(_ s: SCStream, error: Error) {
        let mine = queue.sync { () -> Bool in
            guard audioStream === s else { return false }
            audioStream = nil
            return true
        }
        guard mine else { return }
        audio.clear()
        DispatchQueue.main.async { self.audioLabel = "" }
        audioNote(Lf("오디오 캡처 중지됨: %@ — 다시 시작합니다", "\(error.localizedDescription)"), retry: true)
    }

    fileprivate func audioFormatUnsupported(_ message: String) {
        audioNote(message, retry: false)
    }

    override func stop() {
        active = false
        running = false
        let (s, a) = queue.sync { () -> (SCStream?, SCStream?) in
            let pair = (stream, audioStream)
            stream = nil
            audioStream = nil
            return pair
        }
        s?.stopCapture { _ in }
        a?.stopCapture { _ in }
        video.clear()
        audio.clear()
    }
}

// MARK: - Web browser input (WKWebView rendered off-screen)

/// When a WebKit page that could not be loaded is tried again.
enum PageRetry {
    /// 2, 4, 8, 16, then every 30 s.
    static func delay(fails: Int) -> Double { min(30, Double(2 << min(max(0, fails), 4))) }
    /// Not a failure: the page went somewhere else meanwhile (-999), or WebKit handed the address to a download or a player (102, 204).
    static func isFailure(_ e: NSError) -> Bool {
        !(e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled) && !(e.domain == "WebKitErrorDomain" && (e.code == 102 || e.code == 204))
    }
}

private final class BrowserNavDelegate: NSObject, WKNavigationDelegate {
    weak var owner: BrowserInput?

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        owner?.pageLoaded(webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        owner?.pageFailed(webView, error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        owner?.pageFailed(webView, error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { owner?.pageCrashed(webView) }
}

/// Page audio → mixer. The injected script reroutes every <video>/<audio> element through Web Audio
/// and everything the page's own AudioContext plays
/// (so nothing plays on the Mac's speakers, like vMix) and posts 48 kHz stereo PCM as base64 Int16.
private final class BrowserAudioBridge: NSObject, WKScriptMessageHandler {
    weak var owner: BrowserInput?
    private var scratch = [Float]()

    static let script = """
    (() => {
      if (window.__bmAudio) return; window.__bmAudio = true;
      const AC = window.AudioContext || window.webkitAudioContext; if (!AC) return;
      let ctx; try { ctx = new AC({ sampleRate: 48000 }); } catch (e) { ctx = new AC(); }
      const proc = ctx.createScriptProcessor(2048, 2, 2);
      const mute = ctx.createGain(); mute.gain.value = 0;
      proc.connect(mute); mute.connect(ctx.destination);
      window.__bmStats = { calls: 0, posts: 0, hooked: 0, err: '' };
      window.__bmCtx = ctx;
      proc.onaudioprocess = (e) => {
        window.__bmStats.calls++;
        unstick();
        const b = e.inputBuffer, L = b.getChannelData(0), R = b.numberOfChannels > 1 ? b.getChannelData(1) : L;
        const n = L.length; let peak = 0;
        const s = new Int16Array(n * 2);
        for (let i = 0; i < n; i++) {
          let l = L[i], r = R[i];
          const a = Math.abs(l) + Math.abs(r); if (a > peak) peak = a;
          l = l < -1 ? -1 : l > 1 ? 1 : l; r = r < -1 ? -1 : r > 1 ? 1 : r;
          s[2 * i] = l * 32767; s[2 * i + 1] = r * 32767;
        }
        if (peak < 1e-6) return;
        const u8 = new Uint8Array(s.buffer); let bin = '';
        for (let i = 0; i < u8.length; i += 4096) bin += String.fromCharCode.apply(null, u8.subarray(i, i + 4096));
        try { window.webkit.messageHandlers.bmAudio.postMessage({ r: ctx.sampleRate, d: btoa(bin) }); window.__bmStats.posts++; }
        catch (e) { window.__bmStats.err = String(e); }
      };
      // Sound the page makes itself (its own AudioContext): what it connects to the speakers goes to a tap instead,
      // and from there into `ctx`, where everything is mixed. The tap keeps a silent path to the speakers, so the
      // page's context runs as usual.
      const connect = AudioNode.prototype.connect, disconnect = AudioNode.prototype.disconnect;
      const taps = new WeakMap();   // the page's context → tap (not the destination: WebKit may make that object anew)
      const tapFor = (dest) => {
        const pc = dest && dest.context;
        if (!(dest instanceof AudioDestinationNode) || pc === ctx || !pc.createMediaStreamDestination) return null;
        if (taps.has(pc)) return taps.get(pc);
        let tap = null;
        try {
          tap = pc.createGain(); tap.channelCount = 2; tap.channelCountMode = 'explicit';
          const out = pc.createMediaStreamDestination(), quiet = pc.createGain(); quiet.gain.value = 0;
          connect.call(tap, out); connect.call(tap, quiet); connect.call(quiet, dest);
          tap.__bmSource = ctx.createMediaStreamSource(out.stream);
          connect.call(tap.__bmSource, proc);
          window.__bmStats.hooked++;
          ctx.resume();
        } catch (e) { tap = null; window.__bmStats.err = String(e); }
        taps.set(pc, tap);
        return tap;
      };
      AudioNode.prototype.connect = function (to, ...rest) {
        const tap = tapFor(to);
        if (!tap) return connect.call(this, to, ...rest);
        connect.call(this, tap, ...rest);
        return to;
      };
      AudioNode.prototype.disconnect = function (...args) {
        if (args[0] instanceof AudioDestinationNode) { const tap = taps.get(args[0].context); if (tap) args[0] = tap; }
        return disconnect.apply(this, args);
      };
      const hooked = new WeakMap();   // element → its source in `ctx`
      const hook = (el) => {
        if (!el || hooked.has(el)) return; hooked.set(el, null);
        try { const src = elementSource.call(ctx, el); connect.call(src, proc); hooked.set(el, src); window.__bmStats.hooked++; }
        catch (e) { window.__bmStats.err = String(e); }   // the page took it first: its sound arrives through the tap
      };
      // An element has one source only. When the page asks for one we already took, it gets the same sound as a stream.
      const elementSource = AC.prototype.createMediaElementSource;
      AC.prototype.createMediaElementSource = function (el) {
        const src = hooked.get(el);
        if (!src || this === ctx) return elementSource.call(this, el);
        const out = ctx.createMediaStreamDestination();
        disconnect.call(src); connect.call(src, out);
        return this.createMediaStreamSource(out.stream);
      };
      const scan = () => document.querySelectorAll('video,audio').forEach(hook);
      document.addEventListener('play', (e) => { hook(e.target); ctx.resume(); }, true);
      new MutationObserver(scan).observe(document.documentElement, { childList: true, subtree: true });
      scan();
      setInterval(() => { if (ctx.state !== 'running') ctx.resume(); }, 1000);
      // WebKit now and then leaves a looping element standing at its start after a repeat: it says it plays, and nothing comes
      // any more (also in a page without this script). After 1 s without a step it is started again. Counted in sound blocks:
      // timers of a page nobody sees run only once a second.
      const still = new WeakMap(); let blocks = 0;
      const unstick = () => {
        if (++blocks % 6) return;                       // every quarter of a second
        const now = ctx.currentTime;
        document.querySelectorAll('video[loop],audio[loop]').forEach((el) => {
          const t = el.currentTime, w = still.get(el);
          if (el.paused || el.readyState < 3 || !(el.duration >= 1) || t > 0.3 || !(el.playbackRate > 0.2) || !w || w.t !== t) { still.set(el, { t, at: now }); return; }
          if (now - w.at < 1) return;
          w.at = now; window.__bmStats.restarts = (window.__bmStats.restarts || 0) + 1;
          el.pause(); el.currentTime = 0; const p = el.play(); if (p) p.catch(() => {});
        });
      };
    })();
    """

    func userContentController(_ uc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let owner = owner, let dict = message.body as? [String: Any], let b64 = dict["d"] as? String,
              let data = Data(base64Encoded: b64) else { return }
        let rate = (dict["r"] as? Double) ?? 48000
        let count = data.count / 2            // Int16 samples (interleaved stereo)
        guard count >= 2 else { return }
        let frames = count / 2
        if scratch.count < count { scratch = [Float](repeating: 0, count: count) }
        data.withUnsafeBytes { raw in
            let src = raw.bindMemory(to: Int16.self)
            for i in 0..<count { scratch[i] = Float(src[i]) / 32768 }
        }
        if abs(rate - 48000) < 1 {
            owner.noteAudioFrame()
            scratch.withUnsafeBufferPointer { owner.audio.write($0.baseAddress!, frames: frames) }
        } else {
            // simple linear resample to 48 kHz (only if WebKit ignored the requested rate)
            let outFrames = Int(Double(frames) * 48000 / rate)
            var out = [Float](repeating: 0, count: outFrames * 2)
            for o in 0..<outFrames {
                let pos = Double(o) * rate / 48000
                let i = min(frames - 1, Int(pos)), j = min(frames - 1, i + 1)
                let f = Float(pos - Double(i))
                out[2 * o] = scratch[2 * i] * (1 - f) + scratch[2 * j] * f
                out[2 * o + 1] = scratch[2 * i + 1] * (1 - f) + scratch[2 * j + 1] * f
            }
            owner.noteAudioFrame()
            out.withUnsafeBufferPointer { owner.audio.write($0.baseAddress!, frames: outFrames) }
        }
    }
}

/// Video: ScreenCaptureKit captures the browser's own (hidden) window on the GPU — real 60 fps
/// IOSurface frames instead of slow WebKit snapshots.
private final class BrowserStreamOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    weak var owner: BrowserInput?
    var onFailure: (() -> Void)?

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]],
           let raw = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: raw), status != .complete {
            return
        }
        if let pb = CMSampleBufferGetImageBuffer(sampleBuffer) { owner?.video.store(pb) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.onFailure?() }
    }
}

/// Off-screen browser window that can still take keyboard focus (borderless windows normally can't).
final class BrowserHostWindow: NSWindow {
    var onEscape: (() -> Void)?
    var onKeyChange: ((Bool) -> Void)?
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown && event.keyCode == 53 {   // Esc returns the keyboard to the switcher
            onEscape?()
            return
        }
        super.sendEvent(event)
    }
    override func becomeKey() {
        super.becomeKey()
        onKeyChange?(true)
    }
    override func resignKey() {
        super.resignKey()
        onKeyChange?(false)
    }
}

final class BrowserInput: InputSource {
    private let navDelegate = BrowserNavDelegate()
    private var window: BrowserHostWindow?
    /// vMix BrowserMouseEnabled / BrowserKeyboardEnabled: interact with the page from the Preview / Output monitors.
    @Published var mouseEnabled = true
    @Published var keyboardEnabled = true
    /// True while keystrokes go to the page (after clicking it in a monitor). Esc or clicking elsewhere ends it.
    @Published private(set) var keyboardFocused = false
    /// 3.0.2: the page has somewhere to go back / forward to (Back and Forward over Preview and Program). Main thread.
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    private var historyWatch: [NSKeyValueObservation] = []
    private(set) var webView: WKWebView?
    /// 3.0.2: the WebKit page's title → pageTitle (as Chromium reports it; the Remote Guests return status reads it)
    private var titleWatch: NSKeyValueObservation?
    private var timer: Timer?
    private var closeObserver: NSObjectProtocol?
    private let audioBridge = BrowserAudioBridge()
    private let streamOutput = BrowserStreamOutput()
    private var stream: SCStream?
    private let captureQueue = DispatchQueue(label: "browser.capture", qos: .userInteractive)
    /// Below the desktop picture: on screen for WindowServer/WebKit (no throttling), invisible to the user.
    private static let hiddenLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
    private var busy = false
    /// 2.9.5: bumped by stop(); a snapshot drawn off main stores its frame only if it is still the same run
    private let drawGen = OSAllocatedUnfairLock(initialState: 0)
    private var pool: CVPixelBufferPool?

    override var alphaPremultiplied: Bool { true }

    override func start() {
        DispatchQueue.main.async { self.startOnMain() }
    }

    // MARK: Embedded Chromium engine (preferred: no permissions, GPU frames, audio to the mixer)

    /// Handle of the embedded Chromium browser (nil = WebKit fallback).
    private var engine: OpaquePointer?
    private var offAir = false                       // main thread
    private var fixedFPS: Int32?                     // main thread; set by setFrameRate (Video Call director page)
    private static let offAirFPS: Int32 = 5
    private static var onAirFPS: Int32 { Int32(max(24, min(60, VideoSlot.programFPS.rounded(.up)))) }
    private var paintFPS: Int32 { fixedFPS ?? (offAir ? Self.offAirFPS : Self.onAirFPS) }

    /// A page nobody looks at (Video Call director / return feed): frames and sound are not copied anywhere.
    var headless = false
    /// Paint rate of the embedded engine (fps); the director page is only read through JS. Wins over the
    /// "light unseen inputs" rate, which would otherwise put it back to program rate when it is cut to.
    func setFrameRate(_ fps: Int) {
        DispatchQueue.main.async {
            self.fixedFPS = Int32(fps)
            if let e = self.engine { mc_web_set_fps(e, self.paintFPS) }
        }
    }

    /// Main thread (syncTitleUse, option "light unseen inputs"): a web page nobody sees paints at 5 fps instead of
    /// program rate (each paint is a Chromium raster + a GPU copy). Back in use, it repaints at once.
    func setOffAir(_ off: Bool) {
        guard config.kind == .browser, off != offAir else { return }
        offAir = off
        if let e = engine { mc_web_set_fps(e, paintFPS) }
    }
    var usesEngine: Bool { engine != nil }
    private var enginePool: CVPixelBufferPool?
    /// 2.9.2: while the page plays sound, its picture is held back this long so it lines up with the sound, which
    /// reaches the mix later (mixer cushion + output). Measured with a flash-and-beep page: sound ~85 ms behind the
    /// picture, a file input ~9 ms; ±30 ms run to run (Chromium). Pages without sound (graphics) are not delayed.
    static let soundPictureDelay = 0.080
    /// Picture/sound bookkeeping shared by Chromium's main-thread paints, its audio thread and the delay queue.
    /// An unfair lock (a few loads and stores inside, twice per frame): no NSLock object round trip.
    private struct AVState {
        var lastPageSound: CFTimeInterval = 0
        var frameSeq: UInt64 = 0                      // numbered as made
        var storedSeq: UInt64 = 0                     // never store an older frame over a newer one
    }
    private let avState = OSAllocatedUnfairLock(initialState: AVState())
    /// Metal views of Chromium's pooled IOSurfaces, built once per surface instead of every paint (main thread).
    /// The texture holds its IOSurface, so a cached surface can't be freed and its address reused by another;
    /// the pixels are still only read inside the paint callback, as CEF requires.
    private var engineSrcTextures: [(surf: IOSurface, tex: MTLTexture, seen: Int)] = []
    private var enginePaints = 0
    private let delayQueue = DispatchQueue(label: "browser.av-delay", qos: .userInteractive)
    private var enginePoolSize = (0, 0)
    private let blitQueue = MetalContext.shared.device.makeCommandQueue()
    private var audioScratch = [Float]()
    private(set) var pageTitle = ""
    var pageSize: CGSize { CGSize(width: max(320, config.browserWidth), height: max(180, config.browserHeight)) }

    private func startEngine() -> Bool {
        guard mc_web_available() != 0 else { return false }
        guard ChromiumLoad.ready() else {     // no helper in this build → WebKit until the next launch
            AppLog.info("Browser input \(config.name): Chromium not loaded this session, using WebKit until restart")
            return false
        }
        let w = Int32(max(320, config.browserWidth)), h = Int32(max(180, config.browserHeight))
        var cb = mc_web_callbacks()
        // The engine keeps this input alive until its browser is fully closed (on_closed), so a frame or
        // an audio packet arriving during teardown never reaches a freed object.
        cb.user = Unmanaged.passRetained(self).toOpaque()
        cb.on_closed = { user in
            guard let user = user else { return }
            DispatchQueue.main.async { Unmanaged<BrowserInput>.fromOpaque(user).release() }
        }
        cb.on_frame = { user, surf, w, h in
            guard let user = user, let surf = surf else { return }
            Unmanaged<BrowserInput>.fromOpaque(user).takeUnretainedValue().engineFrame(surf, Int(w), Int(h))
        }
        cb.on_cpu_frame = { user, data, w, h, stride in
            guard let user = user, let data = data else { return }
            let me = Unmanaged<BrowserInput>.fromOpaque(user).takeUnretainedValue()
            me.enginePaints &+= 1
            me.video.ingest(bgra: data, width: Int(w), height: Int(h), stride: Int(stride))
        }
        cb.on_audio = { user, planes, channels, frames, rate in
            guard let user = user, let planes = planes, frames > 0 else { return }
            Unmanaged<BrowserInput>.fromOpaque(user).takeUnretainedValue()
                .engineAudio(planes, Int(channels), Int(frames), Int(rate))
        }
        cb.on_status = { user, state, msg in
            guard let user = user else { return }
            let me = Unmanaged<BrowserInput>.fromOpaque(user).takeUnretainedValue()
            if state == 5, me.enginePaints == 0, mc_web_out_of_process() != 0 {      // main thread
                DispatchQueue.main.async { me.leaveEngine() }
                return
            }
            let text = msg.map { String(cString: $0) } ?? ""
            switch state {
            case 0: me.postStatus(Int32(MC_STATE_CONNECTING), Lf("불러오는 중: %@", "\(text)"))
            case 1: me.postStatus(Int32(MC_STATE_RUNNING), text); me.captureMode = "engine"
            case 2: me.postStatus(Int32(MC_STATE_ERROR), text)
            // 2.9.2: the page's renderer process died — reloading (text = attempt 1…3), or gave up
            case 4: me.postStatus(Int32(MC_STATE_CONNECTING), Lf("웹 페이지 프로세스가 멈춰 다시 불러옵니다 (%@/3)", text))
            case 5: me.postStatus(Int32(MC_STATE_ERROR), L("웹 페이지가 1분에 3번 넘게 멈춰 다시 불러오기를 멈췄습니다 — 입력을 다시 시작하세요"))
            case 6: me.setHistory(back: text.hasPrefix("1"), forward: text.hasSuffix("1"))
            default:
                if text.hasPrefix("__bm:") {
                    me.onJSResult?(String(text.dropFirst(5)))
                } else {
                    me.pageTitle = text
                }
            }
        }
        var url = config.browserURL.trimmingCharacters(in: .whitespaces)
        if url.isEmpty { url = "about:blank" } else if !url.contains("://") && !url.hasPrefix("about:") && !url.hasPrefix("data:") { url = "https://" + url }
        let fps = paintFPS
        // popups (window.open / target=_blank): 0 = load in this input (default, as before), 1 = block. App-wide
        // setting for now (UserDefaults `browserPopupMode`); read when the page opens.
        let popups: Int32 = UserDefaults.standard.integer(forKey: "browserPopupMode") == 1 ? 1 : 0
        guard let h0 = mc_web_open(url, w, h, fps, config.browserTransparent ? 1 : 0, popups, cb) else { return false }
        engine = h0
        captureMode = "engine"
        postStatus(Int32(MC_STATE_CONNECTING), Lf("불러오는 중: %@", "\(url)"))
        return true
    }

    /// GPU copy of Chromium's pooled IOSurface into our own buffer (must finish inside the callback).
    private func engineFrame(_ surfPtr: UnsafeMutableRawPointer, _ w: Int, _ h: Int) {
        guard w > 0, h > 0, !headless else { return }
        let ctx = MetalContext.shared
        let surf = Unmanaged<IOSurface>.fromOpaque(surfPtr).takeUnretainedValue()
        if enginePool == nil || enginePoolSize != (w, h) {
            enginePool = PixelBufferFactory.makePool(width: w, height: h, minimumCount: 8)   // + frames held back
            enginePoolSize = (w, h)
            engineSrcTextures.removeAll()             // new size: Chromium's pool is new too
        }
        guard let pool = enginePool, let pb = PixelBufferFactory.makeBuffer(pool: pool),
              let dst = ctx.writableTexture(for: pb), let q = blitQueue else { return }
        let src: MTLTexture
        enginePaints &+= 1
        if let k = engineSrcTextures.firstIndex(where: { $0.surf === surf }), engineSrcTextures[k].tex.width == w,
           engineSrcTextures[k].tex.height == h {
            src = engineSrcTextures[k].tex
            engineSrcTextures[k].seen = enginePaints
        } else {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            d.usage = [.shaderRead]
            d.storageMode = .shared
            guard let t = ctx.device.makeTexture(descriptor: d, iosurface: surf, plane: 0) else { return }
            engineSrcTextures.removeAll { $0.surf === surf }
            // Chromium's frame pool is a handful of surfaces; more than this = it replaced its pool, start over
            if engineSrcTextures.count >= 12 { engineSrcTextures.removeAll() }
            // 2.9.5: a surface Chromium hasn't painted into for 60 paints left its pool (e.g. a GPU-process
            // restart at the same size): let it go now instead of holding it until the list fills
            engineSrcTextures.removeAll { enginePaints &- $0.seen > 60 }
            engineSrcTextures.append((surf, t, enginePaints))
            src = t
        }
        guard let cmd = q.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() else { return }
        blit.copy(from: src, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: min(w, dst.width), height: min(h, dst.height), depth: 1),
                  to: dst, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        let now = ProcessInfo.processInfo.systemUptime
        let (seq, sounding) = avState.withLock { st -> (UInt64, Bool) in
            st.frameSeq &+= 1
            return (st.frameSeq, now - st.lastPageSound < 3)   // speech pauses keep it on
        }
        if sounding {
            delayQueue.asyncAfter(deadline: .now() + Self.soundPictureDelay) { [weak self] in self?.storeInOrder(pb, seq) }
        } else {
            storeInOrder(pb, seq)
        }
    }

    private func storeInOrder(_ pb: CVPixelBuffer, _ seq: UInt64) {
        let newer = avState.withLock { st -> Bool in
            guard seq > st.storedSeq else { return false }
            st.storedSeq = seq
            return true
        }
        if newer { video.store(pb) }
    }

    /// Chromium audio thread: planar float → interleaved stereo → mixer.
    private func engineAudio(_ planes: UnsafePointer<UnsafePointer<Float>?>, _ channels: Int, _ frames: Int, _ rate: Int) {
        if headless { return }
        guard let l = planes[0] else { return }
        let r = channels > 1 ? (planes[1] ?? l) : l
        if audioScratch.count < frames * 2 { audioScratch = [Float](repeating: 0, count: frames * 2) }
        for i in 0..<frames {
            audioScratch[2 * i] = l[i]
            audioScratch[2 * i + 1] = r[i]
        }
        noteAudioFrame()
        var loud = false
        for i in stride(from: 0, to: frames * 2, by: 8) where abs(audioScratch[i]) > 0.0005 { loud = true; break }
        if loud { let now = ProcessInfo.processInfo.systemUptime; avState.withLock { $0.lastPageSound = now } }
        audioScratch.withUnsafeBufferPointer { audio.write($0.baseAddress!, frames: frames) }
        _ = rate   // requested 48 kHz from Chromium
    }

    /// Diagnostics (API BrowserEvalJS): result arrives through the page title.
    var onJSResult: ((String) -> Void)?
    func evalJS(_ code: String, result: @escaping (String) -> Void) {
        if let e = engine {
            onJSResult = result
            let data = (try? JSONSerialization.data(withJSONObject: [code])) ?? Data()
            let arr = String(data: data, encoding: .utf8) ?? "[\"\"]"
            let js = "(function(){var __t=document.title;try{document.title='__bm:'+String(eval(\(arr)[0]));}catch(e){document.title='__bm:'+e;}setTimeout(function(){document.title=__t;},200);})();"
            mc_web_eval_js(e, js)
        } else if let web = webView {
            web.evaluateJavaScript(code) { r, err in
                result(r.map { "\($0)" } ?? err?.localizedDescription ?? "nil")
            }
        }
    }

    /// Runs JS on the page without a result (Guest Call: commands for the VDO.Ninja director page).
    func runJS(_ code: String) {
        DispatchQueue.main.async {
            if let e = self.engine { mc_web_eval_js(e, code) } else { self.webView?.evaluateJavaScript(code) }
        }
    }

    // Keyboard / IME from the monitors (embedded engine)
    func engineKey(type: Int32, macCode: Int, windowsCode: Int, char: UInt16, unmod: UInt16, mods: UInt) {
        guard let e = engine, keyboardEnabled else { return }
        mc_web_key(e, type, Int32(macCode), Int32(windowsCode), char, unmod, Int32(truncatingIfNeeded: mods))
    }
    func engineIMEComposition(_ text: String, selection: NSRange) {
        guard let e = engine else { return }
        mc_web_ime_set_composition(e, text, Int32(selection.location), Int32(selection.location + selection.length))
    }
    func engineIMECommit(_ text: String) {
        guard let e = engine else { return }
        mc_web_ime_commit(e, text)
    }
    func engineIMECancel() {
        if let e = engine { mc_web_ime_cancel(e) }
    }
    func engineEdit(_ cmd: Int32) {
        if let e = engine { mc_web_edit(e, cmd) }
    }
    func engineFocus(_ on: Bool) {
        if let e = engine { mc_web_focus(e, on ? 1 : 0) }
        keyboardFocused = on && usesEngine
    }

    /// 3.0.3: Chromium's helper program could not start and never gave a picture: this page goes on in WebKit until the
    /// input is restarted, instead of staying black.
    private var noEngine = false
    private func leaveEngine() {
        guard let e = engine else { return }
        AppLog.warn("Browser input \(config.name): the Chromium helper did not start, using WebKit")
        mc_web_close(e)
        engine = nil
        noEngine = true
        startOnMain()
    }

    // WebKit: a page that could not be loaded, or whose process died (Chromium: Client in mc_web.mm). Main thread.
    private var failedURL: URL?                  // the error stays on the input until a load succeeds
    private var loadFails = 0
    private var retryLoad: DispatchWorkItem?
    private var pageCrashes: [CFTimeInterval] = []

    fileprivate func pageLoaded(_ web: WKWebView) {
        guard web === webView else { return }
        endRetry()
        postStatus(Int32(MC_STATE_RUNNING), web.url?.absoluteString ?? "")
    }

    fileprivate func pageFailed(_ web: WKWebView, _ error: Error) {
        guard web === webView, PageRetry.isFailure(error as NSError) else { return }
        let url = (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? URL(string: config.browserURL)
        failedURL = url
        postStatus(Int32(MC_STATE_ERROR), Lf("로드 실패: %@", "\(error.localizedDescription)"))
        retryLoad?.cancel()
        let again = DispatchWorkItem { [weak self] in
            guard let self, let url, let web = self.webView else { return }
            self.load(url, in: web)
        }
        retryLoad = again
        DispatchQueue.main.asyncAfter(deadline: .now() + PageRetry.delay(fails: loadFails), execute: again)
        loadFails += 1
    }

    fileprivate func pageCrashed(_ web: WKWebView) {
        guard web === webView else { return }
        let now = CACurrentMediaTime()
        pageCrashes = pageCrashes.filter { now - $0 <= 60 } + [now]
        let n = pageCrashes.count
        guard n <= 3 else {
            postStatus(Int32(MC_STATE_ERROR), L("웹 페이지가 1분에 3번 넘게 멈춰 다시 불러오기를 멈췄습니다 — 입력을 다시 시작하세요"))
            return
        }
        postStatus(Int32(MC_STATE_ERROR), Lf("웹 페이지 프로세스가 멈춰 다시 불러옵니다 (%@/3)", "\(n)"))
        retryLoad?.cancel()
        let again = DispatchWorkItem { [weak self] in
            guard let self, let web = self.webView else { return }
            if web.url != nil { web.reload() } else if let u = self.failedURL ?? URL(string: self.config.browserURL) { self.load(u, in: web) }
        }
        retryLoad = again
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(1 << (n - 1)), execute: again)
    }

    private func endRetry() {
        retryLoad?.cancel(); retryLoad = nil
        failedURL = nil; loadFails = 0
    }

    private var loadN = 0            // main: the newest load counts
    private func load(_ url: URL, in web: WKWebView) {
        loadN += 1
        let n = loadN
        if url.isFileURL {
            // 3.0.6: WebKit opens the page's folder on the main thread. For a page on the Desktop, in Documents or on an external disk that
            // waits for as long as macOS asks "allow access?", and all controls with it: look at the folder beside main first.
            let folder = url.deletingLastPathComponent()
            let go: @MainActor (Bool) -> Void = { [weak self, weak web] _ in
                guard let self, let web, web === self.webView, n == self.loadN else { return }
                web.loadFileURL(url, allowingReadAccessTo: folder)
            }
            if SlowDisk.canRead(folder: folder.path, late: go) == nil {
                postStatus(Int32(MC_STATE_CONNECTING), SlowDisk.noAnswer(folder.path))
            } else { MainActor.assumeIsolated { go(true) } }
        } else {
            web.load(URLRequest(url: url))
        }
    }

    private func startOnMain() {
        guard webView == nil, engine == nil else { return }
        video.followsProgramRate = true
        if !config.browserUseWebKit && !noEngine && startEngine() { return }
        let w = max(320, config.browserWidth), h = max(180, config.browserHeight)
        let wcfg = WKWebViewConfiguration()
        wcfg.mediaTypesRequiringUserActionForPlayback = []
        wcfg.preferences.inactiveSchedulingPolicy = .none      // 3.0.2: never suspended as an inactive page
        audioBridge.owner = self
        let ucc = WKUserContentController()
        ucc.add(audioBridge, name: "bmAudio")
        ucc.addUserScript(WKUserScript(source: BrowserAudioBridge.script, injectionTime: .atDocumentStart,
                                       forMainFrameOnly: false))
        wcfg.userContentController = ucc
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: w, height: h), configuration: wcfg)
        // keep rendering at full rate even though the window is hidden behind the desktop
        let occl = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if web.responds(to: occl) { web.perform(occl, with: false as NSNumber) }
        navDelegate.owner = self
        web.navigationDelegate = navDelegate
        if config.browserTransparent { web.setValue(false, forKey: "drawsBackground") }
        // A fully transparent, click-through window keeps WebKit rendering (hidden/occluded views get throttled).
        let win = BrowserHostWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                                    styleMask: [.borderless], backing: .buffered, defer: false)
        win.onEscape = { [weak self] in self?.releaseKeyboard() }
        win.onKeyChange = { [weak self] key in
            DispatchQueue.main.async { self?.keyboardFocused = key }
        }
        win.isReleasedWhenClosed = false
        win.contentView = web
        win.backgroundColor = .clear
        win.isOpaque = false
        win.alphaValue = 1
        win.level = BrowserInput.hiddenLevel
        win.ignoresMouseEvents = true
        win.hasShadow = false
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        // 3.0.2: stays ordered in when HongMix is hidden (⌘H): ordered out, the page got no rendering updates and
        // ran at ~1 fps (a Remote Guests return feed without Chromium too). Below the desktop: still never seen.
        win.canHide = false
        if let screen = NSScreen.main { win.setFrameOrigin(NSPoint(x: screen.frame.minX, y: screen.frame.minY)) }
        win.orderFrontRegardless()
        window = win
        webView = web
        titleWatch = web.observe(\.title, options: [.new]) { [weak self] v, _ in
            let t = v.title ?? ""
            DispatchQueue.main.async { self?.pageTitle = t }
        }
        let history: (WKWebView) -> Void = { [weak self] v in
            let b = v.canGoBack, f = v.canGoForward
            DispatchQueue.main.async { if let self, self.webView === v { self.setHistory(back: b, forward: f) } }      // not after a stop
        }
        historyWatch = [web.observe(\.canGoBack) { v, _ in history(v) }, web.observe(\.canGoForward) { v, _ in history(v) }]
        pool = PixelBufferFactory.makePool(width: w, height: h, minimumCount: 3)
        navigate(config.browserURL)
        startWindowCapture(width: w, height: h)
    }

    /// "SCK" = GPU window capture (smooth), "snapshot" = slow fallback (no screen-recording permission).
    private(set) var captureMode = "starting"

    private func startSnapshotFallback() {
        guard timer == nil else { return }
        captureMode = "snapshot"
        if failedURL == nil { postStatus(Int32(MC_STATE_RUNNING), L("⚠︎ 화면 기록 권한이 없어 느린 방식으로 표시 중 — 시스템 설정 → 개인정보 보호 및 보안 → 화면 및 시스템 오디오 녹음에서 HongMix 허용")) }
        let fps = Double(max(1, min(30, config.captureFPS)))
        timer = Timer.scheduledTimer(withTimeInterval: 1 / fps, repeats: true) { [weak self] _ in self?.capture() }
    }

    private func startWindowCapture(width: Int, height: Int) {
        guard let win = window else { return }
        let windowID = CGWindowID(win.windowNumber)
        streamOutput.owner = self
        streamOutput.onFailure = { [weak self] in
            self?.stream = nil
            self?.startSnapshotFallback()
        }
        // QC only (HONGMIX_QC_NO_SCREEN_CAPTURE=1, set by test launches): straight to the slower path, so an unsigned
        // or re-signed test copy never asks for Screen Recording. Not set by anything in the shipped app.
        if CaptureTargets.qcNoScreenCapture { startSnapshotFallback(); return }
        // give WindowServer a moment to register the window
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { content, _ in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    guard let content = content, let scw = content.windows.first(where: { $0.windowID == windowID }) else {
                        self.startSnapshotFallback()     // no screen-recording permission: slower path
                        return
                    }
                    let cfg = SCStreamConfiguration()
                    cfg.width = width & ~1
                    cfg.height = height & ~1
                    cfg.minimumFrameInterval = CMTime(seconds: 1 / max(24, min(60, VideoSlot.programFPS)), preferredTimescale: 60000)
                    cfg.pixelFormat = kCVPixelFormatType_32BGRA
                    cfg.showsCursor = false
                    cfg.queueDepth = 5
                    cfg.shouldBeOpaque = !self.config.browserTransparent
                    let st = SCStream(filter: SCContentFilter(desktopIndependentWindow: scw), configuration: cfg,
                                      delegate: self.streamOutput)
                    do {
                        try st.addStreamOutput(self.streamOutput, type: .screen, sampleHandlerQueue: self.captureQueue)
                    } catch {
                        self.startSnapshotFallback()
                        return
                    }
                    st.startCapture { err in
                        DispatchQueue.main.async {
                            if err != nil { self.stream = nil; self.startSnapshotFallback() } else { self.captureMode = "SCK" }
                        }
                    }
                    self.stream = st
                }
            }
        }
    }

    func navigate(_ urlString: String) {
        DispatchQueue.main.async {
            var s = urlString.trimmingCharacters(in: .whitespaces)
            if !s.contains("://") && !s.hasPrefix("about:") && !s.hasPrefix("data:") { s = "https://" + s }
            if let e = self.engine {
                mc_web_navigate(e, s)
                self.config.browserURL = s
                return
            }
            guard let url = URL(string: s), let web = self.webView else { return }
            self.endRetry()
            self.load(url, in: web)
            self.config.browserURL = s
            self.postStatus(Int32(MC_STATE_CONNECTING), Lf("불러오는 중: %@", "\(s)"))
        }
    }

    /// Shows the page in a normal window so it can be clicked/typed into; hiding it returns to off-screen rendering.
    func showInteractive(_ on: Bool) {
        DispatchQueue.main.async {
            guard let win = self.window else { return }
            if on {
                win.styleMask = [.titled, .closable, .resizable]
                win.canHide = true          // a real window now: ⌘H hides it like the others
                win.title = Lf("%@ — 브라우저 (창을 닫으면 숨김)", "\(self.name)")
                win.level = .normal
                win.alphaValue = 1
                win.ignoresMouseEvents = false
                win.isReleasedWhenClosed = false
                win.center()
                win.makeKeyAndOrderFront(nil)
                if self.closeObserver == nil {
                    self.closeObserver = NotificationCenter.default.addObserver(
                        forName: NSWindow.willCloseNotification, object: win, queue: .main) { [weak self] _ in
                        self?.showInteractive(false)
                    }
                }
            } else {
                if let o = self.closeObserver { NotificationCenter.default.removeObserver(o) }
                self.closeObserver = nil
                win.styleMask = [.borderless]
                win.canHide = false
                win.level = BrowserInput.hiddenLevel
                win.ignoresMouseEvents = true
                win.orderFrontRegardless()
            }
        }
    }

    // MARK: Interaction from the monitors (vMix: click the browser in Preview to use mouse and keyboard)

    /// `point` is normalised (0…1, top-left origin) within the page.
    func forwardMouse(_ type: NSEvent.EventType, at point: CGPoint, clickCount: Int = 1,
                      modifiers: NSEvent.ModifierFlags = []) {
        guard mouseEnabled else { return }
        if let e = engine {
            let x = Int32(point.x * pageSize.width), y = Int32(point.y * pageSize.height)
            let m = Int32(truncatingIfNeeded: modifiers.rawValue)
            switch type {
            case .leftMouseDown, .rightMouseDown:
                mc_web_mouse_button(e, x, y, type == .rightMouseDown ? 2 : 0, 0, Int32(clickCount), m)
                if keyboardEnabled && type == .leftMouseDown { engineFocus(true) }
            case .leftMouseUp, .rightMouseUp:
                mc_web_mouse_button(e, x, y, type == .rightMouseUp ? 2 : 0, 1, Int32(clickCount), m)
            case .leftMouseDragged, .mouseMoved:
                mc_web_mouse_move(e, x, y, m | Int32(type == .leftMouseDragged ? 1 << 30 : 0), 0)
            default: break
            }
            return
        }
        guard let web = webView, let win = window else { return }
        let b = web.bounds
        let loc = NSPoint(x: point.x * b.width, y: (1 - point.y) * b.height)
        guard let ev = NSEvent.mouseEvent(with: type, location: loc, modifierFlags: modifiers,
                                          timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: win.windowNumber, context: nil, eventNumber: 0,
                                          clickCount: clickCount, pressure: type == .leftMouseUp ? 0 : 1) else { return }
        switch type {
        case .leftMouseDown:
            web.mouseDown(with: ev)
            if keyboardEnabled { takeKeyboard() }
        case .leftMouseUp: web.mouseUp(with: ev)
        case .leftMouseDragged: web.mouseDragged(with: ev)
        case .rightMouseDown: web.rightMouseDown(with: ev)
        case .rightMouseUp: web.rightMouseUp(with: ev)
        case .mouseMoved: web.mouseMoved(with: ev)
        default: break
        }
        captureSoon()
    }

    func forwardScroll(dx: CGFloat, dy: CGFloat, at point: CGPoint) {
        guard mouseEnabled else { return }
        if let e = engine {
            mc_web_mouse_wheel(e, Int32(point.x * pageSize.width), Int32(point.y * pageSize.height),
                               Int32(dx.rounded()), Int32(dy.rounded()), 0)
            return
        }
        guard let web = webView, let win = window else { return }
        let b = web.bounds
        let loc = NSPoint(x: point.x * b.width, y: (1 - point.y) * b.height)
        // CGEvent is the only public way to build a scroll-wheel NSEvent
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                               wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { return }
        cg.location = CGPoint(x: win.frame.minX + loc.x, y: (NSScreen.screens.first?.frame.height ?? 0) - (win.frame.minY + loc.y))
        guard let ev = NSEvent(cgEvent: cg) else { return }
        web.scrollWheel(with: ev)
        captureSoon()
    }

    /// Keystrokes now go straight to the page (the hidden browser window becomes the key window).
    func takeKeyboard() {
        if usesEngine { engineFocus(true); return }
        guard keyboardEnabled, let win = window, let web = webView else { return }
        win.makeKey()
        win.makeFirstResponder(web)
    }

    func releaseKeyboard() {
        if usesEngine { engineFocus(false); return }
        guard let win = window, win.isKeyWindow else { return }
        NSApp.windows.first { $0 !== win && $0.isVisible && $0.styleMask.contains(.titled) }?.makeKey()
    }

    /// Grab a fresh frame right after an interaction so the monitor feels immediate.
    private func captureSoon() {
        guard timer != nil else { return }       // ScreenCaptureKit already streams every change
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.capture() }
    }

    private func setHistory(back: Bool, forward: Bool) {
        if canGoBack != back { canGoBack = back }
        if canGoForward != forward { canGoForward = forward }
    }

    func reload() {
        DispatchQueue.main.async {
            if let e = self.engine { mc_web_reload(e); return }
            guard let web = self.webView else { return }
            let failed = self.failedURL
            self.endRetry()
            if let failed { self.load(failed, in: web) } else { web.reload() }
        }
    }
    func goBack() { DispatchQueue.main.async { if let e = self.engine { mc_web_back(e) } else { self.endRetry(); _ = self.webView?.goBack() } } }
    func goForward() { DispatchQueue.main.async { if let e = self.engine { mc_web_forward(e) } else { self.endRetry(); _ = self.webView?.goForward() } } }

    private func capture() {
        guard !busy, let web = webView, let pool = pool else { return }
        busy = true
        let snap = WKSnapshotConfiguration()
        snap.afterScreenUpdates = false
        snap.snapshotWidth = NSNumber(value: Double(web.bounds.width))
        web.takeSnapshot(with: snap) { [weak self] image, _ in
            guard let self = self else { return }
            // 2.9.5: the snapshot's NSImage and its bitmap go when this block ends, not when main next drains
            let cg: CGImage? = autoreleasepool { image?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
            guard let cg else { self.busy = false; return }
            // 2.9.5: the scale-and-draw into the frame runs off the main thread; the next snapshot waits for it
            let gen = self.drawGen.withLock { $0 }
            Self.drawQueue.async { [weak self] in
                defer { DispatchQueue.main.async { self?.busy = false } }
                autoreleasepool {      // whatever the draw autoreleases (snapshot bitmap) goes with this frame
                    guard let self, let pb = PixelBufferFactory.makeBuffer(pool: pool) else { return }
                    self.draw(cg, into: pb)
                    self.drawGen.withLock { if $0 == gen { self.video.store(pb) } }   // not after a stop
                }
            }
        }
    }

    /// .workItem: a pool per frame (a busy queue whose thread never idles would otherwise keep every snapshot)
    private static let drawQueue = DispatchQueue(label: "HongMix.webcapture.draw", qos: .userInitiated,
                                                 autoreleaseFrequency: .workItem)

    private func draw(_ cg: CGImage, into pb: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pb, [])
        if let base = CVPixelBufferGetBaseAddress(pb) {
            let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
            memset(base, 0, CVPixelBufferGetBytesPerRow(pb) * h)
            let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            if let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8,
                                   bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) {
                ctx.interpolationQuality = .high
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
    }

    override func stop() {
        let teardown = {
            if let e = self.engine {
                mc_web_close(e)
                self.engine = nil
            }
            self.noEngine = false
            self.endRetry()
            self.pageCrashes = []
            self.enginePaints = 0
            self.timer?.invalidate()
            self.timer = nil
            self.stream?.stopCapture { _ in }
            self.stream = nil
            self.webView?.configuration.userContentController.removeScriptMessageHandler(forName: "bmAudio")
            self.webView?.stopLoading()
            if let o = self.closeObserver { NotificationCenter.default.removeObserver(o); self.closeObserver = nil }   // #154
            self.window?.orderOut(nil)
            self.window?.contentView = nil
            self.webView = nil
            self.titleWatch = nil
            self.historyWatch = []
            self.setHistory(back: false, forward: false)
            self.window = nil
            self.drawGen.withLock { $0 += 1; self.video.clear() }
        }
        if Thread.isMainThread { teardown() } else { DispatchQueue.main.sync(execute: teardown) }
    }
}

// MARK: - Audio-only input (microphones, audio interfaces, Dante/AVB virtual devices …)

private final class AudioCaptureDelegate: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    weak var owner: AudioDeviceInput?
    private var scratch = [Float]()

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let owner = owner, let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        let bytes = CMBlockBufferGetDataLength(block)
        let floats = bytes / MemoryLayout<Float>.size
        guard frames > 0, floats > 0 else { return }
        if scratch.count < floats { scratch = [Float](repeating: 0, count: floats) }
        scratch.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            if CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: base) == kCMBlockBufferNoErr {
                owner.noteAudioFrame()
                owner.audio.write(base.assumingMemoryBound(to: Float.self), frames: min(frames, floats / 2))
            }
        }
    }
}

final class AudioDeviceInput: InputSource {
    private var session: AVCaptureSession?            // queue
    private let delegate = AudioCaptureDelegate()
    private let queue = DispatchQueue(label: "audio.capture", qos: .userInteractive)
    /// Reopen when the interface is plugged back in / unplugged / the session fails.
    private let watch = CaptureDeviceWatch()
    private var active = false
    private var reopenPending = false                  // queue
    private var openedAt: CFTimeInterval = 0, quickErrors = 0      // queue
    private var deviceLabel = ""
    /// The AudioDeviceHub subscription while running through it (other channels than 1/2). A fresh ID per
    /// subscribe, not the input's: editing an input (other channels, a new name …) makes a new source with the
    /// same input ID that subscribes before the old one stops, and the old one's unsubscribe(id) used to remove
    /// the new subscription: the strip stayed RUNNING and silent.
    private var hubSub: UUID?                          // queue

    private func reopen(after delay: Double) {
        queue.async {
            guard self.active, !self.reopenPending else { return }
            self.reopenPending = true
            self.queue.asyncAfter(deadline: .now() + delay) {
                self.reopenPending = false
                guard self.active else { return }
                if let s = self.session {
                    s.stopRunning()
                    self.session = nil
                }
                if let h = self.hubSub { AudioDeviceHub.shared.unsubscribe(id: h); self.hubSub = nil }
                self.configure()
            }
        }
    }

    override func start() {
        guard queue.sync(execute: { session == nil }) else { return }
        active = true
        deviceLabel = name
        watch.start(ids: { [weak self] in
            guard let self = self else { return [] }
            return [self.config.audioDeviceID.isEmpty ? self.watch.openedDefault : self.config.audioDeviceID].filter { !$0.isEmpty }
        }, anyOf: config.audioDeviceID.isEmpty && config.audioChannels == nil ? .audio : nil, onChange: { [weak self] _, _ in self?.reopen(after: 0.5) })
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            guard granted else {
                self.postStatus(Int32(MC_STATE_ERROR), L("마이크 권한이 거부됨 (시스템 설정 → 개인정보 보호)"))
                return
            }
            self.queue.async { self.configure() }
        }
    }

    private func configure() {
        guard active, session == nil, hubSub == nil else { return }
        if let pick = config.audioChannels {
            // other channels than 1/2: the interface is opened once (CoreAudio) and shared by its strips
            let sub = UUID()
            let err = AudioDeviceHub.shared.subscribe(id: sub, uid: config.audioDeviceID, pick: pick, failed: { [weak self] in
                self?.postStatus(Int32(MC_STATE_ERROR), L("오디오 장치 오류 — 다시 여는 중"))
                self?.reopen(after: 1)
            }) { [weak self] p, n in
                guard let self else { return }
                self.noteAudioFrame()
                self.audio.write(p, frames: n)
            }
            if let err {
                postStatus(Int32(MC_STATE_ERROR), Lf("장치가 연결되지 않음: %@ — 연결되면 자동으로 다시 엽니다", deviceLabel) + " (\(err))")
                reopen(after: 3)
                return
            }
            hubSub = sub
            postStatus(Int32(MC_STATE_RUNNING), "\(deviceLabel) · \(pick.label)")
            return
        }
        delegate.owner = self
        let s = AVCaptureSession()
        s.beginConfiguration()
        // A chosen interface that isn't connected must not fall back to the built-in mic.
        let dev = config.audioDeviceID.isEmpty
            ? watch.defaultDevice(.audio, CameraInput.audioDevices())
            : CameraInput.audioDevices().first(where: { $0.uniqueID == config.audioDeviceID })
        guard let d = dev else {
            s.commitConfiguration()
            postStatus(Int32(MC_STATE_ERROR), Lf("장치가 연결되지 않음: %@ — 연결되면 자동으로 다시 엽니다", deviceLabel))
            return
        }
        guard let input = try? AVCaptureDeviceInput(device: d), s.canAddInput(input) else {
            s.commitConfiguration()
            postStatus(Int32(MC_STATE_ERROR), L("오디오 장치를 열 수 없음 — 다시 시도 중"))
            reopen(after: 3)
            return
        }
        s.addInput(input)
        let out = AVCaptureAudioDataOutput()
        out.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        out.setSampleBufferDelegate(delegate, queue: queue)
        if s.canAddOutput(out) { s.addOutput(out) }
        s.commitConfiguration()
        // before startRunning: an error of the start is reported while it runs (handled on this queue, so after this function)
        watch.watch(session: s) { [weak self, weak s] error in
            self?.queue.async {
                guard let self, let s, self.active, self.session === s else { return }
                AppLog.warn("Input \(self.deviceLabel): macOS reports an audio device error \((error as NSError?)?.code ?? 0)")
                self.postStatus(Int32(MC_STATE_ERROR), L("오디오 장치 오류 — 다시 여는 중"))
                // an error right after the start, again and again: more slowly each time
                self.quickErrors = CACurrentMediaTime() - self.openedAt < 10 ? self.quickErrors + 1 : 0
                self.reopen(after: self.quickErrors == 0 ? 1 : min(30, 3 * Double(self.quickErrors)))
            }
        }
        openedAt = CACurrentMediaTime()
        s.startRunning()
        session = s
        postStatus(Int32(MC_STATE_RUNNING), d.localizedName)
    }

    override func stop() {
        active = false
        watch.stop()
        queue.sync {
            session?.stopRunning()
            session = nil
            if let h = hubSub { AudioDeviceHub.shared.unsubscribe(id: h); hubSub = nil }
        }
        audio.clear()
    }
}
