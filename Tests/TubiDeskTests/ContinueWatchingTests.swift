import Foundation
import JavaScriptCore
import Testing
@testable import TubiDesk

struct ContinueWatchingTests {
    @Test @MainActor
    func keepsOnePositionPerFilmAcrossRelaunchAndRemoval() throws {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(component: "ContinueWatching.json")
        let store = try ContinueWatchingStore(fileURL: file)
        let older = position(id: "100005510", year: 2007, seconds: 37)
        let current = position(id: "100048003", year: 2021, seconds: 48)
        let paused = position(id: "100048003", year: 2021, seconds: 50)

        #expect(store.films.isEmpty)
        try store.record(position(id: "100048003", year: 2021, seconds: 2), paused: false)
        #expect(store.films.isEmpty)
        try store.record(older, paused: true)
        try store.record(current, paused: false)
        try store.record(paused, paused: false)
        #expect(store.films == [current, older])
        try store.record(paused, paused: true)

        let reopened = try ContinueWatchingStore(fileURL: file)
        #expect(reopened.films == [paused, older])
        #expect(reopened.films.map(\.displayName) == ["Black Friday (2021)", "Black Friday (2007)"])

        try reopened.remove(id: paused.id)
        let afterRemoval = try ContinueWatchingStore(fileURL: file)
        #expect(afterRemoval.films == [older])
    }

    @Test @MainActor
    func sampleWaitsForTheExactFilmTimelineAndNeverStartsPlayback() throws {
        let context = try #require(JSContext())
        context.evaluateScript(#"""
            class URL {
                constructor(value) {
                    const match = value.match(/^(https:\/\/[^/]+)(\/.*)$/);
                    this.origin = match[1];
                    this.pathname = match[2];
                }
            }
            const location = { href: "https://tubitv.com/movies/123/film", origin: "https://tubitv.com" };
            const canonical = { href: location.href };
            const video = {
                currentSrc: "blob:film",
                duration: 5077,
                currentTime: 20,
                paused: true,
                ended: false,
                seeking: false,
                played: { length: 0 },
                seekable: { length: 1, start: () => 0, end: () => 5077 },
                getBoundingClientRect: () => ({ width: 1000, height: 500 }),
                play: () => { throw Error("Resume must not start playback"); }
            };
            const document = {
                querySelector: () => canonical,
                querySelectorAll: () => [video]
            };
            """#)
        context.evaluateScript("function sample(titleID, expectedDuration, resumeSeconds) {\n" + TubiFilmPlayback.sample + "\n}")
        #expect(context.evaluateScript("sample('movies/123', 5077, 90)")?.isNull == true)
        #expect(context.evaluateScript("video.currentTime")?.toDouble() == 20)
        context.evaluateScript("video.paused = false; video.played.length = 1; video.duration = 30;")
        #expect(context.evaluateScript("sample('movies/123', 5077, 90)")?.isNull == true)
        context.evaluateScript("video.duration = 5077; canonical.href = 'https://tubitv.com/movies/234/old';")
        #expect(context.evaluateScript("sample('movies/123', 5077, 90)")?.isNull == true)
        context.evaluateScript("canonical.href = location.href; video.seekable.end = () => 80;")
        #expect(context.evaluateScript("sample('movies/123', 5077, 90)")?.isNull == true)
        context.evaluateScript("video.seekable.end = () => 5077;")
        let json = try #require(context.evaluateScript("sample('movies/123', 5077, 90)")?.toString())
        let sample = try #require(TubiFilmPlayback.read(json, expectedDuration: 5077))
        #expect(sample.resumed && sample.position == 90)
        #expect(TubiFilmPlayback.read(json, expectedDuration: 80) == nil)
        #expect(context.exception == nil)
    }

    private func position(id: String, year: Int, seconds: Int) -> FilmPlaybackPosition {
        FilmPlaybackPosition(
            url: URL(string: "https://tubitv.com/movies/\(id)/black-friday")!,
            name: "Black Friday", releaseYear: year, seconds: seconds, duration: 5077
        )
    }
}
