import Foundation
import QuartzCore

// 3.0.8 Mac link, Teleprompter: what goes between the two Macs, the main Mac's side (PrompterHost) and the sub
// Mac's (PrompterMirror: a second PrompterEngine that only shows and asks).

struct PrompterNet: Codable, Equatable, Sendable {
    var on = false          // browser view / control allowed
    var serverOn = false
    var base = ""           // "http://host:8088"
    var token = ""          // of the view links
}

struct PrompterState: Codable {
    var doc: PrompterDoc
    var anchor: PrompterPos?
    var since: Double       // main Mac's clock
    var wpm: Double
    var playing: Bool
    var black: Bool
    var pin: String
    var remoteControl: Bool
    var net: PrompterNet
}

/// Main Mac's clock, fresh only while it plays (twice a second): the sub Mac moves its preview by itself.
struct PrompterClock: Codable, Equatable { var now = 0.0 }

struct PrompterArgs: Codable {
    var n: Double? = nil
    var id: UUID? = nil
    var on: Bool? = nil
    var profile: PrompterProfile? = nil
    /// "apply": plain arrays, so a damaged body is an error and never an empty script.
    var draft: [PrompterBlock]? = nil
    var base: [PrompterBlock]? = nil
}

struct PrompterApplied: Codable {
    var conflicts: [PrompterConflict] = []      // not applied while not empty
    var script: PrompterScript? = nil
}

struct PrompterStash { var draft: PrompterScript, base: PrompterScript, selected: UUID? }

@MainActor final class PrompterHost: MacToolHost {
    static let maxBody = 4 << 20, maxBlocks = 500, maxChars = 500_000, maxProfiles = 32

    private let engine: PrompterEngine
    private let net: () -> PrompterNet
    private let actions: Actions
    private var clock = PrompterClock()

    /// What needs more than the prompter itself.
    struct Actions {
        var addInput: (PrompterProfile) -> Void
        var setNetwork: (Bool) -> Void
        var enableServer: () -> Void
        var newViewLink: () -> Void
    }

    init(engine: PrompterEngine, net: @escaping () -> PrompterNet, actions: Actions) {
        self.engine = engine; self.net = net; self.actions = actions
    }

    func macState() -> any Codable & Sendable { engine.linkState(net: net()) }
    func macFast() -> (any Codable & Sendable)? {
        if engine.playback.playing, engine.now - clock.now >= 0.5 { clock.now = engine.now }
        return clock
    }

    func macCommand(_ name: String, _ body: Data, reply: @escaping (Data?, String?) -> Void) {
        guard body.count <= Self.maxBody, let a = try? JSONDecoder().decode(PrompterArgs.self, from: body) else {
            return reply(nil, L("메인 맥이 요청을 읽지 못했습니다"))
        }
        let gone = L("메인 맥에 더 이상 없는 항목입니다")
        let bad = L("메인 맥이 요청을 읽지 못했습니다")
        let n = a.n.flatMap { $0.isFinite ? $0 : nil }
        let e = engine
        func block(_ id: UUID?) -> UUID? { id.flatMap { e.script.index(of: $0) == nil ? nil : $0 } }
        func profile(_ id: UUID?) -> UUID? { id.flatMap { i in e.doc.profiles.contains { $0.id == i } ? i : nil } }
        switch name {
        case "toggle": e.toggle()
        case "play": e.play()
        case "pause": e.pause()
        case "faster": e.faster()
        case "slower": e.slower()
        case "next": e.nextBlock()
        case "previous": e.previousBlock()
        case "wpm":
            guard let n else { return reply(nil, bad) }
            e.setWPM(n)
        case "lineBack", "lineForward":
            guard let n else { return reply(nil, bad) }
            e.lineChars = min(max(n, 1), 2000)
            if name == "lineBack" { e.lineBack() } else { e.lineForward() }
        case "scroll":
            guard let n else { return reply(nil, bad) }
            e.scroll(chars: min(max(n, -100_000), 100_000))
        case "move":
            guard let n, let id = block(a.id) else { return reply(nil, gone) }
            e.move(to: PrompterPos(block: id, char: min(max(n, 0), Double(Self.maxChars))))
        case "jump":
            guard let id = block(a.id) else { return reply(nil, gone) }
            e.jump(to: id)
        case "black":
            guard let on = a.on else { return reply(nil, bad) }
            e.setBlack(on)
        case "apply":
            guard let d = a.draft, let b = a.base, Self.fits(d), Self.fits(b) else { return reply(nil, L("대본이 너무 깁니다")) }
            let draft = PrompterScript(blocks: d), base = PrompterScript(blocks: b)
            var out = PrompterApplied(conflicts: PrompterScript.conflicts(draft: draft, base: base, current: e.script))
            if out.conflicts.isEmpty {
                let m = PrompterScript.merge(draft: draft, base: base, current: e.script)
                guard Self.fits(m.blocks) else { return reply(nil, L("대본이 너무 깁니다")) }
                e.apply(m); out.script = m
            }
            return reply(try? JSONEncoder().encode(out), nil)
        case "profile":
            guard let p = a.profile, profile(p.id) != nil else { return reply(nil, gone) }
            e.update(Self.checked(p))
        case "addProfile":
            guard let p = a.profile, profile(p.id) == nil, e.doc.profiles.count < Self.maxProfiles else { return reply(nil, bad) }
            e.adopt(e.addProfile().id, as: p.id, name: String(p.name.prefix(80)))
        case "removeProfile":
            guard let id = profile(a.id) else { return reply(nil, gone) }
            e.removeProfile(id)
        case "addInput":
            guard let id = profile(a.id) else { return reply(nil, gone) }
            actions.addInput(e.profile(id))
        case "takeOver": e.takeOver()
        case "network":
            guard let on = a.on else { return reply(nil, bad) }
            actions.setNetwork(on)
            if !on { e.takeOver() }
        case "enableServer": actions.enableServer()
        case "newViewLink": actions.newViewLink()
        default: return reply(nil, bad)
        }
        reply(nil, nil)
    }

    static func fits(_ blocks: [PrompterBlock]) -> Bool {
        blocks.count <= maxBlocks && Set(blocks.map(\.id)).count == blocks.count
            && blocks.allSatisfy { $0.name.utf16.count <= 200 }
            && blocks.reduce(0, { $0 + $1.text.utf16.count }) <= maxChars
    }

    /// A profile from outside: every number in the window's own range, short strings.
    static func checked(_ p: PrompterProfile) -> PrompterProfile {
        let d = PrompterProfile(name: "")
        func c(_ v: Double, _ r: ClosedRange<Double>, _ f: Double) -> Double { v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : f }
        var q = p
        q.name = String(p.name.prefix(80))
        q.x = c(p.x, -0.5...0.5, d.x); q.y = c(p.y, -0.5...0.5, d.y)
        q.scale = c(p.scale, 0.1...4, d.scale); q.rotation = c(p.rotation, -180...180, d.rotation)
        q.fontSize = c(p.fontSize, 0.02...0.25, d.fontSize); q.lineSpacing = c(p.lineSpacing, 0.9...2.5, d.lineSpacing)
        q.width = c(p.width, 0.3...1, d.width); q.margin = c(p.margin, 0...0.45, d.margin)
        q.readLine = c(p.readLine, 0.1...0.9, d.readLine)
        q.aspect = p.aspect == 0 ? 0 : c(p.aspect, 0.2...5, d.aspect)
        q.fg = String(p.fg.prefix(9)); q.bg = String(p.bg.prefix(9)); q.cueColor = String(p.cueColor.prefix(9))
        return q
    }
}

@MainActor final class PrompterMirror: MacToolMirror {
    static let shared = PrompterMirror(link: MacLink.shared)

    let engine: PrompterEngine
    private let link: any MacLinking

    init(link: any MacLinking) {
        self.link = link
        engine = PrompterEngine(forward: { name, args in MainActor.assumeIsolated { link.send(.prompter, name, args) } })
    }

    func macApply(state: Data) {
        if let s = try? JSONDecoder().decode(PrompterState.self, from: state) { engine.mirrorApply(s) }
    }
    func macApply(fast: Data) {
        if let c = try? JSONDecoder().decode(PrompterClock.self, from: fast) { engine.mirrorClock(c.now) }
    }
    func macLink(up: Bool) { engine.mirrorLink(up: up) }
    func macReset() { engine.mirrorReset() }

    /// Apply: nil = not done (the reason is shown).
    func apply(draft: PrompterScript, base: PrompterScript, done: @escaping (PrompterApplied?) -> Void) {
        link.ask(.prompter, "apply", PrompterArgs(draft: draft.blocks, base: base.blocks)) { [engine] result, error in
            let out = result.flatMap { try? JSONDecoder().decode(PrompterApplied.self, from: $0) }
            engine.linkError = error
            if let s = out?.script { engine.mirrorApplied(s) }
            done(out)
        }
    }

    func addInput(_ profile: UUID) {
        link.ask(.prompter, "addInput", PrompterArgs(id: profile)) { [engine] _, error in engine.linkError = error }
    }
}
