import SwiftUI

struct DoubleFeaturePicker: View {
    let candidates: [SavedTitle]
    let add: ([SavedTitle]) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var budget = "180"
    @State private var selection: DoubleFeature?
    @State private var searched = false
    @State private var errorMessage: String?

    private var budgetMinutes: Int? {
        guard let minutes = Int(budget.trimmingCharacters(in: .whitespacesAndNewlines)),
              DoubleFeature.timeBudget.contains(minutes) else { return nil }
        return minutes
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Pick a Double Feature")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text("Find two unwatched films with known runtimes from your current Watchlist results.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text("Time budget (minutes)")
                    .accessibilityHidden(true)
                TextField("Time budget (minutes)", text: $budget)
                    .accessibilityLabel("Time budget (minutes)")
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 68)
                    .onChange(of: budget) {
                        selection = nil
                        searched = false
                        errorMessage = nil
                    }
                Spacer()
                Button("Find Pair", action: findPair)
                    .disabled(budgetMinutes == nil)
            }

            if budgetMinutes == nil {
                Text("Enter a time budget between 1 and 1,440 minutes.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if let selection {
                preview(selection)
            } else if searched {
                Text("No pair fits. Try a longer time budget or change your Watchlist filters.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if let selection {
                    Button("Add Pair to Watch Next") { addPair(selection) }
                        .buttonStyle(.borderedProminent)
                        .disabled(selection.first.isInWatchNext && selection.second.isInWatchNext)
                }
            }
        }
        .padding(24)
        .frame(width: 465)
    }

    private func preview(_ pair: DoubleFeature) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            filmRow(pair.first)
            filmRow(pair.second)
            Divider()
            Text("Total runtime: \(runtime(pair.totalSeconds))")
                .font(.callout.weight(.semibold))
        }
        .padding(12)
        .background(DeskTheme.surface, in: .rect(cornerRadius: 8))
    }

    private func filmRow(_ title: SavedTitle) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title.displayNameWithYear)
                if title.isInWatchNext {
                    Text("In Watch Next")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if let seconds = title.runtimeSeconds {
                Text(runtime(seconds))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func runtime(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated).locale(locale)
        )
    }

    private func findPair() {
        guard let budgetMinutes else { return }
        selection = DoubleFeature.pick(from: candidates, budgetMinutes: budgetMinutes)
        searched = true
        errorMessage = nil
    }

    private func addPair(_ pair: DoubleFeature) {
        do {
            try add([pair.first, pair.second])
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
