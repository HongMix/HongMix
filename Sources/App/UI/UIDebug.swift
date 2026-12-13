import Foundation

/// 2.9.1 diagnostics: HONGMIX_PRINT_CHANGES=1 prints why the main panels re-render (SwiftUI _printChanges, stdout).
enum UIDebug {
    static let on = ProcessInfo.processInfo.environment["HONGMIX_PRINT_CHANGES"] == "1"
}
