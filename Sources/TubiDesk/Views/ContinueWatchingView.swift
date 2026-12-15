import SwiftUI

struct ContinueWatchingView: View {
    let rows: [ContinueWatchingRow]
    let entries: [PlaybackPosition]
    let resume: (PlaybackPosition) -> Void
    let remove: (PlaybackPosition) -> Void
    let finish: (PlaybackPosition) -> Void
    let dismiss: (PlaybackPosition) -> Void
    let resolve: (PlaybackPosition) async -> TubiSite.TitlePage?
    let openNext: (ContinueWatchingRow, TubiSite.TitlePage) -> Void
    let openSeries: (URL) -> Void
    let browse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Continue Watching")
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 30)
                .padding(.vertical, 24)

            if rows.isEmpty {
                ContentUnavailableView {
                    Label("Nothing in Progress", systemImage: "play.circle")
                } description: {
                    Text("Films and episodes appear here when Tubi Desk can verify their playback progress.")
                } actions: {
                    Button("Browse Tubi", action: browse)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(rows) { row in
                            SeriesProgressRow(row: row, entries: entries,
                                              resume: resume, remove: remove, finish: finish, dismiss: dismiss, resolve: resolve,
                                              openNext: openNext, openSeries: openSeries)
                        }
                    }
                    .padding(.horizontal, 30)
                    .padding(.bottom, 24)
                }
            }
        }
    }

}

private struct SeriesProgressRow: View {
    let row: ContinueWatchingRow
    let entries: [PlaybackPosition]
    let resume: (PlaybackPosition) -> Void
    let remove: (PlaybackPosition) -> Void
    let finish: (PlaybackPosition) -> Void
    let dismiss: (PlaybackPosition) -> Void
    let resolve: (PlaybackPosition) async -> TubiSite.TitlePage?
    let openNext: (ContinueWatchingRow, TubiSite.TitlePage) -> Void
    let openSeries: (URL) -> Void

    @Environment(\.locale) private var locale
    @State private var resolved: (PlaybackPosition, TubiSite.TitlePage)?

    var body: some View {
        let action = row.action(successor: resolved?.0 == row.anchor ? resolved?.1 : nil, entries: entries)
        let resumePosition: PlaybackPosition? = if case .resume(let position) = action { position } else { nil }
        let others = row.checkpoints.filter { $0.id != resumePosition?.id }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.title).font(.headline)
                    if let position = resumePosition {
                        if position.displayName != row.title { Text(position.displayName) }
                        progress(position)
                    } else if case .next(let target) = action {
                        Text(target.defaultName)
                    } else if let anchor = row.anchor, anchor.displayName != row.title {
                        Text(anchor.displayName)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Keep the focused button alive when the catalogue changes its action.
                if let action {
                    Button { perform(action) } label: {
                        if case .series = action {
                            Text(actionTitle(action))
                        } else {
                            Label(actionTitle(action), systemImage: "play.fill")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel(actionLabel(action))
                    .accessibilityHint(actionHint(action))
                    .accessibilityIdentifier("ContinueWatching.Primary.\(row.id)")
                }
                if row.anchor != nil || resumePosition?.episode != nil {
                    Menu {
                        if let anchor = row.anchor {
                            Button("Dismiss Suggestion") { dismiss(anchor) }
                        }
                        if let resumePosition {
                            Button("Mark Episode Finished") { finish(resumePosition) }
                            Button("Remove from Continue Watching") { remove(resumePosition) }
                        }
                    } label: {
                        Label("Continue Watching Actions", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                    }
                    .accessibilityIdentifier("ContinueWatching.Actions.\(row.id)")
                    .fixedSize()
                } else if let resumePosition {
                    clearButton(resumePosition)
                }
            }
            if !others.isEmpty {
                DisclosureGroup("Other episodes in progress") {
                    ForEach(others) { position in
                        HStack {
                            Button(position.displayName) { resume(position) }
                                .accessibilityIdentifier("ContinueWatching.Resume.\(position.id)")
                            Spacer()
                            progress(position)
                            clearButton(position)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .padding(13)
        .background(DeskTheme.surface, in: .rect(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(DeskTheme.border))
        .task(id: row.anchor) {
            resolved = nil
            guard let anchor = row.anchor, let target = await resolve(anchor), !Task.isCancelled else { return }
            resolved = (anchor, target)
        }
    }

    private func perform(_ action: ContinueWatchingRow.Action) {
        switch action {
        case .resume(let position): resume(position)
        case .next(let target): openNext(row, target)
        case .series(let url): openSeries(url)
        }
    }

    private func actionTitle(_ action: ContinueWatchingRow.Action) -> LocalizedStringKey {
        switch action {
        case .resume: "Resume on Tubi"
        case .next: "Open Next Episode"
        case .series: "View Series"
        }
    }

    private func actionLabel(_ action: ContinueWatchingRow.Action) -> Text {
        if case .resume(let position) = action { return Text("Resume \(position.displayName) on Tubi") }
        return Text(actionTitle(action))
    }

    private func actionHint(_ action: ContinueWatchingRow.Action) -> Text {
        if case .next(let target) = action { return Text(target.defaultName) }
        return Text("")
    }

    private func clearButton(_ position: PlaybackPosition) -> some View {
        Button { remove(position) } label: {
            Label("Remove from Continue Watching", systemImage: "xmark").labelStyle(.iconOnly)
        }
        .buttonStyle(.bordered)
        .help("Remove from Continue Watching")
    }

    private func progress(_ position: PlaybackPosition) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(timecode(position.seconds)) of \(timecode(position.duration))")
                .font(.caption)
                .foregroundStyle(.secondary)
            ProgressView(value: Double(position.seconds), total: Double(position.duration))
                .frame(maxWidth: 220)
                .accessibilityHidden(true)
        }
    }

    private func timecode(_ seconds: Int) -> String {
        PlaybackPosition.timecode(seconds, locale: locale)
    }
}
