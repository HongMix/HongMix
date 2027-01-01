import Foundation

/// 3.0.8 Mac link: a media file of the sub Mac dropped on the main Mac's Video Cue list. It is copied into
/// Movies/HongMix/Sub Video Cue on the main Mac and stands at the end of that player's list once it is all there.
@MainActor enum MacCueFiles {
    private static let tag = "cue"
    private static var folder: String { NSHomeDirectory() + "/Movies/HongMix/Sub Video Cue" }
    private static let look = DispatchQueue(label: "videocue.link.drop", qos: .userInitiated)
    private static var lists: [String: UUID] = [:]       // main Mac: which playlist was shown when the file began to come
    private static var waiting: [(url: URL, player: Int)] = [], running: MacFileCancelling?, busy = false

    static func join() {
        RemoteCue.shared.sendFileToMain = { u, n in MainActor.assumeIsolated { add(u, to: n) } }
        for n in 1...VideoCueEngine.maxPlayers {
            MacLink.shared.takeFiles(tag + "\(n)", folder: { name, _, from in
                let link = MacLink.shared
                guard link.host.subs.contains(where: { $0.id == from && !$0.denied.contains(MacTool.videoCue.rawValue) }),
                      let e = MacMedia.shared.engine, n <= CuePlayerPicker.count(e),
                      CueFiles.fits(name, .media) else { return nil }
                lists[from + "\(n)"] = VideoCueEngine.player(n).shownTab
                return URL(fileURLWithPath: folder)
            }, got: { u, from in
                let p = VideoCueEngine.player(n), home = NSHomeDirectory()
                guard let tab = lists.removeValue(forKey: from + "\(n)") else { return }
                let left = { AppLog.warn("Mac link: \(u.lastPathComponent) is in \(folder), but not in a cue list") }
                // the place is looked up beside the main thread, in the order of the other commands
                let taken = VideoCueHost.disk.add(still: { p.tabIDs.contains(tab) }, start: {}, work: {
                    CueFiles.file(u.path, .media, home: home) != nil && FileManager.default.fileExists(atPath: u.path)
                }, apply: { ok in
                    if !ok || p.allLists[p.tabIDs.firstIndex(of: tab) ?? 0].cues.count >= 5000 || !p.append(u.path, to: tab) { left() }
                }, changed: left)
                if !taken { left() }
            })
        }
    }

    private static func add(_ u: URL, to player: Int) {
        look.async {
            var dir: ObjCBool = false
            let ok = CueFiles.fits(u.path, .media) && FileManager.default.fileExists(atPath: u.path, isDirectory: &dir) && !dir.boolValue
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard ok else { RemoteCue.shared.message = Lf("보낼 수 없는 파일입니다: %@", u.lastPathComponent); return }
                waiting.append((u, player)); next()
            } }
        }
    }

    private static func next() {
        guard !busy, let f = waiting.first else { return }
        waiting.removeFirst(); busy = true
        let name = f.url.lastPathComponent, more = { waiting.isEmpty ? "" : " (+\(waiting.count))" }
        RemoteCue.shared.message = Lf("메인 맥으로 보내는 중: %@", name + more())
        running = MacLink.shared.sendFile(f.url, name: name, tag: tag + "\(f.player)", to: nil, progress: { p in
            RemoteCue.shared.message = Lf("메인 맥으로 보내는 중: %@", "\(name) \(Int(p * 100))%" + more())
        }, done: { e in
            busy = false; running = nil
            if let e { waiting = []; RemoteCue.shared.message = name + ": " + e } else {
                RemoteCue.shared.message = Lf("메인 맥의 목록 끝에 넣었습니다: %@", name)
                next()
            }
        })
    }
}
