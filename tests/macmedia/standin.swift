import CryptoKit
import Foundation

/// The link's file sending without a network: a copy on this Mac in pieces, with a line that can be cut, resume, cancel and SHA-256.
@MainActor final class LocalCopy: MacFileSending {
    private var takers: [String: (folder: (String, Int64, String) -> URL?, got: (URL, String) -> Void)] = [:]
    func takeFiles(_ tag: String, folder: @escaping (String, Int64, String) -> URL?, got: @escaping (URL, String) -> Void) { takers[tag] = (folder, got) }
    private final class Handle: MacFileCancelling { let f: () -> Void; init(_ f: @escaping () -> Void) { self.f = f }; func cancel() { f() } }
    var up = true { didSet { if up { let w = waiting; waiting = []; w.forEach { $0() } } } }
    var flipByte = false            // damage on the way
    private(set) var open = 0, mostOpen = 0, pieces = 0
    private var waiting: [() -> Void] = []
    private let piece = 64 * 1024
    /// Called after every piece (tests cut the line here).
    var onPiece: ((Int) -> Void)?

    func sendFile(_ url: URL, name: String?, tag: String, to: String?, progress: @escaping (Double) -> Void, done: @escaping (String?) -> Void) -> MacFileCancelling? {
        let name = name ?? url.lastPathComponent, taker = takers[tag]
        var over = false, part: URL?
        open += 1; mostOpen = max(mostOpen, open)
        func end(_ f: String?) { guard !over else { return }; over = true; open -= 1; done(f) }
        guard let all = try? Data(contentsOf: url) else { DispatchQueue.main.async { MainActor.assumeIsolated { end("gone") } }; return nil }
        let sum = SHA256.hash(data: all)
        func step() {
            guard !over, let part else { return }
            guard up else { waiting.append(step); return }
            let at = (try? Data(contentsOf: part))?.count ?? 0          // goes on where the file on the other side ends
            if at >= all.count {
                guard let got = try? Data(contentsOf: part), SHA256.hash(data: got) == sum else { try? FileManager.default.removeItem(at: part); return end("hash") }
                let final = part.deletingLastPathComponent().appendingPathComponent(name)
                try? FileManager.default.moveItem(at: part, to: final)
                taker?.got(final, "sub")
                return end(nil)
            }
            var d = all.subdata(in: at..<min(all.count, at + piece))
            if flipByte { d[0] ^= 0xff; flipByte = false }
            let h = try! FileHandle(forWritingTo: part)
            h.seekToEndOfFile(); h.write(d); try? h.close()
            pieces += 1
            progress(Double(at + d.count) / Double(all.count))
            onPiece?(pieces)
            DispatchQueue.main.async { MainActor.assumeIsolated { step() } }
        }
        if let folder = taker?.folder(name, Int64(all.count), "sub") {
            part = folder.appendingPathComponent("." + name + ".part")
            FileManager.default.createFile(atPath: part!.path, contents: nil)
            step()
        } else { DispatchQueue.main.async { MainActor.assumeIsolated { end("refused") } } }
        return Handle { if let part { try? FileManager.default.removeItem(at: part) }; end("removed") }
    }
}
