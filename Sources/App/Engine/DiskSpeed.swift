import Foundation
import IOKit

/// Recording-disk check (REC ⚙ › folder › Test disk; tests/diskspeed): writes for a few seconds past the macOS
/// cache and judges the slowest moment against what the recordings on that disk need. A dip is what drops
/// frames, so the verdict uses the worst half second, not the average.
enum DiskSpeed {
    struct Result: Equatable {
        var average: Double            // bytes/s over the whole test, including the final flush
        var worst: Double              // bytes/s of the slowest half second
        var medium: String?            // "SSD" / "HDD" (nil: unknown, e.g. a network share)
        var interconnect: String?      // "USB", "Thunderbolt", "PCI-Express", "SATA" …
        var fileSystem: String         // "apfs", "exfat", "hfs", "smbfs" …
        var volumeName: String
        var rotational: Bool { medium == "HDD" }
    }

    enum Verdict: Equatable { case safe, tight, unsafe }

    /// Safe: the slowest moment has 2× headroom (3× on a spinning disk: it slows down as it fills and stalls on
    /// fragments). Tight: at least 1.25×. Below that a dip drops frames.
    static func verdict(worst: Double, needed: Double, rotational: Bool) -> Verdict {
        guard needed > 0 else { return .safe }
        if worst >= needed * (rotational ? 3 : 2) { return .safe }
        return worst >= needed * 1.25 ? .tight : .unsafe
    }

    /// Blocking (run it off the main thread). nil: the folder doesn't exist, isn't writable or has no room.
    /// Writes at most `maxBytes` (and never into the last 2 GB free); the test file is removed afterwards.
    /// `stop`: polled after every chunk; true (a recording started meanwhile) ends the test at once with nil.
    static func measure(folder: String, seconds: Double = 6, maxBytes: Int64 = 4_000_000_000,
                        stop: () -> Bool = { false }) -> Result? {
        let dir = (folder as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { return nil }
        var fs = statfs()
        guard statfs(dir, &fs) == 0 else { return nil }
        let free = Int64(fs.f_bavail) * Int64(fs.f_bsize)
        let limit = min(maxBytes, free - 2_000_000_000)
        guard limit >= 64_000_000 else { return nil }

        let path = dir + "/.hongmix-disktest-\(getpid()).tmp"
        let fd = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0o600)
        guard fd >= 0 else { return nil }
        defer { close(fd); unlink(path) }
        _ = fcntl(fd, F_NOCACHE, 1)                    // measure the disk, not RAM

        let chunk = 8 << 20
        let buf = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 4096)
        defer { buf.deallocate() }
        arc4random_buf(buf, chunk)
        var windows: [Double] = []
        var written: Int64 = 0, windowBytes: Int64 = 0
        let t0 = uptime()
        var windowStart = t0
        while uptime() - t0 < seconds, written + Int64(chunk) <= limit {
            guard !stop(), write(fd, buf, chunk) == chunk else { return nil }
            written += Int64(chunk)
            windowBytes += Int64(chunk)
            let now = uptime()
            if now - windowStart >= 0.5 {
                windows.append(Double(windowBytes) / (now - windowStart))
                windowStart = now
                windowBytes = 0
            }
        }
        if fcntl(fd, F_FULLFSYNC) != 0 { fsync(fd) }   // what is still in the drive's own cache counts too
        let end = uptime()
        if windowBytes > 0, end - windowStart > 0.05 { windows.append(Double(windowBytes) / (end - windowStart)) }
        let average = Double(written) / max(end - t0, 0.001)

        let device = withUnsafeBytes(of: fs.f_mntfromname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        let type = withUnsafeBytes(of: fs.f_fstypename) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        let info = deviceInfo(bsd: device)
        let name = (try? URL(fileURLWithPath: dir).resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName
        return Result(average: average, worst: min(windows.min() ?? average, average), medium: info.medium,
                      interconnect: info.interconnect, fileSystem: type, volumeName: name ?? device)
    }

    /// SSD/HDD and how it is connected, from the IORegistry above the volume (APFS walks up to the physical disk).
    static func deviceInfo(bsd: String) -> (medium: String?, interconnect: String?) {
        guard bsd.hasPrefix("/dev/") else { return (nil, nil) }
        guard let match = IOBSDNameMatching(kIOMainPortDefault, 0, String(bsd.dropFirst(5))) else { return (nil, nil) }
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, match)
        guard svc != 0 else { return (nil, nil) }
        defer { IOObjectRelease(svc) }
        let opts = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
        func dict(_ key: String) -> [String: Any]? {
            IORegistryEntrySearchCFProperty(svc, kIOServicePlane, key as CFString, kCFAllocatorDefault, opts) as? [String: Any]
        }
        let medium: String? = switch dict("Device Characteristics")?["Medium Type"] as? String {
        case "Solid State": "SSD"
        case "Rotational": "HDD"
        default: nil
        }
        return (medium, dict("Protocol Characteristics")?["Physical Interconnect"] as? String)
    }

    private static func uptime() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9
    }
}
