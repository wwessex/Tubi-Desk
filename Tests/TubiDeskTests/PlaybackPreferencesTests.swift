import Foundation
import Testing
import WebKit
@testable import TubiDesk

@MainActor
struct PlaybackPreferencesTests {
    @Test
    func existingInstallsKeepAutoplayUntilItIsTurnedOff() throws {
        let domain = "TubiDeskTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        #expect(PlaybackPreferences.autoplayEnabled(in: defaults))
        defaults.set(false, forKey: PlaybackPreferences.autoplayKey)
        let reopened = try #require(UserDefaults(suiteName: domain))
        #expect(!PlaybackPreferences.autoplayEnabled(in: reopened))
        reopened.set(true, forKey: PlaybackPreferences.autoplayKey)
        #expect(PlaybackPreferences.autoplayEnabled(in: defaults))
    }

    @Test
    func disablingAutoplayRequiresAGestureAndKeepsThePersistentWebsiteSession() {
        let enabled = TubiBrowser.configuration(autoplayEnabled: true)
        let disabled = TubiBrowser.configuration(autoplayEnabled: false)

        #expect(enabled.mediaTypesRequiringUserActionForPlayback.isEmpty)
        #expect(disabled.mediaTypesRequiringUserActionForPlayback == .all)
        #expect(disabled.websiteDataStore === enabled.websiteDataStore)
        #expect(disabled.websiteDataStore.isPersistent)
        #expect(disabled.preferences.isElementFullscreenEnabled)
    }
}
