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
    let merge: (LibraryBackup.MergePlan.Summary) throws -> LibraryBackup.MergePlan.Summary

    @Environment(\.dismiss) private var dismiss
    @State private var summary: LibraryBackup.MergePlan.Summary
    @State private var errorMessage: String?
    @State private var didMerge = false

    init(
        filename: String,
        summary: LibraryBackup.MergePlan.Summary,
        merge: @escaping (LibraryBackup.MergePlan.Summary) throws -> LibraryBackup.MergePlan.Summary
    ) {
        self.filename = filename
        self.merge = merge
        _summary = State(initialValue: summary)
    }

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
            } else if summary.hasChanges {
                changeCounts
                Text("A merge keeps your existing library and adds missing items, details and marks from the backup.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("This backup has no changes to add to your library.")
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
    }

    private func confirm() {
        errorMessage = nil
        do {
            let latest = try merge(summary)
            if latest == summary {
                didMerge = true
            } else {
                summary = latest
                errorMessage = String(localized: "Your library changed. Review the updated preview.")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
