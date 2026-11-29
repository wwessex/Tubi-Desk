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
    @AppStorage(PlaybackPreferences.autoplayKey) private var autoplayEnabled = PlaybackPreferences.autoplayDefault

    var body: some Scene {
        Window("Tubi Desk", id: "main") {
            DeskWindow(ratings: ratings, autoplayEnabled: autoplayEnabled)
                .preferredColorScheme(.dark)
                .task { ratings.loadTMDB() }
        }
        .defaultSize(width: 1160, height: 780)
        .windowResizability(.contentMinSize)
        .commands {
            DeskCommands()
        }

        Settings {
            TabView {
                Tab("Playback", systemImage: "play.rectangle") {
                    PlaybackSettings(autoplayEnabled: $autoplayEnabled)
                }
                Tab("Ratings", systemImage: "star") { RatingsSettings(ratings: ratings) }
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
            Button("Open Tubi Link…") { actions?.openLink() }
                .keyboardShortcut("l")
                .disabled(actions == nil)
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
