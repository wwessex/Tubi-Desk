import SwiftUI

struct DiscoverView: View {
    let open: (URL) -> Void
    let openLink: () -> Void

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
            }
            .frame(maxWidth: 1240)
            .padding(.horizontal, 30)
            .padding(.top, 24)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(DeskTheme.background)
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
    let title: String
    let artwork: Artwork
    let category: TubiSite.Category

    var id: String { title }

    static let all = [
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
