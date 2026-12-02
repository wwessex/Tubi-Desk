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

    @Test(arguments: ["1.11.0", "1.11.1"])
    func checksThePublicReleasePageWhenGitHubRateLimitsTheAPI(installedVersion: String) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RateLimitedGitHubProtocol.self]
        let client = GitHubUpdates(session: URLSession(configuration: configuration))

        let release = try await client.check(installedVersion: installedVersion)

        if installedVersion == "1.11.0" {
            #expect(release?.version == "1.11.1")
            #expect(release?.page.absoluteString == "https://github.com/wwessex/Tubi-Desk-macOS/releases/tag/v1.11.1")
        } else {
            #expect(release == nil)
        }
    }

    @Test(arguments: [
        "https://github.com/wwessex/Tubi-Desk-macOS/releases/latest",
        "https://github.com/other/Tubi-Desk-macOS/releases/tag/v1.11.1",
        "http://github.com/wwessex/Tubi-Desk-macOS/releases/tag/v1.11.1",
    ])
    func rejectsUnexpectedPublicReleasePages(address: String) throws {
        let url = try #require(URL(string: address))
        #expect(throws: GitHubUpdateError.invalidResponse) {
            try GitHubRelease.available(at: url, installedVersion: "1.11.0")
        }
    }

    private func response(tag: String, draft: Bool = false, prerelease: Bool = false) -> Data {
        Data("""
        {"tag_name":"\(tag)","draft":\(draft),"prerelease":\(prerelease)}
        """.utf8)
    }

    private final class RateLimitedGitHubProtocol: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let response: HTTPURLResponse
            switch (request.httpMethod, request.url?.absoluteString) {
            case ("GET", "https://api.github.com/repos/wwessex/Tubi-Desk-macOS/releases/latest"):
                response = HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil,
                                           headerFields: ["X-RateLimit-Remaining": "0"])!
            case ("HEAD", "https://github.com/wwessex/Tubi-Desk-macOS/releases/latest"):
                let releasePage = URL(string: "https://github.com/wwessex/Tubi-Desk-macOS/releases/tag/v1.11.1")!
                response = HTTPURLResponse(url: releasePage, statusCode: 200, httpVersion: nil, headerFields: nil)!
            default:
                client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }
}
