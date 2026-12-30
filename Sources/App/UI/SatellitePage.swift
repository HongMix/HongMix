import SwiftUI
import WebKit

extension SatTool {
    var title: String {
        switch self {
        case .clip: "Clip Studio"
        case .stats: L("통계 및 모니터링")
        case .talent: "Talent Cue"
        case .prompter: L("텔레프롬프터")
        case .videocue: "Video Cue"
        case .mixer: "Audio Mixer"
        }
    }
}

/// One of the main Mac's pages on a satellite. Loads again by itself until it is there; stays on that Mac's address.
/// `look`: nothing in it reacts (the main Mac refuses changes anyway).
struct SatellitePage: NSViewRepresentable {
    let url: URL
    let look: Bool

    func makeCoordinator() -> Page { Page() }
    func makeNSView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        if look {
            c.userContentController.addUserScript(WKUserScript(source: "document.body.inert=true;addEventListener('keydown',e=>{e.stopImmediatePropagation()},true)",
                                                               injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        let w = WKWebView(frame: .zero, configuration: c)
        w.navigationDelegate = context.coordinator
        w.uiDelegate = context.coordinator
        w.underPageBackgroundColor = .black
        context.coordinator.load(url, in: w)
        return w
    }
    func updateNSView(_ w: WKWebView, context: Context) {}          // another page or other rights: a new view (.id)
    static func dismantleNSView(_ w: WKWebView, coordinator: Page) { coordinator.url = nil; w.stopLoading() }

    @MainActor final class Page: NSObject, WKNavigationDelegate, WKUIDelegate {
        var url: URL?
        func load(_ u: URL, in w: WKWebView) {
            url = u
            w.load(URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5))
        }
        private func again(_ w: WKWebView) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak w] in
                if let self, let w, let u = self.url { self.load(u, in: w) }
            }
        }
        func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
            AppLog.info("Satellite: page not loaded: \(e.localizedDescription)")       // never the address: it has the key
            again(w)
        }
        func webViewWebContentProcessDidTerminate(_ w: WKWebView) { again(w) }
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler done: @escaping (WKNavigationActionPolicy) -> Void) {
            let to = a.request.url
            done(to?.host == url?.host && to?.port == url?.port ? .allow : .cancel)
        }
        /// "Sure?" of PANIC and Delete: without this WebKit answers no.
        func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping (Bool) -> Void) {
            guard let win = w.window else { return done(false) }
            let a = NSAlert()
            a.messageText = m
            a.addButton(withTitle: L("확인"))
            a.addButton(withTitle: L("취소"))
            a.beginSheetModal(for: win) { done($0 == .alertFirstButtonReturn) }
        }
    }
}
