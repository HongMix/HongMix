import Foundation

/// Hongmix2Hongmix: one remote studio = one SRT output (what we send) + one SRT input (what they send).
/// This file is the pure part (which SRT endpoints, is it filled in right); RemoteLink.swift creates the
/// output and input. Kept free of app types so tests/remotelink can build it on its own.

enum RemoteLinkMode: String, Codable, CaseIterable {
    case bridge   // both studios call a bridge (MediaMTX or another SRT relay); only the bridge needs an open port
    case listen   // this studio has open ports: input listens on P, output on P+1
    case call     // the other studio listens: we call its P (they receive) and P+1 (we receive)
}

enum RemoteBridgeKind: String, Codable, CaseIterable {
    case mediamtx   // stream ID publish:<name> / read:<name>
    case custom     // stream IDs typed in as the bridge wants them
}

struct SRTEndpoint: Equatable {
    var mode: String     // caller | listener
    var host: String     // "" for a listener
    var port: Int
    var streamID: String
}

struct RemoteLink: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = "Remote studio"
    var mode: RemoteLinkMode = .bridge
    var host = ""
    var port = 8890
    var latencyMs = 300
    var passphrase = ""
    var bridge: RemoteBridgeKind = .mediamtx
    var ourName = "studioA"
    var theirName = "studioB"
    var customSendID = ""
    var customReceiveID = ""
    /// A second stream per direction (e.g. MultiView next to Program); each side chooses its own.
    var extraSend = false
    var extraReceive = false
    var customSendID2 = ""
    var customReceiveID2 = ""
    /// The outputs and inputs this link made (nil until connected once); 2 = the second stream.
    var outputID: UUID?
    var inputID: UUID?
    var outputID2: UUID?
    var inputID2: UUID?

    init() {}

    var send: SRTEndpoint { send(0) }
    var receive: SRTEndpoint { receive(0) }
    var inputURL: String { inputURL(0) }

    /// Stream k (0 or 1). Direct: pair k uses P+2k (into the listening studio) and P+2k+1 (out of it).
    /// Bridge: one port, the second stream's name gets "-2".
    func send(_ k: Int) -> SRTEndpoint {
        switch mode {
        case .bridge: return SRTEndpoint(mode: "caller", host: trimmedHost, port: port,
                                         streamID: bridge == .mediamtx ? "publish:" + ourName + (k == 1 ? "-2" : "")
                                                                       : (k == 1 ? customSendID2 : customSendID))
        case .listen: return SRTEndpoint(mode: "listener", host: "", port: port + 2 * k + 1, streamID: "")
        case .call: return SRTEndpoint(mode: "caller", host: trimmedHost, port: port + 2 * k, streamID: "")
        }
    }

    func receive(_ k: Int) -> SRTEndpoint {
        switch mode {
        case .bridge: return SRTEndpoint(mode: "caller", host: trimmedHost, port: port,
                                         streamID: bridge == .mediamtx ? "read:" + theirName + (k == 1 ? "-2" : "")
                                                                       : (k == 1 ? customReceiveID2 : customReceiveID))
        case .listen: return SRTEndpoint(mode: "listener", host: "", port: port + 2 * k, streamID: "")
        case .call: return SRTEndpoint(mode: "caller", host: trimmedHost, port: port + 2 * k + 1, streamID: "")
        }
    }

    /// What is wrong, as a Korean source text for L() (nil = ready to connect).
    var problem: String? {
        if mode != .listen && trimmedHost.isEmpty { return "주소(호스트)를 입력하세요" }
        let lastPort = mode == .bridge ? port : port + (extraSend || extraReceive ? 3 : 1)
        if port < 1 || lastPort > 65535 { return "포트가 올바르지 않습니다" }
        if !(20...8000).contains(latencyMs) { return "지연은 20–8000 ms 사이여야 합니다" }
        if !passphrase.isEmpty && !(10...79).contains(passphrase.count) { return "SRT 암호는 10–79자여야 합니다" }
        if mode == .bridge {
            if bridge == .mediamtx {
                let ok = { (s: String) in !s.isEmpty && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_./".contains($0)) } }
                if !ok(ourName) || !ok(theirName) { return "이름은 영문, 숫자, - _ . / 만 사용하세요" }
                if ourName == theirName { return "내 이름과 상대 이름이 같습니다" }
            } else if customSendID.isEmpty || customReceiveID.isEmpty
                        || (extraSend && customSendID2.isEmpty) || (extraReceive && customReceiveID2.isEmpty) {
                return "보내기·받기 스트림 ID를 모두 입력하세요"
            }
        }
        return nil
    }

    /// The URL of SRT input k (what the other studio sends), as the input editor writes it.
    func inputURL(_ k: Int) -> String {
        let r = receive(k)
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
        var u = "srt://\(r.mode == "listener" ? "0.0.0.0" : r.host):\(r.port)?mode=\(r.mode)&latency=\(latencyMs * 1000)"
        if !passphrase.isEmpty { u += "&passphrase=" + enc(passphrase) }
        if !r.streamID.isEmpty { u += "&streamid=" + enc(r.streamID) }
        return u
    }

    private var trimmedHost: String { host.trimmingCharacters(in: .whitespaces) }

    // Tolerant decoding: entries saved by an older version may miss newer keys.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RemoteLink()
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? d.id
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? d.name
        mode = (try? c.decodeIfPresent(RemoteLinkMode.self, forKey: .mode)) ?? d.mode
        host = (try? c.decodeIfPresent(String.self, forKey: .host)) ?? d.host
        port = (try? c.decodeIfPresent(Int.self, forKey: .port)) ?? d.port
        latencyMs = (try? c.decodeIfPresent(Int.self, forKey: .latencyMs)) ?? d.latencyMs
        passphrase = (try? c.decodeIfPresent(String.self, forKey: .passphrase)) ?? d.passphrase
        bridge = (try? c.decodeIfPresent(RemoteBridgeKind.self, forKey: .bridge)) ?? d.bridge
        ourName = (try? c.decodeIfPresent(String.self, forKey: .ourName)) ?? d.ourName
        theirName = (try? c.decodeIfPresent(String.self, forKey: .theirName)) ?? d.theirName
        customSendID = (try? c.decodeIfPresent(String.self, forKey: .customSendID)) ?? d.customSendID
        customReceiveID = (try? c.decodeIfPresent(String.self, forKey: .customReceiveID)) ?? d.customReceiveID
        outputID = try? c.decodeIfPresent(UUID.self, forKey: .outputID)
        inputID = try? c.decodeIfPresent(UUID.self, forKey: .inputID)
        extraSend = (try? c.decodeIfPresent(Bool.self, forKey: .extraSend)) ?? false
        extraReceive = (try? c.decodeIfPresent(Bool.self, forKey: .extraReceive)) ?? false
        customSendID2 = (try? c.decodeIfPresent(String.self, forKey: .customSendID2)) ?? ""
        customReceiveID2 = (try? c.decodeIfPresent(String.self, forKey: .customReceiveID2)) ?? ""
        outputID2 = try? c.decodeIfPresent(UUID.self, forKey: .outputID2)
        inputID2 = try? c.decodeIfPresent(UUID.self, forKey: .inputID2)
    }
}
