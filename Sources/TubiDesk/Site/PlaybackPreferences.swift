import Foundation

enum PlaybackPreferences {
    static let autoplayKey = "autoplayEnabled"
    static let autoplayDefault = false

    static func autoplayEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: autoplayKey) as? Bool ?? autoplayDefault
    }
}
