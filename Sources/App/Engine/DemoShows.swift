import Foundation
import CoreGraphics

// The demo shows (Help › Try a Demo Project) as plain data: inputs, titles, layouts, what is on air, the crew.
// No engine and no UI here, so tests/demo can compile and check it alone; DemoProject.swift opens a show.
// Every name, team, town and song is made up.

enum DemoScene: String, CaseIterable, Identifiable {
    /// The saved keys of 3.0.1–3.0.6 stay: "interview" is the talk show now, "performance" the concert.
    case news, talk = "interview", sports, concert = "performance", basic
    var id: String { rawValue }

    /// The big cards; Basic is the small entry under them.
    static let shows: [DemoScene] = [.news, .talk, .sports, .concert]

    /// API names (DemoStart), any case; the old ones still work.
    static func named(_ s: String) -> DemoScene? {
        switch s.lowercased().replacingOccurrences(of: " ", with: "") {
        case "talk", "talkshow": return .talk
        case "concert": return .concert
        case let k: return DemoScene(rawValue: k)
        }
    }
    static let apiValues = "Value=news|talk|sports|concert|basic"

    var title: String {
        switch self {
        case .news: return L("뉴스")
        case .talk: return L("토크쇼")
        case .sports: return L("스포츠")
        case .concert: return L("콘서트")
        case .basic: return L("기본 (오프라인)")
        }
    }

    var symbol: String {
        switch self {
        case .news: return "newspaper"
        case .talk: return "person.2.wave.2"
        case .sports: return "sportscourt"
        case .concert: return "music.mic"
        case .basic: return "rectangle.split.3x3"
        }
    }

    /// What is inside (two short lines on the card, one for Basic).
    var features: [String] {
        switch self {
        case .news: return [L("속보 자막, 티커, 시계, 날씨"), L("앵커 스튜디오와 기자 2분할")]
        case .talk: return [L("카메라 앵글 4개 (가상 PTZ)"), L("2분할 대담, 카운트다운 화면")]
        case .sports: return [L("카메라 4대와 리플레이 A · B"), L("시계가 도는 스코어보드, 하프타임")]
        case .concert: return [L("카메라 5대와 3×3 멀티뷰"), L("가사 자막, ME 2로 LED 화면")]
        case .basic: return [L("컬러바, 오프닝 타이틀, 하단 자막, LIVE 로고")]
        }
    }

    var clips: [DemoClip] {
        switch self {
        case .news: return [.anchor, .reporter, .city]
        case .talk: return [.talkWide, .talkHost]
        case .sports: return [.court1, .court2, .court3, .court4]
        case .concert: return [.crowd, .stageLeft, .stageFront, .band, .vocal]
        case .basic: return []
        }
    }
}

/// A free Pexels clip (1080p). `bytes` = the size the server reported when it was chosen (progress estimate only).
/// `to` = seconds after which it starts again (Mark Out), 0 = the whole clip. Pages, authors and licence: tests/demo/REFERENCES.md.
/// Another clip in a slot needs a new file name: a file that is already downloaded is used again.
struct DemoClip: Equatable {
    let file: String
    let url: String
    let bytes: Int64
    let to: Double

    private init(_ file: String, _ path: String, _ bytes: Int64, to: Double = 0) {
        self.file = file
        self.url = "https://videos.pexels.com/video-files/" + path
        self.bytes = bytes
        self.to = to
    }

    static let anchor = DemoClip("news-studio.mp4", "7643839/7643839-hd_2048_1080_25fps.mp4", 3_928_820)
    static let reporter = DemoClip("news-reporter.mp4", "10464558/10464558-hd_2048_1080_25fps.mp4", 22_549_020, to: 20)   // then the camera leaves the reporter
    static let city = DemoClip("news-city.mp4", "12079562/12079562-hd_1920_1080_30fps.mp4", 26_068_379)
    static let talkWide = DemoClip("talk-booth.mp4", "7599374/7599374-hd_2048_1080_25fps.mp4", 7_773_409)
    static let talkHost = DemoClip("talk-booth-host.mp4", "7599378/7599378-hd_2048_1080_25fps.mp4", 4_977_355)
    static let court1 = DemoClip("sports-1.mp4", "6777200/6777200-hd_2048_1080_25fps.mp4", 12_849_479, to: 8.5)           // play, up to the basket
    static let court2 = DemoClip("sports-2.mp4", "6777198/6777198-hd_2048_1080_25fps.mp4", 15_716_494, to: 10)
    static let court3 = DemoClip("sports-3.mp4", "6777264/6777264-hd_2048_1080_25fps.mp4", 6_160_313, to: 7)              // then the maker's name on the ball
    static let court4 = DemoClip("sports-4.mp4", "6777203/6777203-hd_2048_1080_25fps.mp4", 9_223_555)
    // one band on one stage
    static let crowd = DemoClip("concert-crowd.mp4", "9006069/9006069-hd_1920_1080_25fps.mp4", 7_743_514)
    static let stageLeft = DemoClip("concert-left.mp4", "9007934/9007934-hd_1920_1080_25fps.mp4", 8_987_217)
    static let stageFront = DemoClip("concert-front.mp4", "9006139/9006139-hd_1920_1080_25fps.mp4", 11_139_670)
    static let band = DemoClip("concert-band.mp4", "9006141/9006141-hd_1920_1080_25fps.mp4", 7_072_230)
    static let vocal = DemoClip("concert-vocal.mp4", "9006146/9006146-hd_1920_1080_25fps.mp4", 9_623_556)

    /// Its still for the demo card (Resources/demo); only clips on a card have one.
    var still: String { (file as NSString).deletingPathExtension + ".jpg" }

    static let folder: URL = {
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Movies")
        return movies.appendingPathComponent("HongMix/Demo", isDirectory: true)
    }()

    var path: String { DemoClip.folder.appendingPathComponent(file).path }

    /// Downloaded and looks like an MP4 (an interrupted download never gets this name: it is moved in at the end).
    var isReady: Bool { DemoClip.looksLikeMP4(URL(fileURLWithPath: path)) }

    static func looksLikeMP4(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        guard let head = try? h.read(upToCount: 12), head.count == 12,
              String(decoding: head[4..<8], as: UTF8.self) == "ftyp" else { return false }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return size > 200_000
    }
}

/// One input of a demo show.
struct DemoInput: Identifiable {
    enum Kind {
        case clip(DemoClip)
        case title(TitleDocument)
        case layout(MultiLayoutSettings)
        case virtualPTZ(of: UUID, VirtualPTZConfig)
        case replay(Int)                    // channel 0 = A, 1 = B
        case bars
    }
    let id = UUID()
    let name: String
    let kind: Kind

    init(_ name: String, _ kind: Kind) { self.name = name; self.kind = kind }
    var document: TitleDocument? { if case .title(let d) = kind { return d }; return nil }
}

/// A small CSV written next to the clips and linked to a title field as a data source.
struct DemoData {
    let file: String
    let name: String
    let csv: String
    let input: UUID
    let field: String
    let target: DataTarget                  // .allRows = a ticker, .table = a table
}

/// ME 2 as the show opens it: on its own (not following), one overlay on.
struct DemoME2 {
    let name: String
    let program: UUID, preview: UUID, overlay: UUID
}

/// One person on the pretend intercom crew.
struct DemoCrewMember {
    let number: Int
    let role: String
    let name: String
    let input: UUID
}

struct DemoShow {
    let scene: DemoScene
    var inputs: [DemoInput] = []
    var program = UUID(), preview = UUID()
    /// Overlay channel (1–8) → input: on air when the show opens.
    var overlays: [(channel: Int, input: UUID)] = []
    /// Waiting on its channel, off: one press of the overlay key brings it in.
    var ready: [(channel: Int, input: UUID)] = []
    var multiViews: [MultiViewConfig] = []
    /// TransitionType raw value and length, four of them.
    var transitions: [(type: String, ms: Int)] = [("fade", 500), ("wipe", 500), ("slide", 500), ("zoom", 500)]
    var me2: DemoME2?
    var replayCameras: [UUID] = []
    var data: [DemoData] = []
    /// Scoreboard whose game clock counts down from here.
    var gameClock: (input: UUID, seconds: Double)?
    var crew: [DemoCrewMember] = []

    func input(_ id: UUID) -> DemoInput? { inputs.first { $0.id == id } }

    static func make(_ s: DemoScene) -> DemoShow {
        switch s {
        case .news: return news()
        case .talk: return talk()
        case .sports: return sports()
        case .concert: return concert()
        case .basic: return basic()
        }
    }
}

// MARK: - Design helpers

private typealias F = TitleField

private func box(_ id: String, _ color: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, radius: Double = 0,
                 to color2: String = "", _ edit: (inout TitleField) -> Void = { _ in }) -> TitleField {
    var f = F(id: id, kind: .shape, color: color, x: x, y: y, w: w, h: h, cornerRadius: radius)
    f.color2 = color2
    edit(&f)
    return f
}

private func words(_ id: String, _ text: String, _ color: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ size: Double,
                   bold: Bool = true, align: String = "left", mode: TitleTextMode = .plain,
                   _ edit: (inout TitleField) -> Void = { _ in }) -> TitleField {
    var f = F(id: id, mode: mode, text: text, color: color, x: x, y: y, w: w, h: h, fontSize: size, bold: bold, align: align)
    edit(&f)
    return f
}

/// A full-screen top-to-bottom gradient.
private func wall(_ top: String, _ bottom: String) -> TitleField {
    box("Wall.Fill", top, 0, 0, 1, 1) {
        $0.gradient = [TitleGradientStop(pos: 0, color: top), TitleGradientStop(pos: 1, color: bottom)]
        $0.gradX0 = 0.5; $0.gradY0 = 0; $0.gradX1 = 0.5; $0.gradY1 = 1
    }
}

private func doc(_ template: TitleTemplate, _ effect: TitleAnimation, seconds: Double = 0.45, _ fields: [TitleField]) -> TitleDocument {
    var d = TitleDocument(template: template)
    d.fields = fields
    d.inOutEffect = effect
    d.animateSeconds = seconds
    return d
}

private func layoutBox(_ input: UUID, zoom: Double = 1, panX: Double = 0, panY: Double = 0, border: Double = 0, color: String = "#FFFFFF") -> MLBox {
    var b = MLBox()
    b.inputID = input; b.zoom = zoom; b.panX = panX; b.panY = panY; b.border = border; b.borderColor = color
    return b
}

private func layoutScene(_ name: String, _ rects: [Int: MLRect]) -> MLScene {
    var s = MLScene(name: name)
    for (k, r) in rects { s.boxes[k] = MLSceneBox(visible: true, rect: r) }
    return s
}

private func layout(background: UUID, _ boxes: [MLBox], _ scenes: [MLScene]) -> MultiLayoutSettings {
    var s = MultiLayoutSettings()
    for (k, b) in boxes.enumerated() { s.boxes[k] = b }
    s.scenes = scenes
    s.background = MLBackground(kind: .input, inputID: background)
    return s
}

/// Preview and Program large, then the show's sources in order.
private func classicMultiView(_ inputs: [DemoInput]) -> MultiViewConfig {
    var cells: [MultiViewSlot] = [.preview, .program]
    for k in 0..<8 { cells.append(inputs.indices.contains(k) ? .input(inputs[k].id) : .empty) }
    return MultiViewConfig(name: "MultiView 1", layout: .bigTop, slots: cells)
}

// MARK: - 1. News

private enum News {
    static let navy = "#071A38", deep = "#0B2A5B", blue = "#1557C0", red = "#D4122A", white = "#FFFFFF", pale = "#C9D8F0"

    /// The set behind the 2-box.
    static func set(_ extra: [TitleField]) -> TitleDocument {
        let base: [TitleField] = [
            wall("#0E3470", "#040E20"),
            box("Beam1.Fill", "#1557C033", -0.1, 0.05, 0.5, 0.16) { $0.rotation = -18 },
            box("Beam2.Fill", "#2E7BE833", 0.05, 0.36, 0.7, 0.07) { $0.rotation = -18 },
            box("Beam3.Fill", "#1557C02E", 0.45, 0.62, 0.8, 0.13) { $0.rotation = -18 },
            box("Desk.Fill", "#0B2A5B", 0, 0.9, 1, 0.1, to: "#1557C0"),
            box("DeskLine.Fill", "#5FA2FF", 0, 0.896, 1, 0.005),
        ]
        return doc(.blank, .fade, base + extra)
    }

    static func strap() -> TitleDocument {
        doc(.lowerThird, .wipe, [
            box("Label.Fill", red, 0.05, 0.705, 0.13, 0.055),
            words("Label.Text", L("속보"), white, 0.055, 0.708, 0.12, 0.049, 0.033, align: "center"),
            box("Background.Fill", "#FFFFFFF5", 0.05, 0.76, 0.9, 0.082),
            box("Accent.Fill", red, 0.05, 0.76, 0.007, 0.135),
            words("Headline.Text", L("새빛대교 선로 점검, 열차 운행 지연"), navy, 0.072, 0.766, 0.86, 0.07, 0.05),
            box("Sub.Fill", "#0B2A5BF5", 0.057, 0.842, 0.893, 0.053),
            words("Description.Text", L("인명 피해 없음 · 오후 2시부터 정상 운행 예정"), white, 0.072, 0.845, 0.86, 0.047, 0.031, bold: false),
        ])
    }

    static func ticker(_ line: String) -> TitleDocument {
        var d = doc(.ticker, .slideUp, [
            box("Background.Fill", "#040E20F5", 0, 0.93, 1, 0.07),
            box("Line.Fill", blue, 0, 0.927, 1, 0.004),
            words("Ticker.Text", line, white, 0.14, 0.938, 0.86, 0.054, 0.033, bold: false, mode: .ticker),
            box("Label.Fill", blue, 0, 0.93, 0.14, 0.07),
            words("Label.Text", L("주요 뉴스"), white, 0.006, 0.938, 0.128, 0.054, 0.027, align: "center"),
        ])
        d.tickerSpeed = 0.08
        return d
    }

    static func bug() -> TitleDocument {
        doc(.clock, .fade, [
            box("Live.Fill", red, 0.05, 0.055, 0.06, 0.045),
            words("Live.Text", "LIVE", white, 0.052, 0.057, 0.056, 0.041, 0.028, align: "center"),
            box("Clock.Fill", "#040E20E0", 0.11, 0.055, 0.105, 0.045),
            words("Time.Text", "", white, 0.114, 0.057, 0.097, 0.041, 0.028, align: "center", mode: .clock),
            box("Logo.Fill", "#FFFFFFF2", 0.835, 0.055, 0.115, 0.045),
            words("Logo.Text", L("하루뉴스"), navy, 0.839, 0.057, 0.107, 0.041, 0.028, align: "center"),
        ])
    }

    static func name(_ who: String, _ what: String) -> TitleDocument {
        doc(.nameStrap, .slideLeft, [
            box("Background.Fill", "#0B2A5BF5", 0.05, 0.6, 0.3, 0.092),
            box("Accent.Fill", "#5FA2FF", 0.05, 0.6, 0.006, 0.092),
            words("Headline.Text", who, white, 0.068, 0.604, 0.27, 0.05, 0.04),
            words("Description.Text", what, pale, 0.068, 0.65, 0.27, 0.036, 0.026, bold: false),
        ])
    }

    static let towns: [(high: Int, low: Int, x: Double, y: Double)] = [
        (4, -3, 0.155, 0.30), (6, 0, 0.09, 0.52), (3, -5, 0.31, 0.40), (5, -2, 0.22, 0.64), (7, 1, 0.37, 0.72),
    ]
    /// In the order of `towns`.
    static var townNames: [String] { [L("한별시"), L("새빛항"), L("솔내"), L("푸른들"), L("달맞이")] }
    static var skies: [String] { [L("맑음"), L("구름 조금"), L("눈 조금"), L("맑음"), L("흐림")] }

    static var weatherCSV: String {
        var rows: [[String]] = [[L("지역"), L("날씨"), L("최저"), L("최고")]]
        for (k, t) in towns.enumerated() { rows.append([townNames[k], skies[k], "\(t.low)°", "\(t.high)°"]) }
        return DataFormats.csv(rows)
    }

    static func weather() -> TitleDocument {
        var f = [
            wall("#0E3470", "#040E20"),
            box("Map.Fill", "#12427F", 0.05, 0.22, 0.42, 0.62, radius: 0.02),
            box("Land1.Fill", "#1F6B6E", 0.08, 0.25, 0.24, 0.36) { $0.ellipse = true },
            box("Land2.Fill", "#1F6B6E", 0.17, 0.4, 0.28, 0.42) { $0.ellipse = true },
            box("River.Fill", "#2E7BE8", 0.09, 0.51, 0.35, 0.014) { $0.rotation = 14 },
            box("Accent.Fill", red, 0.05, 0.08, 0.008, 0.09),
            words("Headline.Text", L("내일의 날씨"), white, 0.07, 0.08, 0.6, 0.09, 0.066),
        ]
        for (k, t) in towns.enumerated() {
            f.append(box("Dot\(k + 1).Fill", "#FFFFFFF2", t.x, t.y, 0.058, 0.062, radius: 0.031))
            f.append(words("Temp\(k + 1).Text", "\(t.high)°", navy, t.x + 0.004, t.y + 0.006, 0.05, 0.05, 0.036, align: "center"))
            f.append(words("Town\(k + 1).Text", townNames[k], white, t.x - 0.031, t.y + 0.063, 0.12, 0.036, 0.023, align: "center"))
        }
        f.append(F(id: "Table.Data", kind: .table, text: weatherCSV, x: 0.51, y: 0.22, w: 0.44, h: 0.62, fontSize: 0.038).with {
            $0.tableHeaderFill = blue; $0.tableRowFill = "#0B2A5BE6"; $0.tableAltFill = "#12427FE6"
        })
        return doc(.dataTable, .fade, f)
    }

    static var headlines: [String] {
        [L("새빛대교 열차, 오후 2시부터 정상 운행 예정"), L("한별시 도서관 야간 개방 다음 달 시작"), L("솔내시장 겨울 축제 주말 개막"),
         L("푸른들 스마트팜 딸기 첫 수확"), L("내일 아침 영하 3도, 낮부터 맑음")]
    }
}

private extension DemoShow {
    static func news() -> DemoShow {
        let frame = DemoInput(L("자료 화면 틀"), .title(doc(.blank, .fade, [
            box("Photo.Fill", "#071A38F5", 0.65, 0.435, 0.3, 0.05),
            box("Photo.Line", News.red, 0.65, 0.485, 0.3, 0.006),
            words("Photo.Text", L("새빛대교 현장"), News.white, 0.662, 0.438, 0.276, 0.044, 0.03),
        ])))
        let splitSet = DemoInput(L("2분할 세트"), .title(News.set([
            box("LeftName.Fill", "#FFFFFFF5", 0.05, 0.6, 0.44, 0.06),
            words("LeftName.Text", L("스튜디오 · 서지완 앵커"), News.navy, 0.065, 0.605, 0.41, 0.05, 0.033),
            box("RightName.Fill", "#FFFFFFF5", 0.51, 0.6, 0.44, 0.06),
            words("RightName.Text", L("새빛대교 · 문하린 기자"), News.navy, 0.525, 0.605, 0.41, 0.05, 0.033),
        ])))
        let anchor = DemoInput(L("CAM 1 앵커"), .clip(.anchor))
        let reporter = DemoInput(L("CAM 2 현장 기자"), .clip(.reporter))
        let city = DemoInput(L("자료 화면 (철교)"), .clip(.city))
        // the anchor fills the screen, the footage sits over the shoulder
        let studio = DemoInput(L("스튜디오"), .layout(layout(background: splitSet.id, [
            layoutBox(anchor.id, zoom: 1.2, panX: 1, panY: -0.5), layoutBox(city.id, border: 3), layoutBox(frame.id),
        ], [
            layoutScene(L("앵커 + 자료 화면"), [0: .full, 1: MLRect(x: 0.65, y: 0.135, w: 0.3, h: 0.3), 2: .full]),
            layoutScene(L("자료 화면 전체"), [1: .full]),
        ])))
        let split = DemoInput(L("기자 연결 2분할"), .layout(layout(background: splitSet.id, [
            layoutBox(anchor.id, zoom: 1.3, panY: -0.6, border: 3), layoutBox(reporter.id, zoom: 1.3, panX: 1, panY: -0.9, border: 3),
        ], [layoutScene(L("2분할"), [0: MLRect(x: 0.05, y: 0.14, w: 0.44, h: 0.46), 1: MLRect(x: 0.51, y: 0.14, w: 0.44, h: 0.46)])])))
        let weather = DemoInput(L("날씨 화면"), .title(News.weather()))
        let strap = DemoInput(L("속보 자막"), .title(News.strap()))
        let ticker = DemoInput(L("뉴스 티커"), .title(News.ticker(News.headlines.joined(separator: "  •  "))))
        let bug = DemoInput(L("로고 + 시계"), .title(News.bug()))
        let anchorName = DemoInput(L("앵커 이름 자막"), .title(News.name(L("서지완"), L("하루뉴스 앵커"))))

        var s = DemoShow(scene: .news)
        s.inputs = [studio, split, anchor, reporter, city, weather, strap, ticker, bug, anchorName, frame, splitSet]
        s.program = studio.id
        s.preview = split.id
        s.overlays = [(1, strap.id), (2, ticker.id), (3, bug.id)]
        s.ready = [(4, anchorName.id)]
        s.transitions = [("fade", 400), ("wipe", 500), ("slide", 500), ("dip", 1000)]
        s.multiViews = [classicMultiView(s.inputs)]
        s.data = [
            DemoData(file: "news-headlines.csv", name: L("주요 뉴스"), csv: DataFormats.csv([[L("헤드라인")]] + News.headlines.map { [$0] }),
                     input: ticker.id, field: "Ticker.Text", target: .allRows),
            DemoData(file: "news-weather.csv", name: L("날씨"), csv: News.weatherCSV, input: weather.id, field: "Table.Data", target: .table),
        ]
        s.crew = [
            DemoCrewMember(number: 1, role: L("카메라 1"), name: L("한도윤"), input: anchor.id),
            DemoCrewMember(number: 2, role: L("현장 카메라"), name: L("배서진"), input: reporter.id),
            DemoCrewMember(number: 3, role: L("기자"), name: L("문하린"), input: reporter.id),
            DemoCrewMember(number: 4, role: L("자막 담당"), name: L("오세아"), input: strap.id),
        ]
        return s
    }
}

// MARK: - 2. Talk show

private enum Talk {
    static let night = "#1E1420", plum = "#3A2336", amber = "#F2A541", cream = "#FFF4E0", soft = "#D9C3B0"

    static func set(_ extra: [TitleField]) -> TitleDocument {
        let base: [TitleField] = [
            wall("#4A2C40", "#150D17"),
            box("Moon.Fill", "#F2A54126", 0.6, -0.35, 0.62, 1.1) { $0.ellipse = true },
            box("Glow.Fill", "#F2A5411F", -0.25, 0.45, 0.6, 1.07) { $0.ellipse = true },
        ]
        return doc(.blank, .fade, base + extra)
    }

    static func name(_ who: String, _ what: String, right: Bool = false) -> TitleDocument {
        let x = right ? 0.6 : 0.06
        return doc(.nameStrap, right ? .slideRight : .slideLeft, [
            box("Background.Fill", "#1E1420EB", x, 0.7, 0.34, 0.125, radius: 0.014),
            box("Accent.Fill", amber, x + 0.014, 0.72, 0.005, 0.085),
            words("Headline.Text", who, cream, x + 0.032, 0.71, 0.295, 0.062, 0.048),
            words("Description.Text", what, soft, x + 0.032, 0.77, 0.295, 0.042, 0.029, bold: false),
        ])
    }

    static func bug() -> TitleDocument {
        doc(.liveBug, .fade, [
            box("Live.Fill", "#E0342B", 0.06, 0.06, 0.06, 0.045, radius: 0.0225),
            words("Live.Text", "LIVE", "#FFFFFF", 0.063, 0.062, 0.054, 0.041, 0.027, align: "center"),
            words("Logo.Text", L("늦은 창가"), cream, 0.74, 0.055, 0.2, 0.055, 0.038, align: "right") { $0.shadow = true },
        ])
    }

    static func info() -> TitleDocument {
        var d = doc(.ticker, .slideUp, [
            box("Background.Fill", "#1E1420EB", 0, 0.915, 1, 0.06),
            box("Line.Fill", amber, 0, 0.912, 1, 0.004),
            words("Ticker.Text", L("다음 주 손님은 그림책 작가 차은솔 님입니다  •  질문은 방송 게시판에 남겨 주세요  •  늦은 창가, 매주 금요일 밤 11시"),
                  cream, 0, 0.921, 1, 0.048, 0.031, bold: false, mode: .ticker),
        ])
        d.tickerSpeed = 0.07
        return d
    }

    static func opening() -> TitleDocument {
        doc(.titleCard, .fade, seconds: 0.8, [
            wall("#4A2C40", "#150D17"),
            box("Moon.Fill", "#F2A541", 0.68, 0.14, 0.18, 0.32) { $0.ellipse = true; $0.animIn = "slideUp"; $0.inDuration = 1.4 },
            box("Sill.Fill", "#0D080F", 0, 0.82, 1, 0.18),
            words("Tag.Text", L("금요일 밤의 대화"), amber, 0.09, 0.3, 0.55, 0.06, 0.04) { $0.inDelay = 0.3 },
            words("Headline.Text", L("늦은 창가"), cream, 0.09, 0.37, 0.62, 0.17, 0.115) { $0.inDelay = 0.5 },
            box("Accent.Fill", amber, 0.09, 0.57, 0.1, 0.008) { $0.inDelay = 0.8 },
            words("Description.Text", L("오늘의 손님: 건축가 노은설"), soft, 0.09, 0.61, 0.6, 0.065, 0.045, bold: false) { $0.inDelay = 0.9 },
        ])
    }

    static func pause() -> TitleDocument {
        var d = doc(.brb, .fade, seconds: 0.8, [
            wall("#4A2C40", "#150D17"),
            box("Moon.Fill", "#F2A54133", 0.29, 0.02, 0.42, 0.747) { $0.ellipse = true },
            words("Logo.Text", L("늦은 창가"), amber, 0.2, 0.14, 0.6, 0.065, 0.045, align: "center"),
            words("Headline.Text", L("잠시 후 돌아옵니다"), cream, 0.1, 0.25, 0.8, 0.12, 0.085, align: "center"),
            words("Time.Text", "", "#FFFFFF", 0.25, 0.4, 0.5, 0.22, 0.19, align: "center", mode: .countdown),
            box("Accent.Fill", amber, 0.45, 0.66, 0.1, 0.007),
            words("Description.Text", L("2부: 오래된 집을 고치는 법"), soft, 0.15, 0.7, 0.7, 0.065, 0.043, bold: false, align: "center"),
        ])
        d.countdownSeconds = 180
        return d
    }
}

private extension DemoShow {
    static func talk() -> DemoShow {
        let wide = DemoInput(L("CAM 1 투샷"), .clip(.talkWide))
        let host = DemoInput(L("CAM 3 진행자"), .clip(.talkHost))
        var g = VirtualPTZConfig()
        g.box = VPTZBox(cx: 0.31, cy: 0.56, w: 0.46)
        g.presets = [VPTZPreset(number: 1, name: L("상반신"), box: g.box), VPTZPreset(number: 2, name: L("클로즈업"), box: VPTZBox(cx: 0.31, cy: 0.52, w: 0.32))]
        let guest = DemoInput(L("CAM 2 게스트 (가상 PTZ)"), .virtualPTZ(of: wide.id, g))
        // one person in this camera, so the face it follows is always the host
        var h = VirtualPTZConfig()
        h.box = VPTZBox(cx: 0.56, cy: 0.45, w: 0.6)
        h.following = true
        h.followWidth = 0.6
        let close = DemoInput(L("CAM 4 진행자 얼굴 따라가기 (가상 PTZ)"), .virtualPTZ(of: host.id, h))
        let set = DemoInput(L("2분할 세트"), .title(Talk.set([
            words("Topic.Text", L("오늘의 이야기: 오래된 집의 두 번째 삶"), Talk.cream, 0.16, 0.12, 0.68, 0.065, 0.042, align: "center"),
            words("GuestName.Text", L("건축가 노은설"), Talk.cream, 0.05, 0.815, 0.44, 0.055, 0.037, align: "center"),
            words("HostName.Text", L("진행 윤세담"), Talk.cream, 0.51, 0.815, 0.44, 0.055, 0.037, align: "center"),
        ])))
        var two = layout(background: set.id, [
            layoutBox(wide.id, zoom: 1.7, panX: -0.75, panY: 0.3, border: 4, color: Talk.amber),
            layoutBox(host.id, zoom: 1.1, panX: 0.3, panY: 0.2, border: 4, color: Talk.amber),
        ], [layoutScene(L("2분할"), [0: MLRect(x: 0.05, y: 0.21, w: 0.44, h: 0.59), 1: MLRect(x: 0.51, y: 0.21, w: 0.44, h: 0.59)]),
            layoutScene(L("진행자 크게"), [0: MLRect(x: 0.05, y: 0.35, w: 0.33, h: 0.45), 1: MLRect(x: 0.4, y: 0.21, w: 0.55, h: 0.59)])])
        for k in two.boxes.indices { two.boxes[k].radius = 18 }
        two.animateOnAir = true
        let split = DemoInput(L("2분할 대담"), .layout(two))
        let opening = DemoInput(L("오프닝 타이틀"), .title(Talk.opening()))
        let pause = DemoInput(L("잠시 후 (카운트다운)"), .title(Talk.pause()))
        let guestName = DemoInput(L("게스트 이름 자막"), .title(Talk.name(L("노은설"), L("건축가"))))
        let hostName = DemoInput(L("진행자 이름 자막"), .title(Talk.name(L("윤세담"), L("늦은 창가 진행"), right: true)))
        let bug = DemoInput(L("프로그램 로고 + LIVE"), .title(Talk.bug()))
        let info = DemoInput(L("안내 띠"), .title(Talk.info()))

        var s = DemoShow(scene: .talk)
        s.inputs = [wide, guest, host, close, split, opening, pause, guestName, hostName, bug, info, set]
        s.program = split.id
        s.preview = wide.id
        s.overlays = [(1, bug.id), (2, info.id)]
        s.ready = [(3, guestName.id), (4, hostName.id)]
        s.transitions = [("fade", 600), ("merge", 700), ("slide", 600), ("dip", 1200)]
        s.multiViews = [classicMultiView(s.inputs)]
        s.crew = [
            DemoCrewMember(number: 1, role: L("카메라 1"), name: L("신겨레"), input: wide.id),
            DemoCrewMember(number: 2, role: L("카메라 2"), name: L("류가람"), input: guest.id),
            DemoCrewMember(number: 3, role: L("카메라 3"), name: L("고은결"), input: host.id),
            DemoCrewMember(number: 4, role: L("플로어"), name: L("남지호"), input: split.id),
        ]
        return s
    }
}

// MARK: - 3. Sports

private enum Sports {
    static let ink = "#0D1117", panel = "#0D1117F0", lime = "#C8F031", white = "#FFFFFF", grey = "#A9B4C2", dark = "#3B4450", blue = "#1F6FD6"

    static func scoreboard() -> TitleDocument {
        doc(.scoreboard, .slideDown, [
            box("Background.Fill", panel, 0.05, 0.055, 0.475, 0.07),
            box("A.Fill", dark, 0.05, 0.055, 0.125, 0.07),
            words("TeamA.Text", L("레이븐스"), white, 0.056, 0.063, 0.113, 0.054, 0.033, align: "center"),
            words("ScoreA.Text", "48", lime, 0.178, 0.06, 0.05, 0.06, 0.046, align: "center"),
            box("B.Fill", blue, 0.231, 0.055, 0.125, 0.07),
            words("TeamB.Text", L("웨이브"), white, 0.237, 0.063, 0.113, 0.054, 0.033, align: "center"),
            words("ScoreB.Text", "45", lime, 0.359, 0.06, 0.05, 0.06, 0.046, align: "center"),
            words("Period.Text", "3Q", grey, 0.412, 0.063, 0.035, 0.054, 0.03, align: "center"),
            words("Clock.Text", "06:42", white, 0.45, 0.063, 0.07, 0.054, 0.035, align: "center"),
        ])
    }

    static func bug() -> TitleDocument {
        doc(.liveBug, .fade, [
            box("Live.Fill", "#E0342B", 0.89, 0.055, 0.06, 0.045),
            words("Live.Text", "LIVE", white, 0.892, 0.057, 0.056, 0.041, 0.028, align: "center"),
            words("Logo.Text", L("한별 여자농구 리그"), white, 0.66, 0.057, 0.22, 0.041, 0.027, align: "right") { $0.shadow = true },
        ])
    }

    static func replayTag() -> TitleDocument {
        doc(.liveBug, .slideRight, [
            box("Background.Fill", lime, 0.79, 0.82, 0.16, 0.065),
            words("Label.Text", "REPLAY", ink, 0.795, 0.826, 0.15, 0.053, 0.038, align: "center"),
        ])
    }

    static func player() -> TitleDocument {
        doc(.playerCard, .slideLeft, [
            box("Background.Fill", panel, 0.05, 0.69, 0.42, 0.2),
            box("Accent.Fill", lime, 0.05, 0.69, 0.008, 0.2),
            words("Team.Text", L("레이븐스 · 가드"), lime, 0.075, 0.7, 0.38, 0.042, 0.029),
            words("Headline.Text", L("오유나"), white, 0.075, 0.742, 0.38, 0.08, 0.064),
            words("Description.Text", L("오늘 14득점 · 5도움 · 3가로채기"), grey, 0.075, 0.828, 0.385, 0.046, 0.029, bold: false),
        ])
    }

    static func halfTime() -> TitleDocument {
        let stats = DataFormats.csv([[L("레이븐스"), L("전반 기록"), L("웨이브")], ["47%", L("야투 성공률"), "42%"],
                                     ["19", L("리바운드"), "21"], ["8", L("어시스트"), "6"], ["5", L("실책"), "7"]])
        return doc(.titleCard, .fade, seconds: 0.6, [
            wall("#1B2430", "#07090D"),
            box("Left.Fill", dark, 0, 0.22, 0.5, 0.27, to: "#1B2430"),
            box("Right.Fill", "#143E78", 0.5, 0.22, 0.5, 0.27, to: blue),
            box("Accent.Fill", lime, 0.4, 0.185, 0.2, 0.008),
            words("Headline.Text", L("하프타임"), white, 0.2, 0.07, 0.6, 0.105, 0.08, align: "center"),
            words("TeamA.Text", L("레이븐스"), white, 0.05, 0.3, 0.27, 0.11, 0.068),
            words("ScoreA.Text", "31", lime, 0.33, 0.26, 0.15, 0.19, 0.15, align: "center"),
            words("ScoreB.Text", "28", lime, 0.52, 0.26, 0.15, 0.19, 0.15, align: "center"),
            words("TeamB.Text", L("웨이브"), white, 0.68, 0.3, 0.27, 0.11, 0.068, align: "right"),
            F(id: "Table.Data", kind: .table, text: stats, x: 0.2, y: 0.54, w: 0.6, h: 0.36, fontSize: 0.036).with {
                $0.tableHeaderFill = "#0D1117"; $0.tableRowFill = "#1B2430E6"; $0.tableAltFill = "#263241E6"
            },
        ])
    }
}

private extension DemoShow {
    static func sports() -> DemoShow {
        let cams = [DemoInput(L("CAM 1 코트 전체"), .clip(.court1)), DemoInput(L("CAM 2 골 밑"), .clip(.court2)),
                    DemoInput(L("CAM 3 선수"), .clip(.court3)), DemoInput(L("CAM 4 벤치"), .clip(.court4))]
        let a = DemoInput("Replay A", .replay(0)), b = DemoInput("Replay B", .replay(1))
        let player = DemoInput(L("선수 소개 자막"), .title(Sports.player()))
        let half = DemoInput(L("하프타임 화면"), .title(Sports.halfTime()))
        let score = DemoInput(L("스코어보드"), .title(Sports.scoreboard()))
        let bug = DemoInput(L("리그 로고 + LIVE"), .title(Sports.bug()))
        let tag = DemoInput(L("리플레이 표시"), .title(Sports.replayTag()))

        var s = DemoShow(scene: .sports)
        s.inputs = cams + [a, b, half, player, score, bug, tag]
        s.program = cams[0].id
        s.preview = cams[2].id
        s.overlays = [(1, score.id), (2, bug.id)]
        s.ready = [(3, player.id), (4, tag.id)]
        s.transitions = [("fade", 300), ("wipe", 400), ("fly", 500), ("crossZoom", 500)]
        s.multiViews = [classicMultiView(s.inputs)]
        s.replayCameras = cams.map(\.id)
        s.gameClock = (score.id, 402)
        s.crew = [
            DemoCrewMember(number: 1, role: L("카메라 1"), name: L("표승우"), input: cams[0].id),
            DemoCrewMember(number: 2, role: L("카메라 2"), name: L("금나래"), input: cams[1].id),
            DemoCrewMember(number: 3, role: L("카메라 3"), name: L("도하준"), input: cams[2].id),
            DemoCrewMember(number: 4, role: L("카메라 4"), name: L("석예린"), input: cams[3].id),
            DemoCrewMember(number: 5, role: L("리플레이 담당"), name: L("변지안"), input: a.id),
        ]
        return s
    }
}

// MARK: - 4. Concert

private enum Concert {
    static let night = "#0B0714", violet = "#5B2BE0", pink = "#FF2E88", white = "#FFFFFF", lilac = "#CDBDF5"

    static func song() -> TitleDocument {
        doc(.ltGradient, .wipe, seconds: 0.6, [
            box("Background.Fill", "#5B2BE0F2", 0.05, 0.74, 0.51, 0.09, to: "#FF2E88F2"),
            words("Headline.Text", L("첫차를 기다리며"), white, 0.068, 0.747, 0.48, 0.076, 0.054),
            box("Sub.Fill", "#0B0714E6", 0.05, 0.83, 0.34, 0.052),
            words("Description.Text", L("달빛정류장"), lilac, 0.068, 0.833, 0.31, 0.046, 0.031, bold: false),
        ])
    }

    static func lyrics() -> TitleDocument {
        let lines = [L("불 꺼진 정류장에 눈이 내리면"), L("우리의 노래가 길을 비춘다"), L("첫차가 올 때까지 여기 있을게"), L("새벽의 끝에서 다시 만나자")]
        var d = doc(.fullText, .fade, seconds: 0.3, [
            words("Lyric.Text", lines[0], white, 0.1, 0.87, 0.8, 0.075, 0.054, align: "center") {
                $0.shadow = true; $0.strokeColor = "#0B0714"; $0.strokeWidth = 4
            },
        ])
        d.presets = lines.map { ["Lyric.Text": $0] }       // the next line = the next preset
        d.selectedPreset = 0
        return d
    }

    static func bug() -> TitleDocument {
        doc(.liveBug, .fade, [
            box("Live.Fill", pink, 0.05, 0.055, 0.06, 0.045, radius: 0.0225),
            words("Live.Text", "LIVE", white, 0.053, 0.057, 0.054, 0.041, 0.027, align: "center"),
            words("Logo.Text", L("겨울밤 콘서트"), white, 0.7, 0.052, 0.25, 0.05, 0.034, align: "right") { $0.shadow = true },
        ])
    }

    static func stage(_ extra: [TitleField]) -> TitleDocument {
        let base: [TitleField] = [
            wall("#2A1266", night),
            box("Beam1.Fill", "#FF2E8840", 0.02, -0.2, 0.07, 1.5) { $0.rotation = 24 },
            box("Beam2.Fill", "#5B2BE066", 0.25, -0.2, 0.07, 1.5) { $0.rotation = 12 },
            box("Beam3.Fill", "#5B2BE066", 0.68, -0.2, 0.07, 1.5) { $0.rotation = -12 },
            box("Beam4.Fill", "#FF2E8840", 0.91, -0.2, 0.07, 1.5) { $0.rotation = -24 },
        ]
        return doc(.titleCard, .fade, seconds: 0.8, base + extra)
    }

    static func opening() -> TitleDocument {
        stage([
            words("Tag.Text", L("겨울밤 콘서트"), lilac, 0.2, 0.26, 0.6, 0.07, 0.048, align: "center"),
            words("Headline.Text", L("달빛정류장"), white, 0.08, 0.35, 0.84, 0.21, 0.16, align: "center"),
            box("Accent.Fill", violet, 0.36, 0.59, 0.28, 0.01, to: pink),
            words("Description.Text", L("곧 공연을 시작합니다"), white, 0.2, 0.63, 0.6, 0.07, 0.046, bold: false, align: "center"),
        ])
    }

    static func led() -> TitleDocument {
        stage([words("Headline.Text", L("달빛정류장"), white, 0.05, 0.33, 0.9, 0.28, 0.19, align: "center") {
            $0.glowColor = pink; $0.glowSize = 0.3
        }])
    }

    static func ledBand() -> TitleDocument {
        doc(.lowerThird, .slideUp, [
            box("Background.Fill", "#5B2BE0F2", 0, 0.8, 1, 0.2, to: "#FF2E88F2"),
            words("Headline.Text", L("첫차를 기다리며"), white, 0.05, 0.82, 0.9, 0.16, 0.1, align: "center"),
        ])
    }
}

private extension DemoShow {
    static func concert() -> DemoShow {
        let cams = [DemoInput(L("CAM 1 객석 전체"), .clip(.crowd)), DemoInput(L("CAM 2 무대 왼쪽"), .clip(.stageLeft)),
                    DemoInput(L("CAM 3 무대 정면"), .clip(.stageFront)), DemoInput(L("CAM 4 밴드"), .clip(.band)),
                    DemoInput(L("CAM 5 보컬"), .clip(.vocal))]
        let song = DemoInput(L("곡명 자막"), .title(Concert.song()))
        let lyrics = DemoInput(L("가사 자막"), .title(Concert.lyrics()))
        let bug = DemoInput(L("공연 로고 + LIVE"), .title(Concert.bug()))
        let opening = DemoInput(L("오프닝 타이틀"), .title(Concert.opening()))
        let led = DemoInput(L("LED 배경"), .title(Concert.led()))
        let band = DemoInput(L("LED 곡명 띠"), .title(Concert.ledBand()))

        var s = DemoShow(scene: .concert)
        s.inputs = cams + [opening, song, lyrics, bug, led, band]
        s.program = cams[0].id          // the one picture with every head inside it
        s.preview = cams[2].id
        s.overlays = [(1, song.id), (2, bug.id)]
        s.ready = [(3, lyrics.id)]
        s.transitions = [("fade", 800), ("merge", 1000), ("zoom", 600), ("dip", 1500)]
        // 3×3: Preview, Program, five cameras, a waveform and the audio meters
        var cells: [MultiViewSlot] = [.preview, .program]
        for c in cams { cells.append(.input(c.id)) }
        cells += [.empty, .empty]
        var mv = MultiViewConfig(name: "MultiView 1", layout: .grid9, slots: cells)
        mv.setSpecial(MultiViewSpecial(kind: .scope, scope: .waveform), at: 7)
        mv.setSpecial(MultiViewSpecial(kind: .audio), at: 8)
        mv.meterCells = [1]
        s.multiViews = [mv, MultiViewConfig(name: "ME 2", layout: .me2, slots: [.me2, .me2Preview, .program, .input(led.id), .input(band.id), .input(cams[4].id)])]
        s.me2 = DemoME2(name: L("무대 LED"), program: cams[4].id, preview: led.id, overlay: band.id)
        s.crew = [
            DemoCrewMember(number: 1, role: L("카메라 1"), name: L("엄태린"), input: cams[0].id),
            DemoCrewMember(number: 2, role: L("카메라 2"), name: L("반시우"), input: cams[1].id),
            DemoCrewMember(number: 3, role: L("카메라 3"), name: L("소예담"), input: cams[2].id),
            DemoCrewMember(number: 4, role: L("카메라 4"), name: L("제하늘"), input: cams[3].id),
            DemoCrewMember(number: 5, role: L("LED 화면 담당"), name: L("우다온"), input: led.id),
        ]
        return s
    }

    // MARK: Basic (offline): no download

    static func basic() -> DemoShow {
        let bars = DemoInput(L("테스트 신호"), .bars)
        var lower = TitleDocument(template: .lowerThird)
        for k in lower.fields.indices {
            if lower.fields[k].id == "Headline.Text" { lower.fields[k].text = L("홍길동") }
            if lower.fields[k].id == "Description.Text" { lower.fields[k].text = L("HongMix 체험") }
        }
        let titles = [DemoInput(L("오프닝 타이틀"), .title(TitleDocument(template: .titleCard))), DemoInput(L("하단 자막"), .title(lower)),
                      DemoInput("LIVE", .title(TitleDocument(template: .liveBug)))]
        var s = DemoShow(scene: .basic)
        s.inputs = [bars] + titles
        s.program = bars.id
        s.preview = titles[0].id
        return s
    }
}
