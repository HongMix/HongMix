// Names and IDs of the video and sound devices, formats of the video ones. Opens nothing and asks for nothing.
import AVFoundation
for d in AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices {
    print("VIDEO\t\(d.uniqueID)\t\(d.deviceType.rawValue)\t\(d.localizedName)\t\(d.modelID)\t\(d.transportType)")
    for f in d.formats { let s = CMVideoFormatDescriptionGetDimensions(f.formatDescription), c = CMFormatDescriptionGetMediaSubType(f.formatDescription)
        print("FORMAT\t\(d.uniqueID)\t\(s.width)x\(s.height)\t" + String(bytes: [24, 16, 8, 0].map { UInt8((c >> $0) & 255) }, encoding: .ascii)! + "\t" + f.videoSupportedFrameRateRanges.map { String(format: "%.2f-%.2f", $0.minFrameRate, $0.maxFrameRate) }.joined(separator: " ")) }
}
for d in AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices { print("SOUND\t\(d.uniqueID)\t\(d.deviceType.rawValue)\t\(d.localizedName)\t\(d.modelID)\t\(d.transportType)") }
