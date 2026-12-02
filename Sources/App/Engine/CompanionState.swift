import Foundation

/// GET /companion.json — everything a HongMix Companion button needs, in one small JSON object (the
/// companion-module-hongmix module polls it a few times a second; commands go through /api as before).
/// Numbers are 1-based like the vMix API; 0 = none.
enum CompanionState {
    static func json(_ e: SwitcherEngine) -> String {
        let now = Date()
        var d: [String: Any] = [:]
        d["version"] = AppInfo.version
        d["format"] = e.format.name
        d["program"] = e.number(ofID: e.programID)
        d["preview"] = e.number(ofID: e.previewID)
        d["ftb"] = e.ftbOn
        d["transitioning"] = TransitionUI.shared.transitioning
        d["recording"] = e.outputs.contains { $0.config.kind == .record && $0.running && $0.state != Int32(MC_STATE_ERROR) }
        d["streaming"] = e.anyRunning(kind: .stream)
        d["external"] = e.anyRunning(kind: .ndi) || e.anyRunning(kind: .decklink)
        d["multiCorder"] = e.multiCorderOn
        d["fullscreen"] = FullscreenOutput.shared.isShowing
        d["inputs"] = e.inputs.enumerated().map { k, i -> [String: Any] in
            ["number": k + 1, "name": i.name, "type": APIProcessor.typeName(i.kind), "tally": e.tally(of: i),
             "muted": i.muted, "volume": Int((i.volume * 100).rounded()), "playing": i.playing,
             "position": i.position, "duration": i.duration, "state": Int(i.state)]
        }
        d["overlays"] = (0..<SwitcherEngine.overlayCount).map { c -> [String: Any] in
            ["channel": c + 1, "input": e.number(ofID: e.overlayIDs[c]), "on": e.overlayOn[c]]
        }
        let vc = VideoCueEngine.shared
        let liveCue = vc.live.flatMap { vc.deckCue[$0] }
        let cues = vc.list.cues
        let names: [String] = cues.map(\.displayName)
        let liveName: String = liveCue.flatMap { names.indices.contains($0) ? names[$0] : nil } ?? ""
        let nextName: String = names.indices.contains(vc.selected) ? names[vc.selected] : ""
        let remaining: Double = vc.remaining ?? -1
        d["videoCue"] = ["selected": vc.selected + 1, "live": (liveCue ?? -1) + 1, "liveName": liveName,
                         "nextName": nextName, "remaining": remaining, "length": vc.liveLength ?? 0, "cues": names] as [String: Any]
        d["multiLayouts"] = e.inputs.enumerated().compactMap { k, i -> [String: Any]? in
            guard let m = i as? MultiLayoutInput else { return nil }
            let s = m.multiLayout
            let on = s.scenes.indices.contains(s.scene)
            return ["input": k + 1, "name": i.name, "scene": on ? s.scene + 1 : 0,
                    "sceneName": on ? s.scenes[s.scene].name : "", "scenes": s.scenes.map(\.name)]
        }
        let t = TalentCue.shared
        let rem = t.timer.remaining(at: now)
        d["talent"] = [
            "running": t.timer.running, "remaining": rem, "duration": t.timer.duration, "countUp": t.timer.countUp, "phase": t.timer.phase(at: now).rawValue,
            "timerText": timerText(t.timer.displaySeconds(at: now)), "message": t.liveMessage?.text ?? "", "blackout": t.blackout,
            "timerOnDisplay": t.timerOnDisplay, "messages": t.messages.map(\.text),
        ] as [String: Any]
        d["captions"] = e.captions.running
        d["replayRecording"] = ReplayEngine.shared.recording
        extra(e, &d)
        guard let data = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Features that live on other branches add their fields here.
    static func extra(_ e: SwitcherEngine, _ d: inout [String: Any]) {}

    /// "-1:05" in overtime, "12:30" otherwise.
    static func timerText(_ seconds: Double) -> String {
        let s = Int(abs(seconds).rounded(.down))
        return (seconds < 0 ? "-" : "") + String(format: "%d:%02d", s / 60, s % 60)
    }
}
