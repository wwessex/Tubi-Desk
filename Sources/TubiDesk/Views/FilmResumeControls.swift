import SwiftUI

struct FilmResumeControls: View {
    let film: FilmPlaybackPosition
    let title: String
    let resume: (FilmPlaybackPosition) -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                remainingTime
                resumeButton
            }
            VStack(alignment: .leading, spacing: 4) {
                remainingTime
                resumeButton
            }
        }
    }

    private var remainingTime: some View {
        Text("\(FilmPlaybackPosition.timecode(film.remainingSeconds, locale: locale)) remaining")
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }

    private var resumeButton: some View {
        Button {
            resume(film)
        } label: {
            Label("Resume on Tubi", systemImage: "play.fill")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel("Resume \(title) on Tubi")
    }
}
