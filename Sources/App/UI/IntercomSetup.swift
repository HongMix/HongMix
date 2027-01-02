import AppKit
import SwiftUI

/// Setting up the intercom: numbers and roles, invitations, where the tally comes from, sound.
struct IntercomSetup: View {
    enum Page: String, CaseIterable, Identifiable {
        case numbers, tally, sound, invite
        var id: String { rawValue }
        var title: String {
            switch self {
            case .numbers: return L("번호와 역할")
            case .tally: return L("탈리")
            case .sound: return L("소리와 화면")
            case .invite: return L("시작과 초대")
            }
        }
        var about: String {
            switch self {
            case .numbers: return L("누가 몇 번인지")
            case .tally: return L("방송 중 신호")
            case .sound: return L("이 맥의 마이크, 폰 화면")
            case .invite: return L("폰에 링크 보내기")
            }
        }
        var next: Page? { Page.allCases.firstIndex(of: self).flatMap { $0 + 1 < Page.allCases.count ? Page.allCases[$0 + 1] : nil } }
    }
    static let size = NSSize(width: 800, height: 680)
    @ObservedObject private var com = IntercomEngine.shared
    @Environment(\.dismiss) private var dismiss
    @ViewState private var page: Page

    init(page: Page) { _page = ViewState(wrappedValue: page) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("인터컴 설정")).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) { Button(L("닫기")) { dismiss() }.buttonStyle(IntercomKey(height: 26)).keyboardShortcut(.cancelAction) }
            }
            HStack(spacing: 8) { ForEach(Array(Page.allCases.enumerated()), id: \.element) { step($0 + 1, $1) } }
            ScrollView {
                Group {
                    switch page {
                    case .numbers: IntercomNumbersPage(com: com)
                    case .invite: IntercomInvitePage(com: com)
                    case .tally: IntercomTallyPage(com: com)
                    case .sound: IntercomSoundPage(com: com)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                foot.frame(maxWidth: .infinity, alignment: .leading)
                if let n = page.next { Button(Lf("다음: %@", n.title)) { page = n }.buttonStyle(IntercomKey(height: 38)) }
                else if com.running { Button(L("인터컴 창 열기")) { dismiss() }.buttonStyle(IntercomKey(fill: IntercomLook.go, text: .white, height: 38)) }
                else { Button(L("인터컴 시작")) { com.start() }.buttonStyle(IntercomKey(fill: IntercomLook.go, text: .white, height: 38)).disabled(com.demo) }
            }
        }
        .padding(18)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(IntercomLook.window).foregroundColor(IntercomLook.text)
        .onAppear { com.linksShown = true; com.makeAddress() }
        .onDisappear { com.linksShown = false }
    }

    private func step(_ n: Int, _ p: Page) -> some View {
        let on = page == p
        return Button { page = p } label: {
            HStack(spacing: 9) {
                Text("\(n)").font(.system(size: 13, weight: .bold)).frame(width: 24, height: 24)
                    .foregroundColor(on ? .white : IntercomLook.dim).background(RoundedRectangle(cornerRadius: 7).fill(on ? IntercomLook.ink : IntercomLook.key))
                VStack(alignment: .leading, spacing: 0) {
                    Text(p.title).font(.system(size: 13, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(p.about).font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.75)
                }
                .foregroundColor(on ? IntercomLook.ink : IntercomLook.dim)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 11).fill(on ? IntercomLook.light : IntercomLook.row)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var foot: some View {
        switch page {
        case .numbers: Toggle(L("폰에서 번호, 역할, 이름 바꾸기 허용"), isOn: Binding(get: { com.room.doc.phoneEdit }, set: { com.setPhoneEdit($0) })).toggleStyle(.switch).tint(IntercomLook.next)
        case .tally: IntercomNote(text: L("ATEM 신호가 끊기면 폰에 “탈리 모름”이 뜹니다. TSL은 마지막 색을 유지합니다"))
        case .sound: IntercomNote(text: L("고른 마이크와 이어폰은 다음에도 그대로입니다"))
        case .invite:
            HStack(spacing: 10) {
                Text((com.running ? "● " : "○ ") + (com.running ? L("인터컴 켜짐") : L("인터컴 꺼짐"))).fontWeight(.semibold).foregroundColor(com.running ? IntercomLook.okText : IntercomLook.dim)
                if com.running { Text(Lf("접속한 폰 %@대", "\(com.room.connected.filter { com.room.live($0) }.count)")).foregroundColor(IntercomLook.dim) }
            }
        }
    }
}

private extension View {
    func card(_ p: CGFloat = 14) -> some View {
        padding(p).frame(maxWidth: .infinity, alignment: .leading).background(RoundedRectangle(cornerRadius: 12).fill(IntercomLook.row))
    }
    func field() -> some View {
        textFieldStyle(.plain).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 11).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 9).fill(IntercomLook.field)).overlay(RoundedRectangle(cornerRadius: 9).stroke(IntercomLook.line))
    }
}

/// One of a few, all in sight.
private struct IntercomChoice<T: Hashable>: View {
    let options: [(T, String)]
    let now: T
    let pick: (T) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { v, t in
                Button { pick(v) } label: {
                    Text(t).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 6)
                        .foregroundColor(v == now ? IntercomLook.ink : IntercomLook.dim).frame(maxWidth: .infinity, minHeight: 28)
                        .background(RoundedRectangle(cornerRadius: 7).fill(v == now ? IntercomLook.light : .clear)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(v == now ? .isSelected : [])
            }
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 10).fill(IntercomLook.field))
    }
}

private struct IntercomNote: View {
    let text: String
    var warn = false
    var body: some View {
        Text(text).font(.system(size: 12)).foregroundColor(warn ? IntercomLook.warn : IntercomLook.dim).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: Numbers and roles

private struct IntercomNumbersPage: View {
    @ObservedObject var com: IntercomEngine
    @ViewState private var editing: UUID?
    @ViewState private var adding: IntercomSeatEditor.New?
    @ViewState private var picked: Set<UUID>?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                IntercomBadge(text: "")
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("감독")).font(.system(size: 14, weight: .semibold))
                    Text(L("이 맥")).font(.system(size: 12)).foregroundColor(IntercomLook.dim)
                }
                Spacer(minLength: 4)
                chip(L("모든 번호의 탈리"))
            }
            .card(8)
            ForEach(com.room.doc.seats) { s in
                if editing == s.id { editor(IntercomSeatEditor(com: com, seat: s, done: { editing = nil })) } else { row(s) }
            }
            if let n = adding { editor(IntercomSeatEditor(com: com, seat: nil, new: n, done: { adding = nil })).id(n) }
            if let p = picked { inputs(p) }
            if adding == nil, picked == nil {
                HStack(spacing: 8) {
                    Button(L("번호 추가")) { editing = nil; adding = .number }.buttonStyle(IntercomKey(fill: IntercomLook.go, text: .white, height: 38))
                    if !com.openInputs.isEmpty {
                        Button(L("입력에서 한꺼번에 만들기")) { editing = nil; picked = Set(com.openInputs.filter(\.camera).map(\.input.id)) }.buttonStyle(IntercomKey(height: 38))
                    }
                    Button(L("역할만 추가")) { editing = nil; adding = .role }.buttonStyle(IntercomKey(height: 38))
                }
            }
        }
    }

    private func editor(_ e: IntercomSeatEditor) -> some View {
        e.padding(12).background(RoundedRectangle(cornerRadius: 12).fill(IntercomLook.row)).overlay(RoundedRectangle(cornerRadius: 12).stroke(IntercomLook.dim))
    }
    private func chip(_ t: String) -> some View {
        Text(t).font(.system(size: 12, weight: .medium)).foregroundColor(IntercomLook.dim).lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, 9).padding(.vertical, 5).background(RoundedRectangle(cornerRadius: 7).fill(IntercomLook.key))
    }

    /// Which inputs get a number: the cameras are ticked, graphics and the like only offered.
    private func inputs(_ p: Set<UUID>) -> some View {
        let open = com.openInputs, n = open.filter { p.contains($0.input.id) }.count
        return VStack(alignment: .leading, spacing: 6) {
            Text(L("번호를 만들 입력을 고르세요. 카메라는 미리 골라 두었습니다.")).fixedSize(horizontal: false, vertical: true)
            ForEach(open, id: \.input.id) { o in
                Toggle(isOn: Binding(get: { p.contains(o.input.id) }, set: { on in if on { picked?.insert(o.input.id) } else { picked?.remove(o.input.id) } })) {
                    Text(verbatim: "\(o.number) · \(o.input.name)").lineLimit(1)
                }
            }
            HStack {
                Button(Lf("번호 %@개 만들기", "\(n)")) { com.addFromInputs(p); picked = nil }.buttonStyle(IntercomKey(fill: IntercomLook.go, text: .white)).disabled(n == 0)
                Button(L("취소")) { picked = nil }.buttonStyle(IntercomKey())
            }
        }
        .card()
    }

    private func row(_ s: IntercomSeat) -> some View {
        let p = com.room.person(on: s.id), here = p.map { com.room.live($0) } ?? false, lost = com.room.lost(p)
        return HStack(spacing: 12) {
            IntercomBadge(text: s.number.map(String.init) ?? "", fill: lost ? IntercomLook.lost : IntercomLook.color(com.room.tally(s.id)))
            VStack(alignment: .leading, spacing: 1) {
                Text(s.role).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                let sub = [s.name, s.director ? L("감독 권한") : ""].filter { !$0.isEmpty }.joined(separator: " · ")
                if !sub.isEmpty { Text(sub).font(.system(size: 12)).foregroundColor(IntercomLook.dim).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            chip(IntercomSources.name(s.source, com)).frame(maxWidth: 260, alignment: .trailing)
            Text(here ? L("연결됨") : lost ? L("연결 끊김") : L("미접속")).font(.system(size: 12, weight: .semibold))
                .foregroundColor(here ? IntercomLook.okText : lost ? IntercomLook.warn : IntercomLook.dim).fixedSize()
            Button(L("편집")) { adding = nil; picked = nil; editing = s.id }.buttonStyle(IntercomKey()).fixedSize()
        }
        .card(8)
    }
}

/// Where a tally can come from, for pickers.
enum IntercomSources {
    @MainActor static var kinds: [(String, String)] { [("input", "HongMix"), ("atem", "ATEM"), ("tsl", "TSL"), ("manual", L("번호만"))] }
    @MainActor static func inputs(_ com: IntercomEngine) -> some View {
        ForEach(Array((com.engine?.inputs ?? []).enumerated()), id: \.element.id) { k, i in Text(verbatim: "\(k + 1) · \(i.name)").tag(Optional(i.id)) }
    }
    @MainActor @ViewBuilder static func atem<T: Hashable>(_ com: IntercomEngine, now: Int?, tag: @escaping (Int) -> T) -> some View {
        let l = com.atem.session.inputs
        if let n = now, !l.contains(where: { $0.id == n }) { Text(verbatim: "\(n)").tag(tag(n)) }
        ForEach(l, id: \.id) { Text(verbatim: "\($0.id) · \($0.name)").tag(tag($0.id)) }
    }
    @MainActor static func name(_ s: IntercomSource, _ com: IntercomEngine) -> String {
        switch s {
        case .input(let id):
            guard let e = com.engine, let i = e.input(withID: id) else { return L("입력이 삭제됨 · 탈리 모름") }
            return Lf("HongMix 입력 %@ · %@", "\(e.number(ofID: id))", i.name)
        case .atem(let n): return "ATEM \(n)" + (com.atem.session.names[n].map { " · " + $0 } ?? "")
        case .tsl(let n): return "TSL \(n)" + (com.tsl.tallies[n].map { $0.text.isEmpty ? "" : " · " + $0.text } ?? "")
        case .manual: return L("번호만 (Companion)")
        }
    }
}

/// One seat: number, role, name, rights, tally source. `seat` nil = a new one.
struct IntercomSeatEditor: View {
    enum New: Hashable { case number, role }
    @ObservedObject var com: IntercomEngine
    let seat: IntercomSeat?
    let done: () -> Void
    @ViewState private var number: String
    @ViewState private var role: String
    @ViewState private var name: String
    @ViewState private var director: Bool
    @ViewState private var kind: String
    @ViewState private var input: UUID?
    @ViewState private var ref: String
    @ViewState private var problem = ""
    @ViewState private var askDelete = false

    init(com: IntercomEngine, seat: IntercomSeat?, new: New = .number, done: @escaping () -> Void) {
        self.com = com; self.seat = seat; self.done = done
        let taken = Set(com.room.doc.seats.compactMap(\.number)), first = new == .role ? nil : (1...999).first { !taken.contains($0) }
        _number = ViewState(wrappedValue: (seat == nil ? first : seat?.number).map(String.init) ?? "")
        _role = ViewState(wrappedValue: seat?.role ?? "")
        _name = ViewState(wrappedValue: seat?.name ?? "")
        _director = ViewState(wrappedValue: seat?.director ?? false)
        var k = "manual", i: UUID?, r = ""
        switch seat?.source ?? .manual {
        case .input(let id): k = "input"; i = id
        case .atem(let n): k = "atem"; r = "\(n)"
        case .tsl(let n): k = "tsl"; r = "\(n)"
        case .manual: if seat == nil, new == .number { k = "input"; i = (com.openInputs.first(where: \.camera) ?? com.openInputs.first)?.input.id }
        }
        _kind = ViewState(wrappedValue: k)
        _input = ViewState(wrappedValue: i)
        _ref = ViewState(wrappedValue: r)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                box(L("번호")) { TextField("", text: $number, prompt: Text(L("없음"))) }.frame(width: 82)
                box(L("역할")) { TextField("", text: $role, prompt: Text(L("예: 골 밑, 지미집, 음향"))) }
                box(L("이름 (폰에서 적어도 됩니다)")) { TextField("", text: $name) }
            }
            HStack(spacing: 10) {
                Text(L("탈리")).font(.system(size: 12)).foregroundColor(IntercomLook.dim)
                IntercomChoice(options: IntercomSources.kinds, now: kind) { kind = $0 }
                source.frame(width: 190, alignment: .leading)
            }
            HStack(spacing: 8) {
                Toggle(L("감독 권한 (모든 탈리 보기, 따로 말하기)"), isOn: $director).toggleStyle(.switch).tint(IntercomLook.next).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if seat != nil { Button(L("삭제")) { askDelete = true }.buttonStyle(IntercomKey(text: Color(red: 1, green: 0.45, blue: 0.45))) }
                Button(L("취소"), action: done).buttonStyle(IntercomKey())
                Button(seat == nil ? L("추가") : L("저장"), action: save).buttonStyle(IntercomKey(fill: IntercomLook.go, text: .white)).keyboardShortcut(.defaultAction)
            }
            if !problem.isEmpty { Text(problem).font(.system(size: 13, weight: .semibold)).foregroundColor(IntercomLook.warn).fixedSize(horizontal: false, vertical: true) }
        }
        .onChange(of: number) { _, _ in problem = "" }
        .alert(L("이 번호를 삭제할까요?"), isPresented: $askDelete) {
            Button(L("삭제"), role: .destructive) { if let s = seat { com.remove(s.id) }; done() }
            Button(L("취소"), role: .cancel) {}
        } message: { Text(L("이 번호의 초대 링크도 더 이상 쓸 수 없습니다.")) }
    }

    @ViewBuilder private var source: some View {
        switch kind {
        case "input":
            Picker("", selection: $input) {
                Text(L("고르세요")).tag(UUID?.none)
                IntercomSources.inputs(com)
            }
            .labelsHidden()
        case "atem":
            if com.atem.session.inputs.isEmpty { TextField("", text: $ref, prompt: Text(L("ATEM 입력 번호"))).field() }
            else {
                Picker("", selection: $ref) {
                    Text(L("고르세요")).tag("")
                    IntercomSources.atem(com, now: Int(ref)) { "\($0)" }
                }
                .labelsHidden()
            }
        case "tsl": TextField("", text: $ref, prompt: Text(L("TSL 주소 번호"))).field()
        default: IntercomNote(text: L("Companion 또는 수동"))
        }
    }

    private func box<V: View>(_ t: String, @ViewBuilder _ v: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(t).font(.system(size: 12)).foregroundColor(IntercomLook.dim).lineLimit(1).minimumScaleFactor(0.8)
            v().field().accessibilityLabel(t)
        }
    }

    private func save() {
        let n = number.trimmingCharacters(in: .whitespaces)
        var s = seat ?? IntercomSeat(number: nil, role: "")
        s.number = Int(n)
        if !n.isEmpty && s.number == nil { problem = L("번호를 숫자로 적으세요"); return }
        s.name = IntercomDoc.clean(name)
        s.director = director
        s.role = IntercomDoc.clean(role)
        if s.role.isEmpty { s.role = director ? L("감독") : s.number.map { Lf("카메라 %@", "\($0)") } ?? "" }
        if s.role.isEmpty { problem = L("번호나 역할을 적으세요"); return }
        switch kind {
        case "input": guard let i = input else { problem = L("탈리를 받을 입력을 고르세요"); return }; s.source = .input(i)
        case "atem", "tsl":
            guard let r = Int(ref.trimmingCharacters(in: .whitespaces)), (0...65535).contains(r) else { problem = L("탈리를 받을 입력을 고르세요"); return }
            s.source = kind == "atem" ? .atem(r) : .tsl(r)
        default: s.source = .manual
        }
        do {
            if seat == nil { try com.add(s) } else { try com.update(s) }
            done()
        } catch IntercomRoom.EditError.duplicate { problem = Lf("%@번은 이미 있습니다. 다른 번호를 적으세요", n) }
        catch { problem = L("번호를 숫자로 적으세요") }
    }
}

// MARK: Invitations

private struct IntercomInvitePage: View {
    private enum Kind { case crew, director, one }
    @ObservedObject var com: IntercomEngine
    @ViewState private var kind = Kind.crew
    @ViewState private var one: UUID?
    @ViewState private var copied = ""
    @ViewState private var renew = false
    @ViewState private var renewAll = false
    @ViewState private var own = ""
    @ViewState private var ownBad = false

    private var crew: [IntercomSeat] { com.room.doc.seats.filter { !$0.director } }
    private var seat: IntercomSeat? { crew.first { $0.id == one } ?? crew.first }
    private var link: IntercomLink? {
        switch kind {
        case .crew: return .crew
        case .director: return .director
        case .one: return seat.map { .seat($0.id) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                qr
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 8) {
                        IntercomNote(text: L("누구를 초대할까요"))
                        IntercomChoice(options: [(Kind.crew, L("카메라 모두")), (.director, L("감독")), (.one, L("한 번호만"))], now: kind) { kind = $0 }
                        if kind == .one, !crew.isEmpty {
                            Picker("", selection: Binding(get: { seat?.id }, set: { one = $0 })) {
                                ForEach(crew) { s in Text(label(s)).tag(Optional(s.id)) }
                            }
                            .labelsHidden().accessibilityLabel(L("번호"))
                        }
                        IntercomNote(text: about)
                        if link == nil { IntercomNote(text: L("먼저 번호를 추가하세요."), warn: true) }
                    }
                    .card()
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("앱 설치가 필요 없습니다")).font(.system(size: 13, weight: .bold))
                        IntercomNote(text: L("iPhone과 iPad는 Safari, 갤럭시와 컴퓨터는 Chrome에서 열립니다. 같은 Wi-Fi가 아니어도, LTE에서도 자동으로 연결을 시도합니다."))
                    }
                    .card()
                    HStack(spacing: 10) {
                        IntercomNote(text: L("링크를 받은 사람은 누구나 들어올 수 있습니다. 잘못 보냈으면 새로 만드세요."))
                        Spacer(minLength: 0)
                        Button(L("새 링크")) { renew = true }.buttonStyle(IntercomKey()).disabled(link == nil)
                    }
                    .card()
                }
            }
            if kind != .director, !crew.isEmpty { people }
            if !com.room.blocked.isEmpty {
                HStack {
                    IntercomNote(text: Lf("내보낸 폰 %@대는 다시 들어올 수 없습니다.", "\(com.room.blocked.count)"))
                    Spacer(minLength: 6)
                    Button(L("다시 들어오게 하기")) { com.allowAll() }.buttonStyle(IntercomKey())
                }
                .card()
            }
            DisclosureGroup(L("주소와 모든 링크")) { more.padding(.top, 6) }
        }
        .onAppear { com.begin(); com.checkPage(); own = com.ownPage }
        .alert(L("모든 링크를 새로 만들까요?"), isPresented: $renewAll) {
            Button(L("모든 링크 새로 만들기"), role: .destructive) { com.renewAllLinks(); copied = "" }
            Button(L("취소"), role: .cancel) {}
        } message: { Text(L("지금까지 보낸 링크는 모두 쓸 수 없고, 들어와 있는 사람은 모두 끊어집니다. 새 링크를 다시 보내야 합니다.")) }
        .alert(L("새 링크를 만들까요?"), isPresented: $renew) {
            Button(L("새 링크 만들기"), role: .destructive) { if let l = link { com.renewLink(l) }; copied = "" }
            Button(L("취소"), role: .cancel) {}
        } message: { Text(L("지금 링크로는 더 이상 들어올 수 없고, 그 링크로 들어온 사람은 끊어집니다. 예전 링크를 가진 사람은 듣거나 말할 수 없지만, 문을 두드려 방해할 수는 있습니다. 그것까지 막으려면 “주소와 모든 링크”에서 모든 링크를 새로 만드세요.")) }
    }

    /// Where the phones find the page.
    @ViewBuilder private var address: some View {
        if !com.ownPage.isEmpty {
            if com.pageFound == false { IntercomNote(text: L("적어 둔 주소에서 폰 페이지를 찾지 못했습니다. 아래 “주소와 모든 링크”에서 확인하세요."), warn: true) }
        } else {
            if com.onFixedPage { IntercomNote(text: L("링크 준비됨 · 지금 바로 보내세요. 주소가 바뀌지 않아서 HongMix를 껐다 켜도 이 링크를 계속 씁니다. 팀이 바뀌면 새 링크를 만드세요.")) } else { switch com.tunnel.state {
            case .off, .making:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    TimelineView(.periodic(from: .now, by: 5)) { t in
                        let m = Int(t.date.timeIntervalSince(com.tunnel.since ?? t.date) / 60)
                        IntercomNote(text: (m < 1 ? L("주소 만드는 중입니다.") : Lf("주소 만드는 중 · %@분 지났습니다.", "\(m)")) + " "
                            + L("보통 1분, 길면 몇 분 걸립니다. 다 되면 링크와 QR이 나옵니다. 방송에는 아무 영향이 없습니다."))
                    }
                }
            case .ready: IntercomNote(text: com.pageFound == false ? L("주소는 있는데 페이지가 열리지 않습니다. 인터넷 연결을 확인하세요.") : L("주소 준비됨 · HongMix를 끌 때까지 씁니다"), warn: com.pageFound == false)
            case .limited:
                TimelineView(.periodic(from: .now, by: 10)) { t in
                    let m = max(1, Int(((com.tunnel.next ?? t.date).timeIntervalSince(t.date) / 60).rounded(.up)))
                    IntercomNote(text: Lf("Cloudflare가 지금은 이 네트워크에 새 주소를 주지 않습니다. 짧은 시간에 여러 번 만들면 그렇습니다. 약 %@분 뒤 자동으로 다시 합니다. 방송에는 영향이 없고, 이미 들어온 폰은 그대로 씁니다.", "\(m)"), warn: true)
                }
            case .failed:
                IntercomNote(text: L("주소가 아직 안 됩니다 · 인터넷 연결을 확인하세요. 자동으로 계속 해 봅니다. 방송과 이미 들어온 폰에는 영향이 없습니다."), warn: true)
                if com.tunnel.next == nil { Button(L("주소 다시 만들기")) { com.newAddress() }.buttonStyle(IntercomKey()) }
            case .noProgram: IntercomNote(text: L("주소를 만들 수 없음 · 주소를 만드는 프로그램이 이 HongMix에 없습니다. 아래에 폰 페이지의 주소를 직접 적을 수 있습니다."), warn: true)
            } }
            if com.addressChanged { IntercomNote(text: L("주소가 바뀌었습니다. 아직 안 들어온 사람에게 링크를 다시 보내세요. 들어온 폰은 그대로입니다."), warn: true) }
        }
    }

    private var more: some View {
        VStack(alignment: .leading, spacing: 8) {
            IntercomNote(text: L("비워 두면 HongMix의 폰 페이지를 쓰고, 그 페이지가 안 열릴 때만 임시 주소를 만듭니다. 폰 페이지를 직접 올려 둔 곳이 있으면 그 주소를 끝까지 적으세요. 적은 그대로 쓰므로, 모든 링크를 새로 만들어도 이 주소는 바뀌지 않습니다."))
            HStack {
                TextField("", text: $own, prompt: Text(verbatim: "https://…")).field().onSubmit(setOwn).accessibilityLabel(L("폰 페이지 주소"))
                Button(L("저장"), action: setOwn).buttonStyle(IntercomKey()).disabled(own.trimmingCharacters(in: .whitespaces) == com.ownPage)
            }
            if ownBad { IntercomNote(text: L("https:// 로 시작하는 주소를 적으세요. 다른 주소에서는 폰이 마이크를 쓸 수 없습니다."), warn: true) }
            VStack(alignment: .leading, spacing: 6) {
                Toggle(L("다른 네트워크의 폰과 직접 연결하기"), isOn: Binding(get: { com.doorsOn }, set: { com.setDoors($0) })).toggleStyle(.switch).tint(IntercomLook.next)
                IntercomNote(text: L("LTE나 5G로 들어온 폰이 먼 중계 서버를 거치지 않게 공유기에 연결할 길을 자동으로 엽니다. 인터컴이 켜져 있는 동안만 열고, 초대 링크가 없으면 들어올 수 없습니다. 끄면 중계 서버를 거칠 수 있고 딜레이가 길어집니다."))
                switch com.doorsOn ? com.doorState : .off {
                case .off: EmptyView()
                case .asking: IntercomNote(text: L("공유기에 확인하는 중입니다."))
                case .open: IntercomNote(text: L("준비됨 · 공유기가 직접 연결을 지원합니다."))
                case .silent: IntercomNote(text: L("이 공유기는 자동으로 길을 열어 주지 않습니다. 인터컴은 그대로 되고, 일부 폰은 중계 서버를 거칩니다. 공유기 설정에서 UPnP를 켜면 될 수 있습니다."), warn: true)
                case .inside: IntercomNote(text: L("공유기 앞에 공유기가 하나 더 있어 길을 열 수 없습니다. 인터컴은 그대로 되고, 일부 폰은 중계 서버를 거칩니다."), warn: true)
                }
                if !com.relayPlace.isEmpty { IntercomNote(text: Lf("직접 연결이 안 되는 폰은 무료 중계 서버를 씁니다. 지금 가장 빠른 곳: %@ (자동 선택)", com.relayPlace)) }
            }
            .padding(.vertical, 6)
            Button(L("모든 링크 새로 만들기")) { renewAll = true }.buttonStyle(IntercomKey())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func setOwn() { ownBad = !com.setOwnPage(own); if !ownBad { own = com.ownPage; com.checkPage() } }

    private var about: String {
        switch kind {
        case .crew: return L("이 링크 하나를 모두에게 보내세요. 폰에서 자기 번호를 누르고 들어옵니다. 이 링크로는 감독이 될 수 없습니다.")
        case .director: return L("감독에게만 보내세요. 모든 번호의 탈리를 보고, 한 명씩 또는 모두에게 말할 수 있습니다. 이 맥에서 쓰는 감독은 링크가 필요 없습니다.")
        case .one: return L("이 링크는 고른 번호로 바로 들어갑니다.")
        }
    }

    private func label(_ s: IntercomSeat) -> String { [s.number.map(String.init) ?? "", s.role].filter { !$0.isEmpty }.joined(separator: " · ") }

    /// The code when there is something behind it, else why not.
    private var qr: some View {
        let url = com.running ? link.map { com.link($0) } ?? "" : ""
        return VStack(spacing: 12) {
            if !url.isEmpty, let img = QRInvite.image(url) {
                Image(nsImage: img).interpolation(.none).resizable().frame(width: 210, height: 210).padding(8)
                    .background(RoundedRectangle(cornerRadius: 12).fill(.white)).accessibilityLabel(L("초대 QR 코드"))
                Text(L("폰 카메라로 비추고 뜨는 링크를 누르세요")).font(.system(size: 13, weight: .semibold)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url, forType: .string)
                    copied = url
                } label: { Text(copied == url ? L("복사됨") : L("링크 복사")).frame(maxWidth: .infinity) }
                    .buttonStyle(IntercomKey(fill: IntercomLook.go, text: .white, height: 38))
            } else {
                Image(systemName: "qrcode").font(.system(size: 64)).foregroundColor(IntercomLook.line).frame(height: 150).accessibilityHidden(true)
                if !com.running { IntercomNote(text: L("폰은 인터컴이 시작된 뒤에 들어올 수 있습니다."), warn: true) }
            }
            if com.running { address }
        }
        .frame(width: 246).card()
        .frame(width: 274)
    }

    /// Who came in, who is missing.
    private var people: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Lf("접속한 카메라 %@ / %@", "\(crew.filter { here($0) }.count)", "\(crew.count)")).font(.subheadline.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(crew) { s in
                    HStack(spacing: 6) {
                        Image(systemName: here(s) ? "checkmark.circle.fill" : "circle.dotted").foregroundColor(here(s) ? IntercomLook.okText : IntercomLook.dim)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(label(s)).lineLimit(1)
                            Text(here(s) ? L("접속됨") : L("기다리는 중")).font(.caption).foregroundColor(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(8).background(RoundedRectangle(cornerRadius: 9).fill(IntercomLook.row))
                    .help(label(s)).accessibilityElement(children: .combine)
                }
            }
        }
    }
    private func here(_ s: IntercomSeat) -> Bool { com.room.person(on: s.id).map { com.room.live($0) } ?? false }
}

// MARK: Tally

private struct IntercomTallyPage: View {
    @ObservedObject var com: IntercomEngine
    @AppStorage(IntercomEngine.atemKey) private var address = ""
    @AppStorage(IntercomEngine.atemOnKey) private var atemOn = false
    @AppStorage(IntercomEngine.atemMEKey) private var me = 0
    @AppStorage(IntercomEngine.tslOnKey) private var tslOn = false
    @AppStorage(IntercomEngine.tslPortKey) private var tslPort = 5727
    @AppStorage(IntercomEngine.tslOrderKey) private var redSecond = false
    @AppStorage(IntercomEngine.tslSilentKey) private var silentUnknown = false
    @ViewState private var typed = ""
    @ViewState private var port = ""
    @ViewState private var problem = ""
    @ViewState private var atemOpen = false
    @ViewState private var tslOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("번호마다 방송 중 신호를 어디서 가져올지 고르세요. 섞어 써도 됩니다.")).fixedSize(horizontal: false, vertical: true)
            if com.room.doc.seats.isEmpty { IntercomNote(text: L("먼저 번호를 추가하세요."), warn: true) }
            ForEach(com.room.doc.seats) { IntercomTallyRow(com: com, seat: $0) }
            HStack(alignment: .top, spacing: 8) {
                link(L("Blackmagic ATEM"), atemOn ? atemShort : L("꺼짐"), good: atemOn && com.atem.state == .ready, wanted: used { if case .atem = $0 { return true }; return false } && !atemOn, L("IP 주소"), $atemOpen) { atem }
                TimelineView(.periodic(from: .now, by: 5)) { _ in link(L("다른 스위처 (TSL)"), !tslOn ? L("꺼짐") : com.tsl.problem ?? (com.tsl.quiet.map(IntercomLook.lastSignal) ?? L("기다리는 중")), good: tslOn && com.tsl.problem == nil && (com.tsl.quiet ?? 99) < 60, wanted: used { if case .tsl = $0 { return true }; return false } && !tslOn, L("TSL 설정"), $tslOpen) { tsl } }
            }
        }
        .onAppear { typed = address; port = "\(tslPort)" }
    }

    private func used(_ f: (IntercomSource) -> Bool) -> Bool { com.room.doc.seats.contains { f($0.source) } }

    private func link<V: View>(_ title: String, _ word: String, good: Bool, wanted: Bool, _ key: String, _ open: Binding<Bool>, @ViewBuilder _ more: @escaping () -> V) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .bold))
                Text(wanted ? L("꺼짐 · 이 신호를 쓰는 번호가 있습니다") : word).font(.system(size: 12)).foregroundColor(good ? IntercomLook.okText : wanted ? IntercomLook.warn : IntercomLook.dim).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button(key) { open.wrappedValue = true }.buttonStyle(IntercomKey())
                .popover(isPresented: open) { more().padding(16).frame(width: 440).background(IntercomLook.window) }
        }
        .card(12)
    }
    private var atemShort: String {
        switch com.atem.state {
        case .off, .connecting: return L("ATEM에 연결 중")
        case .ready: return L("연결됨 · 탈리만 읽습니다")
        case .silent: return L("신호 없음 · 자동으로 다시 연결합니다")
        case .full: return L("ATEM에 연결된 프로그램이 너무 많습니다")
        }
    }

    private var atem: some View {
        VStack(alignment: .leading, spacing: 8) {
            IntercomNote(text: L("탈리만 읽습니다. 스위처를 바꾸지 않습니다"))
            HStack {
                TextField("", text: $typed, prompt: Text(L("ATEM의 IP 주소"))).field().frame(width: 200).onSubmit(connect)
                if atemOn { Button(L("ATEM 연결 해제")) { atemOn = false; com.applyLinks() }.buttonStyle(IntercomKey()) }
                else { Button(L("ATEM 연결"), action: connect).buttonStyle(IntercomKey(fill: IntercomLook.go, text: .white)) }
                Spacer(minLength: 0)
            }
            if !problem.isEmpty { IntercomNote(text: problem, warn: true) }
            if atemOn {
                IntercomNote(text: atemWord, warn: com.atem.state != .ready)
                if com.atem.state == .ready {
                    Picker(L("탈리로 볼 M/E"), selection: $me) {
                        Text(L("스위처가 알려 주는 대로 (전체)")).tag(0)
                        ForEach(1...max(com.atem.session.mixEffects, me, 1), id: \.self) { Text("M/E \($0)").tag($0) }
                    }
                    .fixedSize()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var atemWord: String {
        switch com.atem.state {
        case .off, .connecting: return L("ATEM에 연결 중")
        case .ready: return L("연결됨 · 입력 이름을 불러왔습니다")
        case .silent: return L("ATEM 신호 없음 · 탈리 모름. 말하기는 계속 됩니다. 자동으로 다시 연결합니다")
        case .full: return L("ATEM에 연결된 프로그램이 너무 많습니다. 하나를 닫으면 자동으로 연결합니다")
        }
    }

    private func connect() {
        let a = typed.trimmingCharacters(in: .whitespaces)
        guard !a.isEmpty else { problem = L("IP 주소를 먼저 넣으세요"); return }
        problem = ""
        address = a
        atemOn = true
        com.applyLinks()
    }

    private var tsl: some View {
        VStack(alignment: .leading, spacing: 8) {
            IntercomNote(text: L("스위처나 라우터가 보내는 TSL 탈리(3.1, 4, 5)를 받습니다. 그 장비에서 이 맥의 주소와 아래 포트로 보내세요. UDP와 TCP 둘 다 됩니다."))
            HStack {
                Toggle(L("TSL 받기"), isOn: $tslOn).onChange(of: tslOn) { _, _ in setPort() }
                Text(L("포트"))
                TextField("", text: $port).field().frame(width: 80).onSubmit(setPort)
                Spacer(minLength: 0)
            }
            Picker(L("탈리 1번 신호"), selection: $redSecond) {
                Text(L("방송 중 (빨강)")).tag(false)
                Text(L("다음 (초록)")).tag(true)
            }
            .fixedSize()
            .onChange(of: redSecond) { _, _ in com.applyLinks() }
            .help(L("방송 중과 다음이 서로 바뀌어 보이면 여기를 바꾸세요 (TSL 3.1)"))
            Toggle(isOn: $silentUnknown) { Text(L("신호가 30초 끊기면 탈리 모름으로 (계속 신호를 보내는 스위처만)")).fixedSize(horizontal: false, vertical: true) }
                .onChange(of: silentUnknown) { _, _ in com.applyLinks() }
            if tslOn {
                if let p = com.tsl.problem { IntercomNote(text: p, warn: true) }
                else if com.tsl.tallies.isEmpty { IntercomNote(text: L("받을 준비가 되었습니다. 아직 온 탈리가 없습니다")) }
                else { IntercomNote(text: Lf("받은 주소: %@", com.tsl.tallies.keys.sorted().prefix(20).map(String.init).joined(separator: ", "))) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func setPort() {
        guard let p = Int(port.trimmingCharacters(in: .whitespaces)), (1...65535).contains(p) else { port = "\(tslPort)"; return }
        tslPort = p
        com.applyLinks()
    }
}

/// One number: which of the four, and which input or address there. Takes effect at once.
private struct IntercomTallyRow: View {
    @ObservedObject var com: IntercomEngine
    let seat: IntercomSeat
    @ViewState private var typed = ""

    private var kind: String {
        switch seat.source { case .input: return "input"; case .atem: return "atem"; case .tsl: return "tsl"; case .manual: return "manual" }
    }
    private func set(_ s: IntercomSource) { var x = seat; x.source = s; try? com.update(x) }
    /// The first guess is the input with the same number.
    private func pick(_ k: String) {
        guard k != kind else { return }
        let n = seat.number ?? 1, l = com.engine?.inputs ?? []
        switch k {
        case "input": if let i = l.indices.contains(n - 1) ? l[n - 1] : l.first { set(.input(i.id)) }
        case "atem": set(.atem(n))
        case "tsl": set(.tsl(n)); typed = "\(n)"
        default: set(.manual)
        }
    }

    var body: some View {
        let t = com.room.tally(seat.id)
        HStack(spacing: 10) {
            IntercomBadge(text: seat.number.map(String.init) ?? "", fill: IntercomLook.color(t), size: 42)
            Text(seat.role).font(.system(size: 14, weight: .semibold)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).help(seat.role)
            IntercomChoice(options: IntercomSources.kinds, now: kind, pick: pick).frame(width: 324)
            source.frame(width: 164)
            Text(t == .unknown ? L("모름") : IntercomLook.word(t)).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundColor(t == .program ? Color(red: 1, green: 0.42, blue: 0.42) : t == .preview ? IntercomLook.okText : IntercomLook.dim).frame(width: 62, alignment: .trailing)
        }
        .card(8)
        .onAppear { if case .tsl(let n) = seat.source { typed = "\(n)" } }
    }

    @ViewBuilder private var source: some View {
        switch seat.source {
        case .input(let id):
            Picker("", selection: Binding(get: { Optional(id) }, set: { if let i = $0 { set(.input(i)) } })) {
                if com.engine?.input(withID: id) == nil { Text(L("입력이 삭제됨")).tag(Optional(id)) }
                IntercomSources.inputs(com)
            }
            .labelsHidden()
        case .atem(let n):
            Picker("", selection: Binding(get: { n }, set: { set(.atem($0)) })) {
                if com.atem.session.inputs.isEmpty { ForEach(Array(Set(1...20).union([n])).sorted(), id: \.self) { Text(Lf("입력 %@", "\($0)")).tag($0) } }
                else { IntercomSources.atem(com, now: n) { $0 } }
            }
            .labelsHidden()
        case .tsl(let n):
            HStack(spacing: 6) {
                Text(L("주소")).font(.system(size: 12)).foregroundColor(IntercomLook.dim)
                TextField("", text: $typed).field().accessibilityLabel(L("TSL 주소 번호"))
                    .onChange(of: typed) { _, v in if let k = Int(v.trimmingCharacters(in: .whitespaces)), (0...65535).contains(k), k != n { set(.tsl(k)) } }
            }
        case .manual:
            Picker("", selection: Binding(get: { com.manualTally(seat.id) }, set: { com.setManual(seat.id, $0) })) {
                ForEach([IntercomTally.program, .preview, .idle, .unknown], id: \.self) { Text(IntercomLook.word($0)).tag($0) }
            }
            .labelsHidden().help(L("Companion의 IntercomTally 버튼이나 여기서 바꿉니다"))
        }
    }
}

// MARK: Sound

private struct IntercomSoundPage: View {
    @ObservedObject var com: IntercomEngine
    @AppStorage(IntercomAudio.inputKey) private var mic = ""
    @AppStorage(IntercomAudio.outputKey) private var out = ""
    @AppStorage(IntercomAudio.inputChannelsKey) private var micCh = ""
    @AppStorage(IntercomAudio.outputChannelsKey) private var outCh = ""
    @AppStorage(IntercomAudio.programBusKey) private var programBus = 0
    @AppStorage(IntercomAudio.micVolumeKey) private var micVol = IntercomRoom.unity
    @AppStorage(IntercomAudio.outVolumeKey) private var outVol = IntercomRoom.unity
    @AppStorage(IntercomEngine.pictureSizeKey) private var height = 0
    @AppStorage(IntercomEngine.pictureRateKey) private var kbps = 0
    @AppStorage(IntercomEngine.pictureOffKey) private var pictureOff = false
    @AppStorage(IntercomEngine.pictureDirectorsKey) private var directorsOnly = false
    @ViewState private var mics: [(uid: String, name: String)] = []
    @ViewState private var outs: [AudioOutputDevice] = []
    @ViewState private var micChannels = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("마이크")).font(.system(size: 13, weight: .bold))
                    Picker("", selection: $mic) {
                        choices(mics, mic, L("맥의 기본 입력"))
                        Section("Audio Mixer") { ForEach(0..<AudioMixer.busCount, id: \.self) { b in Text(com.busName(b)).tag("bus:\(b)") } }
                    }
                    .labelsHidden().accessibilityLabel(L("마이크"))
                    .onChange(of: mic) { _, _ in micCh = ""; countChannels(); com.audio.devicesChanged() }
                    if micChannels > 1 { channels($micCh, micChannels, standard: AudioChannelPick(first: 0, mono: true)) }
                    if IntercomAudio.bus(mic) != nil { IntercomNote(text: L("말하기 버튼을 누르는 동안 이 버스의 소리가 폰으로 갑니다.")) }
                    IntercomNote(text: com.audio.micProblem ?? L("말해 보세요. 초록색 레벨이 움직이면 정상입니다."), warn: com.audio.micProblem != nil)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4).fill(IntercomLook.key)
                            RoundedRectangle(cornerRadius: 4).fill(IntercomLook.next).frame(width: g.size.width * CGFloat(min(1, com.level.squareRoot())))
                        }
                    }
                    .frame(height: 10).accessibilityLabel(L("마이크 레벨"))
                    volume(L("마이크 볼륨"), $micVol)
                }
                .card()
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("스피커 / 이어폰")).font(.system(size: 13, weight: .bold))
                    Picker("", selection: $out) { choices(outs.map { ($0.uid, $0.name) }, out, L("맥의 기본 출력")) }.labelsHidden().accessibilityLabel(L("스피커 / 이어폰"))
                        .onChange(of: out) { _, _ in outCh = ""; com.audio.devicesChanged() }
                    if let n = outs.first(where: { $0.uid == out })?.channels, n > 1 { channels($outCh, n, standard: AudioChannelPick(first: 0, mono: false)) }
                    Button { com.audio.tone(.test) } label: { Text(L("테스트 소리 재생")).frame(maxWidth: .infinity) }.buttonStyle(IntercomKey(height: 36)).disabled(com.demo)
                    if let p = com.audio.outProblem { IntercomNote(text: p, warn: true) }
                    volume(L("출력 볼륨"), $outVol)
                }
                .card()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(L("이 맥에는 이어폰이나 헤드셋을 쓰세요. 스피커로 들으면 소리가 울립니다.")).foregroundColor(IntercomLook.warn).fixedSize(horizontal: false, vertical: true)
                Text(L("인터컴 소리는 방송과 녹화에는 안 들어갑니다.")).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
            }
            .card()
            VStack(alignment: .leading, spacing: 8) {
                Text(L("폰에서 듣는 방송 소리")).font(.system(size: 13, weight: .bold))
                Picker("", selection: $programBus) { ForEach(0..<AudioMixer.busCount, id: \.self) { b in Text(com.busName(b)).tag(b) } }
                    .labelsHidden().fixedSize().accessibilityLabel(L("폰에서 듣는 방송 소리"))
                    .onChange(of: programBus) { _, _ in com.programBusChanged() }
                IntercomNote(text: L("폰마다 켜고 볼륨을 정합니다. 처음에는 꺼져 있고, 누가 말하면 저절로 작아집니다."))
            }
            .frame(maxWidth: .infinity, alignment: .leading).card()
            if IntercomEngine.pictureFeature { video.card() }
        }
        .onChange(of: micVol) { _, _ in com.audio.volumesChanged() }
        .onChange(of: outVol) { _, _ in com.audio.volumesChanged() }
        .onAppear {
            mics = CameraInput.audioDevices().map { ($0.uniqueID, $0.localizedName) }
            outs = CoreAudioOutputs.devices()
            countChannels()
            com.soundPage(true)
        }
        .onDisappear { com.soundPage(false) }
    }

    private func countChannels() { micChannels = mic.isEmpty || IntercomAudio.bus(mic) != nil ? 0 : AudioDeviceHub.inputChannels(uid: mic) }

    /// Which channels of the chosen device: one, or a pair.
    private func channels(_ now: Binding<String>, _ count: Int, standard: AudioChannelPick) -> some View {
        let c = AudioChannelPick.choices(channels: count), n = now.wrappedValue
        return HStack(spacing: 10) {
            Text(L("채널")).font(.system(size: 12, weight: .semibold)).fixedSize()
            Picker("", selection: Binding(get: { n.isEmpty ? standard.label : n }, set: { now.wrappedValue = $0; com.audio.devicesChanged() })) {
                ForEach(c.mono, id: \.self) { Text($0.label).tag($0.label) }
                Divider()
                ForEach(c.stereo, id: \.self) { Text($0.label).tag($0.label) }
                if !n.isEmpty, !(c.mono + c.stereo).contains(where: { $0.label == n }) { Text(n).tag(n) }
            }
            .labelsHidden().fixedSize().accessibilityLabel(L("채널"))
        }
    }

    private func volume(_ t: String, _ v: Binding<Double>) -> some View {
        HStack(spacing: 10) { Text(t).font(.system(size: 12, weight: .semibold)).fixedSize(); Slider(value: v, in: 0...100).controlSize(.small).tint(IntercomLook.dim).accessibilityLabel(t) }
    }

    private var video: some View {
        let rules = IntercomPictureRules(height: height, kbps: kbps), now = com.pictureNow
        return VStack(alignment: .leading, spacing: 8) {
            Text(L("폰 화면")).font(.system(size: 13, weight: .bold))
            IntercomNote(text: L("프로그램 화면을 폰으로 보냅니다. 화질보다 딜레이를 줄이는 것이 우선이라 늦은 프레임은 건너뜁니다. 음성과 탈리가 항상 먼저입니다."))
            line(L("볼 수 있는 사람"), IntercomChoice(options: [(0, L("감독만")), (1, L("모두")), (2, L("끄기"))], now: pictureOff ? 2 : directorsOnly ? 0 : 1) { v in
                if v < 2 { com.setPictureForAll(v == 1) }
                com.setPicture(v < 2)
            })
            Group {
                line(L("화질"), IntercomChoice(options: [(0, L("자동"))] + IntercomPictureRules.heights.map { ($0, "\($0)p") }, now: height) { height = $0 })
                line(L("폰 1대당 비트레이트"), IntercomChoice(options: [(0, L("자동"))] + IntercomPictureRules.rates.map { ($0, "\(mbps($0)) Mbps") }, now: kbps) { kbps = $0 })
            }
            .disabled(pictureOff).opacity(pictureOff ? 0.5 : 1)
            .onChange(of: height) { _, _ in com.pictureRulesChanged() }
            .onChange(of: kbps) { _, _ in com.pictureRulesChanged() }
            if !pictureOff {
                IntercomNote(text: now.viewers == 0 ? Lf("폰 1대에 %@ Mbps (%@). 지금 보는 폰이 없습니다.", mbps(now.step.kbps), "\(now.step.height)p")
                    : Lf("폰 1대에 %@ Mbps (%@), 지금 %@대면 %@ Mbps", mbps(now.step.kbps), "\(now.step.height)p", "\(now.viewers)", mbps(now.step.kbps * now.viewers)))
                if height == 0 && kbps == 0 { IntercomNote(text: L("자동: 네트워크가 느린 폰이 많으면 해상도와 비트레이트를 함께 낮추고, 괜찮아지면 천천히 되돌립니다.")) }
                if rules.tooLittle { IntercomNote(text: Lf("%@에는 비트레이트가 부족합니다. 움직임이 많으면 화면이 깨져 보입니다. 화질을 낮추거나 비트레이트를 올리세요.", "\(height)p"), warn: true) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func line<V: View>(_ t: String, _ v: V) -> some View {
        HStack(spacing: 10) { Text(t).font(.system(size: 12, weight: .semibold)).frame(width: 130, alignment: .leading); v.frame(maxWidth: 460); Spacer(minLength: 0) }
    }
    private func mbps(_ k: Int) -> String { String(format: k % 100 == 0 ? "%.1f" : "%.2f", Double(k) / 1000) }

    @ViewBuilder private func choices(_ l: [(uid: String, name: String)], _ now: String, _ standard: String) -> some View {
        Text(standard).tag("")
        ForEach(l, id: \.uid) { d in Text(d.name).tag(d.uid) }
        if !now.isEmpty, IntercomAudio.bus(now) == nil, !l.contains(where: { $0.uid == now }) { Text(L("연결되지 않은 장치")).tag(now) }
    }
}
