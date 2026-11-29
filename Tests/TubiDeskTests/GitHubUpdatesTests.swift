import Foundation
import Testing
@testable import TubiDesk

struct GitHubUpdatesTests {
    @Test
    func offersANewerStableReleaseFromTheProject() throws {
        let available = try GitHubRelease.available(in: response(tag: "v1.10.0"), installedVersion: "1.9.9")
        let release = try #require(available)
        #expect(release.version == "1.10.0")
        #expect(release.page.absoluteString == "https://github.com/wwessex/Tubi-Desk-macOS/releases/tag/v1.10.0")
    }

    @Test(arguments: ["v1.4.0", "v1.3.12", "v1.0.0"])
    func ignoresTheInstalledVersionAndOlderReleases(tag: String) throws {
        #expect(try GitHubRelease.available(in: response(tag: tag), installedVersion: "1.4.0") == nil)
    }

    @Test
    func ignoresDraftsAndPrereleases() throws {
        #expect(try GitHubRelease.available(in: response(tag: "v1.5.0", draft: true), installedVersion: "1.4.0") == nil)
        #expect(try GitHubRelease.available(
            in: response(tag: "v1.5.0-beta.1", prerelease: true),
            installedVersion: "1.4.0"
        ) == nil)
    }

    @Test(arguments: ["next", "v1..0", "v1.5.0/other", "v1.5.0-beta.1", "v999999999999999999999.0.0"])
    func rejectsMalformedStableTags(tag: String) {
        #expect(throws: GitHubUpdateError.invalidVersion) {
            try GitHubRelease.available(in: response(tag: tag), installedVersion: "1.4.0")
        }
    }

    private func response(tag: String, draft: Bool = false, prerelease: Bool = false) -> Data {
        Data("""
        {"tag_name":"\(tag)","draft":\(draft),"prerelease":\(prerelease)}
        """.utf8)
    }
}
