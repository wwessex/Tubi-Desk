import SwiftUI
import WebKit

struct TubiWebView: NSViewRepresentable {
    let browser: TubiBrowser

    func makeNSView(context: Context) -> WKWebView {
        browser.webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {}
}
