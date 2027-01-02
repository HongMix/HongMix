import SwiftUI
import AppKit
import CoreImage

/// Test hook (API SnapshotView): renders a HongMix view or alert offscreen to a PNG, so layouts can be
/// checked (and release screenshots made) even when nobody is at the Mac or the screen is locked.
enum UISnapshots {
    static func render(_ name: String, to path: String, engine: SwitcherEngine) -> String? {
        // 2.9.0: never put this Mac's real addresses in a screenshot (docs are public)
        SnapshotPrivacy.active = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { SnapshotPrivacy.active = false }
        switch name.lowercased() {
        case "focusapproval": return alert(FocusGuard.approvalAlert(), to: path)
        case "focusinfo": return alert(FocusGuard.infoAlert(), to: path)
        case "encodingtest":    // 3.0.2: the popup, with the counts of TestEncoderTest "plan=…" or the project's
            return view(EncodingTestSheet(plan: plan ?? EncodingPlan(engine)) {}.environment(engine), size: nil, to: path)
        case "startup-narrow", "startup-wide":
            return view(StartupCheckView(onClose: {}).environment(engine), size: NSSize(width: name.lowercased().hasSuffix("wide") ? 1160 : 760, height: 760), to: path)
        case "startup":
            return view(StartupCheckView(onClose: {}).environment(engine), size: NSSize(width: 820, height: 700), to: path)
        // pre-show check with a forced update state: "preflight-update" (newer 2.9.1), "preflight-update:latest",
        // "preflight-update:failed", "preflight-update:<version>"; the real state comes back after the shot
        case let n where n.hasPrefix("preflight-update"):
            let arg = n.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init) ?? "2.9.1"
            let upd = UpdateCheck.shared
            let forced: UpdateCheck.State
            switch arg {
            case "latest": forced = .upToDate
            case "failed": forced = .failed
            default: forced = .newer(version: arg, url: "https://github.com/HongMix/HongMix/releases/tag/v\(arg)")
            }
            upd.forced = forced
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { upd.forced = nil }
            return view(StartupCheckView(onClose: {}).environment(engine), size: NSSize(width: 820, height: 900), to: path)
        // 3.0.4: "updatebar:offer|down|check|ready|live|done|back|<failure>[:width]" — every state of the update bar (made up)
        case let n where n.hasPrefix("updatebar:"):
            let a = n.split(separator: ":").map(String.init), k = a.count > 1 ? a[1] : "offer"
            let s = UpdateState(phase: .started, from: k == "back" ? "3.0.4" : "3.0.3", to: k == "back" ? "3.0.3" : "3.0.4", toBuild: "1", revert: k == "back", reason: nil)
            let p: UpdateInstaller.Phase
            switch k {
            case "down": p = .downloading(done: 125_000_000, total: 201_000_000)
            case "check": p = .checking
            case "ready": p = .ready("3.0.4")
            case "network": p = .failed(.network)
            case "file": p = .failed(.file)
            case "space": p = .failed(.space)
            case "place": p = .failed(.place)
            case "copy": p = .failed(.copy)
            case "onair": p = .failed(.onAir)
            case "replace": p = .failed(.update(.replace))
            case "crash": p = .failed(.update(.crash))
            case "quit": p = .failed(.update(.quit))
            default: p = .idle
            }
            UpdateInstaller.shared.forced = (p, k == "done" || k == "back" ? s : nil, k == "live" ? "REC" : nil)
            UpdateCheck.shared.forced = .newer(version: "3.0.4", url: UpdateCheck.fallbackPage)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { UpdateInstaller.shared.forced = nil; UpdateCheck.shared.forced = nil }
            return view(UpdateBanner().frame(width: CGFloat(a.count > 2 ? Double(a[2]) ?? 760 : 760)).background(Color(white: 0.12)), size: nil, to: path)
        // 2.9.1: FX settings popover per kind ("fxeditor:gate" …), first input with audio, read-only copy of its FX
        case let n where n.hasPrefix("fxeditor"):
            let k = PluginKind(rawValue: String(n.split(separator: ":").last ?? "")) ?? .gate
            let fx = engine.inputs.first { $0.hasAudio }?.audioFX ?? AudioFX()
            return view(PluginEditor(kind: k, fx: .constant(fx)).environment(engine).background(Color(white: 0.16)),
                        size: nil, to: path)
        // 2.9.1: FX › Audio delay… popover content for a file input and a live input
        case "fxdelay":
            let media = engine.inputs.first { $0.kind == .media }
            let live = engine.inputs.first { $0.kind != .media && $0.hasAudio }
            return view(VStack(alignment: .leading, spacing: 0) {
                            ForEach([media, live].compactMap { $0 }, id: \.id) { i in
                                Text(i.name).font(.caption.bold()).padding([.top, .horizontal], 14)
                                AudioDelayField(input: i).padding(14).frame(width: 460)
                                Divider()
                            }
                        }.environment(engine).background(Color(white: 0.16)),
                        size: nil, to: path)
        // 3.0.2: "frameloss:losing:168", "frameloss:past:168", "frameloss:off" (made-up numbers), "framelosspopover" (what it says now)
        case let n where n.hasPrefix("frameloss:"):
            let a = n.split(separator: ":").map(String.init)
            FrameLossNotice.shared.preview(a.count > 1 ? a[1] : "off", Int64(a.count > 2 ? a[2] : "") ?? 168)
            return nil
        // 3.0.2: "recstop:disk|space|write|unknown[:tries, 6 = gave up[:kind 0-2]]", "recstop:off" (made up), "recstoppopover" (what it says now)
        case let n where n.hasPrefix("recstop:"):
            let a = n.split(separator: ":").map(String.init)
            RecordingStop.shared.preview(a.count > 1 ? a[1] : "off", Int(a.count > 2 ? a[2] : "") ?? 0, Int(a.count > 3 ? a[3] : "") ?? 0)
            return nil
        case "quitscreen":
            return view(QuitPanelPicture().frame(width: QuitPanelView.size.width, height: QuitPanelView.size.height).background(Color(white: 0.16)), size: QuitPanelView.size, to: path)
        case "pausereminder": return alert(PauseReminder.alert(engine.recordRows, minutes: engine.recordingSafety.pauseMinutes), to: path)
        case "recordbox":      // 3.0.7: with what records now, one or several
            return view(RecordBox(start: {}, close: {}).environment(engine), size: nil, to: path)
        case "recstoppopover":
            return view(RecordingStopPopover(close: {}).environment(engine).background(Color(white: 0.16)), size: nil, to: path)
        case "framelosspopover":
            return view(FrameLossPopover(close: {}).background(Color(white: 0.16)), size: nil, to: path)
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
        case "prompter":                        // the windows as HongMixApp opens them
            return view(PrompterWindow().environment(engine), size: NSSize(width: 1200, height: 760), to: path)
        case "audiomixer":
            return view(AudioMixerWindow().environment(engine), size: NSSize(width: 520, height: 640), to: path)
        case "talentcue":
            return view(TalentCueWindow().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 1100, height: 760), to: path)
        case let n where n == "maclink" || n.hasPrefix("maclink:"):      // made up: "maclink:main", ":sub-on" … (MacLinkWindow.face); alone = what it is now
            let k = String(n.dropFirst("maclink:".count)), face = k.isEmpty ? nil : MacLinkWindow.face(k)
            if !k.isEmpty, face == nil { return "unknown state" }
            return view(MacLinkWindow(made: face).environment(engine), size: MacLinkWindow.size, to: path)
        case "intercom", "intercom:small":      // 3.0.7; fill it first with TestIntercom demo:on
            let small = name.lowercased().hasSuffix("small")
            return view(IntercomWindow(forceSmall: small).environment(engine), size: small ? NSSize(width: 800, height: 120) : NSSize(width: 800, height: 680), to: path)
        case "intercom:numbers", "intercom:invite", "intercom:tally", "intercom:sound":
            guard let p = IntercomSetup.Page(rawValue: String(name.lowercased().dropFirst("intercom:".count))) else { return "unknown page" }
            return view(IntercomSetup(page: p).environment(engine).background(Color(white: 0.12)), size: IntercomSetup.size, to: path)
        case "replay", "replaydecks", "replaytake", "replaymonitor", "replaymin", "replaymonitormin":
            // 3.0.2: replaydecks / replaymonitor pick the tab first; …min = the window's minimum size with Simple Delay
            let n = name.lowercased(), d = UserDefaults.standard
            ReplayView.qcMessage = n == "replaytake" ? ReplayEngine.shared.replayToProgram() : nil      // presses Clip TAKE
            if n != "replay" { d.set(n.hasPrefix("replaymonitor"), forKey: ReplayView.monitorTabKey) }
            let size = n.hasSuffix("min") ? ReplayView.delayMinSize : NSSize(width: 1640, height: 1100)
            return view(ReplayView().environment(engine).background(Color(white: 0.08)), size: size, to: path)
        case "clipstudio":
            return view(ClipStudioWindow().environment(engine), size: NSSize(width: 1180, height: 760), to: path)
        case "clipstudio-edit":
            return view(ClipStudioWindow(editKeys: true).environment(engine), size: NSSize(width: 1180, height: 760), to: path)
        case "clipstudio-category":
            return view(ClipStudioWindow().categoryEditor(new: false).environment(engine).background(Color(white: 0.16)), size: NSSize(width: 260, height: 220), to: path)
        case "clipstudio:item":     // its "To Item…" popover
            return view(ClipStudioWindow().itemPopover.environment(engine).background(Color(white: 0.16)), size: NSSize(width: 300, height: 320), to: path)
        case "datasources":     // Data window, first source selected
            return view(DataSourcesSheet(manager: engine.dataSources, select: engine.dataSources.sources.first?.id).environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 1100, height: 820), to: path)
        // 3.0.0 data binding: "datalinksetup" (a Players CSV source + links on the first title with text fields),
        // then "datalink:popover[:n]" (link popover of text field n, 0-based), "datalink:desk" (Title Desk gallery)
        case "datalinksetup":
            return DataLinkSnapshots.setup(engine)
        case let n where n.hasPrefix("datalink:popover"):
            let idx = Int(n.split(separator: ":").last ?? "") ?? 1
            guard let t = DataLinkSnapshots.title(engine) else { return "No title input" }
            let texts = t.document.fields.filter { $0.kind == .text && $0.mode == .plain }
            guard let f = texts.indices.contains(idx) ? texts[idx] : texts.last else { return "No text field" }
            return view(DataLinkPopover(manager: engine.dataSources, title: t, fieldID: f.id).environment(engine)
                            .background(Color(white: 0.16)), size: NSSize(width: 360, height: 400), to: path)
        case "datalink:desk":
            return view(TitleDeskWindow().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 1280, height: 760), to: path)
        case let n where n.hasPrefix("titleeditor") || n.hasPrefix("titlequick"):
            // "titleeditor[:<input number>[:<field id>]]" (first table selected unless a field is named);
            // 3.0.1 "titlequick[:<input number>]": the same title in Quick Edit mode
            let titles = engine.inputs.compactMap { $0 as? TitleInput }
            let parts = name.split(separator: ":", maxSplits: 2).map(String.init)
            let num = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
            guard let t = titles.first(where: { engine.number(of: $0) == num }) ?? titles.first else { return "No title input" }
            let sel = parts.count > 2 ? parts[2] : t.document.fields.first { $0.kind == .table }?.id
            let quick = n.hasPrefix("titlequick"), was = UserDefaults.standard.bool(forKey: "titleEditorQuick")
            UserDefaults.standard.set(quick, forKey: "titleEditorQuick")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { UserDefaults.standard.set(was, forKey: "titleEditorQuick") }   // after the 1 s draw
            return view(TitleEditorSheet(title: t, select: sel)
                            .environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 900, height: 960), to: path)
        case let n where n.hasPrefix("titleimportreport:"):   // 3.0.1: the import report for a design file
            let f = String(name.dropFirst("titleimportreport:".count))
            do {
                let p = try TitleImportFlow.readNow([URL(fileURLWithPath: f)], ids: [], newTitle: true)
                return view(TitleImportReportSheet(pending: p, confirm: { _ in }, cancel: {}).padding(4).background(Color(white: 0.12)),
                            size: NSSize(width: 620, height: 760), to: path)
            } catch { return "Import failed: \(error.localizedDescription)" }
        case "titledeskbulk":      // 3.0.1: H Title Desk › Bulk from Script
            return view(TitleDeskBulkSheet(undoable: { _, c in c() }, done: {}).environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 860, height: 720), to: path)
        case "titledeskbatch":     // 3.0.1: H Title Desk › Batch edit
            return view(TitleDeskBatchEditSheet(done: {}).environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 640, height: 600), to: path)
        case let n where n.hasPrefix("captioncorrections"):   // 3.0.1: "captioncorrections[:<heard line>]"
            let add = n.hasPrefix("captioncorrections:") ? String(name.dropFirst("captioncorrections:".count)) : ""
            return view(CaptionCorrectionsSheet(captions: engine.captions, addFrom: add, done: {}).padding(4).background(Color(white: 0.12)),
                        size: NSSize(width: 700, height: 560), to: path)
        // 3.0.2 (#150): the same panel offscreen (layout / KO-EN fit; the picture may be black): "ptzvirtual-<width>"
        case let n where n.hasPrefix("ptzvirtual-"):
            guard let v = engine.inputs.compactMap({ $0 as? VirtualInput }).first(where: { $0.ptz != nil }) else { return "No Virtual PTZ input" }
            let w = CGFloat(Double(n.dropFirst("ptzvirtual-".count)) ?? 1000)
            return view(VirtualPTZControlBody(input: v).environment(engine).padding(16).frame(width: w, height: 560, alignment: .topLeading)
                            .background(Color(white: 0.12)),
                        size: NSSize(width: w, height: 560), to: path)
        case "ptzvirtual":         // 3.0.1: Tools › PTZ Control panel of the first Virtual PTZ input (live picture: real window)
            guard let v = engine.inputs.compactMap({ $0 as? VirtualInput }).first(where: { $0.ptz != nil }) else { return "No Virtual PTZ input" }
            return window(VirtualPTZControlBody(input: v).environment(engine).padding(12).frame(width: 1000, height: 560),
                          size: NSSize(width: 1000, height: 560), title: "Snapshot ptzvirtual")
        case "gtimport":        // 3.0.0: vMix GT import report (a made-up sample document)
            guard let r = GTImportSample.result() else { return "sample failed" }
            return view(GTImportSheet(result: r, save: { _ in }, cancel: {}).environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 800, height: 700), to: path)
        case "recordsettings":  // 3.0.2: the encoding load in the recording and MultiCorder settings
            return view(OutputsSheet(focusKind: .record).environment(engine), size: NSSize(width: 1060, height: 760), to: path)
        case "multicordersettings":
            return view(MultiCorderSheet().environment(engine), size: nil, to: path)
        case "replaykeep", "replaykeepmenu":        // 3.0.2: the storage part alone; …menu = the menu's items as a list
            return view(Form { Section(L("저장 위치")) { ReplayKeepRows(inline: name.lowercased() == "replaykeepmenu") } }.formStyle(.grouped)
                            .background(Color(white: 0.12)), size: NSSize(width: 632, height: 300), to: path)
        case "replaysettings":
            return view(ReplaySettingsSheet().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 720, height: 980), to: path)
        case "macros", "macros:edit":
            MacroPanel.shared.editing = name == "macros:edit"
            return view(MacroPanelWindow().environment(engine), size: NSSize(width: 1040, height: 640), to: path)
        case "macros:module":
            return view(MacroPanelModule(module: ModuleConfig(kind: .macros)).environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 340, height: 300), to: path)
        case "telestrator":
            return view(TelestratorWindow().environment(engine), size: NSSize(width: 860, height: 620), to: path)
        case "videocue":
            return view(VideoCueWindow().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 1100, height: 720), to: path)
        case "multilayouts":
            return view(MultiLayoutWindow().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 1400, height: 820), to: path)
        case "toolviewer":
            return view(ToolViewer(staged: 4).environment(engine), size: NSSize(width: 1920, height: 1080), to: path)
        case "videocall":
            return view(GuestCallWindow().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 1180, height: 720), to: path)
        case "addinput":        // Add Input, its category list (Camera selected)
            return view(InputEditorSheet(kind: .camera, editing: nil).environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 900, height: 760), to: path)
        case "addinput:omt-missing":    // 3.0.0: the OMT install help, as on a Mac without libomt
            InputEditorSheet.snapshotOMTMissing = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { InputEditorSheet.snapshotOMTMissing = false }   // drawn after 1 s
            return view(InputEditorSheet(kind: .omt, editing: nil).environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 900, height: 760), to: path)
        case let n where n.hasPrefix("addinput:"):     // 3.0.0: Add Input on another kind ("addinput:omt", "addinput:ndi" …)
            guard let k = InputKind(rawValue: String(n.dropFirst("addinput:".count))) else { return "unknown input kind" }
            return view(InputEditorSheet(kind: k, editing: nil).environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 900, height: 760), to: path)
        case "cellpopup":       // 2.8.10: a MultiView cell's popover (cell 2), offscreen
            return view(MultiViewCellMenuSnapshot(cell: 1).environment(engine).background(Color(white: 0.16)),
                        size: NSSize(width: 260, height: 420), to: path)
        case "multiview":
            return view(MultiViewEditor().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 980, height: 720), to: path)
        // 2.8.7: MultiView 1 as a 3×3 with every scope, the audio-meter cell and edge meters (test hook; path unused)
        case "mvscopetest":
            var mv = MultiViewConfig(name: engine.multiViews.first?.name ?? "MultiView 1", layout: .grid9)
            let ins = engine.inputs.map(\.id)
            var slots: [MultiViewSlot] = [.preview, .program, ins.first.map { .input($0) } ?? .auto,
                                          .empty, .empty, .empty, .empty, .empty, ins.count > 1 ? .input(ins[1]) : .auto]
            mv.slots = slots
            mv.setSpecial(MultiViewSpecial(kind: .scope, scope: .waveform), at: 3)
            mv.setSpecial(MultiViewSpecial(kind: .scope, scope: .parade), at: 4)
            mv.setSpecial(MultiViewSpecial(kind: .scope, scope: .vector), at: 5)
            mv.setSpecial(MultiViewSpecial(kind: .scope, scope: .histogram, target: "preview"), at: 6)
            mv.setSpecial(MultiViewSpecial(kind: .audio), at: 7)
            mv.meterCells = [0, 1, 2, 8]
            slots = []
            var all = engine.multiViews
            guard !all.isEmpty else { return "No MultiView" }
            mv.id = all[0].id; all[0] = mv; engine.multiViews = all
            return nil
        case "replaytest":   // test hook: replay footage into `path` (a test folder), 2 GB at most
            var r = ReplayEngine.shared.settings
            // path = "folder|cameraUUID,cameraUUID…"
            let parts = path.split(separator: "|", maxSplits: 1).map(String.init)
            r.folder = parts[0]; r.maxGB = 2; r.autoDelete = true
            if parts.count > 1 {
                var ids = parts[1].split(separator: ",").map(String.init)
                while ids.count < ReplaySettings.maxCameras { ids.append("") }
                r.cameraIDs = Array(ids.prefix(ReplaySettings.maxCameras))
            }
            ReplayEngine.shared.settings = r
            return nil
        case "recordtest":   // test hook: every recording output writes into `path` (a test folder)
            for o in engine.outputs where o.config.kind == .record { o.config.recordFolder = path }
            return nil
        case "ndiconv":      // 2.8.9 test hook: an NDI output "HM conv test" at 1280×720 and half the program rate
            var oc = OutputConfig.defaultConfig(kind: .ndi)
            oc.name = "NDI conv test"; oc.ndiName = "HM conv test"
            oc.customFormat = true; oc.fmtWidth = 1280; oc.fmtHeight = 720
            oc.fmtNum = engine.format.fpsNum % 2 == 0 && engine.format.fpsDen == 1 ? engine.format.fpsNum / 2 : engine.format.fpsNum
            oc.fmtDen = engine.format.fpsDen == 1 ? 1 : engine.format.fpsDen * 2
            engine.addOutput(oc)
            if let o = engine.outputs.last { return engine.startOutput(o) }
            return "no output"
        case "format":       // test hook: canvas format "W,H,num,den" (refused while outputs run)
            let v = path.split(separator: ",").compactMap { Int($0) }
            guard v.count == 4 else { return "W,H,num,den" }
            return engine.setFormat(VideoFormat.make(width: v[0], height: v[1], fpsNum: v[2], fpsDen: v[3])) ? nil : "refused"
        case "mvplain":     // test hook: MultiView 1 back to the standard layout
            var all = engine.multiViews
            guard !all.isEmpty else { return "No MultiView" }
            var std = MultiViewConfig.standard(); std.id = all[0].id; std.name = all[0].name
            all[0] = std; engine.multiViews = all
            return nil
        // 2.8.6: several HyperDecks / Videohubs
        case "blackmagic":
            return view(BlackmagicSettings().environment(engine).frame(width: 720, height: 620),
                        size: NSSize(width: 720, height: 620), to: path)
        case "hyperdeck":
            return view(HyperDeckWindow().environment(engine), size: NSSize(width: 620, height: 640), to: path)
        case "videohub":
            return view(VideohubWindow(), size: NSSize(width: 1100, height: 700), to: path)
        case "avsync", "avsync:face":   // B1: A/V sync window offscreen (nothing measured, no tap)
            return view(AVSyncWindow(snapshot: true, snapshotMode: name.lowercased() == "avsync" ? .flash : .face)
                            .environment(engine).frame(width: 600, height: 760), size: NSSize(width: 600, height: 760), to: path)
        case "mainmac-plugin", "mainmac-plugins", "mainmac-matrix":     // the main Mac's, on a connected sub Mac
            guard let (v, size) = MainActor.assumeIsolated({ MainMacWindows.picture(name.lowercased()) }) else { return "no plugin on the main Mac" }
            return view(v.environment(engine), size: size, to: path)
        case "audiomatrix":   // 2.9.4
            return view(BusManagerSheet(floating: true).environment(engine).frame(width: 900, height: 600),
                        size: NSSize(width: 900, height: 600), to: path)
        // 3.0.0 Virtual PTZ: the window's editor (first / selected Virtual PTZ input), the overview, the create sheet
        case "virtualptz", "virtualptz-editor", "virtualptz-overview", "virtualptz-editor-tall":
            let vp = VirtualPTZEngine.shared   // look for people for a few seconds so the letters show
            if let s = vp.inputs(engine).first(where: { $0.id == vp.selected })?.originalID ?? vp.inputs(engine).first?.originalID,
               !vp.watching.contains(s) {
                vp.watching.insert(s)
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { vp.watching.remove(s) }
            }
            let page: VirtualPTZWindow.Page = name.lowercased() == "virtualptz-overview" ? .overview : .editor
            let h: CGFloat = name.lowercased() == "virtualptz-editor-tall" ? 1180 : 820   // tall = whole controls column
            return view(VirtualPTZWindow(snapshot: true, page: page).environment(engine).frame(width: 1240, height: h),
                        size: NSSize(width: 1240, height: h), to: path)
        case "virtualptz-create":
            return view(VPTZCreateSheet(initialSource: nil, snapshot: true).environment(engine), size: NSSize(width: 560, height: 620), to: path)
        case "colormatch":   // 2.9.4
            return view(ColorMatchWindow(snapshot: true).environment(engine).frame(width: 940, height: 980),
                        size: NSSize(width: 940, height: 980), to: path)
        case "auxmatrix":    // 2.9.4 v2
            // 3.0.7: as tall as its three rows need, so the check sees all of them (the window itself scrolls)
            let auxH = CGFloat(120 + 3 * (75 + 39 * ((engine.inputs.count + 5 + 9) / 10)))
            return view(AuxMatrixWindow().environment(engine).frame(width: 900, height: auxH),
                        size: NSSize(width: 900, height: auxH), to: path)
        case "stingers":     // 2.9.4 v2 (tab: StingerSettingsTab)
            return view(StingerSettingsWindow().environment(engine).frame(width: 680, height: 900),
                        size: NSSize(width: 680, height: 900), to: path)
        case "hyperdecktile":   // the first input linked to a HyperDeck, its tile with the deck strip
            guard let id = HyperDeckEngine.shared.devices.compactMap(\.linkedInput).first,
                  let k = engine.inputs.firstIndex(where: { $0.id == id }) else { return "No input linked to a HyperDeck" }
            return view(InputBox(input: engine.inputs[k], number: k + 1, sheet: .constant(nil)).environment(engine)
                            .frame(width: 240).padding(6).background(Color(white: 0.09)), size: nil, to: path)
        case "videosettings":   // 2.8.9: Settings › Video format, frame rates listed, scan p/i
            return view(Form { CanvasPicker(formatMessage: .constant(""), expandedRates: true) }.formStyle(.grouped)
                            .environment(engine).frame(width: 720, height: 560), size: NSSize(width: 720, height: 560), to: path)
        case "outputformat":    // 2.8.9: NDI output, own format 1080i50 (from the program)
            var oc = OutputConfig.defaultConfig(kind: .ndi)
            oc.customFormat = true; oc.fmtWidth = 1920; oc.fmtHeight = 1080
            oc.fmtNum = engine.format.fpsNum % 1001 == 0 ? 30000 : 25; oc.fmtDen = engine.format.fpsDen
            let oo = OutputChannel(config: oc)
            return view(Form { OutputFormatSection(output: oo) }.formStyle(.grouped)
                            .environment(engine).frame(width: 720, height: 460), size: NSSize(width: 720, height: 460), to: path)
        case "audiodelay":      // 2.9.0: the input's Audio delay field (file input if any, else the first input)
            guard let inp = engine.inputs.first(where: { $0.kind == .media }) ?? engine.inputs.first else { return "No input" }
            return view(Form { AudioDelayField(input: inp) }.formStyle(.grouped).environment(engine)
                            .frame(width: 620, height: 170), size: NSSize(width: 620, height: 170), to: path)
        case "engine":       // 2.9.5: Settings › Engine (audio clock, Chromium, one GPU wait)
            return view(EngineOptionsSettings().environment(engine).frame(width: 640, height: 1400),
                        size: NSSize(width: 640, height: 1400), to: path)
        case "ccu":          // 2.9.6 CCU v7 window (no live picture offscreen), at its minimum size
            return view(CCURCPView(windowShown: false, selectCamera: { n in
                                       let c = CCUEngine.shared.cameras(engine)
                                       if c.indices.contains(n) { CCUEngine.shared.select(c[n].id) } },
                                   snapshot: true).environment(engine).frame(width: 1180, height: 820),
                        size: NSSize(width: 1180, height: 820), to: path)
        case "ccularge":     // 2.9.6 CCU v7 window at a large size
            return view(CCURCPView(windowShown: false, selectCamera: { n in
                                       let c = CCUEngine.shared.cameras(engine)
                                       if c.indices.contains(n) { CCUEngine.shared.select(c[n].id) } },
                                   snapshot: true).environment(engine).frame(width: 1700, height: 1060),
                        size: NSSize(width: 1700, height: 1060), to: path)
        case "ccusheet":     // 2.9.6 CCU v7: the selected camera's connection sheet
            guard let id = CCUEngine.shared.selected, let i = engine.input(withID: id) else { return "No CCU camera selected" }
            let k = CCUEngine.shared.cameras(engine).firstIndex { $0.id == id } ?? 0
            return view(CCUConnectionSheet(input: i, key: k) {}.environment(engine).background(Color(white: 0.13)),
                        size: NSSize(width: 520, height: 470), to: path)
        case let n where n.hasPrefix("features-"):      // a given width ("features-640"): nothing may be cut
            let w = CGFloat(Double(n.dropFirst("features-".count)) ?? 640)
            return view(FeaturesView(snapshot: true).environment(engine).background(Color(white: 0.13)),
                        size: NSSize(width: w, height: 2700), to: path)
        case "features":     // 3.0.1 Turn On Features (⌘N), full height
            return view(FeaturesView(snapshot: true).environment(engine).background(Color(white: 0.13)),
                        size: NSSize(width: 720, height: 2700), to: path)
        case "me2settings":  // 2.9.6: Settings › ME 2 (off: the 3 steps; on: steps + details)
            return view(ME2Settings().environment(engine).frame(width: 640, height: 1000),
                        size: NSSize(width: 640, height: 1000), to: path)
        case "settingsview":  // 2.9.6: the whole Settings window content at its fixed size (tab bar clipping)
            return view(SettingsView().environment(engine), size: NSSize(width: 860, height: 520), to: path)
        case "me2multiview":  // 2.9.6: the MultiView editor on the ready-made "ME 2" layout (made if missing; ME 2 on)
            guard engine.me2 != nil else { return "ME 2 off" }
            let id = engine.ensureME2MultiView()
            return view(MultiViewEditor(select: id).environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 980, height: 720), to: path)
        case "me2askoff":     // 2.9.6 test hook: the ME 2 window's "turn ME 2 off?" confirmation (path unused)
            NotificationCenter.default.post(name: ME2OffButton.askNotification, object: nil)
            return nil
        case "general":
            return view(GeneralSettings().frame(width: 640, height: 900), size: NSSize(width: 640, height: 900), to: path)
        case "general-tall":     // 3.0.0 release shots: the whole General tab (Safety options at the bottom)
            return view(GeneralSettings().frame(width: 640, height: 2600), size: NSSize(width: 640, height: 2600), to: path)
        case "arfollow":     // 3.0.0 release shots: AR follow window for the first video input (offscreen)
            guard let cam = engine.inputs.first(where: { $0.kind == .media }) else { return "no video input" }
            return view(ARFollowView(camera: cam).environment(engine), size: NSSize(width: 860, height: 640), to: path)
        case "outputs":      // 3.0.0 release shots: External Outputs list (with "outputsShowSource" on if set)
            return view(OutputsSheet().environment(engine), size: NSSize(width: 900, height: 640), to: path)
        case "replaysettings-tall":  // 3.0.0 release shots: Replay settings down to "REPLAY → Program" (#132)
            ReplaySettingsSheet.height = 1500
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { ReplaySettingsSheet.height = 720 }
            return view(ReplaySettingsSheet().environment(engine).background(Color(white: 0.12)),
                        size: NSSize(width: 632, height: 1532), to: path)
        // 3.0.2 (#147): the bottom bar at a given width ("bottombar-1280"), to check the pinned tools fit
        case let n where n.hasPrefix("bottombar-"):
            let w = CGFloat(Double(n.dropFirst("bottombar-".count)) ?? 1280)
            return view(BottomBar(sheet: .constant(nil), outputsSheet: .constant(nil)).environment(engine)
                            .frame(width: w, height: 46).background(Color(white: 0.09)),
                        size: NSSize(width: w, height: 46), to: path)
        case "showlist":        // 3.0.7: what the status light opens
            return view(StatusLightList {}.environment(engine).background(Color(white: 0.15)), size: NSSize(width: 340, height: 260), to: path)
        case let n where n.hasPrefix("topbar-"):
            let w = CGFloat(Double(n.dropFirst("topbar-".count)) ?? 1280)
            return view(TopBar().environment(engine).frame(width: w, height: 40).background(Color(white: 0.09)), size: NSSize(width: w, height: 40), to: path)
        case "topbar":
            return view(TopBar().environment(engine).padding(4).background(Color(white: 0.09)),
                        size: NSSize(width: 1500, height: 44), to: path)
        case "banner":
            return view(VStack(spacing: 0) { TopBar(); ControlFocusBanner(forceShow: true) }
                            .environment(engine).padding(4).background(Color(white: 0.09)),
                        size: NSSize(width: 1500, height: 72), to: path)
        // 2.1.2 / 2.1.3
        case "ccu-shown:on", "ccu-shown:off":   // 3.0.0 screenshots: the CCU window draws its picture even behind
            // other windows (HongMix runs in the background while the shot is taken; normally it pauses when covered)
            CCUSnapshot.forceShown = name.hasSuffix(":on")
            for w in NSApp.windows { NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: w) }
            return nil
        case let s where AppLanguage(rawValue: String(s.dropFirst(5))) != nil && s.hasPrefix("lang-"):   // lang-en, lang-ko …: switch the UI language (same as Settings › General)
            let l = AppLanguage(rawValue: String(name.lowercased().dropFirst(5))) ?? .en
            AppLanguage.set(l)
            UserDefaults.standard.set(l.rawValue, forKey: AppLanguage.defaultsKey)
            return nil
        case "remote":          // Settings › Network › Remote control (build 110)
            return view(Form { RemoteControlSection() }.formStyle(.grouped).environment(engine)
                            .frame(width: 640, height: 1500), size: NSSize(width: 640, height: 1500), to: path)   // 3.0.7: all of it (Settings scrolls)
        case "preflight":     // 3.0.6: the check before a stream, as it opens
            return view(PreflightSheet(proceedTitle: L("그래도 송출 시작"), onProceed: {}).environment(engine), size: nil, to: path)
        case "cleanup":
            return view(MacCleanupPanel().padding(10).frame(width: 800), size: nil, to: path)
        case "healthbanner":
            let fake = SystemHealth.Alert(time: Date(), culprits: [
                SystemHealth.Culprit(pid: 0, name: "WidgetRenderer_Activities",
                                     path: "/System/Library/CoreServices/WidgetRenderer_Activities.app/Contents/MacOS/WidgetRenderer_Activities", cpu: 196)])
            return view(VStack(spacing: 0) { TopBar(); SystemHealthBanner(preview: fake) }
                            .environment(engine).padding(4).background(Color(white: 0.09)),
                        size: NSSize(width: 1500, height: 72), to: path)
        case "rtmps":           // 3.0.0: a custom RTMPS stream output, its TLS check switch (#124)
            var c = OutputConfig.defaultConfig(kind: .stream)
            c.name = "RTMPS"; c.proto = .rtmp; c.platformID = ""; c.rtmpServer = "rtmps://live.example.com:443/app"; c.streamKey = "test-key"
            return view(OutputEditor(output: OutputChannel(config: c)).environment(engine).frame(width: 740, height: 1000),
                        size: NSSize(width: 740, height: 1000), to: path)   // 3.0.0: the Outputs sheet's stream editor minimum (was 620)
        case "encoding":
            var c = OutputConfig.defaultConfig(kind: .stream)
            c.proto = .srt; c.srtHost = "203.0.113.10"; c.cbr = true
            return view(OutputEditor(output: OutputChannel(config: c)).environment(engine).frame(width: 740, height: 1000),
                        size: NSSize(width: 740, height: 1000), to: path)   // 3.0.0: the Outputs sheet's stream editor minimum (was 620)
        default:
            // 3.0.2 (#143): "outputeditor:<output name>[:height]" — Edit Output of that output as it is now (running or
            // not), 740 wide like the Outputs sheet's editor
            if name.hasPrefix("outputeditor:") {
                let p = name.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
                guard let o = engine.outputs.first(where: { $0.config.name == p[1] }) else { return "No output \(p[1])" }
                let h = CGFloat(p.count > 2 ? Double(p[2]) ?? 1000 : 1000)
                return view(OutputEditor(output: o).environment(engine).frame(width: 740, height: h),
                            size: NSSize(width: 740, height: h), to: path)
            }
            // "inputmonitor-<n>": open the monitor window of input n (captured from the screen — it shows video)
            // "props-<n>-<tab>": Input Settings of input n on a tab (3 = Position, 6 = Layers) — 2.1.4
            let parts = name.lowercased().split(separator: "-")
            // "closeinput-<n>": the ✕ confirmation for input n as a real sheet on the switcher (answer it
            // with the DismissSheet API: 1 = Close, 2 = Cancel) — 2.3.1
            if parts.count == 2, parts[0] == "closeinput", let n = Int(parts[1]), n >= 1, n <= engine.inputs.count {
                InputCloseConfirm.close(engine.inputs[n - 1], engine: engine)
                return nil
            }
            // "layoutcheck": lays Settings › Streaming out for every platform / protocol / shape / fill and the states
            // that add text (delay, HEVC warning, changed values, long URL) at the sheet's editor width, and lists every
            // combination whose content is wider (cut off) or taller than the pane. Answered as text — 2.8.2
            if name.lowercased() == "layoutcheck" { return layoutCheck(engine: engine) }
            // "storage": Settings › Storage with this Mac's real sizes — 2.8.4
            if name.lowercased() == "storage" {
                return window(StorageSettings().environment(engine).frame(width: 860, height: 820),
                              size: NSSize(width: 860, height: 820), title: "Snapshot storage")
            }
            // "webserver": Settings › Web server, as the settings stand (no self-check) — 2.8.5
            if name.lowercased() == "webserver" {
                return window(WebServerSettings().environment(engine).frame(width: 860, height: 1000),
                              size: NSSize(width: 860, height: 1000), title: "Snapshot webserver")
            }
            // "recordings": the "move recordings to the Trash" list (nothing is moved) — 2.8.4
            if name.lowercased() == "recordings" {
                return window(RecordingPicker(done: {}).environment(engine), size: NSSize(width: 760, height: 560), title: "Snapshot recordings")
            }
            // "crashsettings": Settings › General down to the crash safety net (auto recovery options) — 2.8.4
            if name.lowercased() == "crashsettings" {
                return window(GeneralSettings().environment(engine).frame(width: 640, height: 1500),
                              size: NSSize(width: 640, height: 1500), title: "Snapshot general")
            }
            // "recovery-<restoring|done|failed|idle>": the auto recovery banner in the main window — 2.8.4
            if parts.count == 2, parts[0] == "recovery" {
                switch parts[1] {
                case "restoring": RecoveryModel.shared.preview(.restoring)
                case "done": RecoveryModel.shared.preview(.done("YouTube · " + L("녹화") + " · NDI · " + Lf("오버레이 %@개", "2")))
                case "failed": RecoveryModel.shared.preview(.failed("YouTube · " + Lf("오버레이 %@개", "1") + " — Twitch: " + L("연결 실패")))
                default: RecoveryModel.shared.preview(.idle)
                }
                return nil
            }
            // "storageclean": run the automatic log cleanup now (answers what it would leave) — 2.8.4
            if name.lowercased() == "storageclean" {
                StorageManager.shared.autoClean()
                return nil
            }
            // "freezetest": freeze HongMix for the frozen check — main thread AND picture stop for 120 s (dev only);
            // "uifreeze-<s>": only the main thread stops for s seconds, the picture keeps going — 2.8.4
            let devHooks = ProcessInfo.processInfo.environment["HONGMIX_TEST_HOOKS"] == "1"   // never in a normal launch
            if devHooks, name.lowercased() == "freezetest" {
                SwitcherEngine.testFreezeRender = true
                DispatchQueue.main.async { sleep(120); SwitcherEngine.testFreezeRender = false }
                return nil
            }
            if devHooks, parts.count == 2, parts[0] == "uifreeze", let sec = UInt32(parts[1]) {
                DispatchQueue.main.async { sleep(min(sec, 120)) }
                return nil
            }
            // "midisettings": Settings › MIDI (Mackie Control section) — 2.8.3
            if name.lowercased() == "midisettings" {
                return window(MIDISettingsView(midi: engine.midi).environment(engine)
                                .frame(width: 720, height: 820), size: NSSize(width: 720, height: 820), title: "Snapshot midi")
            }
            // "rename-<n>": the mixer strip's rename popover of input n, drawn next to that strip — 2.8.3
            if parts.count == 2, parts[0] == "rename", let n = Int(parts[1]), n >= 1, n <= engine.inputs.count {
                let input = engine.inputs[n - 1]
                let v = HStack(alignment: .top, spacing: 14) {
                    InputChannelStrip(input: input, number: n, openSettings: {}).frame(width: 64, height: 420)
                    ChannelRenameForm(name: .constant(input.name), showsNumbers: .constant(true))
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.17)))
                }
                .padding(16).environment(engine)
                return window(v, size: NSSize(width: 360, height: 460), title: "Snapshot rename")
            }
            // "escapesoon": an Escape posted inside the app in 6 s (closes a menu the tester opened with ClickWindow)
            if name.lowercased() == "escapesoon" {
                let t = Timer(timeInterval: 6, repeats: false) { _ in
                    if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                                isARepeat: false, keyCode: 53) { NSApp.postEvent(e, atStart: true) }
                }
                RunLoop.main.add(t, forMode: .common)
                return nil
            }
            // "eqspectrum": what the detailed EQ window's spectrum holds now (loudest point, dBFS) — 2.8.2
            if name.lowercased() == "eqspectrum" {
                let lv = EQSpectrumFeed.shared.snapshot()
                return String(format: "watched %d, points %d, max %.1f dBFS", EQSpectrumTap.watched, lv.count, lv.max() ?? -999)
            }
            // "detailedeq-<master|n>[-demo]": the detailed EQ window for Master or input n (a real window: live
            // spectrum); "-demo" first gives that strip a sample curve (HP 80 Hz, cut 300 Hz, presence 3 kHz) — 2.8.2
            if parts.count >= 2, parts[0] == "detailedeq" {
                let ref: String
                if parts[1] == "master" { ref = DetailedEQ.ref(bus: 0) }
                else if let n = Int(parts[1]), n >= 1, n <= engine.inputs.count { ref = DetailedEQ.ref(input: engine.inputs[n - 1].id) }
                else { return "Value=detailedeq-master|n[-demo]" }
                if parts.contains("demo") {
                    func shape(_ fx: inout AudioFX) {
                        fx.eqOn = true
                        fx.eq.hpOn = true; fx.eq.hpFreq = 80; fx.eq.hpSlope = 24
                        fx.eq.band1.gain = -2
                        fx.eq.band2 = EQBand(on: true, type: .bell, freq: 3000, gain: 4, q: 1.2)
                        fx.eq.band3.gain = 1.5
                        fx.eq.band4 = EQBand(on: true, type: .bell, freq: 300, gain: -3, q: 1.4)
                    }
                    if parts[1] == "master" {
                        var b = engine.busSettings[0]; shape(&b.fx); engine.busSettings[0] = b
                    } else if let n = Int(parts[1]) {
                        let input = engine.inputs[n - 1]; var fx = input.audioFX; shape(&fx); input.audioFX = fx
                    }
                }
                DetailedEQ.select(ref)
                return window(DetailedEQWindow().environment(engine).frame(width: 980, height: 620),
                              size: NSSize(width: 980, height: 620), title: "Snapshot eq")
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

    /// Editor pane of Settings › Streaming at its narrowest (sheet 980 − list 230 − divider) and the sheet's body height.
    static let streamPane = CGSize(width: 740, height: 640)

    static func layoutCheck(engine: SwitcherEngine) -> String {
        var cases: [(String, OutputConfig)] = []
        func add(_ n: String, _ f: (inout OutputConfig) -> Void) {
            var c = OutputConfig.defaultConfig(kind: .stream); c.name = "Stream"; f(&c); cases.append((n, c))
        }
        let long = "rtmps://very-long-ingest-server-name.region-1.example-streaming-platform.com:443/live/app/with/a/long/path"
        for p in StreamPlatform.all + [nil] {
            for a in OutputAspect.allCases { for fl in OutputFill.allCases {
                if a == .original && fl != .crop { continue }
                let tag = "\(p?.id ?? "other")/\(a.rawValue)/\(fl.rawValue)"
                add(tag) { c in if let p { c.apply(platform: p, program: engine.format) }; c.aspect = a; c.fill = fl }
                add(tag + "/changed+delay+hevc+long") { c in
                    if let p { c.apply(platform: p, program: engine.format) }
                    c.aspect = a; c.fill = fl; c.videoKbps += 3000; c.audioKbps = 320; c.fpsDivisor = 1; c.reframeHeight = 1920
                    c.outHeight = 720; c.delaySeconds = 1800; c.delayStorage = "disk"; c.videoCodec = "hevc"
                    c.rtmpServer = long; c.streamKey = "abcd-efgh-ijkl-mnop"; c.rtmpUsername = "user"; c.rtmpPassword = "pw"
                    c.name = "A very long output name for the vertical stream"
                }
            } }
        }
        for a in OutputAspect.allCases { for fl in OutputFill.allCases {
            if a == .original && fl != .crop { continue }
            for mode in ["caller", "listener"] {
                add("srt-\(mode)/\(a.rawValue)/\(fl.rawValue)") { c in
                    c.proto = .srt; c.srtMode = mode; c.srtHost = "very-long-hostname.studio.example.com"; c.srtPassphrase = "0123456789"
                    c.srtStreamID = "publish:a-very-long-stream-id/with/parts"; c.aspect = a; c.fill = fl
                }
            }
            add("custom/\(a.rawValue)/\(fl.rawValue)") { c in c.proto = .custom; c.customURL = long + "?a=1&b=2"; c.aspect = a; c.fill = fl }
        } }
        var bad: [String] = []
        for (n, c) in cases {
            let host = NSHostingController(rootView: OutputEditor(output: OutputChannel(config: c)).environment(engine)
                                            .preferredColorScheme(.dark))
            // offered exactly the pane: content that can't shrink to it answers bigger
            let fit = host.sizeThatFits(in: streamPane)
            guard fit.width.isFinite, fit.height.isFinite else { bad.append("\(n): unbounded"); continue }
            if fit.width > streamPane.width + 0.5 || fit.height > streamPane.height + 0.5 {
                bad.append("\(n): \(Int(fit.width))×\(Int(fit.height))")
            }
        }
        return "checked \(cases.count) layouts at \(Int(streamPane.width))×\(Int(streamPane.height)); too big: \(bad.count)"
            + (bad.isEmpty ? "" : "\n" + bad.joined(separator: "\n"))
    }

    private static var keep: [NSWindow] = []

    /// Views with live video (Metal) can't be drawn offscreen: open a real window titled `title`; the
    /// tester captures it by window id (screencapture -l) and closes it (File › Close Window).
    private static func window<V: View>(_ v: V, size: NSSize, title: String) -> String? {
        // one window per title: a repeated snapshot replaces the earlier one (tests call these in loops)
        for old in keep where old.title == title { old.close() }
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = title
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: v.preferredColorScheme(.dark))
        w.center()
        w.makeKeyAndOrderFront(nil)
        keep.append(w)
        // weak, and the observer goes with the window: a closed snapshot window is freed (else each one stayed in memory)
        var token: NSObjectProtocol?
        token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak w] _ in
            keep.removeAll { $0 === w }
            if let token { NotificationCenter.default.removeObserver(token) }
        }
        return nil
    }

    static var plan: EncodingPlan?
    /// "1,1,2,4,h264,h264,hevc,hevc,hd,59.94"
    static func encodingPlan(_ t: String) -> EncodingPlan? {
        let w = t.components(separatedBy: ",")
        guard w.count == 10, let a = Int(w[0]), let b = Int(w[1]), let c = Int(w[2]), let d = Int(w[3]), let f = Double(w[9]) else { return nil }
        var p = EncodingPlan()
        p.streams = a; p.record = b; p.cameras = c; p.replay = d
        p.streamCodec = w[4]; p.recordCodec = w[5]; p.cameraCodec = w[6]; p.replayCodec = w[7]
        p.uhd = w[8] == "4k"; p.fps = EncodingPlan.rates.min { abs($0 - f) < abs($1 - f) }!
        return p
    }

    private static func view<V: View>(_ v: V, size: NSSize?, to path: String) -> String? {
        // 2.9.4: an opaque dark background (the cached bitmap has none: white text came out on white)
        let host = NSHostingView(rootView: v.preferredColorScheme(.dark).background(Color(nsColor: NSColor(white: 0.11, alpha: 1))).environment(\.toolSnapshot, true))
        let sz = size ?? host.fittingSize
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: sz.width, height: sz.height),
                         styleMask: [.borderless], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(white: 0.11, alpha: 1)
        w.isReleasedWhenClosed = false
        host.sizingOptions = []      // the size is set here: a tiny view that also sizes its window can go round until AppKit ends the app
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


/// 2.9.0: while a UI snapshot is being taken, network addresses are shown as placeholders.
enum SnapshotPrivacy {
    nonisolated(unsafe) static var active = false
    static func ip(_ s: String?) -> String? {
        guard active, let s, !s.isEmpty, s != "127.0.0.1", s != "localhost" else { return s }
        return s.contains(":") && !s.contains(".") ? "fe80::…" : "192.168.x.x"
    }
    /// CCU snapshots: a camera on this Mac (test mock) shows as an example address 10.0.0.11, .12 … per CAM key.
    static func camera(_ s: String, key: Int) -> String {
        guard active else { return s }
        return s == "127.0.0.1" || s == "localhost" ? "10.0.0.\(11 + key)" : (ip(s) ?? s)
    }
    static func publicIP(_ s: String?) -> String? { active && s != nil ? "x.x.x.x" : s }
    /// any IPv4 inside a sentence (except loopback)
    static func text(_ s: String) -> String {
        guard active else { return s }
        return s.replacingOccurrences(of: #"\b(?!127\.0\.0\.1\b)\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b"#, with: "192.168.x.x", options: .regularExpression)
    }
}
