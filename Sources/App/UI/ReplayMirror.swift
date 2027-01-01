import AppKit
import SwiftUI

/// 3.0.8 Mac link, sub Mac: the main Mac's Replay as its window shows it. Values only: it opens no footage, encoder or
/// folder, and nothing in it is saved on this Mac.
@MainActor final class ReplayMirror: ObservableObject, ReplayDesking, MacToolMirror {
    static let shared = ReplayMirror()

    let live = ReplayLiveState()
    @Published var selected: Set<Int> = [0]         // this window's own: the main Mac's operator keeps theirs
    @Published private(set) var note: String?
    @Published private var state = ReplayMacState()
    @Published private var shown = ReplaySettings()
    @Published private var up = false
    @Published private var known = false            // a state has arrived
    private var fast: ReplayMacFast?

    var remote: Bool { true }
    var ready: Bool { up && known }

    // MARK: From the main Mac

    func macApply(state d: Data) {
        guard let s = try? JSONDecoder().decode(ReplayMacState.self, from: d), s.whole else { return }
        var clock = s.clock
        clock.exact = s.clips.flatMap { c in
            [(c.event.inFrame, c.inTime), (c.event.outFrame, c.outTime)].compactMap { f, t in t.map { ReplayClock.Mark(frame: f, time: $0) } }
        }.sorted { $0.frame < $1.frame }
        state = s
        state.clock = clock
        known = true
        show()
    }

    func macApply(fast d: Data) {
        guard var f = try? JSONDecoder().decode(ReplayMacFast.self, from: d), f.whole else { return }
        let now = Date()
        for c in 0..<2 {        // a slider being moved stays under the pointer until the main Mac has followed
            if let e = held[c], e.until > now { f.channels[c].position = e.pos ?? f.channels[c].position; f.channels[c].speed = e.speed ?? f.channels[c].speed }
        }
        fast = f
        let reach = ReplayLiveState.Reach(first: f.first, head: f.head)
        if live.reach != reach { live.reach = reach }          // not in `state`: it changes with every picture, and the whole window reads that
        if live.channels != f.channels { live.channels = f.channels }
        if live.status != f.status { live.status = f.status }
    }

    func macLink(up on: Bool) { if up != on { up = on }; if !on { edits = []; show() } }

    private var mains = 0           // a question of one main Mac is never answered to the next
    /// Another main Mac, or none: nothing of the one before stays.
    func macReset() {
        mains += 1
        edits = []; held = [:]; waiting = nil; fast = nil
        known = false; note = nil; selected = [0]
        state = ReplayMacState(); shown = state.settings
        live.channels = [ReplayChannelUI(), ReplayChannelUI()]; live.status = ReplayStatus(); live.reach = .init()
    }

    // MARK: To the main Mac

    /// A click. The main Mac may ask first: the question comes up here and the command goes again with the answer.
    private func tell(_ v: ReplayVerb, _ c: ReplayCmd = ReplayCmd(), say: ((String?) -> Void)? = nil, done: ((String?, ReplayAnswer?) -> Void)? = nil) {
        flush()
        let show: (String?) -> Void = say ?? { [weak self] in if self?.note != $0 { self?.note = $0 } }
        if let t = MacLink.shared.trouble(.replay) ?? (up ? nil : MacLink.text(.lost)) { show(t); done?(t, nil); return }
        let to = mains
        MacLink.shared.ask(.replay, v.rawValue, c) { [weak self] data, err in
            guard let self, self.mains == to else { done?(MacLink.text(.lost), nil); return }
            let a = data.flatMap { try? JSONDecoder().decode(ReplayAnswer.self, from: $0) }
            if err == nil, let q = a?.ask, !(c.yes ?? []).contains(q) {
                done?("", a)
                self.question(q, v, c, a) { guard self.mains == to else { return }; var c = c; c.yes = (c.yes ?? []) + [q]; self.tell(v, c, say: say, done: done) }
                return
            }
            show(err)
            done?(err, a)
        }
    }

    private func question(_ q: ReplayAsk, _ v: ReplayVerb, _ c: ReplayCmd, _ a: ReplayAnswer?, go: @escaping () -> Void) {
        let stop = v == .record
        switch q {
        case .lock:
            ShowLock.shared.ask(stop ? L("녹화 멈추기") : v == .clear ? L("모두 삭제") : L("설정 바꾸기"), detail: L("메인 맥에 방송 잠금이 걸려 있습니다"), go)
        case .delayAir:
            LossConfirm.ask(stop ? L("딜레이가 출력에 나가는 중입니다. 리플레이 녹화를 멈출까요?") : L("딜레이가 출력에 나가는 중입니다. 녹화를 모두 삭제할까요?"),
                            stop ? L("딜레이 화면이 그 자리에서 멈춥니다. 아직 안 나간 장면은 나오지 않습니다.")
                                : L("아직 안 나간 장면도 지워지고 딜레이가 처음부터 다시 쌓입니다. 그동안 화면이 멈춥니다."), stop ? L("녹화 멈추기") : L("모두 삭제"), go: go)
        case .loss:
            LossConfirm.ask(L("녹화된 영상과 이벤트를 모두 삭제할까요?"),
                            Lf("녹화된 영상과 이벤트 %@개가 지워지고 되돌릴 수 없습니다.", "\(a?.clips ?? state.clips.count)"), L("모두 삭제"), go: go)
        case .load:
            LossConfirm.ask(L("메인 맥의 인코더 한도를 넘습니다. 그래도 녹화를 시작할까요?"),
                            Lf("예상 사용량은 %@입니다. 메인 맥의 녹화와 송출에서 프레임이 빠질 수 있습니다.", EncodeLoadMeter.percent(a?.load ?? 1)), L("녹화 시작"), go: go)
        }
    }

    // Settings: a change shows at once and stays until the main Mac's own state says the same (or it refused).
    private struct Edit { let id = UUID(); let patch: Data; var until: Date? }
    private var edits: [Edit] = []
    var settings: ReplaySettings {
        get { shown }
        set {
            guard let a = try? JSONEncoder().encode(shown), let b = try? JSONEncoder().encode(newValue), let p = ReplayPatch.diff(a, b) else { return }
            let e = Edit(patch: p)
            edits.append(e)
            shown = newValue
            tell(.settings, ReplayCmd(json: p)) { [weak self] _, _ in
                guard let self, let i = self.edits.firstIndex(where: { $0.id == e.id }) else { return }
                self.edits[i].until = Date() + 0.4
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { self.show() }
            }
        }
    }
    private func show() {
        edits.removeAll { $0.until.map { $0 < Date() } ?? false }
        var s = state.settings
        if !edits.isEmpty, var d = try? JSONEncoder().encode(s) {
            let all = ReplayPatch.keys(d)
            for e in edits { d = ReplayPatch.merge(d, e.patch, allowed: all) ?? d }
            s = (try? JSONDecoder().decode(ReplaySettings.self, from: d)) ?? s
        }
        if shown != s { shown = s }
    }

    // Sliders: at most 20 commands a second, the last one always.
    private var held: [Int: (until: Date, pos: Int64?, speed: Double?)] = [:]
    private var waiting: (v: ReplayVerb, c: ReplayCmd)?
    private var lastSlide = Date.distantPast
    private func slide(_ v: ReplayVerb, _ c: ReplayCmd, decks: [Int], pos: Int64? = nil, speed: Double? = nil) {
        guard ready else { return }
        for d in decks {
            held[d] = (Date() + 0.4, pos, speed)
            if let pos { live.channels[d].position = pos; live.channels[d].live = false }
            if let speed { live.channels[d].speed = speed }
        }
        if let w = waiting, w.v != v || w.c.decks != c.decks || w.c.deck != c.deck { flush() }
        let wait = 0.05 - Date().timeIntervalSince(lastSlide)
        if wait <= 0, waiting == nil { lastSlide = Date(); MacLink.shared.send(.replay, v.rawValue, c); return }
        let first = waiting == nil
        waiting = (v, c)
        if first { DispatchQueue.main.asyncAfter(deadline: .now() + max(0, wait)) { [weak self] in self?.flush() } }
    }
    private func flush() {
        guard let w = waiting else { return }
        waiting = nil; lastSlide = Date()
        if up { MacLink.shared.send(.replay, w.v.rawValue, w.c) }
    }

    // MARK: What the window reads

    private var clock: ReplayClock { var c = state.clock; c.first = live.reach.first; c.head = live.reach.head; return c }
    var recording: Bool { state.recording }
    var recordingNumber: Int { state.number }
    var recordingSlots: [UUID?] { state.recSlots }
    var events: [ReplayEvent] { state.clips.map(\.event) }
    var aiClips: [UUID: ReplayAIClipState] { Dictionary(state.clips.compactMap { c in c.ai.map { (c.event.id, $0) } }) { a, _ in a } }
    var exports: [UUID: Double] { Dictionary(state.clips.compactMap { c in c.export.map { (c.event.id, $0) } }) { a, _ in a } }
    var exportMessage: String { state.exportMessage }
    var aiInfo: String { state.aiInfo }
    var pendingIn: Int64? { state.pendingIn }
    var delayPending: [ReplayDelayPending?] { state.questions }
    var channelsUI: [ReplayChannelUI] { live.channels }
    var frameRate: Double { clock.fps }
    var transportOff: Bool { !selected.isEmpty && selected.allSatisfy { isDelay($0) } }
    var clipChannel: Int? { (0..<2).first { !isDelay($0) } }
    var sizeIsGuess: Bool { state.guess }
    /// Expected use of the main Mac's encoders with everything in its settings on.
    var load: Double? { state.load }

    private var deck: Int { selected.min() ?? 0 }
    func timecode(_ f: Int64) -> String { clock.timecode(f) }
    func recordedClockTimecode(_ f: Int64) -> String { clock.dayTime(f) }
    func recordTimecode() -> String { clock.first >= 0 && clock.head >= 0 ? timecode(clock.head) : "00:00:00:00" }
    func selectedTimecode() -> String { let u = live.channels[deck]; return u.clip?.timecode(u.position) ?? timecode(u.position) }
    func selectedClock() -> String { let u = live.channels[deck]; return u.clip?.dayTime(u.position) ?? recordedClockTimecode(u.position) }
    func systemTimecode(_ date: Date) -> String { ReplayClock.day(ReplayMacHooks.mainTime?(date) ?? date, fps: clock.fps, calendar: clock.calendar) }
    func recordingStartText() -> String {
        guard let t = state.started else { return "--:--:--" }
        return Date(timeIntervalSince1970: t).appTime(in: clock.calendar.timeZone)
    }
    func elapsedTimecode(frames: Int64) -> String { ReplayClock.elapsed(frames, fps: clock.fps) }
    func pendingDuration() -> String? {
        guard let i = pendingIn else { return nil }
        let u = live.channels[min(1, max(0, state.pendingChannel ?? deck))]
        return elapsedTimecode(frames: abs((u.live || u.clip != nil ? max(0, clock.head) : u.position) - i))
    }
    func duration(_ e: ReplayEvent) -> String { String(format: "%.1fs", Double(e.outFrame - e.inFrame) / clock.fps) }
    func timelineBounds() -> ClosedRange<Double> {
        guard clock.head >= 0 else { return 0...1 }
        let lo = Double(max(0, clock.first))
        return lo...max(lo + 1, Double(clock.head))
    }
    func recordedRange() -> (Int64, Int64) { (clock.first, clock.head) }
    func trimFrame(_ text: String, now: Int64) -> Int64? { clock.typed(text, now: now) }
    func storagePlan() -> ReplayStoragePlan? { state.plan }
    func estimate(cameras: Int) -> (perHour: Int64, hours: Double, free: Int64) {
        guard state.room.count == 4 else { return (0, 0, 0) }
        let r = state.room[max(1, min(4, cameras)) - 1]
        return (r.perHour, r.hours, r.free)
    }
    func canShow(_ k: Int) -> Bool {
        guard shown.slots.indices.contains(k) else { return false }
        if shown.slots[k] != nil { return true }
        guard state.footage.indices.contains(k), state.footage[k] else { return false }
        return selected.allSatisfy { let u = live.channels[$0]; return !(u.live || (u.delay && u.target <= 0 && !u.held)) }
    }
    func isDelay(_ c: Int) -> Bool { shown.delayMode.indices.contains(c) && shown.delayMode[c] }
    func delayOnAir(_ c: Int) -> Bool { state.air[c] != nil }
    func delayAirTag(_ c: Int) -> String? { state.air[c] }
    func slot(of id: UUID) -> Int? { shown.slots.firstIndex { $0 == id } }

    var sources: [ReplaySource] { state.place.sources }
    func source(_ id: UUID?) -> ReplaySource? { state.place.source(id) }
    func ownInput(_ k: Int) -> InputSource? { nil }
    var buses: [Int] { state.place.buses }
    func loops(_ bus: Int) -> Bool { state.place.loops.contains(bus) }
    func hasStinger(_ n: Int) -> Bool { state.place.stingers.indices.contains(n - 1) && state.place.stingers[n - 1] }
    var programSize: (w: Int, h: Int, scaled: Bool) { (state.place.width, state.place.height, state.place.scaled) }
    var chip: String { state.place.chip }
    var proRes: Bool { state.place.proRes }
    var cuePlayers: Int { max(1, state.place.cuePlayers) }
    var delayOnMixes: Bool {
        get { state.place.delayOnMixes }
        set { tell(.onMixes, ReplayCmd(on: newValue)) }
    }
    var delayFollowsStrip: Bool {
        get { state.place.delayFollowsStrip }
        set { tell(.followStrip, ReplayCmd(on: newValue)) }
    }
    var exportOptions: ReplayExportOptions { state.export }

    private func pair(_ a: [Float]?) -> (Float, Float) { a.map { ($0[0], $0[1]) } ?? (0, 0) }
    func camLevel(_ k: Int) -> (Float, Float) { up ? pair(fast?.cams[k]) : (0, 0) }
    func inLevel(_ c: Int) -> (Float, Float) { up ? pair(fast?.ins[c]) : (0, 0) }
    func outLevel(_ c: Int) -> (Float, Float) { up ? pair(fast?.outs[c]) : (0, 0) }
    func clipPicture(_ frame: Int64, camera: Int, done: @escaping (CGImage?) -> Void) {
        guard up, MacLink.shared.connected else { return done(nil) }
        MacLink.shared.ask(.replay, ReplayVerb.picture.rawValue, ReplayCmd(camera: camera, frame: frame)) { d, _ in
            done(d.flatMap { CGDataProvider(data: $0 as CFData) }.flatMap { CGImage(jpegDataProviderSource: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent) })
        }
    }

    // MARK: Clicks

    private var decks: [Int] { selected.sorted() }
    private func decks(_ c: Set<Int>?) -> [Int] { c?.sorted() ?? decks }

    func opened(_ e: SwitcherEngine) {}
    func closed() { flush() }
    func pressRecord(key: Bool, say: @escaping (String?) -> Void) {
        let on = !state.recording
        let go = { [weak self] in self?.tell(.record, ReplayCmd(on: on), say: say); return () }
        let asksItself = !on && (0..<2).contains { isDelay($0) && delayOnAir($0) }
        guard key, !asksItself, !(state.locked && !on), SwitchSafety.asksAirKeys else { return go() }
        if NonModalAlert.showing("replayMainKey") != nil { return }
        let a = LossConfirm.alert(on ? L("리플레이 녹화를 시작할까요?") : L("리플레이 녹화를 멈출까요?"),
                                  on ? L("키보드 단축키를 눌렀습니다. 취소하면 아무것도 바뀌지 않습니다.") : L("멈춘 뒤의 장면은 리플레이에 담기지 않습니다."), on ? L("녹화 시작") : L("녹화 멈추기"))
        NonModalAlert.show(a, id: "replayMainKey", replace: true, focus: NSApp.isActive) { [weak self] r in
            if r == .alertFirstButtonReturn, self?.state.recording == !on { go() }
        }
    }
    func pressStart(say: @escaping (String?) -> Void) { tell(.record, ReplayCmd(on: true), say: say) }
    func pressClear(say: @escaping (String?) -> Void) { tell(.clear, say: say) }
    func openSettings(_ go: @escaping () -> Void) { ShowLock.run(L("설정 열기"), go) }
    func setSource(_ slot: Int, _ id: UUID?) { tell(.source, ReplayCmd(camera: slot, input: id)) }
    func setSound(_ k: Int, _ s: ReplayCamSound) { tell(.sound, ReplayCmd(camera: k, text: s.text)) }
    func pressCamera(_ k: Int, on c: Set<Int>?) { tell(.camera, ReplayCmd(decks: decks(c), camera: k)) }
    func pressLive(_ c: Set<Int>?) { tell(.live, ReplayCmd(decks: decks(c))) }
    func pressPlay() { tell(.playPause, ReplayCmd(decks: decks)) }
    func step(frames: Int) { tell(.frames, ReplayCmd(decks: decks, count: frames)) }
    func step(seconds: Double) { tell(.seconds, ReplayCmd(decks: decks, value: seconds)) }
    func pressSpeed(_ v: Double) { slide(.speed, ReplayCmd(decks: decks, value: v), decks: decks, speed: v) }
    func pressReverse(_ on: Bool) { tell(.reverse, ReplayCmd(decks: decks, on: on)) }
    func seekTimeline(_ frame: Double, channel: Int) {
        let f = max(0, Int64(frame.isFinite ? frame : 0))
        slide(.seek, ReplayCmd(deck: channel, frame: f), decks: [channel], pos: f)
    }

    /// The picture's own frame when it is in this window, else the moment of the press in the main Mac's time.
    private func mark(_ channel: Int?) -> ReplayCmd {
        var c = ReplayCmd(deck: channel, decks: decks)
        if let code = ReplayRemotePicture.shared.shownFrames() { c.shown = code.decks; c.number = code.number }
        let up = ProcessInfo.processInfo.systemUptime, at = NSApp.currentEvent?.timestamp ?? up
        let press = Date() - (at > 0 && at <= up && up - at < ReplayPress.most ? up - at : 0)
        c.pressed = ReplayMacHooks.mainTime?(press)?.timeIntervalSince1970
        return c
    }
    func pressIn(channel: Int?) { tell(.markIn, mark(channel)) }
    func pressOut(channel: Int?, say: @escaping (String?) -> Void) { tell(.markOut, mark(channel), say: say) }
    func pressQuick(seconds: Double) { var c = mark(nil); c.value = seconds; tell(.quick, c) }

    func pressClip(_ e: ReplayEvent, on c: Set<Int>?) { tell(.playEvent, ReplayCmd(decks: c?.sorted(), clip: e.id)) }
    func pressLastClip() { tell(.playLast, ReplayCmd(decks: decks)) }
    func pressTake(say: @escaping (String?) -> Void) { tell(.take, say: say) }
    func deleteEvent(_ id: UUID) { tell(.delete, ReplayCmd(clip: id)) }
    func renameEvent(_ id: UUID, _ name: String) { tell(.rename, ReplayCmd(clip: id, text: String(name.prefix(200)))) }
    func setPoints(_ id: UUID, in a: Int64, out b: Int64, done: @escaping (String?) -> Void) {
        tell(.points, ReplayCmd(clip: id, frame: a, frame2: b), say: { _ in }) { err, _ in done(err) }
    }
    func setEventCamera(_ id: UUID, _ cam: Int) { tell(.angle, ReplayCmd(camera: cam, clip: id)) }
    func sendToVideoCue(_ evs: [ReplayEvent]) { tell(.cue, ReplayCmd(clips: evs.map(\.id))) }
    func pressExport(_ evs: [ReplayEvent], options o: ReplayExportOptions) { tell(.export, ReplayCmd(clips: evs.map(\.id), json: try? JSONEncoder().encode(o))) }

    private func air(_ yes: Bool) -> [ReplayAsk]? { yes ? [.delayAir] : nil }
    func pressDelayMode(_ c: Int, _ on: Bool, confirmed: Bool) { tell(.mode, ReplayCmd(deck: c, on: on, yes: air(confirmed))) }
    func pressDelay(_ c: Int, seconds: Double, unit: Int?, confirmed: Bool) {
        tell(.delay, ReplayCmd(deck: c, count: unit, value: min(max(0, seconds), 30 * 86400), yes: air(confirmed)))
    }
    func pressDelayBoth(seconds: Double, unit: Int, locked: @escaping ([Bool]) -> Void) {
        tell(.delayBoth, ReplayCmd(count: unit, value: min(max(0, seconds), 30 * 86400))) { _, a in if let l = a?.locked, l.count == 2 { locked(l) } }
    }
    func pressDelayLive(_ c: Int, confirmed: Bool) { tell(.delayLive, ReplayCmd(deck: c, yes: air(confirmed))) }
    func pressHold(_ c: Int) { tell(.hold, ReplayCmd(deck: c, on: !live.channels[c].held)) }
    func pressNudge(_ c: Int, seconds: Double) { tell(.nudge, ReplayCmd(deck: c, value: seconds)) }
    func setDelayLocked(_ c: Int, _ on: Bool) { tell(.lock, ReplayCmd(deck: c, on: on)) }
    func dropQuestion(_ c: Int) { tell(.drop, ReplayCmd(deck: c)) }
}
