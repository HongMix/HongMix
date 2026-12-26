import Foundation

/// 2.9.6 CCU v7 API (HTTP /api/?Function=CCU…, TCP, Companion): every panel control, and the "ccu" block of
/// /api/state and /companion.json. Values are the numbers the panel shows (F2.8 → 2.8, +6 dB → 6, 1/50 → 50,
/// 5600K → 5600, paint −100…100). Main thread. Nothing reaches a camera while the panel is locked.
extension CCUEngine {
    /// API names of the value controls.
    static let apiControls: [String: RCPKind] = [
        "iris": .iris, "gain": .gain, "shutter": .shutter, "nd": .nd, "wb": .kelvin, "kelvin": .kelvin, "tint": .tint,
        "masterblack": .masterBlack, "whiter": .whiteR, "whiteg": .whiteG, "whiteb": .whiteB,
        "gammar": .gammaR, "gammag": .gammaG, "gammab": .gammaB, "blackr": .blackR, "blackg": .blackG, "blackb": .blackB,
        "saturation": .saturation, "sat": .saturation, "contrast": .contrast, "hue": .hue,
        "detail": .detail, "knee": .knee, "bars": .bars, "autoiris": .autoIris,
    ]
    static let apiControlList = "iris|gain|shutter|nd|wb|tint|masterblack|whiter|whiteg|whiteb|gammar|gammag|gammab|blackr|blackg|blackb|saturation|contrast|hue|detail|knee|bars|autoiris"

    /// The camera an API call means: its Input, else the panel's selected camera.
    private func apiCamera(_ input: InputSource?, _ e: SwitcherEngine) -> InputSource? {
        input ?? selected.flatMap { e.input(withID: $0) } ?? cameras(e).first
    }

    func api(_ fn: String, value: String, input: InputSource?, engine e: SwitcherEngine) -> String? {
        attach(engine: e)
        PTZManager.shared.attach(engine: e)
        let v = value.trimmingCharacters(in: .whitespaces)
        let parts = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        func onOff(_ cur: Bool) -> Bool? {
            switch parts.last ?? "" {
            case "on", "true", "1": return true
            case "off", "false", "0": return false
            case "", "toggle": return !cur
            default: return nil
            }
        }
        if fn == "ccupanelactive" {   // Value=on|off|toggle (on = controls work, off = locked)
            guard let on = onOff(!locked) else { return "Value=on|off|toggle" }
            locked = !on
            return nil
        }
        if fn == "ccucoarse" {
            guard let on = onOff(coarse) else { return "Value=on|off|toggle" }
            coarse = on
            return nil
        }
        guard let i = apiCamera(input, e) else { return "No camera" }
        let f = fifty(e)
        switch fn {
        case "ccuselect":
            guard input != nil else { return "Input=camera" }
            select(i.id)
        case "ccuset":   // Value=control,number
            guard parts.count == 2, let k = Self.apiControls[parts[0]] else { return "Value=\(Self.apiControlList),number" }
            let c = control(k, i, fifty: f)
            guard c.supported else { return "Not supported: \(c.reason)" }
            guard !locked else { return "Panel locked" }
            let target: Int64?
            if c.values == CCUNet.onOff { target = onOff(c.current == 1).map { $0 ? 1 : 0 } }
            else { target = apiDouble(parts[1]).flatMap { CCUNet.nearest($0, in: c.values, label: c.label) } }
            guard let t = target else { return "Value=control,number" }
            change(k, to: t, camera: i)
        case "ccustep":  // Value=control,up|down[,steps]
            guard parts.count >= 2, let k = Self.apiControls[parts[0]], ["up", "down", "+", "-"].contains(parts[1]) else {
                return "Value=\(Self.apiControlList),up|down[,steps]"
            }
            let c = control(k, i, fifty: f)
            guard c.supported else { return "Not supported: \(c.reason)" }
            guard !locked else { return "Panel locked" }
            let n = parts.count > 2 ? max(1, min(50, apiInt(parts[2]) ?? 1)) : (coarse ? 4 : 1)
            stepRCP(k, up: parts[1] == "up" || parts[1] == "+", camera: i, steps: n)
        case "ccuawb", "ccuabb", "ccuaf", "ccucall":
            let a: CCUAction = fn == "ccuawb" ? .awb : fn == "ccuabb" ? .abb : fn == "ccuaf" ? .af : .call
            guard canPress(a, i) else { return "Not supported: \(pressReason(a, i))" }
            guard !locked || a == .call else { return "Panel locked" }
            press(a, i)
        case "ccubars", "ccudetail", "ccuknee":
            let k: RCPKind = fn == "ccubars" ? .bars : fn == "ccudetail" ? .detail : .knee
            let c = control(k, i, fifty: f)
            guard c.supported else { return "Not supported: \(c.reason)" }
            guard let on = onOff(c.current == 1) else { return "Value=on|off|toggle" }
            guard !locked else { return "Panel locked" }
            change(k, to: on ? 1 : 0, camera: i)
        case "ccuautoiris":
            guard canAutoIris(i) else { return "Not supported" }
            guard let on = onOff(irisIsAuto(i)) else { return "Value=on|off|toggle" }
            guard !locked else { return "Panel locked" }
            setAutoIris(on, i)
        case "ccuscene":  // Value=recall|store,1–6
            guard parts.count == 2, let n = apiInt(parts[1]), (1...6).contains(n), ["recall", "store"].contains(parts[0]) else {
                return "Value=recall|store,1–6"
            }
            guard !locked else { return "Panel locked" }
            if parts[0] == "store" { storeScene(n, i) } else { recallScene(n, i) }
        case "ccusetcamera":  // Value=protocol,host[,port[,camera id / VISCA address]]
            let raw = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let b = raw.first.flatMap({ s in CameraBrand.allCases.first { $0.rawValue.caseInsensitiveCompare(s) == .orderedSame } }) else {
                return "Value=" + CameraBrand.allCases.map(\.rawValue).joined(separator: "|") + ",host[,port[,id]]"
            }
            setConnection(i, brand: b, host: raw.count > 1 ? raw[1] : "", port: raw.count > 2 ? apiInt(raw[2]) : nil,
                          id: raw.count > 3 ? apiInt(raw[3]) : nil)
        default:
            return "Unknown CCU function"
        }
        return nil
    }

    /// The connection sheet / CCUSetCamera: protocol and address. VISCA protocols use the input's PTZ link.
    func setConnection(_ i: InputSource, brand b: CameraBrand, host: String, port: Int?, id: Int?) {
        i.config.cameraBrand = b
        CCUNetLink.shared.forget(i.id)     // an ATEM link keeps retrying until it is closed
        let h = host.trimmingCharacters(in: .whitespaces)
        if b.usesVISCA {
            let c = PTZManager.shared.controller(for: i)
            var cfg = i.config.ptz ?? c.config
            if cfg.transport == .ndi { cfg.transport = .viscaIP }
            cfg.host = h
            cfg.port = port ?? (i.config.ptz == nil ? cfg.transport.defaultPort : cfg.port)
            if let id { cfg.address = max(1, min(7, id)) }
            i.config.ptz = cfg
            c.config = cfg
            c.reconnect()
        } else if b.usesNet {
            var c = i.config.ccu ?? CCUConnection()
            c.host = h
            c.port = port ?? b.defaultPort
            if let id { c.cameraID = max(1, min(99, id)) }
            i.config.ccu = c
            net[i.id] = CCUNetState()
        }
        objectWillChange.send()
    }

    // MARK: state

    /// "ccu" in /api/state and /companion.json: the selected camera and every CAM key's values as the panel shows them.
    func state(_ e: SwitcherEngine, _ d: inout [String: Any]) {
        let f = fifty(e)
        let cams = cameras(e)
        func camDict(_ n: Int, _ i: InputSource) -> [String: Any] {
            var vals: [String: String] = [:], nums: [String: Double] = [:], supported: [String] = []
            for (name, k) in Self.apiControls where name != "kelvin" && name != "sat" {
                let c = control(k, i, fifty: f)
                guard c.supported else { continue }
                supported.append(name)
                if let cur = c.current {
                    vals[name] = c.label(cur)
                    nums[name] = CCUNet.number(c.label(cur)) ?? Double(cur)
                }
            }
            let b = brand(i)
            return ["cam": n + 1, "input": e.number(ofID: i.id), "name": i.name, "protocol": b.rawValue,
                    "type": Self.brandTag(b), "ip": address(i), "experimental": b.experimental,
                    "controlled": rcpProtocol(i) != .none, "tally": ["", "program", "preview"][e.tally(of: i)],
                    "autoIris": irisIsAuto(i), "calling": calling?.id == i.id, "selected": selected == i.id,
                    "values": vals, "numbers": nums, "supported": supported.sorted(),
                    "awb": canPress(.awb, i), "abb": canPress(.abb, i), "af": canPress(.af, i)]
        }
        let sel = selected.flatMap { s in cams.firstIndex { $0.id == s } }
        d["ccu"] = ["panelActive": !locked, "coarse": coarse, "selected": sel.map { $0 + 1 } ?? 0,
                    "selectedInput": sel.map { e.number(ofID: cams[$0].id) } ?? 0,
                    "cameras": cams.prefix(16).enumerated().map { camDict($0.offset, $0.element) }] as [String: Any]
    }
}
