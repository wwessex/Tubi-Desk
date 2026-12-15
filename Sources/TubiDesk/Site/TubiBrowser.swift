import AppKit
import Observation
import WebKit

@MainActor
@Observable
final class TubiBrowser: NSObject, WKNavigationDelegate, WKUIDelegate {
    enum PlayerLayout: String { case browsing, theatre, fullScreen, floating }

    struct MyListAddition: Equatable {
        let id = UUID()
        let page: TubiSite.TitlePage
        let pageTitle: String
    }

    private struct FloatingWindowState {
        let frame: NSRect
        let level: NSWindow.Level
        let collectionBehavior: NSWindow.CollectionBehavior
        let minimumContentSize: NSSize
        let styleMask: NSWindow.StyleMask
        let previousLayout: PlayerLayout
    }

    private enum ResumeErrorRedirect {
        case awaitingAction
        case approved
    }

    private struct PendingResume {
        let position: PlaybackPosition
        let id = UUID()
        var canRetryAutoplay: Bool
        let allowsPageRetry: Bool
        var errorRedirect: ResumeErrorRedirect?
    }

    @ObservationIgnored let webView: WKWebView
    @ObservationIgnored private let loadRequest: @MainActor (WKWebView, URLRequest) -> WKNavigation?
    let autoplayEnabled: Bool
    @ObservationIgnored private let seriesLookup = TubiPublicSeriesLookup()
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var activeNavigation: WKNavigation?
    @ObservationIgnored private var lastObservedTitle = ""
    @ObservationIgnored private var staleTitle: String?
    @ObservationIgnored private weak var playerWindow: NSWindow?
    @ObservationIgnored private var layoutBeforeFullScreen: PlayerLayout = .browsing
    @ObservationIgnored private var ownsWindowFullScreen = false
    @ObservationIgnored private var changingPlayerLayout = false
    @ObservationIgnored private var floatingWindowState: FloatingWindowState?
    @ObservationIgnored private var pendingResume: PendingResume?
    private var trailerID: String?
    private var unavailableTrailerRevision: Int?
    @ObservationIgnored private(set) var isChangingFloatingWindowStyle = false

    private(set) var currentURL: URL?
    private(set) var pageTitle = ""
    private(set) var documentRevision = 0
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var failure: String?
    private(set) var failedResume: PlaybackPosition?
    private(set) var externalURL: URL?
    private(set) var playerLayout: PlayerLayout = .browsing
    private(set) var isPictureInPicture = false
    private(set) var playerNotice: String?
    private(set) var myListAddition: MyListAddition?
    private var requestedURL: URL?
    private var failedURL: URL?

    var fallbackURL: URL {
        failedURL ?? (isLoading ? requestedURL : nil) ?? currentURL ?? requestedURL ?? TubiSite.home
    }

    var titlePage: TubiSite.TitlePage? {
        guard failure == nil, !isLoading, let currentURL else { return nil }
        return TubiSite.titlePage(for: currentURL)
    }

    var ratingTitlePage: TubiSite.TitlePage? {
        guard failure == nil, let currentURL, let title = TubiSite.titlePage(for: currentURL),
              requestedURL == nil || requestedURL.flatMap(TubiSite.titlePage(for:))?.id == title.id else { return nil }
        return title
    }

    var trailerPage: TubiSite.TitlePage? {
        guard let page = titlePage, page.id == trailerID else { return nil }
        return page
    }

    var showsUnavailableTrailer: Bool {
        trailerPage != nil && unavailableTrailerRevision == documentRevision
    }

    private static let trailerAvailabilityScript = TubiResources.bundle
        .url(forResource: "TrailerAvailability", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    static func configuration(autoplayEnabled: Bool) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.userContentController.addUserScript(TubiPlayerPresentation.script)
        configuration.userContentController.addUserScript(TubiMyListBridge.script)
        configuration.mediaTypesRequiringUserActionForPlayback = autoplayEnabled ? [] : .all
        if autoplayEnabled {
            configuration.userContentController.addUserScript(WKUserScript(
                source: TubiPlayback.observeMediaActivity, injectionTime: .atDocumentStart,
                forMainFrameOnly: true, in: .defaultClient
            ))
        } else {
            configuration.userContentController.addUserScript(TubiAutoplayGuard.script)
        }
        return configuration
    }

    init(
        autoplayEnabled: Bool = PlaybackPreferences.autoplayEnabled(),
        loadRequest: @escaping @MainActor (WKWebView, URLRequest) -> WKNavigation? = { $0.load($1) }
    ) {
        self.autoplayEnabled = autoplayEnabled
        self.loadRequest = loadRequest
        let configuration = Self.configuration(autoplayEnabled: autoplayEnabled)
        let presentation = TubiPlayerPresentation()
        presentation.register(in: configuration.userContentController)
        let myList = TubiMyListBridge()
        myList.register(in: configuration.userContentController)
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        presentation.browser = self
        myList.browser = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true

        observations = [
            observe(\.url), observe(\.title), observe(\.estimatedProgress),
            observe(\.isLoading), observe(\.canGoBack), observe(\.canGoForward)
        ]
    }

    func prepareHome() {
        guard currentURL == nil, requestedURL == nil, failure == nil else { return }
        webView.setAllMediaPlaybackSuspended(true) { [weak self] in
            Task { @MainActor in
                guard let self, self.currentURL == nil, self.requestedURL == nil else { return }
                self.open(TubiSite.home)
            }
        }
    }

    func open(_ url: URL, isTrailer: Bool = false) {
        pendingResume = nil
        guard TubiSite.isTubiURL(url) else { return }
        let selectedTrailerID = isTrailer ? TubiSite.titlePage(for: url)?.id : nil
        if selectedTrailerID != trailerID { unavailableTrailerRevision = nil }
        trailerID = selectedTrailerID
        if failure == nil, (isLoading ? requestedURL : currentURL) == url { return }
        load(URLRequest(url: url))
    }

    // The browser outlives BrowserPane when the user visits another sidebar destination.
    func checkTrailerAvailability(_ page: TubiSite.TitlePage, revision: Int) async -> Bool {
        guard trailerPage == page, documentRevision == revision, !showsUnavailableTrailer,
              let script = Self.trailerAvailabilityScript, let titleID = page.id.split(separator: "/").last else { return false }
        let unavailable = try? await webView.callAsyncJavaScript(
            "return \(script)(titleID);", arguments: ["titleID": String(titleID)], in: nil, contentWorld: .defaultClient
        ) as? Bool
        guard unavailable == true, !Task.isCancelled, trailerPage == page, documentRevision == revision,
              !showsUnavailableTrailer else { return false }
        unavailableTrailerRevision = revision
        return true
    }

    func resumePlayback(_ position: PlaybackPosition, allowsPageRetry: Bool = false) {
        open(position.url)
        pendingResume = PendingResume(
            position: position, canRetryAutoplay: autoplayEnabled, allowsPageRetry: allowsPageRetry
        )
    }

    func showResumeFailure(_ position: PlaybackPosition) {
        failedResume = position
        failedURL = position.url
        failure = TubiSite.titlePage(for: position.url)?.kind == .episode
            ? String(localized: "Retry to open this episode on Tubi and resume from your saved position.")
            : String(localized: "Retry to open this film on Tubi and resume from your saved position.")
    }

    func playback(for page: TubiSite.TitlePage, duration: Int) async -> TubiPlayback? {
        guard ratingTitlePage?.id == page.id, page.id != trailerID, !webView.isLoading else { return nil }
        let revision = documentRevision
        let resume = pendingResume.flatMap { $0.position.id == page.id ? $0 : nil }
        let target = resume.flatMap { abs($0.position.duration - duration) <= 5 ? $0.position.seconds : nil } ?? 0
        let retryID = target > 0 && resume?.canRetryAutoplay == true ? resume?.id.uuidString ?? "" : ""
        var arguments: [String: Any] = [
            "titleID": page.id, "expectedDuration": duration, "resumeSeconds": target,
            "autoplayResumeID": retryID, "startAutoplay": false
        ]
        let result = try? await webView.callAsyncJavaScript(
            TubiPlayback.sample, arguments: arguments, in: nil, contentWorld: .defaultClient
        ) as? String
        guard !Task.isCancelled, ratingTitlePage?.id == page.id, !webView.isLoading,
              documentRevision == revision, let result else { return nil }

        if result == TubiPlayback.autoplayRetryReady || result == TubiPlayback.autoplayRetryCancelled {
            guard let resume, pendingResume?.id == resume.id, pendingResume?.canRetryAutoplay == true else {
                return nil
            }
            // Consume the retry before asking WebKit to play, even if playback fails.
            pendingResume?.canRetryAutoplay = false
            guard result == TubiPlayback.autoplayRetryReady else { return nil }
            arguments["startAutoplay"] = true
            _ = try? await webView.callAsyncJavaScript(
                TubiPlayback.sample, arguments: arguments, in: nil, contentWorld: .defaultClient
            )
            return nil
        }

        guard let sample = TubiPlayback.read(result, expectedDuration: duration) else { return nil }
        if let resume, pendingResume?.id == resume.id, target == 0 || sample.resumed { pendingResume = nil }
        return sample
    }

    func goBack() {
        guard let url = webView.backForwardList.backItem?.url else { return }
        pendingResume = nil
        begin(webView.goBack(), to: url)
    }

    func goForward() {
        guard let url = webView.backForwardList.forwardItem?.url else { return }
        pendingResume = nil
        begin(webView.goForward(), to: url)
    }

    func reload() {
        if let film = failedResume {
            resumePlayback(film, allowsPageRetry: true)
            return
        }
        pendingResume = nil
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

    func recordMyListAddition(_ page: TubiSite.TitlePage) {
        let name = currentURL.flatMap(TubiSite.titlePage(for:))?.id == page.id ? pageTitle : ""
        myListAddition = MyListAddition(page: page, pageTitle: name)
    }

    func setMediaPlaybackSuspended(_ suspended: Bool) {
        webView.setAllMediaPlaybackSuspended(suspended, completionHandler: nil)
    }

    func dismissExternalLink() {
        externalURL = nil
    }

    func toggleTheatre() async {
        guard playerLayout == .browsing || playerLayout == .theatre else { return }
        let requested: PlayerLayout = playerLayout == .theatre ? .browsing : .theatre
        _ = await changePlayerLayout(to: requested)
    }

    func togglePlayerFullScreen() async {
        if playerLayout == .fullScreen {
            await exitPlayerPresentation()
            return
        }
        if playerLayout == .floating { await restoreFloatingWindow() }
        guard let window = webView.window else { return }
        let previous = playerLayout
        guard await changePlayerLayout(to: .fullScreen) else { return }
        playerWindow = window
        layoutBeforeFullScreen = previous
        ownsWindowFullScreen = !window.styleMask.contains(.fullScreen)
        if ownsWindowFullScreen { window.toggleFullScreen(nil) }
    }

    func exitPlayerPresentation() async {
        if playerLayout == .fullScreen {
            if ownsWindowFullScreen, let window = playerWindow, window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)
            } else {
                await restorePlayerLayout()
            }
        } else if playerLayout == .theatre {
            _ = await changePlayerLayout(to: .browsing)
        } else if playerLayout == .floating {
            await restoreFloatingWindow()
        }
    }

    func leavePresentationForNavigation() async {
        if playerLayout == .floating {
            await restoreFloatingWindow(returnToBrowsing: true)
            return
        }
        layoutBeforeFullScreen = .browsing
        await exitPlayerPresentation()
    }

    func windowDidExitFullScreen(_ window: NSWindow) async {
        guard playerLayout == .fullScreen, window === playerWindow else { return }
        await restorePlayerLayout()
    }

    func togglePictureInPicture() async {
        if playerLayout == .floating {
            await restoreFloatingWindow()
            return
        }
        let result = try? await webView.callAsyncJavaScript(
            "return await globalThis.tubiDeskPresentation?.togglePiP();",
            arguments: [:], in: nil, contentWorld: .defaultClient
        ) as? String
        switch result {
        case "open": updatePictureInPicture(true)
        case "closed": updatePictureInPicture(false)
        case "disabled": playerNotice = String(localized: "This video disables Picture in Picture.")
        case "noVideo", nil: playerNotice = String(localized: "Open a Tubi video to use Picture in Picture.")
        default: await showFloatingWindow()
        }
    }

    func restoreUnavailableFloatingPlayer() async {
        guard playerLayout == .floating else { return }
        await restoreFloatingWindow(returnToBrowsing: true)
    }

    func updatePictureInPicture(_ active: Bool) {
        isPictureInPicture = active
        if active, playerLayout == .floating { Task { await restoreFloatingWindow() } }
    }
    func dismissPlayerNotice() { playerNotice = nil }

    private func restorePlayerLayout() async {
        ownsWindowFullScreen = false
        playerWindow = nil
        let previous = layoutBeforeFullScreen
        layoutBeforeFullScreen = .browsing
        if !(await changePlayerLayout(to: previous)) {
            _ = await changePlayerLayout(to: .browsing)
        }
    }

    private func showFloatingWindow() async {
        guard let window = webView.window, let screen = window.screen else { return }
        guard playerLayout != .fullScreen, !window.styleMask.contains(.fullScreen) else {
            playerNotice = String(localized: "Exit full screen to use the Floating Player in this window.")
            return
        }
        let previous = FloatingWindowState(
            frame: window.frame, level: window.level, collectionBehavior: window.collectionBehavior,
            minimumContentSize: window.contentMinSize,
            styleMask: window.styleMask,
            previousLayout: playerLayout
        )
        guard await changePlayerLayout(to: .floating) else { return }
        playerWindow = window
        floatingWindowState = previous
        window.level = .floating
        window.collectionBehavior.remove([.moveToActiveSpace, .fullScreenPrimary])
        window.collectionBehavior.insert([.canJoinAllSpaces, .fullScreenAuxiliary])
        await Task.yield()
        // Hiding the SwiftUI toolbar leaves the native title bar above the video.
        setFloatingWindowStyle(window.styleMask.subtracting(.titled), on: window)
        window.contentMinSize = NSSize(width: 320, height: 180)
        let visible = screen.visibleFrame
        let width = min(440, visible.width * 0.55, visible.height * 0.8 * 16 / 9)
        let height = width * 9 / 16
        window.setFrame(NSRect(x: visible.maxX - width - 16, y: visible.minY + 16, width: width, height: height), display: true)
    }

    private func restoreFloatingWindow(returnToBrowsing: Bool = false) async {
        guard let window = playerWindow, let previous = floatingWindowState else { return }
        floatingWindowState = nil
        playerWindow = nil
        let layout = returnToBrowsing ? .browsing : previous.previousLayout
        if !(await changePlayerLayout(to: layout)) { _ = await changePlayerLayout(to: .browsing) }
        window.level = previous.level
        window.collectionBehavior = previous.collectionBehavior
        setFloatingWindowStyle(previous.styleMask, on: window)
        window.contentMinSize = previous.minimumContentSize
        window.setFrame(previous.frame, display: true)
    }

    private func setFloatingWindowStyle(_ style: NSWindow.StyleMask, on window: NSWindow) {
        // AppKit temporarily detaches the content view when the title bar changes.
        isChangingFloatingWindowStyle = true
        defer { isChangingFloatingWindowStyle = false }
        window.styleMask = style
    }

    private func changePlayerLayout(to layout: PlayerLayout) async -> Bool {
        guard !changingPlayerLayout else { return false }
        changingPlayerLayout = true
        defer { changingPlayerLayout = false }
        let result = try? await webView.callAsyncJavaScript(
            "return globalThis.tubiDeskPresentation?.expand(layout, exitFullScreenLabel) ?? false;",
            arguments: [
                "layout": layout.rawValue,
                "exitFullScreenLabel": String(localized: "Exit full screen keyboard shortcut f"),
            ], in: nil, contentWorld: .defaultClient
        ) as? Bool
        guard layout == .browsing || result == true else {
            playerNotice = String(localized: "Open a Tubi video to use this playback mode.")
            return false
        }
        playerLayout = layout
        return true
    }

    func catalogueDetails(for title: TubiSite.TitlePage) async -> TubiTitleDetails? {
        guard ratingTitlePage?.id == title.id else { return nil }
        let result = try? await webView.callAsyncJavaScript(
            TubiTitleDetails.documentLookup,
            arguments: [:], in: nil, contentWorld: .defaultClient
        )
        guard ratingTitlePage?.url == title.url, let document = result as? String else { return nil }
        let fields = await catalogueFields(for: title)
        guard !Task.isCancelled, ratingTitlePage?.url == title.url else { return nil }
        return TubiTitleDetails.read(document: document, for: title, catalogue: fields)
    }

    private func catalogueFields(for title: TubiSite.TitlePage) async -> TubiTitleDetails.CatalogueFields? {
        guard ratingTitlePage?.url == title.url,
              let titleID = title.id.split(separator: "/").last else { return nil }
        let fields = try? await webView.callAsyncJavaScript(
            TubiTitleDetails.catalogueLookup,
            arguments: ["titleID": String(titleID), "recordType": title.kind == .series ? "s" : "v"],
            in: nil, contentWorld: .page
        ) as? String
        guard let fields else { return nil }
        return try? JSONDecoder().decode(TubiTitleDetails.CatalogueFields.self, from: Data(fields.utf8))
    }

    func publicCatalogueDetails(for title: TubiSite.TitlePage) async -> TubiTitleDetails? {
        guard ratingTitlePage?.url == title.url else { return nil }
        let revision = documentRevision
        let details = await readPublicCatalogueDetails(for: title)
        return !Task.isCancelled && documentRevision == revision && ratingTitlePage?.url == title.url ? details : nil
    }

    /// Resolve an episode without changing the player or saved progress.
    func nextEpisode(after position: PlaybackPosition) async -> TubiSite.TitlePage? {
        guard let episode = TubiSite.titlePage(for: position.url),
              let seriesID = position.episode?.seriesID,
              let seriesURL = TubiSeriesCatalogue.seriesURL(id: seriesID, for: episode.url),
              let listing = TubiSeriesCatalogue.Listing(seriesURL) else { return nil }
        return await TubiSeriesCatalogue.resolve(after: episode, in: listing,
                                                 readEpisode: seriesLookup.episodeDetails(for:),
                                                 readCatalogue: seriesLookup.catalogue(for:))
    }

    func seriesDetails(for page: TubiSite.TitlePage) async -> EpisodeDetails? {
        await seriesLookup.episodeDetails(for: page)?.episode
    }

    private func readPublicCatalogueDetails(for title: TubiSite.TitlePage) async -> TubiTitleDetails? {
        guard let titleID = title.id.split(separator: "/").last else { return nil }
        let result = try? await webView.callAsyncJavaScript(
            TubiTitleDetails.publicDocumentLookup,
            arguments: [
                "pageURL": title.url.absoluteString,
                "titleID": String(titleID),
                "recordType": title.kind == .series ? "s" : "v"
            ], in: nil, contentWorld: .defaultClient
        ) as? String
        guard !Task.isCancelled, let result else { return nil }
        return TubiTitleDetails.read(document: result, for: title)
    }

    private func load(_ request: URLRequest) {
        guard let url = request.url, TubiSite.allowsEmbeddedNavigation(to: url) else { return }
        begin(loadRequest(webView, request), to: url)
    }

    private func begin(_ navigation: WKNavigation?, to url: URL) {
        guard let navigation else { return }
        activeNavigation = navigation
        requestedURL = url
        failedURL = nil
        failedResume = nil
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
        // WebKit can complete a same-document history traversal without calling didFinish.
        if let url, url == requestedURL, !webView.isLoading {
            requestedURL = nil
        }
        let title = webView.title ?? ""
        if acceptDocumentTitle || title != lastObservedTitle {
            staleTitle = nil
        } else if url?.path() != currentURL?.path() {
            // Client-side routing can report the new URL before updating the document title.
            staleTitle = title
        }
        lastObservedTitle = title
        currentURL = url
        if unavailableTrailerRevision != nil, url.flatMap(TubiSite.titlePage(for:))?.id != trailerID {
            unavailableTrailerRevision = nil
        }
        if activeNavigation == nil, requestedURL == nil, !webView.isLoading,
           let url, let resume = pendingResume, resume.allowsPageRetry,
           resume.errorRedirect == nil {
            // Tubi can send the main frame to its static error page with a successful HTTP status.
            if TubiSite.isInternalErrorPage(url) {
                showResumeFailure(resume.position)
            } else if TubiSite.titlePage(for: url)?.id != resume.position.id {
                // A client-side route change may not call the navigation policy delegate.
                pendingResume = nil
            }
        }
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

        if navigationAction.targetFrame?.isMainFrame == true, pendingResume?.errorRedirect != nil {
            if navigationAction.navigationType == .other, TubiSite.isInternalErrorPage(url) {
                pendingResume?.errorRedirect = .approved
            } else {
                pendingResume = nil
            }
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
        if let resume = pendingResume, TubiSite.titlePage(for: url)?.id != resume.position.id,
           !(resume.allowsPageRetry && TubiSite.isInternalErrorPage(url)) {
            pendingResume = nil
        }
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
        failure = String(localized: "This Tubi page redirected outside the web player. Open it in your browser to continue.")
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
            failure = String(localized: "This page cannot be displayed in the app. Open it in your browser to continue.")
            return .cancel
        }
        if let response, response.statusCode >= 400 {
            if let resume = pendingResume, resume.allowsPageRetry, (500..<600).contains(response.statusCode),
               TubiSite.titlePage(for: url)?.id == resume.position.id {
                showResumeFailure(resume.position)
            } else {
                failedURL = url
                failure = String(localized: "Tubi returned HTTP \(response.statusCode). Try again or open this page in your browser.")
            }
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if let errorRedirect = pendingResume?.errorRedirect {
            if errorRedirect == .approved {
                pendingResume?.errorRedirect = nil
            } else {
                pendingResume = nil
            }
        }
        activeNavigation = navigation
        failedURL = nil
        failedResume = nil
        failure = nil
        updateState()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard activeNavigation === navigation else { return }
        activeNavigation = nil
        requestedURL = nil
        updateState(acceptDocumentTitle: true)
        documentRevision += 1
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finishFailedNavigation(navigation, error: error, isProvisional: true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finishFailedNavigation(navigation, error: error, isProvisional: false)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        activeNavigation = nil
        failedURL = fallbackURL
        failure = String(localized: "The web player stopped responding. Reload the page to continue.")
        updateState()
    }

    private func finishFailedNavigation(_ navigation: WKNavigation?, error: any Error, isProvisional: Bool) {
        guard activeNavigation === navigation else { return }
        activeNavigation = nil
        let loadError = error as NSError
        if loadError.domain == NSURLErrorDomain, loadError.code == NSURLErrorCancelled {
            if isProvisional, let resume = pendingResume, resume.allowsPageRetry,
               requestedURL.flatMap(TubiSite.titlePage(for:))?.id == resume.position.id {
                // WebKit briefly exposes the previous page between cancelling the
                // film request and starting an automatic load of Tubi’s error page.
                pendingResume?.errorRedirect = .awaitingAction
            }
        } else {
            let url = loadError.userInfo[NSURLErrorFailingURLErrorKey] as? URL
            failedURL = url.flatMap { TubiSite.allowsEmbeddedNavigation(to: $0) ? $0 : nil } ?? fallbackURL
            failure = failure ?? loadError.localizedDescription
        }
        requestedURL = nil
        updateState()
    }
}
