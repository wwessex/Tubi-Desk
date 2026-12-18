import SwiftUI

struct LibraryView: View {
    let destination: DeskWindow.Destination
    @Binding var savedViewToOpen: SavedWatchlistView?
    let library: LibraryStore
    let continueWatching: ContinueWatchingStore?
    let ratings: FilmRatings
    let open: (URL) -> Void
    let resume: (PlaybackPosition) -> Void
    let browse: () -> Void
    let showWatchlist: () -> Void
    let renameCollection: (TitleCollection) -> Void
    let deleteCollection: (TitleCollection) -> Void
    let removeTitle: (SavedTitle) -> Void
    let reportError: (any Error) -> Void

    private struct RatingRequest: Equatable, Sendable {
        let id: String
        let lookup: FilmRatings.Lookup
    }

    private enum WatchlistViewEditor: Identifiable {
        case create
        case rename(SavedWatchlistView)

        var id: String {
            switch self {
            case .create: "create"
            case .rename(let view): view.id.uuidString
            }
        }
    }

    private enum WatchlistViewChange {
        case update(SavedWatchlistView)
        case delete(SavedWatchlistView)

        var title: LocalizedStringKey {
            switch self {
            case .update: "Update Saved View?"
            case .delete: "Delete Saved View?"
            }
        }
    }

    @Environment(\.locale) private var locale
    @State private var filter = ""
    @State private var watchlist = WatchlistOptions()
    @State private var watchlistViewEditor: WatchlistViewEditor?
    @State private var pendingWatchlistViewChange: WatchlistViewChange?
    @State private var pickedTitleID: String?
    @State private var presentsDoubleFeature = false
    @State private var loadedRatings: (requests: [RatingRequest], scores: [String: FilmRatings.Scores])?
    @State private var progressTitle: SavedTitle?
    @FocusState private var titleActionsFocus: String?
    @AccessibilityFocusState private var titleActionsSpeech: String?

    private var isWatchlist: Bool { destination == .watchlist }

    private var collection: TitleCollection? {
        guard case .collection(let id) = destination else { return nil }
        return library.collections.first { $0.id == id }
    }

    private var heading: String {
        if let collection { return collection.name }
        return destination == .favourites ? String(localized: "Favourites") : String(localized: "Watchlist")
    }

    private var symbol: String {
        if collection != nil { return "folder" }
        return destination == .favourites ? "heart" : "bookmark"
    }

    private var subtitle: LocalizedStringKey {
        if collection != nil { return "A collection from your watchlist." }
        if destination == .favourites { return "Titles you’ve marked with a heart on this Mac." }
        return "Films and TV shows saved on this Mac."
    }

    private var savedTitles: [SavedTitle] {
        if let collection {
            return collection.titles.sorted {
                if $0.dateAdded == $1.dateAdded { return $0.id < $1.id }
                return $0.dateAdded > $1.dateAdded
            }
        }
        if destination == .favourites { return library.titles.filter(\.isFavourite) }
        return library.titles
    }

    var body: some View {
        libraryContent
            .opacity(progressTitle == nil ? 1 : 0)
            .accessibilityHidden(progressTitle != nil)
            .disabled(progressTitle != nil)
            .overlay {
                if let progressTitle, let listing = TubiSeriesCatalogue.Listing(progressTitle.url) {
                    SavedSeriesProgressView(
                        title: progressTitle.displayName, listing: listing, library: library, playback: continueWatching,
                        open: open, resume: resume, back: { self.progressTitle = nil }, reportError: reportError
                    )
                    .id(progressTitle.id)
                }
            }
            .onChange(of: progressTitle?.id) { old, new in
                guard let old, new == nil else { return }
                titleActionsFocus = old
                titleActionsSpeech = old
            }
    }

    private var libraryContent: some View {
        let titles = savedTitles
        let filters = isWatchlist ? library.availableWatchlistOptions(watchlist) : WatchlistOptions()
        let (matching, hasUnknownRuntimes) = filters.matchingRuntime(filters.matchingMetadata(titles, search: filter))
        let filtersIMDb = filters.minimumIMDbScore != nil
        let loadsSharedRatings = filtersIMDb || (isWatchlist && filters.sort.usesScores &&
            (filters.sort != .tmdbScore || ratings.isTMDBConnected))
        let requests: [RatingRequest] = loadsSharedRatings ? matching.compactMap { title in
            ratings.lookup(for: title).map { RatingRequest(id: title.id, lookup: $0) }
        } : []
        let scores = loadedRatings?.requests == requests ? loadedRatings?.scores : nil
        let loadingRatings = !requests.isEmpty && scores == nil
        let (ratedMatches, hasUnavailableScores) = filters.matchingIMDb(matching, scores: scores ?? [:])
        let results = isWatchlist ? filters.ordered(ratedMatches, scores: scores ?? [:]) : matching
        let pickedTitle = results.first { $0.id == pickedTitleID }

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(heading)
                        .font(.largeTitle.weight(.bold))
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if isWatchlist {
                    ViewThatFits(in: .horizontal) {
                        HStack { pickButtons(results: results, waitingForIMDb: filtersIMDb && loadingRatings) }
                        VStack(alignment: .trailing) {
                            pickButtons(results: results, waitingForIMDb: filtersIMDb && loadingRatings)
                        }
                    }
                    .buttonStyle(.bordered)
                } else if let collection {
                    Menu {
                        Button("Rename…") { renameCollection(collection) }
                        Button("Delete Collection…", role: .destructive) { deleteCollection(collection) }
                    } label: {
                        Label("Collection Actions", systemImage: "ellipsis.circle")
                            .labelStyle(.iconOnly)
                    }
                    .accessibilityLabel("Collection Actions")
                    .help("Rename or delete this collection")
                    .fixedSize()
                }
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 24)

            if isWatchlist || !titles.isEmpty { filterBar }

            if isWatchlist {
                watchlistFilters(titles: titles)
                if let pickedTitle {
                    pickCard(pickedTitle, scores: scores?[pickedTitle.id], candidates: results)
                }
                if hasUnknownRuntimes {
                    Text("Films with unknown runtimes are hidden.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 30)
                        .padding(.bottom, 8)
                }
                if loadingRatings {
                    let progressLabel: LocalizedStringKey = filtersIMDb ? "Checking IMDb scores…" : "Loading ratings…"
                    ProgressView(progressLabel)
                        .controlSize(.small)
                        .padding(.horizontal, 30)
                        .padding(.bottom, 8)
                } else if hasUnavailableScores {
                    Text("Titles with unavailable IMDb scores are hidden.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 30)
                        .padding(.bottom, 8)
                }
            }

            if titles.isEmpty {
                emptyLibrary
            } else if filtersIMDb && loadingRatings {
                Spacer(minLength: 0)
            } else if results.isEmpty {
                emptyResults(term: filter.trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(results) { title in
                            titleRow(title, usesSharedRatings: loadsSharedRatings, scores: scores?[title.id])
                        }
                    }
                    .padding(.horizontal, 30)
                    .padding(.top, 3)
                    .padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: 1150, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DeskTheme.background)
        .sheet(isPresented: $presentsDoubleFeature) {
            DoubleFeaturePicker(candidates: results) { try library.addToWatchNext($0) }
        }
        .onChange(of: savedViewToOpen?.id, initial: true) { _, _ in
            guard isWatchlist, let view = savedViewToOpen else { return }
            apply(view)
            savedViewToOpen = nil
        }
        .onChange(of: pickedTitle?.id) { _, id in
            if id == nil { pickedTitleID = nil }
        }
        .task(id: requests) {
            if requests.isEmpty {
                loadedRatings = nil
            } else if loadedRatings?.requests != requests {
                await loadRatings(for: requests)
            }
        }
    }

    @ViewBuilder private func pickButtons(results: [SavedTitle], waitingForIMDb: Bool) -> some View {
        Button {
            pick(from: results)
        } label: {
            Label("Pick for Me", systemImage: "shuffle")
        }
        .disabled(results.isEmpty)
        .fixedSize()

        Button {
            presentsDoubleFeature = true
        } label: {
            Label("Pick a Double Feature…", systemImage: "film.stack")
        }
        .disabled(waitingForIMDb)
        .fixedSize()
    }

    private var filterBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Filter Titles", text: $filter)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Filter Titles")
                if !filter.isEmpty {
                    Button { filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Clear Filter")
                }
            }
            .padding(9)
            .frame(maxWidth: 265)
            .background(DeskTheme.surface, in: .rect(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7).strokeBorder(DeskTheme.border)
                    .allowsHitTesting(false)
            }

            if isWatchlist { savedViewsMenu.fixedSize() }
        }
        .padding(.horizontal, 30)
        .padding(.bottom, 12)
        .sheet(item: $watchlistViewEditor) { editor in
            switch editor {
            case .create:
                TextEntrySheet(
                    title: "Save Watchlist View",
                    field: "View Name",
                    placeholder: "e.g. Unwatched Films",
                    initialValue: "",
                    actionTitle: "Save"
                ) { name in
                    try library.saveWatchlistView(named: name, search: filter, options: watchlist)
                }
            case .rename(let view):
                TextEntrySheet(
                    title: "Rename Saved View",
                    field: "View Name",
                    placeholder: "View Name",
                    initialValue: view.name,
                    actionTitle: "Rename"
                ) { name in
                    try library.rename(view, to: name)
                }
            }
        }
        .confirmationDialog(
            pendingWatchlistViewChange?.title ?? "Saved Views",
            isPresented: Binding(
                get: { pendingWatchlistViewChange != nil },
                set: { if !$0 { pendingWatchlistViewChange = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingWatchlistViewChange
        ) { change in
            switch change {
            case .update(let view):
                Button("Update View") {
                    perform { try library.update(view, search: filter, options: watchlist) }
                }
            case .delete(let view):
                Button("Delete View", role: .destructive) {
                    perform { try library.delete(view) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { change in
            switch change {
            case .update(let view):
                Text("Replace the search, filters and sort order for “\(view.name)” with the current Watchlist settings?")
            case .delete(let view):
                Text("“\(view.name)” will be removed from Saved Views.")
            }
        }
    }

    private var savedViewsMenu: some View {
        Menu {
            ForEach(library.watchlistViews) { view in
                Button(view.name) { apply(view) }
            }
            if !library.watchlistViews.isEmpty { Divider() }
            Button("Save Current View…") { watchlistViewEditor = .create }
            if !library.watchlistViews.isEmpty {
                Divider()
                Menu("Pin to Sidebar") {
                    ForEach(library.watchlistViews) { view in
                        Toggle(view.name, isOn: Binding(
                            get: { view.isPinned },
                            set: { pinned in perform { try library.setPinned(pinned, for: view) } }
                        ))
                    }
                }
                Menu("Rename View") {
                    ForEach(library.watchlistViews) { view in
                        Button(view.name) { watchlistViewEditor = .rename(view) }
                    }
                }
                Menu("Update with Current Settings") {
                    ForEach(library.watchlistViews) { view in
                        Button(view.name) { pendingWatchlistViewChange = .update(view) }
                    }
                }
                Menu("Delete View") {
                    ForEach(library.watchlistViews) { view in
                        Button(view.name) { pendingWatchlistViewChange = .delete(view) }
                    }
                }
            }
        } label: {
            Label("Saved Views", systemImage: "line.3.horizontal.decrease")
        }
    }

    private func apply(_ view: SavedWatchlistView) {
        filter = view.search
        watchlist = library.availableWatchlistOptions(view.options)
        pickedTitleID = nil
    }

    private func watchlistFilters(titles: [SavedTitle]) -> some View {
        let decades = watchlist.availableDecades(in: titles)
        let titleType = Binding(
            get: { watchlist.kind },
            set: { kind in
                watchlist.kind = kind
                if kind != .film { watchlist.maximumRuntimeMinutes = nil }
            }
        )
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Toggle("Unwatched Only", isOn: $watchlist.unwatchedOnly)
                    .toggleStyle(.checkbox)
                Picker("Title Type", selection: titleType) {
                    Text("All Types").tag(Optional<TubiSite.TitlePage.Kind>.none)
                    Text("Films").tag(Optional(TubiSite.TitlePage.Kind.film))
                    Text("TV Series").tag(Optional(TubiSite.TitlePage.Kind.series))
                    Text("Episodes").tag(Optional(TubiSite.TitlePage.Kind.episode))
                }
                .labelsHidden()
                .help("Filter by title type")
                HStack(spacing: 8) {
                    Text("Sort by")
                        .accessibilityHidden(true)
                    Picker("Sort by", selection: $watchlist.sort) {
                        ForEach(WatchlistOptions.Sort.allCases, id: \.self) { sort in
                            Text(sort.label).tag(sort)
                        }
                    }
                    .labelsHidden()
                    .help("Sort the Watchlist")
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    collectionPicker
                    releaseDecadePicker(decades)
                    minimumIMDbScorePicker
                    maximumRuntimePicker
                }
                VStack(alignment: .leading, spacing: 8) {
                    collectionPicker
                    releaseDecadePicker(decades)
                    minimumIMDbScorePicker
                    maximumRuntimePicker
                }
            }
        }
        .padding(.horizontal, 30)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var collectionPicker: some View {
        if !library.collections.isEmpty {
            let selection = Binding(
                get: { library.availableWatchlistOptions(watchlist).collectionID },
                set: { watchlist.collectionID = $0 }
            )
            HStack(spacing: 8) {
                Text("Collection")
                    .accessibilityHidden(true)
                Picker("Collection", selection: selection) {
                    Text("All Titles").tag(UUID?.none)
                    ForEach(library.collections) { collection in
                        Text(collection.name).tag(Optional(collection.id))
                    }
                }
                .labelsHidden()
                .help("Filter by collection")
                .frame(maxWidth: 180)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func releaseDecadePicker(_ decades: [Int]) -> some View {
        HStack(spacing: 8) {
            Text("Release Decade")
                .accessibilityHidden(true)
            Picker("Release Decade", selection: $watchlist.releaseDecade) {
                Text("All Decades").tag(Int?.none)
                ForEach(decades, id: \.self) { decade in
                    Text("\(decade.formatted(.number.grouping(.never)))s").tag(Optional(decade))
                }
            }
            .labelsHidden()
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var minimumIMDbScorePicker: some View {
        HStack(spacing: 8) {
            Text("Minimum IMDb Score")
                .accessibilityHidden(true)
            Picker("Minimum IMDb Score", selection: $watchlist.minimumIMDbScore) {
                Text("No Minimum").tag(Int?.none)
                ForEach(1...10, id: \.self) { score in
                    Text("\(score)/10").tag(Optional(score))
                }
            }
            .labelsHidden()
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var maximumRuntimePicker: some View {
        let limit = Binding(
            get: { watchlist.maximumRuntimeMinutes },
            set: { minutes in
                watchlist.maximumRuntimeMinutes = minutes
                if minutes != nil { watchlist.kind = .film }
            }
        )
        return HStack(spacing: 8) {
            Text("Maximum Runtime")
                .accessibilityHidden(true)
            Picker("Maximum Runtime", selection: limit) {
                Text("No Limit").tag(Int?.none)
                ForEach([45, 60, 75, 90, 105, 120, 150, 180], id: \.self) { minutes in
                    Text("\(minutes) min").tag(Optional(minutes))
                }
            }
            .labelsHidden()
            .help("Limit Watchlist results to films that fit this runtime")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func pick(from candidates: [SavedTitle]) {
        pickedTitleID = WatchlistOptions.pick(from: candidates, excluding: pickedTitleID)?.id
    }

    private func pickCard(_ title: SavedTitle, scores: FilmRatings.Scores?, candidates: [SavedTitle]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title.displayNameWithYear)
                        .font(.headline)
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    if let duration = runtimeLabel(for: title) {
                        Text(duration)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if let scores {
                    TitleRatingBadges(scores: scores)
                } else if let lookup = ratings.lookup(for: title) {
                    TitleRatingLinks(ratings: ratings, lookup: lookup)
                }
                Button {
                    pickedTitleID = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss Pick")
                .help("Dismiss Pick")
            }
            HStack(spacing: 8) {
                Button("Open on Tubi") { open(title.url) }
                    .buttonStyle(.borderedProminent)
                Button("Pick Again") { pick(from: candidates) }
                    .buttonStyle(.bordered)
                    .disabled(candidates.count < 2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DeskTheme.surface, in: .rect(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11).strokeBorder(DeskTheme.border)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 30)
        .padding(.bottom, 12)
    }

    @ViewBuilder private func emptyResults(term: String) -> some View {
        Group {
            if isWatchlist {
                ContentUnavailableView {
                    Label("No Matching Titles", systemImage: "magnifyingglass")
                } actions: {
                    Button("Clear Filters") {
                        filter = ""
                        watchlist = WatchlistOptions(sort: watchlist.sort)
                    }
                }
            } else {
                ContentUnavailableView.search(text: term)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadRatings(for requests: [RatingRequest]) async {
        let ratings = ratings
        let scores = await withTaskGroup(of: (String, FilmRatings.Scores).self) { group in
            let concurrentLookups = 4
            var remaining = requests.dropFirst(concurrentLookups).makeIterator()
            for request in requests.prefix(concurrentLookups) {
                group.addTask { (request.id, await ratings.scores(for: request.lookup)) }
            }
            var scores: [String: FilmRatings.Scores] = [:]
            for await (id, score) in group {
                guard !Task.isCancelled else { break }
                scores[id] = score
                if let request = remaining.next() {
                    group.addTask { (request.id, await ratings.scores(for: request.lookup)) }
                }
            }
            return scores
        }
        if !Task.isCancelled { loadedRatings = (requests, scores) }
    }

    private var emptyLibrary: some View {
        ContentUnavailableView {
            Label(emptyTitle, systemImage: symbol)
        } description: {
            Text(emptyDescription)
        } actions: {
            HStack {
                if destination != .watchlist, !library.titles.isEmpty {
                    Button("Go to Watchlist", action: showWatchlist)
                } else {
                    Button("Discover Tubi", action: browse)
                }
                if destination == .watchlist || destination == .favourites {
                    Button("Open Tubi List & History") { open(TubiSite.listAndHistory) }
                        .help("View the My List tab for your Tubi account")
                }
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitle: LocalizedStringKey {
        if collection != nil { return "This Collection Is Empty" }
        return destination == .favourites ? "No Local Favourites Yet" : "Your Local Watchlist Is Empty"
    }

    private var emptyDescription: LocalizedStringKey {
        if collection != nil { return "Use a title’s menu in your watchlist to add it to this collection." }
        if destination == .favourites { return "Save a title to Watchlist and select its heart to favourite it on this Mac." }
        return "Open a title on Tubi and select Add to Local Watchlist in the toolbar to save it on this Mac."
    }

    private func runtimeLabel(for title: SavedTitle) -> String? {
        title.runtimeMinutes.map { minutes in
            Duration.seconds(minutes * 60).formatted(
                .units(allowed: [.hours, .minutes], width: .abbreviated).locale(locale)
            )
        }
    }

    private func titleRow(_ title: SavedTitle, usesSharedRatings: Bool, scores: FilmRatings.Scores?) -> some View {
        let isFavourite = title.isFavourite
        let kind = title.kind
        let titleWithYear = title.displayNameWithYear
        let duration = isWatchlist ? runtimeLabel(for: title) : nil
        let details = [kind?.label, title.releaseYear.map(String.init), duration].compactMap { $0 }

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Button { open(title.url) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: kind == .series ? "tv" : "film")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(DeskTheme.accent)
                            .frame(width: 43, height: 39)
                            .background(DeskTheme.accent.opacity(0.10), in: .rect(cornerRadius: 8))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title.displayName)
                                .font(.callout.weight(.semibold))
                                .lineLimit(2)
                            if !details.isEmpty {
                                Text(details.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(([title.displayName] + details).joined(separator: ", "))
                .accessibilityHint("Open on Tubi")
                .help("Open on Tubi")

                if isWatchlist, let film = continueWatching?.position(for: title) {
                    ResumeControls(position: film, title: titleWithYear, resume: resume)
                }
            }

            if usesSharedRatings {
                TitleRatingBadges(scores: scores)
            } else if let lookup = ratings.lookup(for: title) {
                TitleRatingLinks(ratings: ratings, lookup: lookup)
            }

            if isWatchlist {
                Toggle(isOn: Binding(
                    get: { title.isWatched },
                    set: { watched in perform { try library.setWatched(watched, for: title) } }
                )) {
                    Text("Watched")
                        .font(.caption)
                }
                .toggleStyle(.checkbox)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel("Watched status for \(titleWithYear)")
                .help(title.isWatched ? "Mark as Unwatched" : "Mark as Watched")
            }

            Button {
                perform { try library.setFavourite(!isFavourite, for: title) }
            } label: {
                Image(systemName: isFavourite ? "heart.fill" : "heart")
                    .font(.system(size: 14))
                    .frame(width: 23, height: 22)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(isFavourite ? DeskTheme.accent : .secondary)
            .accessibilityLabel(isFavourite ? Text("Remove \(titleWithYear) from Favourites") : Text("Add \(titleWithYear) to Favourites"))
            .help(isFavourite ? Text("Remove from Favourites") : Text("Add to Favourites"))

            Menu {
                if isWatchlist, kind == .series, TubiSeriesCatalogue.Listing(title.url) != nil {
                    Button("Series Progress") { progressTitle = title }
                }
                if title.isWatched {
                    Button("Log Rewatch") { perform { try library.logViewing(for: title) } }
                }
                if title.isInWatchNext {
                    Button("Remove from Watch Next") { perform { try library.removeFromWatchNext(title) } }
                } else {
                    Button("Add to Watch Next") { perform { try library.addToWatchNext(title) } }
                }
                if !library.collections.isEmpty {
                    Section("Collections") {
                        ForEach(library.collections) { collection in
                            Toggle(collection.name, isOn: Binding(
                                get: { title.collections.contains { $0.id == collection.id } },
                                set: { included in
                                    perform { try library.setMembership(included, for: title, in: collection) }
                                }
                            ))
                        }
                    }
                }
                Button("Remove from Watchlist…", role: .destructive) { removeTitle(title) }
            } label: {
                Label("Title Actions", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
            }
            .accessibilityLabel("Actions for \(titleWithYear)")
            .accessibilityIdentifier("Watchlist.Actions.\(title.id)")
            .focused($titleActionsFocus, equals: title.id)
            .accessibilityFocused($titleActionsSpeech, equals: title.id)
            .help("Organise this title")
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(DeskTheme.surface, in: .rect(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11).strokeBorder(DeskTheme.border)
                .allowsHitTesting(false)
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { reportError(error) }
    }
}

private extension WatchlistOptions.Sort {
    var label: LocalizedStringKey {
        switch self {
        case .dateAdded: "Date Added"
        case .releaseYear: "Release Year"
        case .shortestFirst: "Shortest First"
        case .imdbScore: "IMDb Score"
        case .tmdbScore: "TMDB Score"
        }
    }
}

extension TubiSite.TitlePage.Kind {
    var label: String {
        switch self {
        case .film: String(localized: "Film")
        case .series: String(localized: "TV series")
        case .episode: String(localized: "TV episode")
        }
    }
}
