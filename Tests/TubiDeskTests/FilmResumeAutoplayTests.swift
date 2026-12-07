import JavaScriptCore
import Testing
@testable import TubiDesk

@MainActor
struct FilmResumeAutoplayTests {
    @Test
    func stalledFilmGetsOnePlaybackRetryAndThenSeeksToTheSavedPosition() throws {
        let player = try Fixture()
        #expect(player.sample()?.isNull == true)
        player.evaluate("clock = 1999")
        #expect(player.sample()?.isNull == true)
        #expect(player.evaluate("film.playCalls")?.toInt32() == 0)

        player.evaluate("clock = 2000")
        #expect(player.sample()?.toString() == TubiFilmPlayback.autoplayRetryReady)
        _ = player.sample(startAutoplay: true)
        #expect(player.evaluate("film.playCalls")?.toInt32() == 1)
        // Playback has not produced a played range yet.
        #expect(player.sample(autoplayResumeID: "")?.isNull == true)
        player.evaluate("film.played.length = 1")
        let result = try #require(player.sample(autoplayResumeID: "")?.toString())
        let resumed = try #require(TubiFilmPlayback.read(result, expectedDuration: 5077))
        #expect(resumed.position == 90)
        #expect(resumed.resumed)
        #expect(player.evaluate("film.playCalls")?.toInt32() == 1)
        #expect(player.context.exception == nil)
    }

    @Test
    func autoplayOffWaitsForManualPlayAndThenSeeks() throws {
        let player = try Fixture()
        #expect(player.sample(autoplayResumeID: "")?.isNull == true)
        player.evaluate("clock = 4000")
        #expect(player.sample(autoplayResumeID: "")?.isNull == true)
        #expect(player.evaluate("film.paused && film.playCalls === 0 && film.currentTime === 0")?.toBool() == true)

        player.evaluate("film.play(); film.played.length = 1")
        let resumed = try #require(player.sample(autoplayResumeID: "")?.toString())
        #expect(TubiFilmPlayback.read(resumed, expectedDuration: 5077)?.position == 90)
        #expect(player.evaluate("film.playCalls")?.toInt32() == 1)
        #expect(player.context.exception == nil)
    }

    @Test
    func manualPauseBetweenSamplesCancelsPendingAutoplayRetry() throws {
        let player = try Fixture()
        #expect(player.sample()?.isNull == true)
        player.evaluate("clock = 2000")
        #expect(player.sample()?.toString() == TubiFilmPlayback.autoplayRetryReady)
        // Play and pause before WebKit adds a played time range or the next native sample runs.
        player.evaluate("film.play(); film.pause()")
        #expect(player.sample(startAutoplay: true)?.toString() == TubiFilmPlayback.autoplayRetryCancelled)
        player.evaluate("clock = 6000; film.played.length = 1")
        #expect(player.sample(autoplayResumeID: "")?.isNull == true)
        #expect(player.evaluate("film.paused && film.playCalls === 1 && film.currentTime === 0")?.toBool() == true)
        #expect(player.context.exception == nil)
    }

    @Test
    func rejectedRetryLeavesManualPlayAvailable() throws {
        let player = try Fixture()
        player.evaluate("film.rejectPlay = true")
        #expect(player.sample()?.isNull == true)
        player.evaluate("clock = 2000")
        #expect(player.sample()?.toString() == TubiFilmPlayback.autoplayRetryReady)
        _ = player.sample(startAutoplay: true)
        player.evaluate("clock = 6000")
        #expect(player.sample(autoplayResumeID: "")?.isNull == true)
        #expect(player.evaluate("film.paused && film.playCalls === 1")?.toBool() == true)

        player.evaluate("film.rejectPlay = false; film.play(); film.played.length = 1")
        let resumed = try #require(player.sample(autoplayResumeID: "")?.toString())
        #expect(TubiFilmPlayback.read(resumed, expectedDuration: 5077)?.position == 90)
        #expect(player.evaluate("film.playCalls")?.toInt32() == 2)
        #expect(player.context.exception == nil)
    }

    @Test(arguments: [
        "canonical.href = 'https://tubitv.com/movies/234/other'",
        "canonical.href = 'https://example.com/movies/123/film'",
        "location.href = 'https://tubitv.com/movies/234/other'",
        "film.duration = 30",
        "film.seekable.end = () => 89",
        "film.readyState = 1",
        "film.width = 0",
        "videos = [film, advert]",
        "videos = [film, new HTMLVideoElement('blob:another-film')]",
    ])
    func retryRechecksThatTheVerifiedFilmIsReadyAndUnambiguous(_ change: String) throws {
        let player = try Fixture()
        #expect(player.sample()?.isNull == true)
        player.evaluate("clock = 2000")
        #expect(player.sample()?.toString() == TubiFilmPlayback.autoplayRetryReady)
        player.evaluate(change)
        #expect(player.sample(startAutoplay: true)?.isNull == true)
        #expect(player.evaluate("videos.every(video => video.playCalls === 0)")?.toBool() == true)
        #expect(player.evaluate("film.playCalls")?.toInt32() == 0)
        #expect(player.context.exception == nil)
    }

    @Test
    func retryDoesNotPlayAReplacementSource() throws {
        let player = try Fixture()
        #expect(player.sample()?.isNull == true)
        player.evaluate("clock = 2000")
        #expect(player.sample()?.toString() == TubiFilmPlayback.autoplayRetryReady)
        player.evaluate("film.currentSrc = 'blob:replacement'")
        #expect(player.sample(startAutoplay: true)?.isNull == true)
        #expect(player.evaluate("film.playCalls")?.toInt32() == 0)
        #expect(player.context.exception == nil)
    }

    @Test
    func openingWithoutSavedProgressDoesNotRequestPlayback() throws {
        let player = try Fixture()
        #expect(player.sample(resumeSeconds: 0)?.isNull == true)
        player.evaluate("clock = 4000")
        #expect(player.sample(resumeSeconds: 0)?.isNull == true)
        #expect(player.evaluate("film.playCalls")?.toInt32() == 0)
        #expect(player.context.exception == nil)
    }

    @Test
    func ordinarySamplingWaitsForAnExactSeekableFilmTimeline() throws {
        let player = try Fixture()
        player.evaluate("film.currentTime = 20")
        #expect(player.sample(autoplayResumeID: "")?.isNull == true)
        #expect(player.evaluate("film.currentTime")?.toDouble() == 20)

        player.evaluate("film.paused = false; film.played.length = 1; film.duration = 30")
        #expect(player.sample(autoplayResumeID: "")?.isNull == true)
        player.evaluate("film.duration = 5077; canonical.href = 'https://tubitv.com/movies/234/other'")
        #expect(player.sample(autoplayResumeID: "")?.isNull == true)
        player.evaluate("canonical.href = location.href; film.seekable.end = () => 80")
        #expect(player.sample(autoplayResumeID: "")?.isNull == true)

        player.evaluate("film.seekable.end = () => 5077")
        let json = try #require(player.sample(autoplayResumeID: "")?.toString())
        let sample = try #require(TubiFilmPlayback.read(json, expectedDuration: 5077))
        #expect(sample.resumed && sample.position == 90)
        #expect(TubiFilmPlayback.read(json, expectedDuration: 80) == nil)
        #expect(player.evaluate("film.playCalls")?.toInt32() == 0)
        #expect(player.context.exception == nil)
    }

    private struct Fixture {
        let context: JSContext

        init() throws {
            context = try #require(JSContext())
            evaluate(#"""
                class URL {
                    constructor(value) {
                        const match = value.match(/^(https:\/\/[^/]+)(\/.*)$/);
                        this.origin = match[1];
                        this.pathname = match[2];
                    }
                }
                let clock = 0;
                const performance = { now: () => clock };
                const location = { href: "https://tubitv.com/movies/123/film", origin: "https://tubitv.com" };
                const canonical = { href: location.href };
                const hooks = {};
                function addEventListener(name, handler, capture) { if (capture) hooks[name] = handler; }
                class HTMLMediaElement { static HAVE_CURRENT_DATA = 2; }
                class HTMLVideoElement extends HTMLMediaElement {
                    duration = 5077;
                    currentTime = 0;
                    readyState = 4;
                    paused = true;
                    ended = false;
                    seeking = false;
                    played = { length: 0 };
                    seekable = { length: 1, start: () => 0, end: () => 5077 };
                    playCalls = 0;
                    rejectPlay = false;
                    width = 1000;
                    constructor(src) {
                        super();
                        this.currentSrc = src;
                    }
                    getBoundingClientRect() { return { width: this.width, height: 500 }; }
                    play() {
                        ++this.playCalls;
                        if (this.rejectPlay) return Promise.reject(new Error("Playback unavailable"));
                        this.paused = false;
                        hooks.play({target: this});
                        return Promise.resolve();
                    }
                    pause() {
                        this.paused = true;
                        hooks.pause({target: this});
                    }
                }
                const film = new HTMLVideoElement("blob:film");
                const advert = new HTMLVideoElement("blob:advert");
                advert.duration = 30;
                let videos = [film];
                const document = {
                    querySelector: () => canonical,
                    querySelectorAll: () => videos
                };
                """#)
            evaluate(TubiFilmPlayback.observeMediaActivity)
            evaluate("function sample(titleID, expectedDuration, resumeSeconds, autoplayResumeID, startAutoplay) {\n"
                     + TubiFilmPlayback.sample + "\n}")
        }

        @discardableResult
        func evaluate(_ script: String) -> JSValue? { context.evaluateScript(script) }

        func sample(autoplayResumeID: String = "explicit-resume", startAutoplay: Bool = false, resumeSeconds: Int = 90) -> JSValue? {
            evaluate("sample('movies/123', 5077, \(resumeSeconds), '\(autoplayResumeID)', \(startAutoplay))")
        }
    }
}
