import Foundation
import Observation
#if canImport(Sparkle)
import Sparkle
#endif

@MainActor
@Observable
final class AppUpdates {
    struct Notice {
        let title: String
        let message: String
        var releasePage: URL?
    }

    var notice: Notice?
    private(set) var canCheck = true
    private(set) var supportsAutomaticInstallation = false
    private(set) var installsAutomatically = false

    #if canImport(Sparkle)
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    #endif

    func start() {
        #if canImport(Sparkle)
        guard controller == nil,
              Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") is String,
              Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") is String else { return }

        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        let updater = controller.updater
        supportsAutomaticInstallation = true
        refreshSparkleSettings()

        observations = [
            updater.observe(\.canCheckForUpdates) { [weak self] _, _ in
                Task { @MainActor in self?.refreshSparkleSettings() }
            },
            updater.observe(\.automaticallyChecksForUpdates) { [weak self] _, _ in
                Task { @MainActor in self?.refreshSparkleSettings() }
            },
            updater.observe(\.automaticallyDownloadsUpdates) { [weak self] _, _ in
                Task { @MainActor in self?.refreshSparkleSettings() }
            }
        ]
        #endif
    }

    func setAutomaticInstallation(_ enabled: Bool) {
        #if canImport(Sparkle)
        guard let updater = controller?.updater else { return }
        updater.automaticallyChecksForUpdates = enabled
        updater.automaticallyDownloadsUpdates = enabled
        refreshSparkleSettings()
        #endif
    }

    func checkForUpdates() {
        start()
        guard canCheck else { return }

        #if canImport(Sparkle)
        if let controller {
            controller.checkForUpdates(nil)
            return
        }
        #endif

        canCheck = false
        Task {
            defer { canCheck = true }
            do {
                guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
                    throw GitHubUpdateError.invalidVersion
                }
                if let release = try await GitHubUpdates().check(installedVersion: version) {
                    notice = Notice(
                        title: String(localized: "Update Available"),
                        message: String(localized: "Tubi Desk \(release.version) is available on GitHub."),
                        releasePage: release.page
                    )
                } else {
                    notice = Notice(title: String(localized: "Tubi Desk Is Up to Date"), message: "")
                }
            } catch {
                notice = Notice(
                    title: String(localized: "Could Not Check for Updates"),
                    message: String(localized: "Try again in a moment, or check the GitHub releases page."),
                    releasePage: URL(string: "https://github.com/wwessex/Tubi-Desk-macOS/releases")
                )
            }
        }
    }

    #if canImport(Sparkle)
    private func refreshSparkleSettings() {
        guard let updater = controller?.updater else { return }
        canCheck = updater.canCheckForUpdates
        installsAutomatically = updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates
    }
    #endif
}
