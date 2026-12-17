import SwiftUI

struct ContinueWatchingView: View {
    fileprivate enum FocusTarget: Hashable {
        case primary(String), actions(String), episode(String), remove(String), undo, browse
    }

    let store: ContinueWatchingStore
    let resume: (PlaybackPosition) -> Void
    let resolve: (PlaybackPosition) async -> TubiSite.TitlePage?
    let openNext: (ContinueWatchingRow, TubiSite.TitlePage) -> Void
    let openSeries: (URL) -> Void
    let browse: () -> Void
    let cancelNextEpisode: () -> Void
    let reportError: (Error) -> Void

    @FocusState private var focus: FocusTarget?
    @AccessibilityFocusState private var spokenFocus: FocusTarget?
    @State private var focusRequest: FocusTarget?
    @State private var announcement: String?
    @State private var speech: Speech?
    @State private var alternateUndo: UUID?
    @State private var expandedRows: Set<String> = []
    @State private var lookupRevisions: [String: Int] = [:]

    private struct Speech: Identifiable {
        let id = UUID()
        let message: String
    }

    private var rows: [ContinueWatchingRow] { store.rows }

    var body: some View {
        ScrollViewReader { scroll in
            content
                .task(id: focusRequest) {
                    guard let target = focusRequest else { return }
                    switch target {
                    case .primary(let rowID), .actions(let rowID):
                        scroll.scrollTo(rowID)
                    case .episode(let titleID), .remove(let titleID):
                        if let row = rows.first(where: { $0.entries.contains { $0.id == titleID } }) {
                            scroll.scrollTo(row.id)
                        }
                    case .undo, .browse: break
                    }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    focus = target
                    spokenFocus = target
                    focusRequest = nil
                }
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "zZ")) { press in
            guard press.modifiers == .command, let action = store.pendingUndo else { return .ignored }
            undo(action, fromButton: false)
            return .handled
        }
        .task(id: speech?.id) {
            guard let speech else { return }
            // Let the menu close and the new keyboard and accessibility focus settle first.
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            AccessibilityNotification.Announcement(speech.message).post()
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Continue Watching")
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 30)
                .padding(.vertical, 24)

            if let action = store.pendingUndo {
                HStack(spacing: 12) {
                    Text(changeMessage(action))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityHidden(true)
                    Button("Undo") { undo(action, fromButton: true) }
                        .accessibilityLabel("Undo: \(changeMessage(action))")
                        .accessibilityIdentifier("ContinueWatching.Undo")
                        .focused($focus, equals: .undo)
                        .accessibilityFocused($spokenFocus, equals: .undo)
                }
                .padding(12)
                .background(DeskTheme.surface, in: .rect(cornerRadius: 8))
                .padding(.horizontal, 30)
                .padding(.bottom, 12)
            } else if let announcement {
                Text(announcement)
                    .padding(.horizontal, 30)
                    .padding(.bottom, 12)
                    .accessibilityHidden(true)
            }

            if rows.isEmpty {
                ContentUnavailableView {
                    Label("Nothing in Progress", systemImage: "play.circle")
                } description: {
                    Text("Films and episodes appear here when Tubi Desk can verify their playback progress.")
                } actions: {
                    Button("Browse Tubi", action: browse)
                        .focused($focus, equals: .browse)
                        .accessibilityFocused($spokenFocus, equals: .browse)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(rows) { row in
                            SeriesProgressRow(row: row, entries: store.entries, resume: resume,
                                              edit: { kind, position, alternate in
                                                  edit(kind, position, in: row.id, alternate: alternate)
                                              },
                                              resolve: resolve, openNext: openNext, openSeries: openSeries,
                                              lookupRevision: row.anchor.map { lookupRevisions[$0.id, default: 0] } ?? 0,
                                              isExpanded: Binding(get: { expandedRows.contains(row.id) }, set: { expanded in
                                                  if expanded { expandedRows.insert(row.id) }
                                                  else { expandedRows.remove(row.id) }
                                              }), focus: $focus, spokenFocus: $spokenFocus)
                                .id(row.id)
                        }
                    }
                    .padding(.horizontal, 30)
                    .padding(.bottom, 24)
                }
            }
        }
    }

    private func changeMessage(_ action: ContinueWatchingStore.UndoAction) -> String {
        switch action.kind {
        case .removal: String(localized: "Removed \(action.displayName) from Continue Watching.")
        case .episodeFinished: String(localized: "Marked \(action.displayName) finished.")
        case .suggestionDismissed: String(localized: "Dismissed the suggestion after \(action.displayName).")
        }
    }

    private func edit(_ kind: ContinueWatchingStore.UndoAction.Kind, _ position: PlaybackPosition,
                      in rowID: String, alternate: Bool) {
        let previous = store.pendingUndo
        do {
            switch kind {
            case .removal: try store.removeFromContinueWatching(id: position.id)
            case .episodeFinished: try store.markEpisodeFinished(id: position.id)
            case .suggestionDismissed: try store.dismissSuggestion(id: position.id)
            }
            guard let action = store.pendingUndo, action != previous else { return }
            invalidateNavigation(for: action.titleID)
            alternateUndo = alternate ? action.id : nil
            announcement = nil
            if let row = rows.first(where: { $0.id == rowID }) {
                if focus != .primary(rowID) {
                    let hasActions = row.anchor != nil || row.latest.episode != nil
                    focusRequest = hasActions ? .actions(rowID) : .primary(rowID)
                }
                speech = Speech(message: String(localized: "\(changeMessage(action)) Undo available."))
            } else {
                speech = nil
                focusRequest = .undo
            }
        } catch { reportError(error) }
    }

    private func undo(_ action: ContinueWatchingStore.UndoAction, fromButton: Bool) {
        do {
            let restored = try store.undo(action)
            if restored { invalidateNavigation(for: action.titleID) }
            if fromButton || focus == .undo || !isAvailable(focus) {
                let affected = rows.first { $0.entries.contains { $0.id == action.titleID } }
                if restored, alternateUndo == action.id, let affected, expandedRows.contains(affected.id),
                   affected.checkpoints.first?.id != action.titleID {
                    focusRequest = .episode(action.titleID)
                } else {
                    focusRequest = (affected ?? rows.first).map { .primary($0.id) } ?? .browse
                }
            }
            alternateUndo = nil
            let message = restored
                ? String(localized: "Restored Continue Watching for \(action.displayName).")
                : String(localized: "Could not undo. Your current progress was kept.")
            announcement = message
            speech = Speech(message: message)
        } catch { reportError(error) }
    }

    private func isAvailable(_ target: FocusTarget?) -> Bool {
        switch target {
        case .primary(let id): rows.contains { $0.id == id }
        case .actions(let id): rows.contains { $0.id == id && $0.latest.episode != nil }
        case .episode(let id), .remove(let id):
            rows.contains { row in
                (row.latest.id == id && row.latest.episode == nil) ||
                    (expandedRows.contains(row.id) && row.checkpoints.contains { $0.id == id })
            }
        case .browse: rows.isEmpty
        case .undo, nil: false
        }
    }

    private func invalidateNavigation(for titleID: String) {
        cancelNextEpisode()
        lookupRevisions[titleID, default: 0] += 1
    }

}

private struct SeriesProgressRow: View {
    let row: ContinueWatchingRow
    let entries: [PlaybackPosition]
    let resume: (PlaybackPosition) -> Void
    let edit: (ContinueWatchingStore.UndoAction.Kind, PlaybackPosition, Bool) -> Void
    let resolve: (PlaybackPosition) async -> TubiSite.TitlePage?
    let openNext: (ContinueWatchingRow, TubiSite.TitlePage) -> Void
    let openSeries: (URL) -> Void
    let lookupRevision: Int
    @Binding var isExpanded: Bool
    let focus: FocusState<ContinueWatchingView.FocusTarget?>.Binding
    let spokenFocus: AccessibilityFocusState<ContinueWatchingView.FocusTarget?>.Binding

    private struct Lookup: Equatable {
        let anchor: PlaybackPosition?
        let revision: Int
    }

    @Environment(\.locale) private var locale
    @State private var resolved: (Lookup, TubiSite.TitlePage)?

    var body: some View {
        let lookup = Lookup(anchor: row.anchor, revision: lookupRevision)
        let action = row.action(successor: resolved?.0 == lookup ? resolved?.1 : nil, entries: entries)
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
                    .focused(focus, equals: .primary(row.id))
                    .accessibilityFocused(spokenFocus, equals: .primary(row.id))
                }
                if row.anchor != nil || resumePosition?.episode != nil {
                    Menu {
                        if let anchor = row.anchor {
                            Button("Dismiss Suggestion") { edit(.suggestionDismissed, anchor, false) }
                        }
                        if let resumePosition {
                            Button("Mark Episode Finished") { edit(.episodeFinished, resumePosition, false) }
                            Button("Remove from Continue Watching") { edit(.removal, resumePosition, false) }
                        }
                    } label: {
                        Label("Continue Watching Actions", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                    }
                    .accessibilityIdentifier("ContinueWatching.Actions.\(row.id)")
                    .focused(focus, equals: .actions(row.id))
                    .accessibilityFocused(spokenFocus, equals: .actions(row.id))
                    .fixedSize()
                } else if let resumePosition {
                    clearButton(resumePosition)
                }
            }
            if !others.isEmpty {
                DisclosureGroup("Other episodes in progress", isExpanded: $isExpanded) {
                    ForEach(others) { position in
                        HStack {
                            Button(position.displayName) { resume(position) }
                                .accessibilityIdentifier("ContinueWatching.Resume.\(position.id)")
                                .focused(focus, equals: .episode(position.id))
                                .accessibilityFocused(spokenFocus, equals: .episode(position.id))
                            Spacer()
                            progress(position)
                            clearButton(position, alternate: true)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .padding(13)
        .background(DeskTheme.surface, in: .rect(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(DeskTheme.border))
        .task(id: lookup) {
            resolved = nil
            guard let anchor = row.anchor, let target = await resolve(anchor), !Task.isCancelled else { return }
            resolved = (lookup, target)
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

    private func clearButton(_ position: PlaybackPosition, alternate: Bool = false) -> some View {
        Button { edit(.removal, position, alternate) } label: {
            Label("Remove from Continue Watching", systemImage: "xmark").labelStyle(.iconOnly)
        }
        .buttonStyle(.bordered)
        .help("Remove from Continue Watching")
        .accessibilityIdentifier("ContinueWatching.Remove.\(position.id)")
        .focused(focus, equals: .remove(position.id))
        .accessibilityFocused(spokenFocus, equals: .remove(position.id))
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
