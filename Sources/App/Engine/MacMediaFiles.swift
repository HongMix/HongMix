import Foundation

// 3.0.8 Mac link: clips into a shared folder, and the speed of a network connection. No app types (tests/macmedia).

/// Why a file did not get into the shared folder.
enum MacFileFailure: Error { case gone, space, disk, removed }

/// Work on a folder that may stop answering. Each worker has one thread; while it hangs nothing else is started on it, and nobody waits.
final class MacShareWorker: @unchecked Sendable {
    private let q = DispatchQueue(label: "macmedia.share", qos: .utility), lock = NSLock()
    private var since: Date?, stop = false
    /// Working on something for longer than `s` without a step forward.
    func stuck(_ s: TimeInterval) -> Bool { lock.lock(); defer { lock.unlock() }; return since.map { Date().timeIntervalSince($0) > s } ?? false }
    var busy: Bool { lock.lock(); defer { lock.unlock() }; return since != nil }
    private func step() { lock.lock(); if since != nil { since = Date() }; lock.unlock() }
    func cancel() { lock.lock(); stop = true; lock.unlock() }
    private var stopped: Bool { lock.lock(); defer { lock.unlock() }; return stop }

    /// false = still at the last one.
    @discardableResult func run(_ work: @escaping () -> Void) -> Bool {
        lock.lock()
        guard since == nil else { lock.unlock(); return false }
        since = Date(); stop = false
        lock.unlock()
        q.async { [self] in
            let old = getiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD)
            setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, IOPOL_THROTTLE)
            work()
            setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, old < 0 ? IOPOL_DEFAULT : old)
            lock.lock(); since = nil; lock.unlock()
        }
        return true
    }

    /// On the worker's thread: `from` to `folder`/`name`, seen there only when it is whole. Returns the free name it got.
    func copy(_ from: String, to folder: String, name: String, reserve: Int64, progress: (Double) -> Void) -> Result<String, MacFileFailure> {
        do { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) } catch { return .failure(.disk) }
        let src = open(from, O_RDONLY | O_CLOEXEC)
        guard src >= 0 else { return .failure(.gone) }
        defer { close(src) }
        var s = stat()
        guard fstat(src, &s) == 0 else { return .failure(.gone) }
        let size = Int64(s.st_size)
        var v = statfs()
        guard statfs(folder, &v) == 0 else { return .failure(.disk) }
        if Int64(v.f_bavail) * Int64(v.f_bsize) < size + reserve { return .failure(.space) }
        let part = folder + "/." + UUID().uuidString + ".part"
        let dst = open(part, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        guard dst >= 0 else { return .failure(.disk) }
        var good = false
        defer { if !good { unlink(part) } }
        _ = fcntl(src, F_NOCACHE, 1)
        let piece = 1 << 20, buf = UnsafeMutableRawPointer.allocate(byteCount: piece, alignment: 16)
        defer { buf.deallocate() }
        var at: Int64 = 0
        while at < size {
            if stopped { close(dst); return .failure(.removed) }
            let n = read(src, buf, piece)
            if n <= 0 { close(dst); return .failure(.gone) }
            var put = 0
            while put < n {
                let w = write(dst, buf + put, n - put)
                if w < 0 { if errno == EINTR { continue }; let e = errno; close(dst); return .failure(e == ENOSPC || e == EDQUOT ? .space : .disk) }
                put += w
            }
            at += Int64(n)
            step(); progress(Double(at) / Double(max(1, size)))
        }
        guard fsync(dst) == 0 || errno == ENOTSUP || errno == EINVAL, close(dst) == 0 else { return .failure(.disk) }
        let url = URL(fileURLWithPath: name)
        for k in 1...999 {
            let free = k == 1 ? name : url.deletingPathExtension().lastPathComponent + " \(k)." + url.pathExtension
            let to = folder + "/" + free
            if access(to, F_OK) == 0 { continue }
            if rename(part, to) == 0 { good = true; return .success(free) }
            break
        }
        return .failure(.disk)
    }
}

extension MacShared {
    /// Any thread. The sub Mac puts this into its folder; the main Mac finds it only if it sees the same folder.
    static func putMarker(_ id: UUID, in folder: String) -> Bool {
        (try? Data(id.uuidString.utf8).write(to: URL(fileURLWithPath: folder + "/" + marker(id)), options: .withoutOverwriting)) != nil
    }
    static func takeMarker(_ id: UUID, in folder: String) { unlink(folder + "/" + marker(id)) }
    static func sees(_ id: UUID, in folder: String) -> Bool {
        let fd = open(folder + "/" + marker(id), O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var b = [UInt8](repeating: 0, count: 64)
        let n = read(fd, &b, 64)
        return n > 0 && String(decoding: b.prefix(n), as: UTF8.self) == id.uuidString
    }
}

/// How fast a network connection of this Mac is set (Ethernet: what cable and switch agreed on). nil = not known.
enum MacLinkSpeed {
    static func megabits(interface name: String) -> Double? {
        let index = if_nametoindex(name)
        guard index > 0 else { return nil }
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, Int32(index)], n = 0
        guard sysctl(&mib, 6, nil, &n, nil, 0) == 0, n > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: n)
        guard sysctl(&mib, 6, &buf, &n, nil, 0) == 0 else { return nil }
        return buf.withUnsafeBytes { p in
            var at = 0
            while at + MemoryLayout<if_msghdr>.size <= n {
                let h = p.loadUnaligned(fromByteOffset: at, as: if_msghdr.self)
                guard h.ifm_msglen > 0 else { return nil }
                if Int32(h.ifm_type) == RTM_IFINFO2, at + MemoryLayout<if_msghdr2>.size <= n {
                    let m = p.loadUnaligned(fromByteOffset: at, as: if_msghdr2.self)
                    if UInt32(m.ifm_index) == index { return m.ifm_data.ifi_baudrate > 0 ? Double(m.ifm_data.ifi_baudrate) / 1e6 : nil }
                }
                at += Int(h.ifm_msglen)
            }
            return nil
        }
    }
}
