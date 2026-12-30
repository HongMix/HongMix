import Foundation

/// Actions stored for later: triggers, rundown items, schedules, scripts, shortcuts and MIDI mappings (Macro Panel keys have
/// their own check). They run everything people use in a show. Test hooks are for direct calls from this Mac.
extension APIProcessor {
    /// Functions for this Mac only that make sense in a stored action.
    static let storedAllowed: Set<String> = ["demostart", "demoreturn", "setlanguage", "relaunchchromekeepdrawing", "titleholdplay",
                                             "datasourceset", "datasourceremove", "datasourcefindpath", "avsyncopen", "avsyncclose",
                                             "mainwindowsize", "stingersettingstab", "snapshotwindow", "snapshotmultiview"]

    static func storable(_ function: String) -> Bool {
        let fn = function.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !localOnly.contains(fn) || storedAllowed.contains(fn)
    }

    /// A picture of a stored action goes into HongMix's own folder: of a path only the name counts.
    static func ownPicture(_ value: String) -> String? {
        var name = (value.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
        if name.isEmpty || name.hasPrefix(".") || name == "/" || name.hasPrefix("~") { return nil }
        if !name.lowercased().hasSuffix(".png") { name += ".png" }
        let folder = ("~/Pictures/HongMix" as NSString).expandingTildeInPath
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        return (folder as NSString).appendingPathComponent(name)
    }

    /// `perform` for a stored action. Main thread.
    static func performStored(_ function: String, _ q: [String: String], _ e: SwitcherEngine) -> String? {
        guard storable(function) else {
            AppLog.info("Stored action not run: \(function.prefix(60))")
            return "Function not found: \(function)"
        }
        var q = q
        let fn = function.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["snapshotwindow", "snapshotmultiview"].contains(fn), let v = q["value"], !v.isEmpty, !(fn == "snapshotmultiview" && ["on", "off"].contains(v.lowercased())) {
            guard let f = ownPicture(v) else { return "Value=file name" }
            q["value"] = f
        }
        return perform(function, q, e)
    }
}
