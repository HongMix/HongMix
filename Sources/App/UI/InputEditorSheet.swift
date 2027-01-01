import SwiftUI
import AVFoundation
import AppKit
import UniformTypeIdentifiers

/// "Add Input" window: category list on the left, options on the right, OK / Cancel at the bottom.
/// Also used to change the source of an existing input.
struct InputEditorSheet: View {
    /// Snapshot hook only ("addinput:omt-missing"): draw the OMT section as if libomt were not installed.
    static var snapshotOMTMissing = false
    @Environment(SwitcherEngine.self) var engine
    @Environment(\.dismiss) private var dismiss

    enum Category: String, CaseIterable, Identifiable {
        case video = "Video"
        case list = "List"
        case colour = "Colour"
        case ndiDesktop = "NDI"
        case desktop = "Desktop Capture"
        case omt = "OMT"
        case image = "Image"
        case photos = "Photos"
        case powerpoint = "PDF Slides"   // PowerPoint / Keynote / Google Slides exported as PDF
        case title = "Title"
        case camera = "Camera"
        case stream = "Stream / SRT"
        case browser = "Web Browser"
        case audio = "Audio Input"
        case videoCall = "Remote Guest"
        case virtualSet = "Virtual Set"
        case replay = "Instant Replay"
        case videoCue = "Video Cue"
        case audioPlayer = "Audio Player"
        case multiLayout = "MultiLayout"
        case clock = "Clock"
        case prompter = "Teleprompter"
        case telestrator = "Telestrator"
        case testSignal = "Test Signal"
        case virtualPTZ = "Virtual PTZ"        // 3.0.0: VirtualPTZ.swift (a moving box of another input)

        var id: String { rawValue }

        /// The name shown in the list: Korean in KO (product names such as NDI, OMT, Video Cue stay as they are).
        /// rawValue stays the stable id (Category.order, API, saved choices).
        var title: String {
            switch self {
            case .video: return L("비디오")
            case .list: return L("목록")
            case .colour: return L("색")
            case .desktop: return L("화면 캡처")
            case .image: return L("이미지")
            case .photos: return L("사진")
            case .powerpoint: return L("PDF 슬라이드")
            case .title: return L("타이틀")
            case .camera: return L("카메라")
            case .stream: return L("스트림 / SRT")
            case .browser: return L("웹 브라우저")
            case .audio: return L("오디오 입력")
            case .videoCall: return L("원격 게스트")
            case .virtualSet: return L("가상 세트")
            case .replay: return L("인스턴트 리플레이")
            case .clock: return L("시계")
            case .prompter: return L("텔레프롬프터")
            case .testSignal: return L("테스트 신호")
            default: return rawValue
            }
        }

        /// The heading the category sits under in the list.
        enum Group: CaseIterable {
            case video, audio, media, network, content, production
            var title: String {
                switch self {
                case .video: return L("비디오")
                case .audio: return L("오디오")
                case .media: return L("미디어 파일")
                case .network: return L("네트워크")
                case .content: return L("콘텐츠")
                case .production: return L("프로덕션")
                }
            }
        }
        var group: Group {
            switch self {
            case .camera, .desktop: return .video
            case .audio, .audioPlayer: return .audio
            case .video, .list, .image, .photos, .powerpoint: return .media
            case .ndiDesktop, .omt, .stream, .browser, .videoCall: return .network
            case .title, .colour, .testSignal, .virtualSet, .multiLayout: return .content
            case .replay, .videoCue, .clock, .prompter, .telestrator, .virtualPTZ: return .production
            }
        }
        /// Order inside a group.
        static let order: [Category] = [.camera, .desktop, .audio, .audioPlayer, .video, .list, .image, .photos, .powerpoint,
                                        .ndiDesktop, .omt, .stream, .browser, .videoCall, .title, .colour, .testSignal, .virtualSet,
                                        .multiLayout, .replay, .videoCue, .clock]

        var available: Bool {
            switch self {
            case .videoCall: return GuestCallEngine.enabled      // option, off by default
            default: return true
            }
        }
        var symbol: String {
            switch self {
            case .video: return "film"
            case .list: return "list.bullet"
            case .colour: return "paintpalette"
            case .ndiDesktop: return "network"
            case .desktop: return "rectangle.on.rectangle"
            case .omt: return "point.3.connected.trianglepath.dotted"
            case .image: return "photo"
            case .photos: return "photo.on.rectangle"
            case .powerpoint: return "rectangle.on.rectangle.angled"
            case .title: return "textformat"
            case .camera: return "video"
            case .stream: return "antenna.radiowaves.left.and.right"
            case .browser: return "globe"
            case .audio: return "mic"
            case .videoCall: return "phone.connection"
            case .virtualSet: return "cube"
            case .replay: return "gobackward"
            case .videoCue: return "play.rectangle.on.rectangle"
            case .audioPlayer: return "music.note.list"
            case .multiLayout: return "rectangle.3.group"
            case .clock: return "clock"
            case .prompter: return "text.alignleft"
            case .telestrator: return "hand.draw"
            case .testSignal: return "waveform.path.ecg.rectangle"
            case .virtualPTZ: return "arrow.up.left.and.arrow.down.right"
            }
        }
        static func of(_ k: InputKind) -> Category {
            switch k {
            case .media: return .video
            case .color: return .colour
            case .ndi: return .ndiDesktop
            case .screen: return .desktop
            case .omt: return .omt
            case .image: return .image
            case .title: return .title
            case .camera, .decklink: return .camera
            case .stream: return .stream
            case .browser: return .browser
            case .audio: return .audio
            case .replay: return .replay
            case .videoCue: return .videoCue
            case .audioPlayer: return .audioPlayer
            case .photos: return .photos            // SlideInputs.swift (editor UI pending)
            case .pdfSlides: return .powerpoint
            case .virtualSet: return .virtualSet
            case .multiLayout: return .multiLayout
            case .videoCall: return .videoCall
            case .clock: return .clock
            case .prompter: return .prompter
            case .telestrator: return .telestrator
            }
        }
    }

    enum StreamType: String, CaseIterable, Identifiable {
        case srtCaller = "SRT (Caller)"
        case srtListener = "SRT (Listener)"
        case srtRendezvous = "SRT (Rendezvous)"
        case rtmpServer = "RTMP (Server — 푸시 받기)"
        case pull = "RTMP / HLS / HTTP (URL)"
        case rtspUDP = "RTSP over UDP"
        case rtspTCP = "RTSP over TCP"
        case tsUDP = "Transport Stream over UDP"
        case tsTCP = "Transport Stream over TCP (Server)"
        case tsTCPPull = "Transport Stream over TCP Pull"
        var id: String { rawValue }
        var isSRT: Bool { self == .srtCaller || self == .srtListener || self == .srtRendezvous }
        var needsHost: Bool { self == .srtCaller || self == .srtRendezvous || self == .tsTCPPull }
        var needsURL: Bool { self == .pull || self == .rtspUDP || self == .rtspTCP }
    }

    let editing: InputSource?
    @ViewState private var category: Category
    @ViewState private var cfg: InputConfig
    @ViewState private var nameEdited = false
    @ViewState private var chanSelected: Set<Int> = []     // Audio Input: hand-picked channels (zero-based)
    @ViewState private var chanAllMono = false
    /// Input channels of the chosen audio device (0 = unknown): read when the device changes, not in the body
    /// (a CoreAudio query per redraw)
    @ViewState private var audioChans = 0
    @ViewState private var confirmChrome = false
    @ViewState private var chromeMessage = ""
    @ViewState private var chromeNeedsRelaunch = false   // 2.9.5: read off main (.task below)

    // stream
    @ViewState private var streamType: StreamType = .srtListener
    @ViewState private var host = ""
    @ViewState private var port = 9000
    @ViewState private var latency = 200
    @ViewState private var passphrase = ""
    @ViewState private var streamID = ""
    @ViewState private var rtmpPath = "live/stream"
    @ViewState private var pullURL = ""
    @ObservedObject private var srtPresets = SRTPresetStore.shared
    @ViewState private var srtListNote: String? = nil
    // NDI / desktop
    @ViewState private var ndiMode = 0           // 0 NDI, 1 Desktop Capture
    @ViewState private var ndiSources: [String] = []
    @ViewState private var ndiSearching = false
    @ViewState private var omtSources: [String] = []
    @ViewState private var omtSearching = false
    @ViewState private var targets = CaptureTargets()
    @ViewState private var targetsError: String? = nil
    // camera
    @ViewState private var deckLinkDevices: [String] = []
    @ViewState private var cameraSelection = ""  // "av:<uniqueID>" or "dl:<index>"
    @ViewState private var cameraDeviceRefresh = 0
    @ViewState private var colorValue = Color.blue
    @ViewState private var vptzDraft = VPTZDraft()

    init(kind: InputKind, editing: InputSource?) {
        self.editing = editing
        var c = editing?.currentConfig() ?? InputConfig(kind: kind, name: InputEditorSheet.defaultName(kind))
        if editing == nil { c.loop = InputConfig.newVideoLoop }
        _cfg = ViewState(initialValue: c)
        _category = ViewState(initialValue: c.playlist.count > 1 ? .list
                              : (kind == .color && c.testSignal != nil ? .testSignal : Category.of(kind)))
        _ndiMode = ViewState(initialValue: kind == .screen ? 1 : 0)
        _nameEdited = ViewState(initialValue: editing != nil)
    }

    static func defaultName(_ k: InputKind) -> String {
        switch k {
        case .camera: return "Camera"
        case .media: return "Video"
        case .stream: return "Stream"
        case .ndi: return "NDI"
        case .omt: return "OMT"
        case .decklink: return "DeckLink"
        case .color: return "Colour"
        case .image: return "Image"
        case .title: return "Title"
        case .screen: return "Desktop Capture"
        case .browser: return "Web Browser"
        case .audio: return "Audio Input"
        case .replay: return "Replay A"
        case .videoCue: return "Video Cue"
        case .audioPlayer: return "Audio Player"
        case .photos: return "Photos"                // SlideInputs.swift (editor UI pending)
        case .pdfSlides: return "Slides"
        case .virtualSet: return "Virtual Set"
        case .multiLayout: return "MultiLayout"
        case .videoCall: return "Guest"
        case .clock: return "Clock"
        case .prompter: return "Teleprompter"
        case .telestrator: return "Telestrator"
        }
    }

    private var kind: InputKind {
        switch category {
        case .video: return .media
        case .list: return .media
        case .colour, .testSignal: return .color
        case .ndiDesktop: return .ndi
        case .desktop: return .screen
        case .omt: return .omt
        case .image: return .image
        case .title: return .title
        case .camera: return cameraSelection.hasPrefix("dl:") ? .decklink : .camera
        case .stream: return .stream
        case .browser: return .browser
        case .audio: return .audio
        case .replay: return .replay
        case .videoCue: return .videoCue
        case .audioPlayer: return .audioPlayer
        case .photos: return .photos
        case .powerpoint: return .pdfSlides
        case .virtualSet: return .virtualSet
        case .multiLayout: return .multiLayout
        case .videoCall: return .videoCall
        case .clock: return .clock
        case .prompter: return .prompter
        case .telestrator: return .telestrator
        default: return .media
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                // category list
                List(selection: Binding<Category?>(get: { category }, set: { c in
                    if let c = c, c.available, editing == nil { select(c) }
                })) {
                    ForEach(Category.Group.allCases, id: \.self) { g in
                        let cats = Category.order.filter { $0.group == g && $0.available }
                            + Category.allCases.filter { $0.group == g && $0.available && !Category.order.contains($0) }
                        if !cats.isEmpty {
                            Section(g.title) {
                                ForEach(cats) { c in
                                    Label(c.title, systemImage: c.symbol).tag(c)
                                        .foregroundColor(c == .audioPlayer && playerExists ? .secondary : nil)
                                }
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                .frame(width: 210)
                .disabled(editing != nil)

                Divider()

                VStack(alignment: .leading, spacing: 0) {
                    Form {
                        content
                        if category != .virtualPTZ {
                            Section {
                                TextField(L("이름"), text: Binding(get: { cfg.name }, set: { cfg.name = $0; nameEdited = true }))
                            }
                        }
                    }
                    .formStyle(.grouped)
                    .textFieldStyle(.roundedBorder)
                }
            }

            Divider()
            HStack {
                if editing != nil {
                    Text(L("소스를 바꿔도 위치·색보정·오디오 설정은 유지됩니다."))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button(L("취소")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("확인")) { commit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
            .padding(12)
        }
        .frame(width: 820, height: 640)
        .onAppear(perform: prepare)
    }

    private func select(_ c: Category) {
        category = c
        ndiMode = c == .desktop ? 1 : 0
        if c == .virtualPTZ, vptzDraft.source == nil { vptzDraft.source = VPTZCreateForm.sources(engine).first?.id }
        if !nameEdited { cfg.name = c == .testSignal ? L("테스트 신호") : InputEditorSheet.defaultName(kind) }
        prepareCategory()
    }

    @ViewBuilder private var content: some View {
        switch category {
        case .video: videoSection
        case .list: listSection
        case .colour: colourSection
        case .ndiDesktop, .desktop: ndiDesktopSection
        case .omt: omtSection
        case .image: imageSection
        case .title: titleSection
        case .camera: cameraSection
        case .stream: streamSection
        case .browser: browserSection
        case .audio: audioSection
        case .replay: replaySection
        case .audioPlayer:
            Section("Audio Player") {
                if playerExists {
                    // 2.9.6: one Audio Player input (two would each get the same sound: twice as loud)
                    Label(L("이미 있음: Audio Player 입력은 하나만 만들 수 있습니다"), systemImage: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                }
                Text(L("음악 재생 입력입니다 (소리만). 곡 목록, 재생·셔플·반복·크로스페이드는 Audio Player 창이나 모듈에서 다룹니다. 볼륨·음소거·버스는 오디오 믹서의 이 채널에서 정합니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        case .videoCue:
            Section("Video Cue") {
                // every player made so far, and one new (each has its own cue lists and decks)
                Picker(L("플레이어"), selection: Binding(get: { cfg.cuePlayer }, set: { k in
                    if k > VideoCueEngine.players.count { VideoCueEngine.player(k).load(VideoCueList()) }  // its backdrop
                    cfg.cuePlayer = k
                    if !nameEdited { cfg.name = k == 1 ? "Video Cue" : "Video Cue \(k)" }
                })) {
                    ForEach(1...min(VideoCueEngine.players.count + 1, VideoCueEngine.maxPlayers), id: \.self) { k in
                        Text(k > VideoCueEngine.players.count ? Lf("Video Cue %@ (새로)", "\(k)") : VideoCueEngine.player(k).title).tag(k)
                    }
                }
                Text(L("큐 목록 재생 입력입니다. 큐 목록, GO/STOP, 페이드는 Video Cue 창(아래쪽 버튼)에서 다룹니다. 소리는 오디오 믹서의 채널로 나오니 버스로 보내 별도 출력에 연결할 수 있습니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        case .telestrator:
            Section("Telestrator") {
                Text(L("발표자가 태블릿에서 재생하고 그림을 그리는 영상입니다. 링크와 클립은 도구 › Telestrator 창에 있습니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        case .prompter:
            Section(L("텔레프롬프터")) {
                Picker(L("표시 프로필"), selection: Binding(get: { cfg.prompterProfile ?? PrompterEngine.shared.doc.profiles[0].id },
                                                         set: { cfg.prompterProfile = $0 })) {
                    ForEach(PrompterEngine.shared.doc.profiles) { Text($0.name).tag($0.id) }
                }
                Text(L("대본, 재생, 프로필 설정은 텔레프롬프터 창에서 다룹니다. 같은 대본을 프로필마다 다르게 (예: 반전된 유리, 반전 없는 연출용) 보여 줄 수 있습니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        case .clock:
            ClockSettingsForm(settings: Binding(get: { cfg.clock ?? ClockSettings() }, set: { cfg.clock = $0 }))
        case .virtualPTZ:
            VPTZCreateForm(draft: $vptzDraft)
        case .testSignal:
            TestSignalForm(settings: Binding(get: { cfg.testSignal ?? TestSignalSettings() }, set: { cfg.testSignal = $0 }),
                           inputs: engine.inputs.filter { $0.id != cfg.id }.map { ($0.id.uuidString, $0.name) })
        case .photos: photosSection
        case .powerpoint: pdfSection
        case .virtualSet: virtualSetSection
        case .multiLayout:
            Section("MultiLayout") {
                Text(L("상자 최대 8개에 입력을 하나씩 넣고, 장면을 고르면 상자들이 애니메이션으로 이동합니다. 상자, 장면, 배경은 MultiLayouts 창(아래쪽 버튼)에서 편집합니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        case .videoCall:
            Section("Remote Guests") {
                Stepper(value: $cfg.guestSlot, in: 1...16) {
                    Text(Lf("게스트 자리 %@", "\(cfg.guestSlot)"))
                }
                Text(L("VDO.Ninja로 들어온 게스트 한 명을 보여 주는 입력입니다. 게스트 링크, 대기실, 준비 상태, 채팅은 Remote Guests 창(아래쪽 버튼)에서 다루고, 거기서 게스트를 이 자리에 놓습니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        default:
            Section {
                Text(Lf("%@ 입력은 HongMix에서 아직 지원하지 않습니다.", category.title))
                    .foregroundColor(.secondary)
            }
        }
    }

    // MARK: Video

    @ViewBuilder private var videoSection: some View {
        Section(L("비디오")) {
            HStack {
                TextField(L("파일"), text: $cfg.url)
                Button(L("찾아보기…")) {
                    if let p = pickFile(types: [.movie, .audiovisualContent, .audio, .mpeg4Movie, .quickTimeMovie]) {
                        cfg.url = p
                        cfg.playlist = []
                        cfg.playlistIndex = 0
                        if !nameEdited { cfg.name = (p as NSString).lastPathComponent }
                    }
                }
            }
            Text(L("비디오 입력 하나에는 파일 하나만 연결됩니다. 여러 파일을 차례로 재생하려면 왼쪽의 List 입력을 선택하세요."))
                .font(.caption).foregroundColor(.secondary)
            Toggle(L("반복 재생 (Loop)"), isOn: $cfg.loop)
            Toggle(L("Auto Play (Output으로 갈 때 재생)"), isOn: $cfg.autoPlay)
            Toggle(L("Auto Pause (Output에서 빠질 때 일시정지)"), isOn: $cfg.autoPause)
            Toggle(L("Auto Restart (Output에서 빠질 때 처음으로)"), isOn: $cfg.autoRestart)
            Toggle(L("하드웨어 디코더 사용 (VideoToolbox)"), isOn: $cfg.hardwareDecode)
            Text(L("MP4, MOV(ProRes 4444 알파 포함), MXF, TS, MKV, AVI, MP3, WAV 등 FFmpeg가 읽는 형식"))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    @ViewBuilder private var listSection: some View {
        Section(L("List 입력 — 여러 파일을 하나의 재생 순서로 묶기")) {
            HStack {
                Button(L("비디오 파일 여러 개 선택…")) {
                    let paths = pickFiles(types: [.movie, .audiovisualContent, .audio, .mpeg4Movie, .quickTimeMovie])
                    guard !paths.isEmpty else { return }
                    cfg.playlist.append(contentsOf: paths)
                    if cfg.url.isEmpty { cfg.url = cfg.playlist[0] }
                    cfg.playlistIndex = 0
                    if !nameEdited { cfg.name = Lf("List (%@)", "\(cfg.playlist.count)") }
                }
                if !cfg.playlist.isEmpty {
                    Button(L("목록 비우기")) { cfg.playlist = []; cfg.url = ""; cfg.playlistIndex = 0 }
                }
            }
            if cfg.playlist.isEmpty {
                Text(L("여러 파일을 선택하면 이 입력 하나에서 위에서 아래 순서로 재생합니다. 각 파일을 별도 Video 입력으로 만들려면 Video 탭을 사용하세요."))
                    .font(.caption).foregroundColor(.secondary)
            } else {
                List {
                    ForEach(Array(cfg.playlist.enumerated()), id: \.offset) { index, path in
                        HStack(spacing: 8) {
                            Text("\(index + 1)").monospacedDigit().foregroundColor(.secondary).frame(width: 26, alignment: .trailing)
                            Image(systemName: index == cfg.playlistIndex ? "play.fill" : "film")
                                .foregroundColor(index == cfg.playlistIndex ? Theme.program : .secondary)
                            Text((path as NSString).lastPathComponent).lineLimit(1)
                            Spacer()
                            Button { if index > 0 { cfg.playlist.swapAt(index, index - 1) } } label: { Image(systemName: "arrow.up") }
                                .disabled(index == 0)
                            Button { if index + 1 < cfg.playlist.count { cfg.playlist.swapAt(index, index + 1) } } label: { Image(systemName: "arrow.down") }
                                .disabled(index + 1 >= cfg.playlist.count)
                            Button(role: .destructive) { cfg.playlist.remove(at: index) } label: { Image(systemName: "minus.circle") }
                        }
                    }
                }
                .frame(minHeight: 170)
                Text(Lf("재생 순서: %@개 파일 · 속성 › List에서 재생 중인 항목과 순서를 관리할 수 있습니다.", "\(cfg.playlist.count)"))
                    .font(.caption).foregroundColor(.secondary)
            }
            Toggle(L("리스트 반복"), isOn: $cfg.loop)
            Toggle(L("출력 전환 시 자동 재생"), isOn: $cfg.autoPlay)
            Toggle(L("출력에서 빠질 때 자동 일시정지"), isOn: $cfg.autoPause)
            Toggle(L("하드웨어 디코더 사용 (VideoToolbox)"), isOn: $cfg.hardwareDecode)
        }
    }

    // MARK: Colour

    @ViewBuilder private var colourSection: some View {
        Section(L("색")) {
            Picker(L("종류"), selection: $cfg.color) {
                Text(L("SMPTE 컬러바")).tag("bars")
                Text(L("검정")).tag("black")
                Text(L("흰색")).tag("white")
                Text(L("투명 (Transparent)")).tag("transparent")
                Text(L("사용자 지정")).tag(cfg.color.hasPrefix("#") ? cfg.color : "#0050C8")
            }
            if cfg.color.hasPrefix("#") {
                ColorPicker(L("색상 (불투명도 포함)"), selection: $colorValue, supportsOpacity: true)
                    .onChange(of: colorValue) { _, newValue in
                        if let c = NSColor(newValue).usingColorSpace(.sRGB) {
                            let a = Int((c.alphaComponent * 255).rounded())
                            cfg.color = a >= 255
                                ? String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
                                : String(format: "#%02X%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255),
                                         Int(c.blueComponent * 255), a)
                        }
                    }
            }
            Text(L("투명 Colour는 Layers(분할 화면)의 바탕이나 오버레이용 빈 캔버스로 씁니다. 추가한 뒤 ⚙ › Layers 탭에서 4분할·9분할 등을 고르세요."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    // MARK: OMT (Open Media Transport)

    @ViewBuilder private var omtSection: some View {
        Section(L("OMT 소스")) {
            if mc_omt_available() == 0 || Self.snapshotOMTMissing {
                OMTInstallHint()
            }
            HStack {
                Text(omtSearching ? L("검색 중…") : Lf("%@개 발견", "\(omtSources.count)")).foregroundColor(.secondary)
                Spacer()
                Button {
                    refreshOMT()
                } label: {
                    Label(L("새로 고침"), systemImage: "arrow.clockwise")
                }
            }
            ForEach(omtSources, id: \.self) { src in
                sourceRow(src, selected: cfg.omtSource == src) {
                    cfg.omtSource = src
                    if !nameEdited { cfg.name = src }
                }
            }
            TextField(L("직접 입력 (예: MACHINE (Source) 또는 omt://host:6400)"), text: $cfg.omtSource)
            Text(L("OMT는 TCP 6400–6600 포트와 Bonjour(UDP 5353)를 씁니다."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    // MARK: NDI / Desktop Capture

    @ViewBuilder private var ndiDesktopSection: some View {
        if ndiMode == 0 {
            Section(L("NDI 소스")) {
                if mc_ndi_available() == 0 {
                    Text(L("NDI 런타임을 찾을 수 없습니다. NDI Tools 또는 NDI SDK for Apple을 설치하세요."))
                        .foregroundColor(.orange)
                }
                HStack {
                    Text(ndiSearching ? L("검색 중…") : Lf("%@개 발견", "\(ndiSources.count)")).foregroundColor(.secondary)
                    Spacer()
                    Button {
                        refreshNDI()
                    } label: {
                        Label(L("새로 고침"), systemImage: "arrow.clockwise")
                    }
                }
                ForEach(ndiSources, id: \.self) { src in
                    sourceRow(src, selected: cfg.ndiSource == src) {
                        cfg.ndiSource = src
                        if !nameEdited { cfg.name = src }
                    }
                }
                TextField(L("직접 입력 (예: MACHINE (Source))"), text: $cfg.ndiSource)
                Toggle(L("저대역폭"), isOn: $cfg.ndiLowBandwidth)
                Text(L("다른 서브넷 장비는 설정 → 네트워크의 'NDI 추가 검색 IP'에 넣으세요."))
                    .font(.caption).foregroundColor(.secondary)
            }
        } else {
            Section(L("디스플레이")) {
                ForEach(targets.displays) { d in
                    sourceRow(d.name, selected: cfg.screenWindowID == 0 && cfg.screenDisplayID == d.id) {
                        cfg.screenDisplayID = d.id
                        cfg.screenWindowID = 0
                        if !nameEdited { cfg.name = d.name }
                    }
                }
            }
            Section(L("창")) {
                if let e = targetsError { Text(e).foregroundColor(.orange) }
                ForEach(targets.windows) { w in
                    sourceRow("\(w.app) — \(w.title)", selected: cfg.screenWindowID == w.id) {
                        cfg.screenWindowID = w.id
                        if !nameEdited { cfg.name = w.app }
                    }
                }
            }
            Section(L("옵션")) {
                Toggle(isOn: $cfg.captureAudio) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("소리 캡처"))
                        Text(L("창: 그 앱 소리만 · 디스플레이: 맥 전체 소리 · HongMix 소리는 제외"))
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                Toggle(L("커서 표시"), isOn: $cfg.showCursor)
                NumberField(L("프레임레이트"), value: $cfg.captureFPS, in: 5...60, unit: "fps", step: 5)
                if let b = selectedBrowser {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Lf("숨겨져도 %@ 계속 그리기", b.name))
                            Text(chromeNeedsRelaunch
                                 ? L("다른 데스크탑에 있으면 브라우저가 화면 그리기를 멈춥니다. 계속 그리기 모드로 다시 열면 탭은 복원됩니다.")
                                 : L("계속 그리기 모드로 실행 중입니다."))
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        if chromeNeedsRelaunch {
                            Button(Lf("%@ 다시 실행", b.name)) { confirmChrome = true }
                        }
                    }
                    // 2.9.5: the browser's arguments (sysctl, or `ps` as fallback) are read off the main thread once per
                    // browser and after a relaunch, not on every redraw of the sheet
                    .task(id: "\(b.bundleID)|\(chromeMessage)") {
                        let id = b.bundleID
                        chromeNeedsRelaunch = await Task.detached(priority: .utility) { ChromeKeepAlive.needsRelaunch(bundleID: id) }.value
                    }
                    if !chromeMessage.isEmpty { Text(chromeMessage).font(.caption) }
                }
            }
            .alert(L("브라우저를 다시 실행할까요?"), isPresented: $confirmChrome) {
                Button(L("다시 실행")) {
                    guard let b = selectedBrowser else { return }
                    chromeMessage = L("다시 실행하는 중…")
                    ChromeKeepAlive.relaunch(bundleID: b.bundleID) { r in
                        DispatchQueue.main.async { chromeMessage = r.message; engine.lastMessage = r.message }
                    }
                }
                Button(L("취소"), role: .cancel) {}
            } message: {
                Text(L("브라우저를 종료했다가 계속 그리기 모드로 다시 엽니다. 저장하지 않은 입력 내용이 있으면 브라우저가 먼저 묻습니다."))
            }
        }
    }

    /// Chromium browser owning the selected window (Desktop Capture), if any.
    private var selectedBrowser: ChromeKeepAlive.Browser? {
        guard cfg.screenWindowID != 0, let w = targets.windows.first(where: { $0.id == cfg.screenWindowID }) else { return nil }
        return ChromeKeepAlive.browsers.first { w.app == $0.name || w.app.hasPrefix($0.name) || $0.name.hasPrefix(w.app) && !w.app.isEmpty }
    }

    private func sourceRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(selected ? .accentColor : .secondary)
                Text(title).lineLimit(1)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Image

    @ViewBuilder private var imageSection: some View {
        Section(L("이미지")) {
            HStack {
                TextField(L("파일"), text: $cfg.imagePath)
                Button(L("찾아보기…")) {
                    if let p = pickFile(types: [.png, .jpeg, .tiff, .gif, .image]) {
                        cfg.imagePath = p
                        if !nameEdited { cfg.name = (p as NSString).lastPathComponent }
                    }
                }
            }
            Text(L("투명 PNG는 오버레이(1~8)로 하단 자막·로고에 사용할 수 있습니다."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    // MARK: Title

    @ViewBuilder private var titleSection: some View {
        Section(L("Title 템플릿")) {
            if editing == nil {
                TitleGallery(selection: $cfg.title) { doc in
                    if !nameEdited { cfg.name = doc.displayName }
                }
                .frame(minHeight: 340)
            } else {
                Text(Lf("템플릿: %@ — 내용은 ⚙ 메뉴 → 'H 타이틀 편집기'에서 바꿉니다.", "\(cfg.title?.displayName ?? "-")"))
            }
            Text(L("추가한 뒤 입력의 ⚙ 메뉴 → 'H 타이틀 편집기'에서 텍스트·색·위치(드래그)·애니메이션·프리셋을 바꿉니다. SetText 등 Title API로도 제어됩니다."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    // MARK: Camera

    @ViewBuilder private var cameraSection: some View {
        Section(L("카메라")) {
            let _ = cameraDeviceRefresh
            ForEach(CameraInput.videoDevices(), id: \.uniqueID) { d in
                sourceRow(d.localizedName, selected: cameraSelection == "av:" + d.uniqueID) {
                    if cfg.cameraID != d.uniqueID { cfg.cameraFormat = "" }
                    cameraSelection = "av:" + d.uniqueID
                    cfg.cameraID = d.uniqueID
                    cfg.cameraSerial = USBSpeed.serial(cameraID: d.uniqueID)
                    cfg.audioDeviceID = CameraInput.matchedAudioDevice(for: d)?.uniqueID ?? ""
                    if !nameEdited { cfg.name = d.localizedName }
                }
            }
            ForEach(Array(deckLinkDevices.enumerated()), id: \.offset) { item in
                sourceRow(item.element + " (DeckLink)", selected: cameraSelection == "dl:\(item.offset)") {
                    cameraSelection = "dl:\(item.offset)"
                    let dev = DeckLinkDevice.locate(index: item.offset)
                    (cfg.deckLinkIndex, cfg.deckLinkName, cfg.deckLinkID) = (item.offset, dev?.name ?? "", dev?.id ?? 0)
                    if !nameEdited { cfg.name = item.element }
                }
            }
            if CameraInput.videoDevices().isEmpty && deckLinkDevices.isEmpty {
                Text(L("카메라/캡처 장치를 찾을 수 없습니다.")).foregroundColor(.orange)
            }
            Button(L("카메라·캡처 장치 목록 새로고침")) {
                cameraDeviceRefresh += 1
                var buf = [CChar](repeating: 0, count: 4096)
                _ = mc_decklink_list(&buf, Int32(buf.count))
                deckLinkDevices = String(cString: buf).split(separator: "\n").map(String.init)
                if cameraSelection.hasPrefix("dl:") { selectDeckLink() }
            }
            if cameraSelection == "dl:" {
                Text(DeckLinkDevice.missing(cfg.deckLinkName)).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        if !cameraSelection.hasPrefix("dl:") {
            Section(L("오디오")) {
                Picker(L("오디오 장치"), selection: $cfg.audioDeviceID) {
                    Text(L("없음")).tag("")
                    ForEach(CameraInput.audioDevices(), id: \.uniqueID) { d in
                        Text(d.localizedName).tag(d.uniqueID)
                    }
                }
                Button(L("카메라와 오디오 자동 매칭")) {
                    guard let video = CameraInput.videoDevices().first(where: { $0.uniqueID == cfg.cameraID }) else { return }
                    cfg.audioDeviceID = CameraInput.matchedAudioDevice(for: video)?.uniqueID ?? ""
                }
                Text(L("HDMI/SDI→USB/Thunderbolt 캡처(UltraStudio, Magewell, Elgato 등)도 여기에 나타납니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
            Section(L("포맷 (해상도 · 프레임)")) {
                Picker(L("포맷"), selection: $cfg.cameraFormat) {
                    Text(Lf("자동 — 프로그램(%@)에 맞춤", engine.formatLabel)).tag("")
                    ForEach(CameraInput.formatOptions(cfg.cameraID), id: \.value) { o in
                        Text(o.label).tag(o.value)
                    }
                    if !cfg.cameraFormat.isEmpty && !CameraInput.formatOptions(cfg.cameraID).contains(where: { $0.value == cfg.cameraFormat }) {
                        Text(cfg.cameraFormat).tag(cfg.cameraFormat)
                    }
                }
                Text(L("자동이면 프로그램 프레임에 맞추고(예: 29.97 → 카메라 30), 어두워도 프레임이 떨어지지 않게 고정합니다. 맥 내장 카메라는 보통 30fps가 최대입니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        } else {
            Section("DeckLink") {
                Text(L("입력 포맷은 자동 감지되며 임베디드 오디오 2채널을 함께 받습니다."))
                    .font(.caption).foregroundColor(.secondary)
            }
        }
    }

    // MARK: Stream / SRT

    @ViewBuilder private var streamSection: some View {
        Section(L("스트림 / SRT")) {
            Picker(L("스트림 종류"), selection: $streamType) {
                ForEach(StreamType.allCases) { t in Text(L(t.rawValue)).tag(t) }
            }
            if streamType.needsURL {
                TextField(streamType == .pull ? "URL (rtmp://, https://…m3u8, udp://, rtp://)" : "URL (rtsp://host/stream)",
                          text: $pullURL)
            }
            if streamType.needsHost {
                TextField(L("호스트 이름"), text: $host)
            }
            if !streamType.needsURL {
                NumberField("Port", value: $port, in: 1...65535)
            }
            if streamType == .rtmpServer {
                TextField(L("App / Stream Key 경로"), text: $rtmpPath)
                Text(Lf("송출 측 URL: rtmp://%@:%@/%@", "\(HTTPAPIServer.localIPAddress() ?? "이 맥 IP")", "\(port)", "\(rtmpPath)")).font(.caption).foregroundColor(.secondary)
            }
            if streamType.isSRT {
                srtRecentList
                srtLinkAdvice
                NumberField("Latency", value: $latency, in: 20...8000, unit: "ms")
                SecureField(L("암호 문구"), text: $passphrase)
                TextField(L("스트림 ID"), text: $streamID)
                Text(streamType == .srtListener
                     ? Lf("모든 네트워크 어댑터의 이 포트에서 접속을 기다립니다. 송출 장비(LiveU 등)는 srt://%@:%@ 로 Caller 접속하세요.", "\(HTTPAPIServer.localIPAddress() ?? "이 맥 IP")", "\(port)")
                     : streamType == .srtRendezvous ? L("상대방도 같은 포트로 Rendezvous 모드여야 합니다.") : L("지정한 호스트/포트로 접속합니다."))
                    .font(.caption).foregroundColor(.secondary)
                Text(L("Latency는 상대방과 같게, 대략 왕복 지연(ping)의 4배 이상으로 설정하세요."))
                    .font(.caption).foregroundColor(.secondary)
                Button { saveSRTToList() } label: { Label(L("목록에 저장…"), systemImage: "star") }
                    .help(L("지금 칸의 SRT 설정을 이름 붙여 목록 맨 위에 저장합니다"))
            }
            Toggle(L("하드웨어 디코더 사용"), isOn: $cfg.hardwareDecode)
            Toggle(L("저지연 모드"), isOn: $cfg.lowLatency)
            Toggle(L("지연 최소 (리턴 피드)"), isOn: $cfg.shortestDelay)
            Text(L("영상과 소리를 120ms 대신 소리가 끊기지 않을 만큼만 (50ms부터) 늦춥니다. 네트워크가 흔들리면 영상이 고르지 않을 수 있습니다."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Web Browser

    @ViewBuilder private var browserSection: some View {
        Section(L("웹 브라우저")) {
            TextField("URL", text: $cfg.browserURL)
            NumberField(L("가로"), value: $cfg.browserWidth, in: 320...3840, unit: "px", step: 10)
            NumberField(L("세로"), value: $cfg.browserHeight, in: 180...2160, unit: "px", step: 10)
            NumberField(L("프레임레이트"), value: $cfg.captureFPS, in: 5...60, unit: "fps", step: 5)
            Toggle(L("투명 배경 (body 배경색을 지정하지 않은 페이지)"), isOn: $cfg.browserTransparent)
            Picker(L("엔진"), selection: $cfg.browserUseWebKit) {
                Text(L("Chromium (내장, 권장)")).tag(false)
                Text("Safari / WebKit").tag(true)
            }
            Text(mc_web_available() != 0
                 ? L("Chromium: 권한 없이 60fps, 소리는 오디오 믹서로. 단 H.264/AAC 영상(일부 사이트)은 재생되지 않으니 그런 페이지는 Safari/WebKit을 고르세요 (화면 기록 권한 필요).")
                 : L("이 빌드에는 내장 Chromium이 없어 Safari/WebKit으로 표시됩니다."))
                .font(.caption).foregroundColor(.secondary)
            if !cfg.browserUseWebKit && ChromiumLoad.afterRestart {
                // 2.9.5: Chromium loads only at launch (when the session has a Chromium input)
                Label(L("Chromium은 HongMix를 다시 시작하면 적용됩니다. 그때까지 Safari/WebKit으로 표시합니다."), systemImage: "arrow.clockwise")
                    .font(.caption).foregroundColor(BC.warn)
            }
            Text(L("출력보다 작게 지정하면 가운데에 그 크기로 표시됩니다. 위치는 입력 설정 → Position에서 옮깁니다. 페이지는 Preview/Output 화면에서 바로 클릭·스크롤·입력해서 조작합니다 (Esc로 해제)."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    // MARK: Audio Input

    @ViewBuilder private var replaySection: some View {
        Section("Instant Replay") {
            Picker(L("채널"), selection: Binding(get: { cfg.replayChannel }, set: { v in
                cfg.replayChannel = v
                if !nameEdited { cfg.name = v == 0 ? "Replay A" : "Replay B" }
            })) {
                Text("Replay A").tag(0)
                Text("Replay B").tag(1)
            }
            .pickerStyle(.segmented)
            Text(L("리플레이 채널 입력입니다. 녹화할 카메라, 화질, 저장 위치는 Replay 창(아래쪽 ⟲ 버튼)에서 정합니다. A·B 두 채널을 모두 추가하면 서로 다른 앵글을 동시에 재생할 수 있습니다."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    @ViewBuilder private var audioSection: some View {
        Section(L("오디오 입력")) {
            ForEach(CameraInput.audioDevices(), id: \.uniqueID) { d in
                sourceRow(d.localizedName, selected: cfg.audioDeviceID == d.uniqueID) {
                    if cfg.audioDeviceID != d.uniqueID { chanSelected = [] }   // ticks belong to the device they were made on
                    cfg.audioDeviceID = d.uniqueID
                    if !nameEdited { cfg.name = d.localizedName }
                    audioChans = AudioDeviceHub.inputChannels(uid: d.uniqueID)
                }
            }
            let chans = audioChans
            // the saved pick stays listed while its interface is unplugged (or has fewer channels now)
            let saved = cfg.audioChannels.map { $0.first + ($0.mono ? 1 : 2) } ?? 0
            let choices = AudioChannelPick.choices(channels: max(chans, 2, saved))
            Picker(L("채널"), selection: channelChoice) {
                Section(L("스테레오")) {
                    ForEach(choices.stereo, id: \.self) { p in Text(p.label).tag("s\(p.first)") }
                }
                Section(L("모노")) {
                    ForEach(choices.mono, id: \.self) { p in Text(p.label).tag("m\(p.first)") }
                }
            }
            Toggle(L("입력 목록에 표시 안 함"), isOn: $cfg.hiddenInInputs)
                .help(L("오디오 입력은 믹서에만 보입니다. 속성 › 오디오에서 다시 켤 수 있습니다."))
            if chans > 0 {
                Text(Lf("이 장치의 입력 채널: %@", "\(chans)")).font(.caption).foregroundColor(.secondary)
            }
            if chans > 2 {
                // a multichannel interface: every pair (or channel) as its own strip, the device opened once
                HStack {
                    Text(L("모든 채널을 각각의 입력으로:"))
                    Spacer()
                    Button(Lf("%@ × 스테레오", "\(AudioChannelPick.all(channels: chans, stereo: true).count)")) { addAllChannels(chans, stereo: true) }
                    Button(Lf("%@ × 모노", "\(chans)")) { addAllChannels(chans, stereo: false) }
                }
                // hand-picked channels: neighbours 1/2, 3/4 … become one stereo strip, the rest mono
                Text(L("또는 채널을 골라서 (1/2, 3/4 … 처럼 이웃한 채널은 스테레오로 묶임):"))
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(46), alignment: .leading), count: 8), alignment: .leading) {
                    ForEach(0..<chans, id: \.self) { c in
                        Toggle("\(c + 1)", isOn: Binding(get: { chanSelected.contains(c) },
                                                         set: { on in if on { chanSelected.insert(c) } else { chanSelected.remove(c) } }))
                            .toggleStyle(.checkbox)
                    }
                }
                let picked = AudioChannelPick.picks(selected: chanSelected, mono: chanAllMono)
                HStack {
                    Toggle(L("모두 모노로"), isOn: $chanAllMono).toggleStyle(.checkbox)
                    Spacer()
                    Text(picked.map(\.label).joined(separator: " · ")).foregroundColor(.secondary)
                    Button(Lf("선택한 채널 추가 (%@)", "\(picked.count)")) { addChannels(picked) }
                        .disabled(picked.isEmpty)
                }
            }
            Text(L("마이크, USB 오디오 인터페이스, Dante/AVB 가상 사운드카드 등 macOS에 보이는 장치."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    /// The channel picker: "s<first>" = stereo pair, "m<first>" = one channel. 1/2 and mono 1 / 2 keep the
    /// proven AVCapture path (channel mode); other channels go through AudioDeviceHub.
    private var channelChoice: Binding<String> {
        Binding(get: {
            if let p = cfg.audioChannels { return (p.mono ? "m" : "s") + "\(p.first)" }
            switch cfg.audioFX.channelMode { case 1: return "m0"; case 2: return "m1"; default: return "s0" }
        }, set: { v in
            guard let first = Int(v.dropFirst()) else { return }
            let mono = v.hasPrefix("m")
            if !mono && first == 0 { cfg.audioChannels = nil; cfg.audioFX.channelMode = 0 }
            else if mono && first <= 1 { cfg.audioChannels = nil; cfg.audioFX.channelMode = first + 1 }
            else { cfg.audioChannels = AudioChannelPick(first: first, mono: mono); cfg.audioFX.channelMode = 0 }
            if !nameEdited, let d = CameraInput.audioDevices().first(where: { $0.uniqueID == cfg.audioDeviceID }) {
                cfg.name = audioChans > 2
                    ? "\(d.localizedName) \(AudioChannelPick(first: first, mono: mono).label)" : d.localizedName
            }
        })
    }

    /// Adds one audio input per pair (or channel) of the chosen device, named "<device> 3/4".
    private func addAllChannels(_ chans: Int, stereo: Bool) {
        addChannels(AudioChannelPick.all(channels: chans, stereo: stereo))
    }

    /// Adds one audio input per pick of the chosen device, named "<device> 3/4".
    private func addChannels(_ picks: [AudioChannelPick]) {
        let devName = CameraInput.audioDevices().first(where: { $0.uniqueID == cfg.audioDeviceID })?.localizedName ?? cfg.name
        for (k, p) in picks.enumerated() {
            var c = cfg
            c.kind = .audio      // cfg.kind is only set in commit(); without this the strips start as media inputs
            c.name = "\(devName) \(p.label)"
            c.audioFX.channelMode = 0
            c.audioChannels = (p == AudioChannelPick(first: 0, mono: false)) ? nil : p
            c.audioFollowsVideo = false
            if k == 0, let e = editing {
                engine.replaceInput(e, with: c)          // editing: this input becomes the first pair, the rest are added
            } else {
                c.id = UUID()
                c.category = editing?.config.category ?? InputCategory.current
                engine.addInput(c)
            }
        }
        dismiss()
    }

    // MARK: Logic

    /// 2.9.6: an Audio Player input already exists (adding: only one; editing it: itself doesn't count)
    private var playerExists: Bool {
        engine.inputs.contains { $0.kind == .audioPlayer && $0.id != editing?.id }
    }

    private var isValid: Bool {
        guard category.available else { return false }
        if category == .virtualPTZ { return vptzDraft.source != nil }
        if kind == .audioPlayer && playerExists { return false }
        switch kind {
        case .media: return category == .list ? cfg.playlist.count > 1 : !cfg.url.isEmpty
        case .stream:
            if streamType.needsURL { return !pullURL.isEmpty }
            if streamType.needsHost { return !host.isEmpty }
            return true
        case .ndi: return !cfg.ndiSource.isEmpty
        case .omt: return !cfg.omtSource.isEmpty
        case .image: return !cfg.imagePath.isEmpty
        case .browser: return cfg.browserURL.count > 8
        case .photos, .pdfSlides: return !cfg.slides.path.isEmpty
        case .virtualSet:
            return !cfg.virtualSet.backgroundPath.isEmpty || cfg.virtualSet.backgroundInputID != nil
                || cfg.virtualSet.presenterInputID != nil
        default: return true
        }
    }

    /// The row of the device it was saved with; "dl:" = not connected.
    private func selectDeckLink() {
        let dev = DeckLinkDevice.locate(name: cfg.deckLinkName, id: cfg.deckLinkID, index: cfg.deckLinkIndex)
        cameraSelection = "dl:" + (dev.map { "\($0.index)" } ?? "")
    }

    private func prepare() {
        if editing != nil {
            switch cfg.kind {
            case .camera: cameraSelection = "av:" + cfg.cameraID
            case .decklink: selectDeckLink()
            case .stream: parseStreamURL(cfg.url)
            default: break
            }
        }
        prepareCategory()
    }

    private func prepareCategory() {
        switch category {
        case .audio:
            audioChans = AudioDeviceHub.inputChannels(uid: cfg.audioDeviceID)
        case .omt:
            refreshOMT()
        case .ndiDesktop, .desktop:
            if ndiMode == 0 { refreshNDI() } else {
                CaptureTargets.load { t, err in
                    targets = t
                    targetsError = err
                }
            }
        case .camera:
            var buf = [CChar](repeating: 0, count: 4096)
            _ = mc_decklink_list(&buf, Int32(buf.count))
            deckLinkDevices = String(cString: buf).split(separator: "\n").map(String.init)
            if cameraSelection.isEmpty, let first = CameraInput.videoDevices().first {
                cameraSelection = "av:" + first.uniqueID
                cfg.cameraID = first.uniqueID
                cfg.cameraSerial = USBSpeed.serial(cameraID: first.uniqueID)
                if cfg.audioDeviceID.isEmpty {
                    cfg.audioDeviceID = CameraInput.matchedAudioDevice(for: first)?.uniqueID ?? ""
                }
                if !nameEdited { cfg.name = first.localizedName }
            }
        case .title:
            if cfg.title == nil { cfg.title = TitleDocument(template: .lowerThird) }
        default:
            break
        }
    }

    private func refreshOMT() {
        omtSearching = true
        DispatchQueue.global(qos: .userInitiated).async {
            // Bonjour answers arrive over a moment: ask, wait, ask again
            _ = OMTInput.sources()
            Thread.sleep(forTimeInterval: 1.2)
            let list = OMTInput.sources()
            DispatchQueue.main.async {
                omtSources = list
                omtSearching = false
            }
        }
    }

    private func refreshNDI() {
        ndiSearching = true
        DispatchQueue.global(qos: .userInitiated).async {
            var buf = [CChar](repeating: 0, count: 16384)
            _ = mc_ndi_list_sources(&buf, Int32(buf.count), 1500)
            let list = String(cString: buf).split(separator: "\n").map(String.init)
            DispatchQueue.main.async {
                ndiSources = list
                ndiSearching = false
            }
        }
    }

    // MARK: SRT — recent / saved list, link advice

    private var srtModeString: String {
        streamType == .srtListener ? "listener" : streamType == .srtRendezvous ? "rendezvous" : "caller"
    }

    private var currentSRTPreset: SRTPreset {
        SRTPreset(mode: srtModeString, host: streamType == .srtListener ? "" : host.trimmingCharacters(in: .whitespaces),
                  port: port, latencyMs: latency, passphrase: passphrase, streamID: streamID)
    }

    private func fill(_ p: SRTPreset) {
        streamType = p.mode == "listener" ? .srtListener : p.mode == "rendezvous" ? .srtRendezvous : .srtCaller
        host = p.host; port = p.port; latency = p.latencyMs; passphrase = p.passphrase; streamID = p.streamID
        srtListNote = nil
    }

    /// Recent and saved SRT endpoints: click = fill the fields, double-click = fill and apply (reconnect).
    @ViewBuilder private var srtRecentList: some View {
        let list = srtPresets.ordered
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(L("최근·저장한 SRT")).font(.caption.bold())
                ForEach(list) { p in
                    let current = p.key == currentSRTPreset.key
                    HStack(spacing: 6) {
                        Image(systemName: p.saved ? "star.fill" : "clock")
                            .foregroundColor(p.saved ? .orange : .secondary).font(.system(size: 10))
                        if p.saved { Text(p.name).font(.caption.weight(.semibold)).lineLimit(1) }
                        Text(p.summary).font(.system(size: 11).monospacedDigit()).foregroundColor(.secondary).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(current ? L("지금 칸과 같음") : p.lastUsed.formatted(.dateTime.month(.defaultDigits).day()))
                            .font(.system(size: 10)).foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 4).fill(current ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05)))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        fill(p)
                        if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { commit() }
                    }
                    .contextMenu {
                        Button(L("칸에 채우기")) { fill(p) }
                        Button(L("채우고 바로 연결")) { fill(p); commit() }
                        Divider()
                        Button(p.saved ? L("이름 바꾸기…") : L("이름 붙여 저장…")) { renameSRT(p) }
                        Button(L("목록에서 삭제"), role: .destructive) { srtPresets.remove(p.id) }
                    }
                }
                Text(L("한 번 클릭 = 아래 칸에 채움 · 더블클릭 = 채우고 바로 다시 연결 · 오른쪽 클릭 = 이름 붙여 저장 / 삭제. 최근 10개는 자동으로 남고, 암호는 표시하지 않습니다."))
                    .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                if let n = srtListNote { Text(n).font(.caption).foregroundColor(.orange) }
            }
        }
    }

    /// While this input is connected: its real RTT / loss / drops and the latency they call for.
    @ViewBuilder private var srtLinkAdvice: some View {
        if let e = editing, let l = engine.srtMonitor.links.first(where: { $0.id == "in:\(e.id)" }), l.stats.connected {
            let rec = l.recommendedLatency
            let ok = l.stats.latencyMs >= rec
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: ok ? "checkmark.circle" : "exclamationmark.triangle")
                Text(Lf("지금 연결: RTT %@ ms · 손실 %@%% · 최근 드롭 %@ 패킷 → 권장 Latency %@ ms 이상 (지금 %@ ms)",
                        String(format: "%.0f", l.stats.rttMs), String(format: "%.2f", l.stats.lossPercent),
                        "\(l.recentDrops)", "\(rec)", "\(l.stats.latencyMs)"))
                    .fixedSize(horizontal: false, vertical: true)
                if !ok {
                    Button(L("권장값 넣기")) { latency = max(latency, rec) }.controlSize(.small)
                }
            }
            .font(.caption)
            .foregroundColor(ok ? .green : .orange)
        }
    }

    private func askName(_ title: String, _ initial: String) -> String? {
        let a = NSAlert()
        a.messageText = title
        a.addButton(withTitle: L("저장"))
        a.addButton(withTitle: L("취소"))
        let f = NSTextField(string: initial)
        f.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        a.accessoryView = f
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let n = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? nil : n
    }

    private func saveSRTToList() {
        let p = currentSRTPreset
        guard p.isValid else { srtListNote = L("호스트·포트·Latency를 먼저 채우세요"); NSSound.beep(); return }
        let initial = cfg.name.isEmpty ? (p.host.isEmpty ? "SRT :\(p.port)" : p.host) : cfg.name
        guard let n = askName(L("SRT 설정 이름"), initial) else { return }
        srtListNote = srtPresets.save(p, name: n) ? nil : Lf("‘%@’ 이름이 이미 있습니다. 다른 이름을 쓰세요.", n)
    }

    private func renameSRT(_ p: SRTPreset) {
        guard let n = askName(L("SRT 설정 이름"), p.saved ? p.name : (p.host.isEmpty ? "SRT :\(p.port)" : p.host)) else { return }
        srtListNote = srtPresets.rename(p.id, to: n) ? nil : Lf("‘%@’ 이름이 이미 있습니다. 다른 이름을 쓰세요.", n)
    }

    private func parseStreamURL(_ url: String) {
        guard !url.isEmpty, let comps = URLComponents(string: url.replacingOccurrences(of: "#tcp", with: "")
            .replacingOccurrences(of: "#udp", with: "")) else { return }
        let q = Dictionary((comps.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        port = comps.port ?? port
        host = comps.host ?? ""
        switch comps.scheme ?? "" {
        case "srt":
            latency = (Int(q["latency"] ?? "") ?? 200_000) / 1000
            passphrase = q["passphrase"] ?? ""
            streamID = q["streamid"] ?? ""
            switch q["mode"] {
            case "listener": streamType = .srtListener
            case "rendezvous": streamType = .srtRendezvous
            default: streamType = .srtCaller
            }
        case "rtmp" where q["listen"] == "1":
            streamType = .rtmpServer
            rtmpPath = String(comps.path.dropFirst())
        case "rtsp":
            streamType = url.hasSuffix("#tcp") ? .rtspTCP : .rtspUDP
            pullURL = url.replacingOccurrences(of: "#tcp", with: "").replacingOccurrences(of: "#udp", with: "")
        case "udp":
            streamType = .tsUDP
        case "tcp":
            streamType = q["listen"] == "1" ? .tsTCP : .tsTCPPull
        default:
            streamType = .pull
            pullURL = url
        }
    }

    private func buildStreamURL() -> String {
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
        func srt(_ mode: String, _ h: String) -> String {
            var u = "srt://\(h):\(port)?mode=\(mode)&latency=\(latency * 1000)"
            if !passphrase.isEmpty { u += "&passphrase=\(enc(passphrase))" }
            if !streamID.isEmpty { u += "&streamid=\(enc(streamID))" }
            return u
        }
        switch streamType {
        case .srtCaller: return srt("caller", host)
        case .srtListener: return srt("listener", "0.0.0.0")
        case .srtRendezvous: return srt("rendezvous", host)
        case .rtmpServer: return "rtmp://0.0.0.0:\(port)/\(rtmpPath)?listen=1"
        case .pull: return pullURL
        case .rtspUDP: return pullURL + "#udp"
        case .rtspTCP: return pullURL + "#tcp"
        case .tsUDP: return "udp://0.0.0.0:\(port)"
        case .tsTCP: return "tcp://0.0.0.0:\(port)?listen=1"
        case .tsTCPPull: return "tcp://\(host):\(port)"
        }
    }

    private func commit() {
        // channels ticked in the grid: Add makes one strip per pick (as the grid's own button does)
        // only for a new input (editing one: OK saves it, as before); channels of another device are not kept
        let ticked = chanSelected.filter { $0 < audioChans }
        if editing == nil, category == .virtualPTZ {   // 3.0.0: one input per name (VirtualPTZ.swift)
            VPTZCreateForm.commit(vptzDraft, engine)
            ContentView.apiOpenWindow?("virtualptz")
            dismiss()
            return
        }
        if editing == nil, kind == .audio, audioChans > 2, !ticked.isEmpty {
            addChannels(AudioChannelPick.picks(selected: ticked, mono: chanAllMono))
            return
        }
        var c = cfg
        c.kind = kind
        if !kind.isAudioOnly { c.hiddenInInputs = false }
        if editing == nil, kind == .audioPlayer {
            c.audioFollowsVideo = false     // music: always heard, not only on air
            c.volume = 0                    // 2.9.6: the fader starts at −∞ (silent) until raised
        }
        switch kind {
        case .stream:
            c.url = buildStreamURL()
            if streamType.isSRT { srtPresets.recordUse(currentSRTPreset) }
        case .media:
            c.lowLatency = false
            if category == .list {
                c.playlistIndex = 0
                c.url = c.playlist.first ?? ""
                if !nameEdited { c.name = Lf("List (%@)", "\(c.playlist.count)") }
            } else {
                c.playlist = []
                c.playlistIndex = 0
            }
        case .title: if c.title == nil { c.title = TitleDocument(template: .lowerThird) }
        case .audio: c.audioFollowsVideo = false
        case .color:
            if category == .testSignal {
                if c.testSignal == nil { c.testSignal = TestSignalSettings() }
                c.color = "bars"                    // what a version without test signals shows instead
                if !nameEdited { c.name = L("테스트 신호") }
            } else {
                c.testSignal = nil
            }
        case .multiLayout: if editing == nil && c.multiLayout.scenes.isEmpty { c.multiLayout = .starter }
        case .videoCall:
            if editing == nil { c.browserURL = GuestCallEngine.blankPage }
            if !nameEdited { c.name = "Guest \(c.guestSlot)" }
        case .clock:
            if c.clock == nil { c.clock = ClockSettings() }
            if editing == nil { c.neverOnAir = true }       // a clock is for the MultiView / monitors by default
        default: break
        }
        if let e = editing {
            engine.replaceInput(e, with: c)
        } else {
            c.category = InputCategory.current      // Add Input with a category tab open → lands in that category
            engine.addInput(c)
        }
        dismiss()
    }

    private func pickFolder() -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    // MARK: Photos / PDF Slides / Virtual Set

    @ViewBuilder private var slideCommonRows: some View {
        Picker(L("전환"), selection: $cfg.slides.transition) {
            ForEach(SlideTransitionStyle.allCases) { Text($0.label).tag($0) }
        }
        if cfg.slides.transition != .cut {
            NumberField(L("전환 시간"), value: $cfg.slides.transitionMs, in: 0...5000, unit: "ms")
        }
        Picker(L("맞춤"), selection: $cfg.slides.fill) {
            Text(L("채우기 (잘라냄)")).tag(true)
            Text(L("맞추기 (검은 여백)")).tag(false)
        }
    }

    @ViewBuilder private var photosSection: some View {
        Section(L("사진")) {
            HStack {
                TextField(L("폴더"), text: $cfg.slides.path)
                Button(L("찾아보기…")) {
                    if let p = pickFolder() {
                        cfg.slides.path = p
                        if !nameEdited { cfg.name = (p as NSString).lastPathComponent }
                    }
                }
            }
            DecimalField(L("사진 한 장 표시 시간"), value: $cfg.slides.seconds, in: 1...120, unit: L("초"), step: 1, digits: 1)
            slideCommonRows
            Toggle(L("무작위 순서"), isOn: $cfg.slides.shuffle)
            Text(L("JPG·PNG·HEIC·TIFF·WebP를 이름 순서로 보여 주고, 폴더에 사진을 넣거나 빼면 바로 반영합니다. 재생/일시정지와 반복은 입력의 재생 버튼으로, 넘기기는 NextPicture/PreviousPicture API나 MIDI로 합니다."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    @ViewBuilder private var pdfSection: some View {
        Section(L("PDF·PowerPoint 슬라이드")) {
            HStack {
                TextField(L("파일"), text: $cfg.slides.path)
                Button(L("찾아보기…")) {
                    if let p = pickFile(types: [.pdf] + SlideConverter.deckExtensions.compactMap { UTType(filenameExtension: $0) }) {
                        cfg.slides.path = p
                        if !nameEdited { cfg.name = ((p as NSString).lastPathComponent as NSString).deletingPathExtension }
                    }
                }
            }
            if !cfg.slides.path.isEmpty { PDFThumbStrip(path: cfg.slides.path, deck: editing as? SlideDeckInput) }
            slideCommonRows
            Text(L("PDF와 PowerPoint(PPT·PPTX)·Keynote 파일을 그대로 쓸 수 있습니다. PowerPoint·Keynote는 맥의 미리보기 엔진으로 PDF로 바꿔서 보여 주며(애니메이션·화면 전환 효과는 빠짐), 원본을 다시 저장하면 같은 페이지를 유지한 채 바로 반영됩니다. 넘기기: Preview·Program 아래 ‹ 이전 · 다음 › 버튼, 입력 타일의 ‹ ›, 웹 리모컨, 단축키 NextPicture·PreviousPicture, MIDI, API. Google 슬라이드는 PDF나 PPTX로 내려받아 쓰세요."))
                .font(.caption).foregroundColor(.secondary)
        }
    }

    @ViewBuilder private var virtualSetSection: some View {
        let others = engine.inputs.filter { $0.id != editing?.id && $0.kind != .virtualSet }
        Section(L("가상 세트")) {
            HStack {
                TextField(L("배경 이미지"), text: $cfg.virtualSet.backgroundPath)
                Button(L("찾아보기…")) {
                    if let p = pickFile(types: [.png, .jpeg, .tiff, .heic, .image]) {
                        cfg.virtualSet.backgroundPath = p
                        cfg.virtualSet.backgroundInputID = nil
                    }
                }
            }
            Picker(L("또는 배경 입력"), selection: $cfg.virtualSet.backgroundInputID) {
                Text(L("없음")).tag(UUID?.none)
                ForEach(others) { Text("\(engine.number(of: $0)) \($0.name)").tag(UUID?.some($0.id)) }
            }
            Picker(L("진행자 (크로마키)"), selection: $cfg.virtualSet.presenterInputID) {
                Text(L("없음")).tag(UUID?.none)
                ForEach(others) { Text("\(engine.number(of: $0)) \($0.name)").tag(UUID?.some($0.id)) }
            }
            Picker(L("진행자 위치"), selection: Binding(get: { VirtualSetPreset(rawValue: cfg.virtualSet.preset) ?? .centre },
                                                     set: { p in
                                                         let v = p.placement
                                                         cfg.virtualSet.preset = p.rawValue
                                                         cfg.virtualSet.presenterX = v.x
                                                         cfg.virtualSet.presenterBottom = v.bottom
                                                         cfg.virtualSet.presenterScale = v.scale
                                                     })) {
                Text(L("가운데")).tag(VirtualSetPreset.centre)
                Text(L("왼쪽 1/3")).tag(VirtualSetPreset.leftThird)
                Text(L("오른쪽 1/3")).tag(VirtualSetPreset.rightThird)
                Text(L("전체")).tag(VirtualSetPreset.full)
            }
            LabeledContent(L("크기")) {
                Slider(value: $cfg.virtualSet.presenterScale, in: 0.2...1.2).frame(width: 220)
            }
            HStack {
                TextField(L("앞쪽 이미지"), text: $cfg.virtualSet.foregroundPath, prompt: Text(L("책상 등 투명 PNG")))
                Button(L("찾아보기…")) {
                    if let p = pickFile(types: [.png, .tiff, .image]) { cfg.virtualSet.foregroundPath = p }
                }
            }
            if let pid = cfg.virtualSet.presenterInputID, let p = engine.input(withID: pid), !p.adjust.keyOn {
                Label(Lf("%@의 Key 설정에서 Colour Key를 켜야 배경이 빠집니다.", p.name), systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundColor(.orange)
            }
        }
    }

    private func pickFiles(types: [UTType]) -> [String] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.urls.map { $0.path } : []
    }

    private func pickFile(types: [UTType]) -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
}

/// libomt is not installed: what to do (the OMT input and the OMT output show the same).
struct OMTInstallHint: View {
    var body: some View {
        Text(L("OMT 라이브러리(libomt)를 찾을 수 없습니다.")).foregroundColor(.orange)
        // 3.0.0: OMT is not bundled (install it once); say how and link the manual section
        Text(L("HongMix에는 OMT가 들어 있지 않습니다. 공식 라이브러리 2개(libomt, libvmx)를 /usr/local/lib에 한 번 설치한 뒤 HongMix를 다시 여세요."))
            .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        if let url = URL(string: AppLanguage.current == .ko
            ? "https://github.com/HongMix/HongMix/blob/main/docs/manual/ko/03-inputs.md#omt"
            : "https://github.com/HongMix/HongMix/blob/main/docs/manual/en/03-inputs.md#omt") {
            Link(destination: url) { Label(L("설치 방법 보기 (설명서)"), systemImage: "book") }
        }
    }
}
