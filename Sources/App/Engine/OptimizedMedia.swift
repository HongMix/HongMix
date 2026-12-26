import Foundation
import AVFoundation

/// "최적화된 미디어" (like Final Cut Pro): files the Media Engine can't decode in hardware
/// (e.g. H.264 High 4:2:2 10-bit) are copied to Apple ProRes 422 (4444 with transparency), which Apple Silicon decodes in
/// hardware. The copy is written next to the original and the input switches to it.
enum OptimizedMedia {
    /// The first free name next to the original: `clip_HongMix_ProRes.mov`, `clip_HongMix_ProRes 2.mov` … Never one that is taken.
    static func outputURL(for source: URL, taken: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        candidates(for: source).first { !taken($0) }!
    }

    private static func candidates(for source: URL) -> some Sequence<URL> {
        let dir = source.deletingLastPathComponent(), base = source.deletingPathExtension().lastPathComponent + "_HongMix_ProRes"
        return (1...).lazy.map { dir.appendingPathComponent($0 == 1 ? base + ".mov" : "\(base) \($0).mov") }
    }

    // MARK: Which file a copy was made from (an extended attribute on the copy)

    private static let markName = "com.hongmix.optimized-from"

    /// Name, size and date of the original: a clip rendered again under the same name, or clip.mxf beside clip.mov, is another one.
    static func mark(of source: URL) -> String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: source.path),
              let size = a[.size] as? NSNumber, let date = a[.modificationDate] as? Date else { return nil }
        return "2|\(source.lastPathComponent)|\(size.int64Value)|\(Int64(date.timeIntervalSince1970 * 1000))"
    }

    static func readMark(_ url: URL) -> String? {
        var buf = [UInt8](repeating: 0, count: 2048)
        let n = getxattr(url.path, markName, &buf, buf.count, 0, 0)
        return n > 0 ? String(decoding: buf[0..<n], as: UTF8.self) : nil
    }

    static func writeMark(_ mark: String, to url: URL) {
        let b = Array(mark.utf8)
        _ = setxattr(url.path, markName, b, b.count, 0, 0)
    }

    /// The copy made earlier from exactly this original, if it is still there.
    static func existingCopy(for source: URL) -> URL? {
        guard let want = mark(of: source) else { return nil }
        for u in candidates(for: source).prefix(50) {
            guard FileManager.default.fileExists(atPath: u.path) else { return nil }
            if readMark(u) == want { return u }
        }
        return nil
    }

    // main thread
    nonisolated(unsafe) private static var busy: Set<String> = []
    /// copy → original, so that the copy replaces that file and no other one the input plays by then
    nonisolated(unsafe) static var madeFrom: [String: String] = [:]

    /// Converts in the background and calls `done` on the main queue with the new path or an error text.
    static func makeProRes(from path: String,
                           progress: @escaping (Double) -> Void,
                           done: @escaping (Result<String, Error>) -> Void) {
        let src = URL(fileURLWithPath: path)
        guard busy.insert(path).inserted else {
            DispatchQueue.main.async { done(.failure(OptimizedMediaError.running)) }
            return
        }
        // the files are looked at off the main thread (a network disk that hangs)
        DispatchQueue.global(qos: .userInitiated).async {
            if let have = existingCopy(for: src) {
                DispatchQueue.main.async { busy.remove(path); madeFrom[have.path] = path; done(.success(have.path)) }
                return
            }
            let made = mark(of: src)          // before reading it: a file that changes meanwhile gives a copy that is not used again
            let asset = AVURLAsset(url: src)
            asset.loadTracks(withMediaType: .video) { tracks, _ in
                let alpha = (tracks ?? []).contains(where: hasAlpha)
                try? FileManager.default.removeItem(at: partURL(src))
                DispatchQueue.main.async {
                    export(asset, src, made: made, alpha: alpha, progress: progress) { r in
                        busy.remove(path)
                        if case .success(let out) = r { madeFrom[out] = path }
                        done(r)
                    }
                }
            }
        }
    }

    private static func hasAlpha(_ t: AVAssetTrack) -> Bool {
        if t.hasMediaCharacteristic(.containsAlphaChannel) { return true }
        return (t.formatDescriptions as! [CMFormatDescription]).contains {
            [kCMVideoCodecType_AppleProRes4444, kCMVideoCodecType_AppleProRes4444XQ].contains(CMFormatDescriptionGetMediaSubType($0))
        }
    }

    /// Written beside, under its own name (with the original's extension: clip.mov and clip.mxf may both be on their way).
    private static func partURL(_ src: URL) -> URL {
        src.deletingLastPathComponent().appendingPathComponent("." + src.lastPathComponent + "_HongMix_ProRes.part.mov")
    }

    private static func export(_ asset: AVURLAsset, _ src: URL, made: String?, alpha: Bool, progress: @escaping (Double) -> Void,
                               done: @escaping (Result<String, Error>) -> Void) {
        // 422 has no room for transparency
        let preset = alpha ? AVAssetExportPresetAppleProRes4444LPCM : AVAssetExportPresetAppleProRes422LPCM
        guard let export = AVAssetExportSession(asset: asset, presetName: preset) else {
            done(.failure(OptimizedMediaError.unsupported))
            return
        }
        let tmp = partURL(src)
        export.outputURL = tmp
        export.outputFileType = .mov
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: 0.5)
        timer.setEventHandler { progress(Double(export.progress)) }
        timer.resume()
        export.exportAsynchronously {
            let r: Result<String, Error>
            if export.status == .completed {
                do {
                    let dst = outputURL(for: src)
                    try FileManager.default.moveItem(at: tmp, to: dst)       // fails rather than replaces
                    if let made { writeMark(made, to: dst) }
                    r = .success(dst.path)
                } catch {
                    try? FileManager.default.removeItem(at: tmp)
                    r = .failure(error)
                }
            } else {
                try? FileManager.default.removeItem(at: tmp)
                r = .failure(export.error ?? OptimizedMediaError.unsupported)
            }
            DispatchQueue.main.async {
                timer.cancel()
                done(r)
            }
        }
    }
}

enum OptimizedMediaError: LocalizedError {
    case unsupported, running
    var errorDescription: String? {
        self == .running ? L("이 파일은 이미 변환 중입니다") : L("이 파일은 ProRes로 변환할 수 없습니다")
    }
}

extension FFmpegInput {
    /// True when the file is being decoded on the CPU (hardware decoder refused the format).
    var isSoftwareDecoded: Bool { videoDecodeModeName() == "Software" }

    /// Swap this input to a different file (keeps position at 0, keeps play state).
    func replaceFile(with path: String) {
        // the conversion takes minutes: the input may be gone, or play another file by now
        guard SwitcherEngine.main?.input(withID: id) === self else { return }
        let from = OptimizedMedia.madeFrom[path] ?? config.url
        if isList {
            guard let i = playlist.indices.contains(playlistIndex) && playlist[playlistIndex] == from ? playlistIndex : playlist.firstIndex(of: from) else { return }
            playlist[i] = path
            if i == playlistIndex { selectItem(i, play: playing) }
            return
        }
        guard config.url == from else { return }
        if playlist == [from] { playlist = [path] }
        config.url = path
        position = 0
        openAgain()
    }
}
