import AppKit

/// 3.0.1 QC test hook "no dummy buttons" (API UIAudit, this Mac only): walks the app's own accessibility tree
/// (no Accessibility permission needed in-process), lists every button-like control of the visible windows and,
/// with press on, presses each one that is safe to press and records whether anything in the UI changed.
/// Modal panels / alerts it opens are stopped, menus it opens are read (their item titles) and cancelled,
/// windows / sheets it opens are closed, toggles are pressed back.
@MainActor
enum UIAudit {
    private static let buttonRoles: Set<NSAccessibility.Role> = [.button, .checkBox, .radioButton, .popUpButton, .menuButton,
                                                                .disclosureTriangle, .incrementor]
    /// Never pressed: start/stop of real outputs, destructive or project-replacing actions, device connections,
    /// window dismissals (checked by hand), and things that leave the app.
    private static let deny = ["삭제", "delete", "remove", "지우기", "제거", "quit", "종료", "stream", "송출", "rec", "녹화",
                               "on air", "record", "reset", "초기화", "기본값", "export", "내보내기", "connect", "연결",
                               "닫기", "close", "취소", "cancel", "새 프로젝트", "new project", "열기", "open…", "체험 시작",
                               "start demo", "돌아가기", "back to my project", "go live", "external", "external display", "multicorder",
                               "upload", "업로드", "install", "설치", "download", "내려받", "update", "업데이트", "되돌리기", "go back", "github",
                               "website", "웹사이트", "report", "보고", "fullscreen", "전체 화면", "browse", "찾아보기",
                               "choose…", "선택…", "파일", "file", "folder", "폴더", "camera", "카메라 권한", "permission", "권한",
                               "restart", "다시 시작", "relaunch", "send", "보내기", "call", "통화", "fade to black", "ftb"]

    private static var running = false
    static func begin() -> Bool { if running { return false }; running = true; return true }
    static func end() { running = false }

    struct Item: Codable { var window: String; var role: String; var label: String; var enabled: Bool
                           var action: String; var changed: Bool?; var menu: [String]? }

    // NSObject's attribute API: SwiftUI's accessibility elements answer it, and it needs no casts per element class
    private static func attr(_ e: Any, _ a: NSAccessibility.Attribute) -> Any? { (e as? NSObject)?.accessibilityAttributeValue(a) }
    // 3.0.2: both ways in. On macOS 27 the old one leaves out most of SwiftUI's buttons (REC, CUT, AUTO)
    private static func kids(_ e: Any) -> [Any] {
        var out = attr(e, .children) as? [Any] ?? [], seen = Set(out.map { ObjectIdentifier($0 as AnyObject) })
        for c in (e as? NSAccessibilityProtocol)?.accessibilityChildren() ?? [] where seen.insert(ObjectIdentifier(c as AnyObject)).inserted { out.append(c) }
        return out
    }
    private static func role(_ e: Any) -> NSAccessibility.Role? {
        (attr(e, .role) as? String).map { NSAccessibility.Role(rawValue: $0) } ?? (e as? NSAccessibilityProtocol)?.accessibilityRole()
    }
    private static func label(_ e: Any) -> String {
        for a in [NSAccessibility.Attribute.description, .title, .help, .value] {
            if let s = attr(e, a) as? String, !s.isEmpty { return s }
        }
        if let p = e as? NSAccessibilityProtocol { for s in [p.accessibilityLabel(), p.accessibilityTitle()] { if let s, !s.isEmpty { return s } } }
        // a plain text button in a hidden window has no name of its own: the text inside it
        for c in kids(e) { if role(c) == .staticText { let s = label(c); if !s.isEmpty { return s } } }
        return ""
    }
    private static func enabled(_ e: Any) -> Bool { attr(e, .enabled) as? Bool ?? true }
    private static func doPress(_ e: Any) { (e as? NSObject)?.accessibilityPerformAction(.press) }

    /// Button-like elements in tree order with a stable key (role + label + occurrence).
    private static func controls(_ w: NSWindow) -> [(key: String, el: Any, role: String, label: String)] {
        var out: [(String, Any, String, String)] = []
        var seen: [String: Int] = [:]
        func walk(_ e: Any, _ d: Int) {
            guard d < 60, out.count < 1500 else { return }
            let sub = attr(e, .subrole) as? String ?? ""
            let frameButton = ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"].contains(sub)
            if let r = role(e), buttonRoles.contains(r), !frameButton {   // window frame buttons are macOS's, not ours
                let l = label(e)
                let k = r.rawValue + "|" + l
                seen[k, default: 0] += 1
                out.append((k + "#\(seen[k]!)", e, r.rawValue, l))
            }
            for c in kids(e) { walk(c, d + 1) }
        }
        walk(w, 0)
        return out
    }

    /// What the user can see: windows, sheets, and every element's role/label/value.
    private static func signature() -> String {
        var s = ""
        for w in NSApp.windows where w.isVisible {
            s += "W[" + w.title + "|" + (w.identifier?.rawValue ?? "") + "|\(w.attachedSheet != nil)]"
            func walk(_ e: Any, _ d: Int) {
                guard d < 60 else { return }
                s += (role(e)?.rawValue ?? "") + ":" + label(e)
                if let v = attr(e, .value) { s += "=\(v)" }
                s += (attr(e, .selected) as? Bool ?? false) ? "*" : ""
                s += ";"
                for c in kids(e) { walk(c, d + 1) }
            }
            walk(w, 0)
        }
        return s
    }

    private static func denied(_ l: String) -> String? {
        // English words match whole words only ("rec" must not catch "Precise", "choose" not "Chooser"); Korean by part
        let x = l.lowercased()
        return deny.first { w in
            guard w.unicodeScalars.allSatisfy({ $0.isASCII }) else { return x.contains(w) }
            return x.range(of: "(^|[^a-z])" + NSRegularExpression.escapedPattern(for: w) + "($|[^a-z])",
                           options: .regularExpression) != nil
        }
    }

    /// 3.0.2 QC (TestPressButton): one button of one window, pressed through accessibility (what a click does).
    /// `match` = a part of its label, `nth` = which of the matches (1-based). Returns the pressed label, or the labels
    /// of that window's buttons when nothing matched.
    static func pressOne(window: String, match: String, nth: Int, frameOnly: Bool = false) -> String {
        // SwiftUI makes its accessibility elements only once something asks for them this way; a first call may still find few
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let hidden = NSApp.isHidden      // QC runs it hidden: its windows are there, but none is visible
        guard let w = NSApp.windows.first(where: { ($0.isVisible || hidden) && ($0.title.localizedCaseInsensitiveContains(window)
                || ($0.identifier?.rawValue ?? "").localizedCaseInsensitiveContains(window)) }) else { return "no window " + window }
        let all = controls(w)
        let hits = match == "*" ? all : all.filter { $0.label.localizedCaseInsensitiveContains(match) }     // * = the nth button of all
        guard nth >= 1, nth <= hits.count else { return "no match; buttons: " + all.map(\.label).joined(separator: " | ") }
        if frameOnly {
            // where it is, in the window's content points from the top-left (what ClickWindow takes): the element's
            // accessibility frame (screen, top-left origin) minus the content view's top-left on the same screen
            guard let pos = (attr(hits[nth - 1].el, .position) as? NSValue)?.pointValue,
                  let size = (attr(hits[nth - 1].el, .size) as? NSValue)?.sizeValue, let cv = w.contentView,
                  let primary = NSScreen.screens.first else { return "no frame" }
            let c = w.convertToScreen(cv.convert(cv.bounds, to: nil))
            let x = pos.x - c.minX, y = pos.y - (primary.frame.maxY - c.maxY)
            return String(format: "frame %.1f,%.1f,%.1f,%.1f", x, y, size.width, size.height)
        }
        doPress(hits[nth - 1].el)
        return "pressed: " + hits[nth - 1].label
    }

    /// Value=file[,press][,window id or title part]
    /// Menu bar check (3.0.1 QC): every item, after validation. "dead" = enabled with no action and no submenu (a placeholder).
    /// Nothing is invoked. Writes [{path, enabled, dead, key}] and returns an error naming dead items, if any.
    static func menuBar(file: String) -> String? {
        struct M: Codable { let path: String; let enabled: Bool; let dead: Bool; let key: String }
        var out: [M] = []
        func walk(_ menu: NSMenu, _ prefix: String) {
            menu.delegate?.menuNeedsUpdate?(menu)   // what opening the menu does (SwiftUI refreshes titles here)
            menu.update()      // runs validation, so enabled is what the operator would see now
            for it in menu.items where !it.isSeparatorItem && !it.isHidden {
                let path = prefix.isEmpty ? it.title : prefix + " › " + it.title
                if let sub = it.submenu { walk(sub, path); continue }
                let f = it.keyEquivalentModifierMask
                let mods = (f.contains(.control) ? "⌃" : "") + (f.contains(.option) ? "⌥" : "") + (f.contains(.shift) ? "⇧" : "") + (f.contains(.command) ? "⌘" : "")
                let key = it.keyEquivalent.isEmpty ? "" : mods + it.keyEquivalent.uppercased()
                out.append(M(path: path, enabled: it.isEnabled, dead: it.isEnabled && it.action == nil, key: key))   // SwiftUI drops a disabled item's action
            }
        }
        if let m = NSApp.mainMenu { walk(m, "") }
        if let d = try? JSONEncoder().encode(out) { try? d.write(to: URL(fileURLWithPath: file)) }
        let dead = out.filter(\.dead).map(\.path)
        return dead.isEmpty ? nil : "Dead menu items: " + dead.joined(separator: "; ")
    }

    static func run(file: String, press: Bool, only: String?) async {
        var items: [Item] = []
        // (Not forcing AXEnhancedUserInterface: with it SwiftUI rebuilt its accessibility tree on every meter
        // update and the main thread saturated — 3.0.1 finding, see the QC report.)
        var openedMenu: NSMenu? = nil
        let menuObs = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { n in
            guard let m = n.object as? NSMenu else { return }
            MainActor.assumeIsolated {
                openedMenu = m
                m.perform(#selector(NSMenu.cancelTrackingWithoutAnimation), with: nil, afterDelay: 0.25,
                          inModes: [.eventTracking, .modalPanel, .default])
            }
        }
        defer { NotificationCenter.default.removeObserver(menuObs) }
        let wins = NSApp.windows.filter { $0.isVisible && $0.level == .normal && !$0.title.isEmpty || ($0.isVisible && $0.identifier != nil) }
            .filter { w in only.map { o in (w.identifier?.rawValue ?? "").localizedCaseInsensitiveContains(o) || w.title.localizedCaseInsensitiveContains(o) } ?? true }
        for w in wins {
            let wname = w.title.isEmpty ? (w.identifier?.rawValue ?? "?") : w.title
            let keys = controls(w).map { ($0.key, $0.role, $0.label) }
            for (key, r, l) in keys {
                guard w.isVisible else { break }
                guard let now = controls(w).first(where: { $0.key == key }) else {
                    items.append(Item(window: wname, role: r, label: l, enabled: false, action: "gone"))
                    continue
                }
                let en = enabled(now.el)
                var it = Item(window: wname, role: r, label: l, enabled: en, action: "listed")
                if !press { items.append(it); continue }
                if !en { it.action = "disabled"; items.append(it); continue }
                if let d = denied(l) { it.action = "skipped (\(d))"; items.append(it); continue }
                let before = signature()
                let winsBefore = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
                openedMenu = nil
                // a modal panel or alert opened by the press is stopped after 0.6 s
                let stopper = Timer(timeInterval: 0.6, repeats: false) { _ in
                    MainActor.assumeIsolated { if NSApp.modalWindow != nil { NSApp.stopModal() } }
                }
                RunLoop.main.add(stopper, forMode: .modalPanel)
                RunLoop.main.add(stopper, forMode: .default)
                doPress(now.el)
                try? await Task.sleep(nanoseconds: 450_000_000)
                stopper.invalidate()
                let after = signature()
                it.action = "pressed"
                it.changed = before != after || openedMenu != nil
                if let m = openedMenu { it.menu = m.items.map { $0.isSeparatorItem ? "—" : $0.title } }
                // tidy up: close what the press opened, press a toggle back
                for x in NSApp.windows where x.isVisible && !winsBefore.contains(ObjectIdentifier(x)) && x !== w {
                    if let p = x.sheetParent { p.endSheet(x) } else { x.close() }
                }
                if let s = w.attachedSheet { w.endSheet(s) }
                if r == NSAccessibility.Role.checkBox.rawValue, it.changed == true,
                   let again = controls(w).first(where: { $0.key == key }) {
                    doPress(again.el)
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                items.append(it)
            }
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(items) { try? d.write(to: URL(fileURLWithPath: file)) }
    }
}
