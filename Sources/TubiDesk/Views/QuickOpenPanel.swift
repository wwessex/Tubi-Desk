import AppKit
import SwiftUI

struct QuickOpenPanel: View {
    let open: (QuickOpenSearch.Entry.ID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var search: QuickOpenSearch

    init(library: LibraryStore, open: @escaping (QuickOpenSearch.Entry.ID) -> Void) {
        self.open = open
        _search = State(initialValue: QuickOpenSearch(library: library))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Quick Open")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            QuickOpenField(
                text: query,
                change: { text in
                    query = text
                    search.updateQuery(text)
                },
                move: { search.moveSelection(by: $0) },
                submit: openSelection,
                cancel: { dismiss() }
            )
            .frame(height: 26)

            Group {
                if search.results.isEmpty {
                    Text(emptyMessage)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    resultList
                }
            }
            .frame(height: 290)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Open", action: openSelection)
                    .keyboardShortcut(.defaultAction)
                    .disabled(search.selection == nil)
            }
        }
        .padding(22)
        .frame(width: 500)
    }

    private var emptyMessage: LocalizedStringKey {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Your library is empty." : "No library matches."
    }

    private var resultList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(QuickOpenSearch.Group.allCases, id: \.self) { group in
                        let entries = search.results.filter { $0.group == group }
                        if !entries.isEmpty {
                            Text(group.heading)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.horizontal, 9)
                                .padding(.top, 5)
                            ForEach(entries) { entry in
                                resultRow(entry)
                                    .id(entry.id)
                            }
                        }
                    }
                }
                .padding(.trailing, 7)
            }
            .onChange(of: search.selection?.id) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func resultRow(_ entry: QuickOpenSearch.Entry) -> some View {
        let metadata = [entry.kind?.label, entry.year.map(String.init)].compactMap { $0 }
        let selected = search.selection?.id == entry.id

        return Button {
            activate(entry.id)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: entry.group.symbol)
                    .foregroundStyle(DeskTheme.accent)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .fontWeight(selected ? .semibold : .regular)
                        .lineLimit(2)
                    if !metadata.isEmpty {
                        Text(metadata.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 30)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(selected ? DeskTheme.accent.opacity(0.18) : .clear, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(([entry.name] + metadata).joined(separator: ", "))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func openSelection() {
        if let entry = search.selection { activate(entry.id) }
    }

    private func activate(_ id: QuickOpenSearch.Entry.ID) {
        dismiss()
        open(id)
    }
}

private extension QuickOpenSearch.Group {
    var heading: LocalizedStringKey {
        switch self {
        case .titles: "Saved Titles"
        case .collections: "Collections"
        case .savedViews: "Saved Views"
        }
    }

    var symbol: String {
        switch self {
        case .titles: "bookmark"
        case .collections: "folder"
        case .savedViews: "line.3.horizontal.decrease"
        }
    }
}

private struct QuickOpenField: NSViewRepresentable {
    let text: String
    let change: (String) -> Void
    let move: (Int) -> Void
    let submit: () -> Void
    let cancel: () -> Void

    func makeNSView(context: Context) -> NSSearchField {
        let field = InitiallyFocusedSearchField()
        field.placeholderString = String(localized: "Search titles, collections and saved views")
        field.setAccessibilityLabel(String(localized: "Search Library"))
        field.controlSize = .large
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        field.sendsSearchStringImmediately = true
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.field = self
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(field: self) }

    private final class InitiallyFocusedSearchField: NSSearchField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var field: QuickOpenField

        init(field: QuickOpenField) {
            self.field = field
        }

        @objc func changed(_ sender: NSSearchField) {
            if sender.stringValue != field.text { field.change(sender.stringValue) }
        }

        // The AppKit field editor handles these keys before they reach the SwiftUI sheet.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch command {
            case #selector(NSResponder.moveUp(_:)): field.move(-1)
            case #selector(NSResponder.moveDown(_:)): field.move(1)
            case #selector(NSResponder.insertNewline(_:)): field.submit()
            case #selector(NSResponder.cancelOperation(_:)): field.cancel()
            default: return false
            }
            return true
        }
    }
}
