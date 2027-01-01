import Foundation
import CryptoKit

// Large files between the two Macs, each on its own signed-in connection next to the control one: never in the way of
// commands, read and written at the lowest disk priority, limited in speed. No app types (tests/maclink).
//
//   sender: offer(name, size, SHA-256, kind) ▶  receiver: accept(from byte …) or finished(error)
//           chunk, chunk, … end              ▶            got(bytes) …, then finished(why = nil: the hash fits, renamed)

enum LinkFileError: String { case gone, changed, refused, space, disk, hash, removed }

/// State of a file on its way, for whoever sends it.
struct LinkFileState: Equatable {
    enum Step: Equatable { case preparing, waiting, sending, done, failed(LinkFileError), cancelled }
    var step = Step.preparing
    var sent: Int64 = 0, size: Int64 = 0
    var over: Bool { switch step { case .done, .failed, .cancelled: return true; default: return false } }
}

/// Disk work on a thread that steps back for everybody else, and stays out of the file cache.
enum LinkDisk {
    static func low<T>(_ f: () throws -> T) rethrows -> T {
        let old = getiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD)
        setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, IOPOL_THROTTLE)
        defer { setiopolicy_np(IOPOL_TYPE_DISK, IOPOL_SCOPE_THREAD, old < 0 ? IOPOL_DEFAULT : old) }
        return try f()
    }
    static func open(_ path: String, _ flags: Int32) -> Int32 {
        let fd = Darwin.open(path, flags | O_NOFOLLOW | O_CLOEXEC, 0o644)
        if fd >= 0 { _ = fcntl(fd, F_NOCACHE, 1) }
        return fd
    }
    static func read(_ fd: Int32, _ n: Int, at: Int64) -> Data? {
        var d = Data(count: n), got = 0
        while got < n {
            let r = d.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + got, n - got, at + Int64(got)) }
            if r < 0 { if errno == EINTR { continue }; return nil }
            if r == 0 { break }
            got += r
        }
        return d.prefix(got)
    }
    static func write(_ fd: Int32, _ d: Data, at: Int64) -> Bool {
        var put = 0
        while put < d.count {
            let r = d.withUnsafeBytes { pwrite(fd, $0.baseAddress! + put, d.count - put, at + Int64(put)) }
            if r < 0 { if errno == EINTR { continue }; return false }
            put += r
        }
        return true
    }
    /// SHA-256 of the first `n` bytes. `go` false = stop.
    static func hash(_ fd: Int32, _ n: Int64, go: () -> Bool) -> SHA256? {
        var h = SHA256(), at: Int64 = 0
        while at < n {
            guard go(), let d = read(fd, Int(min(1 << 20, n - at)), at: at), !d.isEmpty else { return nil }
            h.update(data: d); at += Int64(d.count)
        }
        return h
    }
    static func text(_ h: SHA256) -> String { h.finalize().map { String(format: "%02x", $0) }.joined() }
}

final class LinkFileSender: @unchecked Sendable {          // on the link's queue only
    let id = UUID().uuidString, url: URL, name: String, kind: String, peer: String
    /// On the link's queue.
    var onState: ((LinkFileState) -> Void)?
    private(set) var state = LinkFileState() { didSet { if state != oldValue { onState?(state) } } }
    fileprivate var retryAt = 0.0
    private let q: DispatchQueue, disk = DispatchQueue(label: "maclink.file.send", qos: .utility)
    private var sha = "", fd: Int32 = -1, mtime = timespec()
    private var conn: LinkConn?, at: Int64 = 0, reading = false, ended = false
    private var pace: LinkPace
    private let stop = LinkAlive()
    static let piece = 256 * 1024

    init(_ url: URL, name: String?, kind: String, peer: String, megabits: Double, queue: DispatchQueue) {
        self.url = url; self.name = LinkFileName.clean(name ?? url.lastPathComponent); self.kind = kind; self.peer = peer; q = queue
        pace = LinkPace(megabits: megabits)
    }
    deinit { if fd >= 0 { close(fd) } }

    private func stamp(_ fd: Int32) -> (Int64, timespec)? {
        var s = stat()
        return fstat(fd, &s) == 0 && s.st_mode & S_IFMT == S_IFREG ? (Int64(s.st_size), s.st_mtimespec) : nil
    }

    fileprivate func prepare() {
        disk.async { [self] in
            let f = LinkDisk.open(url.path, O_RDONLY)
            guard f >= 0, let (size, m) = stamp(f) else { if f >= 0 { close(f) }; q.async { self.end(.failed(.gone)) }; return }
            q.async { self.state.size = size }
            let h = LinkDisk.low { LinkDisk.hash(f, size) { stop.yes } }
            q.async { [self] in
                fd = f; mtime = m
                guard !state.over else { return }
                guard let h else { end(.failed(.gone)); return }
                sha = LinkDisk.text(h)
                state.step = .waiting
            }
        }
    }

    fileprivate func attach(_ c: LinkConn) {
        guard state.step == .waiting, conn == nil else { c.close(.off); return }
        conn = c
        c.deadAfter = 15; c.stuckAfter = 60
        ended = false
        c.onMessage = { [weak self] m in self?.got(m) }
        c.onRoom = { [weak self] in self?.more() }
        c.onClose = { [weak self] _ in self?.lost() }
        c.send(LinkMessage(kind: .offer, head: .init(name: name, size: state.size, sha: sha, kind: kind)))
    }

    private func got(_ m: LinkMessage) {
        switch m.kind {
        case .accept:
            guard state.step == .waiting, let a = m.head.at, a >= 0, a <= state.size else { return }
            at = a
            state.sent = a; state.step = .sending
            more()
        case .got:
            if state.step == .sending, let a = m.head.at { state.sent = max(state.sent, min(a, state.size)) }
        case .finished:
            guard let w = m.head.why else { state.sent = state.size; end(.done); return }
            end(.failed(LinkFileError(rawValue: w) ?? .refused))
        default: break
        }
    }

    private func more() {
        guard state.step == .sending, !reading, !ended, let conn, conn.unsent < 1 << 20 else { return }
        if at >= state.size {
            ended = true
            conn.send(LinkMessage(kind: .end))
            return
        }
        reading = true
        let n = Int(min(Int64(Self.piece), state.size - at)), from = at, f = fd, size = state.size, m = mtime
        let wait = pace.wait(n, now: MacLinkProto.now)
        disk.asyncAfter(deadline: .now() + wait) { [weak self, weak conn] in
            guard let self else { return }
            let d = LinkDisk.low { LinkDisk.read(f, n, at: from) }
            let same = self.stamp(f).map { $0.0 == size && $0.1.tv_sec == m.tv_sec && $0.1.tv_nsec == m.tv_nsec } ?? false
            self.q.async { [weak self, weak conn] in
                guard let self else { return }
                self.reading = false
                guard let conn, conn === self.conn, self.state.step == .sending else { self.more(); return }
                guard let d, d.count == n, same else { self.end(.failed(d == nil ? .disk : .changed)); return }
                conn.send(LinkMessage(kind: .chunk, head: .init(at: from), body: d))
                self.at = from + Int64(n)
                self.more()
            }
        }
    }

    private func lost() {
        conn = nil
        guard !state.over else { return }
        state.step = .waiting
        retryAt = MacLinkProto.now + 2
    }

    func end(_ s: LinkFileState.Step) {
        guard !state.over else { return }
        state.step = s
        stop.end()
        let c = conn
        conn = nil
        if s == .cancelled { c?.send(LinkMessage(kind: .bye, head: .init(why: "cancel"))) }
        else if case .failed = s { c?.send(LinkMessage(kind: .bye, head: .init(why: "cancel"))) }
        // the message above leaves first
        if let c { q.asyncAfter(deadline: .now() + 0.3) { c.close(.off) } }
    }
    fileprivate var waits: Bool { state.step == .waiting && conn == nil }
    fileprivate func tick(_ now: Double) { conn?.tick(now) }
}

/// One file coming in.
private final class LinkFileReceiver: @unchecked Sendable {          // on the link's queue only
    let c: LinkConn, peer: String
    private let q: DispatchQueue, disk = DispatchQueue(label: "maclink.file.receive", qos: .utility)
    private var fd: Int32 = -1, part = "", at: Int64 = 0, told: Int64 = 0, hash = SHA256()
    private let folder: URL, name: String, sha: String, size: Int64
    private let stop = LinkAlive()
    var onDone: ((URL) -> Void)?

    init(_ c: LinkConn, peer: String, folder: URL, name: String, sha: String, size: Int64, queue: DispatchQueue) {
        self.c = c; self.peer = peer; self.folder = folder; self.name = name; self.sha = sha; self.size = size; q = queue
    }
    /// All of the file work, also closing, on `disk`; `stop` ends it when the connection is gone.
    func gone() { stop.end(); disk.async { [self] in shut() } }
    private func shut() { if fd >= 0 { close(fd); fd = -1 } }

    private func finish(_ e: LinkFileError?, delete: Bool = false) {
        shut()
        if delete { unlink(part) }
        q.async { [c] in
            c.send(LinkMessage(kind: .finished, head: .init(why: e?.rawValue)))
            self.q.asyncAfter(deadline: .now() + 1) { c.close(.off) }
        }
    }

    func begin(reserve: Int64) {
        disk.async { [self] in
            // the answer to the last try may have been lost: the file is here already
            let there = folder.appendingPathComponent(name).path
            let old = LinkDisk.open(there, O_RDONLY)
            if old >= 0 {
                var s = stat()
                let same = fstat(old, &s) == 0 && s.st_mode & S_IFMT == S_IFREG && Int64(s.st_size) == size
                    && LinkDisk.low({ LinkDisk.hash(old, size) { stop.yes } }).map(LinkDisk.text) == sha
                close(old)
                if same { let u = URL(fileURLWithPath: there); q.async { self.onDone?(u) }; finish(nil); return }
            }
            guard stop.yes else { return }
            part = folder.appendingPathComponent(LinkFileName.part(name, sha: sha)).path
            fd = LinkDisk.open(part, O_RDWR | O_CREAT)
            // two connections with the same file must not write into one another
            guard fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { finish(.disk); return }
            var s = stat()
            guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { finish(.disk); return }
            at = Int64(s.st_size)
            if at > size { at = 0; ftruncate(fd, 0) }
            var v = statfs()
            if fstatfs(fd, &v) == 0, Int64(v.f_bavail) * Int64(v.f_bsize) < size - at + reserve { finish(.space, delete: at == 0); return }
            if at > 0 {
                guard let h = LinkDisk.low({ LinkDisk.hash(fd, at) { stop.yes } }) else { shut(); return }
                hash = h
            }
            told = at
            let from = at
            q.async { [c] in c.send(LinkMessage(kind: .accept, head: .init(at: from))) }
        }
    }

    func got(_ m: LinkMessage) {
        switch m.kind {
        case .chunk:
            c.pauseReading()
            disk.async { [self] in
                defer { q.async { [c] in c.resumeReading() } }
                guard fd >= 0, stop.yes else { return }
                guard m.head.at == at, !m.body.isEmpty, at + Int64(m.body.count) <= size else { finish(.hash, delete: true); return }
                guard LinkDisk.low({ LinkDisk.write(fd, m.body, at: at) }) else {
                    let full = errno == ENOSPC || errno == EDQUOT
                    finish(full ? .space : .disk, delete: full)
                    return
                }
                hash.update(data: m.body)
                at += Int64(m.body.count)
                if at - told >= 1 << 20 || at == size {
                    told = at
                    let n = at
                    q.async { [c] in c.send(LinkMessage(kind: .got, head: .init(at: n))) }
                }
            }
        case .end:
            disk.async { [self] in
                guard fd >= 0 else { return }
                guard at == size, LinkDisk.text(hash) == sha else { finish(.hash, delete: true); return }
                fsync(fd)
                for n in 1...999 {
                    let to = folder.appendingPathComponent(LinkFileName.numbered(name, n))
                    if renamex_np(part, to.path, UInt32(RENAME_EXCL)) == 0 { q.async { self.onDone?(to) }; finish(nil); return }
                    if errno == EEXIST { continue }
                    // a disk that can't do it in one step (some network and FAT disks): look, then rename
                    if errno == ENOTSUP || errno == EINVAL {
                        if access(to.path, F_OK) == 0 { continue }
                        if rename(part, to.path) == 0 { q.async { self.onDone?(to) }; finish(nil); return }
                    }
                    break
                }
                finish(.disk)
            }
        case .bye:          // the sender gave up: nothing is left over
            disk.async { [self] in if fd >= 0 { shut(); unlink(part) } }
            c.close(.off)
        default: break
        }
    }
}

/// The files of one side, sent and received. On the link's queue.
final class LinkFiles: @unchecked Sendable {          // on the link's queue only
    static let maxOpen = 4
    private let q: DispatchQueue
    private var senders: [String: LinkFileSender] = [:]
    private var receivers: [ObjectIdentifier: LinkFileReceiver] = [:]
    /// Signed in, nothing said yet.
    private var idle: [ObjectIdentifier: (LinkConn, String)] = [:]
    /// This much stays free on the disk.
    var reserve: Int64 = 2 << 30
    var up: ((_ peer: String) -> Bool)?
    /// Get a connection for the file with this token.
    var open: ((_ peer: String, _ token: String) -> Void)?
    /// Where does a file go? nil = nobody wants this kind.
    var onOffer: ((_ kind: String, _ name: String, _ size: Int64, _ peer: String, _ answer: @escaping (URL?) -> Void) -> Void)?
    var onReceived: ((_ kind: String, _ file: URL, _ peer: String) -> Void)?

    init(queue: DispatchQueue) { q = queue }

    func send(_ s: LinkFileSender) { senders[s.id] = s; s.prepare() }
    func cancel(_ id: String) { senders[id]?.end(.cancelled) }

    /// Our own connection for the file `token` is ready.
    func attach(_ c: LinkConn, token: String) {
        guard let s = senders[token] else { c.close(.off); return }
        s.attach(c)
    }

    /// The other side opened it.
    func incoming(_ c: LinkConn, peer: String) {
        let k = ObjectIdentifier(c)
        guard idle.count + receivers.count < Self.maxOpen * 2 else { c.close(.busy); return }
        idle[k] = (c, peer)
        c.deadAfter = 15; c.stuckAfter = 60
        c.onClose = { [weak self] _ in
            self?.idle[k] = nil
            self?.receivers.removeValue(forKey: k)?.gone()
        }
        c.onMessage = { [weak self, weak c] m in
            guard let self, let c else { return }
            if let r = self.receivers[k] { r.got(m); return }
            guard self.idle[k] != nil else { return }
            switch m.kind {
            case .dial:
                // only for the Mac it was meant for
                guard let t = m.head.token, let s = self.senders[t], s.peer == peer else { c.close(.off); return }
                self.idle[k] = nil
                s.attach(c)
            case .offer: self.offer(m, c, k, peer)
            default: break
            }
        }
    }

    private func offer(_ m: LinkMessage, _ c: LinkConn, _ k: ObjectIdentifier, _ peer: String) {
        func no(_ e: LinkFileError) { c.send(LinkMessage(kind: .finished, head: .init(why: e.rawValue))) }
        guard let size = m.head.size, size >= 0, size < 1 << 44, let sha = m.head.sha, LinkFileName.isHash(sha), let kind = m.head.kind, kind.utf8.count < 64,
              let onOffer else { no(.refused); return }
        let name = LinkFileName.clean(m.head.name ?? "")
        c.onMessage = nil                   // nothing more until it is answered
        onOffer(kind, name, size, peer) { [weak self, weak c] folder in
            self?.q.async {
                guard let self, let c, !c.closed, self.idle[k] != nil else { return }
                self.idle[k] = nil
                guard let folder else { no(.refused); self.q.asyncAfter(deadline: .now() + 1) { c.close(.off) }; self.idle[k] = (c, peer); return }
                let r = LinkFileReceiver(c, peer: peer, folder: folder, name: name, sha: sha, size: size, queue: self.q)
                r.onDone = { [weak self] u in self?.onReceived?(kind, u, peer) }
                self.receivers[k] = r
                c.onMessage = { [weak r] m in r?.got(m) }
                r.begin(reserve: self.reserve)
            }
        }
    }

    func tick(_ now: Double) {
        for s in Array(senders.values) {
            if s.state.over { senders[s.id] = nil; continue }
            s.tick(now)
            if s.waits, now >= s.retryAt, up?(s.peer) == true {
                s.retryAt = now + 5            // unless a connection comes before
                open?(s.peer, s.id)
            }
        }
        for (c, _) in Array(idle.values) { c.tick(now) }
        for r in Array(receivers.values) { r.c.tick(now) }
    }

    /// This Mac is not known any more.
    func end(peer: String) {
        for s in Array(senders.values) where s.peer == peer { s.end(.failed(.removed)) }
        for (c, p) in Array(idle.values) where p == peer { c.close(.removed) }
        for r in Array(receivers.values) where r.peer == peer { r.c.close(.removed) }
    }
    /// The link is turned off.
    func stop() {
        for s in Array(senders.values) { s.end(.failed(.removed)) }
        senders = [:]
        for (c, _) in Array(idle.values) { c.close(.off) }
        for r in Array(receivers.values) { r.c.close(.off) }
    }
}
