import Foundation
import Testing
@testable import TubiDesk

struct TubiResourcesTests {
    @Test(arguments: [false, true])
    func findsPackagedResourcesInBothSwiftPMBundleLayouts(hasContentsDirectory: Bool) throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = directory.appendingPathComponent("Tubi Desk.app")
        let contents = app.appendingPathComponent("Contents")
        let resources = contents.appendingPathComponent("Resources/TubiDesk_TubiDesk.bundle")
        let assetDirectory = hasContentsDirectory ? resources.appendingPathComponent("Contents/Resources") : resources
        try files.createDirectory(at: assetDirectory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }

        let plist = ["CFBundleIdentifier": "com.williamwessex.tubidesk.test-app", "CFBundlePackageType": "APPL"]
        let appInfo = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try appInfo.write(to: contents.appendingPathComponent("Info.plist"))
        try Data().write(to: assetDirectory.appendingPathComponent("tubi-desk-brand.png"))
        try Data().write(to: assetDirectory.appendingPathComponent("tmdb-logo.png"))

        let application = try #require(Bundle(url: app))
        let bundle = TubiResources.bundle(in: application)
        #expect(bundle.bundleURL.resolvingSymlinksInPath() == resources.resolvingSymlinksInPath())
        #expect(bundle.url(forResource: "tubi-desk-brand", withExtension: "png") != nil)
        #expect(bundle.url(forResource: "tmdb-logo", withExtension: "png") != nil)
    }

    @Test
    func developmentBuildFindsPackageAssets() {
        #expect(TubiResources.bundle.url(forResource: "tubi-desk-brand", withExtension: "png") != nil)
        #expect(TubiResources.bundle.url(forResource: "tmdb-logo", withExtension: "png") != nil)
    }
}
