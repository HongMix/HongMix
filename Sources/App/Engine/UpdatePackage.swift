import Foundation
import CryptoKit

/// What a release says about its update file, signed with a key that exists only on the maintainer's Mac.
/// GitHub (or an account there) alone can't make HongMix install anything: the signature covers the version and
/// the file's checksum. Pure code, shared with scripts/update-sign and tests/updatecheck.
struct UpdateManifest: Codable, Equatable {
    var version: String       // "3.0.4"
    var build: String         // "310"
    var bundleID: String
    var file: String          // "HongMix-3.0.4.dmg"
    var size: Int64
    var sha256: String        // lower-case hex
    var minMacOS: String      // "14.0"
}

enum UpdatePackage {
    static let assetName = "HongMix-update.json"
    static let publicKey = "J47KBUWA62EVwhVAhN228jRvJo2ayu++/MMfXaebY6s="
    static let downloads = "https://github.com/HongMix/HongMix/releases/download/"

    /// The asset as published: the manifest's exact bytes and their signature.
    struct Signed: Codable { var manifest: Data; var signature: Data }

    enum Problem: Error, Equatable { case unreadable, signature, wrongVersion, notNewer, content, macOS }

    static func fileName(_ version: String) -> String { "HongMix-\(version).dmg" }

    /// The manifest, if it is signed with our key and fits this Mac, this app and the version GitHub named.
    static func open(_ data: Data, version: String, current: String, bundleID: String, macOS: String,
                     key: String = publicKey) throws -> UpdateManifest {
        guard data.count < 65_536, let s = try? JSONDecoder().decode(Signed.self, from: data) else { throw Problem.unreadable }
        guard let raw = Data(base64Encoded: key), let k = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              k.isValidSignature(s.signature, for: s.manifest) else { throw Problem.signature }
        guard let m = try? JSONDecoder().decode(UpdateManifest.self, from: s.manifest) else { throw Problem.unreadable }
        guard m.version == version else { throw Problem.wrongVersion }
        guard let newer = UpdateCheck.compare(m.version, current), newer > 0 else { throw Problem.notNewer }
        guard m.bundleID == bundleID, m.file == fileName(m.version), m.size > 0, m.size < 4_000_000_000,
              m.sha256.count == 64, m.sha256.allSatisfy({ "0123456789abcdef".contains($0) }) else { throw Problem.content }
        guard let os = UpdateCheck.compare(macOS, m.minMacOS), os >= 0 else { throw Problem.macOS }
        return m
    }

    /// Korean particles after a version number, by how its last digit is read: "3.0.3이", "3.0.4가".
    /// The texts are written with 이 / 을 / 으로.
    static func particles(_ s: String, after v: String) -> String {
        guard let d = v.last else { return s }
        let open = "2459".contains(d), l = "178".contains(d)
        var out = s
        if open { out = out.replacingOccurrences(of: v + "이 ", with: v + "가 ").replacingOccurrences(of: v + "을 ", with: v + "를 ") }
        if open || l { out = out.replacingOccurrences(of: v + "으로 ", with: v + "로 ") }
        return out
    }

    static func seal(_ m: UpdateManifest, privateKey: Data) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let body = try e.encode(m)
        let sig = try Curve25519.Signing.PrivateKey(rawRepresentation: privateKey).signature(for: body)
        return try e.encode(Signed(manifest: body, signature: sig))
    }

    /// Size and SHA-256 of a file, read in pieces; nil when it can't be read or `cancelled` says so.
    static func digest(_ url: URL, cancelled: () -> Bool = { false }) -> (size: Int64, sha256: String)? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var sha = SHA256(), n: Int64 = 0
        while true {
            if cancelled() { return nil }
            let more: Bool? = autoreleasepool {
                guard let d = try? h.read(upToCount: 1 << 20) else { return n == 0 ? nil : false }
                if d.isEmpty { return false }
                sha.update(data: d); n += Int64(d.count)
                return true
            }
            guard let more else { return nil }
            if !more { break }
        }
        return (n, sha.finalize().map { String(format: "%02x", $0) }.joined())
    }
}
