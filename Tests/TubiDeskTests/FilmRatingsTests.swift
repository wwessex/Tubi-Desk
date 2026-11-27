import Foundation
import Testing
@testable import TubiDesk

struct FilmRatingsTests {
    @Test
    func matchesIMDbDatasetByIDAndRejectsInvalidRows() throws {
        let ratings = try IMDbRatings(data: Data("""
            tconst\taverageRating\tnumVotes
            tt1048146\t4.9\t250
            tt11649338\t5.8\t9500
            tt0000001\t11.0\t30
            tt0000002\t8.0\t0
            """.utf8))
        #expect(ratings["tt1048146"] == 4.9)
        #expect(ratings["tt11649338"] == 5.8)
        #expect(ratings["tt0000001"] == nil)
        #expect(ratings["tt0000002"] == nil)
        #expect(throws: IMDbRatings.SourceError.self) { try IMDbRatings(data: Data("garbage".utf8)) }
    }

    @Test
    func resolvesTheTMDBFilmUsingTheIMDbIDAndRequiresAValidUniqueScore() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TMDBProtocol.self]
        let client = TMDBRatings(token: "fixture-token", session: URLSession(configuration: configuration))
        try await client.validate()
        #expect(await client.score(for: "tt1048146") == TMDBScore(value: 4.2, movieID: 42))
        #expect(await client.score(for: "tt11649338") == nil)
        #expect(await client.score(for: "tt0000001") == nil)
        #expect(await client.score(for: "tt0000002") == nil)
        #expect(await client.score(for: "tt0000003") == nil)
        #expect(await client.score(for: "tt1048146?otherTitle=true") == nil)
    }

    private final class TMDBProtocol: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let url = request.url, url.scheme == "https", url.host() == "api.themoviedb.org",
                  request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token" else {
                client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired))
                return
            }

            let status: Int
            let body: String
            if url.path() == "/3/authentication" {
                (status, body) = (200, "{}")
            } else if url.query() == "external_source=imdb_id" {
                let movies = switch url.lastPathComponent {
                case "tt1048146": #"{"id":42,"vote_count":3,"vote_average":4.2}"#
                case "tt11649338": #"{"id":98,"vote_count":0,"vote_average":0}"#
                case "tt0000001": #"{"id":90,"vote_count":1,"vote_average":4},{"id":91,"vote_count":10,"vote_average":5}"#
                case "tt0000002": #"{"id":47,"vote_count":7,"vote_average":12}"#
                default: ""
                }
                (status, body) = (200, #"{"movie_results":[\#(movies)]}"#)
            } else {
                (status, body) = (404, "{}")
            }
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }
}
