import Foundation

// Version comparison and GitHub JSON parsing for UpdateCheck (no network).
var fails = 0
func check(_ ok: Bool, _ what: String) { if !ok { fails += 1; print("FAIL:", what) } }

check(UpdateCheck.compare("v2.9.1", "2.9.0") == 1, "2.9.1 > 2.9.0")
check(UpdateCheck.compare("2.10", "2.9") == 1, "2.10 > 2.9")
check(UpdateCheck.compare("2.10.0", "2.9.9") == 1, "2.10.0 > 2.9.9")
check(UpdateCheck.compare("2.9", "2.9.0") == 0, "2.9 == 2.9.0")
check(UpdateCheck.compare("v2.8.9", "2.9.0") == -1, "2.8.9 < 2.9.0")
check(UpdateCheck.compare("3", "2.99.99") == 1, "3 > 2.99.99")
check(UpdateCheck.compare("2.9.1-beta", "2.9.0") == nil, "prerelease tag ignored")
check(UpdateCheck.compare("", "2.9.0") == nil, "empty")
check(UpdateCheck.compare("2..1", "2.9.0") == nil, "empty part")
check(UpdateCheck.compare("v", "2.9.0") == nil, "only v")
check(UpdateCheck.normalized("V2.9.1") == "2.9.1", "normalize")

check(UpdateCheck.state(latest: "2.9.1", url: "u", current: "2.9.0") == .newer(version: "2.9.1", url: "u"), "state newer")
check(UpdateCheck.state(latest: "2.9.0", url: "u", current: "2.9.0") == .upToDate, "state same")
check(UpdateCheck.state(latest: "2.8.9", url: "u", current: "2.9.0") == .upToDate, "state older")
check(UpdateCheck.state(latest: "x", url: "u", current: "2.9.0") == .failed, "state bad")

func j(_ s: String) -> Data { s.data(using: .utf8)! }
let r = UpdateCheck.parse(j(#"{"tag_name":"v2.9.1","html_url":"https://github.com/HongMix/HongMix/releases/tag/v2.9.1","draft":false,"prerelease":false,"body":"notes"}"#))
check(r?.version == "2.9.1" && r?.url.hasSuffix("v2.9.1") == true && r?.notes == "notes", "parse ok")
check(UpdateCheck.parse(j(#"{"tag_name":"v2.9.1"}"#))?.url == UpdateCheck.fallbackPage, "fallback url")
check(UpdateCheck.parse(j(#"{"tag_name":"v2.9.1","html_url":"https://evil.example/x"}"#))?.url == UpdateCheck.fallbackPage, "foreign url refused")
check(UpdateCheck.parse(j(#"{"tag_name":"v2.9.2","prerelease":true}"#)) == nil, "prerelease")
check(UpdateCheck.parse(j(#"{"tag_name":"v2.9.2","draft":true}"#)) == nil, "draft")
check(UpdateCheck.parse(j(#"{"message":"Not Found"}"#)) == nil, "no tag")
check(UpdateCheck.parse(j("not json")) == nil, "garbage")


// 2.9.5: offline is told apart from other failures
check(UpdateCheck.isOffline(URLError(.notConnectedToInternet)), "offline: not connected")
check(UpdateCheck.isOffline(URLError(.networkConnectionLost)), "offline: connection lost")
check(!UpdateCheck.isOffline(URLError(.cannotFindHost)), "address not found is a failure, not offline")
check(!UpdateCheck.isOffline(URLError(.dnsLookupFailed)), "DNS failure is a failure, not offline")
check(!UpdateCheck.isOffline(URLError(.timedOut)), "timeout is a failure, not offline")
check(!UpdateCheck.isOffline(URLError(.badServerResponse)), "server error is a failure")
check(!UpdateCheck.isOffline(nil), "no error")
check(UpdateCheck.keepKnown(.upToDate, else: .offline) == .upToDate, "known result kept")
check(UpdateCheck.keepKnown(.failed, else: .offline) == .offline, "failed → offline")

// 3.0.4: "up to date" from an earlier launch is not repeated before GitHub answered again; a newer version is
check(UpdateCheck.remembered(latest: "3.0.2", url: "u", current: "3.0.2") == .unknown, "remembered up to date is not shown")
check(UpdateCheck.remembered(latest: "3.0.2", url: "u", current: "3.0.3") == .unknown, "remembered older is not shown")
check(UpdateCheck.remembered(latest: "3.0.3", url: "u", current: "3.0.2") == .newer(version: "3.0.3", url: "u"), "remembered newer is shown")
check(UpdateCheck.keepKnown(.unknown, else: .offline) == .offline, "nothing known, offline → offline")


// 3.0.4: "Update Now" — the signed manifest (UpdatePackage)
import CryptoKit
let priv = Curve25519.Signing.PrivateKey(), pub = priv.publicKey.rawRepresentation.base64EncodedString()
let good = UpdateManifest(version: "3.0.4", build: "310", bundleID: "app", file: "HongMix-3.0.4.dmg", size: 5, sha256: String(repeating: "a", count: 64), minMacOS: "14.0")
func opened(_ m: UpdateManifest, version: String = "3.0.4", current: String = "3.0.3", id: String = "app", os: String = "15.1", key: String = pub,
            with k: Curve25519.Signing.PrivateKey = priv, change: ((inout UpdatePackage.Signed) -> Void)? = nil) -> UpdatePackage.Problem? {
    var d = try! UpdatePackage.seal(m, privateKey: k.rawRepresentation)
    if let change { var s = try! JSONDecoder().decode(UpdatePackage.Signed.self, from: d); change(&s); d = try! JSONEncoder().encode(s) }
    do { _ = try UpdatePackage.open(d, version: version, current: current, bundleID: id, macOS: os, key: key); return nil } catch { return error as? UpdatePackage.Problem }
}
func with(_ f: (inout UpdateManifest) -> Void) -> UpdateManifest { var m = good; f(&m); return m }
check(opened(good) == nil, "signed manifest accepted")
check(opened(good, with: Curve25519.Signing.PrivateKey()) == .signature, "another key refused")
check(opened(good, key: UpdatePackage.publicKey) == .signature, "HongMix's own key does not accept a test key")
check(opened(good, change: { s in s.manifest = Data(String(decoding: s.manifest, as: UTF8.self).replacingOccurrences(of: "aaaa", with: "bbbb").utf8) }) == .signature, "changed checksum refused")
check(opened(good, change: { $0.signature = Data() }) == .signature, "missing signature refused")
check(opened(good, version: "3.0.5") == .wrongVersion, "an old signed manifest under a new version refused")
check(opened(good, current: "3.0.4") == .notNewer, "same version refused")
check(opened(good, current: "3.1.0") == .notNewer, "downgrade refused")
check(opened(good, id: "other") == .content, "another app refused")
check(opened(with { $0.file = "../x.dmg" }) == .content, "file name with a path refused")
check(opened(with { $0.sha256 = "zz" }) == .content, "bad checksum refused")
check(opened(with { $0.size = 0 }) == .content, "empty file refused")
check(opened(good, os: "13.6") == .macOS, "too old macOS refused")
check((try? UpdatePackage.open(Data("no".utf8), version: "3.0.4", current: "3.0.3", bundleID: "app", macOS: "15")) == nil, "garbage refused")
let withAuto = #"{"tag_name":"v3.0.4","assets":[{"name":"HongMix-update.json","size":400},{"name":"HongMix-3.0.4.dmg","size":201}]}"#
check(UpdateCheck.parse(j(withAuto))?.autoSize == 201, "release with an update file")
check(UpdateCheck.parse(j(#"{"tag_name":"v3.0.4","assets":[{"name":"HongMix-3.0.4.dmg","size":201}]}"#))?.autoSize == 0, "release without a signed manifest: by hand")

for (v, t) in [("3.0.4", "3.0.4가 를 로"), ("3.0.3", "3.0.3이 을 으로"), ("3.1.0", "3.1.0이 을 으로"), ("3.0.1", "3.0.1이 을 로"), ("3.0.5", "3.0.5가 를 로")] {
    let p = t.split(separator: " ").map(String.init)
    check(UpdatePackage.particles("\(v)이 나", after: v) == p[0] + " 나" && UpdatePackage.particles("\(v)을 나", after: v) == v + p[1] + " 나"
          && UpdatePackage.particles("\(v)으로 나", after: v) == v + p[2] + " 나", "particle after " + v)
}

// the swap: both bundles always exist, on one disk
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hm-swap-" + UUID().uuidString)
for (n, t) in [("a", "old"), ("b", "new")] {
    try! FileManager.default.createDirectory(at: tmp.appendingPathComponent(n), withIntermediateDirectories: true)
    try! Data(t.utf8).write(to: tmp.appendingPathComponent(n + "/v"))
}
func v(_ n: String) -> String? { try? String(contentsOf: tmp.appendingPathComponent(n + "/v"), encoding: .utf8) }
try! UpdateFiles.swap(tmp.path + "/a", tmp.path + "/b")
check(v("a") == "new" && v("b") == "old", "swap")
check((try? UpdateFiles.swap(tmp.path + "/a", tmp.path + "/none")) == nil && v("a") == "new", "failed swap changes nothing")
try? FileManager.default.removeItem(at: tmp)

print(fails == 0 ? "updatecheck: all passed" : "updatecheck: \(fails) failed")
exit(fails == 0 ? 0 : 1)
