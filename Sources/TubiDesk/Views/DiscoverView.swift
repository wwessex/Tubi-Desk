import SwiftUI

struct DiscoverView: View {
    let directory: TubiCategoryDirectory
    let open: (URL) -> Void
    let openLink: () -> Void
    @State private var categoryFilter = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                HStack(alignment: .bottom, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Discover")
                            .font(.largeTitle.weight(.bold))
                            .accessibilityAddTraits(.isHeader)
                        Text("Browse free films and TV on Tubi.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        Button("Films") { open(TubiSite.movies) }
                        Button("TV Shows") { open(TubiSite.series) }
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                }

                hero

                VStack(alignment: .leading, spacing: 13) {
                    Text("Browse by genre")
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) {
                            genreButtons
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 152), spacing: 14)], spacing: 14) {
                            genreButtons
                        }
                    }
                }

                allCategories
            }
            .frame(maxWidth: 1240)
            .padding(.horizontal, 30)
            .padding(.top, 24)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(DeskTheme.background)
        .task { await directory.load() }
    }

    private var allCategories: some View {
        let filter = categoryFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        let sections = directory.sections.compactMap { section -> TubiCategorySection? in
            if filter.isEmpty || section.title.localizedStandardContains(filter) { return section }
            let items = section.items.filter { $0.title.localizedStandardContains(filter) }
            return items.isEmpty ? nil : TubiCategorySection(title: section.title, items: items)
        }
        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("All Categories")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("All Categories on Tubi") { open(TubiSite.categories) }
            }
            if !directory.sections.isEmpty {
                TextField("Filter Categories", text: $categoryFilter)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Filter Categories")
                    .frame(maxWidth: 320)
                if sections.isEmpty {
                    ContentUnavailableView.search(text: filter)
                } else {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(section.title).font(.headline).accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), alignment: .leading)], alignment: .leading) {
                                ForEach(section.items) { item in
                                    Button { open(item.url) } label: {
                                        Text(item.title).frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                }
            } else if directory.isLoading {
                ProgressView("Loading Tubi categories…")
            } else if directory.loadFailed {
                Text("Tubi’s category list couldn’t load.").foregroundStyle(.secondary)
                Button("Try Again") { Task { await directory.load(force: true) } }
            }
        }
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            DeskTheme.surface
            ArtworkImage(artwork: .cinema)
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.78), location: 0),
                    .init(color: .black.opacity(0.63), location: 0.43),
                    .init(color: .clear, location: 0.89),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            LinearGradient(colors: [.clear, .black.opacity(0.38)], startPoint: .center, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 20) {
                Text("Find your next\nfilm night.")
                    .font(.system(size: 47, weight: .semibold))
                    .tracking(-1.75)
                    .foregroundStyle(.white)
                    .lineSpacing(-1)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                HStack(spacing: 10) {
                    Button {
                        open(TubiSite.home)
                    } label: {
                        Label("Browse Tubi", systemImage: "play.fill")
                            .font(.system(.body, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DeskTheme.actionFill)

                    if #available(macOS 26, *) {
                        linkButton
                            .buttonStyle(.glass)
                            .tint(DeskTheme.actionFill)
                    } else {
                        linkButton.buttonStyle(.bordered)
                    }
                }
                .controlSize(.large)
            }
            .padding(29)
        }
        .frame(height: 310)
        .clipShape(.rect(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(DeskTheme.border)
                .allowsHitTesting(false)
        }
    }

    private var linkButton: some View {
        Button(action: openLink) {
            Label("Open Link", systemImage: "link")
                .font(.system(.body, weight: .medium))
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
        }
        .help("Open a link from the Tubi website")
    }

    private var genreButtons: some View {
        ForEach(GenreTile.all) { genre in
            GenreButton(genre: genre) { open(TubiSite.collection(genre.category)) }
        }
    }
}

private struct GenreTile: Identifiable {
    let title: LocalizedStringKey
    let artwork: Artwork
    let category: TubiSite.Category

    var id: String { category.rawValue }

    @MainActor static let all = [
        Self(title: "Horror", artwork: .horror, category: .horror),
        Self(title: "Thrillers", artwork: .thriller, category: .thrillers),
        Self(title: "Sci-fi Thrillers", artwork: .scienceFiction, category: .sciFiThrillers),
        Self(title: "Cult Classics", artwork: .cultClassics, category: .cultClassics),
    ]
}

private struct GenreButton: View {
    let genre: GenreTile
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                DeskTheme.surface
                ArtworkImage(artwork: genre.artwork)
                LinearGradient(colors: [.clear, .black.opacity(0.87)], startPoint: .center, endPoint: .bottom)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(genre.title)
                        .font(.system(.headline, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.white)
                .padding(13)
            }
            .frame(minWidth: 144, maxWidth: .infinity)
            .frame(height: 118)
            .clipShape(.rect(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .strokeBorder(isHovered ? DeskTheme.accent : DeskTheme.border)
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityHint("Browse this genre on Tubi")
    }
}
