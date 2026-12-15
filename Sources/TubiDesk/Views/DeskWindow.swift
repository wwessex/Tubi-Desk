import AppKit
import SwiftUI

struct DeskWindow: View {
    let ratings: FilmRatings
    let autoplayEnabled: Bool

    enum Destination: Hashable {
        case discover, website, continueWatching, watchlist, watchNext, viewingDiary, favourites, collection(UUID)
    }

    enum Editor: Identifiable {
        case link
        case quickOpen
        case newCollection
        case renameCollection(TitleCollection)
        case backupLibrary
        case restoreLibrary(LibraryBackup, LibraryBackup.MergePlan, ContinueWatchingMergePlan?, filename: String)

        var id: String {
            switch self {
            case .link: "link"
            case .quickOpen: "quickOpen"
            case .newCollection: "newCollection"
            case .renameCollection(let collection): collection.id.uuidString
            case .backupLibrary: "backupLibrary"
            case .restoreLibrary: "restoreLibrary"
            }
        }
    }

    private struct CatalogueDetailsRequest: Equatable {
        let url: URL?
        let documentRevision: Int
    }

    private struct PlaybackRequest: Equatable {
        let browser: ObjectIdentifier
        let documentRevision: Int
        let page: TubiSite.TitlePage
        let duration: Int
    }

    @State private var destination: Destination? = .discover
    @State private var savedViewToOpen: SavedWatchlistView?
    @State private var sidebarVisibility: NavigationSplitViewVisibility = .automatic
    @State private var browser = TubiBrowser()
    @State private var resumePage: URL?
    @State private var library: LibraryStore?
    @State private var libraryLoadError: String?
    @State private var continueWatching: ContinueWatchingStore?
    @State private var continueWatchingLoadError: String?
    @State private var nextEpisodeAction: Task<Void, Never>?
    @State private var operationError: String?
    @State private var query = ""
    @State private var searchIsPresented = false
    @State private var editor: Editor?
    @State private var libraryExport: LibraryBackupDocument?
    @State private var presentsLibraryExporter = false
    @State private var presentsLibraryImporter = false
    @State private var libraryBackupBusy = false
    @State private var pendingLibraryExport: Bool?
    @State private var continueWatchingRestoreRevision = 0
    @State private var pendingCollectionDeletion: TitleCollection?
    @State private var pendingTitleRemoval: SavedTitle?
    @State private var catalogueDetails: (id: String, details: TubiTitleDetails)?
    @State private var cachedTitleDetails: [String: TubiTitleDetails] = [:]
    @State private var categoryDirectory = TubiCategoryDirectory()

    var body: some View {
        windowWithNavigation
        .sheet(item: $editor, onDismiss: prepareLibraryExporter) { item in
            editorSheet(for: item)
        }
        .fileExporter(
            isPresented: $presentsLibraryExporter,
            document: libraryExport,
            contentTypes: [.json],
            defaultFilename: String(localized: "Tubi Desk Library Backup")
        ) { result in
            libraryExport = nil
            if case .failure(let error) = result { operationError = error.localizedDescription }
        } onCancellation: {
            libraryExport = nil
        }
        .fileImporter(isPresented: $presentsLibraryImporter, allowedContentTypes: [.json], onCompletion: reviewLibraryBackup)
        .alert("Tubi Desk", isPresented: Binding(
            get: { operationError != nil || browser.playerNotice != nil },
            set: { if !$0 { operationError = nil; browser.dismissPlayerNotice() } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(operationError ?? browser.playerNotice ?? "")
        }
        .alert("Open a link outside Tubi?", isPresented: Binding(
            get: { browser.externalURL != nil && destination == .website },
            set: { if !$0 { browser.dismissExternalLink() } }
        ), presenting: browser.externalURL) { url in
            Button("Open in Browser") { openInBrowser(url) }
            Button("Cancel", role: .cancel) {}
        } message: { url in
            Text(url.host ?? String(localized: "External website"))
        }
        .confirmationDialog("Delete collection?", isPresented: Binding(
            get: { pendingCollectionDeletion != nil },
            set: { if !$0 { pendingCollectionDeletion = nil } }
        ), titleVisibility: .visible, presenting: pendingCollectionDeletion) { collection in
            Button("Delete Collection", role: .destructive) {
                let id = collection.id
                performLibraryAction {
                    try $0.delete(collection)
                    if destination == .collection(id) { destination = .watchlist }
                }
            }
        } message: { collection in
            Text("“\(collection.name)” will be deleted. Its titles will stay in your watchlist.")
        }
        .confirmationDialog("Remove from watchlist?", isPresented: Binding(
            get: { pendingTitleRemoval != nil },
            set: { if !$0 { pendingTitleRemoval = nil } }
        ), titleVisibility: .visible, presenting: pendingTitleRemoval) { title in
            Button("Remove Title", role: .destructive) {
                performLibraryAction { try $0.remove(title) }
            }
        } message: { title in
            if title.isInWatchNext {
                Text("“\(title.name)” will also be removed from Watch Next, your favourites and collections.")
            } else {
                Text("“\(title.name)” will also be removed from your favourites and collections.")
            }
        }
        .tint(DeskTheme.accent)
    }

    private var windowWithNavigation: some View {
        windowLayout
            .task {
                prepareLibrary()
                prepareContinueWatching()
                if destination == .discover, resumePage == nil { browser.prepareHome() }
            }
            .task(id: CatalogueDetailsRequest(url: browser.ratingTitlePage?.url, documentRevision: browser.documentRevision)) {
                await readCatalogueDetails()
            }
            .task(id: playbackRequest) {
                if let request = playbackRequest { await observePlayback(request) }
            }
            .onChange(of: autoplayEnabled, initial: true) { _, enabled in changeAutoplay(to: enabled) }
            .onChange(of: browser.myListAddition) { _, addition in
                guard destination == .website, let addition else { return }
                saveTitle(addition.page, pageTitle: addition.pageTitle)
            }
            .onChange(of: destination) { old, new in
                nextEpisodeAction?.cancel()
                handleDestinationChange(from: old, to: new)
            }
            .onChange(of: browser.currentURL.flatMap(TubiSite.titlePage(for:))?.id) { _, _ in
                if browser.playerLayout != .browsing {
                    Task { await browser.leavePresentationForNavigation() }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { notification in
                guard let window = notification.object as? NSWindow else { return }
                Task { await browser.windowDidExitFullScreen(window) }
            }
    }

    private var windowLayout: some View {
        NavigationSplitView(columnVisibility: presentationSidebarVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 170, ideal: 214, max: 280)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DeskTheme.background)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: browser.playerLayout == .floating ? 320 : 760, minHeight: browser.playerLayout == .floating ? 180 : 520)
        .toolbarVisibility(browser.playerLayout == .floating ? .hidden : .automatic, for: .windowToolbar)
        .windowToolbarFullScreenVisibility(.onHover)
        .toolbar { toolbar }
        .searchable(text: $query, isPresented: $searchIsPresented, placement: .toolbar, prompt: "Search Tubi")
        .onSubmit(of: .search, searchTubi)
        .focusedSceneValue(\.deskActions, keyboardActions)
    }

    @ViewBuilder
    private func editorSheet(for item: Editor) -> some View {
        switch item {
        case .quickOpen:
            if let library {
                QuickOpenPanel(library: library, open: openLibraryItem)
            }
        case .backupLibrary:
            LibraryBackupOptions(progressAvailable: continueWatching != nil,
                                 hasProgress: continueWatching?.entries.isEmpty == false) { includeProgress in
                pendingLibraryExport = includeProgress
                editor = nil
            }
        case .restoreLibrary(let backup, let plan, let progress, let filename):
            LibraryBackupPreview(filename: filename, plan: plan,
                                 progressBackup: backup.continueWatching == nil ? nil : backup,
                                 progressPlan: progress, currentProgress: { continueWatching?.entries },
                                 restoreProgress: applyProgressRestore) { expected in
                guard let library else { throw DeskError.libraryUnavailable }
                return try library.merge(backup, expecting: expected)
            }
        case .link:
            TextEntrySheet(
                title: "Open a Tubi Link",
                field: "Tubi URL",
                placeholder: "https://tubitv.com/…",
                initialValue: "",
                actionTitle: "Open"
            ) { input in
                guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
                      TubiSite.isTubiURL(url) else {
                    throw DeskError.invalidTubiLink
                }
                openSite(url)
            }
        case .newCollection:
            TextEntrySheet(
                title: "New Collection",
                field: "Collection name",
                placeholder: "e.g. Late-night horror",
                initialValue: "",
                actionTitle: "Create"
            ) { name in
                guard let library else { throw DeskError.libraryUnavailable }
                let collection = try library.createCollection(named: name)
                destination = .collection(collection.id)
            }
        case .renameCollection(let collection):
            TextEntrySheet(
                title: "Rename Collection",
                field: "Collection name",
                placeholder: "Collection name",
                initialValue: collection.name,
                actionTitle: "Rename"
            ) { name in
                guard let library else { throw DeskError.libraryUnavailable }
                try library.rename(collection, to: name)
            }
        }
    }

    private func handleDestinationChange(from old: Destination?, to new: Destination?) {
        if old == .website, new != .website {
            browser.dismissExternalLink()
            Task { await browser.leavePresentationForNavigation() }
        }

        guard new == .website, browser.currentURL == nil, !browser.isLoading, browser.failure == nil else {
            return
        }
        browser.open(resumePage ?? TubiSite.home)
        resumePage = nil
    }

    private var presentationSidebarVisibility: Binding<NavigationSplitViewVisibility> {
        Binding {
            browser.playerLayout == .browsing ? sidebarVisibility : .detailOnly
        } set: { newValue in
            if browser.playerLayout == .browsing { sidebarVisibility = newValue }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image("tubi-desk-brand", bundle: TubiResources.bundle)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                Text("Tubi Desk")
                    .font(.system(size: 18, weight: .bold))
                    .tracking(-0.35)
            }
            .padding(.horizontal, 17)
            .padding(.top, 13)
            .accessibilityElement(children: .combine)

            List(selection: $destination) {
                Section("Browse") {
                    Label("Discover", systemImage: "sparkle.magnifyingglass").tag(Destination.discover)
                    Label("Tubi Website", systemImage: "play.rectangle").tag(Destination.website)
                    Button {
                        openSite(TubiSite.listAndHistory)
                    } label: {
                        Label("Tubi List & History", systemImage: "list.bullet.rectangle")
                    }
                    .buttonStyle(.plain)
                    .help("Open your Tubi account’s My List and viewing history")
                }

                Section("On This Mac") {
                    Label("Continue Watching", systemImage: "play.circle").tag(Destination.continueWatching)
                    Label("Watchlist", systemImage: "bookmark").tag(Destination.watchlist)
                    Label("Watch Next", systemImage: "list.number").tag(Destination.watchNext)
                    Label("Viewing Diary", systemImage: "calendar").tag(Destination.viewingDiary)
                    Label("Favourites", systemImage: "heart").tag(Destination.favourites)
                }

                if let pinnedViews = library?.pinnedWatchlistViews, !pinnedViews.isEmpty {
                    Section("Pinned Views") {
                        ForEach(pinnedViews) { view in
                            Button {
                                showSavedView(view)
                            } label: {
                                Label(view.name, systemImage: "pin")
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Unpin from Sidebar") {
                                    performLibraryAction { try $0.setPinned(false, for: view) }
                                }
                            }
                        }
                    }
                }

                Section("Collections") {
                    Button {
                        editor = .newCollection
                    } label: {
                        Label("New Collection", systemImage: "plus")
                    }
                    .buttonStyle(.plain)
                    .disabled(library == nil)

                    if let library {
                        ForEach(library.collections) { collection in
                            Label(collection.name, systemImage: "folder")
                                .lineLimit(1)
                                .tag(Destination.collection(collection.id))
                                .contextMenu {
                                    Button("Rename…") { editor = .renameCollection(collection) }
                                    Button("Delete Collection…", role: .destructive) {
                                        pendingCollectionDeletion = collection
                                    }
                                }
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            VStack(alignment: .leading, spacing: 10) {
                Divider()
                Button {
                    openSite(TubiSite.account)
                } label: {
                    Label("Tubi Account", systemImage: "person.crop.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 3)
                }
                .buttonStyle(.plain)
                .help("Open Tubi account settings")
                Text("Unofficial macOS app")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 17)
            .padding(.bottom, 15)
        }
    }

    @ViewBuilder private var detail: some View {
        switch destination ?? .discover {
        case .discover:
            DiscoverView(directory: categoryDirectory, open: openSite, openLink: { editor = .link })
        case .website:
            BrowserPane(browser: browser, openInBrowser: openInBrowser)
                .id(ObjectIdentifier(browser))
        case .continueWatching:
            if let continueWatching {
                ContinueWatchingView(
                    rows: continueWatching.rows,
                    entries: continueWatching.entries,
                    resume: resumePlayback,
                    remove: { position in
                        do { try continueWatching.remove(id: position.id) }
                        catch { operationError = error.localizedDescription }
                    },
                    finish: { position in
                        guard let latest = continueWatching.positions.first(where: { $0.id == position.id }) else { return }
                        do { try continueWatching.complete(latest) }
                        catch { operationError = error.localizedDescription }
                    },
                    dismiss: { position in
                        do { try continueWatching.dismiss(id: position.id) }
                        catch { operationError = error.localizedDescription }
                    },
                    resolve: browser.nextEpisode(after:),
                    openNext: openNextEpisode,
                    openSeries: openSite,
                    browse: { destination = .discover }
                )
                .id(ObjectIdentifier(browser))
                .task(id: continueWatchingRestoreRevision) {
                    await fillMissingSeriesIDs(continueWatching)
                }
            } else if let continueWatchingLoadError {
                ContentUnavailableView {
                    Label("Continue Watching Unavailable", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text(continueWatchingLoadError)
                } actions: {
                    Button("Try Again", action: prepareContinueWatching)
                }
            }
        case .watchlist, .watchNext, .viewingDiary, .favourites, .collection:
            if let library {
                if destination == .watchNext {
                    WatchNextView(
                        library: library,
                        continueWatching: continueWatching,
                        open: openSite,
                        resume: resumePlayback,
                        showWatchlist: { destination = .watchlist },
                        reportError: { operationError = $0.localizedDescription }
                    )
                } else if destination == .viewingDiary {
                    ViewingDiaryView(
                        library: library,
                        open: openSite,
                        showWatchlist: { destination = .watchlist },
                        reportError: { operationError = $0.localizedDescription }
                    )
                } else {
                    LibraryView(
                        destination: destination ?? .watchlist,
                        savedViewToOpen: $savedViewToOpen,
                        library: library,
                        continueWatching: continueWatching,
                        ratings: ratings,
                        open: openSite,
                        resume: resumePlayback,
                        browse: { destination = .discover },
                        showWatchlist: { destination = .watchlist },
                        renameCollection: { editor = .renameCollection($0) },
                        deleteCollection: { pendingCollectionDeletion = $0 },
                        removeTitle: { pendingTitleRemoval = $0 },
                        reportError: { operationError = $0.localizedDescription }
                    )
                    .id(destination)
                }
            } else if let libraryLoadError {
                ContentUnavailableView {
                    Label("Library Unavailable", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text(libraryLoadError)
                } actions: {
                    Button("Try Again", action: prepareLibrary)
                }
            } else {
                ProgressView("Opening Library…")
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if destination == .website {
            if browser.playerLayout == .browsing || browser.playerLayout == .fullScreen,
               let page = browser.ratingTitlePage, catalogueDetails?.id == page.id,
               let details = catalogueDetails?.details,
               let lookup = ratings.lookup(name: details.name, year: details.releaseYear, kind: page.kind, imdbID: details.imdbID) {
                ToolbarItem(placement: .principal) {
                    TitleRatingLinks(ratings: ratings, lookup: lookup)
                }
            }

            ToolbarItemGroup(placement: .navigation) {
                Button(action: browser.goBack) { Label("Back", systemImage: "chevron.left") }
                    .disabled(!browser.canGoBack)
                    .help("Previous Tubi page")
                Button(action: browser.goForward) { Label("Forward", systemImage: "chevron.right") }
                    .disabled(!browser.canGoForward)
                    .help("Next Tubi page")
            }
            ToolbarItemGroup {
                Button(action: browser.reload) { Label("Reload", systemImage: "arrow.clockwise") }
                    .help("Reload Tubi page")
                if let page = browser.titlePage, browser.failure == nil {
                    let savedTitle = library?.savedTitle(id: page.id)
                    if savedTitle != nil {
                        Button {
                            destination = .watchlist
                        } label: {
                            Label("Show Local Watchlist", systemImage: "bookmark.fill")
                        }
                        .help("Show the watchlist saved on this Mac")
                    } else {
                        Button {
                            saveCurrentTitle(page)
                        } label: {
                            Label("Add to Local Watchlist", systemImage: "bookmark")
                        }
                        .disabled(library == nil)
                        .help("Save this title to the watchlist on this Mac")
                    }
                    watchNextButton(for: page, savedTitle: savedTitle)
                    if catalogueDetails?.id == page.id,
                       case .available(let id) = catalogueDetails?.details.trailer,
                       let url = page.trailerURL(id: id) {
                        Button { openSite(url, isTrailer: true) } label: {
                            Label("Trailer", systemImage: "play.rectangle")
                        }
                        .help("Open this title’s trailer on Tubi")
                    }
                    if page.kind != .series || browser.playerLayout != .browsing {
                        Menu {
                            Button(theatreTitle, action: toggleTheatre)
                                .disabled(browser.playerLayout == .fullScreen)
                            Button(fullScreenTitle, action: toggleFullScreen)
                            Button(pictureInPictureTitle, action: togglePictureInPicture)
                        } label: {
                            Label("Video Presentation", systemImage: "rectangle.inset.filled")
                        }
                        .help("Theatre, full screen and Picture in Picture")
                    }
                }
                Button {
                    openInBrowser(browser.fallbackURL)
                } label: {
                    Label("Open in Browser", systemImage: "arrow.up.right.square")
                }
                .help("Open this Tubi page in your default browser")
            }
        }
    }

    private func watchNextButton(for page: TubiSite.TitlePage, savedTitle: SavedTitle?) -> some View {
        let isQueued = savedTitle?.isInWatchNext == true
        let label: LocalizedStringKey = if isQueued {
            "In Watch Next"
        } else if savedTitle == nil {
            "Save and Add to Watch Next"
        } else {
            "Add to Watch Next"
        }
        return Button {
            if isQueued {
                destination = .watchNext
            } else {
                saveCurrentTitle(page, addToWatchNext: true)
            }
        } label: {
            Label(label, systemImage: isQueued ? "text.badge.checkmark" : "text.badge.plus")
        }
        .disabled(library == nil)
        .help(isQueued ? "Show Watch Next" : label)
    }

    private func saveCurrentTitle(_ page: TubiSite.TitlePage, addToWatchNext: Bool = false) {
        guard let currentPage = browser.titlePage, currentPage.id == page.id else { return }
        saveTitle(currentPage, pageTitle: browser.pageTitle, addToWatchNext: addToWatchNext)
    }

    private func saveTitle(_ page: TubiSite.TitlePage, pageTitle: String, addToWatchNext: Bool = false) {
        let details = catalogueDetails?.id == page.id ? catalogueDetails?.details : nil
        let name = details?.name ?? page.displayTitle(pageTitle: pageTitle)
        performLibraryAction { library in
            if addToWatchNext {
                try library.saveAndAddToWatchNext(title: page, name: name, details: details)
            } else {
                try library.save(title: page, name: name, details: details)
            }
        }
    }

    private var keyboardActions: DeskKeyboardActions {
        let canPresent = destination == .website && browser.titlePage != nil
        let reload: (() -> Void)? = destination == .website ? { browser.reload() } : nil
        let theatre: (() -> Void)? = canPresent && (browser.playerLayout == .browsing || browser.playerLayout == .theatre) ? { toggleTheatre() } : nil
        let fullScreen: (() -> Void)? = canPresent ? { toggleFullScreen() } : nil
        let pictureInPicture: (() -> Void)? = canPresent ? { togglePictureInPicture() } : nil
        let canUseLibraryCommands = library != nil && !libraryBackupBusy && editor == nil
            && !presentsLibraryImporter && !presentsLibraryExporter
        let quickOpen: (() -> Void)? = canUseLibraryCommands ? { editor = .quickOpen } : nil
        let export: (() -> Void)? = canUseLibraryCommands ? { exportLibrary() } : nil
        let restore: (() -> Void)? = canUseLibraryCommands ? { presentsLibraryImporter = true } : nil
        return DeskKeyboardActions(
            discover: { destination = .discover },
            watchlist: { destination = .watchlist },
            favourites: { destination = .favourites },
            search: { searchIsPresented = true },
            openLink: { editor = .link },
            quickOpen: quickOpen,
            exportLibrary: export,
            restoreLibrary: restore,
            reload: reload,
            theatreTitle: theatreTitle,
            theatre: theatre,
            fullScreenTitle: fullScreenTitle,
            fullScreen: fullScreen,
            pictureInPictureTitle: pictureInPictureTitle,
            pictureInPicture: pictureInPicture
        )
    }

    private var theatreTitle: LocalizedStringKey { browser.playerLayout == .theatre ? "Exit Theatre Mode" : "Enter Theatre Mode" }
    private var fullScreenTitle: LocalizedStringKey { browser.playerLayout == .fullScreen ? "Exit Full Screen Video" : "Enter Full Screen Video" }
    private var pictureInPictureTitle: LocalizedStringKey {
        if browser.playerLayout == .floating { return "Restore from Floating Player" }
        return browser.isPictureInPicture ? "Exit Picture in Picture" : "Enter Picture in Picture"
    }

    private func toggleTheatre() { Task { await browser.toggleTheatre() } }
    private func toggleFullScreen() { Task { await browser.togglePlayerFullScreen() } }
    private func togglePictureInPicture() { Task { await browser.togglePictureInPicture() } }

    private func prepareLibrary() {
        guard library == nil else { return }
        do {
            library = try LibraryStore()
            libraryLoadError = nil
        } catch {
            libraryLoadError = error.localizedDescription
        }
    }

    private func prepareContinueWatching() {
        guard continueWatching == nil else { return }
        do {
            continueWatching = try ContinueWatchingStore()
            continueWatchingLoadError = nil
        } catch {
            continueWatchingLoadError = error.localizedDescription
        }
    }

    private var playbackRequest: PlaybackRequest? {
        guard destination == .website, continueWatching != nil, let page = browser.titlePage,
              browser.trailerPage == nil, let catalogueDetails, catalogueDetails.id == page.id,
              let duration = catalogueDetails.details.playbackDuration(for: page.kind)
        else { return nil }
        return PlaybackRequest(browser: ObjectIdentifier(browser), documentRevision: browser.documentRevision,
                                   page: page, duration: duration)
    }

    private func observePlayback(_ request: PlaybackRequest) async {
        guard let continueWatching else { return }
        let activeBrowser = browser
        var playedInThisVisit = false
        while !Task.isCancelled {
            if let sample = await activeBrowser.playback(for: request.page, duration: request.duration),
               playbackRequest == request {
                if !sample.paused { playedInThisVisit = true }
                do {
                    if sample.ended {
                        if request.page.kind == .episode {
                            if playedInThisVisit {
                                let details = catalogueDetails?.details
                                try continueWatching.complete(PlaybackPosition(
                                    url: request.page.url, name: details?.name ?? request.page.defaultName,
                                    releaseYear: details?.releaseYear, seconds: request.duration,
                                    duration: request.duration, episode: details?.episode
                                ))
                                playedInThisVisit = false
                            }
                        } else {
                            try continueWatching.remove(id: request.page.id)
                        }
                    } else if playedInThisVisit, !sample.resumed {
                        let details = catalogueDetails?.details
                        try continueWatching.record(
                            PlaybackPosition(
                                url: request.page.url,
                                name: details?.name ?? request.page.displayTitle(pageTitle: activeBrowser.pageTitle),
                                releaseYear: details?.releaseYear,
                                seconds: Int(sample.position), duration: request.duration, episode: details?.episode
                            ), paused: sample.paused
                        )
                    }
                } catch {
                    operationError = error.localizedDescription
                    return
                }
            }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }

    private func changeAutoplay(to enabled: Bool) {
        nextEpisodeAction?.cancel()
        guard browser.autoplayEnabled != enabled else { return }
        let page = browser.fallbackURL
        let previous = browser
        Task { await previous.leavePresentationForNavigation() }
        browser.pauseMediaPlayback()
        browser.setMediaPlaybackSuspended(true)
        catalogueDetails = nil

        // WebKit applies the media policy when it creates the view. Both views use the same website data store.
        browser = TubiBrowser(autoplayEnabled: enabled)
        if let failedFilm = previous.failedResume {
            browser.showResumeFailure(failedFilm)
            resumePage = nil
            return
        }
        if resumePage == nil, TubiSite.isTubiURL(page) { resumePage = page }
        if destination == .website {
            browser.open(resumePage ?? TubiSite.home, isTrailer: previous.trailerPage?.url == page)
            resumePage = nil
        }
    }

    private func readCatalogueDetails() async {
        guard let page = browser.ratingTitlePage else { return }
        if catalogueDetails?.id != page.id { catalogueDetails = nil }
        if let cached = cachedTitleDetails[page.id],
           (page.kind != .film || (cached.runtimeSeconds != nil && cached.isFeatureFilm != nil)),
           (page.kind != .episode || (cached.runtimeSeconds != nil && cached.episode?.seriesID != nil)),
           (page.kind == .episode || cached.trailer != nil) {
            applyCatalogueDetails(cached, for: page)
            return
        }

        // Client-side navigation can update the URL before publishing new title metadata.
        var details: TubiTitleDetails?
        for delay in [Duration.zero, .milliseconds(250), .milliseconds(750)] {
            if delay != .zero {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            let candidate = await browser.catalogueDetails(for: page)
            guard !Task.isCancelled, browser.ratingTitlePage?.url == page.url else { return }
            guard let candidate else { continue }
            details = candidate.fillingMissing(from: details)
            if let details { catalogueDetails = (page.id, details) }
            if page.kind == .episode, details?.runtimeSeconds != nil, details?.episode?.seriesID != nil { break }
            if page.kind != .episode, details?.releaseYear != nil, details?.imdbID != nil,
               (page.kind != .film || (details?.runtimeSeconds != nil && details?.isFeatureFilm != nil)),
               (page.kind == .episode || details?.trailer != nil) { break }
        }
        // Search and category links can leave Tubi's catalogue data from the previous page in place.
        // The public title document has its own catalogue record even after client-side navigation.
        if page.kind == .episode
            ? details?.runtimeSeconds == nil || details?.episode?.seriesID == nil
            : details?.imdbID == nil || details?.trailer == nil ||
                (page.kind == .film && (details?.runtimeSeconds == nil || details?.isFeatureFilm == nil)) {
            let publicDetails = await browser.publicCatalogueDetails(for: page)
            guard !Task.isCancelled, browser.ratingTitlePage?.url == page.url else { return }
            if let publicDetails {
                details = details?.fillingMissing(from: publicDetails) ?? publicDetails
            }
        }
        if let details {
            if details.imdbID != nil {
                if cachedTitleDetails.count >= 256 { cachedTitleDetails.removeAll(keepingCapacity: true) }
                cachedTitleDetails[page.id] = details
            }
            applyCatalogueDetails(details, for: page)
        }
    }

    private func applyCatalogueDetails(_ details: TubiTitleDetails, for page: TubiSite.TitlePage) {
        catalogueDetails = (page.id, details)
        if let episode = details.episode {
            do { try continueWatching?.enrichEpisode(id: page.id, episode: episode) }
            catch { operationError = error.localizedDescription }
        }
        if let library, library.savedTitle(id: page.id) != nil {
            performLibraryAction { try $0.updateDetails(details, for: page) }
        }
    }

    private func performLibraryAction(_ work: (LibraryStore) throws -> Void) {
        guard let library else {
            operationError = DeskError.libraryUnavailable.localizedDescription
            return
        }
        do { try work(library) } catch { operationError = error.localizedDescription }
    }

    private func exportLibrary() {
        editor = .backupLibrary
    }

    private func prepareLibraryExporter() {
        guard let includeProgress = pendingLibraryExport, let library else { return }
        pendingLibraryExport = nil
        let snapshot = library.makeBackup()
        let progress = includeProgress ? continueWatching?.entries : nil
        if includeProgress && progress == nil {
            operationError = DeskError.continueWatchingUnavailable.localizedDescription
            return
        }
        libraryBackupBusy = true
        Task {
            defer { libraryBackupBusy = false }
            do {
                let data = try await Task.detached {
                    let backup = try progress.map { try snapshot.includingContinueWatching($0) } ?? snapshot
                    return try backup.encoded()
                }.value
                libraryExport = LibraryBackupDocument(data: data)
                presentsLibraryExporter = true
            } catch {
                operationError = error.localizedDescription
            }
        }
    }

    private func reviewLibraryBackup(_ result: Result<URL, any Error>) {
        guard let library else { return }
        libraryBackupBusy = true
        Task {
            defer { libraryBackupBusy = false }
            do {
                let url = try result.get()
                let backup = try await Task.detached { try LibraryBackup.read(from: url) }.value
                let plan = try library.previewMerge(backup)
                let progress = try backup.continueWatching.flatMap { _ in
                    try continueWatching.map { try backup.planContinueWatching(into: $0.entries) }
                }
                editor = .restoreLibrary(backup, plan, progress, filename: url.lastPathComponent)
            } catch {
                operationError = error.localizedDescription
            }
        }
    }

    private func applyProgressRestore(_ plan: ContinueWatchingMergePlan) throws -> ContinueWatchingStore.RestoreResult {
        guard let continueWatching else { throw DeskError.continueWatchingUnavailable }
        let result = try continueWatching.applyRestore(plan)
        if result == .applied {
            nextEpisodeAction?.cancel()
            continueWatchingRestoreRevision += 1
        }
        return result
    }

    private func openLibraryItem(_ id: QuickOpenSearch.Entry.ID) {
        guard let library else { return }
        switch id {
        case .title(let id):
            if let title = library.savedTitle(id: id) { openSite(title.url) }
        case .collection(let id):
            if library.collections.contains(where: { $0.id == id }) { destination = .collection(id) }
        case .savedView(let id):
            if let view = library.watchlistViews.first(where: { $0.id == id }) { showSavedView(view) }
        }
    }

    private func showSavedView(_ view: SavedWatchlistView) {
        savedViewToOpen = view
        destination = .watchlist
    }

    private func openSite(_ url: URL) {
        openSite(url, isTrailer: false)
    }

    private func openSite(_ url: URL, isTrailer: Bool) {
        searchIsPresented = false
        resumePage = nil
        browser.open(url, isTrailer: isTrailer)
        destination = .website
    }

    private func resumePlayback(_ position: PlaybackPosition) {
        searchIsPresented = false
        resumePage = nil
        let allowsPageRetry = destination == .watchlist || destination == .watchNext
            || TubiSite.titlePage(for: position.url)?.kind == .episode
        browser.resumePlayback(position, allowsPageRetry: allowsPageRetry)
        destination = .website
    }

    private func fillMissingSeriesIDs(_ store: ContinueWatchingStore) async {
        let activeBrowser = browser
        for position in store.entries.lazy.filter({ $0.episode != nil && $0.episode?.seriesID == nil }).prefix(12) {
            guard !Task.isCancelled, destination == .continueWatching, browser === activeBrowser else { return }
            guard let page = TubiSite.titlePage(for: position.url),
                  let episode = await activeBrowser.seriesDetails(for: page), !Task.isCancelled else { continue }
            do { try store.enrichEpisode(id: page.id, episode: episode) }
            catch { operationError = error.localizedDescription; return }
        }
    }

    private func openNextEpisode(_ row: ContinueWatchingRow, shown: TubiSite.TitlePage) {
        guard let store = continueWatching, let anchor = row.anchor else { return }
        let activeBrowser = browser
        nextEpisodeAction?.cancel()
        nextEpisodeAction = Task {
            let target = await activeBrowser.nextEpisode(after: anchor)
            guard !Task.isCancelled, destination == .continueWatching, browser === activeBrowser,
                  let current = store.rows.first(where: { $0.id == row.id }), current.anchor == anchor else { return }
            guard let target, target == shown else {
                operationError = String(localized: "The next episode could not be verified. Your progress is saved.")
                return
            }
            switch current.action(successor: target, entries: store.entries) {
            case .next(let page): openSite(page.url)
            case .resume(let position): resumePlayback(position)
            default: break
            }
        }
    }

    private func searchTubi() {
        let searchTerm = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !searchTerm.isEmpty else { return }
        openSite(TubiSite.search(searchTerm))
    }

    private func openInBrowser(_ url: URL) {
        guard NSWorkspace.shared.open(url) else {
            operationError = DeskError.browserUnavailable.localizedDescription
            return
        }
        browser.pauseMediaPlayback()
    }
}

private enum DeskError: LocalizedError {
    case invalidTubiLink, libraryUnavailable, continueWatchingUnavailable, browserUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidTubiLink: String(localized: "Enter an HTTPS link from tubitv.com.")
        case .libraryUnavailable: String(localized: "Your local library could not be opened.")
        case .continueWatchingUnavailable: String(localized: "Continue Watching could not be opened.")
        case .browserUnavailable: String(localized: "macOS could not open a browser for this link.")
        }
    }
}
