import AppKit
import Observation
import WebKit

@MainActor
@Observable
final class TubiBrowser: NSObject, WKNavigationDelegate, WKUIDelegate {
    @ObservationIgnored let webView: WKWebView
    let autoplayEnabled: Bool
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var activeNavigation: WKNavigation?
    @ObservationIgnored private var lastObservedTitle = ""
    @ObservationIgnored private var staleTitle: String?

    private(set) var currentURL: URL?
    private(set) var pageTitle = ""
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var failure: String?
    private(set) var externalURL: URL?
    private var requestedURL: URL?
    private var failedURL: URL?

    var fallbackURL: URL {
        failedURL ?? (isLoading ? requestedURL : nil) ?? currentURL ?? requestedURL ?? TubiSite.home
    }

    var titlePage: TubiSite.TitlePage? {
        guard failure == nil, !isLoading, let currentURL else { return nil }
        return TubiSite.titlePage(for: currentURL)
    }

    static func configuration(autoplayEnabled: Bool) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.mediaTypesRequiringUserActionForPlayback = autoplayEnabled ? [] : .all
        return configuration
    }

    init(autoplayEnabled: Bool = PlaybackPreferences.autoplayEnabled()) {
        self.autoplayEnabled = autoplayEnabled
        webView = WKWebView(frame: .zero, configuration: Self.configuration(autoplayEnabled: autoplayEnabled))
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true

        observations = [
            observe(\.url), observe(\.title), observe(\.estimatedProgress),
            observe(\.isLoading), observe(\.canGoBack), observe(\.canGoForward)
        ]
    }

    func open(_ url: URL) {
        guard TubiSite.isTubiURL(url) else { return }
        if failure == nil, (isLoading ? requestedURL : currentURL) == url { return }
        load(URLRequest(url: url))
    }

    func goBack() {
        guard let url = webView.backForwardList.backItem?.url else { return }
        begin(webView.goBack(), to: url)
    }

    func goForward() {
        guard let url = webView.backForwardList.forwardItem?.url else { return }
        begin(webView.goForward(), to: url)
    }

    func reload() {
        if let failedURL {
            load(URLRequest(url: failedURL))
        } else if let currentURL {
            begin(webView.reload(), to: currentURL)
        } else {
            load(URLRequest(url: requestedURL ?? TubiSite.home))
        }
    }

    func pauseMediaPlayback() {
        webView.pauseAllMediaPlayback(completionHandler: nil)
    }

    func setMediaPlaybackSuspended(_ suspended: Bool) {
        webView.setAllMediaPlaybackSuspended(suspended, completionHandler: nil)
    }

    func dismissExternalLink() {
        externalURL = nil
    }

    func catalogueDetails(for title: TubiSite.TitlePage) async -> TubiTitleDetails? {
        guard titlePage?.id == title.id else { return nil }
        let result = try? await webView.callAsyncJavaScript(
            """
            return JSON.stringify({
                url: location.href,
                canonical: document.querySelector('link[rel="canonical"]')?.href,
                videoReleaseDate: document.querySelector('meta[property="video:release_date"]')?.content,
                structuredData: Array.from(document.querySelectorAll('script[type="application/ld+json"]'),
                    script => script.textContent)
            });
            """,
            arguments: [:], in: nil, contentWorld: .defaultClient
        )
        guard titlePage?.id == title.id, let document = result as? String else { return nil }
        return TubiTitleDetails.read(document: document, for: title)
    }

    private func load(_ request: URLRequest) {
        guard let url = request.url, TubiSite.allowsEmbeddedNavigation(to: url) else { return }
        begin(webView.load(request), to: url)
    }

    private func begin(_ navigation: WKNavigation?, to url: URL) {
        guard let navigation else { return }
        activeNavigation = navigation
        requestedURL = url
        failedURL = nil
        failure = nil
        externalURL = nil
        isLoading = true
        progress = 0
    }

    private func observe<Value>(_ keyPath: KeyPath<WKWebView, Value>) -> NSKeyValueObservation {
        webView.observe(keyPath) { [weak self] _, _ in
            Task { @MainActor in self?.updateState() }
        }
    }

    private func updateState(acceptDocumentTitle: Bool = false) {
        let url = webView.url.flatMap { TubiSite.allowsEmbeddedNavigation(to: $0) ? $0 : nil }
        let title = webView.title ?? ""
        if acceptDocumentTitle || title != lastObservedTitle {
            staleTitle = nil
        } else if url?.path() != currentURL?.path() {
            // Client-side routing can report the new URL before updating the document title.
            staleTitle = title
        }
        lastObservedTitle = title
        currentURL = url
        pageTitle = url == nil || staleTitle == title ? "" : title
        isLoading = webView.isLoading
        progress = webView.estimatedProgress
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        if navigationAction.targetFrame?.isMainFrame == false {
            // Tubi and its partners manage web content in player, advertising and account frames.
            let scheme = url.scheme?.lowercased() ?? ""
            return ["https", "about", "blob", "data"].contains(scheme) ? .allow : .cancel
        }

        if !TubiSite.allowsEmbeddedNavigation(to: url) {
            offerExternalLink(for: navigationAction, to: url)
            if navigationAction.targetFrame?.isMainFrame == true, navigationAction.navigationType == .other {
                markBlockedRedirect()
            }
            return .cancel
        }

        if navigationAction.shouldPerformDownload { return .cancel }
        if navigationAction.targetFrame == nil {
            // Let the UI delegate route an approved new-window request into this view.
            return navigationAction.sourceFrame.isMainFrame ? .allow : .cancel
        }

        if webView.url != url { requestedURL = url }
        return .allow
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard navigationAction.sourceFrame.isMainFrame, let url = navigationAction.request.url else { return nil }
        if TubiSite.allowsEmbeddedNavigation(to: url), !navigationAction.shouldPerformDownload {
            load(navigationAction.request)
        } else {
            offerExternalLink(for: navigationAction, to: url)
        }
        return nil
    }

    private func offerExternalLink(for action: WKNavigationAction, to url: URL) {
        guard action.sourceFrame.isMainFrame, TubiSite.isHTTPSWebURL(url) else { return }
        // Some sites implement a sign-in button with a script-driven OAuth navigation.
        if action.navigationType == .linkActivated || url.host()?.lowercased() == "accounts.google.com" {
            externalURL = url
        }
    }

    private func markBlockedRedirect() {
        guard activeNavigation != nil, let requestedURL else { return }
        failedURL = requestedURL
        failure = "This Tubi page redirected outside the web player. Open it in your browser to continue."
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard navigationResponse.isForMainFrame else { return .allow }
        guard let url = navigationResponse.response.url, TubiSite.allowsEmbeddedNavigation(to: url) else {
            markBlockedRedirect()
            return .cancel
        }
        let response = navigationResponse.response as? HTTPURLResponse
        let disposition = response?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased()
        if !navigationResponse.canShowMIMEType || disposition?.hasPrefix("attachment") == true {
            failedURL = url
            failure = "This page cannot be displayed in the app. Open it in your browser to continue."
            return .cancel
        }
        if let response, response.statusCode >= 400 {
            failedURL = url
            failure = "Tubi returned HTTP \(response.statusCode). Try again or open this page in your browser."
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        activeNavigation = navigation
        failedURL = nil
        failure = nil
        updateState()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard activeNavigation === navigation else { return }
        activeNavigation = nil
        requestedURL = nil
        updateState(acceptDocumentTitle: true)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finishFailedNavigation(navigation, error: error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finishFailedNavigation(navigation, error: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        activeNavigation = nil
        failedURL = fallbackURL
        failure = "The web player stopped responding. Reload the page to continue."
        updateState()
    }

    private func finishFailedNavigation(_ navigation: WKNavigation?, error: any Error) {
        guard activeNavigation === navigation else { return }
        activeNavigation = nil
        let loadError = error as NSError
        if loadError.domain != NSURLErrorDomain || loadError.code != NSURLErrorCancelled {
            let url = loadError.userInfo[NSURLErrorFailingURLErrorKey] as? URL
            failedURL = url.flatMap { TubiSite.allowsEmbeddedNavigation(to: $0) ? $0 : nil } ?? fallbackURL
            failure = failure ?? loadError.localizedDescription
        }
        requestedURL = nil
        updateState()
    }
}
