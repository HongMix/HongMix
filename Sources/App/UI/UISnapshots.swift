import SwiftUI
import AppKit
import CoreImage

/// Test hook (API SnapshotView): renders a HongMix view or alert offscreen to a PNG, so layouts can be
/// checked (and release screenshots made) even when nobody is at the Mac or the screen is locked.
enum UISnapshots {
    static func render(_ name: String, to path: String, engine: SwitcherEngine) -> String? {
        switch name.lowercased() {
        case "focusapproval": return alert(FocusGuard.approvalAlert(), to: path)
        case "focusinfo": return alert(FocusGuard.infoAlert(), to: path)
        case "startup":
            return view(StartupCheckView(onClose: {}).environment(engine), size: NSSize(width: 820, height: 700), to: path)
        case "display":
            return view(DisplaySettingsPanel().environment(engine), size: nil, to: path)
        case "talentframe":     // the frame a MultiView Talent cell gets (TalentFrames)
            guard let pb = TalentFrames.shared.latest else { return "no Talent frame (no MultiView with a Talent cell)" }
            let ci = CIImage(cvPixelBuffer: pb)
            guard let cg = CIContext().createCGImage(ci, from: ci.extent),
                  let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return "render failed" }
            do { try png.write(to: URL(fileURLWithPath: path)) } catch { return error.localizedDescription }
            return nil
        case "talent":
            return view(TalentDisplayView(cue: TalentCue.shared), size: NSSize(width: 1280, height: 720), to: path)
        case "talentcue":
            return view(TalentCueWindow().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 1100, height: 760), to: path)
        case "replay":
            return view(ReplayView().environment(engine).background(Color(white: 0.08)),
                        size: NSSize(width: 1640, height: 1100), to: path)
        case "datasources":     // Data window, first source selected
            return view(DataSourcesSheet(manager: engine.dataSources, select: engine.dataSources.sources.first?.id).environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 1100, height: 820), to: path)
        case let n where n.hasPrefix("titleeditor"):     // "titleeditor" or "titleeditor:<input number>", first table selected
            let titles = engine.inputs.compactMap { $0 as? TitleInput }
            let num = Int(n.split(separator: ":").last ?? "") ?? 0
            guard let t = titles.first(where: { engine.number(of: $0) == num }) ?? titles.first else { return "No title input" }
            return view(TitleEditorSheet(title: t, select: t.document.fields.first { $0.kind == .table }?.id)
                            .environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 900, height: 760), to: path)
        case "replaysettings":
            return view(ReplaySettingsSheet().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 720, height: 980), to: path)
        case "videocue":
            return view(VideoCueWindow().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 1100, height: 720), to: path)
        case "multilayouts":
            return view(MultiLayoutWindow().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 1400, height: 820), to: path)
        case "toolviewer":
            return view(ToolViewer().environment(engine), size: NSSize(width: 1920, height: 1080), to: path)
        case "videocall":
            return view(GuestCallWindow().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 1180, height: 720), to: path)
        case "addinput":        // Add Input, its category list (Camera selected)
            return view(InputEditorSheet(kind: .camera, editing: nil).environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 900, height: 760), to: path)
        case "multiview":
            return view(MultiViewEditor().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 980, height: 720), to: path)
        case "general":
            return view(GeneralSettings().frame(width: 640, height: 900), size: NSSize(width: 640, height: 900), to: path)
        case "topbar":
            return view(TopBar().environment(engine).padding(4).background(Color(white: 0.09)),
                        size: NSSize(width: 1500, height: 44), to: path)
        case "banner":
            return view(VStack(spacing: 0) { TopBar(); ControlFocusBanner(forceShow: true) }
                            .environment(engine).padding(4).background(Color(white: 0.09)),
                        size: NSSize(width: 1500, height: 72), to: path)
        // 2.1.2 / 2.1.3
        case "lang-en", "lang-ko":          // switch the UI language (same as Settings › General)
            let l: AppLanguage = name.lowercased() == "lang-en" ? .en : .ko
            AppLanguage.set(l)
            UserDefaults.standard.set(l.rawValue, forKey: AppLanguage.defaultsKey)
            return nil
        case "remote":          // Settings › Network › Remote control (build 110)
            return view(Form { RemoteControlSection() }.formStyle(.grouped).environment(engine)
                            .frame(width: 640, height: 460), size: NSSize(width: 640, height: 460), to: path)
        case "cleanup":
            return view(MacCleanupPanel().padding(10).frame(width: 800), size: nil, to: path)
        case "healthbanner":
            let fake = SystemHealth.Alert(time: Date(), culprits: [
                SystemHealth.Culprit(pid: 0, name: "WidgetRenderer_Activities",
                                     path: "/System/Library/CoreServices/WidgetRenderer_Activities.app/Contents/MacOS/WidgetRenderer_Activities", cpu: 196)])
            return view(VStack(spacing: 0) { TopBar(); SystemHealthBanner(preview: fake) }
                            .environment(engine).padding(4).background(Color(white: 0.09)),
                        size: NSSize(width: 1500, height: 72), to: path)
        case "encoding":
            var c = OutputConfig.defaultConfig(kind: .stream)
            c.proto = .srt; c.srtHost = "203.0.113.10"; c.cbr = true
            return view(OutputEditor(output: OutputChannel(config: c)).environment(engine).frame(width: 620, height: 1000),
                        size: NSSize(width: 620, height: 1000), to: path)
        default:
            // "inputmonitor-<n>": open the monitor window of input n (captured from the screen — it shows video)
            // "props-<n>-<tab>": Input Settings of input n on a tab (3 = Position, 6 = Layers) — 2.1.4
            let parts = name.lowercased().split(separator: "-")
            // "closeinput-<n>": the ✕ confirmation for input n as a real sheet on the switcher (answer it
            // with the DismissSheet API: 1 = Close, 2 = Cancel) — 2.3.1
            if parts.count == 2, parts[0] == "closeinput", let n = Int(parts[1]), n >= 1, n <= engine.inputs.count {
                InputCloseConfirm.close(engine.inputs[n - 1], engine: engine)
                return nil
            }
            // "streamsheet-<platform>[-blur|-black]": the whole Settings › Streaming sheet with an output "Sample" set up
            // for that platform (added to the project; a real window) — 2.8.2
            if parts.count >= 2, parts[0] == "streamsheet" {
                let id = parts.dropFirst().filter { !["blur", "black"].contains($0) }.joined(separator: "-")
                let o: OutputChannel
                if let x = engine.outputs.first(where: { $0.config.name == "Sample" }) { o = x } else {
                    var c = OutputConfig.defaultConfig(kind: .stream); c.name = "Sample"
                    engine.addOutput(c); o = engine.outputs.last!
                }
                var c = o.config
                if let p = StreamPlatform.find(id) { c.apply(platform: p, program: engine.format) }
                c.fill = parts.contains("blur") ? .blur : parts.contains("black") ? .black : .crop
                c.cropX = 0.5
                o.config = c
                return window(OutputsSheet(focusKind: .stream, select: o.id).environment(engine)
                                .frame(width: 1040, height: 760), size: NSSize(width: 1040, height: 760), title: "Snapshot streamsheet")
            }
            // "stream-<platform>[-blur|-black]": Settings › Streaming for a new output set up for that platform (a real
            // window: it shows live video) — 2.8.2
            if parts.count >= 2, parts[0] == "stream" {
                let id = parts.dropFirst().filter { !["blur", "black", "fx", "lower", "menu"].contains($0) }.joined(separator: "-")
                var c = OutputConfig.defaultConfig(kind: .stream)
                c.name = "Stream"
                if let p = StreamPlatform.find(id) { c.apply(platform: p, program: engine.format) }
                if parts.contains("blur") { c.fill = .blur } else if parts.contains("black") { c.fill = .black }
                OutputEditor.snapshotLower = parts.contains("lower")
                if parts.contains("fx") { c.metalFXUpscale = true; c.cropX = 0.35; c.videoKbps += 2000 }
                let r = window(OutputEditor(output: OutputChannel(config: c)).environment(engine)
                                .frame(width: 820, height: 1180), size: NSSize(width: 820, height: 1180), title: "Snapshot stream")
                if parts.contains("menu") {
                    // the tester opens the platform list (ClickWindow); 6 s after the window it closes with an Escape
                    // posted inside the app (a timer that also runs while the menu tracks)
                    let t = Timer(timeInterval: 6, repeats: false) { _ in
                        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                                    isARepeat: false, keyCode: 53) { NSApp.postEvent(e, atStart: true) }
                    }
                    RunLoop.main.add(t, forMode: .common)
                }
                return r
            }
            // "editor-<n>": the source / connection editor of input n (SRT list, link advice) — 2.2.1
            // "new-<kind>": the Add Input source editor for a new input of that kind (manual screenshots) — 2.2.5
            if parts.count == 2, parts[0] == "new", let k = InputKind.allCases.first(where: { $0.rawValue.lowercased() == parts[1] }) {
                return window(InputEditorSheet(kind: k, editing: nil).environment(engine)
                                .frame(width: 820, height: 640), size: NSSize(width: 820, height: 640), title: "Snapshot props")
            }
            // "editorview-<n>": the same editor drawn offscreen to `path` (no live video in it, e.g. PDF / PowerPoint
            // slides) — works with the display asleep — 2.3.3
            if parts.count == 2, parts[0] == "editorview", let n = Int(parts[1]), n >= 1, n <= engine.inputs.count {
                let i = engine.inputs[n - 1]
                return view(InputEditorSheet(kind: i.kind, editing: i).environment(engine)
                                .frame(width: 820, height: 640), size: NSSize(width: 820, height: 640), to: path)
            }
            if parts.count == 2, parts[0] == "editor", let n = Int(parts[1]), n >= 1, n <= engine.inputs.count {
                let i = engine.inputs[n - 1]
                return window(InputEditorSheet(kind: i.kind, editing: i).environment(engine)
                                .frame(width: 820, height: 640), size: NSSize(width: 820, height: 640), title: "Snapshot props")
            }
            // "props-<n>-6-all": Layers tab with every layer selected (align panel) — 2.1.8
            if parts.count == 4, parts[0] == "props", parts[3] == "all", let n = Int(parts[1]), let t = Int(parts[2]),
               t == 6, n >= 1, n <= engine.inputs.count {
                LayersEditor.snapshotSelectAll = true
                return window(InputPropertiesSheet(input: engine.inputs[n - 1], initialTab: t).environment(engine)
                                .frame(width: 1240, height: 860), size: NSSize(width: 1240, height: 860), title: "Snapshot props")
            }
            if parts.count == 3, parts[0] == "props", let n = Int(parts[1]), let t = Int(parts[2]),
               n >= 1, n <= engine.inputs.count {
                return window(InputPropertiesSheet(input: engine.inputs[n - 1], initialTab: t).environment(engine)
                                .frame(width: 1240, height: 860), size: NSSize(width: 1240, height: 860), title: "Snapshot props")
            }
            // "layers-<n>": Layers editor of input n, layer 1 selected, Crop mode — 2.1.4
            if parts.count == 2, parts[0] == "layers", let n = Int(parts[1]), n >= 1, n <= engine.inputs.count {
                return window(LayersEditor(input: engine.inputs[n - 1], previewCropMode: true).environment(engine)
                                .padding(12).frame(width: 1240, height: 860), size: NSSize(width: 1240, height: 860), title: "Snapshot layers")
            }
            if name.lowercased().hasPrefix("inputmonitor-"), let n = Int(name.dropFirst(13)),
               n >= 1, n <= engine.inputs.count {
                InputMonitorWindow.show(engine.inputs[n - 1], engine: engine)
                return nil
            }
            return "Unknown view \(name)"
        }
    }

    private static var keep: [NSWindow] = []

    /// Views with live video (Metal) can't be drawn offscreen: open a real window titled `title`; the
    /// tester captures it by window id (screencapture -l) and closes it (File › Close Window).
    private static func window<V: View>(_ v: V, size: NSSize, title: String) -> String? {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = title
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: v.preferredColorScheme(.dark))
        w.center()
        w.makeKeyAndOrderFront(nil)
        keep.append(w)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            keep.removeAll { $0 === w }
        }
        return nil
    }

    private static func view<V: View>(_ v: V, size: NSSize?, to path: String) -> String? {
        let host = NSHostingView(rootView: v.preferredColorScheme(.dark))
        let sz = size ?? host.fittingSize
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: sz.width, height: sz.height),
                         styleMask: [.borderless], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(white: 0.11, alpha: 1)
        w.isReleasedWhenClosed = false
        w.contentView = host
        host.frame = NSRect(origin: .zero, size: sz)
        w.orderFrontRegardless()
        keep.append(w)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            host.layoutSubtreeIfNeeded()
            write(host, to: path)
            w.orderOut(nil)
            keep.removeAll { $0 === w }
        }
        return nil
    }

    private static func alert(_ a: NSAlert, to path: String) -> String? {
        a.window.appearance = NSAppearance(named: .darkAqua)
        a.layout()
        guard let v = a.window.contentView else { return "No alert view" }
        a.window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        a.window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            write(v, to: path)
            a.window.orderOut(nil)
        }
        return nil
    }

    private static func write(_ v: NSView, to path: String) {
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
