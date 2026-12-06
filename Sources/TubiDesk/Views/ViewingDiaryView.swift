import SwiftUI

struct ViewingDiaryView: View {
    let library: LibraryStore
    let open: (URL) -> Void
    let showWatchlist: () -> Void

    @Environment(\.calendar) private var calendar

    var body: some View {
        let months = Dictionary(grouping: library.viewingDiary) { entry in
            calendar.dateInterval(of: .month, for: entry.watchedOn)?.start ?? entry.watchedOn
        }
        VStack(alignment: .leading, spacing: 0) {
            Text("Viewing Diary")
                .font(.largeTitle.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 30)
                .padding(.vertical, 24)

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
                        ForEach(months.keys.sorted(by: >), id: \.self) { month in
                            Section {
                                ForEach(months[month, default: []]) { entry in
                                    diaryRow(entry)
                                }
                            } header: {
                                Text(month, format: .dateTime.month(.wide).year())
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
    }

    private func diaryRow(_ entry: ViewingDiaryEntry) -> some View {
        Button {
            open(entry.url)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.displayName)
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(entry.watchedOn, format: .dateTime.day().month(.abbreviated).hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(DeskTheme.surface, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Open on Tubi")
        .help("Open on Tubi")
    }
}
