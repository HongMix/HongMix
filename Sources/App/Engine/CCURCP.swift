import Foundation

/// 2.9.6 RCP panel on CCUEngine: one control model for VISCA and Sony, the coalesced send path (≈13 commands / s
/// at most while dragging), scene files, and the read-back log. Main thread. A control the camera doesn't
/// support is `supported == false` with a reason, and nothing is ever sent for it.
struct RCPControl {
    var supported: Bool
    var reason: String = ""
    var current: Int64?
    /// Values the camera accepts, low → high (iris: closed → open).
    var values: [Int64] = []
    var label: (Int64) -> String = { "\($0)" }
    var quick: [Int64] = []

    var display: String { current.map(label) ?? "—" }

    static func off(_ reason: String) -> RCPControl { RCPControl(supported: false, reason: reason) }
}

extension CCUEngine {
    enum RCPProtocol { case visca, sony, none }

    func rcpProtocol(_ i: InputSource) -> RCPProtocol {
        if isSony(i) { return .sony }
        if controllable(i) { return .visca }
        return .none
    }

    private func notSupported(_ i: InputSource) -> String {
        switch rcpProtocol(i) {
        case .visca: return L("이 카메라(VISCA)는 지원하지 않습니다")
        case .sony: return L("Sony Camera Remote SDK 연결에는 아직 없는 조작입니다")
        case .none: return L("이 입력에는 카메라 제어가 설정되지 않았습니다 (입력 ⚙ › PTZ 또는 카메라 종류)")
        }
    }

    private var notYetRead: String { L("카메라가 아직 이 값을 알려 주지 않았습니다 (지원하지 않을 수 있습니다)") }

    // MARK: the model

    func control(_ k: RCPKind, _ i: InputSource, fifty: Bool) -> RCPControl {
        switch rcpProtocol(i) {
        case .visca: return viscaControl(k, i, fifty: fifty)
        case .sony: return sonyControl(k, i)
        case .none: return .off(notSupported(i))
        }
    }

    private func viscaControl(_ k: RCPKind, _ i: InputSource, fifty: Bool) -> RCPControl {
        let s = states[i.id] ?? CCUState()
        func value(_ p: CCUParam, prefer: [String] = []) -> RCPControl {
            guard let v = s.values[p] else { return .off(notYetRead) }
            let codes = CCUScale.codes(p).map(Int64.init)
            let label: (Int64) -> String = { CCUScale.label(p, Int($0), fifty: fifty) }
            return RCPControl(supported: true, current: Int64(v), values: codes, label: label,
                              quick: RCPQuick.pick(codes, label: label, prefer: prefer))
        }
        switch k {
        case .exposure:
            guard let m = s.exposure else { return .off(notYetRead) }
            return RCPControl(supported: true, current: Int64(m.rawValue),
                              values: [CCUExposureMode.auto, .manual, .irisPriority, .shutterPriority].map { Int64($0.rawValue) },
                              label: { Self.viscaModeName(UInt8(truncatingIfNeeded: $0)) })
        case .iris: return value(.iris)
        case .gain: return value(.gain, prefer: ["0 dB", "+6 dB", "+12 dB", "+18 dB", "+24 dB"])
        case .shutter:
            return value(.shutter, prefer: fifty ? ["1/25", "1/50", "1/100", "1/120", "1/250", "1/500"]
                                                 : ["1/30", "1/60", "1/100", "1/125", "1/250", "1/500"])
        case .wb:
            guard let m = s.whiteBalance else { return .off(notYetRead) }
            let vals = [CCUWhiteBalance.auto, .indoor, .outdoor, .onePush, .manual].map { Int64($0.rawValue) }
            return RCPControl(supported: true, current: Int64(m.rawValue), values: vals,
                              label: { Self.viscaWBName(UInt8(truncatingIfNeeded: $0)) }, quick: vals)
        case .whiteR: return value(.redGain)
        case .whiteB: return value(.blueGain)
        case .masterBlack, .nd, .whiteG, .blackR, .blackG, .blackB: return .off(notSupported(i))
        }
    }

    private func sonyControl(_ k: RCPKind, _ i: InputSource) -> RCPControl {
        guard let props = SonyLink.shared.props[i.id] else {
            return .off(L("Sony 카메라가 연결되지 않았습니다"))
        }
        func prop(_ p: SonyParam, order: ([Int64]) -> [Int64] = { $0 }, prefer: [String] = []) -> RCPControl {
            guard let pr = props[p] else { return .off(notYetRead) }
            let vals = order(pr.values)
            let label: (Int64) -> String = { p.label($0) }
            guard pr.writable, !vals.isEmpty else {
                var c = RCPControl.off(L("카메라 본체(다이얼·모드)에서 정해져 있어 여기서 바꿀 수 없습니다"))
                c.current = pr.current; c.label = label
                return c
            }
            return RCPControl(supported: true, current: pr.current, values: vals, label: label,
                              quick: RCPQuick.pick(vals, label: label, prefer: prefer))
        }
        switch k {
        case .exposure: return prop(.exposureMode)
        case .iris: return prop(.iris, order: RCPQuick.sonyIrisOrder)
        case .gain: return prop(.iso, prefer: ["ISO AUTO", "ISO 100", "ISO 400", "ISO 800", "ISO 1600", "ISO 3200"])
        case .shutter: return prop(.shutter, order: RCPQuick.sonyShutterOrder,
                                   prefer: ["1/25", "1/30", "1/50", "1/60", "1/100", "1/120", "1/250", "1/500"])
        case .wb: return prop(.whiteBalance, prefer: ["AWB", "Daylight", "Tungsten", "Cloudy", "Shade", "K"])
        case .masterBlack, .nd, .whiteR, .whiteG, .whiteB, .blackR, .blackG, .blackB: return .off(notSupported(i))
        }
    }

    static func viscaModeName(_ m: UInt8) -> String {
        switch CCUExposureMode(rawValue: m) {
        case .auto?: return L("자동")
        case .manual?: return L("수동")
        case .irisPriority?: return L("조리개 우선")
        case .shutterPriority?: return L("셔터 우선")
        case .bright?: return "BRIGHT"
        case nil: return "\(m)"
        }
    }

    static func viscaWBName(_ m: UInt8) -> String {
        switch CCUWhiteBalance(rawValue: m) {
        case .auto?: return "AWB"
        case .indoor?: return "3200K"
        case .outdoor?: return "5600K"
        case .onePush?: return "1-PUSH"
        case .manual?: return "MANUAL"
        case nil: return "\(m)"
        }
    }

    // MARK: exposure modes as RCP keys (자동 / 수동 / 조리개 우선 / 셔터 우선)

    enum RCPMode: CaseIterable { case auto, manual, irisPriority, shutterPriority }

    /// The camera's value for an RCP mode key; nil = this camera has no such mode (the key is greyed).
    func modeValue(_ m: RCPMode, _ i: InputSource) -> Int64? {
        let c = control(.exposure, i, fifty: true)
        guard c.supported else { return nil }
        switch rcpProtocol(i) {
        case .visca:
            switch m {
            case .auto: return Int64(CCUExposureMode.auto.rawValue)
            case .manual: return Int64(CCUExposureMode.manual.rawValue)
            case .irisPriority: return Int64(CCUExposureMode.irisPriority.rawValue)
            case .shutterPriority: return Int64(CCUExposureMode.shutterPriority.rawValue)
            }
        case .sony:
            let want: [String]
            switch m {
            case .auto: want = ["AUTO", "P"]
            case .manual: want = ["M"]
            case .irisPriority: want = ["A"]
            case .shutterPriority: want = ["S"]
            }
            for w in want { if let v = c.values.first(where: { SonyParam.exposureMode.label($0) == w }) { return v } }
            return nil
        case .none: return nil
        }
    }

    /// The iris is automatic now (auto exposure or shutter priority).
    func irisIsAuto(_ i: InputSource) -> Bool {
        let c = control(.exposure, i, fifty: true)
        guard let v = c.current else { return false }
        switch rcpProtocol(i) {
        case .visca: return v == Int64(CCUExposureMode.auto.rawValue) || v == Int64(CCUExposureMode.shutterPriority.rawValue)
        case .sony: return ["AUTO", "P", "S"].contains(SonyParam.exposureMode.label(v))
        case .none: return false
        }
    }

    // MARK: sending (coalesced)

    /// Show `v` at once and send it through the camera's coalescer. Ignored while the panel is locked or when the
    /// camera doesn't support the control / value.
    func change(_ k: RCPKind, to v: Int64, camera i: InputSource) {
        guard !locked else { return }
        let c = control(k, i, fifty: fifty(i))
        guard c.supported, c.values.contains(v) else { return }
        if k == .iris, irisLocked.contains(i.id) { return }
        operatorAt[i.id] = Date()
        // shown now (a drag follows the hand); the camera gets it from the coalescer
        switch rcpProtocol(i) {
        case .visca:
            if let p = Self.viscaParam(k) { states[i.id, default: CCUState()].values[p] = Int(v) }
            else if k == .exposure { states[i.id, default: CCUState()].exposure = CCUExposureMode(rawValue: UInt8(v)) }
            else if k == .wb { states[i.id, default: CCUState()].whiteBalance = CCUWhiteBalance(rawValue: UInt8(v)) }
        case .sony:
            if let p = Self.sonyParam(k) { SonyLink.shared.show(p, v, camera: i.id) }
        case .none: return
        }
        coalescers[i.id, default: CCUCoalescer()].push(k, v)
        flush(i.id)
    }

    /// The wall panel's faders / knobs (VISCA): the same coalesced path.
    func setCoalesced(_ p: CCUParam, _ v: Int, camera id: UUID) {
        guard let i = engineRef?.input(withID: id) else { return }
        let k: RCPKind
        switch p {
        case .iris: k = .iris
        case .gain: k = .gain
        case .shutter: k = .shutter
        case .redGain: k = .whiteR
        case .blueGain: k = .whiteB
        }
        change(k, to: Int64(v), camera: i)
    }

    /// One step along the camera's own list (◀ ▶).
    func stepRCP(_ k: RCPKind, up: Bool, camera i: InputSource) {
        let c = control(k, i, fifty: fifty(i))
        guard c.supported, let cur = c.current else { return }
        let v: Int64?
        if let n = c.values.firstIndex(of: cur) {
            v = c.values[max(0, min(c.values.count - 1, n + (up ? 1 : -1)))]
        } else {
            v = up ? c.values.first { $0 > cur } ?? c.values.last : c.values.last { $0 < cur } ?? c.values.first
        }
        if let v, v != cur { change(k, to: v, camera: i) }
    }

    private func flush(_ id: UUID) {
        guard !flushScheduled.contains(id) else { return }
        let now = CFAbsoluteTimeGetCurrent()
        guard var co = coalescers[id] else { return }
        if let (k, v) = co.next(now: now) {
            coalescers[id] = co
            sendNow(k, v, camera: id)
        }
        guard let wait = coalescers[id]?.wait(now: now) else { return }
        flushScheduled.insert(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.005, wait)) { [weak self] in
            self?.flushScheduled.remove(id)
            self?.flush(id)
        }
    }

    private func sendNow(_ k: RCPKind, _ v: Int64, camera id: UUID) {
        guard let e = engineRef, let i = e.input(withID: id) else { return }
        switch rcpProtocol(i) {
        case .visca:
            if let p = Self.viscaParam(k) { set(p, Int(v), camera: id) }
            else if k == .exposure, let m = CCUExposureMode(rawValue: UInt8(v)) { setExposure(m, camera: id) }
            else if k == .wb, let m = CCUWhiteBalance(rawValue: UInt8(v)) { setWhiteBalance(m, camera: id) }
        case .sony:
            if let p = Self.sonyParam(k) { SonyLink.shared.set(p, v, camera: id) }
        case .none: break
        }
    }

    static func viscaParam(_ k: RCPKind) -> CCUParam? {
        switch k {
        case .iris: return .iris
        case .gain: return .gain
        case .shutter: return .shutter
        case .whiteR: return .redGain
        case .whiteB: return .blueGain
        default: return nil
        }
    }

    static func sonyParam(_ k: RCPKind) -> SonyParam? {
        switch k {
        case .exposure: return .exposureMode
        case .iris: return .iris
        case .gain: return .iso
        case .shutter: return .shutter
        case .wb: return .whiteBalance
        default: return nil
        }
    }

    func fifty(_ i: InputSource) -> Bool { engineRef.map { fifty($0) } ?? true }

    // MARK: buttons

    /// AWB one-push (VISCA one-push trigger / Sony AWB button).
    func awbPush(_ i: InputSource) {
        guard !locked else { return }
        switch rcpProtocol(i) {
        case .visca where control(.wb, i, fifty: true).supported: onePushWB(camera: i.id)
        case .sony: operatorAt[i.id] = Date(); SonyLink.shared.awbPush(camera: i.id)
        default: break
        }
    }

    func canAWB(_ i: InputSource) -> Bool {
        switch rcpProtocol(i) {
        case .visca: return control(.wb, i, fifty: true).supported
        case .sony: return SonyLink.shared.status[i.id] == .connected
        case .none: return false
        }
    }

    /// AUTO IRIS: on = automatic exposure, off = manual (the values stay).
    func toggleAutoIris(_ i: InputSource) {
        guard !irisLocked.contains(i.id) else { return }
        let target: RCPMode = irisIsAuto(i) ? .manual : .auto
        if let v = modeValue(target, i) { change(.exposure, to: v, camera: i) }
    }

    func call(_ id: UUID) {
        calling = (id, Date().addingTimeInterval(3))
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.05) { [weak self] in
            if let c = self?.calling, c.id == id, c.until <= Date() { self?.calling = nil }
        }
    }

    /// Read everything again now.
    func reread(_ i: InputSource) {
        pollNow(i.id)
        if isSony(i) { SonyLink.shared.poll(i.id) }
    }

    // MARK: read-back

    func noteRead(_ id: UUID, _ q: CCUInquiry, old: CCUState, new: CCUState) {
        let now = Date()
        let group: String
        switch q {
        case .exposure, .value(.iris), .value(.gain), .value(.shutter): group = "exp"
        case .whiteBalance, .value(.redGain), .value(.blueGain): group = "wb"
        }
        readAt[id, default: [:]][group] = now
        guard now.timeIntervalSince(operatorAt[id] ?? .distantPast) > 4 else { return }   // our own change arriving
        let f = engineRef.map { fifty($0) } ?? true
        var text: String?
        switch q {
        case .value(let p):
            if let a = old.values[p], let b = new.values[p], a != b {
                text = "\(Self.paramName(p)) \(CCUScale.label(p, a, fifty: f)) → \(CCUScale.label(p, b, fifty: f))"
            }
        case .exposure:
            if let a = old.exposure, let b = new.exposure, a != b {
                text = "\(L("노출 모드")) \(Self.viscaModeName(a.rawValue)) → \(Self.viscaModeName(b.rawValue))"
            }
        case .whiteBalance:
            if let a = old.whiteBalance, let b = new.whiteBalance, a != b {
                text = "WB \(Self.viscaWBName(a.rawValue)) → \(Self.viscaWBName(b.rawValue))"
            }
        }
        if let text { logBody(id, text, now) }
    }

    func noteSonyRead(_ id: UUID, old: [SonyParam: SonyLink.Prop]?, new: [SonyParam: SonyLink.Prop]) {
        let now = Date()
        readAt[id, default: [:]]["exp"] = now
        readAt[id, default: [:]]["wb"] = now
        guard let old, now.timeIntervalSince(operatorAt[id] ?? .distantPast) > 4 else { return }
        for p in [SonyParam.exposureMode, .iris, .iso, .shutter, .whiteBalance] {
            if let a = old[p]?.current, let b = new[p]?.current, a != b { logBody(id, "\(p.label(a)) → \(p.label(b))", now) }
        }
    }

    private func logBody(_ id: UUID, _ text: String, _ at: Date) {
        bodyChanges[id] = Array(([(at, text)] + (bodyChanges[id] ?? [])).prefix(4))
    }

    static func paramName(_ p: CCUParam) -> String {
        switch p {
        case .iris: return "IRIS"
        case .gain: return "GAIN"
        case .shutter: return "SHUTTER"
        case .redGain: return "R GAIN"
        case .blueGain: return "B GAIN"
        }
    }

    // MARK: scene files

    private static var scenesURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HongMix").appendingPathComponent("ccu-scenes.json")
    }

    /// Read once, off the main thread.
    func loadScenes() {
        guard !scenesLoaded else { return }
        scenesLoaded = true
        let url = Self.scenesURL
        DispatchQueue.global(qos: .utility).async {
            guard let d = try? Data(contentsOf: url), let b = try? JSONDecoder().decode(CCUSceneBook.self, from: d) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // a scene stored before the file arrived wins
                var merged = b
                for (cam, list) in self.scenes.cameras { for (n, s) in list { merged.cameras[cam, default: [:]][n] = s } }
                self.scenes = merged
            }
        }
    }

    /// STORE: the values this camera has now that a scene can hold (only what it accepts).
    func storeScene(_ n: Int, _ i: InputSource) {
        guard !locked else { return }
        var vals: [String: Int64] = [:]
        for k in RCPKind.allCases where k.inScene {
            let c = control(k, i, fifty: fifty(i))
            if c.supported, let v = c.current, c.values.contains(v) { vals[k.rawValue] = v }
        }
        guard !vals.isEmpty else { return }
        scenes.store(n, camera: i.id, CCUScene(savedAt: Date(), values: vals))
        let book = scenes, url = Self.scenesURL
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let d = try? JSONEncoder().encode(book) { try? d.write(to: url, options: .atomic) }
        }
    }

    /// Recall: each stored value the camera still accepts goes through the coalescer (modes first).
    func recallScene(_ n: Int, _ i: InputSource) {
        guard !locked, let s = scenes.scene(n, camera: i.id) else { return }
        for (k, v) in s.recallOrder { change(k, to: v, camera: i) }
    }
}
