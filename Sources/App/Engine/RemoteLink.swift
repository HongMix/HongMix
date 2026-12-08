import Foundation
import Combine

/// Hongmix2Hongmix links (Tools › Remote Studio). App-wide like the saved SRT endpoints (UserDefaults
/// "remoteLinks"); the output and input a link makes live in the project like any other. Main thread.
final class RemoteLinkStore: ObservableObject {
    static let shared = RemoteLinkStore()
    static let key = "remoteLinks"
    @Published var links: [RemoteLink] = [] {
        didSet { if let d = try? JSONEncoder().encode(links) { UserDefaults.standard.set(d, forKey: Self.key) } }
    }

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.key),
           let l = try? JSONDecoder().decode([RemoteLink].self, from: d) { links = l }
    }
}

extension SwitcherEngine {
    func remoteOutput(_ link: RemoteLink) -> OutputChannel? { outputs.first { $0.id == link.outputID } }
    func remoteInput(_ link: RemoteLink) -> InputSource? { inputs.first { $0.id == link.inputID } }

    /// Makes (or updates) the SRT input and output of a link and starts the output. The output sends
    /// Program with Master minus the remote input (so the other studio does not hear itself); picture,
    /// audio and bitrate can be changed afterwards on the output like any other.
    /// Returns an error text, nil when connected.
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
        // what we send: an SRT output, kept out of the Stream button like a return feed
        let s = link.send
        func apply(_ c: inout OutputConfig) {
            c.proto = .srt
            c.srtMode = s.mode
            c.srtHost = s.host
            c.srtPort = s.port
            c.srtLatencyMs = link.latencyMs
            c.srtPassphrase = link.passphrase
            c.srtStreamID = s.streamID
            c.returnFeed = true
        }
        let o: OutputChannel
        if let old = remoteOutput(link) {
            var c = old.config
            apply(&c)
            if c != old.config {
                if old.running { stopOutput(old) }
                old.config = c
            }
            o = old
        } else {
            var c = OutputConfig.defaultConfig(kind: .stream)
            c.name = link.name
            c.videoKbps = 8000
            c.audioKbps = 256
            c.keyintSeconds = 1          // a receiver that connects late has picture within a second
            c.cbr = true
            c.audioMinusInput = link.inputID
            apply(&c)
            addOutput(c)
            link.outputID = c.id
            guard let made = remoteOutput(link) else { return L("출력을 만들 수 없습니다") }
            o = made
        }
        return o.running ? nil : startOutput(o)
    }

    /// Stops sending and removes the input; the output keeps its settings for the next connect.
    func disconnectRemote(_ link: RemoteLink) {
        if let o = remoteOutput(link), o.running { stopOutput(o) }
        if let i = remoteInput(link) { removeInput(i) }
    }
}
