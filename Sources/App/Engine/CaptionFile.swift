import Foundation

/// The .srt file of one caption session. After "stop" the recogniser still finishes the sentence it was in: the file stays open for
/// it (`finish`), a few seconds at most.
final class CaptionFile {
    private var file: FileHandle?
    private var index = 0
    /// The sentence that is not final yet, with the recogniser's own times.
    private var open: (text: String, start: Double, end: Double)?
    var isOpen: Bool { file != nil }

    init?(folder: String, name: String) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        var path = (folder as NSString).appendingPathComponent(name + ".srt"), n = 2
        // started again within the same second: never over the file before
        while FileManager.default.fileExists(atPath: path) { path = (folder as NSString).appendingPathComponent("\(name)_\(n).srt"); n += 1 }
        FileManager.default.createFile(atPath: path, contents: nil)
        guard let f = FileHandle(forWritingAtPath: path) else { return nil }
        file = f
    }

    func hears(_ text: String, start: Double, end: Double) { open = text.isEmpty ? nil : (text, start, end) }

    /// A finished sentence; what was open is part of it.
    func write(_ text: String, start: Double, end: Double) {
        if let o = open, end > o.start { open = nil }
        block(text, start, end)
    }

    private func block(_ text: String, _ start: Double, _ end: Double) {
        guard let file, !text.isEmpty else { return }
        index += 1
        func ts(_ s: TimeInterval) -> String {
            let ms = Int((min(max(0, s), 1e8) * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
        }
        // a full disk must not end the app
        try? file.write(contentsOf: Data("\(index)\n\(ts(start)) --> \(ts(max(end, start + 0.5)))\n\(text)\n\n".utf8))
    }

    /// What no final result came for goes in as it was heard last.
    func writeOpen() {
        if let o = open { open = nil; block(o.text, o.start, o.end) }
    }

    func close() {
        writeOpen()
        try? file?.close()
        file = nil
    }
}
