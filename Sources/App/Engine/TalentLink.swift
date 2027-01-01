import Foundation

// 3.0.8 Mac link, Talent Cue: what goes between the two Macs, the main Mac's side (TalentHost) and the sub
// Mac's (TalentMirror around a second TalentCue).

struct TalentWeb: Codable, Equatable, Sendable {
    var serverOn = false
    var localOnly = false
    var link = ""
    var showVideo = false
}
struct TalentState: Codable {
    var settings: TalentCue.Settings
    var messages: [TalentCue.Message]
    var timer: TalentTimer          // main Mac's clock
    var liveMessageID: UUID?
    var flash: Bool
    var timerOnDisplay: Bool
    var blackout: Bool
    var web: TalentWeb
}
struct TalentVideo: Codable, Equatable { var name: String; var ends: Double }
/// Main Mac's wall clock, fresh only while the timer runs or a video is shown (twice a second).
struct TalentClock: Codable, Equatable { var now = 0.0; var video: TalentVideo? }
struct TalentSetup: Codable { var duration, warnAt, criticalAt: Double; var countUp: Bool }
struct TalentImage: Codable { var name: String; var data: Data }

struct TalentArgs: Codable {
    static let maxImage = 6_000_000         // in the message it grows by a third (LinkMessage.maxBody)
    static var tooBig: String { L("이미지가 너무 크거나 읽을 수 없습니다 (최대 6 MB)") }
    var id: UUID? = nil
    var on: Bool? = nil
    var n: Double? = nil
    var text: String? = nil
    var color: String? = nil
    var settings: TalentCue.Settings? = nil
    var timer: TalentSetup? = nil
    var name: String? = nil
    var data: Data? = nil
}

@MainActor final class TalentHost: MacToolHost {
    static let maxBody = TalentArgs.maxImage * 3 / 2 + 65_536, maxMessages = 200

    struct Actions {
        var web: () -> TalentWeb
        var setShowVideo: (Bool) -> Void
        var enableServer: () -> Void
        var imageFolder: () -> URL
    }
    private let makeCue: () -> TalentCue
    /// Made when a sub Mac first asks: registering the host starts nothing.
    private lazy var cue = makeCue()
    private let actions: Actions
    private var clock = TalentClock()

    init(cue: @escaping @autoclosure () -> TalentCue, actions: Actions) { makeCue = cue; self.actions = actions }

    func macState() -> any Codable & Sendable {
        TalentState(settings: cue.settings, messages: cue.messages, timer: cue.timer, liveMessageID: cue.liveMessageID,
                    flash: cue.flash, timerOnDisplay: cue.timerOnDisplay, blackout: cue.blackout, web: actions.web())
    }

    func macFast() -> (any Codable & Sendable)? { fast(now: Date().timeIntervalSince1970) }
    func fast(now: Double) -> TalentClock {
        let shows = actions.web().showVideo
        guard cue.timer.running || shows, now - clock.now >= 0.5 else { return clock }
        clock.now = now
        let v = shows ? TalentCue.nowPlaying?() : nil
        let new = v.map { TalentVideo(name: $0.name, ends: now + $0.remaining) }
        // the same video running on: the same end time, nothing to send
        if let new, let old = clock.video, old.name == new.name, abs(old.ends - new.ends) < 0.5 { } else { clock.video = new }
        return clock
    }

    func macCommand(_ name: String, _ body: Data, reply: @escaping (Data?, String?) -> Void) {
        let bad = L("메인 맥이 요청을 읽지 못했습니다")
        let gone = L("메인 맥에 더 이상 없는 항목입니다")
        guard body.count <= Self.maxBody, let a = try? JSONDecoder().decode(TalentArgs.self, from: body) else { return reply(nil, bad) }
        let n = a.n.flatMap { $0.isFinite ? $0 : nil }
        let index = a.id.flatMap { id in cue.messages.firstIndex { $0.id == id } }
        func color(_ s: String?) -> String? { s.flatMap { $0.count <= 9 && $0.hasPrefix("#") ? $0 : nil } }
        switch name {
        case "show":
            guard index != nil, let id = a.id else { return reply(nil, gone) }
            cue.show(id)
        case "hide": cue.hideMessage()
        case "flash", "blackout", "timerShown", "showVideo":
            guard let on = a.on else { return reply(nil, bad) }
            if name == "flash" { cue.flash = on } else if name == "blackout" { cue.blackout = on }
            else if name == "timerShown" { cue.timerOnDisplay = on } else { actions.setShowVideo(on) }
        case "msgAdd":
            guard let id = a.id, index == nil, cue.messages.count < Self.maxMessages,
                  cue.addMessage(a.text ?? "", color: color(a.color) ?? "#FFFFFF", id: id) != nil else { return reply(nil, bad) }
        case "msgEdit":
            guard let i = index, let text = a.text else { return reply(nil, gone) }
            var m = cue.messages[i]
            m.text = String(text.prefix(500)); m.color = color(a.color) ?? m.color
            cue.messages[i] = m
        case "msgDelete":
            guard index != nil, let id = a.id else { return reply(nil, gone) }
            cue.deleteMessage(id)
        case "start": cue.startTimer()
        case "pause": cue.pauseTimer()
        case "reset": cue.resetTimer()
        case "add":
            guard let n else { return reply(nil, bad) }
            cue.addTime(min(max(n, -3600), 3600))
        case "set":
            guard let n else { return reply(nil, bad) }
            cue.setTimer(seconds: n)
        case "timerSetup":
            guard let s = a.timer, [s.duration, s.warnAt, s.criticalAt].allSatisfy(\.isFinite) else { return reply(nil, bad) }
            func c(_ v: Double) -> Double { min(max(v, 0), 24 * 3600) }
            var t = cue.timer
            t.duration = c(s.duration); t.warnAt = c(s.warnAt); t.criticalAt = c(s.criticalAt); t.countUp = s.countUp
            cue.timer = t
        case "settings":
            guard let s = a.settings else { return reply(nil, bad) }
            cue.settings = Self.checked(s, keeping: cue.settings)
        case "newLink": cue.regenerateToken()
        case "enableServer": actions.enableServer()
        case "image": return setImage(a, reply: reply)
        case "imageData":
            let path = a.text == "logo" ? cue.settings.logoPath : a.text == "background" ? cue.settings.backgroundImage : ""
            guard !path.isEmpty else { return reply(nil, gone) }
            DispatchQueue.global(qos: .utility).async {
                let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue ?? 0
                let data = size > 0 && size <= TalentArgs.maxImage ? try? Data(contentsOf: URL(fileURLWithPath: path)) : nil
                let out = data.flatMap { try? JSONEncoder().encode(TalentImage(name: (path as NSString).lastPathComponent, data: $0)) }
                DispatchQueue.main.async { reply(out, out == nil ? TalentArgs.tooBig : nil) }
            }
            return
        default: return reply(nil, bad)
        }
        reply(nil, nil)
    }

    /// The picture's bytes from the sub Mac: kept in HongMix's own folder here. No data = cleared.
    private func setImage(_ a: TalentArgs, reply: @escaping (Data?, String?) -> Void) {
        let bad = L("메인 맥이 요청을 읽지 못했습니다")
        guard let which = a.text, which == "logo" || which == "background" else { return reply(nil, bad) }
        let key: WritableKeyPath<TalentCue.Settings, String> = which == "logo" ? \.logoPath : \.backgroundImage
        guard let data = a.data else {
            TalentImages.reset(); cue.settings[keyPath: key] = ""
            return reply(nil, nil)
        }
        let file = ((a.name ?? "") as NSString).lastPathComponent
        let types = ["png", "jpg", "jpeg", "heic", "gif", "tif", "tiff", "webp", "bmp"]
        guard !data.isEmpty, data.count <= TalentArgs.maxImage, file.utf8.count <= 200,
              types.contains((file as NSString).pathExtension.lowercased()) else { return reply(nil, bad) }
        let url = actions.imageFolder().appendingPathComponent("\(which)-\(file)")
        let cue = self.cue
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let ok = (try? data.write(to: url, options: .atomic)) != nil
            DispatchQueue.main.async {
                guard ok else { return reply(nil, L("메인 맥에 이미지를 저장하지 못했습니다")) }
                TalentImages.reset(); cue.settings[keyPath: key] = url.path
                reply(nil, nil)
            }
        }
    }

    /// Settings from outside: sizes in the window's range, short strings; file paths stay the main Mac's own.
    static func checked(_ s: TalentCue.Settings, keeping old: TalentCue.Settings) -> TalentCue.Settings {
        var n = s
        n.title = String(s.title.prefix(200))
        n.timerScale = s.timerScale.isFinite ? min(max(s.timerScale, 0.4), 1.6) : old.timerScale
        n.messageScale = s.messageScale.isFinite ? min(max(s.messageScale, 0.4), 1.6) : old.messageScale
        n.background = String(s.background.prefix(9)); n.colorNormal = String(s.colorNormal.prefix(9))
        n.colorWarning = String(s.colorWarning.prefix(9)); n.colorCritical = String(s.colorCritical.prefix(9))
        n.logoPath = old.logoPath; n.backgroundImage = old.backgroundImage
        return n
    }
}

@MainActor final class TalentMirror: MacToolMirror {
    static let shared = TalentMirror(link: MacLink.shared)

    let cue: TalentCue

    init(link: any MacLinking) {
        cue = TalentCue(role: .mirror, forward: { name, args in MainActor.assumeIsolated { link.send(.talent, name, args) } })
        cue.fetchImage = { [weak cue] which, done in
            MainActor.assumeIsolated {
                link.ask(.talent, "imageData", TalentArgs(text: which)) { result, error in
                    if let i = result.flatMap({ try? JSONDecoder().decode(TalentImage.self, from: $0) }) { done(i.name, i.data) }
                    else { cue?.linkError = error }
                }
            }
        }
    }

    func macApply(state: Data) {
        if let s = try? JSONDecoder().decode(TalentState.self, from: state) { cue.mirrorApply(s) }
    }
    func macApply(fast: Data) {
        if let c = try? JSONDecoder().decode(TalentClock.self, from: fast) { cue.mirrorClock(c) }
    }
    func macLink(up: Bool) { cue.mirrorLink(up: up) }
    func macReset() { cue.mirrorReset() }
}
