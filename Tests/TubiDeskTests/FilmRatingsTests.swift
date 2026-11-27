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
        func film(_ id: String) async -> TMDBScore? {
            await client.match(.init(kind: .film, imdbID: id, name: nil, year: nil))?.score
        }
        #expect(await film("tt1048146") == TMDBScore(value: 4.2, url: URL(string: "https://www.themoviedb.org/movie/42")!))
        #expect(await film("tt11649338") == nil)
        #expect(await film("tt0000001") == nil)
        #expect(await film("tt0000002") == nil)
        #expect(await film("tt0000003") == nil)
        #expect(await film("tt1048146?otherTitle=true") == nil)
    }

    @Test
    func keepsSeriesAndEpisodeScoresSeparate() throws {
        let data = Data(#"{ "movie_results": [], "tv_results": [{"id": 2490,"vote_count": 5,"vote_average": 8.2}], "tv_episode_results": [{"id": 7,"show_id": 2490,"season_number": 1,"episode_number": 2,"vote_count": 3,"vote_average": 7.1}] }"#.utf8)
        #expect(try TMDBRatings.decodeScore(from: data, kind: .series)?.url.path() == "/tv/2490")
        #expect(try TMDBRatings.decodeScore(from: data, kind: .episode)?.url.path() == "/tv/2490/season/1/episode/2")
        #expect(try TMDBRatings.decodeScore(from: data, kind: .film) == nil)
    }

    @Test
    func matchesOnlyAnUnambiguousExactNameAndYearInTMDBSearch() throws {
        let data = Data(#"{ "total_pages": 1, "results": [{"id": 1,"name": "The IT Crowd","first_air_date": "2006-02-03"},{"id": 2,"name": "The I.T. Crowd","first_air_date": "2007-01-01"},{"id": 3,"name": "The I.T. Crowd: Extras","first_air_date": "2006-02-03"}] }"#.utf8)
        #expect(try TMDBRatings.uniqueSearchResult(from: data, name: "The I.T. Crowd", year: 2006)?.id == 1)
        #expect(try TMDBRatings.uniqueSearchResult(from: data, name: "The I.T. Crowd", year: 2005) == nil)
        let ambiguous = Data(#"{ "total_pages": 1, "results": [{"id": 1,"title": "Collision","release_date": "2000-02-03"},{"id": 2,"title": "Collision","release_date": "2000-01-01"}] }"#.utf8)
        #expect(try TMDBRatings.uniqueSearchResult(from: ambiguous, name: "Collision", year: 2000) == nil)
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
