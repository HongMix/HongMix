import Foundation
import Combine

/// Hongmix2Hongmix links (Tools › Remote Studio). App-wide like the saved SRT endpoints: the links in
/// UserDefaults "remoteLinks", the settings of their outputs (picture, audio, bitrate) in "remoteLinkOutputs".
/// The output is not part of the broadcast (see SwitcherEngine.remoteOutputs); the input is a normal input
/// of the project. Main thread.
final class RemoteLinkStore: ObservableObject {
    static let shared = RemoteLinkStore()
    static let key = "remoteLinks"
    static let outputsKey = "remoteLinkOutputs"
    @Published var links: [RemoteLink] = [] {
        didSet { if let d = try? JSONEncoder().encode(links) { UserDefaults.standard.set(d, forKey: Self.key) } }
    }
    /// Output settings per link id.
    private(set) var outputConfigs: [UUID: OutputConfig] = [:]

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.key),
           let l = try? JSONDecoder().decode([RemoteLink].self, from: d) { links = l }
        if let d = UserDefaults.standard.data(forKey: Self.outputsKey),
           let o = try? JSONDecoder().decode([UUID: OutputConfig].self, from: d) { outputConfigs = o }
    }

    func saveOutput(_ c: OutputConfig?, for link: UUID) {
        outputConfigs[link] = c
        if let d = try? JSONEncoder().encode(outputConfigs) { UserDefaults.standard.set(d, forKey: Self.outputsKey) }
    }
}

extension SwitcherEngine {
    func remoteOutput(_ link: RemoteLink) -> OutputChannel? { remoteOutputs.first { $0.id == link.outputID } }
    func remoteInput(_ link: RemoteLink) -> InputSource? { inputs.first { $0.id == link.inputID } }

    /// Makes (or updates) the SRT input and output of a link and starts the output. A new output sends
    /// Program with Master minus the remote input (so the other studio does not hear itself); picture,
    /// audio and bitrate can be changed with "Picture and audio…". Returns an error text, nil when connected.
    func connectRemote(_ link: inout RemoteLink) -> String? {
        if let p = link.problem { return L(p) }
        // what they send: an SRT input
        if let i = remoteInput(link) {
            if i.config.url != link.inputURL {
                var c = i.config
                c.url = link.inputURL
                replaceInput(i, with: c)
            }
        } else {
            var c = InputConfig(kind: .stream, name: link.name)
            c.id = link.inputID ?? c.id     // same id after a disconnect: the output's mix-minus keeps pointing at it
            c.url = link.inputURL
            addInput(c)
            link.inputID = c.id
        }
        // what we send: an SRT output outside the broadcast (the first version put it in the project's outputs)
        if let old = outputs.first(where: { $0.id == link.outputID }) { removeOutput(old) }
        let store = RemoteLinkStore.shared
        var c = remoteOutput(link)?.config ?? store.outputConfigs[link.id] ?? {
            var d = OutputConfig.defaultConfig(kind: .stream)
            d.videoKbps = 8000
            d.audioKbps = 256
            d.keyintSeconds = 1          // a receiver that connects late has picture within a second
            d.cbr = true
            d.audioMinusInput = link.inputID
            return d
        }()
        let s = link.send
        c.name = link.name
        c.proto = .srt
        c.srtMode = s.mode
        c.srtHost = s.host
        c.srtPort = s.port
        c.srtLatencyMs = link.latencyMs
        c.srtPassphrase = link.passphrase
        c.srtStreamID = s.streamID
        let o: OutputChannel
        if let old = remoteOutput(link) {
            if c != old.config {
                if old.running { stopOutput(old) }
                old.config = c
            }
            o = old
        } else {
            o = addRemoteOutput(c)
            link.outputID = o.id
        }
        store.saveOutput(o.config, for: link.id)
        return o.running ? nil : startOutput(o)
    }

    /// Stops sending and removes the input; the output keeps its settings for the next connect.
    func disconnectRemote(_ link: RemoteLink) {
        if let o = remoteOutput(link) { RemoteLinkStore.shared.saveOutput(o.config, for: link.id); removeRemoteOutput(o) }
        if let i = remoteInput(link) { removeInput(i) }
    }

    /// The link is deleted: everything it made goes.
    func deleteRemote(_ link: RemoteLink) {
        disconnectRemote(link)
        RemoteLinkStore.shared.saveOutput(nil, for: link.id)
    }
}
