import Foundation

struct TubiFilmPlayback: Decodable {
    let position: Double
    let duration: Double
    let paused: Bool
    let ended: Bool
    let resumed: Bool

    static func read(_ json: String, expectedDuration: Int) -> Self? {
        guard let sample = try? JSONDecoder().decode(Self.self, from: Data(json.utf8)),
              sample.position >= 0, sample.position <= sample.duration,
              (1...86_400).contains(sample.duration), abs(sample.duration - Double(expectedDuration)) <= 5 else {
            return nil
        }
        return sample
    }

    static let sample = #"""
        const movieID = url => url.origin === location.origin &&
            url.pathname.match(/^\/(?:[a-z]{2}-[a-z]{2}\/)?(movies\/[0-9]+)(?:\/|$)/)?.[1];
        const canonical = document.querySelector('link[rel="canonical"]')?.href;
        if (!canonical || movieID(new URL(location.href)) !== titleID || movieID(new URL(canonical)) !== titleID) return null;

        const videos = [...document.querySelectorAll("section video")].filter(video => {
            const bounds = video.getBoundingClientRect();
            const visible = bounds.width > 0 && bounds.height > 0;
            return (visible || video.webkitPresentationMode === "picture-in-picture") && video.currentSrc &&
                Number.isFinite(video.duration) && Math.abs(video.duration - expectedDuration) <= 5;
        });
        // An advert or preview can replace the film's video or source. Wait for one unambiguous film timeline.
        if (videos.length !== 1) return null;
        const video = videos[0];
        if (video.seeking || video.played.length === 0) return null;

        let resumed = false;
        if (resumeSeconds > 0) {
            if (video.paused || video.ended || resumeSeconds >= video.duration - 2) return null;
            const seekable = video.seekable;
            const canSeek = Array.from({length: seekable.length}, (_, index) => index).some(index =>
                seekable.start(index) <= resumeSeconds && resumeSeconds <= seekable.end(index));
            if (!canSeek) return null;
            if (Math.abs(video.currentTime - resumeSeconds) > 1) video.currentTime = resumeSeconds;
            resumed = true;
        }
        return JSON.stringify({
            position: video.currentTime, duration: video.duration, paused: video.paused, ended: video.ended, resumed
        });
        """#
}
