import AppKit

/// 3.0.8 Mac link: where the parts that send and receive for Replay join in (MacMedia, MacLink). Main thread.
@MainActor enum ReplayMacHooks {
    /// A moment of this Mac in the main Mac's clock; nil = not known (then a mark counts from when it arrives).
    static var mainTime: ((Date) -> Date?)?
    /// A clip was just made with this Mac's Replay (IN and OUT are recorded; the run-out after OUT not yet).
    nonisolated(unsafe) static var clipMade: ((ReplayEvent) -> Void)?
    /// The choices of "main or sub Mac records" were changed.
    static var setupChanged: ((ReplayMacSetup) -> Void)?

    static var setup: ReplayMacSetup {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(ReplayMacSetup.self, from: $0) } ?? ReplayMacSetup() }
        set {
            guard newValue != setup, let d = try? JSONEncoder().encode(newValue) else { return }
            UserDefaults.standard.set(d, forKey: key)
            ReplayRemotePicture.shared.combined = newValue.watch == .combined
            setupChanged?(newValue)
        }
    }
    private static let key = "macLinkReplay"

    static func join() {
        MacLink.shared.add(host: ReplayHost.shared, for: .replay)
        MacLink.shared.add(mirror: ReplayMirror.shared, for: .replay)
    }
}

/// Main Mac: this Mac's Replay for the sub Mac that operates it.
@MainActor final class ReplayHost: MacToolHost {
    static let shared = ReplayHost()
    private var replay: ReplayEngine { .shared }

    // MARK: State

    private var marks: [ReplayClock.Mark] = [], marked: Int64 = -1, number = -1, markFps = 0.0
    private var slowAt = -1.0e9
    private var room: [ReplayRoomLeft] = [], plan: ReplayStoragePlan?, load: Double?

    func macState() -> any Codable & Sendable { state() }

    func state() -> ReplayMacState {
        let r = replay, e = r.engine
        var s = ReplayMacState()
        s.settings = r.settings
        s.recording = r.recording
        s.started = r.recordingStartedAt?.timeIntervalSince1970
        s.number = r.recordingNumber
        s.clips = r.events.map {
            ReplayMacClip(event: $0, ai: r.aiClips[$0.id], export: r.exports[$0.id],
                          inTime: r.wallTime($0.inFrame)?.timeIntervalSince1970, outTime: r.wallTime($0.outFrame)?.timeIntervalSince1970)
        }
        s.exportMessage = r.exportMessage; s.aiInfo = r.aiInfo
        s.pendingIn = r.pendingIn; s.pendingChannel = r.pendingChannel
        s.questions = r.delayPending
        s.air = (0..<2).map { r.delayAirTag($0) }
        s.recSlots = r.recordingSlots
        s.footage = r.footage()
        s.clock = clock()
        s.locked = ShowLock.shared.on
        let size = r.programSize
        s.place = ReplayPlace(sources: r.sources, buses: r.buses, loops: (0..<AudioMixer.busCount).filter { r.loops($0) }, stingers: (1...4).map { r.hasStinger($0) },
                              width: size.w, height: size.h, scaled: size.scaled, chip: r.chip, proRes: r.proRes, cuePlayers: r.cuePlayers,
                              delayOnMixes: r.delayOnMixes, delayFollowsStrip: r.delayFollowsStrip)
        let now = CACurrentMediaTime()
        if now - slowAt >= 1 || room.count != 4 {
            slowAt = now
            room = (1...4).map { let x = r.estimate(cameras: $0); return ReplayRoomLeft(perHour: x.perHour, hours: x.hours.isFinite ? x.hours : 0, free: x.free) }
            plan = r.storagePlan()
            load = e?.encodeLoadOfSettings()
        }
        s.room = room; s.plan = plan; s.load = load
        s.guess = r.sizeIsGuess
        s.export = .saved
        return s
    }

    private func clock() -> ReplayClock {
        let (first, head) = replay.recordedRange(), n = replay.recordingNumber, fps = replay.frameRate
        if n != number || head < marked || fps != markFps { marks = []; marked = -1; number = n; markFps = fps }
        for m in replay.clockMarks(after: marked) { ReplayClock.add(m, to: &marks, fps: fps); marked = max(marked, m.frame) }
        ReplayClock.trim(&marks, first: first)
        return ReplayClock(fps: fps, first: -1, head: -1, zone: TimeZone.current.secondsFromGMT(), marks: marks)
    }

    private var watching = 0
    func macFast() -> (any Codable & Sendable)? {
        // asked only while a sub Mac operates it: sound meters and live decks run as for this Mac's own window
        watching += 1
        let n = watching
        if n % 10 == 1 {
            replay.setMacWatches(true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in if let self, self.watching - n < 10 { self.replay.setMacWatches(false) } }
        }
        return fast()
    }

    func fast() -> ReplayMacFast {
        let r = replay, (first, head) = r.recordedRange()
        func two(_ l: (Float, Float)) -> [Float] { [l.0, l.1].map { $0.isFinite ? ($0 * 200).rounded() / 200 : 0 } }
        return ReplayMacFast(channels: r.channelsUI, status: r.live.status, first: first, head: head, cams: (0..<4).map { two(r.camLevel($0)) },
                             ins: (0..<2).map { two(r.inLevel($0)) }, outs: (0..<2).map { two(r.outLevel($0)) })
    }

    // MARK: Commands

    private var pictures = 0

    func macCommand(_ name: String, _ body: Data, reply: @escaping (Data?, String?) -> Void) {
        guard let v = ReplayVerb(rawValue: name), let c = ReplayCmd.read(body), let e = replay.engine else { return reply(nil, L("메인 맥이 이 명령을 받지 않았습니다")) }
        if v == .picture {
            guard let f = c.frame, let k = c.camera, pictures < 40 else { return reply(nil, nil) }
            pictures += 1
            replay.clipPicture(f, camera: k) { [weak self] img in
                self?.pictures -= 1
                reply(img.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.7]) }, nil)
            }
            return
        }
        let before = e.lastMessage
        var answer = ReplayAnswer()
        let why = run(v, c, e, &answer)
        // what the engine says in the main window's message line goes to the window that asked
        let said = why ?? (e.lastMessage != before && !e.lastMessage.isEmpty ? e.lastMessage : nil)
        if answer != ReplayAnswer(), why == nil { reply(try? JSONEncoder().encode(answer), nil) } else { reply(nil, said) }
    }

    /// nil = done (or `a` asks), else why not.
    private func run(_ v: ReplayVerb, _ c: ReplayCmd, _ e: SwitcherEngine, _ a: inout ReplayAnswer) -> String? {
        let r = replay, bad = L("메인 맥이 이 명령을 받지 않았습니다"), gone = L("그 클립은 이미 지워졌습니다")
        let yes = Set(c.yes ?? [])
        func unanswered(_ q: ReplayAsk, _ needed: Bool) -> Bool {
            if needed, !yes.contains(q) { a.ask = q; return true }
            return false
        }
        func clip() -> ReplayEvent? { c.clip.flatMap { id in r.events.first { $0.id == id } } }
        let ids = Set(c.clips ?? []), clips: [ReplayEvent] = r.events.filter { ids.contains($0.id) }
        let on = Set(c.decks ?? [])
        let locked = ShowLock.shared.on
        let delayAir = (0..<2).contains { r.isDelay($0) && r.delayOnAir($0) }
        let lockText = r.lockedDelay.map { Lf("딜레이 %@ 잠김. 먼저 잠금을 푸세요.", $0 == 0 ? "A" : "B") }

        switch v {
        case .picture: return bad
        case .record:
            guard let want = c.on else { return bad }
            if want == r.recording { return nil }
            if want {
                if let l = e.encodeLoad(adding: .replay), l > EncodeLoad.limit, unanswered(.load, true) { a.load = l; return nil }
                return r.startRecording()
            }
            if let lockText { return lockText }
            if unanswered(.lock, locked) || unanswered(.delayAir, delayAir) { return nil }
            r.stopRecording()
        case .clear:
            if let lockText { return lockText }
            if unanswered(.lock, locked) || unanswered(.delayAir, delayAir) { return nil }
            if !delayAir, unanswered(.loss, UIRules.clearAllLoses(hasStore: r.hasStore, events: r.events.count)) { a.clips = r.events.count; return nil }
            r.clearAll()
        case .settings:
            guard let p = c.json, let s = ReplayRemote.settings(r.settings, patch: p, players: r.cuePlayers) else { return bad }
            if unanswered(.lock, locked) { return nil }
            r.settings = s
        case .onMixes, .followStrip:
            guard let on = c.on else { return bad }
            if unanswered(.lock, locked) { return nil }
            if v == .onMixes { r.delayOnMixes = on } else { r.delayFollowsStrip = on }
        case .source:
            guard let k = c.camera else { return bad }
            if let id = c.input { guard let i = e.input(withID: id), !(i is ReplayInput) else { return L("그 입력은 메인 맥에 없습니다") } }
            r.setSource(k, c.input)
        case .sound:
            guard let k = c.camera, let t = c.text else { return bad }
            let s = ReplayCamSound(t)
            guard s.text == t else { return bad }
            if case .input(let id) = s { guard let i = e.input(withID: id), !(i is ReplayInput) else { return L("그 입력은 메인 맥에 없습니다") } }
            r.setSound(k, s)
        case .camera:
            guard let k = c.camera, !on.isEmpty else { return bad }
            r.setCamera(k, channels: on)
        case .live: guard !on.isEmpty else { return bad }; r.goLive(on)
        case .playPause: guard !on.isEmpty else { return bad }; r.playPause(on: on)
        case .frames: guard !on.isEmpty, let n = c.count else { return bad }; r.jump(frames: n, on: on)
        case .seconds: guard !on.isEmpty, let s = c.value else { return bad }; r.jump(seconds: s, on: on)
        case .speed: guard !on.isEmpty, let s = c.value else { return bad }; r.setSpeed(s, on: on)
        case .reverse: guard !on.isEmpty, let back = c.on else { return bad }; r.setReverse(back, on: on)
        case .seek: guard let d = c.deck, let f = c.frame else { return bad }; r.seekTimeline(Double(f), channel: d)
        case .markIn: r.markIn(channel: c.deck, deck: c.decks?.min(), at: meant(c))
        case .markOut: return r.markOut(channel: c.deck, deck: c.decks?.min(), at: meant(c))
        case .quick:
            guard let s = c.value, s > 0, let d = c.deck ?? c.decks?.min() else { return bad }
            return r.markInOut(seconds: s, channel: d, at: meant(c))
        case .playEvent:
            guard let ev = clip() else { return gone }
            return r.playEvent(ev, channels: c.decks.map { Set($0) } ?? r.clipChannel.map { [$0] })
        case .playLast:
            guard let ev = r.events.last else { return L("이벤트가 없습니다 (Mark In/Out 먼저)") }
            let to = on.filter { !r.isDelay($0) }
            return r.playEvent(ev, channels: to.isEmpty ? r.clipChannel.map { [$0] } : to)
        case .take: return r.replayToProgram()
        case .delete: guard let ev = clip() else { return gone }; r.deleteEvent(ev.id)
        case .rename: guard let ev = clip() else { return gone }; r.renameEvent(ev.id, c.text ?? "")
        case .points:
            guard let ev = clip() else { return gone }
            guard let i = c.frame, let o = c.frame2 else { return bad }
            return r.setEventPoints(ev.id, in: i, out: o)
        case .angle: guard let ev = clip() else { return gone }; guard let k = c.camera else { return bad }; r.setEventCamera(ev.id, k)
        case .cue: guard !clips.isEmpty else { return gone }; r.sendToVideoCue(clips)
        case .export:
            guard let o = ReplayRemote.export(c.json) else { return bad }
            let new = clips.filter { r.exports[$0.id] == nil }
            guard !new.isEmpty else { return gone }
            r.pressExport(new, options: o)
        case .mode: guard let d = c.deck, let on = c.on else { return bad }; r.setDelayMode(d, on, confirmed: yes.contains(.delayAir))
        case .delay:
            guard let d = c.deck, let s = c.value, s >= 0, c.count.map({ (0...2).contains($0) }) ?? true else { return bad }
            r.pressDelay(d, seconds: s, unit: c.count, confirmed: yes.contains(.delayAir))
        case .delayBoth:
            guard let s = c.value, s >= 0, let u = c.count, (0...2).contains(u) else { return bad }
            var l: [Bool] = []
            r.pressDelayBoth(seconds: s, unit: u) { l = $0 }
            a.locked = l
        case .delayLive: guard let d = c.deck else { return bad }; r.delayLive(d, confirmed: yes.contains(.delayAir))
        case .hold: guard let d = c.deck else { return bad }; r.delayHold(d, c.on)
        case .nudge: guard let d = c.deck, let s = c.value else { return bad }; r.delayNudge(d, seconds: s)
        case .lock: guard let d = c.deck, let on = c.on else { return bad }; r.setDelayLocked(d, on)
        case .drop: guard let d = c.deck else { return bad }; r.dropQuestion(d)
        }
        return nil
    }

    /// IN / OUT: the frame the sub Mac's operator saw, or the one that was there when the key went down.
    private func meant(_ c: ReplayCmd) -> (Int) -> Int64? {
        let m = replay.pictureMarks(), fps = replay.frameRate
        let late = ReplayPress.late(pressed: c.pressed, now: Date().timeIntervalSince1970)
        return { d in
            guard m.head >= 0, m.decks.indices.contains(d) else { return nil }
            if let f = ReplayPress.shown(c.shown?[d], number: c.number, now: m.number, first: m.first, head: m.head) { return f }
            return ReplayPress.frame(at: m.decks[d].pos, speed: m.decks[d].moves, late: late, fps: fps, first: m.first, head: m.head)
        }
    }
}
