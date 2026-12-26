import Foundation

/// Small decisions of the windows, kept apart so they can be tested without one.
enum UIRules {
    /// The Delete-all button asks when something is really lost (on air it asks anyway).
    static func clearAllLoses(hasStore: Bool, events: Int) -> Bool { hasStore || events > 0 }

    /// Lock / hold / nudge row of a delayed channel: without recording only the lock is of use (to unlock).
    static func delayKeyEnabled(isLockKey: Bool, recording: Bool, locked: Bool) -> Bool {
        recording || (isLockKey && locked)
    }

    /// Names of the channels that "the same delay for both" skipped because they are locked.
    static func skippedLocked(_ locked: [Bool]) -> String {
        locked.indices.filter { locked[$0] }.map { $0 == 0 ? "A" : "B" }.joined(separator: ", ")
    }

    /// Deleting a list, playlist or script for good: ask when it holds something.
    static func holdsWork(items: Int) -> Bool { items > 0 }
    static func holdsWork(text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// An input's 3D LUT: file and strength.
struct LUTLook: Equatable {
    var path = "", strength: Float = 1
    var shows: Bool { !path.isEmpty && strength > 0.001 }
    /// The picture changes (a strength without a file, or a file at 0 %, shows nothing).
    func differs(from o: LUTLook) -> Bool { shows || o.shows ? self != o : false }
}

/// Keyboard shortcuts that ask first: they start or stop a recording or a stream, stop NDI / DeckLink, or go to black.
/// Never the emergency key VideoCuePanic, nor a key that runs a macro or script.
enum AirKey {
    enum What { case record, stream, multiCorder, replay, hyperDeck, external, black, me2Black, allBlack }
    struct Ask: Equatable { var what: What, stops: Bool }
    private enum Verb { case start, stop, toggle, black }

    private static let functions: [String: (What, Verb)] = [
        "startrecording": (.record, .start), "stoprecording": (.record, .stop), "startstoprecording": (.record, .toggle),
        "startstreaming": (.stream, .start), "stopstreaming": (.stream, .stop), "startstopstreaming": (.stream, .toggle),
        "startsrtoutput": (.stream, .start), "stopsrtoutput": (.stream, .stop), "startstopsrtoutput": (.stream, .toggle),
        "startmulticorder": (.multiCorder, .start), "stopmulticorder": (.multiCorder, .stop), "startstopmulticorder": (.multiCorder, .toggle),
        "replaystartrecording": (.replay, .start), "replaystoprecording": (.replay, .stop), "replaystartstoprecording": (.replay, .toggle),
        "hyperdeckrecord": (.hyperDeck, .start), "hyperdeckrecordall": (.hyperDeck, .start), "hyperdeckrecordtoggle": (.hyperDeck, .toggle),
        "hyperdeckstop": (.hyperDeck, .stop), "hyperdeckstopall": (.hyperDeck, .stop),
        "stopexternal": (.external, .stop), "startstopexternal": (.external, .toggle),      // only when it stops them (idle = false)
        "fadetoblack": (.black, .black), "ftb": (.black, .black), "masterfadetoblack": (.allBlack, .black),
    ]

    /// The question for `fn` (lowercased), nil = none: another function, nothing would change, or it comes back from black.
    /// `state`: `on` = runs or is black now, `idle` = something would start (black: it can go to black).
    static func ask(_ fn: String, mix: String, state: (What) -> (on: Bool, idle: Bool)) -> Ask? {
        guard let (named, verb) = functions[fn] else { return nil }
        let what = named == .black && mix.trimmingCharacters(in: .whitespaces) == "1" ? What.me2Black : named
        let s = state(what)
        switch verb {
        case .start: return s.idle ? Ask(what: what, stops: false) : nil
        case .stop: return s.on ? Ask(what: what, stops: true) : nil
        case .toggle: return s.on || s.idle ? Ask(what: what, stops: s.on) : nil
        case .black: return s.idle && !s.on ? Ask(what: what, stops: false) : nil
        }
    }
}
