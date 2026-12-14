import SwiftUI
import AppKit

/// 2.9.6 CCU · RCP view (approved mockup `mockup-296/ccu-rcp.png`): one camera at a time, laid out like a Sony
/// RCP — camera keys 1–9 in tally colours, the picture with mini scopes, scene files and read-back on the left,
/// IRIS / M.BLACK in the middle, gain · shutter · ND · WB and paint on the right. Controls the camera doesn't
/// support are greyed with the reason in the tooltip; nothing is sent for them. Value changes go through
/// CCUEngine's coalescer (≈13 commands / s). Pictures and scopes run only while the window can be seen.
struct CCURCPView: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var ccu = CCUEngine.shared
    @ObservedObject private var sony = SonyLink.shared
    let windowShown: Bool
    let selectCamera: (Int) -> Void
    let showWall: () -> Void
    let showCorrection: () -> Void
    @ViewState private var storeArmed = false

    static let orange = Color(red: 1.0, green: 0.55, blue: 0.12)
    static let lcd = Color(red: 1.0, green: 0.62, blue: 0.18)

    private var cams: [InputSource] { ccu.cameras(engine) }
    private var cam: InputSource? { ccu.selected.flatMap { engine.input(withID: $0) } }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if let c = cam, engine.programID == c.id { onAirBar(c) }
            if let c = cam {
                // RCPLayout: three columns when wide; narrower windows shrink the picture first, then put the
                // right column under the others. Everything scrolls instead of clipping.
                GeometryReader { g in
                    let plan = RCPLayout.plan(width: Double(g.size.width))
                    ScrollView([.vertical, .horizontal]) {
                        panels(c, plan)
                            .padding(RCPLayout.pad)
                            .frame(minWidth: g.size.width, minHeight: g.size.height, alignment: .topLeading)
                    }
                }
                .disabled(ccu.locked)
            } else {
                Text(L("카메라 입력이 없습니다. 카메라·NDI·DeckLink·스트림 입력이나 PTZ를 설정한 입력이 여기 나옵니다."))
                    .foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            bottomBar
        }
        .background(Color(white: 0.06))
    }

    @ViewBuilder private func panels(_ c: InputSource, _ plan: RCPLayout) -> some View {
        let gap = CGFloat(RCPLayout.gap), left = CGFloat(plan.left), right = CGFloat(plan.right)
        let pic = CGFloat(plan.picture)
        switch plan.mode {
        case .threeColumns:
            HStack(alignment: .top, spacing: gap) {
                leftColumn(c, picture: pic).frame(width: left)
                irisPanel(c).frame(width: CGFloat(RCPLayout.iris))
                rightColumn(c).frame(width: right)
            }
        case .twoRows:
            VStack(alignment: .leading, spacing: gap) {
                HStack(alignment: .top, spacing: gap) {
                    leftColumn(c, picture: pic).frame(width: left)
                    irisPanel(c).frame(width: CGFloat(RCPLayout.iris))
                }
                rightColumn(c).frame(width: right)
            }
        case .oneColumn:
            VStack(alignment: .leading, spacing: gap) {
                leftColumn(c, picture: pic).frame(width: left)
                irisPanel(c).frame(width: CGFloat(RCPLayout.iris))
                rightColumn(c).frame(width: right)
            }
        }
    }

    private func rightColumn(_ c: InputSource) -> some View {
        VStack(spacing: CGFloat(RCPLayout.gap)) {
            exposurePanel(c)
            paintPanel(c)
        }
    }

    // MARK: top: CAM SEL · status · PANEL ACTIVE

    private var topBar: some View {
        HStack(spacing: 8) {
            Text("CAM\nSEL").font(.system(size: 10, weight: .heavy)).foregroundColor(.secondary).frame(width: 34)
            ForEach(0..<9, id: \.self) { n in camKey(n) }
            Spacer(minLength: 12)
            if let c = cam {
                TimelineView(.periodic(from: .now, by: 1)) { _ in statusText(c) }
            }
            Button(action: showWall) {
                Label(L("전체"), systemImage: "square.grid.3x3").font(.system(size: 12, weight: .bold)).frame(height: 30)
            }
            .help(L("카메라 벽: 여러 카메라를 한 화면에"))
            lockKey
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color(white: 0.09))
    }

    @ViewBuilder private func camKey(_ n: Int) -> some View {
        if n < cams.count {
            let c = cams[n]
            let pgm = engine.programID == c.id, pvw = engine.previewID == c.id, sel = ccu.selected == c.id
            let proto = ccu.rcpProtocol(c)
            let calling = ccu.calling?.id == c.id
            let face = { (blink: Bool) in
                VStack(spacing: 1) {
                    Text(pgm ? "PGM" : pvw ? "PVW" : Self.protoTag(proto))
                        .font(.system(size: 8, weight: .heavy)).lineLimit(1)
                    Text("\(n + 1)").font(.system(size: 18, weight: .heavy, design: .rounded))
                }
                .foregroundColor(.white)
                .frame(width: 54, height: 42)
                .background(RoundedRectangle(cornerRadius: 5).fill(blink ? Self.orange : pgm ? Theme.program : pvw ? Theme.preview : Color(white: 0.17)))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(sel ? Self.orange : Color.white.opacity(0.1), lineWidth: sel ? 3 : 1))
                .overlay(alignment: .topTrailing) {
                    if noAnswer(c) { Circle().fill(Self.orange).frame(width: 7, height: 7).padding(5) }
                }
            }
            Button { selectCamera(n) } label: {
                if calling {   // only the called key ticks (3 s)
                    TimelineView(.periodic(from: .now, by: 0.35)) { t in face(Int(t.date.timeIntervalSinceReferenceDate / 0.35) % 2 == 0) }
                } else {
                    face(false)
                }
            }
            .buttonStyle(.plain)
            .opacity(proto == .none ? 0.45 : 1)
            .help("\(n + 1). \(c.name)" + (proto == .none ? " — " + L("카메라 제어 없음") : ""))
        } else {
            Text("\(n + 1)").font(.system(size: 18, weight: .heavy, design: .rounded)).foregroundColor(Color(white: 0.3))
                .frame(width: 54, height: 42)
                .background(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.06)))
        }
    }

    static func protoTag(_ p: CCUEngine.RCPProtocol) -> String {
        switch p { case .visca: return "VISCA"; case .sony: return "SONY"; case .none: return "—" }
    }

    /// The camera was asked but hasn't answered for a while (orange dot).
    private func noAnswer(_ c: InputSource) -> Bool {
        switch ccu.rcpProtocol(c) {
        case .visca: return PTZManager.shared.controller(for: c).cameraError != nil
        case .sony: if case .failed? = sony.status[c.id] { return true }; return false
        case .none: return false
        }
    }

    private func statusText(_ c: InputSource) -> some View {
        let proto = ccu.rcpProtocol(c)
        let last = ccu.readAt[c.id]?.values.max()
        let linked: Bool = proto == .sony ? sony.status[c.id] == .connected
                                          : proto == .visca && PTZManager.shared.controller(for: c).isConnected
        return VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 5) {
                Circle().fill(proto == .none ? Color.gray : linked ? Color.green : Self.orange).frame(width: 7, height: 7)
                Text(connectionLine(c)).lineLimit(1).truncationMode(.middle)
            }
            .font(.system(size: 11, weight: .semibold))
            Text(last.map { Lf("값 읽기 켜짐 · 마지막 응답 %@초 전", String(format: "%.1f", Date().timeIntervalSince($0))) }
                 ?? (proto == .none ? L("카메라 제어 없음") : L("값을 읽는 중…")))
                .font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
        }
        .frame(maxWidth: 420, alignment: .trailing)
        .help(connectionLine(c))
    }

    private func connectionLine(_ c: InputSource) -> String {
        switch ccu.rcpProtocol(c) {
        case .visca:
            guard let p = c.config.ptz else { return "VISCA" }
            return "VISCA · \(p.transport.label) · \(Self.maskedHost(p.host)) · " + Lf("주소 %@", String(p.address))
        case .sony: return "Sony Camera Remote SDK · " + Self.maskedHost(c.config.sonyCamera ?? "")
        case .none: return CCUWindow.brandName(ccu.brand(c))
        }
    }

    /// "192.168.x.x": an address is never shown in full (screenshots, streams).
    static func maskedHost(_ h: String) -> String {
        let parts = h.split(separator: ".")
        if parts.count == 4, parts.allSatisfy({ Int($0) != nil }) { return "\(parts[0]).\(parts[1]).x.x" }
        if h.count > 6 { return String(h.prefix(4)) + "…" }
        return h
    }

    private var lockKey: some View {
        Button { ccu.locked.toggle() } label: {
            VStack(spacing: 1) {
                HStack(spacing: 5) {
                    Image(systemName: ccu.locked ? "lock.fill" : "circle.fill").font(.system(size: ccu.locked ? 11 : 7))
                    Text(ccu.locked ? "LOCKED" : "PANEL ACTIVE").font(.system(size: 12, weight: .heavy))
                }
                Text(ccu.locked ? L("눌러서 풀기") : L("눌러서 잠금")).font(.system(size: 9))
            }
            .foregroundColor(ccu.locked ? .white : .black)
            .frame(width: 140, height: 40)
            .background(RoundedRectangle(cornerRadius: 5).fill(ccu.locked ? Color(white: 0.25) : Self.orange))
        }
        .buttonStyle(.plain)
        .help(L("잠그면 모든 조작이 꺼집니다 (값 읽기는 계속). 단축키 L"))
    }

    private func onAirBar(_ c: InputSource) -> some View {
        HStack(spacing: 10) {
            Text("ON AIR").font(.system(size: 12, weight: .heavy))
            Text(Lf("CAM %@ · %@ — 바꾸는 값이 바로 방송에 보입니다", camNumber(c), c.name))
                .font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Spacer()
        }
        .foregroundColor(.white).padding(.horizontal, 14).frame(height: 24)
        .background(Color(red: 0.86, green: 0.16, blue: 0.14))
    }

    private func camNumber(_ c: InputSource) -> String { String((cams.firstIndex { $0.id == c.id } ?? -1) + 1) }

    // MARK: left: picture · scopes · scenes · read-back

    private func leftColumn(_ c: InputSource, picture w: CGFloat) -> some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                picture(c, width: w)
                if windowShown { RCPMiniScopes(inputID: c.id).frame(height: 128) }
                else { Color.black.frame(height: 128) }
            }
            .padding(10).background(panelBG)
            scenePanel(c)
            readBack(c)
        }
    }

    private var panelBG: some View { RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.11)) }

    private func picture(_ c: InputSource, width w: CGFloat) -> some View {
        let h = (w * 9 / 16).rounded()
        let pgm = engine.programID == c.id, pvw = engine.previewID == c.id
        return ZStack {
            Color.black
            if windowShown {
                MonitorView(fps: CCUWindow.maxTileFPS, onActiveChange: { [weak c] in c?.setInputTileVisible($0) }) { [weak c] in c?.monitorFrame() }
                    .frame(width: w, height: h).clipped()
            }
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(camNumber(c)).font(.system(size: 14, weight: .heavy))
                    Text(c.name).font(.system(size: 12, weight: .bold)).lineLimit(1).truncationMode(.middle).help(c.name)
                    Spacer(minLength: 4)
                    if pgm { tag("PGM", Theme.program) } else if pvw { tag("PVW", Theme.preview) }
                }
                .foregroundColor(.white).padding(8)
                .background(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))
                Spacer(minLength: 0)
                let s = ccu.summary(c.id, engine)
                if !s.isEmpty {
                    Text(s).font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundColor(.white).lineLimit(1)
                        .padding(.horizontal, 8).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.65))
                }
            }
        }
        .frame(width: w, height: h)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(pgm ? Theme.program : pvw ? Theme.preview : Color.white.opacity(0.12), lineWidth: pgm || pvw ? 3 : 1))
    }

    private func tag(_ t: String, _ c: Color) -> some View {
        Text(t).font(.system(size: 10, weight: .heavy)).foregroundColor(.white)
            .padding(.horizontal, 6).padding(.vertical, 2).background(RoundedRectangle(cornerRadius: 3).fill(c))
    }

    private func scenePanel(_ c: InputSource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                panelTitle("SCENE", L("장면 파일"))
                Spacer()
                Text(L("HongMix에 저장 · 이 카메라가 받는 값만")).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
            }
            HStack(spacing: 6) {
                ForEach(1...6, id: \.self) { n in sceneKey(n, c) }
                Button { storeArmed.toggle() } label: {
                    VStack(spacing: 1) {
                        Text("STORE").font(.system(size: 13, weight: .heavy))
                        Text(storeArmed ? L("번호를 누르세요") : L("지금 값 저장")).font(.system(size: 8)).lineLimit(1)
                    }
                    .foregroundColor(Self.orange).frame(minWidth: 60, maxWidth: 74, minHeight: 42, maxHeight: 42)
                    .background(RoundedRectangle(cornerRadius: 5).fill(storeArmed ? Self.orange.opacity(0.25) : Color(white: 0.15)))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Self.orange, lineWidth: storeArmed ? 2 : 1))
                }
                .buttonStyle(.plain)
                .help(L("STORE를 누른 뒤 1–6을 누르면 이 카메라의 지금 값을 그 장면에 저장합니다"))
            }
        }
        .padding(10).background(panelBG)
    }

    private func sceneKey(_ n: Int, _ c: InputSource) -> some View {
        let s = ccu.scenes.scene(n, camera: c.id)
        return Button {
            if storeArmed { ccu.storeScene(n, c); storeArmed = false } else { ccu.recallScene(n, c) }
        } label: {
            VStack(spacing: 1) {
                Text("\(n)").font(.system(size: 15, weight: .heavy))
                Text(s.map { Self.time($0.savedAt) } ?? L("비어 있음")).font(.system(size: 8)).lineLimit(1)
            }
            .foregroundColor(s == nil && !storeArmed ? Color(white: 0.4) : .white)
            .frame(minWidth: 40, maxWidth: 52, minHeight: 42, maxHeight: 42)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.17)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(storeArmed ? Self.orange.opacity(0.7) : Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(s == nil && !storeArmed)
        .help(s.map { Lf("장면 %@ 불러오기 (%@ 저장, 값 %@개)", String(n), Self.time($0.savedAt), String($0.values.count)) } ?? L("비어 있음"))
    }

    static func time(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    private func readBack(_ c: InputSource) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("카메라에서 읽은 값")).font(.system(size: 11, weight: .bold))
                Spacer()
                Button(L("새로 읽기")) { ccu.reread(c) }.controlSize(.small).disabled(ccu.rcpProtocol(c) == .none)
            }
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                VStack(alignment: .leading, spacing: 4) {
                    readRow(L("조리개 · 게인 · 셔터 · 노출 모드"), ccu.readAt[c.id]?["exp"])
                    readRow(L("WB 모드 · R / B 게인"), ccu.readAt[c.id]?["wb"])
                    ForEach(Array((ccu.bodyChanges[c.id] ?? []).enumerated()), id: \.offset) { _, e in
                        bullet(Self.orange, Lf("카메라 본체에서 바뀜: %@", e.text), Self.ago(e.at), tint: Self.orange)
                    }
                    let off = RCPKind.allCases.filter { !ccu.control($0, c, fifty: ccu.fifty(c)).supported }
                    if !off.isEmpty {
                        HStack(spacing: 6) {
                            Circle().strokeBorder(Color.gray, lineWidth: 1).frame(width: 7, height: 7)
                            Text(off.map(Self.kindName).joined(separator: " · ") + " — " + L("이 카메라 지원 안 함"))
                                .foregroundColor(.secondary).lineLimit(1).truncationMode(.tail)
                        }
                        .help(off.map(Self.kindName).joined(separator: ", "))
                    }
                }
                .font(.system(size: 11))
            }
            Spacer(minLength: 0)
        }
        .padding(10).frame(maxHeight: .infinity, alignment: .top).background(panelBG)
    }

    private func readRow(_ title: String, _ at: Date?) -> some View {
        bullet(at == nil ? .gray : .green, title, at.map(Self.ago) ?? "—")
    }

    private func bullet(_ dot: Color, _ title: String, _ right: String, tint: Color = .white) -> some View {
        HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 7, height: 7)
            Text(title).foregroundColor(tint).lineLimit(1).truncationMode(.tail).help(title)
            Spacer(minLength: 6)
            Text(right).font(.system(size: 11, design: .monospaced)).foregroundColor(tint).lineLimit(1).fixedSize()
        }
    }

    static func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        return s < 60 ? Lf("%@초 전", String(format: "%.1f", max(0, s))) : Lf("%@분 전", String(Int(s / 60)))
    }

    static func kindName(_ k: RCPKind) -> String {
        switch k {
        case .exposure: return L("노출 모드")
        case .iris: return L("조리개")
        case .masterBlack: return L("마스터 블랙")
        case .gain: return L("게인")
        case .shutter: return L("셔터")
        case .nd: return "ND"
        case .wb: return "WB"
        case .whiteR: return L("화이트 R")
        case .whiteG: return L("화이트 G")
        case .whiteB: return L("화이트 B")
        case .blackR: return L("블랙 R")
        case .blackG: return L("블랙 G")
        case .blackB: return L("블랙 B")
        }
    }

    // MARK: middle: IRIS / M.BLACK

    private func irisPanel(_ c: InputSource) -> some View {
        let iris = ccu.control(.iris, c, fifty: ccu.fifty(c))
        let mb = ccu.control(.masterBlack, c, fifty: ccu.fifty(c))
        let lockedIris = ccu.irisLocked.contains(c.id)
        let auto = ccu.irisIsAuto(c)
        return VStack(spacing: 12) {
            HStack { panelTitle("IRIS / M.BLACK", nil); Spacer() }
            Text(iris.display).font(.system(size: 40, weight: .heavy, design: .monospaced)).foregroundColor(Self.lcd)
                .lineLimit(1).minimumScaleFactor(0.5)
                .frame(width: 230, height: 64).background(RoundedRectangle(cornerRadius: 5).fill(Color.black))
                .overlay(alignment: .topTrailing) {
                    if auto { Text("AUTO").font(.system(size: 9, weight: .heavy)).foregroundColor(.black).padding(.horizontal, 4)
                        .background(Self.lcd).padding(6) }
                }
            HStack(alignment: .center, spacing: 14) {
                RCPIrisFader(control: iris, enabled: iris.supported && !lockedIris,
                             set: { ccu.change(.iris, to: $0, camera: c) },
                             auto: { if !auto { ccu.toggleAutoIris(c) } })
                    .frame(width: 130, height: 330)
                    .help(iris.supported ? (lockedIris ? L("IRIS LOCK: 조리개가 고정돼 있습니다") : L("위·아래로 끌기: 조리개 · ⌥ 미세 · 더블클릭: 자동"))
                                         : iris.reason)
                VStack(spacing: 6) {
                    unsupportedMark("M.BLACK", mb)
                    Text(mb.display).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundColor(Self.lcd)
                        .frame(width: 64, height: 26).background(RoundedRectangle(cornerRadius: 4).fill(Color.black))
                }
                .opacity(mb.supported ? 1 : 0.35)
                .help(mb.supported ? "" : mb.reason)
            }
            Text(L("위·아래로 끌기: 조리개 · ⌥ 미세 · 더블클릭: 자동\n휠로는 안 바뀝니다 (방송 사고 방지)"))
                .font(.system(size: 10)).foregroundColor(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                rcpKey("AUTO IRIS", lit: auto, enabled: iris.supported && !lockedIris && ccu.modeValue(auto ? .manual : .auto, c) != nil,
                       help: L("자동 조리개 켜기/끄기 (끄면 수동 노출)")) { ccu.toggleAutoIris(c) }
                rcpKey("IRIS LOCK", lit: lockedIris, enabled: iris.supported,
                       help: L("HongMix에서 조리개를 고정합니다 (실수로 끌지 않게)")) {
                    if lockedIris { ccu.irisLocked.remove(c.id) } else { ccu.irisLocked.insert(c.id) }
                }
            }
            modeKeys(c)
            Spacer(minLength: 0)
        }
        .padding(12).frame(maxHeight: .infinity, alignment: .top).background(panelBG)
    }

    private func modeKeys(_ c: InputSource) -> some View {
        let cur = ccu.control(.exposure, c, fifty: true)
        let items: [(String, CCUEngine.RCPMode)] = [(L("자동"), .auto), (L("수동"), .manual), (L("조리개 우선"), .irisPriority), (L("셔터 우선"), .shutterPriority)]
        return HStack(spacing: 4) {
            ForEach(items, id: \.0) { t, m in
                let v = ccu.modeValue(m, c)
                rcpKey(t, lit: v != nil && v == cur.current, enabled: v != nil, small: true,
                       help: v == nil ? (cur.supported ? L("이 카메라에는 이 노출 모드가 없습니다") : cur.reason) : t) {
                    if let v { ccu.change(.exposure, to: v, camera: c) }
                }
            }
        }
    }

    // MARK: right: exposure · white, paint

    private func exposurePanel(_ c: InputSource) -> some View {
        let f = ccu.fifty(c)
        let awbOK = ccu.canAWB(c)
        let abb = ccu.control(.blackR, c, fifty: f)
        return VStack(alignment: .leading, spacing: 10) {
            HStack { panelTitle("EXPOSURE · WHITE", nil); Spacer() }
            valueRow("GAIN", ccu.rcpProtocol(c) == .sony ? "ISO" : L("게인"), .gain, c)
            valueRow("SHUTTER", L("셔터"), .shutter, c)
            valueRow("ND", L("ND 필터"), .nd, c)
            valueRow("WB", L("화이트밸런스"), .wb, c)
            HStack(spacing: 10) {
                bigKey("AWB", L("원푸시 화이트 · 흰 종이를 채우고"), enabled: awbOK, lit: awbOK,
                       help: awbOK ? L("원푸시: 카메라가 지금 흰색을 맞춥니다 (흰 종이를 화면에 채우고 누르세요)") : ccu.control(.wb, c, fifty: f).reason) { ccu.awbPush(c) }
                bigKey("ABB", L("블랙 밸런스"), enabled: false, lit: false, help: abb.reason) {}
            }
        }
        .padding(12).background(panelBG)
    }

    private func valueRow(_ title: String, _ sub: String, _ k: RCPKind, _ c: InputSource) -> some View {
        let ctl = ccu.control(k, c, fifty: ccu.fifty(c))
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Text(title).font(.system(size: 12, weight: .heavy))
                    if !ctl.supported { Image(systemName: "info.circle").font(.system(size: 9)) }
                }
                Text(sub).font(.system(size: 9)).foregroundColor(.secondary).lineLimit(1)
            }
            .frame(width: 74, alignment: .leading)
            arrowKey("arrowtriangle.left.fill", ctl.supported) { ccu.stepRCP(k, up: false, camera: c) }
            Text(ctl.display).font(.system(size: 17, weight: .heavy, design: .monospaced)).foregroundColor(Self.lcd)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(width: 118, height: 34).background(RoundedRectangle(cornerRadius: 4).fill(Color.black))
                .help(ctl.display)
            arrowKey("arrowtriangle.right.fill", ctl.supported) { ccu.stepRCP(k, up: true, camera: c) }
            HStack(spacing: 4) {
                ForEach(ctl.quick.prefix(6), id: \.self) { v in
                    rcpKey(ctl.label(v), lit: v == ctl.current, enabled: true, small: true, width: 46, help: ctl.label(v)) {
                        ccu.change(k, to: v, camera: c)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .opacity(ctl.supported ? 1 : 0.38)
        .disabled(!ctl.supported)
        .help(ctl.supported ? "" : ctl.reason)
    }

    private func paintPanel(_ c: InputSource) -> some View {
        let f = ccu.fifty(c)
        let r = ccu.control(.whiteR, c, fifty: f), g = ccu.control(.whiteG, c, fifty: f), b = ccu.control(.whiteB, c, fifty: f)
        let center = Int64(0x80)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                panelTitle("PAINT", nil)
                Spacer()
                Button(L("페인트 전체 초기화")) {
                    if r.supported { ccu.change(.whiteR, to: center, camera: c) }
                    if b.supported { ccu.change(.whiteB, to: center, camera: c) }
                }
                .controlSize(.small).disabled(!r.supported && !b.supported)
            }
            HStack(alignment: .top, spacing: 12) {
                knobGroup("WHITE", L("화이트"), [(.whiteR, r, Color(red: 1, green: 0.38, blue: 0.36)), (.whiteG, g, Color(red: 0.4, green: 0.85, blue: 0.45)),
                                                 (.whiteB, b, Color(red: 0.38, green: 0.62, blue: 1))], c)
                knobGroup("BLACK", L("블랙"), [(.blackR, ccu.control(.blackR, c, fifty: f), .red), (.blackG, ccu.control(.blackG, c, fifty: f), .green),
                                                (.blackB, ccu.control(.blackB, c, fifty: f), .blue)], c)
            }
            HStack(spacing: 4) {
                Text(L("카메라가 못 하는 블랙·G 조정은")).foregroundColor(.secondary)
                Button(L("HongMix 보정 탭")) { showCorrection() }.buttonStyle(.link)
                Text(L("에서 소프트웨어로 맞출 수 있습니다.")).foregroundColor(.secondary)
            }
            .font(.system(size: 10)).lineLimit(1)
        }
        .padding(12).background(panelBG)
    }

    private func knobGroup(_ title: String, _ sub: String, _ items: [(RCPKind, RCPControl, Color)], _ c: InputSource) -> some View {
        let any = items.contains { $0.1.supported }
        return VStack(spacing: 8) {
            HStack {
                Text("\(title) · \(sub)").font(.system(size: 10, weight: .heavy)).lineLimit(1)
                Spacer()
                Button(L("0으로")) { for (k, ctl, _) in items where ctl.supported { ccu.change(k, to: 0x80, camera: c) } }
                    .controlSize(.mini).disabled(!any)
            }
            HStack(spacing: 10) {
                ForEach(items, id: \.0) { k, ctl, color in
                    VStack(spacing: 4) {
                        RCPKnob(control: ctl, color: color) { ccu.change(k, to: $0, camera: c) }
                            .frame(width: 62, height: 62)
                        Text(String(k.rawValue.suffix(1))).font(.system(size: 10, weight: .heavy))
                        Text(ctl.supported ? ctl.display : "—").font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(Self.lcd).lineLimit(1).frame(width: 56)
                    }
                    .opacity(ctl.supported ? 1 : 0.35)
                    .help(ctl.supported ? L("위·아래로 끌기 · ⌥ 미세 · 더블클릭: 0") : ctl.reason)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.08)))
        .opacity(any ? 1 : 0.7)
    }

    // MARK: bottom

    private var bottomBar: some View {
        HStack(spacing: 12) {
            if let c = cam {
                Button { ccu.call(c.id) } label: {
                    Label("CALL", systemImage: "dot.radiowaves.left.and.right").font(.system(size: 13, weight: .heavy))
                        .foregroundColor(.white).frame(width: 104, height: 32)
                        .background(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(red: 0.9, green: 0.2, blue: 0.18), lineWidth: 2))
                }
                .buttonStyle(.plain)
                .help(L("CALL: HongMix의 카메라 키가 3초 깜박입니다 (카메라 탈리 램프 명령은 아직 보내지 않습니다)"))
            }
            HStack(spacing: 8) {
                Image(systemName: "move.3d").foregroundColor(.secondary)
                Text(L("팬·틸트·줌·포커스·PTZ 프리셋은 PTZ 창에서 — 이 창은 화질(셰이딩)만"))
                    .font(.system(size: 11)).lineLimit(1).truncationMode(.tail)
                    .help(L("팬·틸트·줌·포커스·PTZ 프리셋은 PTZ 창에서 — 이 창은 화질(셰이딩)만"))
                Button(L("PTZ 열기")) { openWindow(id: "ptz") }.controlSize(.small)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [3])))
            Spacer(minLength: 8)
            Text(L("1–9 카메라 · ←→ 이전/다음 · L 잠금")).font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1)
                .help(L("1–9 카메라 · ←→ 이전/다음 · L 잠금"))
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color(white: 0.09))
    }

    // MARK: parts

    private func panelTitle(_ t: String, _ sub: String?) -> some View {
        HStack(spacing: 6) {
            Text(t).font(.system(size: 10, weight: .heavy)).tracking(1.2)
            if let sub { Text(sub).font(.system(size: 10, weight: .semibold)).foregroundColor(.secondary) }
        }
        .lineLimit(1)
    }

    private func unsupportedMark(_ t: String, _ c: RCPControl) -> some View {
        HStack(spacing: 3) {
            Text(t).font(.system(size: 10, weight: .heavy))
            if !c.supported { Image(systemName: "info.circle").font(.system(size: 9)) }
        }
    }

    private func arrowKey(_ symbol: String, _ enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundColor(.white)
                .frame(width: 34, height: 34).background(RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.2)))
        }
        .buttonStyle(.plain).disabled(!enabled)
    }

    private func rcpKey(_ t: String, lit: Bool, enabled: Bool, small: Bool = false, width: CGFloat? = nil, help: String,
                        _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: small ? 10 : 12, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundColor(lit ? .black : .white)
                .frame(width: width, height: small ? 30 : 36).frame(maxWidth: width == nil ? .infinity : nil)
                .background(RoundedRectangle(cornerRadius: 4).fill(lit ? Self.orange : Color(white: 0.17)))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.38)
        .help(help)
    }

    private func bigKey(_ t: String, _ sub: String, enabled: Bool, lit: Bool, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(t).font(.system(size: 16, weight: .heavy))
                Text(sub).font(.system(size: 9)).lineLimit(1)
            }
            .foregroundColor(lit ? .black : .white)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 5).fill(lit ? Self.orange : Color(white: 0.15)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.38)
        .help(help)
    }
}

// MARK: - iris fader

/// Vertical iris fader: drag = iris (top = open), ⌥ = fine (one step per 12 pt), double-click = auto.
/// The scroll wheel does nothing (no accidental change on air).
struct RCPIrisFader: View {
    let control: RCPControl
    let enabled: Bool
    let set: (Int64) -> Void
    let auto: () -> Void
    @ViewState private var fineStart: Int?

    var body: some View {
        GeometryReader { g in
            let vals = control.values
            let pos = control.current.flatMap { RCPQuick.position($0, in: vals) }
            let h = g.size.height, trackX = g.size.width - 34
            ZStack(alignment: .topLeading) {
                // scale: up to 8 labels, open at the top
                ForEach(Self.scale(vals), id: \.self) { v in
                    if let t = RCPQuick.position(v, in: vals) {
                        Text(control.label(v)).font(.system(size: 10, weight: v == control.current ? .heavy : .regular, design: .monospaced))
                            .foregroundColor(v == control.current ? CCURCPView.lcd : .secondary).lineLimit(1)
                            .frame(width: trackX - 18, alignment: .trailing)
                            .position(x: (trackX - 18) / 2, y: 12 + (1 - t) * (h - 24))
                    }
                }
                RoundedRectangle(cornerRadius: 5).fill(Color.black).frame(width: 14, height: h - 8)
                    .position(x: trackX, y: h / 2)
                if let pos {
                    RoundedRectangle(cornerRadius: 3).fill(CCURCPView.lcd.opacity(0.85))
                        .frame(width: 8, height: max(0, pos * (h - 24)))
                        .position(x: trackX, y: h - 12 - pos * (h - 24) / 2)
                    Circle().fill(LinearGradient(colors: [Color(white: 0.42), Color(white: 0.16)], startPoint: .top, endPoint: .bottom))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.25)))
                        .overlay(Rectangle().fill(Color.white.opacity(0.8)).frame(width: 2, height: 10).offset(y: -9))
                        .frame(width: 40, height: 40)
                        .position(x: trackX, y: 12 + (1 - pos) * (h - 24))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { d in
                guard enabled, !vals.isEmpty else { return }
                if NSEvent.modifierFlags.contains(.option) {
                    let start = fineStart ?? control.current.flatMap { vals.firstIndex(of: $0) } ?? 0
                    if fineStart == nil { fineStart = start }
                    let i = max(0, min(vals.count - 1, start + Int((-d.translation.height / 12).rounded())))
                    if vals[i] != control.current { set(vals[i]) }
                } else {
                    fineStart = nil
                    let t = 1 - (d.location.y - 12) / max(1, h - 24)
                    if let v = RCPQuick.value(at: t, in: vals), v != control.current { set(v) }
                }
            }.onEnded { _ in fineStart = nil })
            .simultaneousGesture(TapGesture(count: 2).onEnded { if enabled { auto() } })
        }
        .opacity(enabled ? 1 : 0.4)
    }

    static func scale(_ v: [Int64]) -> [Int64] {
        guard v.count > 8 else { return v }
        let step = Double(v.count - 1) / 7
        return (0...7).map { v[Int((Double($0) * step).rounded())] }
    }
}

// MARK: - paint knob

/// Paint knob: drag up / down (1 step per 2 pt, ⌥ 1 per 8 pt), double-click = 0 (centre). No scroll wheel.
struct RCPKnob: View {
    let control: RCPControl
    let color: Color
    let set: (Int64) -> Void
    @ViewState private var start: (index: Int, value: Int64)?

    var body: some View {
        let vals = control.values
        let t = control.current.flatMap { RCPQuick.position($0, in: vals) } ?? 0.5
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.1)], startPoint: .top, endPoint: .bottom))
            Circle().strokeBorder(control.supported ? color : Color.white.opacity(0.15), lineWidth: 3)
            Rectangle().fill(control.supported ? color : Color.white.opacity(0.3)).frame(width: 3, height: 14).offset(y: -18)
                .rotationEffect(.degrees(-135 + 270 * t))
        }
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 1).onChanged { d in
            guard control.supported, !vals.isEmpty, let cur = control.current else { return }
            let s = start ?? (vals.firstIndex(of: cur) ?? vals.count / 2, cur)
            if start == nil { start = s }
            let per: CGFloat = NSEvent.modifierFlags.contains(.option) ? 8 : 2
            let i = max(0, min(vals.count - 1, s.index + Int((-d.translation.height / per).rounded())))
            if vals[i] != cur { set(vals[i]) }
        }.onEnded { _ in start = nil })
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            if control.supported, control.values.contains(0x80) { set(0x80) }
        })
    }
}

// MARK: - mini scopes

/// Luma waveform + vectorscope of the selected camera: the Scopes window's analyser at its own 10 Hz, only while
/// this view exists (the RCP view drops it when the window is hidden). Its own view, so only it redraws.
struct RCPMiniScopes: View {
    let inputID: UUID
    @Environment(SwitcherEngine.self) var engine
    @StateObject private var scopes = ScopeAnalyzer()

    var body: some View {
        HStack(spacing: 8) {
            pane("WAVEFORM · LUMA", scopes.waveform)
            pane("VECTOR", scopes.vector).frame(width: 128)
        }
        .onAppear { scopes.source = .input(inputID); scopes.start(engine) }
        .onDisappear { scopes.stop() }
        .onChange(of: inputID) { scopes.source = .input(inputID) }
    }

    private func pane(_ title: String, _ img: CGImage?) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black
            if let img { Image(decorative: img, scale: 1).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: .infinity, maxHeight: .infinity) }
            Text(title).font(.system(size: 8, weight: .heavy)).foregroundColor(.secondary).padding(4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}
