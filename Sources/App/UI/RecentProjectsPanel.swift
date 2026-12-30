import SwiftUI
import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

// 3.0.1: recent projects in the pre-show check window (right column, or a strip on top when the window is narrow).
// Builds on File › Open Recent (#140, RecentProjects): pins, last-opened times, program thumbnails, missing files.

extension RecentProjects {
    static let pinnedKey = "recentProjectsPinned"           // paths, one per line, kept on top
    static let openedKey = "recentProjectsOpened"           // path → last opened / saved (seconds since 1970)

    static func touch(_ url: URL) {
        let d = UserDefaults.standard
        var m = d.dictionary(forKey: openedKey) as? [String: Double] ?? [:]
        m[url.path] = Date().timeIntervalSince1970
        let keep = Set(paths(d.string(forKey: key)) + paths(d.string(forKey: pinnedKey)))
        d.set(m.filter { keep.contains($0.key) }, forKey: openedKey)   // forget times of paths no longer listed
    }

    static func paths(_ raw: String?) -> [String] {
        (raw ?? "").split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    /// The start window's list: pinned first, then the rest, at most `limit` in all; missing files stay (marked).
    static func entries(recent: String, pinned: String) -> [(path: String, pinned: Bool)] {
        let p = paths(pinned)
        let r = paths(recent).filter { !p.contains($0) }
        return Array((p.map { ($0, true) } + r.map { ($0, false) }).prefix(limit))
    }

    static func setPinned(_ path: String, _ on: Bool) {
        let d = UserDefaults.standard
        var p = paths(d.string(forKey: pinnedKey)).filter { $0 != path }
        if on { p.insert(path, at: 0); p = Array(p.prefix(limit)) }
        d.set(p.joined(separator: "\n"), forKey: pinnedKey)
    }

    /// A moved project found again: the new path takes the old one's place (recent list, pin, time, thumbnail).
    static func replace(_ old: String, with new: URL) {
        let d = UserDefaults.standard
        for k in [key, pinnedKey] {
            var seen = Set<String>()      // the found file may already be listed: keep one (duplicate ids break the list)
            let l = paths(d.string(forKey: k)).map { $0 == old ? new.path : $0 }.filter { seen.insert($0).inserted }
            d.set(l.joined(separator: "\n"), forKey: k)
        }
        var m = d.dictionary(forKey: openedKey) as? [String: Double] ?? [:]
        if let t = m.removeValue(forKey: old) { m[new.path] = t }
        d.set(m, forKey: openedKey)
        let fm = FileManager.default
        if fm.fileExists(atPath: thumbURL(old).path) {
            try? fm.removeItem(at: thumbURL(new.path))
            try? fm.moveItem(at: thumbURL(old), to: thumbURL(new.path))
        }
    }

    static func opened(_ path: String) -> Date? {
        (UserDefaults.standard.dictionary(forKey: openedKey)?[path] as? Double).map { Date(timeIntervalSince1970: $0) }
    }

    static var thumbFolder: URL {
        ProjectFile.autosaveURL.deletingLastPathComponent().appendingPathComponent("RecentThumbs", isDirectory: true)
    }

    static func thumbURL(_ path: String) -> URL {
        var h: UInt64 = 1469598103934665603                     // FNV-1a of the path: one small file per project
        // NFC first: Korean names come back decomposed from the file system but composed from other places,
        // and both spellings must find the same picture
        for b in path.precomposedStringWithCanonicalMapping.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return thumbFolder.appendingPathComponent(String(h, radix: 16) + ".jpg")
    }

    /// A 320-px JPEG of the program at save time, written off the main thread.
    static func saveThumbnail(_ engine: SwitcherEngine, for url: URL) {
        guard let pb = engine.programSlot.latest() else { return }
        let out = thumbURL(url.path)
        DispatchQueue.global(qos: .utility).async {
            let ci = CIImage(cvPixelBuffer: pb)
            let scale = 320 / max(1, ci.extent.width)
            let small = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            guard let cg = CIContext(options: [.useSoftwareRenderer: false]).createCGImage(small, from: small.extent) else { return }
            try? FileManager.default.createDirectory(at: thumbFolder, withIntermediateDirectories: true)
            guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
            CGImageDestinationFinalize(dest)
        }
    }
}

/// What the list shows about one project file, read off the main thread (file size and parse cost stay out of the launch).
struct RecentProjectInfo: Equatable {
    var exists = true
    var inputs: Int?
    var outputs: Int?
    var modified: Date?
    var thumb: NSImage?
    var thumbDate: Date?

    static func == (a: RecentProjectInfo, b: RecentProjectInfo) -> Bool {
        a.exists == b.exists && a.inputs == b.inputs && a.outputs == b.outputs && a.modified == b.modified && a.thumbDate == b.thumbDate
    }

    static func read(_ path: String) -> RecentProjectInfo {
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else { return RecentProjectInfo(exists: false) }
        var info = RecentProjectInfo()
        info.modified = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        // only the two counts: JSONSerialization, no full ProjectFile decode; huge files are skipped
        if let size = (try? fm.attributesOfItem(atPath: path))?[.size] as? Int, size < 64_000_000,
           let data = fm.contents(atPath: path),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            info.inputs = (obj["inputs"] as? [Any])?.count
            info.outputs = (obj["outputs"] as? [Any]).map { $0.count + ((obj["addedOutputs"] as? [Any])?.count ?? 0) }
        }
        let t = RecentProjects.thumbURL(path)
        if let td = (try? fm.attributesOfItem(atPath: t.path))?[.modificationDate] as? Date {
            info.thumb = NSImage(contentsOf: t); info.thumbDate = td      // a re-saved project shows its new picture
        }
        return info
    }
}

final class RecentProjectsModel: ObservableObject {
    @Published var info: [String: RecentProjectInfo] = [:]
    @Published var lastSession: RecentProjectInfo?
    /// 3.0.1 "이전 세션 되살리기": last-session.1–3.bmix (newest first)
    @Published var backups: [BackupEntry] = []
    struct BackupEntry: Equatable { let path: String; let info: RecentProjectInfo }
    private let queue = DispatchQueue(label: "hongmix.recentprojects", qos: .utility)

    func load(_ paths: [String]) {
        // each file on its own disk's queue: with one on a network disk that hangs, no project at all could be opened from the list
        for p in Set(paths) {
            VolumeQueues.projects.async(p) { [weak self] in
                let i = RecentProjectInfo.read(p)
                DispatchQueue.main.async { if let self, self.info[p] != i { self.info[p] = i } }
            }
        }
        queue.async { [weak self] in
            let last = RecentProjectInfo.read(ProjectFile.autosaveURL.path)
            let b = (1...3).map { ProjectIO.backupURL($0).path }
                .map { RecentProjectsModel.BackupEntry(path: $0, info: RecentProjectInfo.read($0)) }.filter(\.info.exists)
            DispatchQueue.main.async {
                guard let self else { return }
                if self.lastSession != last { self.lastSession = last }
                if self.backups != b { self.backups = b }
            }
        }
    }
}

private struct HintArrow: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY)); p.closeSubpath()
        return p
    }
}

struct RecentProjectsPanel: View {
    @Environment(SwitcherEngine.self) var engine
    @AppStorage(RecentProjects.key) private var recentRaw = ""
    @AppStorage(RecentProjects.pinnedKey) private var pinnedRaw = ""
    @StateObject private var model = RecentProjectsModel()
    @ViewState private var search = ""
    @ViewState private var selected: String?
    /// 3.0.2 (#142): first launch only — [Turn On Features…] stands out once, with a short note
    @AppStorage(FeaturesHint.key) private var hintShown = false
    @ViewState private var hint = false
    /// true: a horizontal strip above the check (narrow window); false: the right column
    let strip: Bool
    let onOpened: () -> Void

    private var entries: [(path: String, pinned: Bool)] {
        let all = RecentProjects.entries(recent: recentRaw, pinned: pinnedRaw)
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? all : all.filter { name($0.path).lowercased().contains(q) }
    }

    var body: some View {
        Panel(title: L("최근 프로젝트")) {
            VStack(alignment: .leading, spacing: 8) {
                lastSessionRow
                backupsRow
                TextField(L("이름으로 찾기"), text: $search).textFieldStyle(.roundedBorder).font(.system(size: 12))
                if strip {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 8) { ForEach(entries, id: \.path) { e in card(e) } }
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 4) { ForEach(entries, id: \.path) { e in row(e) } }
                    }
                    .frame(maxHeight: .infinity)
                }
                if entries.isEmpty {
                    Text(search.isEmpty ? L("아직 연 프로젝트가 없습니다. 저장하거나 열면 여기에 나옵니다.") : L("찾는 이름이 없습니다"))
                        .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if hint { hintNote }
                buttons
            }
        }
        .onAppear {
            model.load(RecentProjects.paths(recentRaw) + RecentProjects.paths(pinnedRaw))
            if !hintShown {      // remembered the moment it is shown; people who already have projects never see it
                hint = FeaturesHint.shouldShow(shown: hintShown, recent: recentRaw, pinned: pinnedRaw)
                hintShown = true
            }
        }
        .onChange(of: recentRaw + "\n" + pinnedRaw) { _, _ in
            model.load(RecentProjects.paths(recentRaw) + RecentProjects.paths(pinnedRaw))
        }
    }

    // MARK: rows

    private var lastSessionRow: some View {
        let s = model.lastSession
        let current = !engine.inputs.isEmpty
        return HStack(alignment: .center, spacing: 8) {
            Image(systemName: "clock.arrow.circlepath").font(.system(size: 18)).foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("마지막 세션 이어서")).font(.system(size: 12, weight: .semibold))
                Text(lastSessionDetail(s, current: current))
                    .font(.system(size: 11)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button(L("이어서")) {
                if !current { ProjectIO.restoreLastSession(into: engine) }
                onOpened()
            }
            .disabled(!current && !(s?.exists ?? false))
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.12)))
    }

    /// 3.0.1: the three sessions kept before something replaced the project (⌘⇧N, Open …).
    @ViewBuilder private var backupsRow: some View {
        if !model.backups.isEmpty {
            DisclosureGroup {
                VStack(spacing: 4) {
                    ForEach(Array(model.backups.enumerated()), id: \.offset) { _, b in
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.uturn.backward.circle").foregroundColor(.secondary)
                            Text(backupDetail(b.info)).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button(L("되살리기")) {
                                ProjectIO.restoreBackup(URL(fileURLWithPath: b.path), into: engine, then: onOpened)
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.top, 4)
            } label: {
                Text(Lf("이전 세션 되살리기 (%@개)", "\(model.backups.count)")).font(.system(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 8)
        }
    }

    private func backupDetail(_ b: RecentProjectInfo) -> String {
        var parts: [String] = []
        if let m = b.modified { parts.append(Self.time.string(from: m)) }
        parts.append(counts(b))
        return parts.joined(separator: " · ")
    }

    private func lastSessionDetail(_ s: RecentProjectInfo?, current: Bool) -> String {
        guard let s, s.exists else { return L("자동 저장된 세션이 없습니다") }
        var parts: [String] = []
        if let m = s.modified { parts.append(Lf("자동 저장 %@", Self.time.string(from: m))) }
        parts.append(counts(s))
        if current { parts.append(L("지금 열려 있음")) }
        return parts.joined(separator: " · ")
    }

    private func row(_ e: (path: String, pinned: Bool)) -> some View {
        let i = model.info[e.path]
        let missing = i.map { !$0.exists } ?? false
        let isSel = selected == e.path
        return HStack(alignment: .top, spacing: 8) {
            thumb(i, width: 72)
            VStack(alignment: .leading, spacing: 2) {
                Text(name(e.path)).font(.system(size: 12, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true).help(e.path)
                if missing {
                    Text(L("파일을 찾을 수 없음 (외장 디스크?)")).font(.system(size: 11)).foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(L("찾기…")) { locate(e.path) }.controlSize(.small)
                } else {
                    Text(detail(e.path, i)).font(.system(size: 11)).foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 2)
            pinButton(e)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 5).fill(isSel ? Color.accentColor.opacity(0.25) : Color.white.opacity(0.04)))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if !missing { open(e.path) } }
        .onTapGesture { selected = e.path }
        .contextMenu { menu(e, missing: missing) }
    }

    private func card(_ e: (path: String, pinned: Bool)) -> some View {
        let i = model.info[e.path]
        let missing = i.map { !$0.exists } ?? false
        return VStack(alignment: .leading, spacing: 3) {
            ZStack(alignment: .topTrailing) { thumb(i, width: 150); pinButton(e).padding(2) }
            Text(name(e.path)).font(.system(size: 11, weight: .medium)).fixedSize(horizontal: false, vertical: true).help(e.path)
            if missing {
                Text(L("파일을 찾을 수 없음 (외장 디스크?)")).font(.system(size: 10)).foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L("찾기…")) { locate(e.path) }.controlSize(.small)
            } else {
                Text(detail(e.path, i)).font(.system(size: 10)).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 150, alignment: .leading)
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 5).fill(selected == e.path ? Color.accentColor.opacity(0.25) : Color.white.opacity(0.04)))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if !missing { open(e.path) } }
        .onTapGesture { selected = e.path }
        .contextMenu { menu(e, missing: missing) }
    }

    private func thumb(_ i: RecentProjectInfo?, width: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.5))
            if let img = i?.thumb { Image(nsImage: img).resizable().aspectRatio(16 / 9, contentMode: .fit) }
            else { Image(systemName: "film").foregroundColor(.secondary.opacity(0.5)) }
        }
        .frame(width: width, height: width * 9 / 16)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }

    private func pinButton(_ e: (path: String, pinned: Bool)) -> some View {
        Button { RecentProjects.setPinned(e.path, !e.pinned) } label: {
            Image(systemName: e.pinned ? "pin.fill" : "pin").foregroundColor(e.pinned ? .orange : .secondary)
        }
        .buttonStyle(.borderless)
        .help(e.pinned ? L("고정 풀기") : L("맨 위에 고정"))
        .accessibilityLabel(e.pinned ? L("고정 풀기") : L("맨 위에 고정"))
    }

    @ViewBuilder private func menu(_ e: (path: String, pinned: Bool), missing: Bool) -> some View {
        Button(L("열기")) { open(e.path) }.disabled(missing)
        Button(e.pinned ? L("고정 풀기") : L("맨 위에 고정")) { RecentProjects.setPinned(e.path, !e.pinned) }
        Button(L("Finder에서 보기")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: e.path)]) }.disabled(missing)
        if missing { Button(L("찾기…")) { locate(e.path) } }
        Divider()
        Button(L("목록에서 빼기")) { remove(e.path) }
    }

    private var buttons: some View {
        // wraps onto two lines in a narrow column instead of cutting a label
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 6) { featuresButton; newButton; otherButton; Spacer(minLength: 0); openButton }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { featuresButton; newButton }
                HStack(alignment: .firstTextBaseline, spacing: 6) { otherButton; Spacer(minLength: 0); openButton }
            }
            VStack(alignment: .leading, spacing: 6) {
                featuresButton; newButton; otherButton
                HStack { Spacer(minLength: 0); openButton }
            }
        }
        .controlSize(.small)
    }

    private var newButton: some View {
        Button(L("새 프로젝트…")) { hint = false; ProjectIO.newProject(engine, then: onOpened) }
    }
    @ViewBuilder private var featuresButton: some View {
        let b = Button(L("기능 켜기…")) { hint = false; FeaturesWindowOpener.show() }
            .help(L("도구와 꺼져 있는 기능을 켜고 엽니다 (⌘N). 프로젝트는 그대로입니다."))
        // same size and baseline as the other buttons: an accent outline drawn over it (no shadow, and it shows
        // even while the window isn't key, unlike a prominent fill)
        if hint {
            b.overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2))   // inside: gaps stay even
        } else { b }
    }
    /// The one-time note above the buttons; its arrow points at [Turn On Features…] (always the first button).
    private var hintNote: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("처음이세요? 여기서 시작하세요")).font(.system(size: 12, weight: .semibold))
                Text(L("쓸 기능(리플레이, 자막, 타이틀, 원격 게스트…)을 여기서 켜고 엽니다. 나중에도 ⌘N으로 열 수 있습니다."))
                    .font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                Button(L("알겠어요")) { hint = false }.controlSize(.small).padding(.top, 2)
            }
            .foregroundColor(.white)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.accentColor))
            HintArrow().fill(Color.accentColor).frame(width: 14, height: 7).padding(.leading, 22)
        }
        .accessibilityElement(children: .contain)
    }
    private var otherButton: some View {
        Button(L("다른 파일 열기…")) { ProjectIO.open(into: engine) }
    }
    private var openButton: some View {
        let ok = selected.map { model.info[$0]?.exists == true } ?? false     // no file check on the main thread
        return Button(L("열기")) { if let p = selected { open(p) } }
            .keyboardShortcut(.defaultAction).disabled(!ok)
    }

    // MARK: actions

    private func open(_ path: String) {
        if SlowDisk.exists(path, timeout: 1) == false {      // gone since the list was read: mark it, no error dialog
            model.load(RecentProjects.paths(recentRaw) + RecentProjects.paths(pinnedRaw)); return
        }
        ProjectIO.open(URL(fileURLWithPath: path), into: engine, then: onOpened)
    }

    private func locate(_ old: String) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [ProjectIO.fileType, .json]
        panel.allowsMultipleSelection = false
        panel.message = Lf("'%@'을(를) 찾아 주세요", name(old))
        panel.directoryURL = URL(fileURLWithPath: old).deletingLastPathComponent()
        guard panel.runModal() == .OK, let u = panel.url else { return }
        RecentProjects.replace(old, with: u)
        selected = u.path
    }

    private func remove(_ path: String) {
        RecentProjects.setPinned(path, false)
        try? FileManager.default.removeItem(at: RecentProjects.thumbURL(path))
        recentRaw = RecentProjects.paths(recentRaw).filter { $0 != path }.joined(separator: "\n")
        if selected == path { selected = nil }
    }

    // MARK: text

    private func name(_ path: String) -> String { (URL(fileURLWithPath: path).lastPathComponent as NSString).deletingPathExtension }

    private func counts(_ i: RecentProjectInfo) -> String {
        Lf("입력 %@ · 출력 %@", i.inputs.map(String.init) ?? "–", i.outputs.map(String.init) ?? "–")
    }

    private func detail(_ path: String, _ i: RecentProjectInfo?) -> String {
        var parts: [String] = []
        if let d = RecentProjects.opened(path) ?? i?.modified { parts.append(Self.time.string(from: d)) }
        if let i { parts.append(counts(i)) }
        return parts.joined(separator: " · ")
    }

    /// in the app's language (not the Mac's): a KO screen shows Korean dates, an EN screen English ones
    static var time: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: AppLanguage.current == .en ? "en_US" : "ko_KR")
        f.dateStyle = .medium; f.timeStyle = .short
        return f
    }
}
