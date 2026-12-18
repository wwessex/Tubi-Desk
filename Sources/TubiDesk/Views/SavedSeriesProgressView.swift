import SwiftUI

struct SavedSeriesProgressView: View {
    let title: String
    let listing: TubiSeriesCatalogue.Listing
    let library: LibraryStore
    let playback: ContinueWatchingStore?
    let open: (URL) -> Void
    let resume: (PlaybackPosition) -> Void
    let back: () -> Void
    let reportError: (Error) -> Void

    @State private var lookup = TubiPublicSeriesLookup()
    @State private var catalogue: TubiSeriesCatalogue?
    @State private var episodeResults: [String: TubiSeriesCatalogue.EpisodeResult] = [:]
    @State private var selectedSeason: Int?
    @State private var refresh = 0
    @State private var catalogueRevision = 0
    @State private var loading = true
    @State private var unavailable = false
    @State private var opening = false
    @State private var status: String?
    @State private var openTask: Task<Void, Never>?
    @FocusState private var backFocus: Bool
    @AccessibilityFocusState private var backSpeech: Bool

    private var knownEntries: [PlaybackPosition] {
        playback?.entries.filter { $0.episode?.seriesID == listing.seriesID } ?? []
    }

    private var season: TubiSeriesCatalogue.Season? {
        catalogue?.seasons.first { $0.number == selectedSeason }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("Back to Watchlist", action: back)
                .accessibilityIdentifier("SeriesProgress.Back")
                .focused($backFocus)
                .accessibilityFocused($backSpeech)
            Text("Series Progress").font(.title2).accessibilityAddTraits(.isHeader)
            Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            if let catalogue, let season {
                Picker("Season", selection: $selectedSeason) {
                    ForEach(catalogue.seasons, id: \.number) { season in
                        Text("Season \(season.number)").tag(Optional(season.number))
                    }
                }
                .accessibilityIdentifier("SeriesProgress.Season")
                if !loading, !unavailable { primaryAction(catalogue) }
                Text("\(season.episodeIDs.filter(isWatched).count) watched").foregroundStyle(.secondary)
            }
            if loading {
                ProgressView("Loading episodes…")
            } else if unavailable || catalogue == nil {
                Text(status ?? String(localized: "Couldn’t load episodes."))
                HStack {
                    Button("Try Again") { refresh += 1 }
                    Button("View Series on Tubi") { open(listing.url) }
                }
            } else if let status {
                Text(status).foregroundStyle(.secondary)
            }
            if let season {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(season.episodeIDs, id: \.self) { id in
                            episodeRow(id)
                                .task(id: catalogueRevision) { await loadEpisode(id) }
                        }
                    }
                }
                .defaultScrollAnchor(.top, for: .initialOffset)
            } else if !knownEntries.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(knownEntries) { entry in Text(entry.displayName) }
                }
                Spacer()
            } else {
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(24)
        .background(DeskTheme.background)
        .task { backFocus = true; backSpeech = true }
        .task(id: refresh) { await loadSeries() }
        .onDisappear { openTask?.cancel() }
        .onChange(of: selectedSeason) { openTask?.cancel() }
    }

    private func isWatched(_ id: String) -> Bool {
        identity(id).flatMap(library.episodeWatched) == true
    }

    private func identity(_ id: String) -> SeriesEpisodeIdentity? {
        let result = episodeResults[id]
        return result.flatMap(SeriesEpisodeIdentity.init)
    }

    private func position(_ id: String) -> PlaybackPosition? {
        guard let episode = identity(id), let entry = playback?.entry(for: episode),
              entry.completion == nil else { return nil }
        return entry
    }

    private func episodeRow(_ id: String) -> some View {
        let result = episodeResults[id]
        let checkpoint = position(id)
        let watched = isWatched(id)
        let episode = identity(id)
        let rowName: String
        if case .verified(let page, let details) = result {
            rowName = details.episode?.displayName(for: details.name ?? page.defaultName) ?? page.defaultName
        } else {
            rowName = knownEntries.first { $0.id == "tv-shows/\(id)" }?.displayName
                ?? (result == nil ? String(localized: "Checking episode…") : String(localized: "Episode details unavailable"))
        }
        let watchText = watched ? String(localized: "Watched") : String(localized: "Unwatched")
        let checkpointText = checkpoint.map {
            String(localized: "Saved at \(PlaybackPosition.timecode($0.seconds, locale: .current))")
        }
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(rowName).fontWeight(.semibold)
                if episode != nil {
                    Text(([watchText] + (checkpointText.map { [$0] } ?? [])).joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if let episode, !unavailable {
                Button(checkpoint != nil ? String(localized: "Resume on Tubi")
                       : watched ? String(localized: "Rewatch on Tubi") : String(localized: "Open on Tubi")) {
                    openEpisode(id)
                }
                .accessibilityIdentifier("SeriesProgress.Open.\(id)")
                .accessibilityHint(Text(rowName))
                .disabled(opening)
                Button(watched ? String(localized: "Mark Unwatched") : String(localized: "Mark Watched")) {
                    changeWatched(!watched, episode: episode, name: rowName)
                }
                .accessibilityIdentifier("SeriesProgress.Watched.\(id)")
                .accessibilityHint(Text(rowName))
            }
        }
        .padding(12)
        .background(DeskTheme.surface, in: .rect(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("SeriesProgress.Episode.\(id)")
    }

    @ViewBuilder
    private func primaryAction(_ catalogue: TubiSeriesCatalogue) -> some View {
        if let next = suggestedEpisode(catalogue), isEligibleNext(next.episodeID) {
            Button(position(next.episodeID) == nil ? String(localized: "Open Next Episode") : String(localized: "Resume on Tubi")) {
                openEpisode(next.episodeID, requireNext: true)
            }
                .disabled(opening)
        } else if let id = catalogue.checkpointCandidates(in: playback?.entries ?? [])
            .compactMap({ $0.id.split(separator: "/").last.map(String.init) })
            .first(where: { position($0) != nil }) {
            Button("Resume on Tubi") { openEpisode(id) }.disabled(opening)
        } else {
            Button("View Series on Tubi") { open(listing.url) }
        }
    }

    private func suggestedEpisode(_ catalogue: TubiSeriesCatalogue) -> TubiSeriesCatalogue.Successor? {
        guard let anchor = catalogue.checkpointCandidates(in: playback?.entries ?? []).first,
              anchor.completion == .finished,
              let page = TubiSite.titlePage(for: anchor.url) else { return nil }
        let id = String(page.id.split(separator: "/").last ?? "")
        guard let episode = identity(id), episode.matchesCheckpoint(anchor), isWatched(id) else { return nil }
        return catalogue.successor(after: page)
    }

    private func isEligibleNext(_ id: String) -> Bool {
        guard let episode = identity(id) else { return false }
        if let entry = playback?.entry(for: episode) { return entry.completion == nil }
        return !isWatched(id)
    }

    private func loadSeries() async {
        let revision = refresh
        loading = true
        status = nil
        openTask?.cancel()
        let result = await lookup.seriesProgress(for: listing)
        guard !Task.isCancelled, revision == refresh else { return }
        episodeResults.removeAll()
        loading = false
        switch result {
        case .available(let value):
            catalogue = value
            unavailable = false
            catalogueRevision += 1
            let candidates = value.checkpointCandidates(in: playback?.entries ?? [])
            var preferredSeason: Int?
            if let anchor = candidates.first, let id = anchor.id.split(separator: "/").last.map(String.init) {
                await loadEpisode(id)
                guard !Task.isCancelled, revision == refresh else { return }
                if identity(id) != nil {
                    preferredSeason = value.seasons.first { $0.episodeIDs.contains(id) }?.number
                }
                if let next = suggestedEpisode(value) {
                    await loadEpisode(next.episodeID)
                    guard !Task.isCancelled, revision == refresh else { return }
                    if isEligibleNext(next.episodeID) {
                        if !value.seasons.contains(where: { $0.number == selectedSeason }) { selectedSeason = next.season }
                        return
                    }
                }
            }
            for entry in candidates where entry.completion == nil {
                guard let id = entry.id.split(separator: "/").last.map(String.init) else { continue }
                await loadEpisode(id)
                guard !Task.isCancelled, revision == refresh else { return }
                if position(id) != nil {
                    preferredSeason = value.seasons.first { $0.episodeIDs.contains(id) }?.number
                    break
                }
            }
            if !value.seasons.contains(where: { $0.number == selectedSeason }) {
                selectedSeason = preferredSeason ?? value.seasons.first?.number
            }
        case .unavailable:
            unavailable = true
            status = String(localized: "Series unavailable on Tubi.")
        case .unverified:
            unavailable = true
            status = String(localized: "Couldn’t load episodes.")
        }
        if let status { AccessibilityNotification.Announcement(status).post() }
    }

    private func loadEpisode(_ id: String) async {
        guard !loading, !unavailable, let catalogue, episodeResults[id] == nil else { return }
        let revision = refresh
        let result = await lookup.verifyListedEpisode(id: id, in: catalogue)
        guard !Task.isCancelled, revision == refresh else { return }
        episodeResults[id] = result
        if let identity = SeriesEpisodeIdentity(result),
           let entry = playback?.entry(for: identity), entry.completion != nil {
            do { try library.adoptEpisodeCompletion(entry, for: identity) } catch { reportError(error) }
        }
    }

    private func openEpisode(_ id: String, requireNext: Bool = false) {
        guard !opening else { return }
        opening = true
        status = nil
        openTask = Task {
            defer { opening = false }
            if requireNext {
                guard let catalogue, suggestedEpisode(catalogue)?.episodeID == id,
                      let episode = identity(id),
                      let anchor = catalogue.checkpointCandidates(in: playback?.entries ?? []).first,
                      let anchorID = anchor.id.split(separator: "/").last.map(String.init),
                      let page = episodeResults[anchorID]?.page,
                      let next = await lookup.nextSeriesProgressEpisode(after: page, in: listing),
                      !Task.isCancelled, next.id == episode.episodeID,
                      catalogue.checkpointCandidates(in: playback?.entries ?? []).first == anchor,
                      suggestedEpisode(catalogue)?.episodeID == id, isEligibleNext(id) else {
                    if !Task.isCancelled { announce(String(localized: "The next episode could not be verified. Your progress is saved.")) }
                    return
                }
                openVerified(next, episode: episode)
                return
            }
            let result = await lookup.verifySeriesEpisode(id: id, in: listing)
            guard !Task.isCancelled else { return }
            guard let page = result.page, let episode = SeriesEpisodeIdentity(result) else {
                announce(String(localized: "Episode unavailable. Your progress is saved."))
                return
            }
            openVerified(page, episode: episode)
        }
    }

    private func openVerified(_ page: TubiSite.TitlePage, episode: SeriesEpisodeIdentity) {
        if let checkpoint = playback?.entry(for: episode), checkpoint.completion == nil {
            resume(PlaybackPosition(url: page.url, name: checkpoint.name, releaseYear: checkpoint.releaseYear,
                                    seconds: checkpoint.seconds, duration: checkpoint.duration, episode: checkpoint.episode))
        } else {
            open(page.url)
        }
    }

    private func changeWatched(_ watched: Bool, episode: SeriesEpisodeIdentity, name: String) {
        do {
            try library.setEpisodeWatched(watched, for: episode)
            announce(watched ? String(localized: "Marked \(name) watched.") : String(localized: "Marked \(name) unwatched."))
        } catch { reportError(error) }
    }

    private func announce(_ message: String) {
        status = message
        AccessibilityNotification.Announcement(message).post()
    }
}
