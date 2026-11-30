// Stub host: only here so Xcode registers HongMix's App ID with the System Extension capability and makes its
// provisioning profile. The real host is HongMix.app (scripts/build-cli.sh embeds the extension and this profile).
import AppKit
NSApplication.shared.run()
