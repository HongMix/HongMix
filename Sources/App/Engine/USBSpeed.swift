import Foundation
import IOKit

/// How fast a USB capture device (UVC: Magewell, webcams) is connected. On USB 2.0 (480 Mb/s) uncompressed
/// 1080p doesn't fit: frames arrive in bursts with gaps, and changing formats has crashed macOS' capture stack.
enum USBSpeed {
    /// AVFoundation's id of a USB camera: "0x" + its USB location in hex + 4 hex vendor + 4 hex product
    /// (e.g. 0x3120000 2935 0010). nil = not a USB device id (virtual cameras, iPhone).
    static func location(cameraID: String) -> UInt32? {
        guard cameraID.hasPrefix("0x") else { return nil }
        let hex = cameraID.dropFirst(2)
        guard hex.count > 8, hex.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(hex.dropLast(8), radix: 16)
    }

    private static var cache: [String: (speed: Int?, at: Date)] = [:]

    /// Main thread, for views that redraw often (the pre-show check asks ~10×/s): the IOKit answer, at most 5 s old.
    static func cachedSpeed(cameraID: String) -> Int? {
        if let c = cache[cameraID], Date().timeIntervalSince(c.at) < 5 { return c.speed }
        let s = speed(cameraID: cameraID)
        cache[cameraID] = (s, Date())
        return s
    }

    /// IOKit "Device Speed" of the device at that location: 1 = USB 1, 2 = USB 2.0 (480 Mb/s), 3+ = USB 3 (5 Gb/s +).
    static func speed(cameraID: String) -> Int? {
        guard let loc = location(cameraID: cameraID) else { return nil }
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            func prop(_ k: String) -> NSNumber? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber }
            if prop("locationID")?.uint32Value == loc { return prop("Device Speed")?.intValue }
        }
        return nil
    }
}
