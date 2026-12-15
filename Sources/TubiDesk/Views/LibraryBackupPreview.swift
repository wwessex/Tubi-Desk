import SwiftUI
import UniformTypeIdentifiers

struct LibraryBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw LibraryBackupError.invalidBackup }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct LibraryBackupOptions: View {
    let progressAvailable: Bool
    let hasProgress: Bool
    let confirm: (Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var includeProgress = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Back Up Library")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Toggle("Include Continue Watching", isOn: $includeProgress)
                .disabled(!hasProgress)
                .accessibilityIdentifier("LibraryBackup.IncludeProgress")
            if !progressAvailable {
                Text("Continue Watching could not be opened.")
            } else if !hasProgress {
                Text("There is no saved Continue Watching progress.")
            } else {
                Text("The backup will include saved titles, playback positions and dismissed suggestions when this option is selected.")
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Continue") { confirm(includeProgress) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}

struct LibraryBackupPreview: View {
    let filename: String
    let progressBackup: LibraryBackup?
    let currentProgress: () -> [PlaybackPosition]?
    let restoreProgress: (ContinueWatchingMergePlan) throws -> ContinueWatchingStore.RestoreResult
    let merge: (LibraryBackup.MergePlan) throws -> LibraryBackup.MergeResult

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Action?
    @AccessibilityFocusState private var spokenFocus: Action?
    @State private var plan: LibraryBackup.MergePlan
    @State private var progressPlan: ContinueWatchingMergePlan?
    @State private var choices: Set<String> = []
    @State private var errorMessage: String?
    @State private var didMerge = false
    @State private var didRestoreProgress = false
    @State private var showsConflicts = false

    private enum Action: Hashable { case merge, progress, close }

    init(
        filename: String,
        plan: LibraryBackup.MergePlan,
        progressBackup: LibraryBackup?,
        progressPlan: ContinueWatchingMergePlan?,
        currentProgress: @escaping () -> [PlaybackPosition]?,
        restoreProgress: @escaping (ContinueWatchingMergePlan) throws -> ContinueWatchingStore.RestoreResult,
        merge: @escaping (LibraryBackup.MergePlan) throws -> LibraryBackup.MergeResult
    ) {
        self.filename = filename
        self.progressBackup = progressBackup
        self.currentProgress = currentProgress
        self.restoreProgress = restoreProgress
        self.merge = merge
        _plan = State(initialValue: plan)
        _progressPlan = State(initialValue: progressPlan)
    }

    private var summary: LibraryBackup.MergePlan.Summary { plan.summary }

    var body: some View {
        let title: LocalizedStringKey = didMerge && progressBackup == nil ? "Library Backup Merged" : "Review Library Backup"
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            Text(filename)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            if progressBackup != nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        libraryPreview
                        Divider()
                        progressPreview
                    }
                    .padding(.trailing, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 335)
            } else {
                libraryPreview
            }

            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                if progressBackup != nil {
                    progressActions
                } else if didMerge || !summary.hasChanges {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Merge Library", action: confirm).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: progressBackup == nil ? 480 : 610)
    }

    @ViewBuilder private var libraryPreview: some View {
        if didMerge {
            Text("The backup has been merged into your library.")
        } else {
            changeCounts
            watchNextPreview
            if summary.hasChanges {
                Text("A merge keeps your existing library and adds missing items, details and marks from the backup.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("This backup has no changes to add to your library.")
            }
        }
    }

    private var canRestoreProgress: Bool {
        !didRestoreProgress && (progressPlan?.hasChanges == true || !choices.isEmpty)
    }

    @ViewBuilder private var progressActions: some View {
        Button(didMerge || didRestoreProgress || (!summary.hasChanges && !canRestoreProgress) ? "Done" : "Cancel") {
            dismiss()
        }
        .keyboardShortcut(.cancelAction)
        .focused($focus, equals: .close)
        .accessibilityFocused($spokenFocus, equals: .close)
        if summary.hasChanges && !didMerge {
            Button("Merge Library", action: confirm)
                .focused($focus, equals: .merge)
                .accessibilityFocused($spokenFocus, equals: .merge)
        }
        if progressPlan?.hasChanges == true || progressPlan?.entries.contains(where: \.canUseBackupPosition) == true {
            Button("Restore Continue Watching", action: confirmProgress)
                .disabled(!canRestoreProgress)
                .focused($focus, equals: .progress)
                .accessibilityFocused($spokenFocus, equals: .progress)
                .accessibilityIdentifier("LibraryBackup.RestoreProgress")
        }
    }

    @ViewBuilder private var progressPreview: some View {
        Text("Continue Watching")
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
        if didRestoreProgress {
            Text("Continue Watching restored.")
        } else if let progressPlan {
            let added = progressPlan.entries.filter { $0.outcome == .added }.map(\.backup)
            let films = added.filter { $0.completion == nil && $0.episode == nil }.count
            let episodes = added.filter { $0.completion == nil && $0.episode != nil }.count
            let finished = added.filter { $0.completion == .finished }.count
            let dismissals = added.filter { $0.completion == .dismissed }.count
                + progressPlan.entries.filter { $0.outcome == .appliedDismissal }.count
            let existing = progressPlan.entries.filter { $0.outcome == .alreadyPresent }.count
            let conflicts = progressPlan.entries.filter { $0.outcome == .keptLocal }
            Text("\(films) film positions to add. \(episodes) episode positions to add.")
            Text("\(finished) finished episodes to add. \(dismissals) dismissals to apply.")
            Text("\(existing) already present. \(conflicts.count - choices.count) conflicts kept. \(choices.count) backup positions chosen.")
            if !conflicts.isEmpty {
                DisclosureGroup("Review checkpoint conflicts", isExpanded: $showsConflicts) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(conflicts, id: \.backup.id) { entry in
                            conflictRow(entry)
                        }
                    }
                    .padding(.top, 8)
                }
            }
        } else {
            Text("Continue Watching could not be opened.")
        }
    }

    @ViewBuilder private func conflictRow(_ entry: ContinueWatchingMergePlan.Entry) -> some View {
        let id = entry.backup.id
        if let local = entry.local {
            VStack(alignment: .leading, spacing: 4) {
                Text(local.displayName).font(.subheadline.weight(.semibold))
                Text("On this device · \(description(local))")
                Text("In the backup · \(description(entry.backup))")
                if entry.canUseBackupPosition {
                    Picker("Position for \(local.displayName)", selection: Binding(
                        get: { choices.contains(id) },
                        set: { selected in
                            if selected { choices.insert(id) }
                            else { choices.remove(id) }
                        }
                    )) {
                        Text("Keep This Device’s Position (\(description(local)))").tag(false)
                        Text("Use Backup Position (\(description(entry.backup)))").tag(true)
                    }
                    .pickerStyle(.menu)
                    .accessibilityLabel(Text("Position for \(local.displayName)"))
                    .accessibilityIdentifier("LibraryBackup.Position.\(id)")
                }
            }
        }
    }

    private func description(_ position: PlaybackPosition) -> String {
        switch position.completion {
        case .finished: String(localized: "Finished")
        case .dismissed: String(localized: "Suggestion dismissed")
        case nil:
            String(localized: "\(PlaybackPosition.timecode(position.seconds, locale: .current)) of \(PlaybackPosition.timecode(position.duration, locale: .current))")
        }
    }

    private var changeCounts: some View {
        Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 8) {
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Text("To Add")
                Text("To Update")
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)

            countsRow("Watchlist", counts: summary.titles)
            countsRow("Collections", counts: summary.collections)
            countsRow("Saved Views", counts: summary.savedViews)
            countsRow("Watch Next", counts: summary.watchNext)
            countsRow("Viewing Diary", counts: summary.viewingDiary)
        }
    }

    private func countsRow(_ title: LocalizedStringKey, counts: LibraryBackup.MergePlan.Counts) -> some View {
        GridRow {
            Text(title)
            Text(counts.added, format: .number).monospacedDigit()
                .accessibilityLabel(Text("\(counts.added) to add"))
            Text(counts.updated, format: .number).monospacedDigit()
                .accessibilityLabel(Text("\(counts.updated) to update"))
        }
        .accessibilityElement(children: .combine)
    }

    private var watchNextPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Watch Next")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let queue = plan.watchNext {
                HStack(alignment: .top, spacing: 16) {
                    queueCount("Current queue", count: queue.currentCount)
                    queueCount("After merging", count: queue.projectedTitleIDs.count)
                    queueCount("Already queued", count: queue.alreadyQueued)
                }
                if queue.appended.isEmpty {
                    Text("Your Watch Next queue stays in its current order.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Titles to append")
                        .font(.subheadline.weight(.medium))
                        .accessibilityAddTraits(.isHeader)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(queue.appended) { entry in
                                Text(entry.displayName)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 64, maxHeight: 112)
                    Text("Your existing Watch Next order stays in place. Missing titles are appended in backup order.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("This backup uses an older format. Your current Watch Next queue stays in place.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func queueCount(_ title: LocalizedStringKey, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(count, format: .number)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func confirm() {
        errorMessage = nil
        do {
            switch try merge(plan) {
            case .applied:
                didMerge = true
                if progressBackup != nil {
                    announce(String(localized: "Library backup merged."), next: canRestoreProgress ? .progress : .close)
                }
            case .previewChanged(let latest):
                plan = latest
                errorMessage = String(localized: "Your library changed. Review the updated preview.")
            case .noChanges:
                if progressBackup == nil { dismiss() }
                else {
                    didMerge = true
                    announce(String(localized: "There are no library changes to merge."), next: canRestoreProgress ? .progress : .close)
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func confirmProgress() {
        guard let progressBackup, let progressPlan else { return }
        errorMessage = nil
        do {
            let selected = try progressBackup.planContinueWatching(into: progressPlan.baseline, useBackupPositions: choices)
            switch try restoreProgress(selected) {
            case .applied, .noChanges:
                didRestoreProgress = true
                announce(String(localized: "Continue Watching restored."), next: summary.hasChanges && !didMerge ? .merge : .close)
            case .previewChanged:
                guard let current = currentProgress() else { return }
                let latest = try progressBackup.planContinueWatching(into: current)
                let previouslySelected = progressPlan.entries.filter { choices.contains($0.backup.id) }
                let reviewed = Dictionary(uniqueKeysWithValues: previouslySelected.map { ($0.backup.id, $0) })
                choices = Set(latest.entries.filter { $0.canUseBackupPosition && reviewed[$0.backup.id] == $0 }.map(\.backup.id))
                self.progressPlan = latest
                let message = String(localized: "Your Continue Watching progress changed. Review the updated preview.")
                errorMessage = message
                AccessibilityNotification.Announcement(message).post()
            }
        } catch {
            errorMessage = error.localizedDescription
            AccessibilityNotification.Announcement(error.localizedDescription).post()
        }
    }

    private func announce(_ message: String, next: Action) {
        focus = next
        spokenFocus = next
        AccessibilityNotification.Announcement(message).post()
    }
}
