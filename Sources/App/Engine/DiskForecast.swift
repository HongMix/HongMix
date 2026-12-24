import Foundation

/// 3.0.2: how long recording goes on, from everything that writes to the same disks together: recordings, their backup
/// files, MultiCorder, the Replay buffer and delays held on disk. (Each recording counted the whole free space as its
/// own, and the main window used the set bitrate, so the time shown was several times too long.) Plain values in and
/// out: no disk access here, so that tests can run it alone.
struct DiskForecast {
    struct Writer {
        var id: String
        var disk: UInt64                  // disks that share their free space have one number (RecordDisk.spaceID)
        var rate: Double                  // bytes/s
        var most: Double? = nil           // bytes it still grows by at most; nil = no end
        var keepsFree: Double = 0         // it stops growing when the disk has only this much left
        var spill: UInt64? = nil          // where it goes on once the disk is down to `reserve`
        var isRecording = true            // false: Replay and delays use space, but their end is not the end of a recording
    }

    static let longest: Double = 10 * 24 * 3600

    /// Seconds until each recording has no room left (nil = not within `longest`).
    static func ends(_ writers: [Writer], free: [UInt64: Double], reserve: Double) -> [String: Double?] {
        struct Going { var w: Writer; var left: Double; var on: UInt64; var moved = false; var writes = true }
        var going = writers.filter { $0.rate > 0 && free[$0.disk] != nil }.map { Going(w: $0, left: $0.most ?? .infinity, on: $0.disk) }
        var room = free.mapValues { max(0, $0) }
        var out: [String: Double?] = [:]
        for g in going where g.w.isRecording { out[g.w.id] = .some(nil) }
        var t = 0.0
        for _ in 0..<(writers.count * 6 + 8) {
            // what changes at this moment
            for i in going.indices where going[i].writes {
                let have = room[going[i].on] ?? 0
                if !going[i].moved, let s = going[i].w.spill, s != going[i].on, have <= reserve + 1, let other = room[s], other > reserve {
                    going[i].on = s; going[i].moved = true
                } else if going[i].left <= 1 || (!going[i].w.isRecording && have <= going[i].w.keepsFree + 1) {
                    going[i].writes = false
                } else if have <= 1 {
                    going[i].writes = false
                    if going[i].w.isRecording { out[going[i].w.id] = t }
                }
            }
            let now = going.filter(\.writes)
            if !now.contains(where: { $0.w.isRecording }) { break }
            var rate: [UInt64: Double] = [:]
            for g in now { rate[g.on, default: 0] += g.w.rate }
            // until the next change
            var step = longest - t
            for g in now {
                let r = rate[g.on]!, have = room[g.on] ?? 0
                step = min(step, have / r, g.left / g.w.rate)
                if !g.moved, let s = g.w.spill, s != g.on, (room[s] ?? 0) > reserve, have > reserve { step = min(step, (have - reserve) / r) }
                if !g.w.isRecording, have > g.w.keepsFree { step = min(step, (have - g.w.keepsFree) / r) }
            }
            if t + step >= longest - 1 { break }
            t += step
            for (d, r) in rate { room[d] = max(0, (room[d] ?? 0) - r * step) }
            for i in going.indices where going[i].writes { going[i].left -= going[i].w.rate * step }
        }
        return out
    }
}

/// The time left as it is shown: it counts down and follows the estimate slowly, so that busy and quiet pictures do not
/// make it jump; a real change (another recording started, footage deleted) shows at once.
struct SteadyTimeLeft {
    private var shown: Double?, at = 0.0

    mutating func next(_ raw: Double?, at now: Double) -> Double? {
        guard let raw else { shown = nil; return nil }
        guard let s = shown, now > at, now - at < 10 else { shown = raw; at = now; return raw }
        let due = max(0, s - (now - at)), dt = now - at
        at = now
        if raw < due * 0.6 || raw > due * 1.7 || raw < 60 { shown = raw } else { shown = due + (raw - due) * min(1, dt / 20) }
        return shown
    }
}
