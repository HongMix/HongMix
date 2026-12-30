// Project files with OMT outputs (ProjectOutputs.swift); run.sh builds it with the app's own declarations.
import Foundation

var fails = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "PASS" : "FAIL", what); if !ok { fails += 1 } }

/// What 3.0.6 reads: only these four kinds, and nothing about addedOutputs.
struct OldOutput: Decodable { enum Kind: String, Decodable { case stream, record, ndi, decklink }; var kind: Kind; var name: String }
struct OldProject: Decodable { var outputs: [OldOutput] }

let all = [OutputConfig(kind: .omt, name: "a"), OutputConfig(kind: .stream, name: "b"), OutputConfig(kind: .omt, name: "c"),
           OutputConfig(kind: .ndi, name: "d"), OutputConfig(kind: .record, name: "e"), OutputConfig(kind: .omt, name: "f")]
let saved = ProjectOutputs.split(all)
var project = ProjectFile(outputs: saved.plain)
project.addedOutputs = saved.added
let data = try JSONEncoder().encode(project)

let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
let kinds = (json["outputs"] as! [[String: Any]]).map { $0["kind"] as! String }
check(kinds == ["stream", "ndi", "record"], "written \"outputs\" has no \"omt\": \(kinds)")
let old = try? JSONDecoder().decode(OldProject.self, from: data)
check(old?.outputs.map(\.name) == ["b", "d", "e"], "3.0.6 opens it, without the OMT outputs")

let back = try JSONDecoder().decode(ProjectFile.self, from: data)
let list = ProjectOutputs.merge(back.outputs, back.addedOutputs)
check(list.map(\.name) == ["a", "b", "c", "d", "e", "f"] && list.map(\.kind) == all.map(\.kind), "round trip: every output, same order")

let plain = ProjectOutputs.split([OutputConfig(kind: .ndi, name: "d")])
var without = ProjectFile(outputs: plain.plain)
without.addedOutputs = plain.added
let w = String(data: try JSONEncoder().encode(without), encoding: .utf8)!
check(!w.contains("addedOutputs"), "no OMT: the file is as before")

// a later build's kind: left out with a log line, the rest opens
let future = #"{"outputs":[{"kind":"hologram","x":1},{"kind":"ndi","name":"d"}],"addedOutputs":[{"at":0,"output":{"kind":"warp"}},{"at":9,"output":{"kind":"omt","name":"z"}}]}"#
let f = try? JSONDecoder().decode(ProjectFile.self, from: Data(future.utf8))
check(f.map { ProjectOutputs.merge($0.outputs, $0.addedOutputs).map(\.name) } == ["d", "z"], "unknown kinds are skipped, not a failed project")
check(AppLog.lines.count == 2, "each skipped output is logged")
check((try? JSONDecoder().decode(ProjectFile.self, from: Data(#"{"outputs":[{"kind":"ndi"}]}"#.utf8))) == nil, "a broken known output still fails, as before")

print(fails == 0 ? "OK" : "FAILED \(fails)")
exit(fails == 0 ? 0 : 1)
