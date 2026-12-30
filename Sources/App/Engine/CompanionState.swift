import Foundation

/// GET /companion.json — everything a HongMix Companion button needs, in one small JSON object (the
/// companion-module-hongmix module polls it a few times a second; commands go through /api as before).
/// Numbers are 1-based like the vMix API; 0 = none.
enum CompanionState {
    static func json(_ e: SwitcherEngine) -> String {
        let d = dict(e)
        // NaN / inf (a file whose length isn't known yet) would make JSONSerialization raise an exception that
        // `try?` doesn't catch — and Companion polls 4× a second: check first
        guard JSONSerialization.isValidJSONObject(d),
              let data = try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// 2.9.5: the fields as a dictionary — /companion.json as before, and the base of /api/state (APIState).
    static func dict(_ e: SwitcherEngine) -> [String: Any] {
        let now = Date()
        var d: [String: Any] = [:]
        d["version"] = AppInfo.version
        d["format"] = e.apiFormatName
        d["formatLabel"] = e.formatLabel
        d["scan"] = e.scanInterlaced ? "i" : "p"
        d["program"] = e.number(ofID: e.programID)
        d["preview"] = e.number(ofID: e.previewID)
        d["ftb"] = e.ftbOn
        d["transitioning"] = TransitionUI.shared.transitioning
        d["recording"] = e.outputs.contains { $0.config.kind == .record && $0.running && $0.state != Int32(MC_STATE_ERROR) }
        d["streaming"] = e.anyRunning(kind: .stream)
        // running but no stream connected (platform ended it, network gone, reconnecting)
        // the STREAM key turns orange on a lost connection only with the app's option on (Settings › General), like the ON AIR chip
        d["streamConnected"] = !UserDefaults.standard.bool(forKey: "onAirShowsConnection")
            || e.outputs.contains { $0.config.kind == .stream && $0.running && $0.state == Int32(MC_STATE_RUNNING) }
        d["external"] = e.anyExternalRunning
        d["multiCorder"] = e.multiCorderOn
        // 3.0.7: true = every recording of that kind is paused; some = the count
        let rows = e.recordRows, files = rows.filter { !$0.iso }, isos = rows.filter(\.iso)
        d["recordingPaused"] = !files.isEmpty && files.allSatisfy { $0.pausedSince != nil }
        d["recordingPausedCount"] = files.filter { $0.pausedSince != nil }.count
        d["multiCorderPaused"] = !isos.isEmpty && isos.allSatisfy { $0.pausedSince != nil }
        d["multiCorderPausedCount"] = isos.filter { $0.pausedSince != nil }.count
        // whole seconds since the earliest pause that still lasts, -1 = none
        let rested = { (rows: [RecordRow]) in rows.compactMap(\.pausedSince).min().map { max(0, Int(Date().timeIntervalSince($0))) } ?? -1 }
        d["recordingPausedSeconds"] = rested(files)
        d["multiCorderPausedSeconds"] = rested(isos)
        d["changesDirectLive"] = e.changesDirectLive       // false: changes to what is on air wait for the take
        d["heldChanges"] = e.heldChangeCount
        d["fullscreen"] = FullscreenOutput.shared.isShowing
        d["inputs"] = e.inputs.enumerated().map { k, i -> [String: Any] in
            ["number": k + 1, "name": i.name, "type": APIProcessor.typeName(i.kind), "tally": e.tally(of: i),
             "muted": i.muted, "volume": safeInt((fin(Double(i.volume)) * 100).rounded()), "playing": i.playing,
             "position": fin(i.position), "duration": fin(i.duration), "state": Int(i.state),
             "ptzTracking": PTZManager.shared.isTracking(i.id)]
        }
        d["intercom"] = IntercomEngine.shared.apiState                // 3.0.7
        d["virtualPTZ"] = VirtualPTZEngine.shared.companionState(e)   // 3.0.0
        d["overlays"] = (0..<SwitcherEngine.overlayCount).map { c -> [String: Any] in
            ["channel": c + 1, "input": e.number(ofID: e.overlayIDs[c]), "on": e.overlayOn[c] && !e.overlayWaiting(c + 1)]
        }
        // Aux 1–3 = Output 2–4: what each carries (input number when it's an input, else 0)
        d["aux"] = (2...4).map { b -> [String: Any] in
            let s = e.busSources[b - 2]
            if case .input(let id) = s { return ["aux": b - 1, "output": b, "input": e.number(ofID: id), "source": "Input"] }
            let token: String
            switch s {
            case .program, .programWithout: token = "Program"
            case .preview: token = "Preview"
            case .clean: token = "Clean"
            case .me(let n): token = "ME\(n)"
            case .multiview, .multiviewID: token = "MultiView"
            case .overlaysAlpha, .overlaysAlphaStraight: token = "Alpha"
            default: token = ""
            }
            return ["aux": b - 1, "output": b, "input": 0, "source": token]
        }
        func cueState(_ vc: VideoCueEngine) -> [String: Any] {
            let names: [String] = vc.list.cues.map(\.displayName)
            let liveName: String = vc.liveCue?.displayName ?? ""          // 2.6.x: decks hold cues, not list indices
            let nextName: String = names.indices.contains(vc.selected) ? names[vc.selected] : ""
            let remaining: Double = fin(vc.remaining ?? -1, or: -1)
            return ["player": vc.number, "selected": vc.selected + 1, "live": (vc.liveIndex ?? -1) + 1, "liveName": liveName,
                    "nextName": nextName, "remaining": remaining, "length": fin(vc.liveLength ?? 0), "cues": names]
        }
        d["videoCue"] = cueState(.shared)
        d["videoCuePlayers"] = VideoCueEngine.players.map(cueState)
        d["multiLayouts"] = e.inputs.enumerated().compactMap { k, i -> [String: Any]? in
            guard let m = i as? MultiLayoutInput else { return nil }
            let s = m.multiLayout
            let on = s.scenes.indices.contains(s.scene)
            return ["input": k + 1, "name": i.name, "scene": on ? s.scene + 1 : 0,
                    "sceneName": on ? s.scenes[s.scene].name : "", "scenes": s.scenes.map(\.name)]
        }
        let t = TalentCue.shared
        let rem = fin(t.timer.remaining(at: now))
        d["talent"] = [
            "running": t.timer.running, "remaining": rem, "duration": fin(t.timer.duration), "countUp": t.timer.countUp, "phase": t.timer.phase(at: now).rawValue,
            "timerText": timerText(t.timer.displaySeconds(at: now)), "message": t.liveMessage?.text ?? "", "blackout": t.blackout,
            "timerOnDisplay": t.timerOnDisplay, "messages": t.messages.map(\.text),
        ] as [String: Any]
        d["captions"] = e.captions.running
        d["replayRecording"] = ReplayEngine.shared.recording
        d["replayDelay"] = ReplayEngine.shared.delayState()     // 3.0.2 Simple Delay: channel A, B
        d["replayDelaySoundOnly"] = e.delayOnMixes
        CCUEngine.shared.state(e, &d)       // 2.9.6: CCU panel values per CAM key
        d["dataSources"] = e.dataSources.sources.enumerated().map { k, s -> [String: Any] in    // 3.0.0
            var age = -1, stale = false, failed = false
            switch s.freshness(now: now) {
            case .fresh: age = s.lastSuccess.map { max(0, Int(now.timeIntervalSince($0))) } ?? -1
            case .stale(let a): age = a; stale = true
            case .failed(let a): age = a; stale = true; failed = true
            }
            return ["number": k + 1, "name": s.config.name, "rows": s.rows.count, "row": s.rows.isEmpty ? 0 : s.config.row + 1,
                    "stale": stale, "failed": failed, "ageSeconds": age,
                    "freezeOnAir": s.config.freezeOnAir, "keepLast": s.config.keepLast]
        }
        MixEffectsAPI.state(e, &d)          // 2.9.6: "me2" ({"on": false} while off) and "master"
        extra(e, &d)
        return d
    }

    /// Features that live on other branches add their fields here.
    static func extra(_ e: SwitcherEngine, _ d: inout [String: Any]) {}

    /// "-1:05" in overtime, "12:30" otherwise.
    static func fin(_ v: Double, or z: Double = 0) -> Double { v.isFinite ? v : z }

    static func timerText(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let s = Int(min(abs(seconds), 1e7).rounded(.down))
        return (seconds < 0 ? "-" : "") + String(format: "%d:%02d", s / 60, s % 60)
    }
}
