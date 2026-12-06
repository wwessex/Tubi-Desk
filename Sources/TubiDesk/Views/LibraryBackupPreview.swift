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

struct LibraryBackupPreview: View {
    let filename: String
    let merge: (LibraryBackup.MergePlan) throws -> LibraryBackup.MergeResult

    @Environment(\.dismiss) private var dismiss
    @State private var plan: LibraryBackup.MergePlan
    @State private var errorMessage: String?
    @State private var didMerge = false

    init(
        filename: String,
        plan: LibraryBackup.MergePlan,
        merge: @escaping (LibraryBackup.MergePlan) throws -> LibraryBackup.MergeResult
    ) {
        self.filename = filename
        self.merge = merge
        _plan = State(initialValue: plan)
    }

    private var summary: LibraryBackup.MergePlan.Summary { plan.summary }

    var body: some View {
        let title: LocalizedStringKey = didMerge ? "Library Backup Merged" : "Review Library Backup"
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            Text(filename)
                .foregroundStyle(.secondary)
                .lineLimit(2)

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

            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                if didMerge || !summary.hasChanges {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Merge Library", action: confirm)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 480)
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
            case .previewChanged(let latest):
                plan = latest
                errorMessage = String(localized: "Your library changed. Review the updated preview.")
            case .noChanges:
                dismiss()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
