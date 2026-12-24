// Signs the update file of a release (used by make-dmg.sh).
//   genkey <key file>                         makes a key once; never overwrites; prints the public half
//   sign <key file> <dmg> <version> <build> <bundle id> <min macOS> <out.json>
//   verify <dmg> <json> <version> <bundle id>        with the public key inside HongMix
import Foundation
import CryptoKit
func die(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }
let a = Array(CommandLine.arguments.dropFirst())
func key(_ p: String) -> Data {
    guard let t = try? String(contentsOfFile: p, encoding: .utf8), let d = Data(base64Encoded: t.trimmingCharacters(in: .whitespacesAndNewlines)) else { die("no signing key at \(p)") }
    return d
}
switch a.first {
case "genkey" where a.count == 2:
    let k = Curve25519.Signing.PrivateKey()
    let fd = open(a[1], O_WRONLY | O_CREAT | O_EXCL, 0o600)
    if fd < 0 { die("not made: \(a[1]) exists or can't be written") }
    let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    h.write(Data(k.rawRepresentation.base64EncodedString().utf8))
    print(k.publicKey.rawRepresentation.base64EncodedString())
case "public" where a.count == 2:
    guard let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: key(a[1])) else { die("bad key") }
    print(k.publicKey.rawRepresentation.base64EncodedString())
case "sign" where a.count == 8:
    guard let d = UpdatePackage.digest(URL(fileURLWithPath: a[2])) else { die("can't read \(a[2])") }
    let m = UpdateManifest(version: a[3], build: a[4], bundleID: a[5], file: UpdatePackage.fileName(a[3]), size: d.size, sha256: d.sha256, minMacOS: a[6])
    guard let s = try? UpdatePackage.seal(m, privateKey: key(a[1])) else { die("signing failed") }
    do { try s.write(to: URL(fileURLWithPath: a[7])) } catch { die("\(error)") }
    print("signed \(m.file) \(m.version) (\(m.build)) \(m.sha256)")
case "verify" where a.count == 5:
    guard let j = try? Data(contentsOf: URL(fileURLWithPath: a[2])) else { die("can't read \(a[2])") }
    do {
        let m = try UpdatePackage.open(j, version: a[3], current: "0", bundleID: a[4], macOS: "99")
        guard let d = UpdatePackage.digest(URL(fileURLWithPath: a[1])), d.size == m.size, d.sha256 == m.sha256 else { die("the file does not match") }
        print("OK \(m.version) (\(m.build))")
    } catch { die("refused: \(error)") }
default: die("usage: genkey | public | sign | verify")
}
