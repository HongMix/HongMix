import Foundation

// Version comparison and GitHub JSON parsing for UpdateCheck (no network).
var fails = 0
func check(_ ok: Bool, _ what: String) { if !ok { fails += 1; print("FAIL:", what) } }

check(UpdateCheck.compare("v2.9.1", "2.9.0") == 1, "2.9.1 > 2.9.0")
check(UpdateCheck.compare("2.10", "2.9") == 1, "2.10 > 2.9")
check(UpdateCheck.compare("2.10.0", "2.9.9") == 1, "2.10.0 > 2.9.9")
check(UpdateCheck.compare("2.9", "2.9.0") == 0, "2.9 == 2.9.0")
check(UpdateCheck.compare("v2.8.9", "2.9.0") == -1, "2.8.9 < 2.9.0")
check(UpdateCheck.compare("3", "2.99.99") == 1, "3 > 2.99.99")
check(UpdateCheck.compare("2.9.1-beta", "2.9.0") == nil, "prerelease tag ignored")
check(UpdateCheck.compare("", "2.9.0") == nil, "empty")
check(UpdateCheck.compare("2..1", "2.9.0") == nil, "empty part")
check(UpdateCheck.compare("v", "2.9.0") == nil, "only v")
check(UpdateCheck.normalized("V2.9.1") == "2.9.1", "normalize")

check(UpdateCheck.state(latest: "2.9.1", url: "u", current: "2.9.0") == .newer(version: "2.9.1", url: "u"), "state newer")
check(UpdateCheck.state(latest: "2.9.0", url: "u", current: "2.9.0") == .upToDate, "state same")
check(UpdateCheck.state(latest: "2.8.9", url: "u", current: "2.9.0") == .upToDate, "state older")
check(UpdateCheck.state(latest: "x", url: "u", current: "2.9.0") == .failed, "state bad")

func j(_ s: String) -> Data { s.data(using: .utf8)! }
let r = UpdateCheck.parse(j(#"{"tag_name":"v2.9.1","html_url":"https://github.com/HongMix/HongMix/releases/tag/v2.9.1","draft":false,"prerelease":false,"body":"notes"}"#))
check(r?.version == "2.9.1" && r?.url.hasSuffix("v2.9.1") == true && r?.notes == "notes", "parse ok")
check(UpdateCheck.parse(j(#"{"tag_name":"v2.9.1"}"#))?.url == UpdateCheck.fallbackPage, "fallback url")
check(UpdateCheck.parse(j(#"{"tag_name":"v2.9.1","html_url":"https://evil.example/x"}"#))?.url == UpdateCheck.fallbackPage, "foreign url refused")
check(UpdateCheck.parse(j(#"{"tag_name":"v2.9.2","prerelease":true}"#)) == nil, "prerelease")
check(UpdateCheck.parse(j(#"{"tag_name":"v2.9.2","draft":true}"#)) == nil, "draft")
check(UpdateCheck.parse(j(#"{"message":"Not Found"}"#)) == nil, "no tag")
check(UpdateCheck.parse(j("not json")) == nil, "garbage")

print(fails == 0 ? "updatecheck: all passed" : "updatecheck: \(fails) failed")

// 2.9.5: offline is told apart from other failures
check(UpdateCheck.isOffline(URLError(.notConnectedToInternet)), "offline: not connected")
check(UpdateCheck.isOffline(URLError(.networkConnectionLost)), "offline: connection lost")
check(!UpdateCheck.isOffline(URLError(.cannotFindHost)), "address not found is a failure, not offline")
check(!UpdateCheck.isOffline(URLError(.dnsLookupFailed)), "DNS failure is a failure, not offline")
check(!UpdateCheck.isOffline(URLError(.timedOut)), "timeout is a failure, not offline")
check(!UpdateCheck.isOffline(URLError(.badServerResponse)), "server error is a failure")
check(!UpdateCheck.isOffline(nil), "no error")
check(UpdateCheck.keepKnown(.upToDate, else: .offline) == .upToDate, "known result kept")
check(UpdateCheck.keepKnown(.failed, else: .offline) == .offline, "failed → offline")

exit(fails == 0 ? 0 : 1)
