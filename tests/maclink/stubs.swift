import Foundation
// What MacLink.swift needs of the app, for tests/maclink/app.swift.
func L(_ s: String) -> String { s }
func Lf(_ s: String, _ a: String...) -> String { a.reduce(s) { t, x in t.replacingOccurrences(of: "%@", with: x) } }
enum AppLog { static func info(_ s: String) { print("log: \(s)") }; static func error(_ s: String) { print("log: \(s)") } }
enum AppInfo { static let version = "3.0.8" }
@MainActor final class MacMedia { static let shared = MacMedia(); let host = MacMedia.Host(); final class Host { func testPlay(_ s: String) -> String { "" } } }
enum AppLanguage { static func fromOtherMac(_ s: String) -> String { s } }
@MainActor final class MacCueLive { static let shared = MacCueLive(); let live: Int? = nil, frozen = false, froze = 0; func watch(_ n: Int, _ on: Bool) {} }
