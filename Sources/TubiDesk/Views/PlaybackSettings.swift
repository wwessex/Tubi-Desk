import SwiftUI

struct PlaybackSettings: View {
    @Binding var autoplayEnabled: Bool

    var body: some View {
        Form {
            Section {
                Toggle("Autoplay", isOn: $autoplayEnabled)
                    .toggleStyle(.switch)
                    .accessibilityLabel("Autoplay")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if autoplayEnabled {
                        Text("On. Tubi can start videos automatically.")
                    } else {
                        Text("Off. Choose Play in the Tubi player to start a video.")
                    }
                    Text("Changing this setting reloads the open Tubi page.")
                }
            }
        }
        .formStyle(.grouped)
    }
}
