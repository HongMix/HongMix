import Foundation
import CoreMediaIO

// HongMix Virtual Camera: a CoreMediaIO Camera Extension (system extension inside HongMix.app).
// HongMix pushes frames into the sink stream; apps (Zoom, Teams, browsers) read the source stream.
let providerSource = VirtualCameraProvider(clientQueue: nil)
CMIOExtensionProvider.startService(provider: providerSource.provider)
CFRunLoopRun()
