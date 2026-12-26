import SwiftUI
import AppKit
import CoreImage

/// 2.9.6 CCU v7 (approved mockup v7): CAM keys on top (tally underline; click = select and show its address and
/// protocol, long-press = connection sheet); the picture with false colour / zebra / peaking and four scopes on the
/// left two thirds; the panel on the right third, spread top / middle / bottom like a camera control panel:
/// top = BARS AWB ABB AF DETAIL KNEE COARSE SCENE and the GAIN / SHUTTER / WB / TINT / ND displays, middle = WHITE /
/// GAMMA / BLACK R G B and SAT / CONTRAST / HUE knobs, bottom = camera number, IRIS, M.BLACK, the joystick and
/// AUTO IRIS / CALL / PANEL ACTIVE. Controls the camera's protocol can't do are dimmed with the reason as tooltip;
/// nothing is ever sent for them. Value changes go through CCUEngine's coalescer (≈13 commands / s).
struct CCURCPView: View {
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var ccu = CCUEngine.shared
    let windowShown: Bool
    let selectCamera: (Int) -> Void
    /// Offscreen snapshot: no live picture.
    var snapshot = false
    @ViewState private var sheetFor: UUID?
    @ViewState private var sceneOpen = false
    @ViewState private var storeArmed = false

    static let orange = Color(red: 1.0, green: 0.55, blue: 0.12)
    static let lcd = Color(red: 1.0, green: 0.64, blue: 0.22)
    static let panelBG = Color(white: 0.105)
    static let keyBG = Color(white: 0.17)

    private var cams: [InputSource] { ccu.cameras(engine) }
    private var cam: InputSource? { ccu.selected.flatMap { engine.input(withID: $0) } }

    var body: some View {
        VStack(spacing: 0) {
            camRow
            if let c = cam, engine.tally(of: c) == 1 { onAirBar(c) }
            if let c = cam {
                GeometryReader { g in
                    let plan = RCPLayout.plan(width: Double(g.size.width))
                    HStack(alignment: .top, spacing: CGFloat(RCPLayout.gap)) {
                        CCUPictureColumn(input: c, windowShown: windowShown && !snapshot, still: snapshot, width: CGFloat(plan.left),
                                         height: g.size.height - CGFloat(2 * RCPLayout.pad))
                        panel(c).frame(width: CGFloat(plan.panel)).frame(maxHeight: .infinity)
                    }
                    .padding(CGFloat(RCPLayout.pad))
                }
            } else {
                Text(L("카메라 입력이 없습니다. 카메라·NDI·DeckLink·스트림 입력이나 PTZ를 설정한 입력이 여기 나옵니다."))
                    .foregroundColor(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(white: 0.06))
        .sheet(isPresented: Binding(get: { sheetFor != nil }, set: { if !$0 { sheetFor = nil } })) {
            if let id = sheetFor, let i = engine.input(withID: id) {
                CCUConnectionSheet(input: i, key: cams.firstIndex { $0.id == id } ?? 0) { sheetFor = nil }.environment(engine)
            }
        }
    }

    // MARK: top: CAM keys

    private var camRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("CAM").font(.system(size: 10, weight: .heavy)).foregroundColor(.secondary).frame(width: 30, height: 46)
            ForEach(0..<max(9, min(16, cams.count)), id: \.self) { n in camKey(n) }
            Spacer(minLength: 8)
            if let c = cam { status(c) }
            Button { if let c = cam { sheetFor = c.id } } label: {
                Image(systemName: "gearshape").font(.system(size: 14, weight: .semibold)).frame(width: 34, height: 34)
            }
            .buttonStyle(.plain).background(RoundedRectangle(cornerRadius: 5).fill(Self.keyBG))
            .disabled(cam == nil)
            .help(L("연결 설정 (카메라 번호를 길게 눌러도 됩니다)"))
            Button(L("PTZ 열기")) { openWindow(id: "ptz") }
                .help(L("팬·틸트·줌·포커스·PTZ 프리셋은 PTZ 창에서 — 이 창은 화질(셰이딩)만"))
                .frame(height: 34)
        }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 6)
        .background(Color(white: 0.09))
    }

    @ViewBuilder private func camKey(_ n: Int) -> some View {
        if n < cams.count {
            let c = cams[n]
            let tally = engine.tally(of: c), pgm = tally == 1, pvw = tally == 2, sel = ccu.selected == c.id
            let proto = ccu.rcpProtocol(c)
            let calling = ccu.calling?.id == c.id
            let face = { (blink: Bool) in
                Text("\(n + 1)").font(.system(size: 20, weight: .heavy, design: .rounded))
                    .foregroundColor(sel ? .black : .white)
                    .frame(width: 58, height: 40)
                    .background(RoundedRectangle(cornerRadius: 5).fill(blink ? Self.orange.opacity(0.55) : sel ? Self.orange : Self.keyBG))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(sel ? 0 : 0.1)))
                    .overlay(alignment: .topTrailing) {
                        if proto != .none, ccu.net[c.id]?.lastError != nil || noAnswer(c) {
                            Circle().fill(Color.red).frame(width: 6, height: 6).padding(4)
                        }
                    }
            }
            VStack(spacing: 3) {
                Group {
                    if calling {
                        TimelineView(.periodic(from: .now, by: 0.35)) { t in face(Int(t.date.timeIntervalSinceReferenceDate / 0.35) % 2 == 0) }
                    } else {
                        face(false)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { selectCamera(n) }
                .onLongPressGesture(minimumDuration: 0.5) { selectCamera(n); sheetFor = c.id }
                .contextMenu { Button(L("연결 설정…")) { sheetFor = c.id } }
                // tally underline: red = Program, green = Preview
                Capsule().fill(pgm ? ME2Colors.program : pvw ? ME2Colors.preview : Color.white.opacity(0.06)).frame(width: 46, height: 4)
                Text(sel ? keyCaption(c) : " ")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundColor(Color(white: 0.75))
                    .fixedSize().frame(width: 58, height: 13)
            }
            .opacity(proto == .none ? 0.6 : 1)
            .help("\(n + 1). \(c.name) — \(CCUEngine.brandName(ccu.brand(c)))\n" + L("클릭: 선택 · 길게 누르기: 연결 설정"))
        } else {
            VStack(spacing: 3) {
                Text("\(n + 1)").font(.system(size: 20, weight: .heavy, design: .rounded)).foregroundColor(Color(white: 0.28))
                    .frame(width: 58, height: 40)
                    .background(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.06)))
                Color.clear.frame(width: 46, height: 4)
                Color.clear.frame(width: 58, height: 13)
            }
        }
    }

    /// "10.0.0.11 · BMD REST": under the selected key.
    private func keyCaption(_ c: InputSource) -> String {
        let a = SnapshotPrivacy.camera(ccu.address(c), key: cams.firstIndex { $0.id == c.id } ?? 0), t = CCUEngine.brandTag(ccu.brand(c))
        return a.isEmpty ? t : "\(a) · \(t)"
    }

    private func noAnswer(_ c: InputSource) -> Bool {
        switch ccu.rcpProtocol(c) {
        case .visca: return PTZManager.shared.controller(for: c).cameraError != nil
        case .sony: if case .failed? = SonyLink.shared.status[c.id] { return true }; return false
        default: return false
        }
    }

    private func status(_ c: InputSource) -> some View {
        let b = ccu.brand(c), proto = ccu.rcpProtocol(c)
        let err = ccu.net[c.id]?.lastError
        return VStack(alignment: .trailing, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(proto == .none ? Color.gray : err != nil || noAnswer(c) ? Color.red : Color.green).frame(width: 7, height: 7)
                Text(c.name).font(.system(size: 12, weight: .bold)).lineLimit(1).truncationMode(.middle)
                if b.experimental || b == .sonyVISCA {
                    Text(L("실험")).font(.system(size: 9, weight: .heavy)).foregroundColor(.black)
                        .padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(Self.orange))
                        .help(L("공식 문서로 만들었지만 실제 카메라로 확인하지 못한 기능입니다. GitHub에 시험 결과를 알려 주세요."))
                }
            }
            Text(proto == .none ? ccu.noControlReason(c) : (err.map { $0 == L("응답 없음") ? L("카메라 응답 없음") : Lf("카메라 응답 없음: %@", $0) } ?? CCUEngine.brandName(b)))
                .font(.system(size: 10)).foregroundColor(err != nil ? .red : .secondary).lineLimit(1).truncationMode(.tail)
        }
        .frame(maxWidth: 360, alignment: .trailing)
        .help(proto == .none ? ccu.noControlReason(c) : CCUEngine.brandName(b))
    }

    private func onAirBar(_ c: InputSource) -> some View {
        HStack(spacing: 10) {
            Text("ON AIR").font(.system(size: 11, weight: .heavy))
            Text(Lf("CAM %@ · %@ — 바꾸는 값이 바로 방송에 보입니다", camNumber(c), c.name))
                .font(.system(size: 11, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Spacer()
        }
        .foregroundColor(.white).padding(.horizontal, 14).frame(height: 20)
        .background(ME2Colors.program)
    }

    private func camNumber(_ c: InputSource) -> String { String((cams.firstIndex { $0.id == c.id } ?? -1) + 1) }

    // MARK: right third: the panel

    private func panel(_ c: InputSource) -> some View {
        VStack(spacing: 0) {
            topSection(c).disabled(ccu.locked)
            middleSection(c).disabled(ccu.locked).padding(.top, 18)   // the knobs sit right under the displays
            Spacer(minLength: 12)                                      // leftover space above the bottom block only
            bottomSection(c)   // PANEL ACTIVE stays usable while locked
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Self.panelBG))
    }

    private func ctl(_ k: RCPKind, _ c: InputSource) -> RCPControl { ccu.control(k, c, fifty: ccu.fifty(c)) }

    private func reason(_ x: RCPControl) -> String {
        if !x.supported { return x.reason }
        var t: [String] = []
        if x.experimental { t.append(L("실험: 공식 문서 기준, 실제 카메라로 확인 전")) }
        if x.sentOnly { t.append(L("이 카메라는 값을 알려 주지 않아 HongMix가 마지막으로 보낸 값을 보여 줍니다")) }
        return t.joined(separator: "\n")
    }

    // top: keys + displays

    private func topSection(_ c: InputSource) -> some View {
        let bars = ctl(.bars, c), detail = ctl(.detail, c), knee = ctl(.knee, c)
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                toggleKey("BARS", bars, c, .bars)
                pushKey("AWB", .awb, c, help: L("원푸시 화이트: 흰 종이를 화면에 채우고 누르세요"))
                pushKey("ABB", .abb, c, help: L("자동 블랙 밸런스 (렌즈를 닫고 누르세요)"))
                pushKey("AF", .af, c, help: L("원푸시 자동 초점"))
            }
            HStack(spacing: 6) {
                toggleKey("DETAIL", detail, c, .detail)
                toggleKey("KNEE", knee, c, .knee)
                panelKey("COARSE", lit: ccu.coarse, enabled: true,
                         help: L("COARSE: 노브와 조이스틱이 4칸씩 움직입니다 (끄면 1칸씩 미세 조정)")) { ccu.coarse.toggle() }
                panelKey("SCENE", lit: sceneOpen, enabled: ccu.rcpProtocol(c) != .none,
                         help: L("장면 1–6: 이 카메라 값을 HongMix에 저장하고 불러옵니다")) { sceneOpen.toggle() }
                    .popover(isPresented: $sceneOpen, arrowEdge: .bottom) { scenePopover(c) }
            }
            HStack(alignment: .top, spacing: 6) {
                display("GAIN", .gain, c)
                display("SHUTTER", .shutter, c)
                display("WB", .kelvin, c)
                display("TINT", .tint, c)
                display("ND", .nd, c)
            }
            .padding(.top, 4)
        }
    }

    private func display(_ title: String, _ k: RCPKind, _ c: InputSource) -> some View {
        var x = ctl(k, c)
        // VISCA cameras without a Kelvin value: the WB display shows their WB mode
        if k == .kelvin, !x.supported, ctl(.wb, c).supported { x = ctl(.wb, c) }
        let kind: RCPKind = k == .kelvin && !ctl(.kelvin, c).supported ? .wb : k
        return VStack(spacing: 3) {
            Text(title).font(.system(size: 9, weight: .heavy)).foregroundColor(.secondary).lineLimit(1)
            Text(x.supported ? x.display : "—").font(.system(size: 13, weight: .heavy, design: .monospaced)).foregroundColor(Self.lcd)
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.black))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.08)))
            HStack(spacing: 3) {
                stepKey("chevron.down", x.supported) { ccu.stepRCP(kind, up: false, camera: c, steps: ccu.coarse ? 4 : 1) }
                stepKey("chevron.up", x.supported) { ccu.stepRCP(kind, up: true, camera: c, steps: ccu.coarse ? 4 : 1) }
            }
        }
        .frame(maxWidth: .infinity)
        .opacity(x.supported ? 1 : 0.35)
        .help(x.supported ? [title, reason(x)].filter { !$0.isEmpty }.joined(separator: "\n") : x.reason)
        .accessibilityLabel(title)
    }

    private func stepKey(_ symbol: String, _ enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 20).background(RoundedRectangle(cornerRadius: 3).fill(Self.keyBG))
        }
        .buttonStyle(.plain).disabled(!enabled)
    }

    private func toggleKey(_ t: String, _ x: RCPControl, _ c: InputSource, _ k: RCPKind) -> some View {
        panelKey(t, lit: x.supported && x.current == 1, enabled: x.supported, help: x.supported ? ([t + " ON / OFF", reason(x)].filter { !$0.isEmpty }.joined(separator: "\n")) : x.reason) {
            ccu.change(k, to: x.current == 1 ? 0 : 1, camera: c)
        }
    }

    private func pushKey(_ t: String, _ a: CCUAction, _ c: InputSource, help: String) -> some View {
        let ok = ccu.canPress(a, c)
        return panelKey(t, lit: false, enabled: ok, help: ok ? help : ccu.pressReason(a, c)) { ccu.press(a, c) }
    }

    private func panelKey(_ t: String, lit: Bool, enabled: Bool, tint: Color = CCURCPView.orange, help: String,
                          height: CGFloat = 32, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: 11, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundColor(lit ? .black : .white)
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                .background(RoundedRectangle(cornerRadius: 4).fill(lit ? tint : Self.keyBG))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(lit ? 0 : 0.08)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .help(help)
        .accessibilityLabel(t)
    }

    private func scenePopover(_ c: InputSource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("장면 파일 (HongMix에 저장 · 이 카메라가 받는 값만)")).font(.system(size: 11, weight: .bold))
            HStack(spacing: 6) {
                ForEach(1...6, id: \.self) { n in
                    let s = ccu.scenes.scene(n, camera: c.id)
                    Button {
                        if storeArmed { ccu.storeScene(n, c); storeArmed = false } else { ccu.recallScene(n, c) }
                    } label: {
                        VStack(spacing: 1) {
                            Text("\(n)").font(.system(size: 15, weight: .heavy))
                            Text(s.map { Self.time($0.savedAt) } ?? L("비어 있음")).font(.system(size: 8)).lineLimit(1)
                        }
                        .foregroundColor(s == nil && !storeArmed ? Color(white: 0.4) : .white)
                        .frame(width: 50, height: 40)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Self.keyBG))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(storeArmed ? Self.orange : Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .disabled(s == nil && !storeArmed)
                }
                Button { storeArmed.toggle() } label: {
                    Text("STORE").font(.system(size: 12, weight: .heavy)).foregroundColor(storeArmed ? .black : Self.orange)
                        .frame(width: 70, height: 40)
                        .background(RoundedRectangle(cornerRadius: 5).fill(storeArmed ? Self.orange : Self.keyBG))
                }
                .buttonStyle(.plain)
                .help(L("STORE를 누른 뒤 1–6을 누르면 이 카메라의 지금 값을 그 장면에 저장합니다"))
            }
        }
        .padding(12)
    }

    static func time(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    // middle: paint knobs

    private func middleSection(_ c: InputSource) -> some View {
        let red = Color(red: 1, green: 0.38, blue: 0.36), green = Color(red: 0.4, green: 0.85, blue: 0.45), blue = Color(red: 0.38, green: 0.62, blue: 1)
        let rows: [(String, [RCPKind])] = [("WHITE", [.whiteR, .whiteG, .whiteB]), ("GAMMA", [.gammaR, .gammaG, .gammaB]),
                                           ("BLACK", [.blackR, .blackG, .blackB])]
        return VStack(spacing: 8) {
            HStack(spacing: 0) {
                Color.clear.frame(width: 62, height: 1)
                ForEach(["R", "G", "B"], id: \.self) { t in
                    Text(t).font(.system(size: 10, weight: .heavy)).foregroundColor(t == "R" ? red : t == "G" ? green : blue).frame(maxWidth: .infinity)
                }
            }
            ForEach(rows, id: \.0) { title, kinds in
                HStack(spacing: 0) {
                    Text(title).font(.system(size: 10, weight: .heavy)).frame(width: 62, alignment: .leading)
                    ForEach(Array(kinds.enumerated()), id: \.offset) { n, k in
                        knob(k, c, color: [red, green, blue][n], title: "\(title) \(["R", "G", "B"][n])").frame(maxWidth: .infinity)
                    }
                }
            }
            Divider().opacity(0.4)
            HStack(spacing: 0) {
                Color.clear.frame(width: 62, height: 1)
                knob(.saturation, c, color: Color(white: 0.8), title: "SAT", caption: true).frame(maxWidth: .infinity)
                knob(.contrast, c, color: Color(white: 0.8), title: "CONTRAST", caption: true).frame(maxWidth: .infinity)
                knob(.hue, c, color: Color(white: 0.8), title: "HUE", caption: true).frame(maxWidth: .infinity)
            }
        }
    }

    private func knob(_ k: RCPKind, _ c: InputSource, color: Color, title: String, caption: Bool = false) -> some View {
        let x = ctl(k, c)
        let zero: Int64 = x.values.contains(0) && !x.values.contains(0x80) ? 0 : 0x80
        return HStack(spacing: 5) {
            RCPKnob(control: x, color: color, zero: zero, coarse: ccu.coarse) { ccu.change(k, to: $0, camera: c) }
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 0) {
                if caption { Text(title).font(.system(size: 8, weight: .heavy)).foregroundColor(.secondary).lineLimit(1).fixedSize() }
                Text(x.supported ? x.display : "—").font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(Self.lcd).lineLimit(1).fixedSize()
            }
            .frame(minWidth: 30, alignment: .leading)
        }
        .opacity(x.supported ? 1 : 0.3)
        .help(x.supported ? [title + " — " + L("위·아래로 끌기 · 더블클릭: 0"), reason(x)].filter { !$0.isEmpty }.joined(separator: "\n") : "\(title): \(x.reason)")
        .accessibilityLabel(title)
    }

    // bottom: camera number, IRIS, M.BLACK, joystick, AUTO IRIS / CALL / PANEL ACTIVE

    private func bottomSection(_ c: InputSource) -> some View {
        let iris = ctl(.iris, c), mb = ctl(.masterBlack, c)
        let tally = engine.tally(of: c), pgm = tally == 1, pvw = tally == 2
        let auto = ccu.irisIsAuto(c)
        let locked = ccu.irisLocked.contains(c.id)
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                // the big camera number in tally colours (like a camera control panel's CCU display)
                Text(camNumber(c)).font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundColor(.white).frame(width: 66, height: 58)
                    .background(RoundedRectangle(cornerRadius: 6).fill(pgm ? ME2Colors.program : pvw ? ME2Colors.preview : Self.keyBG))
                    .help(pgm ? "PGM" : pvw ? "PVW" : "")
                VStack(spacing: 2) {
                    HStack {
                        Text("IRIS").font(.system(size: 9, weight: .heavy)).foregroundColor(.secondary)
                        Spacer()
                        if auto { Text("AUTO").font(.system(size: 9, weight: .heavy)).foregroundColor(.black).padding(.horizontal, 4).background(Self.lcd) }
                    }
                    Text(iris.supported ? iris.display : "—").font(.system(size: 26, weight: .heavy, design: .monospaced)).foregroundColor(Self.lcd)
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 58)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.black))
                .opacity(iris.supported ? 1 : 0.4)
                .help(iris.supported ? reason(iris) : iris.reason)
                VStack(spacing: 2) {
                    Text("M.BLACK").font(.system(size: 9, weight: .heavy)).foregroundColor(.secondary)
                    Text(mb.supported ? mb.display : "—").font(.system(size: 18, weight: .heavy, design: .monospaced)).foregroundColor(Self.lcd)
                        .lineLimit(1).minimumScaleFactor(0.5)
                }
                .frame(width: 84, height: 58)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.black))
                .opacity(mb.supported ? 1 : 0.4)
                .help(mb.supported ? reason(mb) : "M.BLACK: \(mb.reason)")
            }
            HStack(alignment: .center, spacing: 12) {
                RCPJoystick(iris: iris, masterBlack: mb, irisEnabled: iris.supported && !locked && !ccu.locked, coarse: ccu.coarse,
                            setIris: { ccu.change(.iris, to: $0, camera: c) }, setBlack: { ccu.change(.masterBlack, to: $0, camera: c) })
                    .frame(width: 132, height: 132)
                    .disabled(ccu.locked)
                    .help(L("조이스틱: 위·아래로 끌기 = IRIS · 둘레를 돌리거나 스크롤 = M.BLACK"))
                VStack(spacing: 6) {
                    panelKey("AUTO IRIS", lit: auto, enabled: ccu.canAutoIris(c) && !locked && !ccu.locked, help: ccu.canAutoIris(c) ? L("자동 조리개 켜기/끄기") : iris.reason,
                             height: 36) { ccu.toggleAutoIris(c) }
                    panelKey("CALL", lit: ccu.calling?.id == c.id, enabled: !ccu.locked, tint: ME2Colors.program,
                             help: CCUNet.has(ccu.brand(c), .call) ? L("CALL: CAM 키와 카메라 탤리 램프가 3초 깜박입니다")
                                                                   : L("CALL: HongMix의 CAM 키가 3초 깜박입니다 (이 카메라는 탤리 램프 명령이 없습니다)"),
                             height: 36) { ccu.press(.call, c) }
                    panelKey(ccu.locked ? "LOCKED" : "PANEL ACTIVE", lit: !ccu.locked, enabled: true,
                             help: L("잠그면 모든 조작이 꺼집니다 (값 읽기는 계속). 단축키 L"), height: 36) { ccu.locked.toggle() }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - left two thirds: picture, overlays, scopes

/// The selected camera's picture (15 fps) with false colour / zebra / focus peaking, and the 2 × 2 scopes. Its own
/// view with its own analyser (10 Hz), so only it redraws; nothing runs while the window can't be seen.
struct CCUPictureColumn: View {
    @ObservedObject var input: InputSource
    let windowShown: Bool
    /// Offscreen snapshot: the input's current frame and its scopes as stills (no live drawing).
    var still = false
    let width: CGFloat
    let height: CGFloat
    @Environment(SwitcherEngine.self) var engine
    @StateObject private var scopes = ScopeAnalyzer()
    @ViewState private var overlay = ScopeAnalyzer.Overlay.none

    var body: some View {
        let picW = max(200, min(width, (height - 40) * 0.6 * 16 / 9)), picH = (picW * 9 / 16).rounded()
        VStack(spacing: 8) {
            ZStack {
                Color.black
                if still, let img = stillFrame?.picture {
                    Image(decorative: img, scale: 1).resizable().frame(width: picW, height: picH)
                }
                if windowShown {
                    MonitorView(fps: CCUWindow.maxTileFPS, onActiveChange: { [weak input] in input?.setInputTileVisible($0) }) { [weak input] in input?.monitorFrame() }
                        .frame(width: picW, height: picH).clipped()
                }
                if overlay != .none, let img = scopes.overlay {
                    Image(decorative: img, scale: 1).resizable().interpolation(overlay == .falseColor ? .none : .low)
                        .frame(width: picW, height: picH).allowsHitTesting(false)
                }
            }
            .frame(width: picW, height: picH)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.12)))
            HStack(spacing: 6) {
                overlayKey("FALSE COLOR", .falseColor, L("폴스 컬러: 밝기를 색으로 (보라 = 0 · 초록 = 18% 회색 · 분홍 = 피부 · 빨강 = 클립)"))
                overlayKey("ZEBRA", .zebra, L("제브라: 95 IRE 이상에 줄무늬"))
                overlayKey("PEAKING", .peaking, L("포커스 피킹: 초점이 맞은 윤곽을 주황색으로"))
                Spacer(minLength: 0)
                Text(String(format: "▲ %.1f%%  ▼ %.1f%%", scopes.clipHigh, scopes.clipLow))
                    .font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                    .help(L("클립: 100 IRE 이상 / 0 IRE 이하인 화면 비율"))
            }
            .frame(width: picW)
            let sw = (picW - 8) / 2, sh = max(60, (height - picH - 40 - 8) / 2)
            VStack(spacing: 8) {
                let st = still ? stillFrame?.scopes : nil
                HStack(spacing: 8) { pane("WAVEFORM", st?.wave ?? scopes.waveform).frame(width: sw, height: sh); pane("VECTORSCOPE", st?.vector ?? scopes.vector).frame(width: sw, height: sh) }
                HStack(spacing: 8) { pane("RGB PARADE", st?.parade ?? scopes.parade).frame(width: sw, height: sh); pane("HISTOGRAM", st?.hist ?? scopes.histogram).frame(width: sw, height: sh) }
            }
        }
        .frame(width: width, alignment: .top)
        .onAppear { scopes.source = .input(input.id); if windowShown { scopes.start(engine) } }
        .onDisappear { scopes.stop() }
        .onChange(of: input.id) { scopes.source = .input(input.id) }
        .onChange(of: windowShown) { if windowShown { scopes.start(engine) } else { scopes.stop() } }
    }

    /// Snapshot only: one frame of the input and its scopes, made once while rendering.
    private var stillFrame: (picture: CGImage?, scopes: ScopeAnalyzer.Result?)? {
        guard still, let pb = input.monitorFrame() else { return nil }
        let ci = CIImage(cvPixelBuffer: pb)
        return (CIContext().createCGImage(ci, from: ci.extent), ScopeAnalyzer.analyze(pb, gain: 1.5))
    }

    private func overlayKey(_ t: String, _ m: ScopeAnalyzer.Overlay, _ help: String) -> some View {
        let on = overlay == m
        return Button {
            overlay = on ? .none : m
            scopes.overlayMode = overlay
        } label: {
            Text(t).font(.system(size: 10, weight: .heavy)).foregroundColor(on ? .black : .white).lineLimit(1).fixedSize()
                .padding(.horizontal, 10).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 4).fill(on ? CCURCPView.orange : CCURCPView.keyBG))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func pane(_ title: String, _ img: CGImage?) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black
            if let img { Image(decorative: img, scale: 1).resizable().frame(maxWidth: .infinity, maxHeight: .infinity) }
            Text(title).font(.system(size: 8, weight: .heavy)).foregroundColor(.secondary).padding(4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.06)))
    }
}

// MARK: - knob

/// Paint knob: drag up / down (1 step per 3 pt; COARSE 4 steps), double-click = 0. No scroll wheel (no accidental
/// change on air).
struct RCPKnob: View {
    let control: RCPControl
    let color: Color
    var zero: Int64 = 0
    var coarse = false
    let set: (Int64) -> Void
    @ViewState private var start: (index: Int, value: Int64)?

    var body: some View {
        let vals = control.values
        let t = control.current.flatMap { RCPQuick.position($0, in: vals) } ?? 0.5
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(white: 0.26), Color(white: 0.1)], startPoint: .top, endPoint: .bottom))
            Circle().strokeBorder(control.supported ? color.opacity(0.9) : Color.white.opacity(0.15), lineWidth: 2.5)
            Rectangle().fill(control.supported ? color : Color.white.opacity(0.3)).frame(width: 2.5, height: 10).offset(y: -12)
                .rotationEffect(.degrees(-135 + 270 * t))
        }
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 1).onChanged { d in
            guard control.supported, !vals.isEmpty, let cur = control.current else { return }
            let s = start ?? (vals.firstIndex(of: cur) ?? vals.count / 2, cur)
            if start == nil { start = s }
            let steps = Int((-d.translation.height / 3).rounded()) * (coarse ? 4 : 1)
            let i = max(0, min(vals.count - 1, s.index + steps))
            if vals[i] != cur { set(vals[i]) }
        }.onEnded { _ in start = nil })
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            if control.supported, control.values.contains(zero) { set(zero) }
        })
    }
}

// MARK: - joystick

/// The joystick: push up / pull down = IRIS (the knob shows where the iris is, top = open), turn the ring or
/// scroll over it = M.BLACK. COARSE moves 4 steps at a time.
struct RCPJoystick: View {
    let iris: RCPControl
    let masterBlack: RCPControl
    let irisEnabled: Bool
    let coarse: Bool
    let setIris: (Int64) -> Void
    let setBlack: (Int64) -> Void
    @ViewState private var irisStart: Int?
    @ViewState private var ringAngle: Double?
    @ViewState private var ringIndex: Int?

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height), r = s / 2
            let pos = iris.current.flatMap { RCPQuick.position($0, in: iris.values) } ?? 0.5
            let mbt = masterBlack.current.flatMap { RCPQuick.position($0, in: masterBlack.values) } ?? 0.5
            ZStack {
                // ring = M.BLACK
                Circle().strokeBorder(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.14)], startPoint: .top, endPoint: .bottom), lineWidth: 16)
                Circle().trim(from: 0, to: 0.75).stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 3))
                    .rotationEffect(.degrees(135)).padding(8)
                Circle().trim(from: 0, to: 0.75 * mbt).stroke(masterBlack.supported ? CCURCPView.lcd : Color.clear, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135)).padding(8)
                // gate
                Capsule().fill(Color.black).frame(width: 18, height: s - 44)
                // the stick
                Circle().fill(RadialGradient(colors: [Color(white: 0.5), Color(white: 0.16)], center: .init(x: 0.4, y: 0.3), startRadius: 2, endRadius: 30))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.25)))
                    .overlay(Circle().fill(irisEnabled ? CCURCPView.orange : Color.gray).frame(width: 8, height: 8))
                    .frame(width: 44, height: 44)
                    .offset(y: CGFloat((0.5 - pos)) * (s - 88))
                    .opacity(iris.supported ? 1 : 0.4)
            }
            .frame(width: s, height: s)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { d in
                let dx0 = d.startLocation.x - r, dy0 = d.startLocation.y - r
                if (dx0 * dx0 + dy0 * dy0).squareRoot() > r - 18 {
                    ring(d, r)
                } else {
                    guard irisEnabled, !iris.values.isEmpty else { return }
                    let st = irisStart ?? iris.current.flatMap { iris.values.firstIndex(of: $0) } ?? 0
                    if irisStart == nil { irisStart = st }
                    let steps = Int((-d.translation.height / 6).rounded()) * (coarse ? 4 : 1)
                    let i = max(0, min(iris.values.count - 1, st + steps))
                    if iris.values[i] != iris.current { setIris(iris.values[i]) }
                }
            }.onEnded { _ in irisStart = nil; ringAngle = nil; ringIndex = nil })
            .background(ScrollWheelCatcher { dy in black(by: dy > 0 ? 1 : -1) })
        }
    }

    private func ring(_ d: DragGesture.Value, _ r: CGFloat) {
        guard masterBlack.supported, !masterBlack.values.isEmpty else { return }
        let a = atan2(Double(d.location.y - r), Double(d.location.x - r)) * 180 / .pi
        let a0 = ringAngle ?? atan2(Double(d.startLocation.y - r), Double(d.startLocation.x - r)) * 180 / .pi
        if ringAngle == nil { ringAngle = a0; ringIndex = masterBlack.current.flatMap { masterBlack.values.firstIndex(of: $0) } ?? masterBlack.values.count / 2 }
        var delta = a - a0
        if delta > 180 { delta -= 360 } else if delta < -180 { delta += 360 }
        let steps = Int((delta / 6).rounded()) * (coarse ? 4 : 1)   // clockwise = more
        let i = max(0, min(masterBlack.values.count - 1, (ringIndex ?? 0) + steps))
        if masterBlack.values[i] != masterBlack.current { setBlack(masterBlack.values[i]) }
    }

    private func black(by n: Int) {
        guard masterBlack.supported, let cur = masterBlack.current, let i = masterBlack.values.firstIndex(of: cur) else { return }
        let j = max(0, min(masterBlack.values.count - 1, i + n * (coarse ? 4 : 1)))
        if masterBlack.values[j] != cur { setBlack(masterBlack.values[j]) }
    }
}

/// Scroll-wheel ticks over this view (clicks and drags pass through to the SwiftUI view above).
struct ScrollWheelCatcher: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> CatchView { let v = CatchView(); v.onScroll = onScroll; return v }
    func updateNSView(_ v: CatchView, context: Context) { v.onScroll = onScroll }

    final class CatchView: NSView {
        var onScroll: ((CGFloat) -> Void)?
        private var monitor: Any?
        private var acc: CGFloat = 0

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] ev in
                guard let self, let w = self.window, ev.window === w else { return ev }
                let p = self.convert(ev.locationInWindow, from: nil)
                guard self.bounds.contains(p) else { return ev }
                self.acc += ev.scrollingDeltaY * (ev.hasPreciseScrollingDeltas ? 0.1 : 1)
                while abs(self.acc) >= 1 { let s: CGFloat = self.acc > 0 ? 1 : -1; self.acc -= s; self.onScroll?(s) }
                return nil
            }
        }

        deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
    }
}
