import Darwin
import SwiftUI

@main
enum TubiDeskEntryPoint {
    @MainActor
    static func main() {
        if CommandLine.arguments.dropFirst().elementsEqual(["--check-packaged-resources"]) {
            exit(TubiResources.checkPackagedImages() ? EXIT_SUCCESS : EXIT_FAILURE)
        }

        TubiDeskApp.main()
    }
}

struct TubiDeskApp: App {
    @State private var ratings = FilmRatings()
    @State private var updates = AppUpdates()
    @Environment(\.openURL) private var openURL
    @AppStorage(PlaybackPreferences.autoplayKey) private var autoplayEnabled = PlaybackPreferences.autoplayDefault

    var body: some Scene {
        Window("Tubi Desk", id: "main") {
            DeskWindow(ratings: ratings, autoplayEnabled: autoplayEnabled)
                .preferredColorScheme(.dark)
                .task {
                    ratings.loadTMDB()
                    updates.start()
                }
                .alert(
                    Text(updates.notice?.title ?? ""),
                    isPresented: Binding(
                        get: { updates.notice != nil },
                        set: { if !$0 { updates.notice = nil } }
                    ),
                    presenting: updates.notice
                ) { notice in
                    if let page = notice.releasePage {
                        Button("View on GitHub") { openURL(page) }
                    }
                    Button("OK", role: .cancel) {}
                } message: { notice in
                    Text(notice.message)
                }
        }
        .defaultSize(width: 1160, height: 780)
        .windowResizability(.contentMinSize)
        .commands {
            DeskCommands()
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…", action: updates.checkForUpdates)
                    .disabled(!updates.canCheck)
            }
        }

        Settings {
            TabView {
                Tab("Playback", systemImage: "play.rectangle") {
                    PlaybackSettings(autoplayEnabled: $autoplayEnabled)
                }
                Tab("Ratings", systemImage: "star") { RatingsSettings(ratings: ratings) }
                Tab("Updates", systemImage: "arrow.clockwise") {
                    Form {
                        if updates.supportsAutomaticInstallation {
                            Toggle("Install updates automatically", isOn: Binding(
                                get: { updates.installsAutomatically },
                                set: { enabled in updates.setAutomaticInstallation(enabled) }
                            ))
                            .accessibilityLabel("Install updates automatically")
                        } else {
                            Text("Check GitHub for new releases and install updates from their release page.")
                                .foregroundStyle(.secondary)
                        }
                        Button("Check for Updates…", action: updates.checkForUpdates)
                            .disabled(!updates.canCheck)
                    }
                    .formStyle(.grouped)
                }
            }
            .frame(width: 550, height: 560)
        }
    }
}

struct DeskKeyboardActions {
    let discover: () -> Void
    let watchlist: () -> Void
    let favourites: () -> Void
    let search: () -> Void
    let openLink: () -> Void
    let quickOpen: (() -> Void)?
    let exportLibrary: (() -> Void)?
    let restoreLibrary: (() -> Void)?
    let reload: (() -> Void)?
    let theatreTitle: LocalizedStringKey
    let theatre: (() -> Void)?
    let fullScreenTitle: LocalizedStringKey
    let fullScreen: (() -> Void)?
    let pictureInPictureTitle: LocalizedStringKey
    let pictureInPicture: (() -> Void)?
}

private struct DeskActionsKey: FocusedValueKey {
    typealias Value = DeskKeyboardActions
}

extension FocusedValues {
    var deskActions: DeskKeyboardActions? {
        get { self[DeskActionsKey.self] }
        set { self[DeskActionsKey.self] = newValue }
    }
}

private struct DeskCommands: Commands {
    @FocusedValue(\.deskActions) private var actions

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Quick Open…") { actions?.quickOpen?() }
                .keyboardShortcut("k")
                .disabled(actions?.quickOpen == nil)
            Button("Open Tubi Link…") { actions?.openLink() }
                .keyboardShortcut("l")
                .disabled(actions == nil)
            Divider()
            Button("Back Up Library…") { actions?.exportLibrary?() }
                .disabled(actions?.exportLibrary == nil)
            Button("Restore Library…") { actions?.restoreLibrary?() }
                .disabled(actions?.restoreLibrary == nil)
        }

        CommandGroup(after: .toolbar) {
            Button(actions?.theatreTitle ?? "Enter Theatre Mode") { actions?.theatre?() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(actions?.theatre == nil)
            Button(actions?.fullScreenTitle ?? "Enter Full Screen Video") { actions?.fullScreen?() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(actions?.fullScreen == nil)
            Button(actions?.pictureInPictureTitle ?? "Enter Picture in Picture") { actions?.pictureInPicture?() }
                .disabled(actions?.pictureInPicture == nil)
        }

        CommandMenu("Browse") {
            Button("Discover") { actions?.discover() }
                .keyboardShortcut("1")
                .disabled(actions == nil)
            Button("Watchlist") { actions?.watchlist() }
                .keyboardShortcut("2")
                .disabled(actions == nil)
            Button("Favourites") { actions?.favourites() }
                .keyboardShortcut("3")
                .disabled(actions == nil)
            Divider()
            Button("Search Tubi") { actions?.search() }
                .keyboardShortcut("f")
                .disabled(actions == nil)
            Button("Reload Tubi Page") { actions?.reload?() }
                .keyboardShortcut("r")
                .disabled(actions?.reload == nil)
        }
    }
}
