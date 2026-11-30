# Virtual Camera (CoreMediaIO Camera Extension)

HongMix can show up as the webcam **HongMix Virtual Camera** in Zoom, Teams, browsers and other apps, the way
OBS's virtual camera does on macOS 13+. The camera is a system extension (`Sources/CameraExtension`) inside
HongMix.app; HongMix pushes frames into its sink stream (`Sources/App/Engine/VirtualCamera.swift`).

A system extension only loads from an app signed by an Apple developer team (no App Review is involved). This
folder is a small Xcode project that builds and signs the extension and gets the provisioning profile for
HongMix's App ID with the System Extension capability.

## Build

1. Xcode › Settings › Accounts: sign in with an Apple ID that belongs to the team. Put its id in
   `project.yml` (`DEVELOPMENT_TEAM`).
2. `cd tools/virtualcam && xcodegen generate && xcodebuild -project HongMixVirtualCamera.xcodeproj -scheme HongMixHostStub -configuration Release -derivedDataPath build/dd -allowProvisioningUpdates build`
3. `bash scripts/build-cli.sh`: it sees the signed extension, embeds it and signs HongMix.app with the same identity
   and profile ("가상 카메라 포함"). Without step 2 the build stays ad-hoc signed and has no camera.
4. Put HongMix.app in **/Applications** (macOS only activates system extensions from there), open
   **Tools › Virtual Camera…**, press Start and allow it once in System Settings › General › Login Items & Extensions.

A development profile only runs on Macs registered with the team. To give the app to other Macs, sign with a
Developer ID certificate and notarize it.
