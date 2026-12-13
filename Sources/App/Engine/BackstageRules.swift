import Foundation

/// How often Backstage may restart a HongMix that went away without quitting: at most `limit` times within
/// `window` seconds, so a HongMix that crashes right at launch doesn't loop forever.
struct RelaunchBudget {
    var limit = 3
    var window: TimeInterval = 120
    private var times: [Date] = []

    /// Would `allow` say yes now (without counting it)?
    func wouldAllow(at now: Date) -> Bool {
        times.filter { now.timeIntervalSince($0) < window }.count < limit
    }

    mutating func allow(at now: Date) -> Bool {
        times.removeAll { now.timeIntervalSince($0) >= window }
        guard times.count < limit else { return false }
        times.append(now)
        return true
    }
}

/// 2.9.5: HongMix gone twice within `window` seconds = a crash loop (e.g. one NDI source that trips it at every
/// start). The next start then connects NDI inputs one by one (`NDIStagger`) and records it in Incidents.
struct CrashLoopGuard {
    var window: TimeInterval = 30
    private var last: Date?

    /// Counts one exit; true when the one before was less than `window` ago.
    mutating func noteExit(at now: Date) -> Bool {
        defer { last = now }
        guard let l = last else { return false }
        return now.timeIntervalSince(l) < window
    }

    /// The command-line flag Backstage adds to the restart.
    static let flag = "--stagger-ndi"
}
