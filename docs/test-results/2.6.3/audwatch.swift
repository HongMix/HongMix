// audwatch <seconds>: prints a line whenever a process starts or stops audio OUTPUT (CoreAudio process objects,
// macOS 14.2+). "… output=ON" right after HongMix launches = the speaker opened at launch (the "pop" check).
import CoreAudio
import Foundation
func prop<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ zero: T) -> T? {
    var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var v = zero; var size = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr ? v : nil
}
func processes() -> [AudioObjectID] {
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids)
    return ids
}
func name(_ o: AudioObjectID) -> String {
    if let s: CFString = prop(o, kAudioProcessPropertyBundleID, "" as CFString), !(s as String).isEmpty { return s as String }
    return "pid"
}
let secs = Double(CommandLine.arguments.dropFirst().first ?? "20") ?? 20
var state: [AudioObjectID: Bool] = [:]
let end = Date().addingTimeInterval(secs)
while Date() < end {
    for o in processes() {
        let on = (prop(o, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 0) != 0
        if state[o] != on {
            let pid: pid_t = prop(o, kAudioProcessPropertyPID, pid_t(0)) ?? 0
            if state[o] != nil || on { print("\(String(format: "%.3f", Date().timeIntervalSince1970)) \(name(o)) pid=\(pid) output=\(on ? "ON" : "OFF")"); fflush(stdout) }
            state[o] = on
        }
    }
    usleep(5000)
}
