import AppKit
import Combine
import Foundation

// 3.0.8 Mac link, the sub Mac's side of MacMedia: what it wants from the main Mac, the pictures it gets, its own Replay going back.

@MainActor final class MacMediaSub: ObservableObject, MacToolMirror {
    @Published private(set) var main: MacMediaState?
    @Published private(set) var up = false
    @Published private(set) var queue = MacClipQueue()
    /// Clips the main Mac has with another IN, OUT or angle than they have here now.
    @Published private(set) var outdated: [UUID] = []
    /// The combined Replay picture of the main Mac (a receiver outside the project): `.video` is the VideoSlot.
    @Published private(set) var picture: InputSource?
    /// Counts answers "Cancel": the controls are made again, so that they show what is true.
    @Published private(set) var refused = 0
    /// Replay's settings (ReplayMacSetupRows): its window operates the main Mac and shows its picture here.
    private var wantsPicture: Bool { link.isRemote(.replay) && setup.watch == .combined }
    private var setup: ReplayMacSetup { ReplayMacHooks.setup }
    private var seen = ReplayMacSetup(), pictureWanted = false, cueWanted: Int?
    /// The Video Cue player whose moving picture is wanted: its window is open and operates the main Mac.
    private var wantsCue: Int? { up && link.isRemote(.videoCue) && link.live(.videoCue) ? MacCueLive.shared.watched : nil }
    /// This Mac's Replay records by itself and its clips or decks go to the main Mac.
    var sends: Bool { media.prefs.sendBack && link.hasMain && !link.isRemote(.replay) }
    enum Folder: Equatable { case unknown, checking, ok(String), failed(String) }
    @Published private(set) var folder = Folder.unknown

    private var timer: Timer?, ticks = 0, started = false, project: Int?
    private var inputs = MacInputs(), decks = MacSender(), pictureStream: MacStream?, findingPicture = false
    private var events: AnyCancellable?, known: Set<UUID> = [], sending: (id: UUID, handle: MacFileCancelling?)?
    private var toTell: [UUID] = []         // a few per second: the link takes a limited number of commands at once
    private var retried: Set<UUID> = [], toldAt = 0.0
    private let share = MacShareWorker(), disk = DispatchQueue(label: "macmedia.sub", qos: .utility)
    private static var now: Double { ProcessInfo.processInfo.systemUptime }
    private var media: MacMedia { .shared }
    private var prefs: MacMediaPrefs { media.prefs }
    private var link: MacLink { .shared }
    var sendsClips: Bool { sends && setup.back != .live }

    /// One folder per running HongMix; what an earlier one left is deleted.
    private static let base = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Caches/HongMix/MacClips")
    private static let folder = base + "/\(getpid())"

    // MARK: link

    func macLink(up v: Bool) {
        up = v
        guard v else { decksAndPicture(); return }
        if !started {
            started = true
            inputs.book.keys = Set(prefs.made); inputs.places = prefs.places ?? [:]
            disk.async {
                for d in (try? FileManager.default.contentsOfDirectory(atPath: Self.base)) ?? [] where Int32(d).map({ $0 != getpid() && kill($0, 0) != 0 && errno == ESRCH }) ?? true {
                    try? FileManager.default.removeItem(atPath: Self.base + "/" + d)
                }
            }
        }
        if timer == nil {
            let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        folder = .unknown
        queue.newMain()
        media.needCaps { [weak self] in
            guard let self else { return }
            self.watchReplay()
            self.here {
                // the main Mac may have been started again: it gets the whole list
                _ = self.link.send(.media, "clips", MacClipIDs(client: self.prefs.client, clips: self.queue.clips.map(\.id)))
                self.toTell = self.queue.clips.map(\.id)
            }
        }
    }

    /// Another main Mac, or none. The ticked cameras stay: it may be the same Mac, paired again.
    func macReset() {
        main = nil; folder = .unknown
        toTell = []; retried = []; outdated = []
        let s = sending; sending = nil; s?.handle?.cancel()
        queue.otherMain()
        decks.stopAll(media.engine)
        showPicture(nil); MacCueLive.shared.close()
    }

    func macApply(state d: Data) {
        guard let s = MacMediaState.read(d) else { return }
        if s != main { main = s }
        // ticked or unticked on the main Mac
        if let asked = s.asked[prefs.client.uuidString] {
            var c = prefs.cameras
            for (k, on) in asked { if let id = UUID(uuidString: k) { if on { if !c.contains(id) { c.append(id) } } else { c.removeAll { $0 == id } } } }
            if c != prefs.cameras { media.prefs.cameras = c }
        }
        for id in queue.again(from: s.again, have: s.have) { retried.remove(id); tell(id) }
        cameras(); decksAndPicture(); pump()
    }

    private func tick() {
        ticks += 1
        if !link.hasMain {          // the main Mac was removed: everything ends
            timer?.invalidate(); timer = nil
            up = false; main = nil
            decks.stopAll(media.engine)
            let s = sending; sending = nil; s?.handle?.cancel()
            if let s { queue.change(s.id) { $0.step = .waiting } }
            events = nil
            showPicture(nil); MacCueLive.shared.close()
            return
        }
        refresh()
        if sendsClips {
            let now = Dictionary(ReplayEngine.shared.events.map { ($0.id, Self.cut($0)) }) { a, _ in a }
            for id in queue.settled(now, at: Self.now) { again(id) }
        }
        if up, ticks % 2 == 0 { here() }
        if up {
            let have = Set(main?.have ?? [])
            for id in toTell.prefix(30) { tell(id, picture: !have.contains(id)) }
            toTell.removeFirst(min(30, toTell.count))
        }
        cameras(); decksAndPicture(); pump()
        if folderBusy != nil, share.stuck(60) { let id = folderBusy!; folderBusy = nil; share.cancel(); folder = .failed(L("공유 폴더가 응답하지 않습니다")); queue.fail(id, .folder); tell(id) }
    }

    func prefsChanged(_ old: MacMediaPrefs) {
        for id in old.cameras where !prefs.cameras.contains(id) {
            inputs.book.forget(MacStream.camera(id)); keep()
            if let k = setup.from.firstIndex(of: id) { var s = setup; s.choose(k, s.receive[k], nil); ReplayMacHooks.setup = s }     // unticked: the CAM waits for none
        }
        refresh()
        if old.cameras != prefs.cameras || old.via != prefs.via || old.quality != prefs.quality || old.sendBack != prefs.sendBack || old.sdi != prefs.sdi { changed() }
    }
    /// Replay's choices, and which Mac its window operates.
    func refresh() {
        guard timer != nil else { return }
        if sendsClips != (events != nil) { watchReplay() }
        let s = setup, p = wantsPicture, q = wantsCue
        if s.folder != seen.folder || s.back != seen.back { folder = .unknown }
        guard s != seen || p != pictureWanted || q != cueWanted else { return }
        let ticks = s.from.compactMap { $0 }.filter { !seen.from.contains($0) && !prefs.cameras.contains($0) }
        seen = s; pictureWanted = p; cueWanted = q
        if !ticks.isEmpty { media.prefs.cameras += ticks.prefix(max(0, MacMediaHere.most - prefs.cameras.count)) }
        changed()
    }
    /// Which Mac a window operates. Replay: this Mac's decks stop going to the main Mac.
    func choose(_ t: MacTool, _ remote: Bool) {
        guard link.isRemote(t) != remote else { return }
        if t == .replay { careful(pictures: false, { self.link.setRemote(t, remote) }) } else { link.setRemote(t, remote) }
    }
    private func changed() { decksAndPicture(); here() }
    /// A click that interrupts a picture on air asks first. `pictures`: the cameras received here stop for a moment as well.
    func careful(pictures: Bool = true, _ go: @escaping () -> Void, no: @escaping () -> Void = {}) {
        // also while the connection is lost: the decks go on, and what was on air last counts
        let there = !decks.streams.isEmpty && main?.airs?.contains(prefs.client) == true
        let here = pictures && media.engine.map { e in prefs.cameras.contains { id in input(for: id).map { e.goesOut($0.id) } == true } } == true
        guard there || here else { return go() }
        let a = LossConfirm.alert(L("방송에 나가는 그림이 끊깁니다"),
                                  there ? L("이 맥의 리플레이가 메인 맥에서 방송에 나가고 있습니다. 지금 바꾸면 그 그림이 끊깁니다.") : L("메인 맥의 카메라가 이 맥에서 방송에 나가고 있습니다. 지금 바꾸면 그 그림이 잠깐 끊깁니다."),
                                  L("그래도 바꾸기"))
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] r in if r == .alertFirstButtonReturn { go() } else { no(); self?.refused += 1 } }
        if let w = NSApp.keyWindow, w.attachedSheet == nil { a.beginSheetModal(for: w, completionHandler: done) } else { NonModalAlert.show(a, focus: NSApp.isActive, done: done) }
    }
    private func keep() {
        let k = inputs.book.keys.sorted(); if k != prefs.made { media.prefs.made = k }
        if let n = media.engine?.projectName, n != prefs.madeIn { media.prefs.madeIn = n }
        let p = inputs.places.filter { k.contains($0.key) }; if p != prefs.places ?? [:] { media.prefs.places = p }
    }

    /// "I am here, and this is what I want."
    private func here(_ then: (() -> Void)? = nil) {
        guard up, let caps = media.caps else { return }
        var h = MacMediaHere(client: prefs.client, name: MacMedia.name)
        h.caps = caps; h.via = prefs.via; h.quality = prefs.quality; h.host = MacMedia.hostName
        h.cameras = Array(prefs.cameras.prefix(MacMediaHere.most))
        h.vias = Dictionary(uniqueKeysWithValues: h.cameras.filter { setup.way($0) != nil }.map { ($0.uuidString, choice($0)) })
        h.picture = wantsPicture
        h.cue = wantsCue
        h.decks = decks.streams
        h.airs = media.engine.map { e in prefs.cameras.filter { id in input(for: id).map { e.goesOut($0.id) } == true } }
        h.clips = setup.back == .copy && queue.waits
        link.ask(.media, "here", h) { _, why in if why == nil { then?() } }
    }

    // MARK: pictures

    /// OMT when both have it, else NDI; nil = neither.
    var via: MacVia? { main.flatMap { m in media.caps.flatMap { MacMediaCaps.via(from: m.caps, to: $0, prefs.via) } } }

    /// The way of one camera: what its CAM in the Replay settings asks for, else the general one.
    func choice(_ id: UUID) -> MacViaChoice { setup.way(id).map { $0 == .omt ? .omt : .ndi } ?? prefs.via }
    func via(_ id: UUID) -> MacVia? { main.flatMap { m in media.caps.flatMap { MacMediaCaps.via(from: m.caps, to: $0, choice(id)) } } }

    private func cameras() {
        guard up, let m = main, let e = media.engine else { return }
        // another project: a CAM without a source there gets its camera again. One that has a source keeps it: that is the operator's.
        if project != e.projectGeneration {
            if project != nil || prefs.madeIn.map({ $0 != e.projectName }) == true { inputs.book.newProject() }
            var s = setup
            let ids = ReplaySettings.normalized(ReplayEngine.shared.settings.cameraIDs)
            for k in 0..<4 where !e.inputs.contains(where: { $0.id.uuidString == ids[k] }) { s.placed[k] = nil }
            if s != setup { ReplayMacHooks.setup = s }
        }
        project = e.projectGeneration
        place()
        for s in m.sending {
            guard let id = s.cameraID, prefs.cameras.contains(id), s.via == via(id) else { continue }
            inputs.ensure(s, input: label(id, s, m), host: m.host, e, still: { [weak self] in self?.prefs.cameras.contains(id) == true }) { [weak self] in self?.keep() }
        }
        keep()
    }
    private func label(_ id: UUID, _ s: MacStream, _ m: MacMediaState) -> String { m.cameras.first { $0.id == id }.map { m.name + " " + $0.name } ?? s.name }
    /// A camera chosen for a Replay CAM becomes its source once, when its input is there.
    private func place() {
        for k in 0..<4 {
            guard let id = setup.from[k], setup.placed[k] != id, let i = input(for: id) else { continue }
            var s = setup
            s.placed[k] = id
            ReplayMacHooks.setup = s
            ReplayEngine.shared.setSource(k, i.id)
        }
    }
    func input(for id: UUID) -> InputSource? {
        guard let s = main?.sending.first(where: { $0.cameraID == id }), let e = media.engine,
              let at = MacPlace.find(s.key, name: s.name, places: inputs.places, inputs: e.inputs.map { ($0.id, MacInputs.source($0)) }) else { return nil }
        return e.inputs.first { $0.id == at.id && MacMediaNames.isSource(MacInputs.source($0), of: s.name) }
    }
    /// The input was deleted here: again.
    func addInput(for id: UUID) {
        guard let m = main, let e = media.engine, let via = via(id), let s = m.sending.first(where: { $0.cameraID == id && $0.via == via }) else { return }
        inputs.ensure(s, input: label(id, s, m), host: m.host, e, again: true, still: { [weak self] in self?.prefs.cameras.contains(id) == true }) { [weak self] in self?.keep() }
    }

    private func decksAndPicture() {
        MacCueLive.shared.apply(wantsCue, main, via)
        guard let e = media.engine, let caps = media.caps else { return }
        // the decks go on when only the control connection drops: they may be on air there
        var want: [MacStream] = []
        if sends, setup.back == .live, !prefs.sdi {
            if let m = main { if let v = MacMediaCaps.via(from: caps, to: m.caps, prefs.via) {
                let used = Set(e.outputs.filter { $0.config.hasNetName }.map(\.config.sentName))
                for k in 0..<2 { want.append(MacStream(key: MacStream.deck(k), name: MacMediaNames.free(MacMediaNames.stream(mac: MacMedia.name, "Replay " + (k == 0 ? "A" : "B"), host: MacMedia.hostName, sub: true), used), via: v, quality: prefs.quality)) }
            } } else { want = decks.streams }
        }
        let had = decks.streams
        if !want.isEmpty {
            for k in 0..<2 where !e.inputs.contains(where: { $0.kind == .replay && $0.config.replayChannel == k }) {     // the deck's picture comes from this input
                var c = InputConfig(kind: .replay, name: k == 0 ? "Replay A" : "Replay B")
                c.replayChannel = k
                e.addInput(c, takesBus: false)
            }
        }
        decks.apply(want, e) { s in
            e.inputs.first { $0.kind == .replay && $0.config.replayChannel == s.deckNumber }.map { (.input($0.id), $0.id) }
        }
        if decks.streams != had, up { here() }
        // the main Mac's Replay as one picture
        guard wantsPicture, link.hasMain else { showPicture(nil); return }
        guard up, let m = main, let via, let s = m.sending.first(where: { $0.key == MacStream.picture && $0.via == via }), s != pictureStream || picture == nil, !findingPicture else { return }
        findingPicture = true
        MacInputs.find(s.via, name: s.name, host: m.host) { [weak self] src in
            guard let self else { return }
            self.findingPicture = false
            guard let src, self.wantsPicture, self.main?.host == m.host else { return }
            var c = MacInputs.config(s.via, name: s.name, source: src)
            c.neverOnAir = true
            let i = InputSource.make(c)
            i.start()
            self.showPicture(i, s)
        }
    }
    private func showPicture(_ i: InputSource?, _ s: MacStream? = nil) {
        guard picture !== i || pictureStream != s else { return }
        if let old = picture, old !== i { old.willStop(); DispatchQueue.global(qos: .userInitiated).async { old.stop() } }
        if picture !== i { picture = i; ReplayRemotePicture.shared.picture = i?.video }
        pictureStream = s
    }
    var deckError: String? { decks.failed.values.first }
    var deckStreams: [MacStream] { decks.streams }

    // MARK: clips

    private func watchReplay() {
        guard sendsClips, media.caps != nil, link.hasMain else { events = nil; return }
        guard events == nil else { return }
        known = Set(ReplayEngine.shared.events.map(\.id))       // only clips made from now on
        events = ReplayEngine.shared.$events.receive(on: DispatchQueue.main).sink { [weak self] now in MainActor.assumeIsolated { self?.replay(now) } }
    }
    private func replay(_ now: [ReplayEvent]) {
        for e in now where known.insert(e.id).inserted {
            // the last pictures are still on their way to the disk
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainActor.assumeIsolated { self.announce(e.id) } }
        }
        compare(now)
        for c in queue.clips { if let e = now.first(where: { $0.id == c.id }), e.name != c.name { queue.change(c.id) { $0.name = e.name }; tell(c.id) } }
    }
    private static func cut(_ e: ReplayEvent) -> MacClipQueue.Cut { .init(inFrame: e.inFrame, outFrame: e.outFrame, camera: e.camera) }
    private func compare(_ now: [ReplayEvent]) {
        let v = queue.outdated(Dictionary(now.map { ($0.id, Self.cut($0)) }) { a, _ in a })
        if v != outdated { outdated = v }
    }
    private func announce(_ id: UUID, tries: Int = 4) {
        let r = ReplayEngine.shared
        guard sendsClips, let e = r.events.first(where: { $0.id == id }) else { return }
        if queue[id] == nil {
            var c = MacClip(id: id, number: e.number, name: e.name, camera: max(0, min(3, e.camera)))
            describe(&c, e)
            queue.add(c)
            tell(id); pump()
        }
        r.clipPicture(e.inFrame, camera: e.camera) { [weak self] img in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let img, let j = NSBitmapImageRep(cgImage: img).representation(using: .jpeg, properties: [.compressionFactor: 0.6]) {
                    self.queue.change(id) { $0.picture = j }
                    self.tell(id, picture: true)
                } else if tries > 1 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { self.announce(id, tries: tries - 1) } }
                }
            }
        }
    }
    private func describe(_ c: inout MacClip, _ e: ReplayEvent) {
        let r = ReplayEngine.shared
        c.inText = r.recordedClockTimecode(e.inFrame); c.outText = r.recordedClockTimecode(e.outFrame)
        c.seconds = Double(e.outFrame - e.inFrame) / max(1, r.frameRate)
        let out = r.wallTime(e.outFrame) ?? Date()
        c.at = out.timeIntervalSince1970; c.day = MacMediaNames.day(out)
        c.camera = max(0, min(3, e.camera))
        c.cameraName = r.settings.slots[c.camera].flatMap { media.engine?.input(withID: $0)?.name } ?? ""
    }

    private func tell(_ id: UUID, picture: Bool = false, done: ((Data?, String?) -> Void)? = nil) {
        guard var c = queue[id] else { return }
        if !picture { c.picture = nil }
        if c.step == .waiting || c.step == .making { c.file = "" }       // only said when it is on its way
        link.ask(.media, "clip", MacClipNews(client: prefs.client, clip: c)) { d, why in done?(d, why) }
    }
    /// Progress: twice a second is enough.
    private func progress(_ id: UUID, _ p: Double) {
        queue.change(id) { $0.progress = p }
        let t = Self.now
        if t - toldAt >= 0.5 { toldAt = t; tell(id) }
    }

    func again(_ id: UUID) {
        let new = outdated.contains(id)
        retried.remove(id); queue.again(id); compare(ReplayEngine.shared.events); tell(id); pump()
        if new { announce(id) }         // its picture is another one too
    }
    private static func path(_ id: UUID, _ file: String) -> String { folder + "/" + id.uuidString + "/" + file }
    private func removeFile(_ id: UUID) { let d = Self.folder + "/" + id.uuidString; disk.async { try? FileManager.default.removeItem(atPath: d) } }

    private func pump() {
        guard started, link.hasMain else { return }
        guard sendsClips else { return }
        if let id = queue.toMake() { make(id) }
        if setup.back == .folder { toFolder(); return }
        guard let id = queue.toSend(up: up, turn: main?.turn == prefs.client), let files = MacMedia.files, let c = queue.change(id, { $0.step = .sending; $0.progress = 0; $0.shared = false }) else { return }
        // the main Mac takes only what it knows of
        tell(id) { [weak self] no, why in
            guard let self, self.queue[id]?.step == .sending, self.sending == nil else { return }
            guard why == nil else { self.queue.change(id) { $0.step = .waiting }; return }
            if let no, let w = try? JSONDecoder().decode([MacClip.Why].self, from: no).first { self.finished(id, w); return }
            self.sending = (id, nil)
            let h = files.sendFile(URL(fileURLWithPath: Self.path(id, c.file)), name: c.file, tag: MacClip.tag, to: nil, progress: { [weak self] p in
                self?.progress(id, p)
            }, done: { [weak self] f in
                guard let self, self.sending?.id == id else { return }
                self.sending = nil
                // not started, the connection just went: later
                // once more by itself: a main Mac that was just started again did not know the clip yet
                if f != nil, !self.link.connected || self.retried.insert(id).inserted { self.queue.change(id) { $0.step = .waiting }; return }
                self.finished(id, f == nil ? nil : .send, f ?? "")
            })
            if self.sending?.id == id { self.sending = (id, h) }
        }
    }
    private func finished(_ id: UUID, _ why: MacClip.Why?, _ note: String = "") {
        if let why { queue.fail(id, why, note) } else { queue.change(id) { $0.step = .done; $0.progress = 1 } }
        compare(ReplayEngine.shared.events)
        removeFile(id)
        tell(id)
        pump()
    }

    private func make(_ id: UUID) {
        let r = ReplayEngine.shared
        guard let e = r.events.first(where: { $0.id == id }) else { queue.fail(id, .footage); tell(id); return }
        // what the copy may need, and what recording keeps free
        let need = Int64(r.bytesPerSecond / Double(max(1, r.settings.assignedCount)) * Double(e.outFrame - e.inFrame) / max(1, r.frameRate) * 1.3) + 50_000_000 + OutputConfig.recordDiskReserve
        guard let free = RecordDisk.cachedFreeBytes(Self.base) else { return }       // measured in a moment
        guard free > need else { queue.fail(id, .space); tell(id); return }
        queue.change(id) { describe(&$0, e); $0.name = e.name; $0.number = e.number }
        queue.making(id, Self.cut(e))
        guard let c = queue[id] else { return }
        let name = MacMediaNames.clipFile(number: c.number, camera: c.camera, title: c.name, clock: c.inText, copy: c.copy ?? 0)
        r.exportCopy(id, folder: Self.folder + "/" + id.uuidString, name: name) { [weak self] path, why in
            guard let self else { return }
            guard let path else {
                AppLog.warn("Mac link: clip \(c.number) could not be made: \(why)")
                self.queue.fail(id, why == "gone" ? .footage : .make); self.removeFile(id); self.tell(id); self.pump()
                return
            }
            self.disk.async {
                var s = stat()
                let n = stat(path, &s) == 0 ? Int64(s.st_size) : 0
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    if n > 0 { self.queue.made(id, file: (path as NSString).lastPathComponent, bytes: n) } else { self.queue.fail(id, .make); self.tell(id) }
                    self.pump()
                } }
            }
        }
    }

    // MARK: shared folder

    private var folderBusy: UUID?

    func checkFolder() {
        guard up, folder != .checking else { return }
        let path = setup.folder
        guard !path.isEmpty else { folder = .failed(L("공유 폴더를 고르세요")); return }
        folder = .checking
        let mark = UUID()
        func end(_ f: Folder) { if setup.folder == path { folder = f } else { folder = .unknown } }
        guard share.run({
            let ok = MacShared.putMarker(mark, in: path)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard self.folder == .checking else { return }
                guard ok else { return end(.failed(L("이 폴더에 쓸 수 없습니다"))) }
                self.link.ask(.media, "folder", MacFolderAsk(client: self.prefs.client, path: path, marker: mark)) { d, why in
                    self.share.run { MacShared.takeMarker(mark, in: path) }
                    if let d, why == nil, let p = try? JSONDecoder().decode(String.self, from: d) { end(.ok(p)); self.pump() }
                    else { end(.failed(why ?? L("메인 맥과 연결이 끊겼습니다"))) }
                }
            } }
        }) else { folder = .failed(L("공유 폴더가 응답하지 않습니다")); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            MainActor.assumeIsolated { if let self, self.folder == .checking { self.folder = .failed(L("공유 폴더가 응답하지 않습니다")) } }
        }
    }

    private func toFolder() {
        if folder == .unknown, up { checkFolder() }
        guard case .ok = folder, folderBusy == nil, !share.busy, let id = queue.toSend(up: up, turn: true), let c = queue[id] else { return }
        let to = setup.folder + "/" + MacShared.folder + "/" + c.day, from = Self.path(id, c.file), worker = share
        let started = share.run {
            var last = 0.0
            let r = worker.copy(from, to: to, name: c.file, reserve: OutputConfig.recordDiskReserve) { p in
                let t = ProcessInfo.processInfo.systemUptime
                if t - last > 0.5 { last = t; DispatchQueue.main.async { MainActor.assumeIsolated { if self.folderBusy == id { self.progress(id, p) } } } }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard self.folderBusy == id else { return }         // given up in the meantime
                self.folderBusy = nil
                switch r {
                case .success(let name): self.queue.change(id) { $0.file = name; $0.shared = true }; self.finished(id, nil)
                case .failure(let f): self.finished(id, f == .space ? .space : .folder)
                }
            } }
        }
        guard started else { return }
        folderBusy = id
        queue.change(id) { $0.step = .sending; $0.progress = 0; $0.shared = true }
        tell(id)
    }
}
