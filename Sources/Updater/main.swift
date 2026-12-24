// HongMix Updater: waits for HongMix to quit, backs up the settings, swaps the app, starts it again and watches it.
// If the new version doesn't come up, the old one goes back in its place. Runs from a copy outside HongMix.app and
// uses nothing of it. Plan and result: Sources/App/Engine/UpdatePlan.swift.
import AppKit

private func load() -> UpdatePlan {
    guard CommandLine.arguments.count == 2,
          let p = UpdateFiles.read(UpdatePlan.self, URL(fileURLWithPath: CommandLine.arguments[1])) else { exit(2) }
    return p
}
let plan = load()
let folder = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent()
let stateURL = folder.appendingPathComponent(UpdateFiles.state)
let going = plan.keep.isEmpty      // back to the kept version

final class Panel {
    let window: NSWindow
    private var rows: [NSTextField] = []
    private let note = NSTextField(wrappingLabelWithString: plan.note)
    init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 320), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden
        window.title = plan.title
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        let icon = NSImageView(image: NSImage(contentsOfFile: plan.app + "/Contents/Resources/AppIcon.icns") ?? NSWorkspace.shared.icon(forFile: plan.app))
        icon.widthAnchor.constraint(equalToConstant: 64).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 64).isActive = true
        let title = NSTextField(labelWithString: plan.title)
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        note.font = .systemFont(ofSize: 12); note.textColor = .secondaryLabelColor; note.alignment = .center
        note.preferredMaxLayoutWidth = 370
        rows = plan.steps.map { _ in let t = NSTextField(labelWithString: ""); t.font = .systemFont(ofSize: 13); return t }
        let list = NSStackView(views: rows); list.orientation = .vertical; list.alignment = .leading; list.spacing = 7
        let all = NSStackView(views: [icon, title, note, list]); all.orientation = .vertical; all.alignment = .centerX; all.spacing = 8
        all.setCustomSpacing(16, after: note)
        all.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        window.contentView = all
        window.setContentSize(NSSize(width: 420, height: all.fittingSize.height))
        window.center()
    }
    func step(_ n: Int, failed: Bool = false) {
        for (i, t) in rows.enumerated() {
            let mark = i < n ? "✓" : i == n ? (failed ? "!" : "●") : "○"
            t.stringValue = mark + "  " + plan.steps[i]
            t.textColor = i < n ? .systemGreen : i == n ? (failed ? .systemRed : .systemYellow) : .tertiaryLabelColor
        }
        if !plan.hidden { window.orderFrontRegardless() }
        shot("updater-\(n)")
    }
    func say(_ s: String) { note.stringValue = s; note.textColor = .systemRed; window.setContentSize(NSSize(width: 420, height: window.contentView!.fittingSize.height)); shot("updater-broken") }
    /// QC copies only: the window as a picture.
    private func shot(_ name: String) {
        guard plan.hidden, plan.bundleID.hasSuffix(".qc"), let v = window.contentView else { return }
        v.layoutSubtreeIfNeeded()
        guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: r)
        let dark = NSImage(size: v.bounds.size, flipped: false) { b in NSColor(white: 0.13, alpha: 1).setFill(); b.fill(); return r.draw(in: b, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
        guard let t = dark.tiffRepresentation, let p = NSBitmapImageRep(data: t) else { return }
        try? p.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let panel = Panel()
func step(_ n: Int, failed: Bool = false) { DispatchQueue.main.sync { panel.step(n, failed: failed) } }
func log(_ s: String) {
    let line = Data("\(ISO8601DateFormatter().string(from: Date())) \(s)\n".utf8), u = folder.appendingPathComponent("updater.log")
    if let h = try? FileHandle(forWritingTo: u) { h.seekToEndOfFile(); h.write(line); try? h.close() } else { try? line.write(to: u) }
}
func save(_ p: UpdateState.Phase, _ r: UpdateState.Reason? = nil) {
    do { try UpdateFiles.write(UpdateState(phase: p, from: plan.from, to: plan.to, toBuild: plan.toBuild, revert: going, reason: r), stateURL) }
    catch { log("can't write the result: \(error)") }
}
func alive(_ p: pid_t) -> Bool { p > 0 && (kill(p, 0) == 0 || errno == EPERM) }

/// HongMix running from the installed place (its helpers don't count). Asks the kernel, not LaunchServices: that one
/// only knows programs that got far enough to say hello.
func running() -> pid_t? {
    guard let real = realpath(plan.app, nil) else { return nil }
    let here = String(cString: real) + "/Contents/MacOS/"
    free(real)
    var pids = [pid_t](repeating: 0, count: 8192), path = [CChar](repeating: 0, count: 4096)
    let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
    for p in pids.prefix(max(0, n)) where p > 0 && proc_pidpath(p, &path, UInt32(path.count)) > 0 {
        if String(cString: path).hasPrefix(here) { return p }
    }
    return nil
}
@discardableResult func defaults(_ a: [String]) -> Bool {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/defaults"); p.arguments = a
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0
}

/// Starts the installed app; its process id, or nil when macOS says it can't. A slow start is not a failure.
func start() -> pid_t? {
    LSRegisterURL(URL(fileURLWithPath: plan.app) as CFURL, true)
    let c = NSWorkspace.OpenConfiguration()
    c.activates = !plan.hidden; c.hides = plan.hidden; c.addsToRecentItems = false
    c.environment = plan.environment
    let done = DispatchSemaphore(value: 0)
    let lock = NSLock()
    var pid: pid_t?
    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: plan.app), configuration: c) { a, e in
        lock.lock(); pid = a.map(\.processIdentifier).flatMap { $0 > 0 ? $0 : nil }; lock.unlock()     // -1 = already gone
        if let e { log("start: \(e)") }
        done.signal()
    }
    // macOS may never answer for a program that dies before it is up, so the process itself is watched too
    var seen: pid_t?
    for _ in 0..<6000 {      // 5 minutes: the first start of a new app can be slow while macOS checks it
        if done.wait(timeout: .now() + 0.05) == .success { break }
        if let p = running() { seen = p } else if let s = seen, !alive(s) { log("gone before it was up"); return s }
    }
    lock.lock(); defer { lock.unlock() }
    return pid ?? running() ?? seen
}

// MARK: settings and projects

/// One backup per version, the newest three. Clones on APFS: no extra space.
let backups = folder.appendingPathComponent("Settings Backup")
let backup = backups.appendingPathComponent(plan.from)

func backUp() throws {
    let fm = FileManager.default, fresh = backups.appendingPathComponent("new")
    try? fm.removeItem(at: fresh)
    try fm.createDirectory(at: fresh.appendingPathComponent("files"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    for d in plan.preferences { defaults(["export", d, fresh.path + "/" + d + ".plist"]) }
    for n in try fm.contentsOfDirectory(atPath: plan.support) where !UpdateFiles.notBackedUp.contains(n) {
        try fm.copyItem(atPath: plan.support + "/" + n, toPath: fresh.path + "/files/" + n)
    }
    try? fm.removeItem(at: backup)
    try fm.moveItem(at: fresh, to: backup)
    let date = { (u: URL) in (try? fm.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? .distantPast }
    let all = ((try? fm.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? []).sorted { date($0) > date($1) }
    for old in all.dropFirst(3) where old.lastPathComponent != plan.from { try? fm.removeItem(at: old) }
}

/// The version that didn't start may have written its own session: the old one gets back exactly what it had.
func restore() {
    let fm = FileManager.default
    for d in plan.preferences where fm.fileExists(atPath: backup.path + "/" + d + ".plist") { defaults(["import", d, backup.path + "/" + d + ".plist"]) }
    for n in (try? fm.contentsOfDirectory(atPath: backup.path + "/files")) ?? [] where n != "backstage.pid" {
        let to = plan.support + "/" + n, near = plan.support + "/." + n + ".restore"
        do {
            try? fm.removeItem(atPath: near)
            try fm.copyItem(atPath: backup.path + "/files/" + n, toPath: near)
            if fm.fileExists(atPath: to) { try fm.removeItem(atPath: to) }
            try fm.moveItem(atPath: near, toPath: to)
        } catch { log("restore \(n): \(error)") }
    }
}

func work() {
    let fm = FileManager.default
    log("\(going ? "back" : "update") \(plan.from) → \(plan.to)")
    // 1. HongMix finishes its files first; a long recording can take a while
    for _ in 0..<18_000 where alive(plan.pid) { usleep(100_000) }
    if alive(plan.pid) { log("HongMix did not quit"); save(.failed, .quit); exit(1) }
    step(0)
    /// Nothing was changed yet: the installed version simply starts again.
    func giveUp(_ why: String) -> Never { log(why); save(.failed, .replace); _ = start(); exit(1) }
    // 2.
    do { try backUp() } catch { giveUp("backup: \(error)") }
    step(1)
    // 3. the swap
    guard let want = UpdateFiles.version(plan.fresh), want.version == plan.to, want.build == plan.toBuild, want.id == plan.bundleID else {
        giveUp("the new app is not what was checked")
    }
    step(2)
    // opened again by hand meanwhile: never swap under a running HongMix. The download stays ready.
    // (A media check HongMix left behind ends by itself: give it a moment.)
    for _ in 0..<24 where running() != nil { usleep(500_000) }
    if running() != nil { log("HongMix was opened again: nothing done"); exit(1) }
    save(.starting)
    guard UpdateFiles.read(UpdateState.self, stateURL)?.phase == .starting else { giveUp("no result file") }
    var old = plan.fresh        // where the replaced version is
    do { old = try UpdateFiles.swap(plan.app, plan.fresh) } catch { giveUp("swap: \(error)") }
    // 4. start and watch until the app says it is up (UpdateInstaller.settled), or is gone without having said so.
    //    However long that takes: one that hangs is closed by the operator, and then the old one comes back.
    step(3)
    func up() -> Bool { UpdateFiles.read(UpdateState.self, stateURL)?.phase == .started }
    var reason = UpdateState.Reason.launch
    if let p = start() {
        reason = .crash
        for i in 0..<14_400 {      // an hour
            if up() { finish(old) }
            if !alive(p) { usleep(500_000); if up() { finish(old) }; break }
            if i == 240 { DispatchQueue.main.sync { panel.window.orderOut(nil) } }
            usleep(250_000)
        }
        if alive(p) { log("running, but it never reported: left alone"); save(.started); finish(old) }
    }
    // 5. it did not come up: the old version and its settings go back
    log("\(plan.to) did not start (\(reason.rawValue)): putting \(plan.from) back")
    step(3, failed: true)
    do { old = try UpdateFiles.swap(plan.app, old) } catch {
        log("putting back: \(error)"); save(.failed, .broken)
        DispatchQueue.main.sync { panel.say(plan.broken + "\n" + old) }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: old)])
        sleep(120); exit(1)
    }
    restore()
    try? fm.removeItem(atPath: old)         // not offered as "ready" again
    save(.failed, reason)
    _ = start()
    exit(1)
}

func finish(_ old: String) -> Never {
    let fm = FileManager.default
    if going { try? fm.removeItem(atPath: old) } else {
        try? fm.removeItem(atPath: plan.keep)
        do {
            try fm.createDirectory(atPath: (plan.keep as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try fm.moveItem(atPath: old, toPath: plan.keep)
        } catch { log("keeping the old version: \(error)") }
    }
    log("done")
    step(4)
    sleep(1)
    exit(0)
}

DispatchQueue.global(qos: .userInitiated).async(execute: work)
app.run()
