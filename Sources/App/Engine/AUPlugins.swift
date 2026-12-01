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

// MARK: - Hosted unit and chain (render thread)

/// One live plugin: the AUAudioUnit, its render block and buffers. `bypass` and the timing are plain values the
/// render thread reads / writes without locks (a torn read only shifts one tick).
final class AUHostedUnit {
    let slotID: UUID
    let component: String
    let unit: AUAudioUnit
    let render: AURenderBlock
    let latency: Double
    var bypass = false
    /// Render time (render thread): seconds and frames since the main thread last read them.
    var busySeconds: Double = 0
    var busyFrames: Int = 0
    /// Shown in the plugin manager / slot menu: share of real time (0.05 = 5 %), updated about once a second.
    var load: Double = 0

    static let maxFrames = 4096
    let inBufs: [UnsafeMutablePointer<Float>]
    let outBufs: [UnsafeMutablePointer<Float>]
    /// Made once (a closure built per render call would allocate on the render thread).
    private(set) var pull: AURenderPullInputBlock!

    init(slotID: UUID, component: String, unit: AUAudioUnit) {
        self.slotID = slotID
        self.component = component
        self.unit = unit
        render = unit.renderBlock
        latency = unit.latency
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
        unit.deallocateRenderResources()
        (inBufs + outBufs).forEach { $0.deallocate() }
    }
}

/// The plugins of one strip, in order, run on the render thread.
final class AUChain {
    let units: [AUHostedUnit]
    private var sampleTime: Double = 0
    private let ablOut = AudioBufferList.allocate(maximumBuffers: 2)

    init(_ units: [AUHostedUnit]) { self.units = units }
    deinit { free(ablOut.unsafeMutablePointer) }

    /// `buf`: interleaved stereo, `frames` frames, processed in place.
    func process(_ buf: UnsafeMutablePointer<Float>, frames: Int) {
        var done = 0
        while done < frames {
            let n = min(AUHostedUnit.maxFrames, frames - done)
            let base = buf + done * 2
            for u in units where !u.bypass { run(u, base, n) }
            done += n
            sampleTime += Double(n)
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
        ts.mSampleTime = sampleTime
        ts.mFlags = .sampleTimeValid
        let status = u.render(&flags, &ts, AUAudioFrameCount(n), 0, ablOut.unsafeMutablePointer, u.pull)
        if status == noErr {
            // the unit may answer in its own buffers (mData moved): read from where ablOut points now
            let o0 = ablOut[0].mData?.assumingMemoryBound(to: Float.self) ?? u.outBufs[0]
            let o1 = ablOut.count > 1 ? (ablOut[1].mData?.assumingMemoryBound(to: Float.self) ?? u.outBufs[1]) : o0
            for i in 0..<n { base[i * 2] = o0[i]; base[i * 2 + 1] = o1[i] }
        }
        u.busySeconds += CACurrentMediaTime() - t0
        u.busyFrames += n
    }
}

/// A strip's current chain. The main thread sets it (under the lock); the render thread only tries the lock.
final class AUChainBox {
    private var lock = os_unfair_lock()
    private var chain: AUChain?
    /// Chains taken out, released later on the main thread (never freed on the render thread).
    private var retired: [AUChain] = []

    func set(_ c: AUChain?) {
        os_unfair_lock_lock(&lock)
        if let old = chain { retired.append(old) }
        chain = c
        os_unfair_lock_unlock(&lock)
        // a render tick may still be inside the old chain: let it go a moment later
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.dropRetired() }
    }

    private func dropRetired() {
        os_unfair_lock_lock(&lock)
        let old = retired
        retired.removeAll()
        os_unfair_lock_unlock(&lock)
        _ = old      // released here, on the main thread
    }

    /// Main thread. Only the main thread writes `chain`, so it reads it without the lock: taking the lock
    /// here on every fader step made the render thread's trylock miss and skip the plugins for a block.
    var current: AUChain? {
        dispatchPrecondition(condition: .onQueue(.main))
        return chain
    }

    /// Render thread.
    func process(_ buf: UnsafeMutablePointer<Float>, frames: Int) {
        guard os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }
        chain?.process(buf, frames: frames)
    }
}

// MARK: - Host (main thread)

final class AUHost: ObservableObject {
    static let shared = AUHost()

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
    private var meter: Timer?

    static let sampleRate = 48000.0

    /// The strip's plugins changed (or a project loaded): keep units that stay, make new ones, drop removed ones.
    func sync(_ box: AUChainBox, _ slots: [AUPluginSlot]) {
        dispatchPrecondition(condition: .onQueue(.main))
        let key = ObjectIdentifier(box)
        let old = wanted[key]?.box === box ? (wanted[key]?.slots ?? []) : []
        if slots.isEmpty { wanted[key] = nil } else { wanted[key] = Want(box: box, slots: slots) }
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

    private func rebuild(_ box: AUChainBox, _ slots: [AUPluginSlot]) {
        let list = slots.compactMap { units[$0.id] }
        box.set(list.isEmpty ? nil : AUChain(list))
    }

    private func instantiate(_ s: AUPluginSlot) {
        guard let desc = AUComponentID.description(s.component) else { errors[s.id] = L("플러그인 ID를 읽을 수 없음"); return }
        pending.insert(s.id)
        AUAudioUnit.instantiate(with: desc, options: []) { [weak self] au, err in
            DispatchQueue.main.async {
                guard let self else { return }
                self.pending.remove(s.id)
                guard let au else {
                    self.errors[s.id] = err?.localizedDescription ?? L("플러그인을 열 수 없음 (설치되어 있나요?)")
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
                    self.errors[s.id] = L("스테레오(48 kHz)로 쓸 수 없는 플러그인")
                    return
                }
                let u = AUHostedUnit(slotID: s.id, component: s.component, unit: au)
                u.bypass = s.bypass
                self.units[s.id] = u
                // put it into every strip that wants it
                for (_, w) in self.wanted where w.slots.contains(where: { $0.id == s.id }) { if let b = w.box { self.rebuild(b, w.slots) } }
            }
        }
    }

    private func dropUnused() {
        wanted = wanted.filter { $0.value.box != nil }
        let live = Set(wanted.values.flatMap { $0.slots.map(\.id) })
        for id in units.keys where !live.contains(id) {
            let u = units.removeValue(forKey: id)
            AUEditorWindows.close(id)
            // release after the chains that may still hold it were dropped
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { _ = u }
        }
        for id in errors.keys where !live.contains(id) { errors[id] = nil }
    }

    /// The plugins' current settings, to save into the slots (project save / autosave).
    func state(_ slotID: UUID) -> Data? {
        guard let st = units[slotID]?.unit.fullState else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: st, format: .binary, options: 0)
    }

    /// Copies every live plugin's state into the slots (returns the slots with fresh state).
    func withStates(_ slots: [AUPluginSlot]) -> [AUPluginSlot] {
        slots.map { s in var s = s; if let d = state(s.id) { s.state = d }; return s }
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
            self.dropUnused()      // plugins of removed inputs
            if self.units.isEmpty { self.meter?.invalidate(); self.meter = nil }
        }
    }

    // MARK: Parameters (API)

    /// Sets a parameter by its identifier, display name or address. Returns an error text, nil = done.
    func setParameter(_ slotID: UUID, _ key: String, _ value: Float) -> String? {
        guard let tree = units[slotID]?.unit.parameterTree else { return "Plugin not loaded" }
        let k = key.lowercased()
        guard let p = tree.allParameters.first(where: {
            $0.identifier.lowercased() == k || $0.displayName.lowercased() == k || String($0.address) == key
        }) else { return "Parameter not found: " + tree.allParameters.map(\.identifier).joined(separator: ", ") }
        p.value = max(p.minValue, min(p.maxValue, value))
        return nil
    }
}

// MARK: - Editor windows

/// A plugin's own window (its view controller), or a list of its parameters when it has none.
enum AUEditorWindows {
    private static var windows: [UUID: NSWindow] = [:]

    static func open(_ slotID: UUID, title: String) {
        if let w = windows[slotID] { w.makeKeyAndOrderFront(nil); return }
        guard let u = AUHost.shared.unit(slotID) else { return }
        u.unit.requestViewController { vc in
            DispatchQueue.main.async {
                let content: NSViewController = vc ?? NSHostingController(rootView: AUGenericEditor(unit: u.unit))
                let w = NSWindow(contentViewController: content)
                w.title = title
                w.styleMask.insert(.closable)
                w.isReleasedWhenClosed = false
                if vc == nil { w.setContentSize(NSSize(width: 420, height: 360)) }
                windows[slotID] = w
                w.makeKeyAndOrderFront(nil)
            }
        }
    }

    static func close(_ slotID: UUID) {
        windows.removeValue(forKey: slotID)?.close()
    }
}

/// Plugins without their own window: one slider per parameter.
struct AUGenericEditor: View {
    let unit: AUAudioUnit
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach((unit.parameterTree?.allParameters ?? []), id: \.address) { p in
                    AUParamRow(param: p)
                }
            }
            .padding(14)
        }
    }
}

private struct AUParamRow: View {
    let param: AUParameter
    @ViewState private var value: Float = 0
    init(param: AUParameter) { self.param = param }
    var body: some View {
        HStack {
            Text(param.displayName).frame(width: 140, alignment: .leading).lineLimit(1)
            Slider(value: Binding(get: { value }, set: { value = $0; param.value = $0 }), in: param.minValue...max(param.minValue + 0.0001, param.maxValue))
            Text(param.string(fromValue: nil)).monospacedDigit().frame(width: 70, alignment: .trailing).lineLimit(1)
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
