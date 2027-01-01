import Foundation
import QuartzCore

var failed = 0, passed = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failed += 1; print("FAIL: \(what)") } }
func spin(_ t: Double) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
func data<T: Encodable>(_ v: T) -> Data { try! JSONEncoder().encode(v) }

MainActor.assumeIsolated {
    let link = MacLink.shared
    // ---- Teleprompter
    let main = PrompterEngine()
    var inputs: [UUID] = [], netOn = false
    let host = PrompterHost(engine: main, net: { PrompterNet(on: netOn, serverOn: true, base: "http://m:8088", token: "tk") },
                            actions: .init(addInput: { inputs.append($0.id) }, setNetwork: { netOn = $0 }, enableServer: {}, newViewLink: {}))
    link.add(host: host, for: .prompter)
    let mirror = PrompterMirror(link: link), sub = mirror.engine
    @MainActor func sync() { mirror.macApply(state: data(host.macState() as! PrompterState)) }
    @MainActor func clock() { mirror.macApply(fast: data(host.macFast() as! PrompterClock)) }

    main.apply(PrompterScript(blocks: [PrompterBlock(name: "A", text: String(repeating: "hello world ", count: 200)),
                                       PrompterBlock(name: "B", text: "second block")]))
    sync()
    check(sub.script == main.script && sub.doc.profiles == main.doc.profiles && sub.net.base == "http://m:8088" && sub.pin == main.pin, "state round trip")
    let v = sub.version; sync(); check(sub.version == v, "same state: no new version")

    sub.play(); check(main.playback.playing, "play reaches main"); sub.setWPM(200); check(main.playback.wpm == 200, "speed")
    sync(); clock()
    spin(1.0); clock()
    let a = main.script.global(main.pos()), b = sub.script.global(sub.pos())
    check(a > 8 && abs(a - b) < 2, "position computed here: main \(a) sub \(b)")
    // a late clock must not pull the preview back
    let late = data(host.macFast() as! PrompterClock); spin(0.3); mirror.macApply(fast: late)
    check(abs(main.script.global(main.pos()) - sub.script.global(sub.pos())) < 2, "delayed clock ignored")
    // link down: the picture stands, nothing is sent
    mirror.macLink(up: false); link.connected = false
    let held = sub.script.global(sub.pos()); spin(0.3)
    check(sub.script.global(sub.pos()) == held, "frozen when down")
    let n = link.sent.count; sub.pause(); check(link.sent.count == n && main.playback.playing, "nothing sent when down")
    var p = sub.doc.profiles[0]; p.name = "zzz"; sub.update(p); check(sub.doc.profiles[0].name != "zzz", "no local change when down")
    link.connected = true; mirror.macLink(up: true)
    sub.pause(); sync(); check(!sub.playback.playing && abs(sub.script.global(sub.pos()) - main.script.global(main.pos())) < 0.001, "paused: same place")
    sub.jump(to: main.script.blocks[1].id); sub.setBlack(true); sync()
    check(sub.pos().block == main.script.blocks[1].id && sub.playback.black, "jump, black")

    // profiles
    p = sub.doc.profiles[0]; p.name = "typed"; sub.update(p)
    check(sub.doc.profiles[0].name == "typed" && main.doc.profiles[0].name == "typed", "profile edit shown at once and applied")
    let new = sub.addProfile(); sync(); check(sub.doc.profiles.last?.id == new.id && main.doc.profiles.count == 3, "add profile keeps id")
    mirror.addInput(new.id); check(inputs == [new.id], "add as input on main")
    sub.removeProfile(new.id); sync(); check(sub.doc.profiles.count == 2, "remove profile")
    sub.setNetwork(true); sync(); check(netOn && sub.net.on, "network switch")

    // apply + conflicts
    @MainActor func submit(_ d: PrompterScript, _ bs: PrompterScript) -> PrompterApplied? { var r: PrompterApplied?; mirror.apply(draft: d, base: bs) { r = $0 }; return r }
    let base = sub.script
    var draft = base; draft.blocks[1].text = "mine"
    var other = main.script; other.blocks[0].name = "A2"; main.apply(other)
    var r = submit(draft, base)!
    check(r.conflicts.isEmpty && main.script.blocks[0].name == "A2" && main.script.blocks[1].text == "mine" && sub.script == main.script, "different blocks: merged")
    let base2 = main.script
    var d2 = base2; d2.blocks[1].text = "sub's text"
    other = base2; other.blocks[1].text = "main's text"; main.apply(other)
    r = submit(d2, base2)!
    check(r.conflicts.count == 1 && r.conflicts[0].theirs?.text == "main's text" && main.script.blocks[1].text == "main's text", "same block: asked, not applied")
    for (choice, want) in [(PrompterScript.Choice.mine, ["sub's text"]), (.theirs, ["main's text"]), (.both, ["main's text", "sub's text"])] {
        var d = d2, bs = base2
        main.apply(other)
        if main.script != other { var s = other; s.blocks[1].text = "main's text"; main.apply(s) }
        PrompterScript.resolve(r.conflicts[0], choice, draft: &d, base: &bs, mineSuffix: " (mine)")
        let out = submit(d, bs)!
        check(out.conflicts.isEmpty && main.script.blocks.dropFirst().map(\.text) == want, "resolve \(choice): \(main.script.blocks.map(\.text).dropFirst())")
        main.apply(other)
    }
    // deleted on one side, changed on the other
    var d3 = base2; d3.blocks.remove(at: 1)
    check(PrompterScript.conflicts(draft: d3, base: base2, current: other).first?.mine == nil, "deleted here, changed there")
    var gone = base2; gone.blocks.remove(at: 1)
    var d4 = d2, b4 = base2
    let c4 = PrompterScript.conflicts(draft: d4, base: b4, current: gone)
    check(c4.count == 1 && c4[0].theirs == nil, "changed here, deleted there")
    PrompterScript.resolve(c4[0], .mine, draft: &d4, base: &b4, mineSuffix: "")
    check(PrompterScript.conflicts(draft: d4, base: b4, current: gone).isEmpty
          && PrompterScript.merge(draft: d4, base: b4, current: gone).blocks.contains { $0.text == "sub's text" }, "keep mine after delete")

    // hostile
    @MainActor func bad(_ name: String, _ body: String) -> String? { var e: String?; host.macCommand(name, Data(body.utf8)) { e = $1 }; return e }
    let before = main.doc, pb = main.playback
    for (name, body) in [("wpm", "{}"), ("wpm", "{\"n\":1e999}"), ("jump", "{\"id\":\"\(UUID().uuidString)\"}"), ("move", "{\"n\":5}"),
                         ("apply", "{\"draft\":[{\"x\":1}],\"base\":[]}"), ("apply", "{}"), ("profile", "{}"), ("nonsense", "{}"), ("play", "junk"),
                         ("removeProfile", "{\"id\":\"\(UUID().uuidString)\"}")] {
        check(bad(name, body) != nil, "refused \(name) \(body)")
    }
    check(main.doc == before && main.playback == pb, "refused commands change nothing")
    let big = [PrompterBlock(name: "x", text: String(repeating: "a", count: 600_000))]
    check(bad("apply", String(decoding: data(PrompterArgs(draft: big, base: [])), as: UTF8.self)) != nil, "huge script refused")
    let twice = PrompterBlock(name: "x", text: "y")
    check(bad("apply", String(decoding: data(PrompterArgs(draft: [twice, twice], base: [])), as: UTF8.self)) != nil, "repeated ids refused")
    var wild = main.doc.profiles[0]; wild.fontSize = 1e308; wild.scale = -5; wild.name = String(repeating: "n", count: 5000)
    check(bad("profile", String(decoding: data(PrompterArgs(profile: wild)), as: UTF8.self)) == nil, "wild profile accepted, clamped")
    let q = main.doc.profiles[0]; check(q.fontSize == 0.25 && q.scale == 0.1 && q.name.count == 80, "clamped")
    _ = bad("scroll", "{\"n\":1e300}"); _ = bad("lineBack", "{\"n\":-1e300}"); _ = bad("wpm", "{\"n\":1e300}")
    check(main.playback.wpm == 400 && main.script.global(main.pos()).isFinite, "numbers clamped")

    // ---- Talent Cue
    let cue = TalentCue(role: .bench)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hm-talentlink-\(getpid())")
    var showVideo = false
    let th = TalentHost(cue: cue, actions: .init(web: { TalentWeb(serverOn: true, localOnly: false, link: "L" + cue.token, showVideo: showVideo) },
                                                 setShowVideo: { showVideo = $0 }, enableServer: {}, imageFolder: { dir }))
    link.add(host: th, for: .talent)
    let tm = TalentMirror(link: link), s = tm.cue
    @MainActor func tsync() { tm.macApply(state: data(th.macState() as! TalentState)) }
    tsync()
    let m = s.addMessage("  hi  ")!; s.show(m.id); tsync()
    check(cue.messages.map(\.text) == ["hi"] && cue.liveMessageID == m.id && s.liveMessageID == m.id && s.messages == cue.messages, "add and show")
    check(s.web.link == "L" + cue.token && s.token == "", "main's link")
    s.messages[0].text = "typed"; check(cue.messages[0].text == "typed" && s.messages[0].text == "typed", "edit message")
    s.settings.title = "T"; s.flash = true; s.blackout = true; s.timerOnDisplay = true; s.showsVideo = true
    check(cue.settings.title == "T" && cue.flash && cue.blackout && cue.timerOnDisplay && showVideo, "settings and switches")
    s.blackout = false; s.setTimer(seconds: 90); s.addTime(60); s.startTimer()
    check(cue.timer.duration == 150 && cue.timer.running && !cue.blackout, "timer")
    s.timer.warnAt = 30; s.timer.countUp = true; check(cue.timer.warnAt == 30 && cue.timer.countUp && cue.timer.running, "timer setup keeps the run")
    spin(1.2); tsync()
    // the main Mac's clock 100 s ahead: the shown timer is moved to this Mac's clock
    var far = th.macState() as! TalentState; far.timer.shift(by: 100)
    tm.macApply(state: data(far))
    var c = th.fast(now: Date().timeIntervalSince1970 + 1); c.now = Date().timeIntervalSince1970 + 100; tm.macApply(fast: data(c))
    check(abs(s.timer.elapsed(at: Date()) - cue.timer.elapsed(at: Date())) < 0.1, "timer on this Mac's clock: \(s.timer.elapsed(at: Date())) \(cue.timer.elapsed(at: Date()))")
    s.pauseTimer(); s.resetTimer(); check(!cue.timer.running, "pause, reset")
    s.hideMessage(); s.deleteMessage(m.id); tsync(); check(cue.messages.isEmpty && s.messages.isEmpty && s.liveMessageID == nil, "delete")

    // picture: chosen here, saved there
    let pic = dir.appendingPathComponent("src/logo.png")
    try! FileManager.default.createDirectory(at: pic.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data([1, 2, 3, 4]).write(to: pic)
    s.settings.logoPath = pic.path; spin(0.5)
    check(cue.settings.logoPath == dir.appendingPathComponent("logo-logo.png").path && (try? Data(contentsOf: URL(fileURLWithPath: cue.settings.logoPath))) == Data([1, 2, 3, 4]), "image sent: \(cue.settings.logoPath)")
    tsync(); spin(0.5); check(s.settings.logoPath != cue.settings.logoPath && (try? Data(contentsOf: URL(fileURLWithPath: s.settings.logoPath))) == Data([1, 2, 3, 4]), "image fetched back")
    s.settings.logoPath = ""; check(cue.settings.logoPath == "", "image cleared")

    // down
    link.connected = false
    let had = cue.settings.title; s.settings.title = "offline"; s.blackout = true
    check(s.settings.title == had && !s.blackout && cue.settings.title == had && s.addMessage("x") == nil, "down: taken back")
    link.connected = true

    // hostile
    @MainActor func tbad(_ name: String, _ body: String) -> String? { var e: String?; th.macCommand(name, Data(body.utf8)) { e = $1 }; return e }
    let id = UUID().uuidString
    for (name, body) in [("show", "{\"id\":\"\(id)\"}"), ("msgEdit", "{\"id\":\"\(id)\",\"text\":\"a\"}"), ("add", "{}"), ("set", "{\"n\":1e999}"),
                         ("msgAdd", "{\"id\":\"\(id)\",\"text\":\"  \"}"), ("image", "{\"text\":\"../x\"}"),
                         ("image", "{\"text\":\"logo\",\"name\":\"a.sh\",\"data\":\"AAAA\"}"), ("imageData", "{\"text\":\"logo\"}"), ("settings", "{\"settings\":{}}")] {
        check(tbad(name, body) != nil, "talent refused \(name) \(body)")
    }
    _ = tbad("set", "{\"n\":1e300}"); check(cue.timer.duration == 86400, "duration clamped")
    var ws = cue.settings; ws.timerScale = 1e9; ws.logoPath = "/etc/passwd"; ws.title = String(repeating: "t", count: 9999)
    _ = tbad("settings", String(decoding: data(TalentArgs(settings: ws)), as: UTF8.self))
    check(cue.settings.timerScale == 1.6 && cue.settings.logoPath == "" && cue.settings.title.count == 200, "settings clamped, path kept")
    for k in 0..<250 { _ = tbad("msgAdd", "{\"id\":\"\(UUID().uuidString)\",\"text\":\"\(k)\"}") }
    check(cue.messages.count == 200, "message count capped: \(cue.messages.count)")
    // the largest picture still fits into one message (LinkMessage.maxBody: 8 MiB - 70 000)
    let largest = Data((0..<TalentArgs.maxImage).map { _ in UInt8.random(in: 0...255) })
    check(data(TalentArgs(text: "logo", name: "a.png", data: largest)).count < (8 << 20) - 70_000, "largest picture fits")

    // another main Mac: nothing of the old one stays, and nothing is sent by it
    link.connected = true
    sync(); tsync()
    sub.stash = PrompterStash(draft: sub.script, base: PrompterScript(), selected: nil)
    s.linkError = "x"
    let old = sub.owner, sentBefore = link.sent.count
    mirror.macReset(); s.mirrorReset(); spin(0.5)
    check(sub.stash == nil && sub.owner == old + 1 && sub.script != main.script && sub.pin.isEmpty && sub.net == PrompterNet() && !sub.playback.playing, "teleprompter: as new")
    check(s.messages.isEmpty && s.settings == TalentCue.Settings() && s.liveMessageID == nil && s.web == TalentWeb() && s.linkError == nil, "talent cue: as new")
    check(link.sent.count == sentBefore && cue.messages.count == 200, "reset sends nothing")
    sync(); tsync()
    check(sub.script == main.script && s.messages == cue.messages, "the next main Mac's state comes in")
    let own = PrompterEngine(); own.stash = PrompterStash(draft: main.script, base: main.script, selected: nil)
    own.mirrorReset(); check(own.stash != nil && own.owner == 0, "this Mac's own teleprompter is not touched")
    try? FileManager.default.removeItem(at: dir)
}
print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
