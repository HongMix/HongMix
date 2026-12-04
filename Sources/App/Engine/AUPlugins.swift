import Foundation
import AVFoundation
import AudioToolbox
import CoreAudioKit
import AppKit
import SwiftUI

// Audio Unit plugins on audio strips (inputs, buses, Master).
//
// AudioFX.au holds the slots (which plugin, bypass, its saved state). AUHost keeps one live AUAudioUnit per slot
// (main thread) and builds an AUChain per strip; the render thread runs that chain through AUChainBox, whose lock it
// only *tries* — while the main thread swaps a chain in, that one tick goes without plugins instead of waiting.
// Audio here is 48 kHz interleaved stereo Float32 in blocks of ~800–1600 frames; the units get it deinterleaved
// (the standard AVAudioFormat) in pieces of at most `maxFrames`.

/// One plugin on a strip, saved with the project.
struct AUPluginSlot: Codable, Equatable, Identifiable {
    var id = UUID()
    /// "aufx:lmtr:appl" — component type, subtype, manufacturer (four-char codes).
    var component: String
    var name: String
    var manufacturer = ""
    var bypass = false
    /// The plugin's own settings (AUAudioUnit.fullState as a property list), nil = its defaults.
    var state: Data? = nil

    init(component: String, name: String, manufacturer: String = "") {
        self.component = component
        self.name = name
        self.manufacturer = manufacturer
    }

    private enum K: String, CodingKey { case id, component, name, manufacturer, bypass, state }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        component = try c.decode(String.self, forKey: .component)
        name = (try? c.decode(String.self, forKey: .name)) ?? component
        manufacturer = (try? c.decode(String.self, forKey: .manufacturer)) ?? ""
        bypass = (try? c.decode(Bool.self, forKey: .bypass)) ?? false
        state = try? c.decode(Data.self, forKey: .state)
    }
}

/// Four-char codes ↔ "type:subtype:manufacturer" (pure; tests/audiounits).
enum AUComponentID {
    static func fourCC(_ v: OSType) -> String {
        let b = [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
        return String(bytes: b.map { $0 >= 32 && $0 < 127 ? $0 : 63 }, encoding: .ascii) ?? "????"
    }

    static func code(_ s: Substring) -> OSType? {
        let b = Array(s.utf8)
        guard b.count == 4 else { return nil }
        return b.reduce(0) { ($0 << 8) | OSType($1) }
    }

    static func string(_ d: AudioComponentDescription) -> String {
        "\(fourCC(d.componentType)):\(fourCC(d.componentSubType)):\(fourCC(d.componentManufacturer))"
    }

    static func description(_ s: String) -> AudioComponentDescription? {
        let p = s.split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 3, let t = code(p[0]), let st = code(p[1]), let m = code(p[2]) else { return nil }
        return AudioComponentDescription(componentType: t, componentSubType: st, componentManufacturer: m,
                                         componentFlags: 0, componentFlagsMask: 0)
    }
}

/// A strip's plugins get a deadline per block (pure; tests/audiounits). A miss — late, or still busy with an earlier
/// block — plays that block dry. `limit` misses within `window` blocks trip it, and so does a steady trickle of
/// `rateLimit` within `rateWindow` (2 %): the strip stays dry until reset (the operator reloads). A hung plugin
/// trips within three blocks.
struct AUWatchdog {
    enum Tick { case onTime, late, busy }
    static let limit = 3, window = 50
    static let rateLimit = 10, rateWindow = 500
    private var misses = [Bool](repeating: false, count: AUWatchdog.rateWindow)
    private var at = 0, count = 0, longCount = 0
    private(set) var tripped = false
    /// A CPU spike (start of a recording) can trip a healthy strip: after `calmSeconds` it runs again by itself,
    /// at most `maxAutoRetries` times; that count is forgotten after `forgetSeconds` without a trip.
    static let calmSeconds = 10.0, maxAutoRetries = 3, forgetSeconds = 300.0
    private(set) var trippedAt = 0.0
    private(set) var autoRetries = 0

    /// Records one block at time `now` (seconds); returns whether the strip is tripped now.
    mutating func record(_ t: Tick, now: Double = 0) -> Bool {
        let miss = t != .onTime
        if misses[at] { longCount -= 1 }                                       // leaves the long window
        if misses[(at - Self.window + Self.rateWindow) % Self.rateWindow] { count -= 1 }   // leaves the short one
        misses[at] = miss
        if miss { count += 1; longCount += 1 }
        at = (at + 1) % Self.rateWindow
        if (count >= Self.limit || longCount >= Self.rateLimit) && !tripped { tripped = true; trippedAt = now }
        if !tripped && autoRetries > 0 && now - trippedAt > Self.forgetSeconds { autoRetries = 0 }
        return tripped
    }

    /// Tripped long enough ago: clear it and let the plugins run again (returns true when it did).
    mutating func retryIfCalm(now: Double) -> Bool {
        guard tripped, now - trippedAt >= Self.calmSeconds, autoRetries < Self.maxAutoRetries else { return false }
        clear()
        autoRetries += 1
        return true
    }

    /// The operator reloaded: a clean start, auto retries included.
    mutating func reset() { clear(); autoRetries = 0 }

    private mutating func clear() {
        for i in misses.indices { misses[i] = false }
        count = 0; longCount = 0; tripped = false
    }

    /// How long the mixer waits for a strip's plugins: a quarter of the block, at least 2 ms.
    static func deadline(blockSeconds: Double) -> Double { max(0.002, blockSeconds * 0.25) }
}

/// Click-free switching between two versions of the same block (pure; tests/audiounits).
enum AUFade {
    /// Interleaved stereo: `into` becomes a linear blend from `from` (first frame) to its own signal (last frame).
    static func crossfade(from: UnsafePointer<Float>, into: UnsafeMutablePointer<Float>, frames: Int) {
        guard frames > 1 else { return }
        let step = 1 / Float(frames - 1)
        for i in 0..<frames {
            let t = Float(i) * step
            into[i * 2] = from[i * 2] + (into[i * 2] - from[i * 2]) * t
            into[i * 2 + 1] = from[i * 2 + 1] + (into[i * 2 + 1] - from[i * 2 + 1]) * t
        }
    }

    static let declickFrames = 480     // 10 ms at 48 kHz
    /// Wet → dry without the processed block to blend from: start the dry block at the last wet sample and glide
    /// to the dry signal over 10 ms, so the cut has no step (a level difference stays, but without a click).
    static func declick(_ buf: UnsafeMutablePointer<Float>, frames: Int, fromL: Float, fromR: Float) {
        let n = min(frames, declickFrames)
        guard n > 0 else { return }
        let dl = fromL - buf[0], dr = fromR - buf[1]
        for i in 0..<n {
            let g = 1 - Float(i) / Float(n)
            buf[i * 2] += dl * g
            buf[i * 2 + 1] += dr * g
        }
    }
}

// MARK: - Library (global plugin manager)

/// The effect plugins installed on this Mac, and which of them the strips' menus offer.
final class AUPluginLibrary: ObservableObject {
    static let shared = AUPluginLibrary()

    struct Item: Identifiable, Equatable {
        var id: String            // AUComponentID string
        var name: String
        var manufacturer: String
        var version: String
        var isV3: Bool
    }

    @Published private(set) var items: [Item] = []
    /// Plugins left out of the strips' menus (ids). Saved per Mac.
    @Published var hidden: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "auPluginsHidden") ?? []) {
        didSet { UserDefaults.standard.set(Array(hidden).sorted(), forKey: "auPluginsHidden") }
    }

    var shown: [Item] { items.filter { !hidden.contains($0.id) } }

    func refresh() {
        let mgr = AVAudioUnitComponentManager.shared()
        var out: [Item] = []
        for type in [kAudioUnitType_Effect, kAudioUnitType_MusicEffect] {
            let d = AudioComponentDescription(componentType: type, componentSubType: 0, componentManufacturer: 0,
                                              componentFlags: 0, componentFlagsMask: 0)
            for c in mgr.components(matching: d) {
                let id = AUComponentID.string(c.audioComponentDescription)
                guard !out.contains(where: { $0.id == id }) else { continue }
                out.append(Item(id: id, name: c.name, manufacturer: c.manufacturerName, version: c.versionString,
                                isV3: c.audioComponentDescription.componentFlags & AudioComponentFlags.isV3AudioUnit.rawValue != 0))
            }
        }
        items = out.sorted { ($0.manufacturer, $0.name) < ($1.manufacturer, $1.name) }
    }

    func item(_ id: String) -> Item? { items.first { $0.id == id } }
}

// MARK: - Hosted unit and chain (plugin worker thread)

/// One live plugin: the AUAudioUnit, its render block and buffers. `bypass` and the timing are plain values the
/// worker reads / writes without locks (a torn read only shifts one block).
/// Made off the main thread: every call into the plugin's process (state, parameters, window) is, so a stalled
/// hosting process never blocks switching.
final class AUHostedUnit {
    let slotID: UUID
    let component: String
    let unit: AUAudioUnit
    let render: AURenderBlock
    let latency: Double
    /// Read once while loading; parameters are set through it off the main thread.
    let tree: AUParameterTree?
    /// Wanted (main thread) and what the chain last played: a change is crossfaded over one block. A new unit starts
    /// as "bypassed" so it fades in from dry.
    var bypass = false
    var bypassApplied = true
    /// Worker: the unit's own timeline (continues when the unit moves into a new chain).
    var sampleTime: Double = 0
    /// Main: the plugin's settings as last read (off main) — what a save writes. Starts as the slot's saved state.
    var savedState: Data?
    /// Main: a state read is out (a stalled process doesn't pile up reads).
    var readingState = false
    /// Calls into this plugin's process, one at a time: a stalled process parks one thread per unit, not one per call.
    let calls: DispatchQueue
    /// The plugin's process went away (crash): the chain passes it by. Set on the worker, read on main.
    var dead = false
    /// Render time (worker): seconds and frames since the main thread last read them.
    var busySeconds: Double = 0
    var busyFrames: Int = 0
    /// Shown in the plugin manager / slot menu: share of real time (0.05 = 5 %), updated about once a second.
    var load: Double = 0

    static let maxFrames = 4096
    let inBufs: [UnsafeMutablePointer<Float>]
    let outBufs: [UnsafeMutablePointer<Float>]
    /// Made once (a closure built per render call would allocate on the audio path).
    private(set) var pull: AURenderPullInputBlock!

    init(slotID: UUID, component: String, unit: AUAudioUnit, state: Data?) {
        self.slotID = slotID
        self.component = component
        self.unit = unit
        render = unit.renderBlock
        latency = unit.latency
        tree = unit.parameterTree
        savedState = state
        calls = DispatchQueue(label: "HongMix AU \(component)", qos: .utility)
        inBufs = (0..<2).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: AUHostedUnit.maxFrames) }
        outBufs = (0..<2).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: AUHostedUnit.maxFrames) }
        let inputs = inBufs
        pull = { _, _, frames, _, input in
            // the unit pulls its input: hand it our deinterleaved copy (or point it at it)
            let list = UnsafeMutableAudioBufferListPointer(input)
            let b = UInt32(Int(frames) * MemoryLayout<Float>.size)
            for k in 0..<min(2, list.count) {
                if let d = list[k].mData { memcpy(d, inputs[k], Int(b)) } else { list[k].mData = UnsafeMutableRawPointer(inputs[k]) }
                list[k].mDataByteSize = b
            }
            return noErr
        }
    }

    deinit {
        let u = unit
        calls.async { u.deallocateRenderResources() }     // a call into its process: off main
        (inBufs + outBufs).forEach { $0.deallocate() }
    }
}

/// The plugins of one strip, in order, run on the strip's plugin worker.
final class AUChain {
    let units: [AUHostedUnit]
    private let ablOut = AudioBufferList.allocate(maximumBuffers: 2)
    /// The block before a plugin, for a bypass crossfade.
    private let dry = UnsafeMutablePointer<Float>.allocate(capacity: AUHostedUnit.maxFrames * 2)

    init(_ units: [AUHostedUnit]) { self.units = units }

    /// Whether both chains run any of the same units (then they can't both render one block).
    func shares(_ o: AUChain) -> Bool { units.contains { u in o.units.contains { $0 === u } } }
    deinit { free(ablOut.unsafeMutablePointer); dry.deallocate() }

    /// `buf`: interleaved stereo, `frames` frames, processed in place.
    func process(_ buf: UnsafeMutablePointer<Float>, frames: Int) {
        var done = 0
        while done < frames {
            let n = min(AUHostedUnit.maxFrames, frames - done)
            let base = buf + done * 2
            for u in units where !u.dead {
                let want = u.bypass
                if want == u.bypassApplied {
                    if !want { run(u, base, n) }
                    continue
                }
                // bypass switched: play this block once both ways and blend, so it doesn't click
                memcpy(dry, base, n * 2 * MemoryLayout<Float>.size)
                run(u, base, n)
                if want { AUFade.crossfade(from: base, into: dry, frames: n); memcpy(base, dry, n * 2 * MemoryLayout<Float>.size) }
                else { AUFade.crossfade(from: dry, into: base, frames: n) }
                u.bypassApplied = want
            }
            done += n
        }
    }

    private func run(_ u: AUHostedUnit, _ base: UnsafeMutablePointer<Float>, _ n: Int) {
        let t0 = CACurrentMediaTime()
        let l = u.inBufs[0], r = u.inBufs[1]
        for i in 0..<n { l[i] = base[i * 2]; r[i] = base[i * 2 + 1] }
        let bytes = UInt32(n * MemoryLayout<Float>.size)
        for k in 0..<2 {
            ablOut[k] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(u.outBufs[k]))
        }
        var flags = AudioUnitRenderActionFlags()
        var ts = AudioTimeStamp()
        ts.mSampleTime = u.sampleTime
        ts.mFlags = .sampleTimeValid
        u.sampleTime += Double(n)
        let status = u.render(&flags, &ts, AUAudioFrameCount(n), 0, ablOut.unsafeMutablePointer, u.pull)
        if status == noErr {
            // the unit may answer in its own buffers (mData moved): read from where ablOut points now
            let o0 = ablOut[0].mData?.assumingMemoryBound(to: Float.self) ?? u.outBufs[0]
            let o1 = ablOut.count > 1 ? (ablOut[1].mData?.assumingMemoryBound(to: Float.self) ?? u.outBufs[1]) : o0
            for i in 0..<n { base[i * 2] = o0[i]; base[i * 2 + 1] = o1[i] }
        } else if status == kAudioComponentErr_InstanceInvalidated {
            u.dead = true          // its process crashed: the block stays dry, the main thread offers a reload
        }
        u.busySeconds += CACurrentMediaTime() - t0
        u.busyFrames += n
    }
}

/// A strip's plugins, run on a worker thread of their own so the mixer never waits on a plugin longer than a
/// deadline (AUWatchdog): a plugin that is late, hangs or whose process crashed leaves the block dry instead of
/// stopping the mixer (and with it the video tick). Chain changes are crossfaded over one block.
final class AUChainBox {
    /// Audio Unit plugins are experimental and off by default (Settings › General); off, no chain runs.
    static var enabled = UserDefaults.standard.bool(forKey: "auPluginsExperimental")

    /// Mixer thread: what is left this tick of the time the mixer may wait on plugins, for all strips together.
    /// All plugins share Apple's hosting process: if it stalls, per-strip deadlines would add up over the video tick.
    private static var budget = 0.0
    /// Mixer thread, once per mix: the wait budget for this block (the same quarter block one strip used to get).
    static func beginTick(blockSeconds: Double) { budget = AUWatchdog.deadline(blockSeconds: blockSeconds) }
    /// Below this, a strip isn't started this tick (it plays dry; not counted against it).
    private static let minWait = 0.0005

    private var lock = os_unfair_lock()
    /// Main thread → worker: the next chain (taken with trylock: a busy lock keeps the old chain one more block).
    private var pending: AUChain?
    private var hasPending = false
    /// Chains taken out, released later on the main thread (never freed on the worker or the mixer thread).
    private var retired: [AUChain] = []
    /// Main thread's view of the chain it set.
    private var mainChain: AUChain?
    /// Main thread: bumped by every set, so a delayed set (after a fade-out) that was overtaken is dropped.
    private var generation = 0

    // worker-owned
    private var chain: AUChain?
    /// A swapped-out chain waiting for the lock to be handed to `retired` (the worker only ever tries the lock).
    private var leaving: AUChain?
    private let fadeBuf = UnsafeMutablePointer<Float>.allocate(capacity: AUChainBox.maxFrames * 2)

    // shared with the worker through the semaphores (each side touches `job` only while it owns it)
    static let maxFrames = 8192
    private let job = UnsafeMutablePointer<Float>.allocate(capacity: AUChainBox.maxFrames * 2)
    private var jobFrames = 0
    private let start = DispatchSemaphore(value: 0)
    private let done = DispatchSemaphore(value: 0)
    private var worker: Thread?
    /// Worker → mixer: nothing to do (no chain, nothing pending), so the mixer can skip the hand-off. Written only
    /// under `lock` (by main and worker), so a quick set(nil) + set(c) can't leave it true with a chain waiting;
    /// the mixer reads it without the lock (a stale value costs one block).
    private var idle = true

    // mixer thread
    private var watchdog = AUWatchdog()
    /// The worker still owes the `done` of a block the mixer stopped waiting for.
    private var owesDone = false
    private var lastWasDry = true
    /// Last output sample of the last processed block (to glide from when a block has to play dry).
    private var lastL: Float = 0, lastR: Float = 0
    /// Mixer → main: blocks this strip played dry while it had plugins (late, hung, tripped or out of budget).
    /// Plain counters read and cleared on main: a lost increment only shifts one second's share.
    private var dryBlocks = 0, allBlocks = 0

    /// Main, about once a second: (dry blocks, all blocks) since the last call.
    func takeDryCount() -> (dry: Int, all: Int) {
        let r = (dryBlocks, allBlocks)
        dryBlocks = 0; allBlocks = 0
        return r
    }
    /// Main → mixer: clear the watchdog (operator reloaded the strip's plugins).
    private var resetRequested = false
    /// Mixer → main: the strip's plugins were skipped for being too slow or hung.
    private(set) var tripped = false

    deinit {
        start.signal()          // the worker holds only a weak reference: it wakes, finds nil and ends
        retired.removeAll()
        job.deallocate(); fadeBuf.deallocate()
    }

    func set(_ c: AUChain?) {
        dispatchPrecondition(condition: .onQueue(.main))
        generation += 1
        mainChain = c
        if c != nil, worker == nil { startWorker() }
        os_unfair_lock_lock(&lock)
        if hasPending, let p = pending { retired.append(p) }   // never reached the worker
        pending = c
        hasPending = true
        idle = false
        os_unfair_lock_unlock(&lock)
        // a block may still be inside the old chain: let it go a moment later
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.dropRetired() }
    }

    /// Main thread: set `c` after `delay` unless another set came first (plugins fade out meanwhile); `before`
    /// runs just before the swap.
    /// shortcut: assumes the bypass fade played within `delay` (a few blocks); if the strip was dry meanwhile the
    /// swap is a plain cut, which is what a dry strip does anyway. Upgrade: let the worker report bypassApplied.
    func set(_ c: AUChain?, after delay: Double, before: @escaping () -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        generation += 1
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.generation == g else { return }
            before()
            self.set(c)
        }
    }

    /// Main thread: the chain it set last.
    var current: AUChain? {
        dispatchPrecondition(condition: .onQueue(.main))
        return mainChain
    }

    /// Main thread: run the plugins again after the watchdog skipped them.
    func resetWatchdog() { resetRequested = true; tripped = false }

    private func dropRetired() {
        var old: [AUChain] = []
        old.reserveCapacity(16)
        os_unfair_lock_lock(&lock)
        swap(&old, &retired)        // no allocation while the worker may be trying the lock
        os_unfair_lock_unlock(&lock)
        old.removeAll()      // released here, on the main thread
    }

    private func startWorker() {
        retired.reserveCapacity(16)     // before the worker exists; dropRetired hands back a reserved array
        let start = self.start, done = self.done
        weak var box = self
        // shortcut: a plugin that never returns keeps this thread forever (the strip is skipped); one thread per strip with plugins
        let t = Thread {
            // real-time like the render thread: an ordinary thread is scheduled late in a CPU spike and trips the strip
            var tb = mach_timebase_info_data_t()
            mach_timebase_info(&tb)
            SwitcherEngine.makeRealtime(frameNs: 1e9 / 60, tb: tb)   // shortcut: assumes a 60 fps tick; a slower tick only gives it more room
            while true {
                start.wait()
                guard let b = box else { return }
                b.work()
                done.signal()
            }
        }
        t.name = "HongMix AU plugins"
        t.qualityOfService = .userInteractive
        worker = t
        t.start()
    }

    /// Worker: one block, `job` in place. Real-time: only ever tries the lock (main may hold it in set()).
    private func work() {
        let n = jobFrames
        var old: AUChain?
        var swapped = false
        if os_unfair_lock_trylock(&lock) {
            if leaving == nil, hasPending {
                old = chain
                chain = pending
                pending = nil
                hasPending = false
                swapped = true
            }
            // a busy lock leaves idle as main set it (false): one more hand-off, never a lost chain
            idle = chain == nil && !hasPending
            os_unfair_lock_unlock(&lock)
        }
        if swapped, let o = old, let c = chain, o.shares(c) {
            // same units in both: a unit renders each block once, so only the new chain plays; plugins new in it fade
            // in by themselves (they start bypassed), removed or moved ones were bypassed before the swap (AUHost.rebuild)
            c.process(job, frames: n)
        } else if swapped {
            // old and new chain on the same block, blended: no gap, no click (nil = dry)
            memcpy(fadeBuf, job, n * 2 * MemoryLayout<Float>.size)
            old?.process(fadeBuf, frames: n)
            chain?.process(job, frames: n)
            AUFade.crossfade(from: fadeBuf, into: job, frames: n)
        } else {
            chain?.process(job, frames: n)
        }
        if swapped { leaving = old }
        // released on main later, never here; the next swap waits until it is handed over
        if leaving != nil, os_unfair_lock_trylock(&lock) {
            retired.append(leaving!)       // capacity reserved in startWorker: no allocation
            leaving = nil
            os_unfair_lock_unlock(&lock)
        }
    }

    /// Mixer thread: `buf` interleaved stereo, processed in place, never waiting longer than the deadline.
    func process(_ buf: UnsafeMutablePointer<Float>, frames: Int) {
        guard worker != nil, frames > 0, frames <= Self.maxFrames else { return }
        // switched off: keep handing blocks over (tripped or not) until the worker let its chain go (crossfaded
        // to dry), so the units are released now instead of at the next launch
        let off = !Self.enabled
        if off && idle { lastWasDry = true; return }
        if resetRequested { watchdog.reset(); resetRequested = false }
        if owesDone {
            // the worker is still on a block we gave up on: a hung plugin keeps this strip dry
            guard done.wait(timeout: .now()) == .success else {
                allBlocks += 1
                tripped = watchdog.record(.busy, now: CACurrentMediaTime())
                playDry(buf, frames); return
            }
            owesDone = false
        }
        if idle { lastWasDry = true; return }
        allBlocks += 1
        let now = CACurrentMediaTime()
        if watchdog.tripped && !off {
            guard watchdog.retryIfCalm(now: now) else { playDry(buf, frames); return }
            tripped = false
        }
        let own = AUWatchdog.deadline(blockSeconds: Double(frames) / AUHost.sampleRate)
        let wait = min(own, Self.budget)
        guard wait >= Self.minWait else { playDry(buf, frames); return }    // other strips used up this tick
        memcpy(job, buf, frames * 2 * MemoryLayout<Float>.size)
        jobFrames = frames
        start.signal()
        let ok = done.wait(timeout: .now() + wait) == .success
        Self.budget -= CACurrentMediaTime() - now
        guard ok else {
            owesDone = true
            // only a strip that had its whole own deadline counts the miss (a short wait is the neighbours' fault)
            if wait >= own { tripped = watchdog.record(.late, now: now) }
            playDry(buf, frames)
            return
        }
        _ = watchdog.record(.onTime, now: now)
        if lastWasDry { AUFade.crossfade(from: buf, into: job, frames: frames) }   // back from dry: blend in
        memcpy(buf, job, frames * 2 * MemoryLayout<Float>.size)
        lastWasDry = false
        lastL = buf[(frames - 1) * 2]; lastR = buf[(frames - 1) * 2 + 1]
    }

    /// This block plays dry; coming from processed blocks it glides from the last processed sample (no click).
    private func playDry(_ buf: UnsafeMutablePointer<Float>, _ frames: Int) {
        if !lastWasDry { AUFade.declick(buf, frames: frames, fromL: lastL, fromR: lastR) }
        lastWasDry = true
        dryBlocks += 1
    }
}

// MARK: - Host (main thread)

final class AUHost: ObservableObject {
    static let shared = AUHost()
    /// Every call into a plugin's process (load, state, parameters, window, release) runs here, never on main: a
    /// stalled hosting process then holds up this queue's threads, not switching.
    static let pluginQueue = DispatchQueue(label: "HongMix AU calls", qos: .utility, attributes: .concurrent)

    /// Live units by slot id (a slot keeps its unit while it stays on its strip).
    private var units: [UUID: AUHostedUnit] = [:]
    /// Slots being instantiated (async).
    private var pending: Set<UUID> = []
    /// Per strip box: the slots it should run. Weak: a removed input's box goes, and its plugins with it.
    private struct Want { weak var box: AUChainBox?; var slots: [AUPluginSlot] }
    private var wanted: [ObjectIdentifier: Want] = [:]
    /// Errors per slot (shown in the menu), e.g. "no stereo".
    @Published private(set) var errors: [UUID: String] = [:]
    /// Load per slot (share of real time), refreshed once a second.
    @Published private(set) var loads: [UUID: Double] = [:]
    /// Share of the strip's blocks that played dry in the last second (late, hung, tripped, out of budget), per slot.
    @Published private(set) var dryShare: [UUID: Double] = [:]
    private var meter: Timer?
    private var meterTicks = 0
    private var lastDryLog = -1e9
    private var invalidation: NSObjectProtocol?

    static let sampleRate = 48000.0

    init() {
        // a plugin's process crashed (all plugins share Apple's hosting process): mark them, the strips go dry
        invalidation = NotificationCenter.default.addObserver(
            forName: Notification.Name(rawValue: kAudioComponentInstanceInvalidationNotification as String),
            object: nil, queue: .main) { [weak self] note in
            let au = (note.object as AnyObject?) ?? (note.userInfo?["AUAudioUnit"] as AnyObject?)
            self?.units.values.filter { $0.unit === au }.forEach { $0.dead = true }
            self?.checkHealth()
        }
    }

    /// The strip's plugins changed (or a project loaded): keep units that stay, make new ones, drop removed ones.
    func sync(_ box: AUChainBox, _ slots: [AUPluginSlot]) {
        dispatchPrecondition(condition: .onQueue(.main))
        let key = ObjectIdentifier(box)
        let old = wanted[key]?.box === box ? (wanted[key]?.slots ?? []) : []
        if slots.isEmpty { wanted[key] = nil } else { wanted[key] = Want(box: box, slots: slots) }
        guard AUChainBox.enabled else {          // off: no plugin loaded, nothing runs (slots stay saved)
            if box.current != nil { box.set(nil) }
            dropUnused()
            return
        }
        for s in slots where units[s.id] == nil && !pending.contains(s.id) && errors[s.id] == nil { instantiate(s) }
        // bypass only: flip it on the live unit, no new chain
        for s in slots { units[s.id]?.bypass = s.bypass }
        if old.map({ $0.id }) != slots.map({ $0.id }) || (box.current?.units.count ?? 0) != slots.filter({ units[$0.id] != nil }).count {
            rebuild(box, slots)
        }
        dropUnused()
        startMeter()
    }

    func unit(_ slotID: UUID) -> AUHostedUnit? { units[slotID] }

    /// Settings › General switch: on loads the strips' plugins, off drops every one of them.
    func setEnabled(_ on: Bool) {
        dispatchPrecondition(condition: .onQueue(.main))
        UserDefaults.standard.set(on, forKey: "auPluginsExperimental")
        AUChainBox.enabled = on
        for w in Array(wanted.values) { if let b = w.box { sync(b, w.slots) } }
        dropUnused()
    }

    private func rebuild(_ box: AUChainBox, _ slots: [AUPluginSlot]) {
        let list = slots.compactMap { units[$0.id] }
        let next = list.isEmpty ? nil : AUChain(list)
        // the worker can't blend old and new when they share units: bypass the leaving plugins first (crossfaded
        // over one block) and swap once that played; on a reorder that is the whole chain (a short dip to dry)
        guard let next, let cur = box.current, cur.shares(next) else { box.set(next); return }
        let kept = cur.units.filter { u in list.contains { $0 === u } }
        let reordered = !kept.elementsEqual(list.filter { u in kept.contains { $0 === u } }, by: ===)
        let fade = reordered ? cur.units : cur.units.filter { u in !list.contains { $0 === u } }
        guard fade.contains(where: { !$0.bypassApplied && !$0.dead }) else { box.set(next); return }
        fade.forEach { $0.bypass = true }
        box.set(next, after: 0.15) { [weak self] in
            // the kept ones come back in the new order, crossfaded from dry
            for s in slots { self?.units[s.id]?.bypass = s.bypass }
        }
    }

    private func instantiate(_ s: AUPluginSlot) {
        guard let desc = AUComponentID.description(s.component) else { errors[s.id] = L("플러그인 ID를 읽을 수 없음"); return }
        if AVAudioUnitComponentManager.shared().components(matching: desc).isEmpty {
            errors[s.id] = L("이 맥에 설치되어 있지 않음")
            AppLog.warn("Audio Unit '\(s.name)' (\(s.component)) is not installed on this Mac: its strip plays without it")
            return
        }
        pending.insert(s.id)
        let fail: (String) -> Void = { msg in
            DispatchQueue.main.async { self.pending.remove(s.id); if AUChainBox.enabled { self.errors[s.id] = msg } }
        }
        // out of process: a crashing plugin takes down Apple's hosting process, not HongMix
        AUAudioUnit.instantiate(with: desc, options: [.loadOutOfProcess]) { au, err in
            Self.pluginQueue.async {
                guard let au else { fail(err?.localizedDescription ?? L("플러그인을 열 수 없음 (설치되어 있나요?)")); return }
                // only out of process: inside HongMix a crashing plugin would take the show down with it
                guard !au.isLoadedInProcess else {
                    AppLog.warn("Audio Unit \(s.name) refused: it can only run inside HongMix (no out-of-process hosting)")
                    fail(L("HongMix 밖에서 실행할 수 없는 플러그인 — 사용하지 않음"))
                    return
                }
                do {
                    let fmt = AVAudioFormat(standardFormatWithSampleRate: AUHost.sampleRate, channels: 2)!
                    if au.inputBusses.count > 0 { try au.inputBusses[0].setFormat(fmt); au.inputBusses[0].isEnabled = true }
                    au.outputBusses[0].isEnabled = true
                    try au.outputBusses[0].setFormat(fmt)
                    au.maximumFramesToRender = AUAudioFrameCount(AUHostedUnit.maxFrames)
                    if let st = s.state, let plist = try? PropertyListSerialization.propertyList(from: st, format: nil) as? [String: Any] {
                        au.fullState = plist
                    }
                    try au.allocateRenderResources()
                } catch {
                    fail(L("스테레오(48 kHz)로 쓸 수 없는 플러그인"))
                    return
                }
                let u = AUHostedUnit(slotID: s.id, component: s.component, unit: au, state: s.state)
                DispatchQueue.main.async {
                    self.pending.remove(s.id)
                    guard AUChainBox.enabled else { return }    // switched off while it loaded: let it go
                    u.bypass = s.bypass
                    self.units[s.id] = u
                    // put it into every strip that wants it
                    for (_, w) in self.wanted where w.slots.contains(where: { $0.id == s.id }) { if let b = w.box { self.rebuild(b, w.slots) } }
                }
            }
        }
    }

    private func dropUnused() {
        wanted = wanted.filter { $0.value.box != nil }
        let live = AUChainBox.enabled ? Set(wanted.values.flatMap { $0.slots.map(\.id) }) : []
        for id in units.keys where !live.contains(id) {
            let u = units.removeValue(forKey: id)
            AUEditorWindows.close(id)
            // release after the chains that may still hold it were dropped
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { _ = u }
        }
        for id in errors.keys where !live.contains(id) { errors[id] = nil }
    }

    /// Copies every live plugin's last read state into the slots (project save / autosave). No call into the
    /// plugin's process here: the state is read off main every few seconds and when its window closes.
    func withStates(_ slots: [AUPluginSlot]) -> [AUPluginSlot] {
        slots.map { s in var s = s; if let d = units[s.id]?.savedState { s.state = d }; return s }
    }

    /// Reads a plugin's settings off main into `savedState`. Skips crashed or skipped plugins and one whose
    /// previous read hasn't come back (a stalled process).
    func refreshState(_ slotID: UUID) {
        guard let u = units[slotID], !u.dead, !u.readingState, !trippedSlots.contains(slotID) else { return }
        u.readingState = true
        u.calls.async {
            let d = u.unit.fullState.flatMap { try? PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0) }
            DispatchQueue.main.async { u.readingState = false; if let d { u.savedState = d } }
        }
    }

    private var trippedSlots: Set<UUID> {
        Set(wanted.values.filter { $0.box?.tripped == true }.flatMap { $0.slots.map(\.id) })
    }

    private func startMeter() {
        guard meter == nil else { return }
        meter = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            var l: [UUID: Double] = [:]
            for (id, u) in self.units {
                let secs = u.busySeconds, frames = u.busyFrames
                u.busySeconds = 0; u.busyFrames = 0
                u.load = frames > 0 ? secs / (Double(frames) / AUHost.sampleRate) : 0
                l[id] = u.load
            }
            if l != self.loads { self.loads = l }
            var d: [UUID: Double] = [:]
            for w in self.wanted.values {
                guard let b = w.box else { continue }
                let c = b.takeDryCount()
                let share = c.all > 0 ? Double(c.dry) / Double(c.all) : 0
                if share > 0, share < 1, CACurrentMediaTime() - self.lastDryLog > 60 {
                    self.lastDryLog = CACurrentMediaTime()
                    AppLog.warn("Audio Unit strip played \(c.dry) of \(c.all) blocks dry in the last second (plugins late or out of budget)")
                }
                for s in w.slots { d[s.id] = share }
            }
            if d != self.dryShare { self.dryShare = d }
            self.meterTicks += 1
            // shortcut: a save can miss the last ≤5 s of changes in a plugin window still open; closing it reads at once
            if self.meterTicks % 5 == 0 { self.units.keys.forEach(self.refreshState) }
            self.checkHealth()
            self.dropUnused()      // plugins of removed inputs
            if self.units.isEmpty { self.meter?.invalidate(); self.meter = nil }
        }
    }

    /// Crashed plugins and strips the watchdog skipped: shown on the slots until the operator reloads.
    private func checkHealth() {
        for (id, u) in units where u.dead && errors[id] == nil {
            errors[id] = L("플러그인이 멈춤 (크래시) — 다시 불러오기")
            AppLog.warn("Audio Unit \(u.component) stopped (its process crashed): strip plays dry until reload")
        }
        for w in wanted.values {
            guard let b = w.box, b.tripped else { continue }
            for s in w.slots where errors[s.id] == nil {
                errors[s.id] = L("너무 느림 — 건너뜀, 다시 불러오기")
                AppLog.warn("Audio Unit \(s.name) skipped: missed its deadline \(AUWatchdog.limit)× (too slow or hung), strip plays dry until reload")
            }
        }
    }

    /// Reload a strip's plugins after a crash, a skip or a missing install: fresh units, watchdog cleared.
    func reload(_ slotID: UUID) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let w = wanted.values.first(where: { $0.slots.contains { $0.id == slotID } }), let box = w.box else { return }
        for s in w.slots {
            errors[s.id] = nil
            if let u = units[s.id], u.dead || box.tripped {
                units[s.id] = nil
                AUEditorWindows.close(s.id)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { _ = u }
            }
        }
        box.resetWatchdog()
        rebuild(box, w.slots)
        sync(box, w.slots)
    }

    /// Slots whose plugin isn't installed on this Mac (pre-show check).
    static func missing(_ slots: [AUPluginSlot]) -> [AUPluginSlot] {
        slots.filter { s in
            guard let d = AUComponentID.description(s.component) else { return true }
            return AVAudioUnitComponentManager.shared().components(matching: d).isEmpty
        }
    }

    // MARK: Parameters (API)

    /// Sets a parameter by its identifier, display name or address. Returns an error text, nil = done.
    func setParameter(_ slotID: UUID, _ key: String, _ value: Float) -> String? {
        guard let u = units[slotID], let tree = u.tree else { return "Plugin not loaded" }
        let k = key.lowercased()
        guard let p = tree.allParameters.first(where: {
            $0.identifier.lowercased() == k || $0.displayName.lowercased() == k || String($0.address) == key
        }) else { return "Parameter not found: " + tree.allParameters.map(\.identifier).joined(separator: ", ") }
        let v = max(p.minValue, min(p.maxValue, value))
        u.calls.async {
            p.value = v
            DispatchQueue.main.async { self.refreshState(slotID) }
        }
        return nil
    }
}

// MARK: - Editor windows

/// A plugin's own window (its view controller), or a list of its parameters when it has none.
enum AUEditorWindows {
    private static var windows: [UUID: NSWindow] = [:]

    private static var closeObservers: [UUID: NSObjectProtocol] = [:]

    static func open(_ slotID: UUID, title: String) {
        if let w = windows[slotID] { w.makeKeyAndOrderFront(nil); return }
        guard let u = AUHost.shared.unit(slotID) else { return }
        u.calls.async {        // asks the plugin's process: off main
            u.unit.requestViewController { vc in
                DispatchQueue.main.async {
                    guard windows[slotID] == nil else { return }
                    let content: NSViewController = vc ?? NSHostingController(rootView: AUGenericEditor(tree: u.tree, calls: u.calls))
                    let w = NSWindow(contentViewController: content)
                    w.title = title
                    w.styleMask.insert(.closable)
                    w.isReleasedWhenClosed = false
                    if vc == nil { w.setContentSize(NSSize(width: 420, height: 360)) }
                    windows[slotID] = w
                    // what was set in the window is read for the next save when it closes
                    closeObservers[slotID] = NotificationCenter.default.addObserver(
                        forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in AUHost.shared.refreshState(slotID) }
                    w.makeKeyAndOrderFront(nil)
                }
            }
        }
    }

    static func close(_ slotID: UUID) {
        if let o = closeObservers.removeValue(forKey: slotID) { NotificationCenter.default.removeObserver(o) }
        windows.removeValue(forKey: slotID)?.close()
    }
}

/// Plugins without their own window: one slider per parameter.
struct AUGenericEditor: View {
    let tree: AUParameterTree?
    let calls: DispatchQueue
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach((tree?.allParameters ?? []), id: \.address) { p in
                    AUParamRow(param: p, calls: calls)
                }
            }
            .padding(14)
        }
    }
}

private struct AUParamRow: View {
    let param: AUParameter
    let calls: DispatchQueue
    @ViewState private var value: Float = 0
    init(param: AUParameter, calls: DispatchQueue) { self.param = param; self.calls = calls }
    var body: some View {
        HStack {
            Text(param.displayName).frame(width: 140, alignment: .leading).lineLimit(1)
            // the value goes to the plugin's process off main; shown from our own copy (no round trip per redraw)
            Slider(value: Binding(get: { value }, set: { v in value = v; calls.async { param.value = v } }),
                   in: param.minValue...max(param.minValue + 0.0001, param.maxValue))
            Text(String(format: "%.2f", value) + (param.unitName.map { " " + $0 } ?? "")).monospacedDigit()
                .frame(width: 70, alignment: .trailing).lineLimit(1)
        }
        .onAppear { value = param.value }
    }
}

// MARK: - Plugin manager window

/// Plugins › Manage: every installed effect plugin with a checkbox (offered in the strips' menus or not), and the
/// plugins in use with their load (share of real time) and latency.
enum AUPluginManagerWindow {
    private static var window: NSWindow?

    static func show() {
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentViewController: NSHostingController(rootView: AUPluginManagerView()))
        w.title = L("Audio Unit 플러그인")
        w.appearance = NSAppearance(named: .darkAqua)      // as the rest of HongMix
        w.styleMask.insert([.closable, .resizable])
        w.isReleasedWhenClosed = false
        w.setContentSize(NSSize(width: 620, height: 560))
        window = w
        w.makeKeyAndOrderFront(nil)
    }
}

struct AUPluginManagerView: View {
    @ObservedObject private var library = AUPluginLibrary.shared
    @ObservedObject private var host = AUHost.shared
    @ViewState private var search = ""

    private var filtered: [AUPluginLibrary.Item] {
        search.isEmpty ? library.items : library.items.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.manufacturer.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField(L("검색"), text: $search).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                Spacer()
                Text(Lf("%@개 설치됨 · %@개 메뉴에 표시", "\(library.items.count)", "\(library.shown.count)"))
                    .font(.caption).foregroundColor(.secondary)
                Button(L("다시 검색")) { library.refresh() }
            }
            List {
                ForEach(filtered) { item in
                    HStack(spacing: 8) {
                        Toggle("", isOn: Binding(get: { !library.hidden.contains(item.id) },
                                                 set: { v in if v { library.hidden.remove(item.id) } else { library.hidden.insert(item.id) } }))
                            .labelsHidden().toggleStyle(.checkbox)
                        Text(item.name).lineLimit(1)
                        Text(item.manufacturer).foregroundColor(.secondary).lineLimit(1)
                        Spacer()
                        Text((item.isV3 ? "AUv3 " : "AU ") + item.version).font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            .frame(minHeight: 260)
            let inUse = host.loads.keys.compactMap { id in host.unit(id).map { (id, $0) } }
            if !inUse.isEmpty {
                Text(L("사용 중")).font(.headline)
                ForEach(inUse, id: \.0) { id, u in
                    HStack {
                        Text(library.item(u.component)?.name ?? u.component).lineLimit(1)
                        Spacer()
                        Text(String(format: "CPU %.1f%%", (host.loads[id] ?? 0) * 100)).monospacedDigit()
                            .foregroundColor((host.loads[id] ?? 0) > 0.25 ? .orange : .secondary)
                        Text(String(format: L("지연 %.1f ms"), u.latency * 1000)).monospacedDigit().foregroundColor(.secondary)
                        Button(L("창")) { AUEditorWindows.open(id, title: library.item(u.component)?.name ?? u.component) }
                    }
                    .font(.caption)
                }
            }
            Text(L("CPU = 실시간 대비 처리 시간 (100% = 한 프레임 전체). 체크를 끄면 채널의 FX 메뉴에 나오지 않습니다. 플러그인의 지연은 보정하지 않습니다."))
                .font(.caption).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .onAppear { if library.items.isEmpty { library.refresh() } }
    }
}
