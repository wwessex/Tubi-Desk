import SwiftUI

struct WatchNextView: View {
    let library: LibraryStore
    let continueWatching: ContinueWatchingStore?
    let open: (URL) -> Void
    let resume: (FilmPlaybackPosition) -> Void
    let showWatchlist: () -> Void
    let reportError: (any Error) -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        let titles = library.watchNextTitles
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Watch Next")
                        .font(.largeTitle.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    if !titles.isEmpty {
                        Group {
                            if let seconds = library.watchNextKnownFilmRuntimeSeconds {
                                Text("Known film runtime \(runtimeLabel(seconds))")
                            } else {
                                Text("No known film runtime")
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 12)
                if let next = titles.first {
                    let film = continueWatching?.position(for: next)
                    Button {
                        if let film {
                            resume(film)
                        } else {
                            open(next.url)
                        }
                    } label: {
                        Label("Open Next on Tubi", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint(film == nil ? Text("Open on Tubi") : Text("Resume from the saved position"))
                }
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 24)

            if let completed = library.lastCompletedWatchNextTitle {
                HStack(spacing: 12) {
                    Text("Marked “\(completed.displayNameWithYear)” as watched.")
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Undo") {
                        perform { try library.undoWatchNextCompletion() }
                    }
                    .accessibilityLabel("Undo Mark Watched and Remove")
                }
                .padding(12)
                .background(DeskTheme.surface, in: .rect(cornerRadius: 8))
                .padding(.horizontal, 30)
                .padding(.bottom, 12)
            }

            if titles.isEmpty {
                ContentUnavailableView {
                    Label("Watch Next Is Empty", systemImage: "list.number")
                } description: {
                    Text("Use a saved title’s actions menu to add it to Watch Next.")
                } actions: {
                    Button("Go to Watchlist", action: showWatchlist)
                        .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(titles.enumerated()), id: \.element.id) { index, title in
                            row(title, canMoveUp: index > 0, canMoveDown: index + 1 < titles.count)
                        }
                    }
                    .padding(.horizontal, 30)
                    .padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DeskTheme.background)
    }

    private func row(_ title: SavedTitle, canMoveUp: Bool, canMoveDown: Bool) -> some View {
        let name = title.displayNameWithYear
        let runtime = title.kind == .film
            ? title.runtimeSeconds.map(runtimeLabel) ?? String(localized: "Runtime unknown")
            : nil
        let details = [title.kind?.label, runtime].compactMap { $0 }.joined(separator: " · ")

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Button { open(title.url) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name)
                            .font(.callout.weight(.semibold))
                            .lineLimit(2)
                        if !details.isEmpty {
                            Text(details)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Open on Tubi")
                .help("Open on Tubi")

                if let film = continueWatching?.position(for: title) {
                    FilmResumeControls(film: film, title: name, resume: resume)
                }
            }

            Button("Mark Watched and Remove") {
                perform { try library.markWatchedAndRemoveFromWatchNext(title) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Mark \(name) Watched and Remove from Watch Next")

            HStack(spacing: 4) {
                Button {
                    perform { try library.moveInWatchNext(title, .up) }
                } label: {
                    Image(systemName: "chevron.up").frame(width: 26, height: 26)
                }
                .disabled(!canMoveUp)
                .accessibilityLabel("Move \(name) Up")
                .help("Move Up")

                Button {
                    perform { try library.moveInWatchNext(title, .down) }
                } label: {
                    Image(systemName: "chevron.down").frame(width: 26, height: 26)
                }
                .disabled(!canMoveDown)
                .accessibilityLabel("Move \(name) Down")
                .help("Move Down")

                Button {
                    perform { try library.removeFromWatchNext(title) }
                } label: {
                    Image(systemName: "xmark").frame(width: 26, height: 26)
                }
                .accessibilityLabel("Remove \(name) from Watch Next")
                .help("Remove from Watch Next")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(DeskTheme.surface, in: .rect(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11).strokeBorder(DeskTheme.border)
                .allowsHitTesting(false)
        }
    }

    private func runtimeLabel(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated).locale(locale))
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { reportError(error) }
    }
}
