import Foundation
import os
import CoreVideo
import VideoToolbox

enum OutputKind: String, Codable, CaseIterable {
    case stream, record, ndi, omt, decklink

    /// What the External button, its settings and the API's *External functions cover.
    static let external: [OutputKind] = [.ndi, .omt, .decklink]
    var isExternal: Bool { OutputKind.external.contains(self) }

    var label: String {
        switch self {
        case .stream: return L("스트리밍 (RTMP/SRT)")
        case .record: return L("녹화")
        case .ndi: return L("NDI 출력")
        case .omt: return L("OMT 출력")
        case .decklink: return L("DeckLink 출력")
        }
    }

    var symbol: String {
        switch self {
        case .stream: return "dot.radiowaves.up.forward"
        case .record: return "record.circle"
        case .ndi: return "network"
        case .omt: return "point.3.connected.trianglepath.dotted"
        case .decklink: return "cable.connector"
        }
    }
}

enum StreamProtocol: String, Codable, CaseIterable {
    case rtmp, srt, custom

    var label: String {
        switch self {
        case .rtmp: return "RTMP/RTMPS"
        case .srt: return "SRT"
        case .custom: return L("직접 입력 URL")
        }
    }
}

struct OutputConfig: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: OutputKind
    var name: String

    // streaming
    var proto: StreamProtocol = .rtmp
    var rtmpServer: String = "rtmp://a.rtmp.youtube.com/live2"
    /// 3.0.0 (#124): check the server certificate of rtmps:// (on; off only as a last resort for a self-signed server)
    var verifyTLS = true
    var streamKey: String = ""
    var srtHost: String = ""
    var srtPort: Int = 9000
    var srtMode: String = "caller"     // caller | listener
    var srtLatencyMs: Int = 200
    var srtPassphrase: String = ""
    var srtStreamID: String = ""
    var customURL: String = ""

    // encoding (stream + record)
    var videoCodec: String = "h264"    // h264 | hevc | prores
    var videoKbps: Int = 6000
    var audioKbps: Int = 160
    var keyintSeconds: Double = 2
    var hardwareEncoder: Bool = true
    /// Streams: constant bitrate instead of capped VBR (SRT/MPEG-TS also padded to a fixed rate).
    var cbr: Bool = false
    /// 3.0.2 (#143): CEA-608 closed captions from Live Captions in the H.264 (streams and recordings). Off by default.
    var ccEnabled = false
    /// "original" (the spoken language) or "translation" (Live Captions' translation)
    var ccSource = "original"
    /// Closed captions can go into this output (streams and recordings, H.264).
    var ccSupported: Bool { (kind == .stream || kind == .record) && videoCodec == "h264" }

    // recording
    var recordFolder: String = "~/Movies/HongMix"
    var recordContainer: String = "mov"  // mov | mp4 | ts
    var splitMinutes: Int = 0             // "New file every" (0 = off)

    // NDI
    var ndiName: String = "HongMix Program"

    // OMT
    var omtName: String = "HongMix Program"
    /// VMX quality: 100 high, 50 medium, 1 low (OMTQuality).
    var omtQuality = 50

    /// NDI / OMT: the name other computers see (one sender per name and kind).
    var hasNetName: Bool { kind == .ndi || kind == .omt }
    var netName: String {
        get { kind == .omt ? omtName : ndiName }
        set { if kind == .omt { omtName = newValue } else { ndiName = newValue } }
    }
    /// The name as it goes out: a long OMT name is cut, so two of them can be one.
    var sentName: String { Self.sent(netName, kind) }
    static func sent(_ name: String, _ kind: OutputKind) -> String { kind == .omt ? MacMediaNames.omt(name) : name }
    /// `name` with a number that is still there when it goes out.
    static func numbered(_ name: String, _ tail: String, _ kind: OutputKind) -> String {
        sent(name + tail, kind) == name + tail ? name + tail : MacMediaNames.omt(name, leave: tail.utf8.count) + tail
    }

    // DeckLink
    var deckLinkIndex: Int = 0
    /// Which device that is, learned when it opens ("" / 0 = a project from before: only its place in the list).
    var deckLinkName = ""
    var deckLinkID: Int64 = 0
    /// Fill & Key through the card's external keyer (fill SDI A + key SDI B)
    var deckLinkKey = false
    /// "none", "straight", or "premultiplied".  deckLinkKey is retained for old project files.
    var deckLinkAlphaMode: String = "none"
    /// Rotation / mirror of the picture this output sends (90 / 270 = portrait).
    var orientation = OutputOrientation()

    // routing
    var bus: Int = 1                     // video: Output 1…4
    /// Video source chosen directly (Program, Preview, Clean, a MultiView, an input …); nil = the bus above.
    /// Each distinct source is rendered once per frame and shared by every output that uses it.
    var source: BusSource? = nil
    var audioBus: String = "M"           // audio: M or A…G
    /// Mix-minus: Master without this input instead of `audioBus` (the return to a remote studio). nil = off.
    var audioMinusInput: UUID? = nil
    /// Mix-minus: a second input left out too (Remote Studio's second return), nil = only the one above.
    var audioMinusInput2: UUID? = nil
    var rtmpUsername: String = ""
    var rtmpPassword: String = ""
    /// Broadcast delay (stream/record): seconds the encoded output is held back (0 = live)
    var delaySeconds: Int = 0
    /// Where the delay is held: "auto" (RAM up to 1 min, disk above), "memory", "disk"
    var delayStorage: String = "auto"
    /// Disk buffer folder for the delay ("" = ~/Library/Caches/HongMix/DelayBuffer)
    var delayFolder: String = ""
    /// Multitrack recording: extra audio tracks after track 1 (e.g. "AB" = track 2 Bus A, track 3 Bus B; "M" allowed)
    var extraAudioBuses: String = ""
    /// Return feed to the field (runs on its own — not started/stopped by the Stream button)
    var returnFeed = false
    /// Backup recording: the same encoded packets also go to a file of the same name in this folder
    /// (meant for a second disk; no second encode). "" = off.
    var backupFolder: String = ""
    /// Continue recording on another disk (spillFolder, else backupFolder) when the record disk fills or fails.
    var spillToBackupWhenFull = false
    /// Where to continue when the record disk is full ("" = the backup folder).
    var spillFolder: String = ""
    /// Own size for this output: picture height (2160/1440/1080/720/540; 0 = the program format). Only smaller.
    var outHeight: Int = 0
    /// Own frame rate: 2 = every other program frame (50p → 25p); 1 = the program rate.
    var fpsDivisor: Int = 1
    /// RTMP platform chosen from the list (StreamPlatform id; "" = none / another server). Only fills fields.
    var platformID: String = ""
    /// Picture shape (stream / record): the program as it is, or 9:16 / 1:1 cut from it.
    var aspect: OutputAspect = .original
    /// How a 9:16 / 1:1 picture is filled: crop, whole picture on a blurred copy, or on black.
    var fill: OutputFill = .crop
    /// Crop position across the program, 0 = left … 1 = right (live: moves while on air).
    var cropX: Double = 0.5
    /// 9:16 / 1:1 encoder height (0 = automatic: 1280 from a 1080p program, 1920 from larger).
    var reframeHeight: Int = 0
    /// Experimental: enlarge the crop with MetalFX instead of plain scaling.
    var metalFXUpscale = false
    /// 2.8.9 NDI / DeckLink: own output format instead of the program's (false = same as program).
    var customFormat = false
    var fmtWidth = 1920
    var fmtHeight = 1080
    /// Output rate (field rate when interlaced, like the program setting); 0 = the program rate. Never above it.
    var fmtNum = 0
    var fmtDen = 1
    var fmtInterlaced = false

    var extraBusIndices: [Int] {
        extraAudioBuses.uppercased().compactMap { AudioBus.index(String($0)) }.prefix(8).map { $0 }
    }

    static func defaultConfig(kind: OutputKind) -> OutputConfig {
        switch kind {
        case .stream: return OutputConfig(kind: .stream, name: L("스트림"))
        case .record: return OutputConfig(kind: .record, name: L("녹화"), videoKbps: 30000, recordContainer: "mp4")      // 3.0.2: was MOV
        case .ndi: return OutputConfig(kind: .ndi, name: "NDI")
        case .omt: return OutputConfig(kind: .omt, name: "OMT")
        case .decklink: return OutputConfig(kind: .decklink, name: "DeckLink")
        }
    }

    /// SRT takes a passphrase of 10-79 bytes only.
    var srtPassphraseBad: Bool { !srtPassphrase.isEmpty && !(10...79).contains(srtPassphrase.utf8.count) }

    /// The FFmpeg URL for stream outputs.
    func streamURL() -> String {
        switch proto {
        case .rtmp:
            var server = rtmpServer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rtmpUsername.isEmpty, let schemeEnd = server.range(of: "://") {
                let user = rtmpUsername.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? rtmpUsername
                let pass = rtmpPassword.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? rtmpPassword
                server.insert(contentsOf: "\(user):\(pass)@", at: schemeEnd.upperBound)
            }
            let key = streamKey.filter { !$0.isWhitespace && !$0.isNewline }   // a pasted key never has spaces
            if !key.isEmpty {
                if server.hasSuffix("/") { server.removeLast() }
                server += "/" + key
            }
            return OutputConfig.cleanStreamURL(server)
        case .srt:
            let host = srtHost.isEmpty ? (srtMode == "listener" ? "0.0.0.0" : "127.0.0.1") : srtHost
            var url = "srt://\(host):\(srtPort)?mode=\(srtMode)&latency=\(srtLatencyMs * 1000)&pkt_size=1316"
            if !srtPassphrase.isEmpty {
                url += "&passphrase=" + (srtPassphrase.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
            }
            if !srtStreamID.isEmpty {
                url += "&streamid=" + (srtStreamID.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
            }
            return url
        case .custom:
            return OutputConfig.cleanStreamURL(customURL)
        }
    }

    /// 3.0.0 (#124): trim, drop spaces, lowercase the scheme, rtmps default port 443 (mc_stream_url.h).
    static func cleanStreamURL(_ raw: String) -> String {
        var buf = [CChar](repeating: 0, count: raw.utf8.count + 16)
        let r = mc_stream_url_normalize(raw, &buf, buf.count)
        return r < 0 ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : String(cString: buf)
    }

    /// 3.0.0 (#124): what looks wrong in the server address (the key goes in its own field). Empty when fine.
    func streamAddressWarnings() -> [String] {
        guard kind == .stream, proto == .rtmp else { return [] }
        var buf = [CChar](repeating: 0, count: rtmpServer.utf8.count + 16)
        let f = Int(mc_stream_url_normalize(rtmpServer, &buf, buf.count))
        guard f > 0 else { return [] }
        var out: [String] = []
        if f & Int(MC_SU_WHITESPACE) != 0 { out.append(L("주소에 공백이 있어 제거했습니다")) }
        if f & Int(MC_SU_NO_APP) != 0 { out.append(L("서버 주소에 경로(예: /rtmp/ 또는 /live2)가 없습니다 — 스트림 키는 별도 칸에 넣으세요")) }
        if f & Int(MC_SU_KEY_IN_URL) != 0 { out.append(L("서버 주소에 스트림 키가 들어간 것 같습니다 — 키는 스트림 키 칸에 넣으세요")) }
        return out
    }
}

extension OutputConfig: KindedOutput {
    /// Kinds added after 3.0.6: stored in ProjectFile.addedOutputs so older builds still open the project.
    var hiddenFromOlderBuilds: Bool { kind == .omt }
    static var knownKinds: Set<String> { Set(OutputKind.allCases.map(\.rawValue)) }
    static func skipped(kind: String) { AppLog.info("Project: output of unknown kind '\(kind)' left out") }
}

extension OutputConfig {
    // Tolerant decoding: older project files may miss newer keys.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(OutputKind.self, forKey: .kind)
        var d = OutputConfig.defaultConfig(kind: kind)
        d.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? d.id
        d.name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        d.proto = try c.decodeIfPresent(StreamProtocol.self, forKey: .proto) ?? d.proto
        d.rtmpServer = try c.decodeIfPresent(String.self, forKey: .rtmpServer) ?? d.rtmpServer
        d.streamKey = try c.decodeIfPresent(String.self, forKey: .streamKey) ?? d.streamKey
        d.srtHost = try c.decodeIfPresent(String.self, forKey: .srtHost) ?? d.srtHost
        d.srtPort = try c.decodeIfPresent(Int.self, forKey: .srtPort) ?? d.srtPort
        d.srtMode = try c.decodeIfPresent(String.self, forKey: .srtMode) ?? d.srtMode
        d.srtLatencyMs = try c.decodeIfPresent(Int.self, forKey: .srtLatencyMs) ?? d.srtLatencyMs
        d.srtPassphrase = try c.decodeIfPresent(String.self, forKey: .srtPassphrase) ?? d.srtPassphrase
        d.srtStreamID = try c.decodeIfPresent(String.self, forKey: .srtStreamID) ?? d.srtStreamID
        d.customURL = try c.decodeIfPresent(String.self, forKey: .customURL) ?? d.customURL
        d.videoCodec = try c.decodeIfPresent(String.self, forKey: .videoCodec) ?? "h264"       // missing = what it was then, not today's default
        d.videoKbps = try c.decodeIfPresent(Int.self, forKey: .videoKbps) ?? d.videoKbps
        d.audioKbps = try c.decodeIfPresent(Int.self, forKey: .audioKbps) ?? d.audioKbps
        d.keyintSeconds = try c.decodeIfPresent(Double.self, forKey: .keyintSeconds) ?? d.keyintSeconds
        d.hardwareEncoder = try c.decodeIfPresent(Bool.self, forKey: .hardwareEncoder) ?? d.hardwareEncoder
        d.recordFolder = DefaultsMigration.modernize(try c.decodeIfPresent(String.self, forKey: .recordFolder) ?? d.recordFolder)
        d.recordContainer = try c.decodeIfPresent(String.self, forKey: .recordContainer) ?? "mov"
        d.ndiName = try c.decodeIfPresent(String.self, forKey: .ndiName) ?? d.ndiName
        d.omtName = c.value(.omtName, d.omtName)
        d.omtQuality = c.value(.omtQuality, d.omtQuality)
        d.deckLinkIndex = try c.decodeIfPresent(Int.self, forKey: .deckLinkIndex) ?? d.deckLinkIndex
        d.deckLinkName = c.value(.deckLinkName, d.deckLinkName)
        d.deckLinkID = c.value(.deckLinkID, d.deckLinkID)
        d.deckLinkKey = c.value(.deckLinkKey, d.deckLinkKey)
        d.orientation = c.value(.orientation, OutputOrientation())
        d.deckLinkAlphaMode = c.value(.deckLinkAlphaMode,
                                      d.deckLinkKey ? "premultiplied" : d.deckLinkAlphaMode)
        d.bus = c.value(.bus, d.bus)
        d.splitMinutes = c.value(.splitMinutes, d.splitMinutes)
        d.audioBus = c.value(.audioBus, d.audioBus)
        d.rtmpUsername = c.value(.rtmpUsername, d.rtmpUsername)
        d.rtmpPassword = c.value(.rtmpPassword, d.rtmpPassword)
        d.delaySeconds = c.value(.delaySeconds, d.delaySeconds)
        d.delayStorage = c.value(.delayStorage, d.delayStorage)
        d.delayFolder = c.value(.delayFolder, d.delayFolder)
        d.extraAudioBuses = c.value(.extraAudioBuses, d.extraAudioBuses)
        d.returnFeed = c.value(.returnFeed, d.returnFeed)
        d.backupFolder = c.value(.backupFolder, d.backupFolder)
        d.spillToBackupWhenFull = c.value(.spillToBackupWhenFull, d.spillToBackupWhenFull)
        d.spillFolder = c.value(.spillFolder, d.spillFolder)
        d.outHeight = c.value(.outHeight, d.outHeight)
        d.fpsDivisor = c.value(.fpsDivisor, d.fpsDivisor)
        d.platformID = c.value(.platformID, d.platformID)
        d.aspect = c.value(.aspect, d.aspect)
        d.fill = c.value(.fill, d.fill)
        d.cropX = min(max(c.value(.cropX, d.cropX), 0), 1)
        d.reframeHeight = c.value(.reframeHeight, d.reframeHeight)
        d.metalFXUpscale = c.value(.metalFXUpscale, d.metalFXUpscale)
        d.customFormat = c.value(.customFormat, d.customFormat)
        d.fmtWidth = c.value(.fmtWidth, d.fmtWidth)
        d.fmtHeight = c.value(.fmtHeight, d.fmtHeight)
        d.fmtNum = c.value(.fmtNum, d.fmtNum)
        d.fmtDen = max(1, c.value(.fmtDen, d.fmtDen))
        d.fmtInterlaced = c.value(.fmtInterlaced, d.fmtInterlaced)
        d.verifyTLS = c.value(.verifyTLS, d.verifyTLS)
        d.cbr = c.value(.cbr, d.cbr)
        d.ccEnabled = c.value(.ccEnabled, d.ccEnabled)
        d.ccSource = c.value(.ccSource, d.ccSource)
        d.source = try? c.decodeIfPresent(BusSource.self, forKey: .source)
        d.audioMinusInput = try? c.decodeIfPresent(UUID.self, forKey: .audioMinusInput)
        d.audioMinusInput2 = try? c.decodeIfPresent(UUID.self, forKey: .audioMinusInput2)
        self = d
    }
}

// MARK: - Broadcast delay storage (RAM / disk)
extension OutputConfig {
    static let maxDelaySeconds = 6 * 3600

    static var defaultDelayFolder: String {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() as NSString).appendingPathComponent("Library/Caches")
        return (caches as NSString).appendingPathComponent("HongMix/DelayBuffer")
    }

    var delayFolderPath: String {
        ((delayFolder.isEmpty ? OutputConfig.defaultDelayFolder : delayFolder) as NSString).expandingTildeInPath
    }

    var effectiveDelaySeconds: Int { max(0, min(OutputConfig.maxDelaySeconds, delaySeconds)) }

    /// The delay goes to disk ("auto": anything longer than a minute).
    var delayUsesDisk: Bool {
        guard effectiveDelaySeconds > 0 else { return false }
        switch delayStorage {
        case "memory": return false
        case "disk": return true
        default: return effectiveDelaySeconds > 60
        }
    }

    /// Bytes per second of the encoded output (video + all audio tracks).
    func encodedBytesPerSecond(format: VideoFormat) -> Double {
        var videoBits = Double(videoKbps) * 1000
        if videoCodec == "prores" {   // ProRes 422 ≈ 147 Mbit/s at 1080p29.97 → scale by pixels × fps
            videoBits = 147_000_000 * Double(format.width * format.height) / (1920 * 1080) * format.fps / 29.97
        }
        let tracks = 1 + (kind == .record ? extraBusIndices.count : 0)
        return (videoBits + Double(audioKbps * 1000 * tracks)) / 8
    }

    /// Space the delay needs (10 % container/burst margin).
    func delayBytesNeeded(format: VideoFormat) -> Int64 {
        Int64(encodedBytesPerSecond(format: format) * Double(effectiveDelaySeconds) * 1.1)
    }

    /// Free space on the volume holding `path` (walks up to the nearest existing folder).
    /// Same measure as DiskSpace.freeBytes (one implementation; blocking, see there).
    static func freeSpace(at path: String) -> Int64? { DiskSpace.freeBytes(at: path) }

    static func bytesText(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }

    /// One-line summary for the settings screen: storage, space needed, free space, hours that would fit.
    func delaySummary(format: VideoFormat) -> String {
        let need = delayBytesNeeded(format: format)
        guard delayUsesDisk else {
            return Lf("메모리에 보관 · 약 %@ 사용", OutputConfig.bytesText(need))
        }
        let free = OutputConfig.freeSpace(at: delayFolderPath) ?? 0
        let perHour = encodedBytesPerSecond(format: format) * 3600 * 1.1
        let hours = perHour > 0 ? Double(free) / perHour : 0
        var text = Lf("디스크에 보관 · 필요 %@ · 남은 공간 %@ (이 비트레이트로 최대 약 %@시간)",
                      OutputConfig.bytesText(need), OutputConfig.bytesText(free), String(format: "%.1f", hours))
        if free < need + OutputConfig.delayDiskReserve { text += " — " + L("공간 부족!") }
        return text
    }

    /// Free space we never use (keeps macOS and recordings alive).
    static let delayDiskReserve: Int64 = 2_000_000_000

    /// Removes disk buffers left behind by a previous run that did not stop cleanly.
    static func cleanupStaleDelayBuffers(in folder: String) {
        let fm = FileManager.default
        let mine = "HongMix-delay-\(ProcessInfo.processInfo.processIdentifier)-"
        guard let items = try? fm.contentsOfDirectory(atPath: folder) else { return }
        for it in items where it.hasPrefix("HongMix-delay-") && !it.hasPrefix(mine) {
            try? fm.removeItem(atPath: (folder as NSString).appendingPathComponent(it))
        }
    }
}

// MARK: - Recording safety (backup recording, continue on another disk, disk time left)
extension OutputConfig {
    /// Free space kept when continuing on another disk: below this the recording moves to the spill disk.
    static let recordDiskReserve: Int64 = 2_000_000_000

    var backupFolderPath: String? {
        let f = backupFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        return kind == .record && !f.isEmpty ? (f as NSString).expandingTildeInPath : nil
    }

    /// Folder the recording continues in when its disk is full (nil = off).
    var spillFolderPath: String? {
        guard kind == .record, spillToBackupWhenFull else { return nil }
        let f = spillFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        if !f.isEmpty { return (f as NSString).expandingTildeInPath }
        return backupFolderPath
    }

    /// Estimated bytes/s before a measurement exists (ProRes profiles scaled from ProRes 422).
    func estimatedRecordBytesPerSecond(format: VideoFormat) -> Double {
        guard videoCodec.hasPrefix("prores"), videoCodec != "prores" else { return encodedBytesPerSecond(format: format) }
        var c = self
        c.videoCodec = "prores"
        let scale: Double = videoCodec == "prores_proxy" ? 0.31 : videoCodec == "prores_lt" ? 0.69 : videoCodec == "prores_hq" ? 1.5 : 1
        return c.encodedBytesPerSecond(format: format) * scale
    }
}

extension MultiCorderSettings {
    /// Bytes/s of all MultiCorder ISO files together (each file: this codec / bitrate + one 192 kbps audio track).
    func bytesPerSecond(files: Int, format: VideoFormat) -> Double {
        guard files > 0 else { return 0 }
        var c = OutputConfig(kind: .record, name: "MultiCorder")
        c.videoCodec = videoCodec
        c.videoKbps = videoKbps
        c.audioKbps = 192
        c.extraAudioBuses = ""
        return c.estimatedRecordBytesPerSecond(format: format) * Double(files)
    }
}

/// Disk helpers for the recording-safety estimate (real free space, not "purgeable" space: a recording
/// fails when the volume is really full).
enum RecordDisk {
    /// Nearest existing folder for a file or folder path.
    static func existingFolder(_ path: String) -> String {
        var p = path
        var isDir: ObjCBool = false
        let fm = FileManager.default
        if fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue { return p }
        p = (p as NSString).deletingLastPathComponent
        while !p.isEmpty, p != "/", !fm.fileExists(atPath: p) { p = (p as NSString).deletingLastPathComponent }
        return p.isEmpty ? "/" : p
    }

    /// What the record outputs writing to `folder`'s volume need together (main file and a backup on that volume).
    /// shortcut: MultiCorder ISOs aren't counted (DiskTestRow says so); add them when ISO rates are estimated.
    /// `extra`: other writers to count when they go to the same volume (MultiCorder ISO files: folder, bytes/s).
    static func neededBytesPerSecond(onVolumeOf folder: String, configs: [OutputConfig], format: VideoFormat,
                                     extra: [(folder: String, bytesPerSecond: Double)] = []) -> Double {
        func volume(_ p: String) -> NSObject? {
            let u = URL(fileURLWithPath: existingFolder((p as NSString).expandingTildeInPath))
            return (try? u.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        }
        guard let target = volume(folder) else { return 0 }
        var total = 0.0
        for c in configs where c.kind == .record {
            let rate = c.estimatedRecordBytesPerSecond(format: format)
            for f in [c.recordFolder, c.backupFolder] where !f.isEmpty && volume(f) == target { total += rate }
        }
        for x in extra where x.bytesPerSecond > 0 && !x.folder.isEmpty && volume(x.folder) == target { total += x.bytesPerSecond }
        return total
    }

    static func freeBytes(_ path: String) -> Int64? {
        var st = statfs()
        guard statfs(existingFolder(path), &st) == 0 else { return nil }
        return Int64(st.f_bavail) * Int64(st.f_bsize)
    }

    /// 2.9.2: `statfs`/`stat` can block for seconds on a stalled NAS or USB disk, and the recording-safety
    /// estimate runs on the main thread every second — it reads these instead: measured in the background,
    /// at most ~2 s old. nil = not measured yet. A failed measurement, or one stuck for over 10 s (disk gone,
    /// NAS hung), reads as 0 bytes free, as before 2.9.2, so the recording-safety alarm still fires.
    static func cachedFreeBytes(_ path: String) -> Int64? {
        switch probe.value("free:" + path, { freeBytes(path) }) {
        case .pending: return nil
        case .measured(let v): return v ?? 0
        case .stuck: return 0
        }
    }
    /// 3.0.2: the disk a folder under /Volumes belongs to is there. nil = not known yet, or it does not answer.
    static func cachedMounted(_ folder: String) -> Bool? {
        let c = ((folder as NSString).expandingTildeInPath as NSString).pathComponents
        guard c.count > 2, c[1] == "Volumes" else { return true }
        let root = "/Volumes/" + c[2]
        guard case .measured(let v) = probe.value("mnt:" + root, {
            var l = stat(), s = statfs()
            if lstat(root, &l) == 0, l.st_mode & S_IFMT == S_IFLNK { return 1 }      // the start volume's own name there is a link
            guard statfs(root, &s) == 0 else { return 0 }
            let on = withUnsafeBytes(of: s.f_mntonname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            return on == root ? 1 : 0                       // an empty folder left behind is not the disk
        }) else { return nil }
        return v == 1
    }
    static func cachedVolumeID(_ path: String) -> UInt64? {
        guard case .measured(let v) = probe.value("vol:" + path, { volumeID(path).map { Int64(bitPattern: $0) } }) else { return nil }
        return v.map { UInt64(bitPattern: $0) }
    }
    /// Disks that share their free space have the same number: all volumes of one APFS container, else one volume.
    static func cachedSpaceID(_ path: String) -> UInt64? {
        guard case .measured(let v) = probe.value("space:" + path, { spaceID(path).map { Int64(bitPattern: $0) } }) else { return nil }
        return v.map { UInt64(bitPattern: $0) }
    }
    static func spaceID(_ path: String) -> UInt64? {
        var st = statfs()
        guard statfs(existingFolder(path), &st) == 0 else { return nil }
        let type = withUnsafeBytes(of: &st.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let from = withUnsafeBytes(of: &st.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        // "/dev/disk3s5": volume 5 of the container disk3
        if type == "apfs", from.hasPrefix("/dev/disk"), let n = UInt64(from.dropFirst(9).prefix { $0.isNumber }) { return 1 << 62 | n }
        return volumeID(path)
    }
    static func cachedSameVolume(_ a: String, _ b: String) -> Bool {
        guard let x = cachedVolumeID(a), let y = cachedVolumeID(b) else { return false }
        return x == y
    }

    private static let probe = Probe()
    private final class Probe: @unchecked Sendable {
        enum Reading { case pending, measured(Int64?), stuck }
        private let lock = NSLock()
        private var values: [String: (v: Int64?, at: CFTimeInterval)] = [:]
        private var busySince: [String: CFTimeInterval] = [:]
        /// concurrent: one hung disk must not hold up the others (busySince keeps one probe per key)
        private let queue = DispatchQueue(label: "HongMix.recorddisk", qos: .utility, attributes: .concurrent)
        func value(_ key: String, _ measure: @escaping () -> Int64?) -> Reading {
            lock.lock(); defer { lock.unlock() }
            let now = ProcessInfo.processInfo.systemUptime
            let hit = values[key]
            if let since = busySince[key] {
                if now - since > 10 { return .stuck }
            } else if hit.map({ now - $0.at > 2 }) ?? true {
                busySince[key] = now
                queue.async {
                    let v = measure()
                    self.lock.lock()
                    self.values[key] = (v, ProcessInfo.processInfo.systemUptime); self.busySince[key] = nil
                    self.lock.unlock()
                }
            }
            guard let hit else { return .pending }
            return .measured(hit.v)
        }
    }

    static func volumeID(_ path: String) -> UInt64? {
        var sb = stat()
        guard stat(existingFolder(path), &sb) == 0 else { return nil }
        return UInt64(bitPattern: Int64(sb.st_dev))
    }

    /// "38분" / "1시간 12분"
    static func durationText(_ seconds: Double) -> String {
        let m = max(0, Int(seconds / 60))
        if m >= 60 { return m % 60 == 0 ? Lf("%@시간", "\(m / 60)") : Lf("%@시간 %@분", "\(m / 60)", "\(m % 60)") }
        return Lf("%@분", "\(m)")
    }
}

/// Measured write rate over the last ~30 s (bytes/s), from bytes_written samples.
struct WriteRateMeter {
    private var samples: [(t: Double, bytes: Int64)] = []

    mutating func reset() { samples.removeAll() }

    mutating func add(_ bytes: Int64, at t: Double = ProcessInfo.processInfo.systemUptime) {
        if let last = samples.last, bytes < last.bytes { samples.removeAll() }   // counter restarted
        samples.append((t, bytes))
        while let f = samples.first, t - f.t > 31 { samples.removeFirst() }
    }

    /// nil until ~5 s have been measured.
    var bytesPerSecond: Double? {
        guard let f = samples.first, let l = samples.last, l.t - f.t >= 5, l.bytes > f.bytes else { return nil }
        return Double(l.bytes - f.bytes) / (l.t - f.t)
    }
}

/// One second of a network output, for the stream monitor popover (bars per second, orange where drops happened).
struct StreamSample {
    var time: Date
    var kbps: Double
    var framesDropped: Int      // frames dropped during this second
    var queueDepth: Int         // encoder input queue
    var connected: Bool
    var rttMs: Double?          // SRT only
    var lossPercent: Double?
    var retransmitted: Int?     // packets retransmitted during this second
}

/// One running (or idle) output destination.
final class OutputChannel: ObservableObject, Identifiable {
    let id: UUID
    @Published var config: OutputConfig {
        didSet {
            defer { syncRouting() }
            // on air: it shows another source, so it shares its encoder with nobody until the next start. Before the picture changes:
            // else its new picture could go into the shared encoder, and the others would leave that
            guard startedKey != nil, config.source != oldValue.source || (config.source == nil && config.bus != oldValue.bus) else { return }
            shareKey = nil; startedKey = nil
            lock.lock()
            if let f = ffOut { mc_output_share_moved(f) }
            lock.unlock()
        }
    }
    @Published private(set) var running = false
    @Published private(set) var state: Int32 = Int32(MC_STATE_IDLE)
    @Published private(set) var message: String = "" {
        didSet { if message != oldValue, !message.isEmpty { AppLog.info("Output \(config.name): \(message)") } }
    }
    @Published private(set) var statsText: String = ""
    private static weak var mainRecording: OutputChannel?      // 3.0.2, main thread
    private static weak var firstOther: OutputChannel?         // the first recording of something else than Program
    /// Shared encode: outputs on this one's encoder, itself included (1 = its own, 0 = not running). About once a second.
    private(set) var sharedWith = 0
    private var shareKey: String?                   // main thread: what this run was started with; nil = its own encoder
    private var startedKey: String?                 // main thread: the same, whatever happened since
    /// Running outputs with the same key need one encoder together (EncodeLoad).
    var sharedEncoderKey: String? { running ? shareKey : nil }
    private(set) var framesLost: Int64 = 0          // 3.0.2: pictures this output's encoder lost since it started (API)
    @Published private(set) var lastFile: String = ""
    /// Latest encoder bitrate (not published — read by the health history every second).
    private(set) var lastKbps: Double = 0
    /// Broadcast delay currently held back (ms), from the encoder thread.
    @Published private(set) var delayBufferedMs: Int = 0
    @Published private(set) var delayDumped = false
    /// The delay is currently held on disk / bytes on disk.
    @Published private(set) var delayOnDisk = false
    @Published private(set) var delayDiskBytes: Int64 = 0
    private static var cleanedDelayFolders = Set<String>()

    // Recording safety (record outputs)
    /// Backup (mirror) file being written now ("" = none).
    @Published private(set) var backupFile: String = ""
    /// 0 = no backup recording, 1 = writing, 2 = failed/stopped (the main recording goes on).
    @Published private(set) var backupState = 0
    /// The record disk failed; the recording continues in the backup file.
    @Published private(set) var mainDiskFailed = false
    /// Times the recording continued on another disk because the record disk was full.
    @Published private(set) var spillCount = 0
    /// Recording time left on the record disk (incl. the spill disk), nil = unknown / not recording.
    @Published fileprivate(set) var remainingSeconds: Double?
    /// Recording time left on the backup disk while backing up.
    @Published fileprivate(set) var backupRemainingSeconds: Double?
    /// Measured (else estimated) bytes/s written to the recording.
    private(set) var writeBytesPerSecond: Double = 0
    private var writeRate = WriteRateMeter()
    private var lastWarningSeq: Int32 = 0
    /// Safety events from the encoder (backup failed, continued on another disk…), drained by RecordingSafety.
    var pendingSafetyMessages: [String] = []

    // Stream monitor (network outputs)
    static let historySeconds = 60
    /// Last 60 s, one sample per second (oldest first).
    @Published private(set) var history: [StreamSample] = []
    /// Reconnects since the output was started.
    @Published private(set) var reconnectCount = 0
    /// When the current connection came up (nil while not connected).
    @Published private(set) var connectedSince: Date?
    private(set) var wasConnected = false
    private var lostConnection = false
    private var lastDroppedTotal: Int64 = 0
    private var lastRetrans: Int64?
    /// Time since the output was started.
    var uptime: TimeInterval? { running ? Date().timeIntervalSince(startedAt) : nil }

    /// 2.9.6: an error was reported since the last good connection. Stays set while a stream reconnects
    /// (CONNECTING ↔ ERROR), so a failing stream is never shown as running/green between tries.
    @Published private(set) var failing = false
    /// 3.0.6: connected, but the line takes less than the stream's bitrate, now or in the last five seconds: STREAM blinks orange.
    @Published private(set) var lineSlow = false
    private var lineSlowAt: Date?
    enum Health { case idle, connecting, live, failing }
    /// What every status view shows (Statistics checklist, status dot, output list): one rule everywhere.
    var health: Health {
        if state == Int32(MC_STATE_ERROR) || (running && failing) { return .failing }
        guard running else { return .idle }
        return state == Int32(MC_STATE_RUNNING) ? .live : .connecting
    }
    var firstMessageLine: String { String(message.split(separator: "\n", maxSplits: 1).first ?? "") }

    /// Status callback (main thread): counts reconnects of network outputs.
    private func noteState(_ s: Int32) {
        guard config.kind == .stream else { return }
        if s == Int32(MC_STATE_RUNNING) {
            if lostConnection { reconnectCount += 1 }
            lostConnection = false
            wasConnected = true
            if connectedSince == nil { connectedSince = Date() }      // a warning comes with the state it is in
        } else if s == Int32(MC_STATE_CONNECTING) || s == Int32(MC_STATE_ERROR) {
            if wasConnected { lostConnection = true }
            connectedSince = nil
            lineSlowAt = nil
            if lineSlow { lineSlow = false }      // the next connection is measured anew
        }
    }

    // MARK: shared encode (option)
    /// Bool, default ON: outputs that send the same picture with the same encoder settings are encoded once. Read at each start.
    static let sharedEncodeKey = "sharedEncode"
    static var sharedEncode: Bool { UserDefaults.standard.object(forKey: sharedEncodeKey) as? Bool ?? true }
    /// Bool, default ON (3.0.6): a stream whose line is slower than its bitrate makes less until it catches up. Read all the time.
    static let followLineKey = "streamFollowsLine"
    static var followLine: Bool { UserDefaults.standard.object(forKey: followLineKey) as? Bool ?? true }
    /// Says that two outputs show the same picture and are encoded the same; nil = this one gets its own encoder. mc_output.c checks the
    /// encoder settings again, and with every picture that it is the same one.
    /// Not shared: ProRes, captions (they are in the picture data), 9:16 / 1:1 (each output moves its crop by itself), CPU encoding.
    static func shareKey(_ c: OutputConfig, format f: VideoFormat) -> String? {
        guard sharedEncode, c.kind == .stream || c.kind == .record, c.hardwareEncoder,
              c.videoCodec == "h264" || c.videoCodec == "hevc", !(c.ccEnabled && c.ccSupported), c.aspect == .original else { return nil }
        // the header goes into the packets or beside them, so MPEG-TS (SRT, UDP) and RTMP / MOV / MP4 are two kinds
        let url = c.kind == .stream ? c.streamURL().lowercased() : ""
        let ts = c.kind == .record ? c.recordContainer == "ts" : ["srt:", "udp:", "rtp:"].contains { url.hasPrefix($0) }
        let o = c.orientation
        let source: String = c.source.map { "\($0)" } ?? "bus \(max(1, min(4, c.bus)))"
        let turn: String = "turn \(o.rotation) \(o.flipH) \(o.flipV)"
        let program: String = "\(f.width)x\(f.height) \(f.fpsNum)/\(f.fpsDen)"
        let size: String = "to \(c.outHeight) 1/\(OutputScaler.divisor(c.fpsDivisor, programFPS: f.fps))"
        // a recording is not opened like a stream (above 1080p it has no bitrate limit; try_open_video)
        let rate: String = c.kind == .stream ? (c.cbr ? "stream cbr" : "stream") : "file"
        let encoder: String = "\(c.videoCodec) \(c.videoKbps) \(c.keyintSeconds) \(rate)"
        let parts: [String] = [source, turn, program, size, encoder, ts ? "ts" : "global", "delay \(c.effectiveDelaySeconds)"]
        return parts.joined(separator: "|")
    }

    // MARK: recording auto-retry (eng/core)
    /// UserDefaults key (Bool, default ON): a recording whose file fails (write error, disk gone) starts again into a
    /// NEW file after 2 / 5 / 10 / 10 / 10 s, at most 5 tries per incident. A stop by the user ends it.
    static let recordAutoRetryKey = "recordAutoRetry"
    static var recordAutoRetry: Bool { UserDefaults.standard.object(forKey: recordAutoRetryKey) as? Bool ?? true }
    static let retryDelays: [Double] = [2, 5, 10, 10, 10]
    /// A recording that ran this long since its last (re)start counts as healthy: the next failure is a new incident.
    static let retryHealthySeconds: Double = 60
    private var retryAttempt = 0
    private var retryWork: DispatchWorkItem?
    private var recordRunningSince: Date?

    /// 3.0.2, main thread: this recording should run and does not write (RecordingStop). The recorder's own text.
    private(set) var fault: String?
    private(set) var faults = 0                 // a new one shows again after Close
    private(set) var faultHadFile = false       // it had recorded before that
    var retries: (done: Int, gaveUp: Bool) { (retryAttempt, retryAttempt >= Self.retryDelays.count && retryWork == nil && state == Int32(MC_STATE_ERROR)) }
    /// 3.0.2: this run only, like codecOnce; the saved folder stays.
    private(set) var folderOnce: String?
    var folderNow: String { folderOnce ?? config.recordFolder }

    private func noteFault(_ text: String) {
        if fault == nil { faults += 1; faultHadFile = recordRunningSince != nil }
        fault = text
    }

    /// Started anew by someone: what the last run or try left does not count any more.
    func newRun() { folderOnce = nil; fault = nil; lateStart.cancel() }
    private var lateStart = LateStart()
    /// It starts by itself if its disk answers soon: Stop has something to cancel although it does not run.
    var waitsForDisk: Bool { !running && lateStart.waits }
    /// After a crash: it was paused, and begins like that when its disk answers.
    var pausesLate = false

    /// "Record to another folder": a new file there at once, for as long as this recording runs.
    func recordElsewhere(_ folder: String, format: VideoFormat) {
        guard config.kind == .record, fault != nil else { return }     // it records again meanwhile: nothing to do
        folderOnce = folder
        retryWork?.cancel(); retryWork = nil
        retryAttempt = 0
        if running { restartRecordingFile() } else { _ = start(format: format) }
    }

    /// Status callback (main thread), record outputs: schedule a restart into a new file after a failure.
    private func noteRecordState(_ s: Int32, _ text: String = "") {
        guard config.kind == .record, running else { return }
        if s == Int32(MC_STATE_ERROR) { noteFault(text) }
        if s == Int32(MC_STATE_RUNNING) {
            fault = nil
            recordRunningSince = Date()
            return
        }
        guard s == Int32(MC_STATE_ERROR), Self.recordAutoRetry, retryWork == nil else { return }
        if let since = recordRunningSince, Date().timeIntervalSince(since) >= Self.retryHealthySeconds { retryAttempt = 0 }
        recordRunningSince = nil
        guard retryAttempt < Self.retryDelays.count else {
            let m = Lf("녹화 자동 재시작을 %@번 시도했지만 실패했습니다. 디스크를 확인하세요.", "\(Self.retryDelays.count)")
            pendingSafetyMessages.append(m)
            message += " · " + m
            return
        }
        let delay = Self.retryDelays[retryAttempt]
        retryAttempt += 1
        let note = Lf("녹화 오류 — %@초 후 새 파일로 다시 시작합니다 (%@/%@)", "\(Int(delay))", "\(retryAttempt)",
                      "\(Self.retryDelays.count)")
        pendingSafetyMessages.append(note)
        message += " · " + note
        let gen = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.retryWork = nil
            // stopped by the user, or started again meanwhile: nothing to do
            guard self.running, self.generation == gen, self.config.kind == .record else { return }
            self.restartRecordingFile()
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Main thread: closes the failed encoder and starts the same recording into a new file. REC stays on.
    private func restartRecordingFile() {
        lock.lock()
        let f = ffOut, box = ffBox
        ffOut = nil
        ffBox = nil
        lock.unlock()
        generation += 1   // late callbacks of the failed encoder are stale
        let lossName = config.name
        if let f {
            EncoderLoss.closeLater {
                EncoderLoss.close(.recording, f, name: lossName)
                box?.release()
            }
        } else {
            box?.release()
        }
        let keepStarted = startedAt
        running = false
        if let err = restart() {
            // could not even open the new file: stay "recording" in error and try again (bounded by retryAttempt)
            running = true
            state = Int32(MC_STATE_ERROR)
            AppLog.info("Output \(config.name): auto-restart failed: \(err)")
            noteRecordState(Int32(MC_STATE_ERROR), fault ?? err)
            return
        }
        startedAt = keepStarted   // the REC timer keeps counting; the new file has its own start
        let m = Lf("녹화를 새 파일로 다시 시작했습니다: %@", "\((lastFile as NSString).lastPathComponent)")
        pendingSafetyMessages.append(m)
        AppLog.info("Output \(config.name): \(m)")
    }

    // MARK: DeckLink options (eng/core; both default OFF = old behaviour)
    /// Bool: DeckLink output scheduled by the card's clock (ScheduleVideoFrame, 3-frame preroll) instead of
    /// DisplayVideoFrameSync. Read at start.
    static let deckLinkScheduledKey = "decklinkScheduledOutput"
    private var lastDLBad: Int64 = 0
    /// Hotplug recovery (DeckLinkHotplug.key): the device this output opened (name as listed).
    private var dlDeviceName: String?
    /// The device was unplugged while this output ran; it re-opens when a device of that name arrives.
    private(set) var dlLost = false
    private var dlRecoverWork: DispatchWorkItem?
    private var dlRecoverTries = 0

    /// Main thread (DeckLinkHotplug): a device arrived or was removed.
    func deckLinkHotplug(arrived: Bool, name: String) {
        guard config.kind == .decklink, running, let mine = dlDeviceName, mine == name else { return }
        if !arrived {
            guard !dlLost else { return }
            lock.lock()
            let d = dlOut
            dlOut = nil
            lock.unlock()
            dlLost = true
            dlRecoverTries = 0
            state = Int32(MC_STATE_ERROR)
            message = L("DeckLink 장치 분리됨 — 다시 연결되면 자동으로 복구합니다")
            // the card is gone: close off the main thread (the SDK may take a moment to give up on it)
            if let d { DeckLinkCloser.close { mc_decklink_out_close(d) } }
            return
        }
        guard dlLost, dlRecoverWork == nil else { return }
        scheduleDeckLinkRecover(after: 1.0)   // let the driver settle
    }

    private func scheduleDeckLinkRecover(after delay: Double) {
        let gen = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.dlRecoverWork = nil
            guard self.running, self.dlLost, self.generation == gen else { return }
            self.dlRecoverTries += 1
            let c = self.config
            var err: String? = L("DeckLink 장치를 찾을 수 없음")
            if DeckLinkDevice.locate(name: c.deckLinkName, id: c.deckLinkID, index: c.deckLinkIndex) != nil {
                let keepStarted = self.startedAt
                self.running = false
                err = self.restart()
                if err == nil {
                    self.startedAt = keepStarted
                    self.dlLost = false
                    self.message += " · " + L("DeckLink 장치가 다시 연결되어 출력을 복구했습니다")
                    return
                }
                self.running = true
                self.state = Int32(MC_STATE_ERROR)
            }
            AppLog.info("Output \(self.config.name): DeckLink recovery try \(self.dlRecoverTries) failed: \(err ?? "")")
            if self.dlRecoverTries < 3 { self.scheduleDeckLinkRecover(after: 2.0) }   // else wait for the next arrival
            else { self.dlRecoverTries = 0 }
        }
        dlRecoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Phone intercom: this stream carries Program as it is, so its packets can also be the director picture.
    var canFeedIntercom: Bool {
        running && config.kind == .stream && config.videoCodec == "h264" && config.source == nil && config.bus == 1
            && config.aspect == .original && config.orientation.isIdentity && !config.returnFeed
    }
    /// nil = off. Main thread; harmless to repeat.
    func intercomTap(_ t: IntercomPicture.PacketTap?) {
        lock.lock()
        if let f = ffOut { mc_output_tap(f, t == nil ? nil : IntercomPicture.PacketTap.callback, t.map { Unmanaged.passUnretained($0).toOpaque() }) }
        lock.unlock()
    }

    /// Throw the delayed part away and go live (profanity/accident button).
    func dumpDelay() {
        lock.lock(); let f = ffOut; lock.unlock()
        if let f = f { mc_output_dump_delay(f); delayDumped = true }
    }

    private let lock = OSAllocatedUnfairLock()   // 2.9.4 A17: render thread pushes; owner boost, never held across a close
    private var ffOut: OpaquePointer? { didSet { let v = ffOut; audioTargets.withLock { $0.ff = v } } }
    /// 3.0.2 (#143): this run was opened with closed captions (cc608) — fixed until the output restarts.
    private var ccOpened = false
    /// Closed captions go out now (main thread: ffOut is set and cleared there).
    var ccActive: Bool { ccOpened && ffOut != nil && config.ccEnabled }
    enum CCPush { case sent, skipped, off }
    /// Main thread. A line is skipped (not queued) when the output already holds more than the backlog limit.
    /// `force`: a clear goes out even over the limit (else the last line could stay on screen).
    func pushCC(_ pairs: [UInt16], force: Bool = false) -> CCPush {
        guard ccOpened, let f = ffOut else { return .off }
        if !force && Int(mc_output_cc_pending(f)) > ClosedCaptionFeed.backlogPairs { return .skipped }
        let n = pairs.withUnsafeBufferPointer { mc_output_push_cc(f, $0.baseAddress, Int32($0.count)) }
        return n > 0 ? .sent : .skipped
    }
    /// Pairs waiting in this output (-1 = no captions on this run).
    var ccPending: Int { ffOut.map { Int(mc_output_cc_pending($0)) } ?? -1 }
    /// Status-callback context of ffOut (released after mc_output_close returns).
    private var ffBox: Unmanaged<OutputStatusBox>?
    /// Bumped on every start/stop. A status callback carries the generation it was opened with, so a
    /// late "중지됨" from a closing encoder can never overwrite the state of the one that replaced it.
    private var generation = 0
    private var ndiOut: OpaquePointer? { didSet { let v = ndiOut; audioTargets.withLock { $0.ndi = v } } }
    /// Receivers of the NDI output (lock; refreshed once a second, and every 6th frame while there are none). With
    /// none, neither the frame nor the audio is copied into the sender (~400 MB/s at 1080p50 for nobody). Starts at 1
    /// so a new sender sends until it is counted.
    private var ndiReceivers: Int32 = 1 { didSet { let v = ndiReceivers > 0; audioTargets.withLock { $0.ndiLive = v } } }
    /// 2.9.5 (review): the audio handles under their own short lock, so pushAudio (the audio clock thread when
    /// audioOwnClock is on) never waits behind pushVideo's scaling and weaving, which holds `lock`. A handle is
    /// set to nil here (waiting for a push in progress) before it is closed.
    private struct AudioTargets { var ff: OpaquePointer?; var ndi: OpaquePointer?; var ndiLive = true; var omt: OpaquePointer?; var dl: OpaquePointer?
        var shaping: Int? }      // the shapeRun whose pictures go through shapeQueue: the sound goes behind them; nil = straight on
    private let audioTargets = OSAllocatedUnfairLock(initialState: AudioTargets())
    private var ndiIdleTicks = 0
    /// OMT sender (mc_omt.c counts its receivers itself and compresses nothing while there are none).
    private var omtOut: OpaquePointer? { didSet { let v = omtOut; audioTargets.withLock { $0.omt = v } } }
    private var dlOut: OpaquePointer? { didSet { let v = dlOut; audioTargets.withLock { $0.dl = v } } }
    /// 2.8.9 interlaced DeckLink/NDI: two output frames (fields) woven into one (lock). nil = progressive.
    private var weavePool: CVPixelBufferPool?
    private var weavePoolW = 0, weavePoolH = 0
    /// The buffer the current pair is woven into (lock); handed to the senders with the second field.
    private var weavePB: CVPixelBuffer?
    private var weaveOn = false
    private var weaveUpperFirst = true
    /// A first field has been woven since the buffer was made / sending resumed (no half-old first frame).
    private var weaveHasFirst = false
    private var weaveFirstIndex: Int64 = .min
    /// 2.8.9 per-output format (NDI / DeckLink, lock): frames sent per program tick = convA / convB (0 = all,
    /// unchanged path); convScaler: GPU scale to the output size (nil = program size).
    private var convA: Int64 = 0
    private var convB: Int64 = 0
    private var convScaler: OutputScaler?
    private var format = VideoFormat.defaultFormat
    /// Own size / frame rate for the encoder (lock; set at start).
    private var scaler: OutputScaler?
    /// Turns the picture (rotation / mirror); DeckLink: `fitter` puts a portrait picture back into the SDI frame.
    private var rotator: FrameRotator?
    private var fitter: OutputScaler?
    /// 9:16 / 1:1 picture cut from the program (stream / record); replaces scaler and rotator.
    private var reframer: OutputReframer?
    /// Crop position for the reframer (lock; follows config.cropX live).
    private var liveCropX = 0.5
    private var frameDivisor = 1
    private var startedAt = Date()
    /// When the current recording file began (splits start a new file but keep the output running).
    private(set) var fileStartedAt = Date()
    /// Time 0 of the file being written, also when it went on in another one because its disk was full or failed (up to 1 s late then).
    /// Read by Clip Studio and Telestrator; "New file every" counts from fileStartedAt.
    private(set) var currentFileBegan = Date()
    /// "New file every N minutes" did not work: seconds until the next try (0 = it did), and when that is.
    private var splitWait: Double = 0
    private var splitAgainAt = Date.distantPast
    /// When this output started (nil while stopped) — for the bar's elapsed time.
    /// A failed recording stops its timer, so a dead REC doesn't look like it is still counting.
    var liveSince: Date? {
        guard running else { return nil }
        if config.kind == .record && state == Int32(MC_STATE_ERROR) { return nil }
        // paused: the time recorded so far stands still
        return pausedSince.map { startedAt.addingTimeInterval(Date().timeIntervalSince($0)) } ?? startedAt
    }

    // MARK: recording pause (3.0.7)
    /// Since when this recording is paused, nil = it is not. Nothing is written meanwhile; it goes on in the same file without a hole.
    @Published private(set) var pausedSince: Date?

    /// Main thread. false = nothing changed (not a running recording, or it is that way already).
    @discardableResult
    func setPaused(_ on: Bool) -> Bool {
        guard config.kind == .record, running, (pausedSince != nil) != on else { return false }
        lock.lock()
        let ok = ffOut.map { mc_output_pause($0, on ? 1 : 0) == 0 } ?? true      // none: between two tries, start() pauses the new one
        lock.unlock()
        guard ok else { return false }
        if let since = pausedSince {
            let away = Date().timeIntervalSince(since)
            startedAt.addTimeInterval(away)
            let now = Date()
            fileStartedAt = min(now, fileStartedAt.addingTimeInterval(away))      // "New file every" counts recorded minutes
            currentFileBegan = min(now, currentFileBegan.addingTimeInterval(away))
            writeRate.reset()
        }
        pausedSince = on ? Date() : nil
        AppLog.info("Output \(config.name): " + (on ? "paused" : "goes on in the same file"))
        return true
    }

    /// 3.0.8 Mac link: the only sound this output gets is its own input's (nil in `.some` = none at all), not a bus. nil = by its settings.
    let ownSound: UUID??
    /// Made by the Mac link for the other Mac: starts and stops by itself, never holds up a new format.
    let macLink: Bool
    /// The Mac link's Video Cue picture: only somebody's look at a player, so its input does not count as going out. Main thread.
    var onlyLook = false

    init(config: OutputConfig, ownSound: UUID?? = nil, macLink: Bool = false) {
        self.ownSound = ownSound
        self.macLink = macLink
        self.id = config.id
        self.config = config
        syncRouting()
    }

    /// Thread-safe: an encoder/sender is attached (render thread uses this to decide what to render).
    var hasHandle: Bool {
        lock.lock()
        defer { lock.unlock() }
        return ffOut != nil || ndiOut != nil || omtOut != nil || dlOut != nil
    }

    /// Remote Studio: keep the last frame sent, for the window's preview (one pooled buffer held). Set before start.
    var keepsPreview = false
    private var previewStore: CVPixelBuffer?   // lock
    func previewFrame() -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        return running ? previewStore : nil
    }
    /// The picture this output really sends is reshaped (9:16 / 1:1) — what the preview shows.
    var isReframed: Bool { (config.kind == .stream || config.kind == .record) && config.aspect != .original }

    /// Render-thread copy of the routing (updated from the main thread).
    private var routingStore: (bus: Int, audioBus: Int, extra: [Int], source: BusSource?, minus: UUID?, minus2: UUID?) = (1, 0, [], nil, nil, nil)
    var routing: (bus: Int, audioBus: Int, extra: [Int], source: BusSource?, minus: UUID?, minus2: UUID?) {
        lock.lock()
        defer { lock.unlock() }
        return routingStore
    }

    func syncRouting() {
        let r = (max(1, min(4, config.bus)), AudioBus.index(config.audioBus) ?? 0,
                 config.kind == .record ? config.extraBusIndices : [], config.source,
                 // mix-minus is a stream-output feature: a record/NDI/SDI output keeps its bus even with a stale value
                 config.kind == .stream ? config.audioMinusInput : nil,
                 config.kind == .stream ? config.audioMinusInput2 : nil)
        lock.lock()
        routingStore = r
        liveCropX = config.cropX
        lock.unlock()
    }

    /// Starts the output. Returns an error message on failure.
    /// NDI / DeckLink: what this output sends (size, rate as frames, interlaced) and the cadence from the program.
    struct ExternalFormat { var width, height, num, den: Int; var interlaced: Bool; var a: Int64; var b: Int64; var rateClamped = false }
    static func externalFormat(_ c: OutputConfig, program f: VideoFormat, programInterlaced: Bool) -> ExternalFormat? {
        guard c.customFormat else {
            return ExternalFormat(width: f.width, height: f.height, num: f.fpsNum, den: f.fpsDen, interlaced: programInterlaced, a: 0, b: 0)
        }
        var num = c.fmtNum > 0 ? c.fmtNum : f.fpsNum, den = c.fmtNum > 0 ? max(1, c.fmtDen) : f.fpsDen
        guard c.fmtWidth >= 16, c.fmtHeight >= 16 else { return nil }
        // 2.8.10: a saved output rate above the program's (a 50p output in a 25p show) starts at the program rate
        // instead of failing to start; the status line says so
        var clamped = false
        if Double(num) / Double(den) > f.fps + 0.001 { num = f.fpsNum; den = f.fpsDen; clamped = true }
        let inter = c.fmtInterlaced && CanvasFormat.interlaceAllowed(width: c.fmtWidth, height: c.fmtHeight, num: num, den: den)
        let k = CanvasFormat.cadence(programNum: f.fpsNum, programDen: f.fpsDen, num: num, den: den)
        let same = k.a == k.b
        return ExternalFormat(width: c.fmtWidth & ~1, height: c.fmtHeight & ~1, num: num, den: den, interlaced: inter,
                              a: same ? 0 : k.a, b: same ? 0 : k.b, rateClamped: clamped)
    }

    /// Status-line note when a saved output rate above the program's was lowered (and if that lost the interlace).
    static func clampNote(_ c: OutputConfig, _ x: ExternalFormat) -> String {
        let r = CanvasFormat.rateLabel(num: x.num, den: x.den)
        return c.fmtInterlaced && !x.interlaced ? Lf("출력 레이트를 프로그램(%@)에 맞춤 · 프로그레시브로 송출", r)
                                                : Lf("출력 레이트를 프로그램(%@)에 맞춤", r)
    }

    /// Not started (a check outside the channel said no): show why on the output, like a failed start
    /// (error state, so the note shows in the error color, not grey).
    @discardableResult
    func refuse(_ why: String) -> String { state = Int32(MC_STATE_ERROR); message = why; return why }

    /// 3.0.2: this run only, also when it has to reopen by itself; the saved setting stays.
    var codecOnce: String?

    /// What this run was started with. The API stores some settings for the next start; a restart in the middle of a
    /// run (recording retry, DeckLink re-plugged) and the delay controls go by these, not by what was stored since.
    private(set) var run: OutputConfig?
    private var restarting = false
    var runOrStored: OutputConfig { running ? run ?? config : config }
    private func restart() -> String? {
        restarting = true
        defer { restarting = false }
        return start(format: format)
    }

    @discardableResult
    func start(format: VideoFormat) -> String? {
        if running { return nil }
        if !restarting { pausedSince = nil; pausesLate = false }
        AVSyncTap.shared.abortMeasure(L("녹화·스트리밍·출력이 켜져 측정을 바로 멈췄습니다."))   // B1: test signal off first
        EncoderTestRun.shared.stopForWork()
        self.format = format
        syncRouting()
        var c = config
        if restarting, let r = run {
            (c.outHeight, c.fpsDivisor, c.orientation, c.delaySeconds) = (r.outHeight, r.fpsDivisor, r.orientation, r.delaySeconds)
            (c.backupFolder, c.spillToBackupWhenFull, c.spillFolder) = (r.backupFolder, r.spillToBackupWhenFull, r.spillFolder)
        }
        run = c
        if let codecOnce { c.videoCodec = codecOnce }
        switch c.kind {
        case .stream, .record:
            var url: String
            var container: String? = nil
            if c.kind == .stream {
                url = c.streamURL()
                if url.isEmpty { return fail(L("스트림 주소가 비어 있음")) }
                if c.proto == .srt, c.srtPassphraseBad { return fail(L("SRT 암호는 10–79자여야 합니다")) }
            } else {
                switch nextRecordFile() {
                case .failure(let e): noteFault("녹화 폴더를 만들 수 없음"); return fail(e.message)
                case .success(let r):
                    url = r.path
                    container = r.container
                }
                lastFile = url
            }
            var cfg = mc_output_config()
            let size: (Int, Int)
            var newScaler: OutputScaler?, newRotator: FrameRotator?, newReframer: OutputReframer?
            if c.aspect != .original {
                // 9:16 / 1:1 cut from the program (no rotation: the picture is already upright)
                size = ReframeGeometry.size(aspect: c.aspect, program: (format.width, format.height), height: c.reframeHeight)
                newReframer = OutputReframer(width: size.0, height: size.1, aspect: c.aspect, fill: c.fill,
                                             x: c.cropX, upscale: c.metalFXUpscale)
            } else {
                let turned = c.orientation.size(format.width, format.height)
                size = OutputScaler.size(program: turned, height: c.outHeight)
                newScaler = size == turned ? nil : OutputScaler(width: size.0, height: size.1)
                newRotator = c.orientation.isIdentity ? nil : FrameRotator(c.orientation)
            }
            let div = OutputScaler.divisor(c.fpsDivisor, programFPS: format.fps)
            lock.lock(); scaler = newScaler; rotator = newRotator; reframer = newReframer; frameDivisor = div; lock.unlock()   // the render thread reads them
            cfg.width = Int32(size.0)
            cfg.height = Int32(size.1)
            cfg.fps_num = Int32(format.fpsNum)
            cfg.fps_den = Int32(format.fpsDen * div)
            cfg.video_kbps = Int32(c.videoKbps)
            cfg.audio_kbps = Int32(c.audioKbps)
            cfg.keyint_frames = Int32(max(1.0, (c.keyintSeconds * format.fps / Double(div)).rounded()))
            cfg.reconnect = c.kind == .stream ? 1 : 0
            cfg.hardware = c.hardwareEncoder ? 1 : 0
            cfg.cbr = c.kind == .stream && c.cbr ? 1 : 0
            let cc = c.ccEnabled && c.ccSupported
            cfg.cc608 = cc ? 1 : 0          // 3.0.2 (#143): off = the output is exactly as before
            cfg.pixelbuffer_input = 1
            // 3.0.2: who keeps every picture when the encoder is full: the main recording (the first one of Program that
            // was started), then streams, then Replay, then further recordings and MultiCorder
            var main = false
            if c.kind == .record && (c.source == nil || c.source == .program) {
                if OutputChannel.mainRecording.map({ $0 === self || !$0.running }) ?? true { OutputChannel.mainRecording = self }
                main = OutputChannel.mainRecording === self
            }
            if main, let other = OutputChannel.firstOther {      // Program is recorded now: that one is a further recording again
                if other !== self, other.running {
                    other.lock.lock()
                    if let h = other.ffOut { mc_output_set_priority(h, 0) }
                    other.lock.unlock()
                }
                OutputChannel.firstOther = nil
            }
            // only an input, a mix or a clean feed is recorded: the first such recording is like a stream, not the first to lose
            var alone = false
            if c.kind == .record, !main, !(OutputChannel.mainRecording?.running ?? false) {
                if OutputChannel.firstOther.map({ $0 === self || !$0.running }) ?? true { OutputChannel.firstOther = self }
                alone = OutputChannel.firstOther === self
            }
            cfg.priority = c.kind == .stream || alone ? 2 : (main ? 3 : 0)
            cfg.delay_ms = Int32(c.effectiveDelaySeconds * 1000)
            var delayDir: UnsafeMutablePointer<CChar>? = nil
            if c.delayUsesDisk {
                let folder = c.delayFolderPath
                guard let made = SlowDisk.makeFolder(folder) else { return fail(SlowDisk.noAnswer(folder)) }
                if !made { return fail(Lf("딜레이 버퍼 폴더를 만들 수 없음: %@", folder)) }
                if !OutputChannel.cleanedDelayFolders.contains(folder) {
                    OutputConfig.cleanupStaleDelayBuffers(in: folder)
                    OutputChannel.cleanedDelayFolders.insert(folder)
                }
                let need = c.delayBytesNeeded(format: format)
                if let free = OutputConfig.freeSpace(at: folder), free < need + OutputConfig.delayDiskReserve {
                    return fail(Lf("딜레이용 디스크 공간 부족: 필요 %@ + 여유 %@, 남은 공간 %@. 딜레이를 줄이거나 다른 디스크를 고르세요.",
                                   OutputConfig.bytesText(need), OutputConfig.bytesText(OutputConfig.delayDiskReserve),
                                   OutputConfig.bytesText(free)))
                }
                delayDir = strdup(folder)
            }
            defer { free(delayDir) }
            cfg.delay_dir = UnsafePointer(delayDir)
            cfg.clock_step = c.kind == .record ? Int32(div) : 0      // time of day as timecode
            cfg.extra_audio_tracks = c.kind == .record ? Int32(c.extraBusIndices.count) : 0
            // Recording safety: backup file on a second disk + continue on another disk when full.
            let mirrorPtr: UnsafeMutablePointer<CChar>? = c.backupFolderPath.map { strdup($0) }
            let spillPtr: UnsafeMutablePointer<CChar>? = c.spillFolderPath.map { strdup($0) }
            defer { free(mirrorPtr); free(spillPtr) }
            cfg.mirror_dir = UnsafePointer(mirrorPtr)
            cfg.tls_insecure = c.verifyTLS ? 0 : 1
            cfg.spill_dir = UnsafePointer(spillPtr)
            cfg.spill_reserve_bytes = spillPtr != nil ? OutputConfig.recordDiskReserve : 0
            let uPtr = strdup(url)
            let fPtr: UnsafeMutablePointer<CChar>? = container != nil ? strdup(container!) : nil
            let vPtr = strdup(c.videoCodec)
            defer {
                free(uPtr)
                free(fPtr)
                free(vPtr)
            }
            cfg.url = UnsafePointer(uPtr)
            cfg.format = UnsafePointer(fPtr)
            cfg.video_codec = UnsafePointer(vPtr)
            shareKey = Self.shareKey(c, format: format); startedKey = shareKey
            let kPtr: UnsafeMutablePointer<CChar>? = shareKey.map { strdup($0) }
            defer { free(kPtr) }
            cfg.share_key = UnsafePointer(kPtr)
            generation += 1
            let box = Unmanaged.passRetained(OutputStatusBox(channel: self, generation: generation))
            let handle = mc_output_open(&cfg, { user, state, msg in
                guard let user = user else { return }
                let b = Unmanaged<OutputStatusBox>.fromOpaque(user).takeUnretainedValue()
                let text = msg.map { String(cString: $0) } ?? ""
                DispatchQueue.main.async {
                    // ignore late messages after stop() and from an earlier start (split / restart)
                    guard let me = b.channel, me.running, me.generation == b.generation else { return }
                    me.state = state
                    if state == Int32(MC_STATE_ERROR) { me.failing = true }
                    else if state == Int32(MC_STATE_RUNNING) { me.failing = false }
                    me.message = text.contains("\n") ? text.split(separator: "\n").map { L(String($0)) }.joined(separator: "\n") : L(text)
                    me.noteState(state)
                    me.noteRecordState(state, text)
                }
            }, box.toOpaque())
            guard let h = handle else {
                box.release()
                return fail(L("출력을 시작할 수 없음"))
            }
            if pausedSince != nil { mc_output_pause(h, 1) }      // it failed during a pause: the new file waits as well
            lock.lock()
            ffOut = h
            ffBox = box
            lock.unlock()
            ccOpened = cc
        case .ndi:
            guard mc_ndi_available() != 0 else { return fail(L("NDI 런타임이 설치되어 있지 않음")) }
            guard let x = Self.externalFormat(c, program: format, programInterlaced: SwitcherEngine.liveInterlaced) else {
                return fail(L("출력 크기가 너무 작음"))
            }
            let ndiInter = x.interlaced
            guard let h = mc_ndi_send_open(c.ndiName, Int32(ndiInter && x.num % 2 == 0 ? x.num / 2 : x.num), Int32(ndiInter && x.num % 2 == 0 ? x.den : x.den * (ndiInter ? 2 : 1))) else {
                return fail(L("NDI 송신기를 만들 수 없음"))
            }
            if ndiInter { mc_ndi_send_set_interlaced(h, 1) }
            lock.lock()
            weaveOn = ndiInter
            weaveUpperFirst = true   // NDI interleaved: field 0 (even lines) is first in time, also for 480i
            convA = x.a; convB = x.b
            ndiOut = h
            ndiReceivers = 1
            rotator = c.orientation.isIdentity ? nil : FrameRotator(c.orientation)
            if c.customFormat {   // own size: rotated pictures are fitted in, the rest scaled (GPU)
                fitter = c.orientation.swapsSize ? OutputScaler(width: x.width, height: x.height) : nil
                convScaler = !c.orientation.swapsSize && (x.width, x.height) != (format.width, format.height)
                    ? OutputScaler(width: x.width, height: x.height) : nil
            }
            lock.unlock()
            state = Int32(MC_STATE_RUNNING)
            message = Lf("NDI 송출 중: %@", "\(c.ndiName)") + (x.rateClamped ? " · " + Self.clampNote(c, x) : "")
        case .omt:
            guard mc_omt_send_available() != 0 else { return fail(L("OMT 라이브러리를 찾을 수 없음")) }
            var p = c
            p.fmtInterlaced = false      // OMT goes out progressive, like streams and recordings
            guard let x = Self.externalFormat(p, program: format, programInterlaced: false) else {
                return fail(L("출력 크기가 너무 작음"))
            }
            // alpha only when this output shows the overlays on transparency (read at start)
            var src = c.source
            if src == nil, c.bus > 1, let buses = SwitcherEngine.main?.busSources, buses.indices.contains(c.bus - 2) { src = buses[c.bus - 2] }
            let alpha: Int32 = src == .overlaysAlpha ? 1 : (src == .overlaysAlphaStraight ? 2 : 0)
            guard let h = mc_omt_send_open(MacMediaNames.omt(c.omtName), Int32(c.omtQuality), Int32(x.num), Int32(x.den), alpha) else {
                return fail(L("OMT 출력을 만들 수 없음"))
            }
            lock.lock()
            weaveOn = false
            convA = x.a; convB = x.b
            omtOut = h
            rotator = c.orientation.isIdentity ? nil : FrameRotator(c.orientation)
            if c.customFormat {
                fitter = c.orientation.swapsSize ? OutputScaler(width: x.width, height: x.height) : nil
                convScaler = !c.orientation.swapsSize && (x.width, x.height) != (format.width, format.height)
                    ? OutputScaler(width: x.width, height: x.height) : nil
            }
            lock.unlock()
            state = Int32(MC_STATE_RUNNING)
            message = Lf("OMT 송출 중: %@", "\(MacMediaNames.omt(c.omtName))") + (x.rateClamped ? " · " + Self.clampNote(p, x) : "")
        case .decklink:
            let keyOutput = c.deckLinkAlphaMode != "none" || c.deckLinkKey
            var err = [CChar](repeating: 0, count: 256)
            guard let x = Self.externalFormat(c, program: format, programInterlaced: SwitcherEngine.liveInterlaced) else {
                return fail(L("출력 크기가 너무 작음"))
            }
            let dlInter = x.interlaced
            let dlFlags: Int32 = UserDefaults.standard.bool(forKey: Self.deckLinkScheduledKey) ? MC_DL_OUT_SCHEDULED : 0
            DeckLinkCloser.drain()     // a close still running (stop just before) frees the device first
            guard let dev = DeckLinkDevice.locate(name: c.deckLinkName, id: c.deckLinkID, index: c.deckLinkIndex) else {
                return fail(DeckLinkDevice.missing(c.deckLinkName))      // never another connector
            }
            guard let h = mc_decklink_out_open2(Int32(dev.index), Int32(x.width), Int32(x.height),
                                                Int32(x.num), Int32(x.den * (dlInter ? 2 : 1)), keyOutput ? 1 : 0,
                                                dlInter ? 1 : 0, dlFlags, &err, Int32(err.count)) else {
                return fail(String(cString: err))
            }
            dlDeviceName = dev.name.isEmpty ? nil : dev.name
            if (dev.index, dev.name, dev.id) != (c.deckLinkIndex, c.deckLinkName, c.deckLinkID) {
                var known = config
                (known.deckLinkIndex, known.deckLinkName, known.deckLinkID) = (dev.index, dev.name, dev.id)
                config = known
            }
            if DeckLinkHotplug.enabled { DeckLinkHotplug.shared.register(self) }
            lock.lock()
            weaveOn = dlInter
            weaveUpperFirst = CanvasFormat.upperFieldFirst(height: x.height)
            convA = x.a; convB = x.b
            dlOut = h
            rotator = c.orientation.isIdentity ? nil : FrameRotator(c.orientation)
            // SDI keeps its frame size: a portrait picture goes into it pillarboxed; another size is scaled (GPU)
            fitter = c.orientation.swapsSize ? OutputScaler(width: x.width, height: x.height) : nil
            convScaler = !c.orientation.swapsSize && (x.width, x.height) != (format.width, format.height)
                ? OutputScaler(width: x.width, height: x.height) : nil
            lock.unlock()
            state = Int32(MC_STATE_RUNNING)
            if keyOutput {
                let shape = c.deckLinkAlphaMode == "straight" ? "Straight" : "Premultiplied"
                message = Lf("DeckLink Fill & Key 출력 중 · %@", shape)
            } else {
                message = L("DeckLink 출력 중")
            }
            if x.rateClamped { message += " · " + Self.clampNote(c, x) }
        }
        running = true
        delayDumped = false
        startedAt = Date()
        fileStartedAt = startedAt
        currentFileBegan = startedAt
        splitWait = 0
        resetSafetyAndMonitor()
        return nil
    }

    private func resetSafetyAndMonitor() {
        sharedWith = 0
        backupFile = ""
        backupState = 0
        mainDiskFailed = false
        spillCount = 0
        remainingSeconds = nil
        backupRemainingSeconds = nil
        writeBytesPerSecond = 0
        writeRate.reset()
        lastWarningSeq = 0
        lineSlowAt = nil
        if lineSlow { lineSlow = false }
        history = []
        reconnectCount = 0
        failing = false
        connectedSince = nil
        wasConnected = false
        lostConnection = false
        lastDroppedTotal = 0
        lastRetrans = nil
    }

    struct RecordFileError: Error { let message: String }

    /// "New file every N minutes" is due: the encoder goes on in a new file from its next frame. A recording that runs is never
    /// stopped for this. Its folder may be gone (disk pulled, it goes on in the backup or on another disk): then the new file goes
    /// where the current one is. If that does not work either, the current file goes on and it is tried again later.
    private func splitRecording() {
        lock.lock(); let f = ffOut; lock.unlock()
        guard let f else { return }
        var cur = [CChar](repeating: 0, count: 1024)
        mc_output_current_file(f, &cur, Int32(cur.count))
        let here = (String(cString: cur) as NSString).deletingLastPathComponent
        for folder in [folderNow, here] where !folder.isEmpty {
            if case .success(let r) = nextRecordFile(in: folder), mc_output_split(f, r.path) == 0 {
                fileStartedAt = Date()
                splitWait = 0
                return
            }
        }
        if splitWait == 0 { pendingSafetyMessages.append(L("다음 녹화 파일을 열 수 없어 현재 파일에 계속 녹화 중")) }
        splitWait = min(300, max(10, splitWait * 2))
        splitAgainAt = Date().addingTimeInterval(splitWait)
        AppLog.warn("Output \(config.name): no new file, the current one goes on; next try in \(Int(splitWait)) s")
    }

    private static let reservedLock = NSLock()
    private static var reservedPaths = Set<String>()       // names handed out this session (see nextRecordFile)

    /// "<folder>/<name>.<ext>", or with _2, _3 … Never overwrite: a split within the same second, or two recordings
    /// (Record, Record 2 …) started together into one folder. The file doesn't exist yet when the second one asks, so names
    /// handed out are remembered. (The disk is asked without the lock: one that hangs must not stop a recording to another.)
    static func freeFile(_ folder: String, _ name: String, _ ext: String) -> String {
        var path = (folder as NSString).appendingPathComponent("\(name).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: path) || !reserve(path) {
            path = (folder as NSString).appendingPathComponent("\(name)_\(n).\(ext)")
            n += 1
        }
        return path
    }
    /// false = handed out already.
    private static func reserve(_ path: String) -> Bool {
        reservedLock.lock(); defer { reservedLock.unlock() }
        if reservedPaths.contains(path) { return false }
        if reservedPaths.count > 512 { reservedPaths.removeAll() }
        reservedPaths.insert(path)
        return true
    }

    /// Main thread: the record folder's disk answered after all (it was asleep): the recording that was asked for starts.
    private func diskAnswered(_ id: Int) {
        guard lateStart.take(id), !running, config.kind == .record else { return }
        AppLog.info("Output \(config.name): the disk answered, recording starts now")
        let pauses = pausesLate
        _ = start(format: SwitcherEngine.main?.format ?? format)
        if pauses { if running { setPaused(true) } else { pausesLate = waitsForDisk } }
        SwitcherEngine.main?.switchEvents.send()
    }

    /// Path + muxer for a new recording file ("HongMix_<date>_<time>.<ext>" in the record folder, or in `other`).
    private func nextRecordFile(in other: String? = nil) -> Result<(path: String, container: String), RecordFileError> {
        let c = config
        let folder = ((other ?? folderNow) as NSString).expandingTildeInPath
        // bounded: on a disk that hangs this froze the whole app, at "New file every" also in the middle of a show
        let starts = other == nil && !restarting, id = starts ? lateStart.ask() : 0
        var late: (@MainActor () -> Void)?
        if starts { late = { [weak self] in self?.diskAnswered(id) } }
        let answer = SlowDisk.makeFolder(folder, timeout: starts ? 2 : 1, late: late)
        if starts, answer != nil { lateStart.cancel() }
        guard let made = answer else {
            return .failure(RecordFileError(message: SlowDisk.noAnswer(folder, startsLate: starts)))
        }
        if !made { return .failure(RecordFileError(message: Lf("녹화 폴더를 만들 수 없음: %@", "\(folder)"))) }
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss"
        var ext = c.recordContainer
        if c.videoCodec == "prores" { ext = "mov" }
        let stamp = df.string(from: Date())
        return .success((Self.freeFile(folder, "HongMix_\(stamp)", ext), ext == "ts" ? "mpegts" : (ext == "mp4" ? "mp4" : "mov")))
    }

    /// Recordings of this output that still write their end after the stop (a long delay: up to minutes). It may record again meanwhile:
    /// that is a new file of its own.
    struct Finishing: Identifiable {
        let id: OpaquePointer, file: String, since = Date()
        var left: Int64 = 0, stalled = 0, told = false
        var text: String {
            Lf("마무리 중: %@ · %@ 남음", file, OutputConfig.bytesText(left)) + (stalled >= 3 ? " · " + Lf("디스크가 %@초째 쓰지 못하고 있습니다", "\(stalled)") : "")
        }
    }
    @Published private(set) var finishing: [Finishing] = []

    private func followFinishing() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [self] in
            guard !finishing.isEmpty else { return }
            for i in finishing.indices {
                var ms: Int32 = 0
                finishing[i].left = max(0, mc_output_finishing(finishing[i].id, &ms))
                finishing[i].stalled = Int(ms) / 1000
                if !finishing[i].told, Date().timeIntervalSince(finishing[i].since) > 2 {
                    finishing[i].told = true
                    SwitcherEngine.main?.lastMessage = "\(config.name): \(finishing[i].text)"
                }
            }
            followFinishing()
        }
    }

    /// Main thread: its file is closed. `run`: the generation it was stopped in (another one = started again since).
    private func finished(_ h: OpaquePointer, _ st: mc_output_stats, run: Int, say: Bool) {
        guard let i = finishing.firstIndex(where: { $0.id == h }) else { return }
        let f = finishing.remove(at: i), good = st.end_lost == 0 && st.close_errors == 0
        if f.told, good, st.no_picture == 0 { SwitcherEngine.main?.lastMessage = "\(config.name): \(Lf("저장됨: %@", f.file))" }
        guard say, !running, generation == run else { return }
        message = st.no_picture != 0 ? L("녹화된 화면이 없어 빈 파일을 지웠습니다") : good ? Lf("저장됨: %@", f.file) : Lf("파일의 끝부분이 빠졌습니다: %@", f.file)
        if !good { state = Int32(MC_STATE_ERROR) }
    }

    private func fail(_ msg: String) -> String {
        state = Int32(MC_STATE_ERROR)
        message = AppLanguage.localizedStatus(msg)
        return message
    }

    /// 3.0.2: `closing` (quit): the close starts at once and is counted there; the caller waits for all of them together and
    /// gives up in time (2.9.3: a recording on a stalled disk or NAS hung the quit for ever and the app never exited).
    func stop(closing: DispatchGroup? = nil) {
        codecOnce = nil; folderOnce = nil; fault = nil; pausedSince = nil; pausesLate = false
        let waited = waitsForDisk          // only waited for its disk: "it starts by itself" is not true any more
        lateStart.cancel()
        var failedBefore = !waited && state == Int32(MC_STATE_ERROR)    // 2.9.3: keep the error, don't say "Saved"
        retryWork?.cancel(); retryWork = nil   // a stop ends any pending auto-retry
        dlRecoverWork?.cancel(); dlRecoverWork = nil
        dlLost = false
        dlRecoverTries = 0
        DeckLinkHotplug.shared.unregister(self)
        retryAttempt = 0
        recordRunningSince = nil
        lock.lock()
        let f = ffOut, n = ndiOut, m = omtOut, d = dlOut, box = ffBox
        if let f {
            // The async status callback may not have delivered an error yet: ask the encoder itself, so a failed
            // recording never shows "Saved".
            var st = mc_output_stats()
            mc_output_get_stats(f, &st)
            if st.state == Int32(MC_STATE_ERROR) { failedBefore = true }
        }
        ffOut = nil
        shapeRun += 1; shapeSkipped = 0
        scaler = nil          // its buffer pool goes with it
        previewStore = nil
        rotator = nil
        reframer = nil
        fitter = nil
        frameDivisor = 1
        ffBox = nil
        ndiOut = nil
        omtOut = nil
        dlOut = nil
        weaveOn = false
        weavePool = nil; weavePB = nil; weavePoolW = 0; weavePoolH = 0
        convA = 0; convB = 0; convScaler = nil
        lock.unlock()
        generation += 1   // callbacks still queued from this encoder are now stale
        let lossKind: EncoderLoss.Kind = config.kind == .stream ? .stream : .recording, lossName = config.name
        // Closing can take a moment (flush + trailer); do it off the main thread for streams,
        // but synchronously enough that the handles are gone before we report "stopped".
        if let f = f, let closing {
            DispatchQueue.global(qos: .userInitiated).async(group: closing) {
                EncoderLoss.close(lossKind, f, name: lossName)
                box?.release()
            }
        } else if let f = f {
            let run = generation, say = !failedBefore, file = config.kind == .record && !lastFile.isEmpty
            if file {
                finishing.append(Finishing(id: f, file: (lastFile as NSString).lastPathComponent))
                if finishing.count == 1 { followFinishing() }
            }
            EncoderLoss.closeLater {
                let st = EncoderLoss.close(lossKind, f, name: lossName)   // joins the output thread → no more callbacks
                box?.release()
                if file { DispatchQueue.main.async { self.finished(f, st, run: run, say: say) } }
            }
        } else {
            box?.release()
        }
        if let n = n { mc_ndi_send_close(n) }
        if let m { mc_omt_send_close(m) }
        // 2.9.5: a scheduled DeckLink output waits up to 1 s for playback to stop: close it off the main thread
        // (serial, and the next DeckLink open waits for it, so the device is free again). The quit waits for it
        // until its deadline (shutdown), so a card stuck in the SDK can't hang Quit.
        if let d = d {
            DeckLinkCloser.close { mc_decklink_out_close(d) }
        }
        running = false
        sharedWith = 0
        remainingSeconds = nil
        backupRemainingSeconds = nil
        connectedSince = nil
        failing = false
        state = Int32(MC_STATE_STOPPED)
        if failedBefore && config.kind == .record {
            // the error message stays (it says why); the file, if any, may be incomplete
        } else {
            let saved = !waited && config.kind == .record && !lastFile.isEmpty     // (no stat on main: a hung NAS would stall the UI)
            let name = (lastFile as NSString).lastPathComponent
            message = !saved ? L("중지됨") : finishing.contains { $0.id == f } ? Lf("마무리 중: %@", name) : Lf("저장됨: %@", name)
        }
        statsText = ""
    }

    /// 3.0.2: where a picture is reshaped (smaller stream / file, own NDI / DeckLink size, turned, 9:16).
    private let shapeQueue = DispatchQueue(label: "HongMix.output.shape", qos: .userInteractive)
    private var shapeRun = 0           // lock: goes up at each stop, so an old picture never reaches the next start
    private var shaping = 0            // lock: pictures handed to shapeQueue and not out yet
    private var shapeSkipped = 0       // lock
    /// Beyond this many the picture is skipped for this output only (a stream or recording counts it as lost).
    private static let shapingMost = 12

    /// Render thread: push one program frame. Reshaping waits for the Mac's hardware scaler, shared with every
    /// other app: on the render thread one slow wait cost a program frame for all outputs. It runs beside it now, in order.
    func pushVideo(_ source: CVPixelBuffer, width sw: Int, height sh: Int, tick: Int64) {
        lock.lock()
        guard shaping > 0 || scaler != nil || rotator != nil || reframer != nil || convScaler != nil else {
            lock.unlock()
            audioTargets.withLock { $0.shaping = nil }
            return passVideo(source, width: sw, height: sh, tick: tick)
        }
        let run = shapeRun
        audioTargets.withLock { $0.shaping = run }
        guard shaping < Self.shapingMost else {
            shapeSkipped += 1
            let first = shapeSkipped == 1
            if let f = ffOut, tick % Int64(frameDivisor) == 0 { mc_output_skipped(f) }
            lock.unlock()
            if first { DispatchQueue.main.async { [weak self] in AppLog.warn("Output \(self?.config.name ?? ""): scaling is too slow, pictures skipped for this output") } }
            return
        }
        shaping += 1
        lock.unlock()
        shapeQueue.async { [self] in
            lock.lock()
            let same = run == shapeRun
            lock.unlock()
            if same { autoreleasepool { passVideo(source, width: sw, height: sh, tick: tick) } }
            lock.lock(); shaping -= 1; lock.unlock()
        }
    }

    /// Encoders get the IOSurface itself (zero copy); only NDI / DeckLink read the pixels on the CPU.
    /// Render thread, or shapeQueue for an output that reshapes; never both at once.
    private func passVideo(_ source: CVPixelBuffer, width sw: Int, height sh: Int, tick: Int64) {
        lock.lock()
        if keepsPreview { previewStore = source }
        // own output rate (2.8.9, NDI / DeckLink): only the ticks where the output clock starts a frame
        var outIndex = tick
        if convB > 0 {
            guard CanvasFormat.emits(tick: tick, a: convA, b: convB) else { lock.unlock(); return }
            outIndex = CanvasFormat.outputIndex(tick: tick, a: convA, b: convB)
        }
        // turned picture (rotation / mirror); a frame whose turn failed is skipped, never sent unturned
        var frame = source, width = sw, height = sh
        if let rf = reframer {
            // 9:16 / 1:1: only on frames this output encodes (a half-rate output reshapes half the frames)
            guard ffOut != nil, tick % Int64(frameDivisor) == 0 else { lock.unlock(); return }
            rf.target = liveCropX
            let failedBefore = rf.upscalerFailed
            // the GPU work runs outside the lock: the main thread (crop slider, routing, stats) never waits on it.
            // Only passVideo uses the reframer; a stop meanwhile is caught below.
            lock.unlock()
            let out = rf.apply(source)
            lock.lock()
            guard reframer === rf, let shaped = out else {
                if reframer === rf, let f = ffOut { mc_output_skipped(f) }     // failed: lost for this output
                lock.unlock(); return
            }
            if rf.upscalerFailed && !failedBefore {
                DispatchQueue.main.async { [weak self] in
                    AppLog.info("Output \(self?.config.name ?? ""): MetalFX upscaling failed, plain scaling from now on")
                }
            }
            frame = shaped
            width = CVPixelBufferGetWidth(frame); height = CVPixelBufferGetHeight(frame)
        }
        // 2.9.5: the turn, the recording's scale and the own-size scale (GPU) run outside the lock too, so the main
        // thread (routing, stats, crop) never waits on them. They are only ever replaced whole (under the lock),
        // never changed in place; a frame whose tools were replaced meanwhile is skipped.
        if let n = ndiOut, ndiReceivers <= 0 {   // a receiver that just connected gets pictures within ~0.1 s
            ndiIdleTicks &+= 1
            weaveHasFirst = false
            if ndiIdleTicks % 6 == 0 { ndiReceivers = mc_ndi_send_connections(n) }
        }
        // (the receiver count is read first: the frame a new receiver triggers is scaled like the ones after it)
        let rot = reframer == nil ? rotator : nil
        let fit = fitter, sc = scaler, conv = convScaler
        let fitWanted = dlOut != nil || ndiOut != nil || omtOut != nil
        let omtHeard = omtOut.map { mc_omt_send_connections($0) > 0 } ?? false
        let wantsFF = ffOut != nil && tick % Int64(frameDivisor) == 0
        let wantsConv = conv != nil && ((ndiOut != nil && ndiReceivers > 0) || omtHeard || dlOut != nil)
        var ffFrame: CVPixelBuffer? = frame            // what the encoder gets (nil = skip: the scale failed)
        var convFrame: CVPixelBuffer? = nil
        if rot != nil || (wantsFF && sc != nil) || wantsConv {
            lock.unlock()
            var f: CVPixelBuffer? = frame
            if let rot {
                // turned picture (rotation / mirror); a frame whose turn failed is skipped, never sent unturned
                f = rot.apply(frame)
                if let t = f, let fit, fitWanted, let fitted = fit.scale(t) { f = fitted }
            }
            // a smaller recording whose scale failed skips the frame: the full-size picture in the smaller
            // encoder would come out cropped (top left)
            if let t = f, wantsFF, let sc { ffFrame = sc.scale(t) } else { ffFrame = f }
            if let t = f, wantsConv, let conv { convFrame = conv.scale(t) }   // own output size (2.8.9)
            lock.lock()
            guard let t = f, reframer == nil || rot == nil, rotator === rot || rot == nil, fitter === fit,
                  scaler === sc, convScaler === conv else {
                if f == nil, wantsFF, rotator === rot, let o = ffOut { mc_output_skipped(o) }
                lock.unlock(); return
            }
            if wantsFF, ffFrame == nil, let o = ffOut { mc_output_skipped(o) }
            frame = t
            width = CVPixelBufferGetWidth(frame); height = CVPixelBufferGetHeight(frame)
        }
        if let f = ffOut, wantsFF, let pb = ffFrame {
            // the program's own buffer names the picture: a scaled or turned copy is a new buffer in every output
            mc_output_push_pixelbuffer_id(f, Unmanaged.passUnretained(pb).toOpaque(), tick / Int64(frameDivisor),
                                          UInt64(UInt(bitPattern: Unmanaged.passUnretained(source).toOpaque())))
        }
        if wantsConv {
            guard let pb = convFrame else { lock.unlock(); return }
            frame = pb
            width = CVPixelBufferGetWidth(frame); height = CVPixelBufferGetHeight(frame)
        }
        // 2.9.4: NDI (progressive, BGRA) takes the pixel buffer itself and its send thread copies it: the render
        // thread copied every frame here (about a third of its time with one NDI output). DeckLink does the same:
        // its output thread converts straight out of the retained buffer (the pool can't reuse it until then).
        // Interlaced: the two fields are woven into a pooled buffer that is handed over the same way.
        let isBGRA = CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA
        let ndiWants = ndiOut != nil && ndiReceivers > 0
        // OMT takes the buffer too; handed over even with no receivers, its thread decides (mc_omt.c)
        if isBGRA, ndiWants || omtOut != nil || dlOut != nil {
            var send: CVPixelBuffer? = frame
            if weaveOn { send = weaveField(frame, width: width, height: height, outIndex: outIndex) }
            if let pb = send {
                if let m = omtOut, conv == nil || omtHeard { mc_omt_send_pixelbuffer(m, Unmanaged.passUnretained(pb).toOpaque(), outIndex) }
                if ndiWants, let n = ndiOut { mc_ndi_send_pixelbuffer(n, Unmanaged.passUnretained(pb).toOpaque()) }
                if let d = dlOut { mc_decklink_out_pixelbuffer(d, Unmanaged.passUnretained(pb).toOpaque()) }
            }
        } else if ndiWants || dlOut != nil {
            // not BGRA (not expected from the canvas): the old CPU copy path, progressive only
            CVPixelBufferLockBaseAddress(frame, .readOnly)
            if !weaveOn, let raw = CVPixelBufferGetBaseAddress(frame) {
                let base = UnsafePointer(raw.assumingMemoryBound(to: UInt8.self))
                let stride = CVPixelBufferGetBytesPerRow(frame)
                if ndiWants, let n = ndiOut { mc_ndi_send_video(n, base, Int32(width), Int32(height), Int32(stride)) }
                if let d = dlOut { mc_decklink_out_video(d, base, Int32(stride)) }
            }
            CVPixelBufferUnlockBaseAddress(frame, .readOnly)
        }
        lock.unlock()
    }

    /// Render thread, lock held. Interlaced: the earlier output frame of each pair gives the first field, the later
    /// one the second; the woven frame (a pooled buffer, handed to the senders and never written again) is returned
    /// with the second (the canvas runs at the field rate), nil otherwise.
    private func weaveField(_ frame: CVPixelBuffer, width: Int, height: Int, outIndex: Int64) -> CVPixelBuffer? {
        if weavePool == nil || weavePoolW != width || weavePoolH != height {   // first frame, or the size changed
            weavePool = PixelBufferFactory.makePool(width: width, height: height)
            weavePoolW = width; weavePoolH = height
            weavePB = nil
            weaveHasFirst = false
        }
        let field = Int(outIndex & 1)
        if field == 0 {
            // a fresh buffer per pair: the previous one may still be read by a sender
            weavePB = weavePool.flatMap { PixelBufferFactory.makeBuffer(pool: $0) }
            weaveHasFirst = false
        }
        guard let dst = weavePB else { return nil }
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        CVPixelBufferLockBaseAddress(dst, [])
        var woven = false
        if let s = CVPixelBufferGetBaseAddress(frame), let d = CVPixelBufferGetBaseAddress(dst) {
            CanvasFormat.weave(into: d.assumingMemoryBound(to: UInt8.self), dstStride: CVPixelBufferGetBytesPerRow(dst),
                               from: UnsafePointer(s.assumingMemoryBound(to: UInt8.self)),
                               srcStride: CVPixelBufferGetBytesPerRow(frame), rowBytes: width * 4, height: height,
                               rowParity: CanvasFormat.weaveRowParity(field: field, upperFirst: weaveUpperFirst))
            woven = true
        }
        CVPixelBufferUnlockBaseAddress(dst, [])
        CVPixelBufferUnlockBaseAddress(frame, .readOnly)
        guard woven else { weavePB = nil; weaveHasFirst = false; return nil }
        // 2.8.10: the second field pairs only with the first field of the frame just before it (a frame
        // skipped by an early return must not weave in a field two frames old)
        if field == 0 { weaveHasFirst = true; weaveFirstIndex = outIndex; return nil }
        defer { weavePB = nil; weaveHasFirst = false }
        return weaveHasFirst && outIndex == weaveFirstIndex &+ 1 ? dst : nil
    }

    /// Render thread: push the master audio for this tick.
    func pushAudio(_ samples: UnsafePointer<Float>, extra: [UnsafePointer<Float>?] = [], frames: Int) {
        guard let run = audioTargets.withLock({ $0.shaping }) else { return passAudio(samples, extra: extra, frames: frames) }
        // A reshaped picture is still on its way: the sound waits in the same line. Sent at once, it came before the
        // first picture, was thrown away there, and all later sound ran ahead of the picture by one frame or more.
        let n = frames * 2, main = [Float](UnsafeBufferPointer(start: samples, count: n))
        let more = extra.map { $0.map { [Float](UnsafeBufferPointer(start: $0, count: n)) } }
        shapeQueue.async { [self] in
            lock.lock()
            let same = run == shapeRun
            lock.unlock()
            guard same else { return }
            let flat = more.flatMap { $0 ?? [] }
            flat.withUnsafeBufferPointer { b in
                var at = 0
                let extra: [UnsafePointer<Float>?] = more.map { m in
                    guard m != nil, let base = b.baseAddress else { return nil }
                    defer { at += n }
                    return base + at
                }
                main.withUnsafeBufferPointer { passAudio($0.baseAddress!, extra: extra, frames: frames) }
            }
        }
    }

    private func passAudio(_ samples: UnsafePointer<Float>, extra: [UnsafePointer<Float>?], frames: Int) {
        audioTargets.withLock { t in
            if let f = t.ff {
                if extra.isEmpty { mc_output_push_audio(f, samples, Int32(frames)) } else {
                    extra.withUnsafeBufferPointer { b in
                        mc_output_push_audio_tracks(f, samples, b.baseAddress, Int32(b.count), Int32(frames))
                    }
                }
            }
            // no receiver: no audio either, or up to 1 s of old sound would go out with the first picture
            if let n = t.ndi, t.ndiLive { mc_ndi_send_audio(n, samples, Int32(frames)) }
            if let m = t.omt { mc_omt_send_audio(m, samples, Int32(frames)) }
            if let d = t.dl { mc_decklink_out_audio(d, samples, Int32(frames)) }
        }
    }

    /// Main thread, ~1 Hz.
    func srtStats() -> SRTStats? {
        lock.lock()
        defer { lock.unlock() }
        guard let f = ffOut else { return nil }
        var st = mc_srt_stats()
        return mc_output_srt_stats(f, &st) != 0 ? SRTStats(st) : nil
    }

    func refreshStats() {
        guard running else { return }
        // one that failed is started again by noteRecordState, with its own file
        if config.kind == .record && config.splitMinutes > 0 && state == Int32(MC_STATE_RUNNING) && pausedSince == nil &&
            Date().timeIntervalSince(fileStartedAt) >= Double(config.splitMinutes) * 60 && (splitWait == 0 || Date() >= splitAgainAt) {
            splitRecording()
        }
        lock.lock()
        let f = ffOut, n = ndiOut
        var st = mc_output_stats()
        var cur = [CChar](repeating: 0, count: 1024)
        var bak = [CChar](repeating: 0, count: 1024)
        var warn = [CChar](repeating: 0, count: 256)
        if let f = f {
            if config.kind == .stream { mc_output_follow_line(Self.followLine ? 1 : 0) }
            mc_output_get_stats(f, &st)
            if config.kind == .record {
                mc_output_current_file(f, &cur, Int32(cur.count))
                mc_output_backup_file(f, &bak, Int32(bak.count))
                if st.warning_seq != lastWarningSeq { mc_output_last_warning(f, &warn, Int32(warn.count)) }
            } else if config.kind == .stream, st.warning_seq != lastWarningSeq {
                mc_output_last_warning(f, &warn, Int32(warn.count))   // e.g. "CBR not supported"
            }
        }
        let conns = n.map { mc_ndi_send_connections($0) } ?? 0
        if n != nil { ndiReceivers = conns }
        let m = omtOut
        var om = mc_omt_send_stats()
        if let m { mc_omt_send_get_stats(m, &om) }
        var dl = mc_dl_out_stats()
        let d = dlOut
        if let d = d { mc_decklink_out_stats(d, &dl) }
        lock.unlock()
        if let f {
            EncoderLoss.note(config.kind == .stream ? .stream : .recording, output: f, name: config.name, stats: st)
            framesLost = st.frames_lost
            sharedWith = max(1, Int(st.shared_with))
            if st.share_left != 0 { shareKey = nil } else if shareKey == nil, st.shared_with > 1 { shareKey = startedKey }   // 3.0.6: back on it with a new connection
            if config.kind == .record, cur[0] != 0 {   // follows the split once the new file is open
                let path = String(cString: cur)
                if path != lastFile {
                    lastFile = path
                    currentFileBegan = ClipMath.fileBegan(split: fileStartedAt, before: currentFileBegan, now: Date())
                }
            }
            let enc = withUnsafePointer(to: &st.encoder) {
                $0.withMemoryRebound(to: CChar.self, capacity: 48) { String(cString: $0) }
            }
            let mb = Double(st.bytes_written) / 1_000_000
            lastKbps = st.kbps
            if delayBufferedMs != Int(st.delay_buffered_ms) { delayBufferedMs = Int(st.delay_buffered_ms) }
            if delayOnDisk != (st.delay_on_disk != 0) { delayOnDisk = st.delay_on_disk != 0 }
            if delayDiskBytes != st.delay_disk_bytes { delayDiskBytes = st.delay_disk_bytes }
            statsText = String(format: L("%@ · %.0f kbps · %.1f MB · 드롭 %lld · 대기 %d/%d"),
                               enc, st.kbps, mb, st.frames_lost, st.queue_depth, st.queue_size)
            if st.rate_kbps > 0 { statsText += " · " + Lf("느린 인터넷: 화질 %@ kbps", "\(st.rate_kbps)") }
            if config.kind == .record {
                updateRecordSafety(st, backup: String(cString: bak),
                                   warning: st.warning_seq != lastWarningSeq ? String(cString: warn) : nil)
            } else if config.kind == .stream {
                appendStreamSample(st)
                if st.warning_seq != lastWarningSeq {
                    lastWarningSeq = st.warning_seq
                    let w = String(cString: warn)
                    if !w.isEmpty { pendingSafetyMessages.append(L(w)) }
                }
            }
        } else if n != nil {
            statsText = Lf("연결된 수신기 %@", "\(conns)")
        } else if m != nil {
            statsText = Lf("연결된 수신기 %@", "\(om.receivers)")
            if om.tally_program != 0 { statsText += " · " + L("수신 측 탈리: 프로그램") }
            else if om.tally_preview != 0 { statsText += " · " + L("수신 측 탈리: 미리보기") }
            if om.dropped > 0 { statsText += " · " + Lf("드롭 %@", "\(om.dropped)") }
            if om.net_dropped > 0 { statsText += " · " + Lf("네트워크 드롭 %@", "\(om.net_dropped)") }
        } else if d != nil {
            // card audio clock lock: buffered level vs target, and how often it had to correct
            statsText = Lf("오디오 버퍼 %@/%@ · 보정 −%@ +%@ · 재동기 %@", "\(dl.buffered_audio)", "\(dl.target_audio)",
                           "\(dl.samples_dropped)", "\(dl.samples_inserted)", "\(dl.resyncs)")
            if dl.scheduled != 0 {
                // scheduled playback (opt-in): what the card reported, and how often the last frame had to repeat
                statsText += " · " + Lf("예약 출력: 늦음 %@ · 드롭 %@ · 반복 %@", "\(dl.frames_late)", "\(dl.frames_dropped)",
                                        "\(dl.frames_repeated)")
                let bad = dl.frames_late + dl.frames_dropped
                if bad > lastDLBad {
                    AppLog.info("Output \(config.name): DeckLink scheduled late \(dl.frames_late) dropped \(dl.frames_dropped) repeated \(dl.frames_repeated) skipped \(dl.frames_skipped) resyncs \(dl.schedule_resyncs)")
                }
                lastDLBad = bad
            }
        }
    }
}

extension OutputChannel {
    /// Once a second (refreshStats): backup/spill state, write rate and recording time left.
    fileprivate func updateRecordSafety(_ st: mc_output_stats, backup: String, warning: String?) {
        if backupFile != backup { backupFile = backup }
        if backupState != Int(st.mirror_state) { backupState = Int(st.mirror_state) }
        if mainDiskFailed != (st.main_failed != 0) { mainDiskFailed = st.main_failed != 0 }
        if spillCount != Int(st.spills) { spillCount = Int(st.spills) }
        if let w = warning {
            lastWarningSeq = st.warning_seq
            if !w.isEmpty { pendingSafetyMessages.append(L(w)) }
        }
        if pausedSince != nil { return }       // the rate and the time left stay as they were
        writeRate.add(st.bytes_written)
        let rate = writeRate.bytesPerSecond ?? config.estimatedRecordBytesPerSecond(format: format)
        writeBytesPerSecond = rate
        if lastFile.isEmpty { remainingSeconds = nil; backupRemainingSeconds = nil }     // else: RecordingSafety, all disks at once
    }

    /// What this output writes to disk now: its recording (and where it goes on), the backup file, a delay held on disk.
    fileprivate func diskWriters() -> [(path: String, spill: String?, writer: DiskForecast.Writer)] {
        guard running else { return [] }
        var all: [(path: String, spill: String?, writer: DiskForecast.Writer)] = []
        if config.kind == .record, !lastFile.isEmpty, writeBytesPerSecond > 0 {
            all.append((lastFile, runOrStored.spillFolderPath, .init(id: "rec:\(id)", disk: 0, rate: writeBytesPerSecond)))
            if backupState == 1, !backupFile.isEmpty { all.append((backupFile, nil, .init(id: "bak:\(id)", disk: 0, rate: writeBytesPerSecond))) }
        }
        if delayOnDisk {
            let rate: Double = max(1, config.kind == .record ? Double(writeBytesPerSecond) : Double(lastKbps) * 125)
            all.append((runOrStored.delayFolderPath, nil, .init(id: "delay:\(id)", disk: 0, rate: rate,
                                                           most: max(0, rate * Double(runOrStored.effectiveDelaySeconds) - Double(delayDiskBytes)), isRecording: false)))
        }
        return all
    }

    /// QC: where this output's frames waited and were lost (nil = not running).
    func qcTiming() -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let f = ffOut else { return nil }
        var b = [CChar](repeating: 0, count: 512)
        _ = mc_output_timing_text(f, &b, 512)
        return config.name + ": " + String(cString: b)
    }

    /// Once a second (refreshStats) for network outputs: one sample of the 60-s monitor history.
    fileprivate func appendStreamSample(_ st: mc_output_stats) {
        if st.line_slow != 0 { lineSlowAt = Date() }
        let slow = running && lineSlowAt.map { Date().timeIntervalSince($0) < 5 } ?? false
        if lineSlow != slow { lineSlow = slow }
        let srt = srtStats()
        let dropped = Int(max(0, st.frames_lost - lastDroppedTotal))
        lastDroppedTotal = st.frames_lost
        var retrans: Int?
        if let s = srt {
            if let l = lastRetrans { retrans = Int(max(0, s.retransmitted - l)) }
            lastRetrans = s.retransmitted
        }
        let sample = StreamSample(time: Date(), kbps: st.kbps, framesDropped: dropped, queueDepth: Int(st.queue_depth),
                                  connected: state == Int32(MC_STATE_RUNNING), rttMs: srt?.rttMs,
                                  lossPercent: srt?.lossPercent, retransmitted: retrans)
        var h = history
        h.append(sample)
        if h.count > OutputChannel.historySeconds { h.removeFirst(h.count - OutputChannel.historySeconds) }
        history = h
    }

    /// API: last n kbps samples, comma separated (compact, for tests).
    func kbpsHistoryText(last n: Int = 10) -> String {
        history.suffix(n).map { String(Int($0.kbps.rounded())) }.joined(separator: ",")
    }
}

/// Recording safety for the REC button: lowest recording time left over all recordings (+ MultiCorder),
/// disk warnings at a threshold (10/30/60 min, off) and again at 5 min, and the encoder's backup/spill events.
final class RecordingSafety: ObservableObject {
    static let warnOptions = [10, 30, 60, 0]   // minutes; 0 = off
    static let criticalMinutes = 5
    private static let defaultsKey = "HongMix.recordDiskWarnMinutes"

    /// Warning threshold in minutes (0 = off).
    @Published var warnMinutes: Int {
        didSet { UserDefaults.standard.set(warnMinutes, forKey: RecordingSafety.defaultsKey) }
    }
    /// 3.0.7: a recording paused for so many minutes is said once (0 = never).
    static let pauseOptions = [5, 10, 20, 30, 60, 0]
    private static let pauseKey = "HongMix.recordPauseRemindMinutes"
    @Published var pauseMinutes: Int {
        didSet { UserDefaults.standard.set(pauseMinutes, forKey: RecordingSafety.pauseKey) }
    }
    private var pauseTold: Set<UUID> = []

    /// Once a second: a pause that was forgotten.
    private func remindPauses(_ e: SwitcherEngine) {
        let paused = e.recordRows.filter { $0.pausedSince != nil }
        pauseTold.formIntersection(paused.map(\.id))
        guard pauseMinutes > 0 else { return }
        let due = paused.filter { !pauseTold.contains($0.id) && Date().timeIntervalSince($0.pausedSince!) >= Double(pauseMinutes * 60) }
        guard !due.isEmpty else { return }
        pauseTold.formUnion(due.map(\.id))
        PauseReminder.show(due, minutes: pauseMinutes, engine: e)
    }

    /// Lowest recording time left over the running recordings (incl. their backup disks and MultiCorder).
    @Published private(set) var lowestRemainingSeconds: Double?
    /// MultiCorder folder: time left at the current ISO write rate.
    @Published private(set) var multiCorderRemainingSeconds: Double?
    /// Below the threshold somewhere → REC turns orange.
    @Published private(set) var diskWarning = false
    /// Below 5 minutes somewhere.
    @Published private(set) var diskCritical = false
    /// What the warning is about ("" = none).
    @Published private(set) var diskWarningMessage = ""

    private var levels: [String: Int] = [:]
    private var mcRate = WriteRateMeter()
    private var steady: [String: SteadyTimeLeft] = [:]
    private var spaces: [String: UInt64] = [:]      // last known disk of each path: a disk that hangs still counts (0 bytes free = the alarm)

    /// Everything that writes now, disk by disk (3.0.2). Free space not measured yet: that disk is left out for now.
    private func forecast(_ e: SwitcherEngine) -> [String: Double?] {
        var all = (e.outputs + e.remoteOutputs).flatMap { $0.diskWriters() }
        if let folder = e.multiCorderFolderPath {
            mcRate.add(e.multiCorderBytesWritten())
            let files = e.multiCorderFileCount
            let rate = mcRate.bytesPerSecond ?? e.multiCorderSettings.bytesPerSecond(files: files, format: e.format)
            if files > 0 { all.append((folder, nil, .init(id: "multicorder", disk: 0, rate: rate))) }
        } else { mcRate.reset() }
        if let r = ReplayEngine.shared.diskWriter() { all.append((r.path, nil, r.writer)) }
        var free: [UInt64: Double] = [:], writers: [DiskForecast.Writer] = [], known: [String: UInt64] = [:]
        for x in all {
            guard let room = RecordDisk.cachedFreeBytes(x.path),
                  let disk = RecordDisk.cachedSpaceID(x.path) ?? spaces[x.path] ?? (room == 0 ? UInt64(truncatingIfNeeded: x.path.hashValue) : nil) else { continue }
            known[x.path] = disk
            var w = x.writer
            w.disk = disk
            free[disk] = min(free[disk] ?? .infinity, Double(room))
            if let s = x.spill, let other = RecordDisk.cachedSpaceID(s), let more = RecordDisk.cachedFreeBytes(s), other != disk {
                w.spill = other
                free[other] = min(free[other] ?? .infinity, Double(more))
            }
            writers.append(w)
        }
        spaces = known
        return DiskForecast.ends(writers, free: free, reserve: Double(OutputConfig.recordDiskReserve))
    }

    init() {
        let v = UserDefaults.standard.object(forKey: RecordingSafety.defaultsKey) as? Int
        warnMinutes = v ?? 30
        pauseMinutes = UserDefaults.standard.object(forKey: RecordingSafety.pauseKey) as? Int ?? 10
    }

    /// "38분 남음"; nil → "".
    static func remainingText(_ s: Double?) -> String {
        guard let s = s else { return "" }
        return Lf("%@ 남음", RecordDisk.durationText(s))
    }

    private func level(_ seconds: Double?, key: String) -> Int {
        guard warnMinutes > 0, let s = seconds else { return 0 }
        let prev = levels[key] ?? 0
        if s < Double(RecordingSafety.criticalMinutes * 60) { return 2 }
        if s < Double(warnMinutes * 60) { return prev == 2 && s < Double(RecordingSafety.criticalMinutes * 60 + 60) ? 2 : 1 }
        // hysteresis: stay warned until clearly above the threshold again (space freed / spill disk added)
        if prev > 0 && s < Double(warnMinutes * 60) * 1.1 + 60 { return 1 }
        return 0
    }

    /// Once a second from the engine tick.
    func update(_ e: SwitcherEngine) {
        remindPauses(e)
        var lowest: Double?
        var worst = 0
        var worstText = ""
        var seen = Set<String>()
        func consider(_ key: String, _ name: String, _ secs: Double?, backup: Bool) {
            seen.insert(key)
            if let s = secs { lowest = min(lowest ?? s, s) }
            let lv = level(secs, key: key)
            let prev = levels[key] ?? 0
            levels[key] = lv
            guard lv > 0, let s = secs else { return }
            let left = RecordDisk.durationText(s)
            let text = backup ? Lf("⚠︎ 백업 디스크 공간: %@ — 약 %@ 남음", name, left)
                : lv == 2 ? Lf("⚠︎ 녹화 디스크가 곧 가득 참: %@ — 약 %@ 남음", name, left)
                : Lf("⚠︎ 녹화 디스크 공간: %@ — 약 %@ 남음", name, left)
            if lv > prev { e.lastMessage = text }   // once per threshold crossing
            if lv > worst || worstText.isEmpty { worst = max(worst, lv); worstText = text }
        }
        let now = ProcessInfo.processInfo.systemUptime
        let ends = forecast(e)
        func left(_ key: String) -> Double? { steady[key, default: SteadyTimeLeft()].next(ends[key] ?? nil, at: now) }
        func show(_ old: Double?, _ new: Double?) -> Bool { new.map { n in old.map { abs($0 - n) >= 1 } ?? true } ?? (old != nil) }
        for o in e.outputs where o.running && o.config.kind == .record {
            for m in o.pendingSafetyMessages { e.lastMessage = "⚠︎ \(o.config.name): \(m)" }
            o.pendingSafetyMessages.removeAll()
            let r = left("rec:\(o.id)"), b = left("bak:\(o.id)")
            if show(o.remainingSeconds, r) { o.remainingSeconds = r }
            if show(o.backupRemainingSeconds, b) { o.backupRemainingSeconds = b }
            consider("rec:\(o.id)", o.config.name, r, backup: false)
            if b != nil { consider("bak:\(o.id)", o.config.name, b, backup: true) }
        }
        let mc = left("multicorder")
        if show(multiCorderRemainingSeconds, mc) { multiCorderRemainingSeconds = mc }
        if e.multiCorderFolderPath != nil { consider("multicorder", "MultiCorder", mc, backup: false) }
        steady = steady.filter { seen.contains($0.key) }
        levels = levels.filter { seen.contains($0.key) }
        if lowestRemainingSeconds.map({ abs($0 - (lowest ?? -1)) >= 1 }) ?? (lowest != nil) { lowestRemainingSeconds = lowest }
        if diskWarning != (worst > 0) { diskWarning = worst > 0 }
        if diskCritical != (worst == 2) { diskCritical = worst == 2 }
        if diskWarningMessage != worstText { diskWarningMessage = worstText }
    }
}

/// Status-callback context for one encoder start (retained until its mc_output is closed).
final class OutputStatusBox {
    weak var channel: OutputChannel?
    let generation: Int
    init(channel: OutputChannel, generation: Int) {
        self.channel = channel
        self.generation = generation
    }
}

/// Swift view of `mc_srt_stats` (vMix SRT statistics window).
struct SRTStats {
    var connected: Bool
    var isSender: Bool
    var rttMs: Double
    var bandwidthMbps: Double
    var rateMbps: Double
    var packets: Int64
    var lost: Int64
    var retransmitted: Int64
    var dropped: Int64
    var lossPercent: Double
    var bufferMs: Int
    var latencyMs: Int
    var peer: String
    var mode: String

    init(_ s: mc_srt_stats) {
        connected = s.connected != 0
        isSender = s.is_sender != 0
        rttMs = s.rtt_ms
        bandwidthMbps = s.bandwidth_mbps
        rateMbps = s.rate_mbps
        packets = s.pkts
        lost = s.lost
        retransmitted = s.retransmitted
        dropped = s.dropped
        lossPercent = s.loss_percent
        bufferMs = Int(s.buffer_ms)
        latencyMs = Int(s.latency_ms)
        var p = s.peer
        peer = withUnsafePointer(to: &p) { $0.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) } }
        var m = s.mode
        mode = withUnsafePointer(to: &m) { $0.withMemoryRebound(to: CChar.self, capacity: 16) { String(cString: $0) } }
    }

    /// Simple health rating for the UI: rtt/loss/drops vs the configured latency.
    var health: Int {   // 0 good, 1 warning, 2 bad
        if dropped > 0 && lossPercent > 1 { return 2 }
        if Double(latencyMs) > 0 && rttMs * 4 > Double(latencyMs) { return 1 }   // SRT wants latency ≥ 4×RTT
        if lossPercent > 0.5 { return 1 }
        return 0
    }
}


/// An output's own picture size: program frames scaled down on the GPU (VideoToolbox) into pooled
/// IOSurface buffers, so the encoder keeps its zero-copy path. Render thread.
final class OutputScaler {
    let width: Int, height: Int
    private var session: VTPixelTransferSession?
    private var pool: CVPixelBufferPool?

    init(width: Int, height: Int) {
        self.width = width; self.height = height
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session)
        if let s = session { VTSessionSetProperty(s, key: kVTPixelTransferPropertyKey_ScalingMode, value: kVTScalingMode_Letterbox) }
        pool = PixelBufferFactory.makePool(width: width, height: height, minimumCount: 6)
    }
    deinit { if let s = session { VTPixelTransferSessionInvalidate(s) } }

    func scale(_ src: CVPixelBuffer) -> CVPixelBuffer? {
        guard let s = session, let pool, let dst = PixelBufferFactory.makeBuffer(pool: pool) else { return nil }
        return VTPixelTransferSessionTransferImage(s, from: src, to: dst) == noErr ? dst : nil
    }

    /// Encoder size for a chosen height: only smaller than the program, even numbers, program aspect.
    static func size(program: (Int, Int), height: Int) -> (Int, Int) {
        guard height > 0, height < program.1 else { return program }
        let w = Int((Double(program.0) * Double(height) / Double(program.1)).rounded()) & ~1
        return (w, height & ~1)
    }

    /// Frame divisor that still leaves a sensible rate (≥ 23.976 fps): 50 → 25, 59.94 → 29.97; 25 stays 25.
    static func divisor(_ d: Int, programFPS: Double) -> Int {
        d >= 2 && programFPS / Double(d) >= 23.9 ? d : 1
    }
}

/// DeckLink hotplug (opt-in, `decklinkHotplugRecover`, default OFF): DeckLink outputs whose device is unplugged
/// wait in error and re-open when a device of the same name arrives. Main thread only.
final class DeckLinkHotplug {
    static let key = "decklinkHotplugRecover"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: key) }
    static let shared = DeckLinkHotplug()
    private let channels = NSHashTable<OutputChannel>.weakObjects()
    private let inputs = NSHashTable<DeckLinkInput>.weakObjects()
    private var installed = false
    private let lock = NSLock()      // #154: the tables. An input's stop() unregisters on a global queue

    func register(_ c: OutputChannel) {
        lock.withLock { channels.add(c) }
        install()
    }

    /// DeckLink inputs re-open on arrival too (Inputs.swift).
    func register(input: DeckLinkInput) {
        lock.withLock { inputs.add(input) }
        install()
    }
    func unregister(input: DeckLinkInput) { lock.withLock { inputs.remove(input) } }

    private func install() {
        guard !installed else { return }
        installed = mc_decklink_hotplug_start({ _, arrived, name in
            guard let name else { return }
            let n = String(cString: name), a = arrived != 0
            DispatchQueue.main.async { DeckLinkHotplug.shared.notify(arrived: a, name: n) }
        }, nil) != 0
        if installed { AppLog.info("DeckLink hotplug notifications on") }
    }

    func unregister(_ c: OutputChannel) { lock.withLock { channels.remove(c) } }

    private func notify(arrived: Bool, name: String) {
        AppLog.info("DeckLink device \(arrived ? "arrived" : "removed"): \(name)")
        let (cs, ins) = lock.withLock { (channels.allObjects, inputs.allObjects) }   // not held during the calls
        for c in cs { c.deckLinkHotplug(arrived: arrived, name: name) }
        for i in ins { i.deckLinkHotplug(arrived: arrived, name: name) }
    }
}


/// The device a project was saved with. The list is only in the order the driver finds them, so one card missing moves the others up.
struct DeckLinkDevice {
    var index: Int, name: String, id: Int64

    /// Where it is now; no name (projects from before) = the device at that place. nil = not connected.
    static func locate(name: String = "", id: Int64 = 0, index: Int) -> DeckLinkDevice? {
        var found = [CChar](repeating: 0, count: 256), foundID: Int64 = 0
        let i = mc_decklink_locate(name, id, Int32(clamping: index), &found, Int32(found.count), &foundID)
        return i >= 0 ? DeckLinkDevice(index: Int(i), name: String(cString: found), id: foundID) : nil
    }
    static func missing(_ name: String) -> String {
        Lf("DeckLink 장치 '%@'을(를) 찾을 수 없음 — 연결을 확인하거나 장치를 다시 고르세요", name)
    }
}

/// 2.9.5: DeckLink closes run here, one at a time, off the main thread (a scheduled output's close waits up to
/// 1 s; a removed card can make the SDK slow). An open first waits for closes still running (`drain`), so a stop
/// followed by a start never finds the device busy. `drain` returns at once when nothing is closing.
enum DeckLinkCloser {
    private static let queue = DispatchQueue(label: "HongMix.decklink.close", qos: .userInitiated)
    private static let pending = OSAllocatedUnfairLock(initialState: 0)

    static func close(_ work: @escaping () -> Void) {
        pending.withLock { $0 += 1 }
        queue.async {
            work()
            pending.withLock { $0 -= 1 }
        }
    }

    /// Waits for earlier closes, at most `timeout` (a close stuck in the SDK on a removed card must not freeze
    /// the main thread for good; the open then goes ahead as it did before 2.9.5).
    static func drain(timeout: TimeInterval = 3) { drain(until: .now() + timeout) }

    static func drain(until deadline: DispatchTime) {
        guard pending.withLock({ $0 }) > 0 else { return }
        let done = DispatchSemaphore(value: 0)
        queue.async { done.signal() }
        if done.wait(timeout: deadline) == .timedOut {
            NSLog("HongMix: DeckLink close still running; not waiting longer")
        }
    }
}
