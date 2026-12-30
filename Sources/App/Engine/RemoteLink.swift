import Foundation
import Combine

/// Hongmix2Hongmix links (Tools › Remote Studio). App-wide like the saved SRT endpoints: the links in
/// UserDefaults "remoteLinks", the settings of their outputs (picture, audio, bitrate, size) in
/// "remoteLinkOutputs2" (key "<link id>" / "<link id>-2"). The outputs are not part of the broadcast
/// (see SwitcherEngine.remoteOutputs); the inputs are normal inputs of the project. Main thread.
final class RemoteLinkStore: ObservableObject {
    static let shared = RemoteLinkStore()
    static let key = "remoteLinks"
    static let outputsKey = "remoteLinkOutputs2"
    @Published var links: [RemoteLink] = [] {
        didSet { if let d = try? JSONEncoder().encode(links) { UserDefaults.standard.set(d, forKey: Self.key) } }
    }
    private(set) var outputConfigs: [String: OutputConfig] = [:]

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.key),
           let l = try? JSONDecoder().decode([RemoteLink].self, from: d) { links = l }
        if let d = UserDefaults.standard.data(forKey: Self.outputsKey),
           let o = try? JSONDecoder().decode([String: OutputConfig].self, from: d) { outputConfigs = o }
    }

    static func slot(_ link: UUID, _ k: Int) -> String { k == 0 ? link.uuidString : link.uuidString + "-2" }

    func outputConfig(_ link: UUID, _ k: Int) -> OutputConfig? { outputConfigs[Self.slot(link, k)] }

    func saveOutput(_ c: OutputConfig?, for link: UUID, _ k: Int) {
        outputConfigs[Self.slot(link, k)] = c
        if let d = try? JSONEncoder().encode(outputConfigs) { UserDefaults.standard.set(d, forKey: Self.outputsKey) }
    }
}

extension RemoteLink {
    func outputID(_ k: Int) -> UUID? { k == 0 ? outputID : outputID2 }
    func inputID(_ k: Int) -> UUID? { k == 0 ? inputID : inputID2 }
    mutating func setOutputID(_ k: Int, _ id: UUID?) { if k == 0 { outputID = id } else { outputID2 = id } }
    mutating func setInputID(_ k: Int, _ id: UUID?) { if k == 0 { inputID = id } else { inputID2 = id } }
    func sends(_ k: Int) -> Bool { k == 0 || extraSend }
    func receives(_ k: Int) -> Bool { k == 0 || extraReceive }
}

extension SwitcherEngine {
    func remoteOutput(_ link: RemoteLink, _ k: Int = 0) -> OutputChannel? {
        guard let id = link.outputID(k) else { return nil }
        return remoteOutputs.first { $0.id == id }
    }
    func remoteInput(_ link: RemoteLink, _ k: Int = 0) -> InputSource? {
        guard let id = link.inputID(k) else { return nil }
        return inputs.first { $0.id == id }
    }
    func remoteConnected(_ link: RemoteLink) -> Bool {
        (0...1).contains { remoteOutput(link, $0) != nil || remoteInput(link, $0) != nil }
    }

    /// Makes (or updates) the SRT inputs and outputs of a link and starts the outputs. A new output sends
    /// with Master minus the remote input (so the other studio does not hear itself): stream 1 Program at
    /// 8 Mbit/s, stream 2 the MultiView at 720p / 2 Mbit/s. Returns an error text, nil when connected.
    func connectRemote(_ link: inout RemoteLink) -> String? {
        if let p = link.problem { return L(p) }
        // the first version put the output in the project's outputs
        if let id = link.outputID, let old = outputs.first(where: { $0.id == id }) { removeOutput(old) }
        for k in 0...1 {
            // what they send: an SRT input
            if !link.receives(k) {
                if let i = remoteInput(link, k) { removeInput(i) }
            } else if let i = remoteInput(link, k) {
                if i.config.url != link.inputURL(k) {
                    var c = i.config
                    c.url = link.inputURL(k)
                    replaceInput(i, with: c)
                }
            } else {
                var c = InputConfig(kind: .stream, name: link.name + (k == 1 ? " 2" : ""))
                c.id = link.inputID(k) ?? c.id     // same id after a disconnect: the mix-minus keeps pointing at it
                c.url = link.inputURL(k)
                addInput(c)
                link.setInputID(k, c.id)
            }
        }
        var firstError: String?
        for k in 0...1 {
            // what we send: SRT outputs outside the broadcast
            guard link.sends(k) else {
                if let o = remoteOutput(link, k) { removeRemoteOutput(o) }
                continue
            }
            let store = RemoteLinkStore.shared
            var c = remoteOutput(link, k)?.config ?? store.outputConfig(link.id, k) ?? {
                var d = OutputConfig.defaultConfig(kind: .stream)
                d.videoKbps = k == 0 ? 8000 : 2000
                d.audioKbps = 256
                d.keyintSeconds = 1          // a receiver that connects late has picture within a second
                d.cbr = true
                d.audioMinusInput = link.inputID
                if k == 1 { d.source = .multiview; d.outHeight = 720 }
                return d
            }()
            // the mix-minus leaves out both of their returns (the second input may have come or gone since)
            if c.audioMinusInput != nil { c.audioMinusInput = link.inputID; c.audioMinusInput2 = link.inputID2 }
            let s = link.send(k)
            c.name = link.name + (k == 1 ? " 2" : "")
            c.proto = .srt
            c.srtMode = s.mode
            c.srtHost = s.host
            c.srtPort = s.port
            c.srtLatencyMs = link.latencyMs
            c.srtPassphrase = link.passphrase
            c.srtStreamID = s.streamID
            let o: OutputChannel
            if let old = remoteOutput(link, k) {
                if c != old.config {
                    if old.running { stopOutput(old) }
                    old.config = c
                }
                o = old
            } else {
                o = addRemoteOutput(c)
                link.setOutputID(k, o.id)
            }
            store.saveOutput(o.config, for: link.id, k)
            if !o.running, let e = startOutput(o) { firstError = firstError ?? e }
        }
        return firstError
    }

    /// Stops sending and removes the inputs; the outputs keep their settings for the next connect.
    func disconnectRemote(_ link: RemoteLink) {
        for k in 0...1 {
            if let o = remoteOutput(link, k) { RemoteLinkStore.shared.saveOutput(o.config, for: link.id, k); removeRemoteOutput(o) }
            if let i = remoteInput(link, k) { removeInput(i) }
        }
    }

    /// The link is deleted: everything it made goes.
    func deleteRemote(_ link: RemoteLink) {
        disconnectRemote(link)
        for k in 0...1 { RemoteLinkStore.shared.saveOutput(nil, for: link.id, k) }
    }
}

extension SwitcherEngine {
    /// Whether the link these functions mean (by name, empty = the first) is connected now.
    func remoteStudioConnected(_ value: String) -> Bool {
        let links = RemoteLinkStore.shared.links, v = value.trimmingCharacters(in: .whitespaces)
        return (v.isEmpty ? links.first : links.first { $0.name.caseInsensitiveCompare(v) == .orderedSame }).map { remoteConnected($0) } ?? false
    }

    /// RemoteStudioConnect / RemoteStudioDisconnect / RemoteStudioToggle, Value = the link's name (empty = the first link).
    func remoteStudioAPI(_ fn: String, _ value: String) -> String? {
        let store = RemoteLinkStore.shared
        let v = value.trimmingCharacters(in: .whitespaces)
        guard let i = v.isEmpty ? store.links.indices.first
                : store.links.firstIndex(where: { $0.name.caseInsensitiveCompare(v) == .orderedSame }) else {
            return v.isEmpty ? "No Remote Studio link" : "No Remote Studio link named \"\(v)\""
        }
        var link = store.links[i]
        let connect: Bool
        switch fn {
        case "remotestudioconnect": connect = true
        case "remotestudiodisconnect": connect = false
        case "remotestudiotoggle": connect = !remoteConnected(link)
        default: return "Unknown Remote Studio function"
        }
        guard connect else { disconnectRemote(link); return nil }
        let err = connectRemote(&link)
        store.links[i] = link
        return err
    }
}
