import SwiftUI

struct TitleRatingLinks: View {
    let ratings: FilmRatings
    let lookup: FilmRatings.Lookup
    @State private var result: (lookup: FilmRatings.Lookup, scores: FilmRatings.Scores)?

    var body: some View {
        TitleRatingBadges(scores: result?.lookup == lookup ? result?.scores : nil)
            .task(id: lookup) {
                let scores = await ratings.scores(for: lookup)
                if !Task.isCancelled { result = (lookup, scores) }
            }
    }
}

struct TitleRatingBadges: View {
    let scores: FilmRatings.Scores?

    var body: some View {
        HStack(spacing: 7) {
            if let score = scores?.imdb, let id = scores?.imdbID {
                rating("IMDb", value: score, link: URL(string: "https://www.imdb.com/title/\(id)/")!)
            }
            if let score = scores?.tmdb {
                rating("TMDB", value: score.value, link: score.url)
            }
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
