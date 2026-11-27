import SwiftUI

struct LibraryView: View {
    let destination: DeskWindow.Destination
    let library: LibraryStore
    let ratings: FilmRatings
    let open: (URL) -> Void
    let browse: () -> Void
    let showWatchlist: () -> Void
    let renameCollection: (TitleCollection) -> Void
    let deleteCollection: (TitleCollection) -> Void
    let removeTitle: (SavedTitle) -> Void
    let reportError: (any Error) -> Void

    @State private var filter = ""

    private var collection: TitleCollection? {
        guard case .collection(let id) = destination else { return nil }
        return library.collections.first { $0.id == id }
    }

    private var heading: String {
        if let collection { return collection.name }
        return destination == .favourites ? "Favourites" : "Watchlist"
    }

    private var symbol: String {
        if collection != nil { return "folder" }
        return destination == .favourites ? "heart" : "bookmark"
    }

    private var subtitle: String {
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
        let titles = savedTitles
        let term = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = term.isEmpty ? titles : titles.filter {
            $0.name.localizedStandardContains(term) || rowTitle($0).localizedStandardContains(term)
        }

        VStack(alignment: .leading, spacing: 0) {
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
                if let collection {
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

            if titles.isEmpty {
                emptyLibrary
            } else {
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
                .padding(.horizontal, 30)
                .padding(.bottom, 12)

                if results.isEmpty {
                    ContentUnavailableView.search(text: term)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(results) { title in
                                titleRow(title)
                            }
                        }
                        .padding(.horizontal, 30)
                        .padding(.top, 3)
                        .padding(.bottom, 24)
                    }
                }
            }
        }
        .frame(maxWidth: 1150, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DeskTheme.background)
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

    private var emptyTitle: String {
        if collection != nil { return "This Collection Is Empty" }
        return destination == .favourites ? "No Local Favourites Yet" : "Your Local Watchlist Is Empty"
    }

    private var emptyDescription: String {
        if collection != nil { return "Use a title’s menu in your watchlist to add it to this collection." }
        if destination == .favourites { return "Save a title to Watchlist and select its heart to favourite it on this Mac." }
        return "Open a title on Tubi and select Add to Local Watchlist in the toolbar to save it on this Mac."
    }

    private func titleRow(_ title: SavedTitle) -> some View {
        let isFavourite = title.isFavourite
        let kind = title.kind
        let titleWithYear = rowTitle(title)
        let details = [kind?.label, title.releaseYear.map(String.init)].compactMap { $0 }

        return HStack(spacing: 10) {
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

            if let lookup = ratings.lookup(for: title) {
                FilmRatingLinks(ratings: ratings, lookup: lookup)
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
            .accessibilityLabel(isFavourite ? "Remove \(titleWithYear) from Favourites" : "Add \(titleWithYear) to Favourites")
            .help(isFavourite ? "Remove from Favourites" : "Add to Favourites")

            Menu {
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

    private func rowTitle(_ title: SavedTitle) -> String {
        guard let year = title.releaseYear else { return title.name }
        return "\(title.displayName) (\(year))"
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { reportError(error) }
    }
}

private struct FilmRatingLinks: View {
    let ratings: FilmRatings
    let lookup: FilmRatings.Lookup
    @State private var result: (lookup: FilmRatings.Lookup, scores: FilmRatings.Scores)?

    var body: some View {
        HStack(spacing: 7) {
            if result?.lookup == lookup, let scores = result?.scores {
                if let score = scores.imdb {
                    rating("IMDb", value: score, link: URL(string: "https://www.imdb.com/title/\(lookup.imdbID)/")!)
                }
                if let score = scores.tmdb {
                    rating("TMDB", value: score.value, link: URL(string: "https://www.themoviedb.org/movie/\(score.movieID)")!)
                }
            }
        }
        .task(id: lookup) {
            let scores = await ratings.scores(for: lookup)
            if !Task.isCancelled { result = (lookup, scores) }
        }
    }

    private func rating(_ source: String, value: Double, link: URL) -> some View {
        let number = value.formatted(.number.precision(.fractionLength(1)))
        return Link(destination: link) {
            VStack(alignment: .leading, spacing: 2) {
                Text(source).font(.caption2)
                Text("\(number)/10").font(.caption.weight(.semibold)).monospacedDigit()
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(DeskTheme.accent.opacity(0.10), in: .rect(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(source) rating, \(number) out of 10")
        .help("Open on \(source)")
    }
}

private extension TubiSite.TitlePage.Kind {
    var label: String {
        switch self {
        case .film: "Film"
        case .series: "TV series"
        case .episode: "TV episode"
        }
    }
}
