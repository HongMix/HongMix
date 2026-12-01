import Foundation

/// Checks a media file in a short-lived separate process (`HongMix --probe <file>`: mc_probe_file opens it and
/// decodes its first picture) before HongMix itself opens it. A file that crashes or hangs the decoder does so
/// in that process: the switcher, its outputs and the show carry on, and the file is marked unusable.
enum MediaProbe {
    enum Verdict: Equatable {
        case usable(String)         // e.g. "1920×1080 · 50 fps · h264"
        case unusable(String)       // the reason, for the operator
        var isUsable: Bool { if case .usable = self { return true } else { return false } }
    }
    static let flag = "--probe"
    static var timeout = 8.0        // var: tests shorten it
    static let maxSide = 8192       // larger pictures are refused (memory, GPU texture limits)

    /// Exit code of a child that crashed: crashSignalBase + the signal (no crash report, no "quit unexpectedly").
    static let crashSignalBase: Int32 = 100

    /// The child process: probe, print one JSON line, exit (0 = usable). Never returns.
    static func runChild(_ path: String) -> Never {
        // a crash in the decoder ends this process quietly with a code the parent reads: macOS would otherwise
        // write a crash report and show "HongMix quit unexpectedly" in the middle of a show
        let stack = UnsafeMutableRawPointer.allocate(byteCount: 64 * 1024, alignment: 16)
        var alt = stack_t(ss_sp: stack, ss_size: 64 * 1024, ss_flags: 0)
        sigaltstack(&alt, nil)                              // also catches a stack overflow
        for sig in [SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGFPE, SIGTRAP] {
            var a = sigaction()
            a.__sigaction_u.__sa_handler = { s in _exit(MediaProbe.crashSignalBase + s) }
            a.sa_flags = SA_ONSTACK
            sigaction(sig, &a, nil)
        }
        // test hooks (tests and demos): prove that a crash or a hang stays in this process
        if path.hasSuffix(".hongmix-crash-test") { abort() }
        if path.hasSuffix(".hongmix-hang-test") { sleep(3600) }
        var out = [CChar](repeating: 0, count: 1024)
        let r = mc_probe_file(path, &out, Int32(out.count))
        print(String(cString: out))
        fflush(stdout)
        exit(r == 0 ? 0 : 1)
    }

    private static var cache: [String: Verdict] = [:]           // main thread; key = path + size + date
    private static var waiting: [String: [(Verdict) -> Void]] = [:]
    private static let queue: OperationQueue = {               // at most two probes at once, no blocked threads
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 2
        q.qualityOfService = .utility
        return q
    }()

    private static func key(_ path: String) -> String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        let size = (a[.size] as? NSNumber)?.int64Value ?? 0
        let date = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(path)|\(size)|\(date)"
    }

    /// Main thread: the verdict when this file (as it is now) was checked before.
    static func cached(_ path: String) -> Verdict? {
        guard let k = key(path) else { return .unusable(L("파일 없음")) }
        return cache[k]
    }

    /// Main thread. Calls back on the main thread (at once when cached).
    static func check(_ path: String, _ done: @escaping (Verdict) -> Void) {
        guard let k = key(path) else { done(.unusable(L("파일 없음"))); return }
        if let v = cache[k] { done(v); return }
        if waiting[k] != nil { waiting[k]?.append(done); return }
        waiting[k] = [done]
        queue.addOperation {
            let v = runProbe(path)
            DispatchQueue.main.async {
                cache[k] = v
                if !v.isUsable { AppLog.warn("Media check: \((path as NSString).lastPathComponent) not usable: \(v)") }
                waiting.removeValue(forKey: k)?.forEach { $0(v) }
            }
        }
    }

    /// Runs the child and judges it (any thread; tests/mediaprobe calls it directly).
    static func runProbe(_ path: String) -> Verdict {
        guard let exe = Bundle.main.executableURL else { AppLog.warn("Media check: no executable path, file not checked"); return .usable("") }
        let p = Process()
        p.executableURL = exe
        p.arguments = [flag, path]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        let ended = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in ended.signal() }
        do { try p.run() } catch {                          // can't check: behave as before, but say so
            AppLog.warn("Media check: could not start the check (\(error.localizedDescription)), \((path as NSString).lastPathComponent) not checked")
            return .usable("")
        }
        if ended.wait(timeout: .now() + timeout) == .timedOut {
            kill(p.processIdentifier, SIGKILL)
            _ = ended.wait(timeout: .now() + 2)
            return .unusable(Lf("파일을 여는 중 멈춤 (%@초)", "\(Int(timeout))"))
        }
        let crashed = p.terminationReason == .uncaughtSignal
            || (p.terminationStatus > crashSignalBase && p.terminationStatus <= crashSignalBase + 32)
        if crashed { return .unusable(L("이 파일에서 디코더가 멈춤 (크래시)")) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .unusable(L("파일을 확인할 수 없음"))
        }
        let w = j["width"] as? Int ?? 0, h = j["height"] as? Int ?? 0
        guard j["ok"] as? Bool == true else { return .unusable(Lf("재생할 수 없음: %@", j["reason"] as? String ?? "")) }
        if max(w, h) > maxSide { return .unusable(Lf("해상도가 너무 큼 (%@)", "\(w)×\(h)")) }
        let fps = j["fps"] as? Double ?? 0
        let codec = j["codec"] as? String ?? ""
        return .usable(w > 0 ? "\(w)×\(h) · \(String(format: "%g", (fps * 100).rounded() / 100)) fps · \(codec)" : L("소리만"))
    }
}
