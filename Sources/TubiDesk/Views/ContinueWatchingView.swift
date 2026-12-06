import SwiftUI

struct ContinueWatchingView: View {
    let films: [FilmPlaybackPosition]
    let resume: (FilmPlaybackPosition) -> Void
    let remove: (FilmPlaybackPosition) -> Void
    let browse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Continue Watching")
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 30)
                .padding(.vertical, 24)

            if films.isEmpty {
                ContentUnavailableView {
                    Label("No Films in Progress", systemImage: "play.circle")
                } description: {
                    Text("Films appear here when Tubi Desk can verify their playback progress.")
                } actions: {
                    Button("Browse Tubi", action: browse)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(films, content: row)
                    }
                    .padding(.horizontal, 30)
                    .padding(.bottom, 24)
                }
            }
        }
    }

    private func row(_ film: FilmPlaybackPosition) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(film.displayName)
                    .font(.headline)
                Text("\(timecode(film.seconds)) of \(timecode(film.duration))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ProgressView(value: Double(film.seconds), total: Double(film.duration))
                    .frame(maxWidth: 220)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                resume(film)
            } label: {
                Label("Resume on Tubi", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityLabel("Resume \(film.displayName) on Tubi")

            Button {
                remove(film)
            } label: {
                Label("Remove from Continue Watching", systemImage: "xmark")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.bordered)
            .help("Remove from Continue Watching")
        }
        .padding(13)
        .background(DeskTheme.surface, in: .rect(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(DeskTheme.border))
    }

    private func timecode(_ seconds: Int) -> String {
        let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(seconds).formatted(.time(pattern: pattern))
    }
}
