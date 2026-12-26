import Foundation
import Combine
import Network
import QuartzCore
import os

/// 2.9.5: one place for the API's state documents, so the vMix XML, /companion.json and /api/state never disagree.
/// - The XML and the JSON documents are cached per switch revision for at most 0.1 s (they were rebuilt on the main
///   thread for every poll); a cut, preview change or overlay change makes the next request build them fresh.
/// - /api/state = /companion.json's fields + HongMix extras (keys, meters in dBFS, outputs and their errors, buses,
///   HyperDeck / Videohub summaries, color match). Numbers are 1-based like the vMix API.
/// - Push: TCP `SUBSCRIBE STATE` and ws://…:8088/api/ws get the whole state once, then only the changed paths,
///   at most 15 times a second (meters 10). Nothing runs while no one subscribes.
/// Main thread only.
enum APIState {
    static let apiVersion = "1"

    // MARK: cache

    private static var revision = 0
    private static var cache: [String: (rev: Int, at: CFTimeInterval, value: String)] = [:]
    private static var revisionSub: AnyCancellable?

    /// After every API command (main thread): the next read builds fresh, polls in between still share it.
    static func invalidate() { revision &+= 1; asked = CACurrentMediaTime() }
    private static var asked: CFTimeInterval = 0
    private static var kept: (rev: Int, at: CFTimeInterval, value: [String: Any])?

    /// Read now, and kept a moment for `recentState`.
    static func freshState(_ e: SwitcherEngine) -> [String: Any] {
        let v = state(e)
        kept = (revision, CACurrentMediaTime(), v)
        return v
    }
    /// For the Macro Panel: what Companion's push just read is good enough, it is not all read twice.
    static func recentState(_ e: SwitcherEngine) -> [String: Any] {
        watch(e)
        let now = CACurrentMediaTime()
        if let k = kept, k.rev == revision, now - k.at < APIRules.stateMaxAge(sinceCommand: now - asked) { return k.value }
        return freshState(e)
    }

    fileprivate static func watch(_ e: SwitcherEngine) {
        guard revisionSub == nil else { return }
        revisionSub = e.switchEvents.receive(on: DispatchQueue.main).sink { _ in revision &+= 1; StatePush.shared.wake() }
    }

    private static func cached(_ key: String, _ e: SwitcherEngine, _ build: () -> String) -> String {
        dispatchPrecondition(condition: .onQueue(.main))
        watch(e)
        let now = CACurrentMediaTime()
        if let c = cache[key], c.rev == revision, now - c.at < APIRules.stateMaxAge(sinceCommand: now - asked) { return c.value }
        let v = build()
        cache[key] = (revision, now, v)
        return v
    }

    static func xml(_ e: SwitcherEngine) -> String { cached("xml", e) { APIProcessor.stateXML(e) } }
    static func companion(_ e: SwitcherEngine) -> String { cached("companion", e) { CompanionState.json(e) } }
    static func stateJSON(_ e: SwitcherEngine) -> String {
        cached("state", e) { StateDiff.line(state(e)) ?? "{}" }
    }

    // MARK: documents

    static func dBFS(_ v: Float) -> Double {
        guard v.isFinite, v > 0.0000316 else { return -90 }
        return max(-90, (20 * log10(Double(v)) * 10).rounded() / 10)
    }

    private static func busName(_ b: Int) -> String { b == 0 ? "Master" : String(UnicodeScalar(UInt8(64 + b))) }

    /// /api/state: a superset of /companion.json.
    static func state(_ e: SwitcherEngine) -> [String: Any] {
        var d = CompanionState.dict(e)
        d["apiVersion"] = apiVersion
        d["programKey"] = e.programID?.uuidString ?? ""
        d["previewKey"] = e.previewID?.uuidString ?? ""
        // inputs: the companion fields plus key, title, loop and meters (dBFS)
        if var ins = d["inputs"] as? [[String: Any]] {
            for (k, i) in e.inputs.enumerated() where k < ins.count {
                let m = e.audioMixer.meter(for: i.id)
                ins[k]["key"] = i.id.uuidString
                ins[k]["title"] = i.name
                ins[k]["loop"] = i.looping
                ins[k]["meterL"] = dBFS(m.0)
                ins[k]["meterR"] = dBFS(m.1)
                ins[k]["signalLost"] = i.signalLost
                if let a = ARFollowEngine.shared.autoSearch[i.id] { ins[k]["arFollowAuto"] = a }   // 2.9.6
            }
            d["inputs"] = ins
        }
        d["transitions"] = e.transitionSlots.enumerated().map { k, t -> [String: Any] in
            ["number": k + 1, "effect": t.type.label, "duration": t.durationMs]
        }
        d["stingers"] = e.stingers.enumerated().map { k, s -> [String: Any] in
            ["number": k + 1, "input": e.number(ofID: s.inputID), "cutPointMs": s.cutPointMs]
        }
        d["stingerActive"] = e.stingerActive.map { $0 + 1 } ?? 0
        d["outputs"] = e.outputs.map { o -> [String: Any] in
            let failed = o.health == .failing     // 2.9.6: also between reconnect tries
            return ["name": o.config.name, "kind": o.config.kind.rawValue, "running": o.running,
                    "state": Int(o.state), "error": failed ? APIProcessor.publicText(o) : "", "output": o.config.bus,
                    "warning": o.config.streamAddressWarnings().first ?? ""]   // 3.0.0 (#124)
        }
        d["buses"] = e.busSettings.enumerated().map { b, s -> [String: Any] in
            ["bus": busName(b), "name": s.name, "volume": safeInt((CompanionState.fin(Double(s.volume)) * 100).rounded()),
             "muted": s.muted, "enabled": b == 0 || s.enabled]
        }
        let mm = e.audioMixer.busMeter(0)
        d["masterMeterL"] = dBFS(mm.0); d["masterMeterR"] = dBFS(mm.1)
        d["hyperdecks"] = HyperDeckEngine.shared.devices.map { h -> [String: Any] in
            ["number": h.number, "name": h.name, "enabled": h.enabled, "connection": "\(h.status)",
             "status": h.state.status, "timecode": h.state.timecode, "error": h.state.lastError,
             "input": e.number(ofID: h.linkedInput)]
        }
        d["videohubs"] = VideohubEngine.shared.devices.map { v -> [String: Any] in
            ["number": v.number, "name": v.name, "enabled": v.enabled, "connection": "\(v.status)"]
        }
        d["features"] = MainActor.assumeIsolated { FeatureCenter.shared.stateList() }     // 3.0.1 Turn On Features
        let matched = MainActor.assumeIsolated { Set(ColorMatchModel.shared.undo.keys) }
        d["colorMatched"] = e.inputs.enumerated().compactMap { k, i in matched.contains(i.id) ? k + 1 : nil }
        func since(_ k: OutputKind) -> Double {
            e.outputs.filter { $0.config.kind == k }.compactMap(\.liveSince).min().map { max(0, Date().timeIntervalSince($0)).rounded(.down) } ?? 0
        }
        d["recordingSeconds"] = since(.record)
        d["streamingSeconds"] = since(.stream)
        d["scriptsRunning"] = ScriptManager.shared.items.filter { ScriptManager.shared.running[$0.id] != nil }.map(\.name)
        d["mainHangs"] = HangWatchdog.counts()          // 2.9.6: UI hangs seen (live lag: /api/ping-bg, answered off main)
        return d
    }

    /// GET /api/info, TCP HELLO: what this HongMix offers, so a control module can adapt.
    static func info() -> [String: Any] {
        ["app": "HongMix", "version": AppInfo.version, "apiVersion": apiVersion,
         "vmixCompatible": true,
         "capabilities": ["functions", "xml", "xmltext", "tally", "acts", "companionJson", "state", "subscribeState",
                          "websocket", "info", "auth", "tokens"],
         "endpoints": ["state": "/api/state", "info": "/api/info", "websocket": "/api/ws", "functions": "/api/?Function=",
                       "xml": "/api", "companion": "/companion.json"],
         "push": ["maxHz": 15, "meterHz": 10]]
    }
}

/// Subscribers of the pushed state: TCP clients (SUBSCRIBE STATE) and WebSockets. Main thread.
final class StatePush {
    static let shared = StatePush()

    /// A subscriber: `send` takes one message (a whole JSON line).
    final class Sub {
        let id = UUID()
        let send: (_ full: Bool, _ json: String) -> Void
        var needsFull = true
        init(send: @escaping (Bool, String) -> Void) { self.send = send }
    }

    private var subs: [UUID: Sub] = [:]
    private var timer: Timer?
    weak var engine: SwitcherEngine?

    var count: Int { subs.count }

    func add(_ s: Sub, engine e: SwitcherEngine) {
        engine = e
        subs[s.id] = s
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
            resetBase = true
            APIState.watch(e)
        }
        quiet = 0
        tick()
    }

    func remove(_ id: UUID) {
        subs[id] = nil
        if subs.isEmpty { timer?.invalidate(); timer = nil; resetBase = true }   // nothing runs with no subscriber
    }

    private let work = DispatchQueue(label: "HongMix.statepush", qos: .utility)
    private var busy = false                                       // main: a tick is still on `work`
    private var quiet = 0, beat = 0                                // main: looks in a row without a change (#153)
    private var lastLook: CFTimeInterval = 0                       // main: when the state was last read

    /// Main: a cut, or a command came in: full rate at once. Never more than 15 reads a second for it (commands
    /// that change nothing, a MIDI fader at rest): right after a read, the timer takes the next one.
    func wake() {
        guard quiet > 0 else { return }
        quiet = 0
        if CACurrentMediaTime() - lastLook >= 1.0 / 15 { tick() }
    }
    private var resetBase = false                                  // main → work: the subscriber set emptied

    /// Main: the state is read here (engine objects are main-thread); flattening, the diff and JSON run on `work`
    /// (2.9.5: ~0.7 ms with 30 inputs, kept off the main thread). A tick still running skips this one.
    private func tick() {
        guard let e = engine, !subs.isEmpty, !busy else { return }
        beat &+= 1
        if quiet >= 30, beat % 3 != 0 { return }   // #153: nothing changed for 2 s: 5 looks a second until something does
        busy = true
        lastLook = CACurrentMediaTime()
        let doc = APIState.freshState(e)
        var full: [Sub] = [], patch: [Sub] = []
        for s in subs.values {
            if s.needsFull { s.needsFull = false; full.append(s) } else { patch.append(s) }
        }
        let reset = resetBase
        resetBase = false
        let box = UncheckedBox(value: doc)
        work.async { [weak self] in
            guard let self else { return }
            let changed = self.send(box.value, reset: reset, full: full, patch: patch)
            DispatchQueue.main.async { self.busy = false; self.quiet = changed ? 0 : self.quiet + 1 }
        }
    }

    // work queue only
    private var last: [String: Any] = [:]
    private var lastMeters: CFTimeInterval = 0

    /// Returns whether anything changed since the last look.
    private func send(_ doc: [String: Any], reset: Bool, full: [Sub], patch: [Sub]) -> Bool {
        if reset { last = [:] }
        var flat = StateDiff.flatten(doc)
        let now = CACurrentMediaTime()
        if now - lastMeters < 0.1 {   // meters at 10 Hz: keep the values last sent
            for k in flat.keys where StateDiff.isMeter(k) { flat[k] = last[k] ?? flat[k] }
        } else { lastMeters = now }
        let hadBase = !last.isEmpty
        let p = hadBase ? StateDiff.diff(last, flat) : [:]
        last = flat
        let fullLine = (!full.isEmpty || !hadBase) ? StateDiff.line(["state": doc]) : nil
        if let l = fullLine { for s in full { s.send(true, l) } }
        if !hadBase {
            if let l = fullLine { for s in patch { s.send(true, l) } }
        } else if !p.isEmpty, !patch.isEmpty, let l = StateDiff.line(["patch": p]) {
            for s in patch { s.send(false, l) }
        }
        return !hadBase || !p.isEmpty
    }
}

/// A value handed to another queue unchanged (JSON-like dictionaries of immutable Foundation values).
private struct UncheckedBox<T>: @unchecked Sendable { let value: T }

/// One state WebSocket (after the upgrade). Reads only control frames (ping, close); text from the client is ignored.
final class StateWebSocket {
    private let conn: NWConnection
    private let queue: DispatchQueue
    private var buffer = Data()
    private var sub: StatePush.Sub?
    private let closedLock = OSAllocatedUnfairLock(initialState: false)   // set once, from any thread
    private var closed: Bool { closedLock.withLock { $0 } }
    private let inFlight = OSAllocatedUnfairLock(initialState: 0)   // sends not yet taken by the network
    private static var open: [String] = []   // main: the device of each open socket

    private let peer: String

    init(_ conn: NWConnection, queue: DispatchQueue) {
        self.conn = conn; self.queue = queue
        peer = APIAccess.host(of: conn) ?? "?"
    }

    /// HTTP queue: answer the upgrade, then subscribe on main.
    func start(key: String, engine: SwitcherEngine) {
        let head = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "Sec-WebSocket-Accept: \(WebSocketFrame.acceptKey(key))\r\n\r\n"
        conn.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
        receive()
        DispatchQueue.main.async {
            guard StateWebSocket.open.count < 16, APIRules.liveAllowed(peer: self.peer, open: StateWebSocket.open) else {
                self.close(polite: false); return
            }
            StateWebSocket.open.append(self.peer)
            let s = StatePush.Sub { [weak self] _, json in self?.sendText(json) }
            self.sub = s
            StatePush.shared.add(s, engine: engine)
        }
    }

    private func sendText(_ s: String) {
        guard !closed else { return }
        // a client that stopped reading: close it rather than queue its messages without end (~4 s at 15 Hz)
        guard inFlight.withLock({ n in n += 1; return n }) <= 64 else { close(polite: false); return }
        conn.send(content: WebSocketFrame.text(s), completion: .contentProcessed { [weak self] err in
            self?.inFlight.withLock { $0 -= 1 }
            if err != nil { self?.close(polite: false) }
        })
    }

    private func receive() {
        // strong: the pending read is what keeps this object alive; it ends with the connection
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, err in
            if let data { self.buffer.append(data) }
            while true {
                let r = WebSocketFrame.decode(self.buffer)
                if r.tooBig { self.close(polite: false); return }
                guard let f = r.frame else { break }
                self.buffer.removeFirst(f.length)
                switch f.opcode {
                case 0x8: self.close(polite: true); return                                        // close
                case 0x9: self.conn.send(content: WebSocketFrame.encode(opcode: 0xA, f.payload), completion: .idempotent)   // ping → pong
                default: break
                }
            }
            if done || err != nil { self.close(polite: false); return }
            self.receive()
        }
    }

    /// polite: the client asked to close (it reads, so the close frame reaches it). Otherwise (stalled reader,
    /// error, too big) the connection is cancelled at once: a close frame queued behind unread data never completes.
    private func close(polite: Bool) {
        guard closedLock.withLock({ was in defer { was = true }; return !was }) else { return }
        if polite {
            conn.send(content: WebSocketFrame.encode(opcode: 0x8, Data()), completion: .contentProcessed { [conn] _ in conn.cancel() })
            queue.asyncAfter(deadline: .now() + 2) { [conn] in conn.cancel() }   // never left half-closed
        } else {
            conn.cancel()
        }
        DispatchQueue.main.async {
            if let s = self.sub {
                StatePush.shared.remove(s.id)
                if let i = StateWebSocket.open.firstIndex(of: self.peer) { StateWebSocket.open.remove(at: i) }
                self.sub = nil
            }
        }
    }
}
