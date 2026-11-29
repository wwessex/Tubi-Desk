import Foundation

enum TubiResources {
    static let bundle = bundle(in: .main)

    static func bundle(in application: Bundle) -> Bundle {
        // Some SwiftPM accessors skip Contents/Resources when running in a packaged app.
        guard let url = application.url(forResource: "TubiDesk_TubiDesk", withExtension: "bundle"),
              let packaged = Bundle(url: url) else {
            return .module
        }
        return packaged
    }
}
