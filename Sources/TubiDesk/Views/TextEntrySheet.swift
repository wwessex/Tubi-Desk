import SwiftUI

struct TextEntrySheet: View {
    let title: LocalizedStringKey
    let field: LocalizedStringKey
    let placeholder: LocalizedStringKey
    let initialValue: String
    let actionTitle: LocalizedStringKey
    let action: (String) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var value = ""
    @State private var errorMessage: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(title)
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)

            TextField(field, text: $value, prompt: Text(placeholder))
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(submit)
                .accessibilityLabel(field)
                .onChange(of: value) { errorMessage = nil }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
                    .font(.callout)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(actionTitle, action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 410)
        .onAppear {
            value = initialValue
            isFocused = true
        }
    }

    private func submit() {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            try action(value)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
