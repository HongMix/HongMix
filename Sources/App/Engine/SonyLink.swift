import Foundation
import Combine

/// Sony Alpha / Cinema Line cameras over Sony's Camera Remote SDK (Sources/Core/mc_sony.cpp). The SDK blocks, so
/// every call runs on one serial queue; results are published on the main thread. Only in builds made with the
/// SDK on the Mac (`available`).
final class SonyLink: ObservableObject {
    static let shared = SonyLink()

    struct Prop: Equatable {
        var current: Int64
        var values: [Int64]
        var writable: Bool
    }
    struct Found: Identifiable, Equatable {
        let id: String, name: String, model: String, connection: String, ssh: Bool
    }
    enum Status: Equatable { case off, connecting, connected, failed(String) }

    @Published private(set) var available = false
    @Published private(set) var props: [UUID: [SonyParam: Prop]] = [:]
    @Published private(set) var status: [UUID: Status] = [:]
    @Published private(set) var found: [Found] = []
    @Published private(set) var searching = false

    /// Sony's licence asks this of every user, once, before the first connect: a camera controlled this way may lose
    /// its manufacturer warranty, and Sony's prohibited uses (weapons, military) are not allowed.
    static var consented: Bool {
        get { UserDefaults.standard.bool(forKey: "sonyConsent") }
        set { UserDefaults.standard.set(newValue, forKey: "sonyConsent") }
    }

    private let q = DispatchQueue(label: "hongmix.sony")
    private var handles: [UUID: Int32] = [:]   // queue only
    private var inFlight: Set<UUID> = []       // main only: one read at a time per camera

    private init() {
        q.async { let a = mc_sony_available() != 0; DispatchQueue.main.async { self.available = a } }
    }

    /// Cameras on the network and USB (takes a few seconds).
    func search() {
        guard !searching else { return }
        searching = true
        q.async {
            let f = Self.searchNow()
            DispatchQueue.main.async { self.found = f; self.searching = false }
        }
    }

    private static func searchNow() -> [Found] {
        var buf = [mc_sony_found](repeating: mc_sony_found(), count: 16)
        let n = Int(mc_sony_search(&buf, Int32(buf.count)))
        return buf.prefix(n).map {
            Found(id: str($0.id), name: str($0.name), model: str($0.model), connection: str($0.connection), ssh: $0.ssh != 0)
        }
    }

    /// The camera's SSH fingerprint, to show before the first connect (nil: none / not found).
    func fingerprint(_ cameraID: String, _ done: @escaping (String?) -> Void) {
        q.async {
            var buf = [CChar](repeating: 0, count: 256)
            let ok = mc_sony_fingerprint(cameraID, &buf, Int32(buf.count)) != 0
            let s = ok ? String(cString: buf) : nil
            DispatchQueue.main.async { done(s) }
        }
    }

    /// Connect the input's camera (config.sonyCamera). The password is used for this connect only.
    func connect(_ i: InputSource, password: String?) {
        guard let cam = i.config.sonyCamera else { return }
        let id = i.id, fp = i.config.sonyFingerprint
        status[id] = .connecting
        q.async {
            if let h = self.handles.removeValue(forKey: id) { mc_sony_disconnect(h) }
            var h = mc_sony_connect(cam, password, fp)
            if h < 0 { _ = Self.searchNow(); h = mc_sony_connect(cam, password, fp) }   // not in the last search: look again
            if h >= 0 { self.handles[id] = h }
            let s: Status = h >= 0 ? .connecting : .failed(L("카메라를 찾지 못했습니다 (전원, 네트워크, 카메라의 원격 설정 확인)"))
            DispatchQueue.main.async { self.status[id] = s }
        }
    }

    func disconnect(_ id: UUID) {
        status[id] = .off
        props[id] = nil
        q.async { if let h = self.handles.removeValue(forKey: id) { mc_sony_disconnect(h) } }
    }

    /// Read the camera's state and values (CCUEngine calls this on its own rhythm).
    func poll(_ id: UUID) {
        guard !inFlight.contains(id), status[id] == .connecting || status[id] == .connected else { return }
        inFlight.insert(id)
        q.async {
            var s: Status = .off
            var read: [SonyParam: Prop]?
            if let h = self.handles[id] {
                let st = mc_sony_state(h)
                if st == 1 {
                    s = .connected
                    var out = [mc_sony_prop](repeating: mc_sony_prop(), count: Int(MC_SONY_NPARAM))
                    if mc_sony_read(h, &out) != 0 {
                        var r: [SonyParam: Prop] = [:]
                        for p in SonyParam.allCases where out[Int(p.rawValue)].present != 0 {
                            let o = out[Int(p.rawValue)]
                            let vals = withUnsafeBytes(of: o.values) { Array($0.bindMemory(to: Int64.self).prefix(Int(o.count))) }
                            r[p] = Prop(current: o.current, values: vals, writable: o.writable != 0)
                        }
                        read = r
                    }
                } else if st == 0 {
                    s = .connecting
                } else {
                    s = .failed(Self.message(-Int(st)))
                    mc_sony_disconnect(h)
                    self.handles[id] = nil
                }
            }
            DispatchQueue.main.async {
                self.inFlight.remove(id)
                guard self.status[id] != .off else { return }   // disconnected meanwhile
                if self.status[id] != s { self.status[id] = s }
                if let read {
                    CCUEngine.shared.noteSonyRead(id, old: self.props[id], new: read)
                    if self.props[id] != read { self.props[id] = read }
                }
            }
        }
    }

    /// RCP drag: show a value now; CCUEngine's coalescer sends it (`set`) a moment later.
    func show(_ p: SonyParam, _ v: Int64, camera id: UUID) {
        if props[id]?[p] != nil, props[id]?[p]?.current != v { props[id]?[p]?.current = v }
    }

    /// Set a value from the camera's own list. Shown at once; the next read is the truth.
    func set(_ p: SonyParam, _ v: Int64, camera id: UUID) {
        guard !CCUEngine.shared.locked else { return }   // PANEL LOCKED
        props[id]?[p]?.current = v
        q.async { if let h = self.handles[id] { _ = mc_sony_set(h, p.rawValue, v) } }
    }

    func step(_ p: SonyParam, up: Bool, camera id: UUID) {
        guard let pr = props[id]?[p], let v = SonyParam.step(pr.values, from: pr.current, up: up) else { return }
        set(p, v, camera: id)
    }

    func toggleRecord(camera id: UUID) {
        guard !CCUEngine.shared.locked else { return }
        q.async { if let h = self.handles[id] { _ = mc_sony_record_toggle(h) } }
    }
    func awbPush(camera id: UUID) {
        guard !CCUEngine.shared.locked else { return }
        q.async { if let h = self.handles[id] { _ = mc_sony_awb_push(h) } }
    }

    private static func message(_ code: Int) -> String {
        switch code {
        case 0x8216: return L("카메라 비밀번호가 맞지 않습니다")
        case 0x8214, 0x8215: return L("SSH 연결 실패: 카메라의 접근 인증 설정을 확인하세요")
        case 0x8207: return L("카메라 연결이 끊어졌습니다")
        case 0x8208: return L("카메라 응답 없음 (시간 초과)")
        default: return Lf("카메라 오류 0x%@", String(code, radix: 16, uppercase: true))
        }
    }

    private static func str<T>(_ t: T) -> String {
        withUnsafeBytes(of: t) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
