import AppKit
import Combine
import SwiftUI

// 3.0.8 Mac link: the Replay window operates either this Mac's Replay (ReplayEngine) or the main Mac's (ReplayMirror).

/// All the window's views read and do.
@MainActor protocol ReplayDesking: AnyObject {
    var remote: Bool { get }
    /// false: the main Mac does not answer; the window shows the last state, dimmed.
    var ready: Bool { get }
    /// What the main Mac said to a click that has no place of its own for it.
    var note: String? { get }
    var live: ReplayLiveState { get }
    var settings: ReplaySettings { get set }
    var selected: Set<Int> { get set }
    var recording: Bool { get }
    var recordingNumber: Int { get }
    var recordingSlots: [UUID?] { get }
    var events: [ReplayEvent] { get }
    var aiClips: [UUID: ReplayAIClipState] { get }
    var exports: [UUID: Double] { get }
    var exportMessage: String { get }
    var aiInfo: String { get }
    var pendingIn: Int64? { get }
    var delayPending: [ReplayDelayPending?] { get }
    var channelsUI: [ReplayChannelUI] { get }
    var frameRate: Double { get }
    var transportOff: Bool { get }
    var clipChannel: Int? { get }
    var sizeIsGuess: Bool { get }

    func timecode(_ frame: Int64) -> String
    func recordedClockTimecode(_ frame: Int64) -> String
    func recordTimecode() -> String
    func selectedTimecode() -> String
    func selectedClock() -> String
    func systemTimecode(_ date: Date) -> String
    func recordingStartText() -> String
    func elapsedTimecode(frames: Int64) -> String
    func pendingDuration() -> String?
    func duration(_ e: ReplayEvent) -> String
    func timelineBounds() -> ClosedRange<Double>
    func recordedRange() -> (Int64, Int64)
    func trimFrame(_ text: String, now: Int64) -> Int64?
    func storagePlan() -> ReplayStoragePlan?
    func estimate(cameras: Int) -> (perHour: Int64, hours: Double, free: Int64)
    func canShow(_ k: Int) -> Bool
    func isDelay(_ c: Int) -> Bool
    func delayOnAir(_ c: Int) -> Bool
    func delayAirTag(_ c: Int) -> String?
    func slot(of id: UUID) -> Int?

    // around the engine
    var sources: [ReplaySource] { get }
    func source(_ id: UUID?) -> ReplaySource?
    func ownInput(_ k: Int) -> InputSource?
    var buses: [Int] { get }
    func loops(_ bus: Int) -> Bool
    func hasStinger(_ n: Int) -> Bool
    var programSize: (w: Int, h: Int, scaled: Bool) { get }
    var chip: String { get }
    var proRes: Bool { get }
    var cuePlayers: Int { get }
    var delayOnMixes: Bool { get set }
    var delayFollowsStrip: Bool { get set }
    var exportOptions: ReplayExportOptions { get }

    // pictures and sound
    func camLevel(_ k: Int) -> (Float, Float)
    func inLevel(_ c: Int) -> (Float, Float)
    func outLevel(_ c: Int) -> (Float, Float)
    func clipPicture(_ frame: Int64, camera: Int, done: @escaping (CGImage?) -> Void)

    // what a click does; `say`: the text to show, nil = none
    func opened(_ e: SwitcherEngine)
    func closed()
    func pressRecord(key: Bool, say: @escaping (String?) -> Void)
    func pressStart(say: @escaping (String?) -> Void)
    func pressClear(say: @escaping (String?) -> Void)
    func openSettings(_ go: @escaping () -> Void)
    func setSource(_ slot: Int, _ id: UUID?)
    func setSound(_ k: Int, _ s: ReplayCamSound)
    func pressCamera(_ k: Int, on c: Set<Int>?)
    func pressLive(_ c: Set<Int>?)
    func pressPlay()
    func step(frames: Int)
    func step(seconds: Double)
    func pressSpeed(_ v: Double)
    func pressReverse(_ on: Bool)
    func seekTimeline(_ frame: Double, channel: Int)
    func pressIn(channel: Int?)
    func pressOut(channel: Int?, say: @escaping (String?) -> Void)
    func pressQuick(seconds: Double)
    func pressClip(_ e: ReplayEvent, on c: Set<Int>?)
    func pressLastClip()
    func pressTake(say: @escaping (String?) -> Void)
    func deleteEvent(_ id: UUID)
    func renameEvent(_ id: UUID, _ name: String)
    func setPoints(_ id: UUID, in a: Int64, out b: Int64, done: @escaping (String?) -> Void)
    func setEventCamera(_ id: UUID, _ cam: Int)
    func sendToVideoCue(_ evs: [ReplayEvent])
    func pressExport(_ evs: [ReplayEvent], options: ReplayExportOptions)
    func pressDelayMode(_ c: Int, _ on: Bool, confirmed: Bool)
    func pressDelay(_ c: Int, seconds: Double, unit: Int?, confirmed: Bool)
    func pressDelayBoth(seconds: Double, unit: Int, locked: @escaping ([Bool]) -> Void)
    func pressDelayLive(_ c: Int, confirmed: Bool)
    func pressHold(_ c: Int)
    func pressNudge(_ c: Int, seconds: Double)
    func setDelayLocked(_ c: Int, _ on: Bool)
    func dropQuestion(_ c: Int)
}

/// One side with the publisher its views follow.
@MainActor final class ReplaySide: ObservableObject {
    let desk: any ReplayDesking
    let objectWillChange: ObservableObjectPublisher
    init(_ desk: any ReplayDesking, _ p: ObservableObjectPublisher) { self.desk = desk; objectWillChange = p }
    static let own = ReplaySide(ReplayEngine.shared, ReplayEngine.shared.objectWillChange)
    static let main = ReplaySide(ReplayMirror.shared, ReplayMirror.shared.objectWillChange)
    static var now: ReplaySide { MacLink.shared.isRemote(.replay) ? main : own }
}

/// `@ReplayDesk var replay`: the Replay this window operates. ReplayView is made anew when that changes.
@MainActor @propertyWrapper struct ReplayDesk: DynamicProperty {
    @ObservedObject private var side: ReplaySide
    init() { side = ReplaySide.now }
    var wrappedValue: any ReplayDesking { side.desk }
    var projectedValue: Bindings { Bindings(desk: side.desk) }
    @MainActor struct Bindings {
        let desk: any ReplayDesking
        var settings: Binding<ReplaySettings> { Binding(get: { desk.settings }, set: { desk.settings = $0 }) }
    }
}

/// ReplayLive of the Replay this window operates.
struct ReplayNow<Content: View>: View {
    @ObservedObject private var live = ReplaySide.now.desk.live
    let content: (ReplayLiveState) -> Content
    init(@ViewBuilder _ content: @escaping (ReplayLiveState) -> Content) { self.content = content }
    var body: some View { content(live) }
}

// MARK: - This Mac

extension ReplayEngine: ReplayDesking {
    var remote: Bool { false }
    var ready: Bool { true }
    var note: String? { nil }

    var sources: [ReplaySource] { (engine?.inputs ?? []).filter { !($0 is ReplayInput) }.map(describe) }
    func source(_ id: UUID?) -> ReplaySource? { id.flatMap { engine?.input(withID: $0) }.map(describe) }
    func ownInput(_ k: Int) -> InputSource? { settings.slots[k].flatMap { engine?.input(withID: $0) } }
    private func describe(_ i: InputSource) -> ReplaySource {
        ReplaySource(id: i.id, number: engine?.number(of: i) ?? 0, name: i.name, hasAudio: i.hasAudio, soundOnly: i.kind == .audio,
                     size: i.video.size.map { "\($0.0)×\($0.1)" } ?? "")
    }
    var buses: [Int] { engine?.visibleBuses ?? [] }
    /// This bus carries a Replay input: its delayed sound would be recorded again.
    func loops(_ bus: Int) -> Bool {
        engine?.inputs.contains { $0 is ReplayInput && AudioBus.mask($0.buses) & (1 << UInt8(bus)) != 0 } ?? false
    }
    func hasStinger(_ n: Int) -> Bool { engine.map { $0.input(withID: $0.stingers[n - 1].inputID) != nil } ?? false }
    var programSize: (w: Int, h: Int, scaled: Bool) {
        guard let f = engine?.format else { return (1920, 1080, false) }
        return (f.width, f.height, Self.recordFormat(f) != f)
    }
    var chip: String { ReplayCaps.chip }
    var proRes: Bool { ReplayCaps.proResHardware }
    var cuePlayers: Int { VideoCueEngine.maxPlayers }
    var delayOnMixes: Bool {
        get { engine?.delayOnMixes ?? false }
        set { engine?.delayOnMixes = newValue }
    }
    var delayFollowsStrip: Bool {
        get { UserDefaults.standard.bool(forKey: SwitcherEngine.delayFollowsStripKey) }
        set { UserDefaults.standard.set(newValue, forKey: SwitcherEngine.delayFollowsStripKey); objectWillChange.send() }
    }
    var exportOptions: ReplayExportOptions { .saved }

    func inLevel(_ c: Int) -> (Float, Float) { source(ofDeck: c).flatMap { engine?.audioMixer.meter(for: $0) } ?? (0, 0) }
    func outLevel(_ c: Int) -> (Float, Float) {
        engine?.inputs.first { ($0 as? ReplayInput)?.channel == c }.flatMap { engine?.audioMixer.meter(for: $0.id) } ?? (0, 0)
    }
    private func source(ofDeck c: Int) -> UUID? {
        let k = channelsUI[c].camera
        return settings.slots.indices.contains(k) ? settings.slots[k] : nil
    }

    func opened(_ e: SwitcherEngine) { engine = e; refreshStatus(); setWindowVisible(true) }
    func closed() { setWindowVisible(false) }

    func pressRecord(key: Bool, say: @escaping (String?) -> Void) {
        guard let e = engine else { return }
        let press: () -> Void = { [self] in if recording { say(clickStopRecording()) } else { e.clickStartReplay(at: .replay, message: say) } }
        // ⇧⌘R asks as the other recording keys do; not when the button's own question comes anyway (a Delay on air)
        let asksItself = recording && (0..<2).contains { isDelay($0) && delayOnAir($0) }
        if ShowLock.shared.on && recording { ShowLock.shared.ask(L("녹화 멈추기")) { [self] in if recording { press() } } }
        else if key && !asksItself { AirKeyConfirm.run("ReplayStartStopRecording", [:], e, go: press) } else { press() }
    }
    func pressStart(say: @escaping (String?) -> Void) { engine?.clickStartReplay(at: .replayDelay, message: say) }
    func pressClear(say: @escaping (String?) -> Void) { say(askClearAll()) }
    func openSettings(_ go: @escaping () -> Void) { ShowLock.run(L("설정 열기"), go) }

    func pressCamera(_ k: Int, on c: Set<Int>?) { setCamera(k, channels: c) }
    func pressLive(_ c: Set<Int>?) { goLive(c) }
    func pressPlay() { playPause() }
    func step(frames: Int) { jump(frames: frames) }
    func step(seconds: Double) { jump(seconds: seconds) }
    func pressSpeed(_ v: Double) { setSpeed(v) }
    func pressReverse(_ on: Bool) { setReverse(on) }
    func pressIn(channel: Int?) { markIn(channel: channel) }
    func pressOut(channel: Int?, say: @escaping (String?) -> Void) { say(markOut(channel: channel)) }
    func pressQuick(seconds: Double) { markInOut(seconds: seconds) }
    func pressClip(_ e: ReplayEvent, on c: Set<Int>?) { playEvent(e, channels: c) }
    func pressLastClip() { playLastEvent() }
    func pressTake(say: @escaping (String?) -> Void) { say(replayToProgram()) }
    func setPoints(_ id: UUID, in a: Int64, out b: Int64, done: @escaping (String?) -> Void) { done(setEventPoints(id, in: a, out: b)) }
    func pressExport(_ evs: [ReplayEvent], options o: ReplayExportOptions) { ReplayExportOptions.saved = o; export(evs, options: o) }
    func pressDelayMode(_ c: Int, _ on: Bool, confirmed: Bool) { setDelayMode(c, on, confirmed: confirmed) }
    func pressDelay(_ c: Int, seconds: Double, unit: Int?, confirmed: Bool) {
        if let unit { settings.delayUnits[c] = unit }
        applyDelay(c, seconds: seconds, confirmed: confirmed)
    }
    func pressDelayBoth(seconds: Double, unit: Int, locked: @escaping ([Bool]) -> Void) {
        for c in 0..<2 where settings.delayMode[c] { settings.delayUnits[c] = unit }
        locked(applyDelayBoth(seconds: seconds).map { $0 == .locked })
    }
    func pressDelayLive(_ c: Int, confirmed: Bool) { delayLive(c, confirmed: confirmed) }
    func pressHold(_ c: Int) { delayHold(c) }
    func pressNudge(_ c: Int, seconds: Double) { delayNudge(c, seconds: seconds) }
    func dropQuestion(_ c: Int) { delayPending[c] = nil }
}
