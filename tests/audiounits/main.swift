// Standalone check of Audio Unit slot IDs and saving (bash tests/audiounits/run.sh).
import Foundation
import AudioToolbox

var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }

// four-char codes ↔ "type:subtype:manufacturer"
let d = AUComponentID.description("aufx:lmtr:appl")
check(d?.componentType == kAudioUnitType_Effect && d?.componentManufacturer == kAudioUnitManufacturer_Apple, "parse aufx:lmtr:appl")
check(d.map(AUComponentID.string) == "aufx:lmtr:appl", "round trip")
check(AUComponentID.description("aufx:lmtr") == nil && AUComponentID.description("aufx:toolong:appl") == nil
      && AUComponentID.description("") == nil, "bad ids refused")
check(AUComponentID.fourCC(0x00414243) == "?ABC", "unprintable byte shown as ?")

// slots: round trip with state, older saves without the optional fields
var s = AUPluginSlot(component: "aufx:lpas:appl", name: "AULowpass", manufacturer: "Apple")
s.bypass = true; s.state = Data([1, 2, 3])
let back = try! JSONDecoder().decode(AUPluginSlot.self, from: JSONEncoder().encode(s))
check(back == s, "slot round trip")
let minimal = try! JSONDecoder().decode(AUPluginSlot.self, from: #"{"component":"aufx:dely:appl"}"#.data(using: .utf8)!)
check(minimal.name == "aufx:dely:appl" && !minimal.bypass && minimal.state == nil, "minimal slot")

if failures == 0 { print("audiounits test: PASS") } else { print("audiounits test: \(failures) FAILED"); exit(1) }
