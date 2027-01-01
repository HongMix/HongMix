import Foundation
import Combine

// 3.0.8 Mac link: two copies of HongMix joined with a PIN (Tools › Mac Link). The sub Mac stays a full HongMix; per tool
// it chooses whether that tool's window operates this Mac (default) or the main Mac. This file is the contract between
// the link (MacLink.swift) and the tools; it has no network code.
//
//   sub Mac                                                    main Mac
//   window ─ mirror.do ─▶ MacLink.send(tool, name, args) ═══▶ MacToolHost.macCommand ─▶ the same function a click runs
//   window ◀─ MacToolMirror.macApply(state / fast) ◀═════════ MacToolHost.macState / macFast (read on a timer)
//
// Rules every tool keeps:
// - The main Mac is the truth. A mirror never computes a result itself; it shows what the main Mac says.
// - Link down: commands are refused, never queued (`send` returns false); the window keeps the last state, dimmed, says
//   so, and does NOT change to "this Mac" by itself.
// - Cut, streaming, and stopping a recording output are never commands.
// - Everything here is main thread; encoding and decoding happen on the link's queue.

/// The tools a sub Mac can operate on the main Mac.
enum MacTool: String, Codable, CaseIterable, Identifiable {
    case replay, mixer, prompter, talent, videoCue, clips
    /// Not a window: pictures, returned replays and clip files between the Macs (MacMedia.swift). Always "remote" while
    /// connected, never shown in the list of tools.
    case media
    var id: String { rawValue }
    static let windows: [MacTool] = [.replay, .mixer, .prompter, .talent, .videoCue, .clips]
}

/// Main Mac's side of one tool.
@MainActor protocol MacToolHost: AnyObject {
    /// Everything the window shows that changes seldom (settings, lists, names). Asked up to 10×/s while a sub Mac
    /// operates this tool, sent only when it changed. Cheap: value types, no I/O, no locks held.
    func macState() -> any Codable & Sendable
    /// Small, fast values (deck positions, meters): asked 20×/s, sent when changed. nil = this tool has none.
    func macFast() -> (any Codable & Sendable)?
    /// A command from the sub Mac. `body` = the JSON of what the mirror passed. Call `reply` once (nil = done; an error
    /// is shown in the sub Mac's window). Must check its input: numbers can be anything, ids can be gone.
    func macCommand(_ name: String, _ body: Data, reply: @escaping (_ result: Data?, _ error: String?) -> Void)
}
extension MacToolHost { func macFast() -> (any Codable & Sendable)? { nil } }

/// Sub Mac's side of one tool: a copy of the main Mac's state the existing window can show.
@MainActor protocol MacToolMirror: AnyObject {
    func macApply(state: Data)
    func macApply(fast: Data)
    /// true: the main Mac answers; false: the last state stays on screen, nothing can be operated.
    func macLink(up: Bool)
    /// Another main Mac, or none: forget everything the old one sent, unapplied text too.
    func macReset()
}
extension MacToolMirror { func macApply(fast: Data) {}; func macReset() {} }

/// What the tools and windows use of the link.
@MainActor protocol MacLinking: AnyObject, ObservableObject {
    /// The window of this tool operates the main Mac (stays true when the connection drops).
    func isRemote(_ t: MacTool) -> Bool
    func setRemote(_ t: MacTool, _ on: Bool)
    /// Signed in to the main Mac now.
    var connected: Bool { get }
    /// This Mac is a sub Mac that has a main Mac: only then the "this Mac / main Mac" choice is shown.
    var hasMain: Bool { get }
    var mainName: String { get }
    /// false = not sent (no connection).
    @discardableResult func send(_ t: MacTool, _ name: String, _ body: any Encodable & Sendable) -> Bool
    /// With an answer. `done` gets an error text when it could not be done or the link dropped.
    func ask(_ t: MacTool, _ name: String, _ body: any Encodable & Sendable, done: @escaping (_ result: Data?, _ error: String?) -> Void)
    func add(host: MacToolHost, for t: MacTool)
    func add(mirror: MacToolMirror, for t: MacTool)
}
struct MacNoBody: Codable, Sendable {}

/// Large files between the two Macs, next to the commands: own connection, low disk priority, limited speed. After a cut a
/// file waits and goes on where it was. MacLink.shared.
@MainActor protocol MacFileSending: AnyObject {
    /// `tag`: what it is for; the other side has to take that tag (`takeFiles`). `to`: a sub Mac's id when this Mac is the
    /// main Mac (nil = the only one connected); not used on a sub Mac. `progress` 0…1, at most 10×/s. `done` once: nil = it is
    /// there and its hash fits, else what went wrong. nil back = not started, `done` has said why.
    func sendFile(_ url: URL, name: String?, tag: String, to: String?, progress: @escaping (Double) -> Void,
                  done: @escaping (_ error: String?) -> Void) -> MacFileCancelling?
    /// Take files with this tag. `folder` says where (nil = refuse); `from` is the sub Mac's id, "" for the main Mac. The
    /// name is already safe; the file may get a number ("name 2.mov").
    func takeFiles(_ tag: String, folder: @escaping (_ name: String, _ size: Int64, _ from: String) -> URL?, got: @escaping (_ file: URL, _ from: String) -> Void)
}
@MainActor protocol MacFileCancelling: AnyObject {
    /// Stops it; the other Mac deletes what it has. `done` is called with an error text.
    func cancel()
}
