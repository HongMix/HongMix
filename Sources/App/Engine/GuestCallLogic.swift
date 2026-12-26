import Foundation
import CryptoKit

// Guest Call: guests call in through VDO.Ninja (docs/research/vdo-ninja.md). This file is the logic only
// (Foundation, no browser): links, the guest list and the commands for the director page. Tested by
// tests/guestcall.

/// One VDO.Ninja room for the project: everything the links need.
struct GuestRoom: Codable, Equatable {
    var server = "https://vdo.ninja/"
    var room: String
    var password: String
    /// Co-director key: moderators join with it from their own browser.
    var moderatorKey: String
    /// HongMix's name in VDO.Ninja (director and return feed).
    var name = "HongMix"
    /// What the guests see: "program", "preview" or "input:<id>".
    var returnVideo = "program"
    /// What the guests hear: "minus" (master without the Video Call inputs), "off" or "bus:<n>".
    var returnAudio = "minus"
    /// 1080p instead of 720p.
    var returnHD = false
    /// VDO.Ninja groups (stage / green room, see `GuestCall.stageGroup`): off (default) = no group anywhere — no
    /// group toggles, no `&group=` on links, no group message from the return feed: everyone hears everyone, as
    /// before. Only changed while no call runs.
    var useGroups = false
    /// With `useGroups`: guests on an input who aren't in the broadcast yet (not on Program, not LIVE): false = they
    /// stay with the moderators and the other standby guests (prepare, chat); true = they already hear the guests on air.
    var standbyHearsStage = false

    /// The return feed's stream ID in the room (alphanumeric, one per room).
    var returnStreamID: String { "hm" + room.filter { $0.isLetter || $0.isNumber }.dropFirst(2) + "out" }

    init(server: String = "https://vdo.ninja/", room: String, password: String, moderatorKey: String) {
        self.server = server; self.room = room; self.password = password; self.moderatorKey = moderatorKey
    }

    /// A new room with random, VDO.Ninja-safe names (letters and digits; passwords max 49 characters).
    static func make() -> GuestRoom {
        GuestRoom(room: "hm" + random(10), password: random(12), moderatorKey: random(10))
    }

    static func random(_ n: Int) -> String {
        let chars = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<n).map { _ in chars.randomElement()! })
    }

    /// What guests open: they wait in the queue until admitted, can raise a hand ("ready") and type their name.
    /// minipreview: their own picture small in a corner, the others (the Program return) large.
    var guestLink: URL { guestLink(named: "") }
    /// An invitation for one person: their name is filled in (label=…), so it shows on the input at once, and a
    /// fixed stream ID (push=…), so a guest who closes the browser and opens the link again is the same guest.
    func guestLink(named name: String) -> URL {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let push: [(String, String?)] = n.isEmpty ? [] : [("push", inviteStreamID(n))]   // a bare "&push" would mean a random ID
        return link([("room", room), ("password", password), ("queue", nil), ("hands", nil), ("label", n.isEmpty ? nil : n)]
                    + push + [("minipreview", nil)])
    }

    /// Same room + same name = same stream ID (letters and digits, as VDO.Ninja wants). Keyed with the moderator key,
    /// which no guest link contains: knowing room + name is not enough to compute (and pre-claim or hijack) the ID.
    func inviteStreamID(_ name: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data((room + "|" + GuestCall.nameKey(name)).utf8),
                                                  using: SymmetricKey(data: Data(moderatorKey.utf8)))
        return "g" + mac.prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    /// Moderators: co-directors of the room, from their own browser (webcam works there).
    /// With `useGroups`: in the green room's group — they prepare guests there; the guests on air don't hear it
    /// (their own group buttons in VDO.Ninja join the stage too). Without: no group, as before.
    var moderatorLink: URL {
        let group: [(String, String?)] = useGroups ? [("group", GuestCall.greenGroup)] : []
        return link([("director", room), ("codirector", moderatorKey), ("password", password)] + group)
    }

    /// The director page HongMix keeps open (hidden) to admit, mute, hang up and chat.
    var directorURL: URL {
        // no &queue here: with the queue on the guest link only, waiting guests connect to the director and
        // show an Activate button (others["remove-queue"]); with it on both, they'd only knock (stream ID only)
        link([("director", room), ("codirector", moderatorKey), ("password", password), ("label", name)])
    }

    /// One guest, clean, as a switcher input: viewer only, no UI, full-quality audio.
    func viewURL(streamID: String) -> URL {
        link([("room", room), ("view", streamID), ("password", password), ("solo", nil), ("cleanoutput", nil),
              ("proaudio", nil)])
    }

    private func link(_ items: [(String, String?)]) -> URL {
        var base = server.trimmingCharacters(in: .whitespaces)
        if !base.contains("://") { base = "https://" + base }
        if !base.hasSuffix("/") { base += "/" }
        var c = URLComponents(string: base) ?? URLComponents(string: "https://vdo.ninja/")!
        c.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
        return c.url!
    }

    private enum K: String, CodingKey { case server, room, password, moderatorKey, name, returnVideo, returnAudio, returnHD, useGroups, standbyHearsStage }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        let fresh = GuestRoom.make()
        server = try c.decodeIfPresent(String.self, forKey: .server) ?? "https://vdo.ninja/"
        room = try c.decodeIfPresent(String.self, forKey: .room) ?? fresh.room
        password = try c.decodeIfPresent(String.self, forKey: .password) ?? fresh.password
        moderatorKey = try c.decodeIfPresent(String.self, forKey: .moderatorKey) ?? fresh.moderatorKey
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "HongMix"
        returnVideo = try c.decodeIfPresent(String.self, forKey: .returnVideo) ?? "program"
        returnAudio = try c.decodeIfPresent(String.self, forKey: .returnAudio) ?? "minus"
        returnHD = try c.decodeIfPresent(Bool.self, forKey: .returnHD) ?? false
        useGroups = try c.decodeIfPresent(Bool.self, forKey: .useGroups) ?? false
        standbyHearsStage = try c.decodeIfPresent(Bool.self, forKey: .standbyHearsStage) ?? false
    }
}

/// Where a guest is: in the queue, admitted (green room: talks with moderators, not in the picture), or on a
/// HongMix guest input (slot number).
enum GuestStage: Equatable {
    case waiting, greenRoom, onInput(Int)
}

struct CallGuest: Equatable {
    var streamID: String
    var label: String
    var stage: GuestStage
    var ready = false
    var handRaised = false
    var muted = false
    /// LIVE: the sound stays open whatever the picture shows (talking while the picture is elsewhere).
    var live = false
    /// Still in VDO.Ninja's queue: only directors see the guest; the input and the return feed stay empty.
    var queued = false
    /// No longer listed by the director page since then (network drop, page reload): kept on their input for
    /// `GuestCall.reconnectGrace` so a short drop doesn't take them off air.
    var goneSince: Date? = nil
    /// Took a dropped guest's place by name under a new stream ID: anyone with a guest link can type a name, so they
    /// keep the place but stay off the input (and in the queue) until the operator confirms it is the same person.
    var confirmRejoin = false
    /// For `confirmRejoin`: the stream ID that guest had, so that guest coming back themselves gets the place back.
    var claimedFrom: String? = nil
    /// VDO.Ninja sub-groups the director page reports for this guest (`GuestCall.stageGroup` / `greenGroup`).
    var groups: [String] = []
    /// The director page's report had a `group` list for this guest. Missing (VDO.Ninja changed): grouping can't be
    /// confirmed, so it is switched off for the session instead of toggling blind.
    var groupsReported = false
}

struct CallMessage: Equatable {
    var time: Date
    var from: String
    var text: String
    var outgoing: Bool
    /// Stream ID of the one guest it was sent to (nil = everyone / incoming).
    var to: String?
}

/// The guests in the room and the chat, as HongMix shows them.
struct GuestCall {
    private(set) var guests: [CallGuest] = []
    private(set) var messages: [CallMessage] = []
    static let maxMessages = 500
    /// A guest (not waiting) who drops out of the list keeps their place this long: VDO.Ninja's view link on
    /// the input picks the guest up again by itself when they come back with the same stream ID.
    static let reconnectGrace: TimeInterval = 30
    /// VDO.Ninja sub-groups: a guest in a group only sees and hears others in that group (the receiver filters, so
    /// HongMix's own pages, in no group, still see everyone). Stage: guests in the broadcast (on Program or LIVE),
    /// with the return feed; they aren't disturbed. Green room: the moderators and everyone not on air yet, so a
    /// speaker can be prepared without the guests on air hearing it. The return feed is in both.
    static let stageGroup = "1", greenGroup = "2"

    /// Group buttons the director page must toggle to put each admitted guest in its group (VDO.Ninja's group action
    /// toggles, so this follows what the director page reports). `onAir`: stream IDs in the broadcast. Waiting,
    /// queued and dropped guests: none.
    func groupToggles(onAir: Set<String>, standbyHearsStage: Bool = false) -> [(streamID: String, group: String, join: Bool)] {
        guests.flatMap { g -> [(streamID: String, group: String, join: Bool)] in
            guard g.stage != .waiting, !g.queued, g.goneSince == nil else { return [] }
            var stage = onAir.contains(g.streamID)
            if standbyHearsStage, case .onInput = g.stage { stage = true }
            let want = stage ? Self.stageGroup : Self.greenGroup
            return [Self.stageGroup, Self.greenGroup].filter { ($0 == want) != g.groups.contains($0) }
                .map { (g.streamID, $0, $0 == want) }
        }
    }

    /// A present guest whose `group` field the director page didn't report (see `CallGuest.groupsReported`).
    var groupsUnreported: Bool { guests.contains { $0.goneSince == nil && !$0.groupsReported } }

    /// For the director page: installs the chat hook once, then returns the guests (slimmed) and the chats since the last poll.
    static let pollJS = """
    (function(){
      if (typeof getDetailedState !== 'function') return '';
      if (!window.__hmChat) {
        window.__hmChat = [];
        var orig = window.pokeAPI;
        window.pokeAPI = function(a, d, s) {
          if (a === 'chat' && d) window.__hmChat.push(d);
          if (orig) { try { return orig.apply(this, arguments); } catch (e) {} }
        };
      }
      var out = {}, all = {};
      try { all = getDetailedState() || {}; } catch (e) {}
      for (var k in all) {
        var x = all[k] || {}, o = x.others || {};
        out[k] = {streamID: x.streamID, label: x.label, director: !!x.director, muted: !!x.muted || String(o['mute-guest']) === '1',   // own mute or muted by a director
                  group: Array.isArray(x.group) ? x.group : null,   // VDO.Ninja sub-groups; null = field missing (grouping off)
                  others: {'remove-queue': o['remove-queue'] === true, 'hand-raised': o['hand-raised'] === true}};
      }
      var c = window.__hmChat; window.__hmChat = [];
      return JSON.stringify({d: out, c: c});
    })()
    """

    /// Hung up by HongMix: not listed again while VDO.Ninja still reports them for a moment.
    private var hungUp: [String: Date] = [:]

    /// A name compared the same way however it was typed: Unicode-normalized, case, width and spacing ignored.
    /// Empty = no name.
    static func nameKey(_ name: String) -> String {
        name.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    func guest(_ streamID: String) -> CallGuest? { guests.first { $0.streamID == streamID } }
    /// Guests HongMix let in (green room or an input) that VDO.Ninja still keeps in its queue: admit them (again).
    var needsAdmit: [String] { guests.filter { $0.queued && $0.stage != .waiting && $0.goneSince == nil && !$0.confirmRejoin }.map(\.streamID) }
    func streamID(onSlot slot: Int) -> String? { guests.first { $0.stage == .onInput(slot) && !$0.confirmRejoin }?.streamID }
    /// The operator confirms a returning guest (see `CallGuest.confirmRejoin`): admitted and back on their place.
    mutating func confirmRejoin(_ streamID: String) {
        if let i = guests.firstIndex(where: { $0.streamID == streamID }) { guests[i].confirmRejoin = false }
    }

    /// Follow the director page (`getDetailedState()`: UUID → stream details). Directors (moderators) are not
    /// guests. Unreadable data changes nothing.
    mutating func update(details data: Data, ignoring: Set<String> = [], now: Date = Date()) {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        hungUp = hungUp.filter { now.timeIntervalSince($0.value) < 15 }
        var seen: [CallGuest] = []
        for (_, v) in list.sorted(by: { $0.key < $1.key }) {
            guard let item = v as? [String: Any], let sid = item["streamID"] as? String, !sid.isEmpty,
                  item["director"] as? Bool != true, !ignoring.contains(sid), hungUp[sid] == nil,
                  !seen.contains(where: { $0.streamID == sid }) else { continue }
            let others = item["others"] as? [String: Any] ?? [:]
            let queued = others["remove-queue"] as? Bool == true
            let hand = others["hand-raised"] as? Bool == true
            let label = (item["label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? sid
            var g = guest(sid) ?? CallGuest(streamID: sid, label: label, stage: queued ? .waiting : .greenRoom)
            if g.stage == .waiting && !queued { g.stage = .greenRoom }
            if hand && !g.handRaised { g.ready = true }
            g.handRaised = hand
            g.queued = queued
            g.label = label
            g.muted = item["muted"] as? Bool == true
            g.groupsReported = item["group"] is [Any]
            g.groups = (item["group"] as? [Any] ?? []).map { "\($0)" }
            g.goneSince = nil
            seen.append(g)
        }
        // Keep arrival order: known guests first in their old order, then newcomers. A known guest missing from
        // the list (not one still waiting) stays for the grace time, on their input.
        var known: [CallGuest] = []
        for old in guests {
            if let s = seen.first(where: { $0.streamID == old.streamID }) { known.append(s); continue }
            guard old.stage != .waiting, hungUp[old.streamID] == nil else { continue }
            let since = old.goneSince ?? now
            guard now.timeIntervalSince(since) < Self.reconnectGrace else { continue }
            var g = old
            g.goneSince = since
            known.append(g)
        }
        // A reload or network drop can bring the same person back under a new stream ID: a newcomer with the name of
        // a dropped guest takes over their place instead of being listed twice. Anyone with the guest link can type
        // a name, so the newcomer stays off the input and in the queue until the operator confirms (confirmRejoin).
        var fresh: [CallGuest] = []
        for var s in seen where !known.contains(where: { $0.streamID == s.streamID }) {
            // The original guest is back under their own stream ID while a claimant holds the place: give it back.
            if let c = known.firstIndex(where: { $0.confirmRejoin && $0.claimedFrom == s.streamID }) {
                s.stage = known[c].stage; s.ready = known[c].ready
                known[c].stage = known[c].queued ? .waiting : .greenRoom
                known[c].confirmRejoin = false; known[c].claimedFrom = nil
                fresh.append(s); continue
            }
            let key = Self.nameKey(s.label)
            let match = known.indices.filter { known[$0].goneSince != nil && Self.nameKey(known[$0].label) == key }
            // Only a clear case: a real name, and exactly one dropped guest with it.
            if s.label != s.streamID, !key.isEmpty, match.count == 1, let j = match.first {
                s.stage = known[j].stage       // LIVE and ready are not inherited: the operator decides
                s.confirmRejoin = true
                s.claimedFrom = known[j].streamID
                known.remove(at: j)
            }
            fresh.append(s)
        }
        guests = known + fresh
    }

    /// Hung up: off the list at once (no grace time) and not listed again while VDO.Ninja still reports them.
    mutating func forget(_ streamID: String, now: Date = Date()) {
        hungUp[streamID] = now
        guests.removeAll { $0.streamID == streamID }
    }

    /// Slots whose guest is LIVE.
    var liveSlots: [Int] {
        guests.compactMap { g in if g.live, case .onInput(let s) = g.stage { return s } else { return nil } }.sorted()
    }

    /// LIVE only on an input: a guest in the green room or the queue is never on air. False = refused.
    @discardableResult
    mutating func setLive(_ streamID: String, _ on: Bool) -> Bool {
        guard let i = index(streamID) else { return false }
        if on, case .onInput = guests[i].stage, !guests[i].confirmRejoin {} else if on { return false }
        guests[i].live = on
        return true
    }

    mutating func setReady(_ streamID: String, _ ready: Bool) {
        if let i = index(streamID) { guests[i].ready = ready }
    }

    /// Put a guest on a guest input; whoever was on that slot goes back to the green room.
    mutating func assign(_ streamID: String, slot: Int) {
        guard let i = index(streamID) else { return }
        for j in guests.indices where j != i && guests[j].stage == .onInput(slot) { guests[j].stage = .greenRoom; guests[j].live = false }
        guests[i].stage = .onInput(slot)
    }

    /// Off the inputs, back to the green room: never LIVE there (their sound would stay in the broadcast).
    mutating func unassign(_ streamID: String) {
        if let i = index(streamID), case .onInput = guests[i].stage { guests[i].stage = .greenRoom; guests[i].live = false }
    }

    /// A chat event from the director page (`{msg, label, streamID, …}`).
    mutating func received(chat data: Data) {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let text = o["msg"] as? String, !text.isEmpty else { return }
        let sid = o["streamID"] as? String
        let name = (o["label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? sid.flatMap { guest($0)?.label } ?? "?"
        let t = (o["time"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
        add(CallMessage(time: t, from: name, text: text, outgoing: false, to: nil))
    }

    mutating func sent(_ text: String, to streamID: String?) {
        add(CallMessage(time: Date(), from: "HongMix", text: text, outgoing: true, to: streamID))
    }

    private mutating func add(_ m: CallMessage) {
        messages.append(m)
        if messages.count > Self.maxMessages { messages.removeFirst(messages.count - Self.maxMessages) }
    }

    private func index(_ sid: String) -> Int? { guests.firstIndex { $0.streamID == sid } }
}

/// What HongMix asks the director page to do. VDO.Ninja's own `processMessage()` runs it (the same entry point
/// its remote API uses), so no API server is needed.
/// Sends the group toggles of `GuestCall.groupToggles` safely (only with `GuestRoom.useGroups`). VDO.Ninja's group
/// action toggles, so a toggle sent blind on a stale or missing report flips the guest in and out of the stage (sound
/// on air comes and goes). After a toggle for a guest and group, nothing more goes out for it until the director page
/// reports that membership changed; no change within `confirmTime`: sent once more (once per guest and group per
/// call); again no change: given up for that guest and group until they leave the call.
struct GroupSync {
    static let confirmTime: TimeInterval = 8
    private struct Key: Hashable { let streamID: String, group: String }
    private struct Pending { var member: Bool; var sent: Date }
    /// Toggles sent and not confirmed yet, with the membership reported when sent.
    private var pending: [Key: Pending] = [:]
    /// The one retry has been used.
    private var retried: Set<Key> = []
    private var stuck: Set<Key> = []

    /// What to send now, and the guests given up on in this step.
    mutating func step(_ call: GuestCall, onAir: Set<String>, standbyHearsStage: Bool, now: Date)
        -> (send: [(streamID: String, group: String)], gaveUp: [String]) {
        func present(_ k: Key) -> CallGuest? { call.guest(k.streamID).flatMap { $0.goneSince == nil ? $0 : nil } }
        for (k, p) in pending {
            guard let g = present(k) else { pending[k] = nil; continue }
            if g.groups.contains(k.group) != p.member { pending[k] = nil }          // confirmed by the report
        }
        retried = retried.filter { call.guest($0.streamID) != nil }
        stuck = stuck.filter { present($0) != nil }
        var out: [(streamID: String, group: String)] = [], gaveUp: [String] = []
        let toggles = call.groupToggles(onAir: onAir, standbyHearsStage: standbyHearsStage)
        for t in toggles {
            let k = Key(streamID: t.streamID, group: t.group)
            guard !stuck.contains(k) else { continue }
            if let p = pending[k] {
                guard now.timeIntervalSince(p.sent) >= Self.confirmTime else { continue }   // still waiting
                if retried.contains(k) {
                    pending[k] = nil; stuck.insert(k)
                    if !gaveUp.contains(t.streamID) { gaveUp.append(t.streamID) }
                    continue
                }
                retried.insert(k)
            }
            pending[k] = Pending(member: !t.join, sent: now)       // a toggle is needed: reported now = the opposite
            out.append((t.streamID, t.group))
        }
        // no longer needed (cut back before it was confirmed) and never confirmed: forget it after the wait
        let wanted = Set(toggles.map { Key(streamID: $0.streamID, group: $0.group) })
        for (k, p) in pending where !wanted.contains(k) && now.timeIntervalSince(p.sent) >= Self.confirmTime { pending[k] = nil }
        return (out, gaveUp)
    }
}

enum GuestCommand {
    case admit(String)
    case mute(String, Bool)
    case hangUp(String)
    case chat(String, to: String?)
    /// Stays on the guest's screen until replaced (e.g. "Live in 1 minute").
    case pinned(String, to: String)
    /// Toggle the guest's membership of a VDO.Ninja sub-group.
    case group(String, String)

    /// The message for `processMessage()`; empty when the target can't be addressed safely.
    var message: [String: Any] {
        let m: [String: Any]
        switch self {
        case .admit(let s): m = ["action": "activateQueuedGuest", "target": s]
        case .mute(let s, let muted): m = ["action": "mic", "target": s, "value": !muted]
        case .hangUp(let s): m = ["action": "hangup", "target": s]
        case .chat(let t, let s?): m = ["action": "sendChat", "target": s, "value": t]
        case .chat(let t, nil): return ["action": "sendChat", "value": t]
        case .pinned(let t, let s): m = ["action": "sendPinnedDirectorChat", "target": s, "value": t]
        case .group(let s, let g): m = ["action": "group", "target": s, "value": g]
        }
        // VDO.Ninja reads a numeric target below 100 as a slot number, not a stream ID
        if let t = m["target"] as? String, let n = Int(t), n < 100 { return [:] }
        return m
    }

    var js: String {
        let m = message
        guard !m.isEmpty, let d = try? JSONSerialization.data(withJSONObject: m, options: [.sortedKeys]),
              let s = String(data: d, encoding: .utf8) else { return "" }
        return "processMessage(\(s));"
    }
}


/// The return picture encoded last (GuestReturn.swift): the same buffer is not encoded twice.
struct GuestReturnLastPicture {
    private var last: AnyObject?
    mutating func isNew(_ picture: AnyObject) -> Bool {
        if picture === last { return false }
        last = picture
        return true
    }
    /// The server stopped: the next one has sent nothing yet.
    mutating func forget() { last = nil }
}

/// The local return server's requests (GuestReturn.swift), parsed without the network so malformed requests can
/// be tested (tests/guestcall). Only `GET /<token>/<file>` is answered.
enum GuestReturnRoute: Equatable {
    case page, video, audio, status, notFound
    /// The request line isn't complete yet: read more.
    case incomplete

    /// A request line longer than this is refused (the server reads at most this much).
    static let maxRequest = 8192

    static func parse(_ data: Data, token: String) -> GuestReturnRoute {
        guard let end = data.range(of: Data("\r\n".utf8)) else {
            return data.count >= maxRequest ? .notFound : .incomplete
        }
        guard end.lowerBound - data.startIndex <= maxRequest,
              let line = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return .notFound }
        let parts = line.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", parts[2].hasPrefix("HTTP/") else { return .notFound }
        let path = parts[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let prefix = "/" + token + "/"
        guard token.count >= 16, path.hasPrefix(prefix) else { return .notFound }
        switch path.dropFirst(prefix.count) {
        case "return.html": return .page
        case "video.mjpg": return .video
        case "audio.pcm": return .audio
        case "status.json": return .status
        default: return .notFound
        }
    }
}
