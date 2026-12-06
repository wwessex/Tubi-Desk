import SwiftUI

struct ViewingDiaryView: View {
    let library: LibraryStore
    let open: (URL) -> Void
    let showWatchlist: () -> Void
    let reportError: (any Error) -> Void

    @Environment(\.calendar) private var calendar
    @State private var editing: ViewingDiaryRecord?

    private let entryDateFormat = Date.FormatStyle().day().month(.abbreviated).hour().minute()

    var body: some View {
        let months = library.diaryMonths(in: calendar)
        VStack(alignment: .leading, spacing: 0) {
            Text("Viewing Diary")
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 30)
                .padding(.vertical, 24)

            if let removed = library.lastRemovedViewing {
                HStack(spacing: 12) {
                    Text("Removed “\(removed.displayName)” from Viewing Diary.")
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Undo") {
                        perform { try library.undoViewingRemoval() }
                    }
                    .accessibilityLabel("Undo Remove Diary Entry")
                }
                .padding(12)
                .background(DeskTheme.surface, in: .rect(cornerRadius: 8))
                .padding(.horizontal, 30)
                .padding(.bottom, 12)
            }

            if months.isEmpty {
                ContentUnavailableView {
                    Label("No Diary Entries Yet", systemImage: "calendar")
                } description: {
                    Text("Mark a title as watched or log a rewatch to record it here.")
                } actions: {
                    Button("Go to Watchlist", action: showWatchlist)
                        .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(months, id: \.month) { section in
                            Section {
                                ForEach(section.entries) { entry in
                                    diaryRow(entry)
                                }
                            } header: {
                                Text(section.month, format: .dateTime.month(.wide).year())
                                    .font(.headline)
                                    .accessibilityAddTraits(.isHeader)
                                    .padding(.top, 8)
                            }
                        }
                    }
                    .padding(.horizontal, 30)
                    .padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DeskTheme.background)
        .sheet(item: $editing) { record in
            ViewingDateEditor(record: record) { date in
                try library.updateViewingDate(date, for: record.id)
            }
        }
    }

    private func diaryRow(_ entry: ViewingDiaryEntry) -> some View {
        HStack(spacing: 10) {
            Button {
                open(entry.url)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(entry.displayName)
                        .font(.callout.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(entry.watchedOn, format: entryDateFormat)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Open on Tubi")
            .help("Open on Tubi")

            Menu {
                Button("Edit Date and Time…") { editing = entry.record }
                Button("Remove Entry", role: .destructive) {
                    perform { try library.removeViewing(id: entry.id) }
                }
            } label: {
                Label("Diary Entry Actions", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Actions for \(entry.displayName)")
            .accessibilityValue(Text(entry.watchedOn, format: entryDateFormat))
            .help("Diary Entry Actions")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(DeskTheme.surface, in: .rect(cornerRadius: 8))
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { reportError(error) }
    }
}

private struct ViewingDateEditor: View {
    let record: ViewingDiaryRecord
    let save: (Date) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var errorMessage: String?

    init(record: ViewingDiaryRecord, save: @escaping (Date) throws -> Void) {
        self.record = record
        self.save = save
        _date = State(initialValue: record.watchedOn)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit Viewing Date and Time")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(record.displayName)
                .foregroundStyle(.secondary)
            DatePicker("Watched on", selection: $date, displayedComponents: [.date, .hourAndMinute])
                .onChange(of: date) { errorMessage = nil }

            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(date == record.watchedOn)
            }
        }
        .padding(24)
        .frame(width: 415)
    }

    private func submit() {
        do {
            try save(date)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
