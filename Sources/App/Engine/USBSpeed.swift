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

    private static var cache: [String: (slow: Bool, at: Date)] = [:]

    /// Main thread, for views that redraw often (the pre-show check asks ~10×/s), at most 5 s old: a USB 3
    /// device that runs at USB 2.0 speed. A USB 2.0-only webcam (bcdUSB < 3.0, e.g. a C920 with MJPEG) is fine
    /// where it is, so it gets no warning it could never clear.
    static func cachedSlowUSB3(cameraID: String) -> Bool {
        if let c = cache[cameraID], Date().timeIntervalSince(c.at) < 5 { return c.slow }
        var slow = false
        if let s = speed(cameraID: cameraID), s < 3, let bcd = usbVersion(cameraID: cameraID), bcd >= 0x0300 { slow = true }
        cache[cameraID] = (slow, Date())
        return slow
    }

    /// IOKit "Device Speed" of the device at that location: 1 = USB 1, 2 = USB 2.0 (480 Mb/s), 3+ = USB 3 (5 Gb/s +).
    static func speed(cameraID: String) -> Int? { property("Device Speed", cameraID: cameraID) }

    /// The USB version the device itself supports (bcdUSB, e.g. 0x0200 / 0x0320).
    static func usbVersion(cameraID: String) -> Int? { property("bcdUSB", cameraID: cameraID) }

    /// The device's own serial number, "" = none or only a placeholder (CameraMatch.realSerial). From IOKit's list: the device is not asked.
    static func serial(cameraID: String) -> String {
        CameraMatch.realSerial(value("USB Serial Number", cameraID: cameraID) as? String ?? "")
    }

    private static func property(_ key: String, cameraID: String) -> Int? { (value(key, cameraID: cameraID) as? NSNumber)?.intValue }

    private static func value(_ key: String, cameraID: String) -> Any? {
        guard let loc = location(cameraID: cameraID) else { return nil }
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            func prop(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            if (prop("locationID") as? NSNumber)?.uint32Value == loc { return prop(key) }
        }
        return nil
    }
}
