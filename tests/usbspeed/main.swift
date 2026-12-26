import AVFoundation
var failures = 0
func check(_ ok: Bool, _ msg: String) { if !ok { failures += 1; print("FAIL: \(msg)") } }
check(USBSpeed.location(cameraID: "0x312000029350010") == 0x0312_0000, "Magewell id → location 0x03120000")
check(USBSpeed.location(cameraID: "0x14100000046d0825") == 0x1410_0000, "webcam id with a full 8-digit location")
check(USBSpeed.location(cameraID: "83DCC3EF-757C-4C2B-A18C-FA1023F2FAB8") == nil, "virtual camera: no USB location")
check(USBSpeed.location(cameraID: "0x1234") == nil, "too short")
check(USBSpeed.serial(cameraID: "0xfffffff000000000") == "", "no such device: no serial number")
// this Mac: every USB camera present gets a speed from IOKit (nothing to check on a CI runner without one)
for d in AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified).devices
where USBSpeed.location(cameraID: d.uniqueID) != nil {
    let s = USBSpeed.speed(cameraID: d.uniqueID)
    print("  \(d.localizedName): Device Speed \(s.map(String.init) ?? "?")")
    check(s != nil, "\(d.localizedName) has a USB speed")
    print("    serial number usable: \(USBSpeed.serial(cameraID: d.uniqueID).isEmpty ? "no" : "yes")")
}
if failures == 0 { print("usbspeed: all checks passed") } else { print("usbspeed: \(failures) failed"); exit(1) }
