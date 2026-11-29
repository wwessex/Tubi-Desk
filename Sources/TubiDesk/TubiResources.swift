import Foundation
import ImageIO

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

    static func checkPackagedImages() -> Bool {
        let resources = bundle
        let parent = resources.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath()
        guard parent == Bundle.main.resourceURL?.resolvingSymlinksInPath() else {
            print("The resource bundle resolved outside the packaged app’s Resources directory.")
            return false
        }

        for name in ["tubi-desk-brand", "tmdb-logo"] {
            guard let url = resources.url(forResource: name, withExtension: "png"),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil else {
                print("Could not load packaged image \(name).png.")
                return false
            }
        }

        print("Verified packaged Tubi Desk images.")
        return true
    }
}
