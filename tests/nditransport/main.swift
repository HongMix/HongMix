import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1 }; print((ok ? "ok   " : "FAIL ") + what) }
func obj(_ d: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:] }
func at(_ d: Data, _ path: String) -> Any? {
    var v: Any? = obj(d)
    for k in path.split(separator: ".") { v = (v as? [String: Any])?[String(k)] }
    return v
}
func sends(_ d: Data) -> [Bool?] { ["rudp", "unicast", "multicast", "tcp"].map { at(d, "ndi.\($0).send.enable") as? Bool } }

let user = Data("""
{"ndi": {"networks": {"ips": "host-a,host-b", "discovery": ""}, "groups": {"send": "Public,Studio", "recv": "Public"},
         "rudp": {"recv": {"enable": true}}, "multicast": {"send": {"enable": true, "ttl": 2, "netprefix": "239.255.0.0"}},
         "tcp": {"send": {"enable": false}}}, "other": 1}
""".utf8)
let m = NDITransport.merged(user)
check(m.kept, "the user's config is used")
check(sends(m.data) == [false, false, false, true], "only TCP sends")
check(at(m.data, "ndi.rudp.recv.enable") as? Bool == true && at(m.data, "ndi.unicast.recv") == nil && at(m.data, "ndi.tcp.recv") == nil, "receive switches untouched")
check(at(m.data, "ndi.networks.ips") as? String == "host-a,host-b" && at(m.data, "ndi.groups.send") as? String == "Public,Studio", "networks and groups kept")
check(at(m.data, "ndi.multicast.send.ttl") as? Int == 2 && at(m.data, "ndi.multicast.send.netprefix") as? String == "239.255.0.0", "other send keys kept")
check(at(m.data, "other") as? Int == 1, "keys outside ndi kept")
for (bad, what) in [(nil, "missing"), (Data("{ not json".utf8), "broken"), (Data("[1]".utf8), "not an object")] as [(Data?, String)] {
    let r = NDITransport.merged(bad)
    check(!r.kept && sends(r.data) == [false, false, false, true], "\(what) file: minimal config")
}

// apply: files and environment
let base = NSTemporaryDirectory() + "nditransport-\(getpid())", folder = base + "/own", userFile = base + "/user.json"
try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(atPath: base) }
try user.write(to: URL(fileURLWithPath: userFile))
func env() -> String? { getenv("NDI_CONFIG_DIR").map { String(cString: $0) } }
unsetenv("NDI_CONFIG_DIR")
for auto in [nil, "auto"] {
    check(NDITransport.apply(connection: auto, folder: folder, userFile: userFile) == nil && env() == nil && !FileManager.default.fileExists(atPath: folder), "Automatic (\(auto ?? "unset")): nothing written, nothing set")
}
check(NDITransport.apply(connection: "tcp", folder: folder, userFile: userFile) != nil && env() == folder, "TCP only: NDI_CONFIG_DIR set")
check(sends(FileManager.default.contents(atPath: folder + "/ndi-config.v1.json") ?? Data()) == [false, false, false, true], "TCP only: file written")
check(FileManager.default.contents(atPath: userFile) == user, "the user's file is not written")
check(NDITransport.apply(connection: "auto", folder: folder, userFile: userFile) == nil && env() == nil, "an inherited value of ours is dropped")
setenv("NDI_CONFIG_DIR", "/users/own", 1)
check(NDITransport.apply(connection: "tcp", folder: folder, userFile: userFile) != nil && env() == "/users/own", "the user's own NDI_CONFIG_DIR wins")
NDITransport.dropInherited(folder: folder)
check(env() == "/users/own", "and is never dropped")
unsetenv("NDI_CONFIG_DIR")
print(failures == 0 ? "PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
