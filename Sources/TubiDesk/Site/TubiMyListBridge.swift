import WebKit

@MainActor
final class TubiMyListBridge: NSObject, WKScriptMessageHandler {
    private static let channel = "tubiDeskMyList"
    weak var browser: TubiBrowser?

    static var script: WKUserScript {
        WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)
    }

    func register(in controller: WKUserContentController) {
        controller.add(self, contentWorld: .defaultClient, name: Self.channel)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let browser, message.webView === browser.webView, message.frameInfo.isMainFrame,
              let origin = message.frameInfo.request.url, TubiSite.isTubiURL(origin),
              let link = message.body as? String, let url = URL(string: link),
              let page = Self.movie(for: url, currentURL: browser.webView.url) else { return }
        browser.recordMyListAddition(page)
    }

    static func movie(for url: URL, currentURL: URL?) -> TubiSite.TitlePage? {
        guard let page = TubiSite.titlePage(for: url), page.kind == .film,
              currentURL.flatMap(TubiSite.titlePage(for:))?.url == page.url else { return nil }
        return page
    }

    static let source = #"""
    (() => {
        if (location.protocol !== "https:" || location.port ||
            !["tubitv.com", "www.tubitv.com"].includes(location.hostname)) return;

        const addLabels = new Set(["Add to My List", "Agregar a Mi Lista", "Ajouter à Ma liste"]);
        const shareLabels = new Set(["Share", "Compartir", "Partager"]);
        addEventListener("click", event => {
            if (!event.isTrusted || event.button !== 0 || event.metaKey || event.ctrlKey ||
                event.altKey || event.shiftKey ||
                !/^\/(?:[a-z]{2}-[a-z]{2}\/)?movies\/[0-9]+(?:\/|$)/.test(location.pathname)) return;
            const button = event.composedPath().find(element =>
                element instanceof Element && element.matches("button, [role='button']"));
            if (!button || button.matches(":disabled, [aria-disabled='true']") ||
                !addLabels.has(button.getAttribute("aria-label"))) return;
            // Recommendation cards also have a list button. Only the title action row includes Share.
            const share = button.closest("div")?.querySelector("button[aria-haspopup='dialog'][aria-label]");
            if (!shareLabels.has(share?.getAttribute("aria-label"))) return;
            window.webkit?.messageHandlers?.\#(channel)?.postMessage(location.href);
        }, true);
    })();
    """#
}
