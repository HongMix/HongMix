import Foundation

/// Settings › Network › NDI connection. "Automatic" is NDI's own choice (UDP first): nothing is written and no
/// environment is changed. "TCP only": for a receiver that finds HongMix but stays black over UDP. HongMix writes its
/// own copy of the NDI config with only the send switches changed and points libndi at it (NDI_CONFIG_DIR, read when
/// libndi starts, so it takes effect at the next launch). The user's ~/.ndi is only read; receiving is unchanged.
/// ndiExtraIPs is not touched: it goes to the finder in code, on top of what the config says.
enum NDITransport {
    static let key = "ndiConnection"        // "tcp"; anything else = Automatic
    static let envKey = "NDI_CONFIG_DIR"
    static let fileName = "ndi-config.v1.json"

    static var folder: String {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HongMix/NDI").path
    }
    /// Where libndi itself looks: $HOME (not FileManager's home, which CFFIXED_USER_HOME moves).
    static var userFile: String { (getenv("HOME").map { String(cString: $0) } ?? NSHomeDirectory()) + "/.ndi/" + fileName }

    /// A HongMix started by a HongMix (relaunch, updater) may inherit our own value: that is not the user's setting.
    static func dropInherited(folder: String = folder) {
        if let v = getenv(envKey), String(cString: v) == folder { unsetenv(envKey) }
    }

    /// The config to use: `user`'s with the send switches set to TCP only. `kept` false = `user` was missing or not
    /// a JSON object, so this is the minimal file.
    static func merged(_ user: Data?) -> (data: Data, kept: Bool) {
        let parsed = user.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        var root = parsed ?? [:]
        var ndi = root["ndi"] as? [String: Any] ?? [:]
        for name in ["rudp", "unicast", "multicast", "tcp"] {
            var proto = ndi[name] as? [String: Any] ?? [:]
            var send = proto["send"] as? [String: Any] ?? [:]
            send["enable"] = name == "tcp"
            proto["send"] = send
            ndi[name] = proto
        }
        root["ndi"] = ndi
        let data = (try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        return (data, parsed != nil)
    }

    /// Call once, before anything loads libndi. Returns the line for the log (nil: Automatic).
    static func apply(connection: String? = UserDefaults.standard.string(forKey: key),
                      folder: String = folder, userFile: String = userFile) -> String? {
        dropInherited(folder: folder)
        guard connection == "tcp" else { return nil }
        if let v = getenv(envKey) {
            return "NDI connection TCP only: not applied, \(envKey) is already set (\(String(cString: v)))"
        }
        let m = merged(FileManager.default.contents(atPath: userFile))
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try m.data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(fileName), options: .atomic)
        } catch {
            return "NDI connection TCP only: not applied, its config could not be written: \(error.localizedDescription)"
        }
        setenv(envKey, folder, 1)
        return "NDI connection: TCP only" + (m.kept ? " (your NDI config, send settings changed)"
            : FileManager.default.fileExists(atPath: userFile) ? " (your NDI config is not readable JSON: minimal config used)"
            : " (no NDI config of yours: minimal config used)")
    }
}
