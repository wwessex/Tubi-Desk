import Foundation

struct TubiPlayback: Decodable {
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

    static let autoplayRetryReady = "retry-autoplay"
    static let autoplayRetryCancelled = "cancel-autoplay-retry"

    // The user or the site can play and pause between native polling samples.
    static let observeMediaActivity = #"""
        (() => {
            const activity = new WeakMap();
            globalThis.tubiDeskResumeMedia = { activity, candidate: null };
            for (const name of ["play", "playing", "pause"]) {
                addEventListener(name, event => {
                    const video = event.target;
                    if (video instanceof HTMLVideoElement && video.currentSrc) {
                        activity.set(video, { source: video.currentSrc, duration: video.duration });
                    }
                }, true);
            }
        })();
        """#

    static let sample = #"""
        const pageID = url => url.origin === location.origin &&
            url.pathname.match(/^\/(?:[a-z]{2}-[a-z]{2}\/)?((?:movies|tv-shows)\/[0-9]+)(?:\/|$)/)?.[1];
        const retry = autoplayResumeID ? globalThis.tubiDeskResumeMedia : null;
        const resetRetry = () => { if (retry) retry.candidate = null; };
        const canonical = document.querySelector('link[rel="canonical"]')?.href;
        if (!canonical || pageID(new URL(location.href)) !== titleID || pageID(new URL(canonical)) !== titleID) {
            resetRetry();
            return null;
        }

        const adIndicator = [...document.querySelectorAll(
            'section [aria-label], section [role="status"], section [data-testid*="ad-countdown"]'
        )].some(node => node.getClientRects().length > 0 && (
            node.matches('[data-testid*="ad-countdown"]') ||
            /^(?:advertisement\b|ad(?:\s+(?:\d|break\b|remaining\b)|$)|publicité\b|anuncio\b)/i
                .test((node.getAttribute("aria-label") ?? node.textContent ?? "").trim())
        ));
        if (adIndicator) {
            resetRetry();
            return null;
        }

        const visibleVideos = [...document.querySelectorAll("section video")].filter(video => {
            const bounds = video.getBoundingClientRect();
            return ((bounds.width > 0 && bounds.height > 0) || video.webkitPresentationMode === "picture-in-picture")
                && video.currentSrc;
        });
        const matchesDuration = duration =>
            Number.isFinite(duration) && Math.abs(duration - expectedDuration) <= 5;
        const timelines = visibleVideos.filter(video => matchesDuration(video.duration));
        // An advert or preview can replace the programme’s video or source. Wait for one unambiguous programme timeline.
        if (timelines.length !== 1) {
            resetRetry();
            return null;
        }
        const video = timelines[0];
        const canResume = () => {
            if (resumeSeconds <= 0 || video.ended || resumeSeconds >= video.duration - 2) return false;
            const seekable = video.seekable;
            return Array.from({length: seekable.length}, (_, index) => index).some(index =>
                seekable.start(index) <= resumeSeconds && resumeSeconds <= seekable.end(index));
        };

        const activity = retry?.activity.get(video);
        const hasMediaActivity = activity?.source === video.currentSrc &&
            (!Number.isFinite(activity.duration) || matchesDuration(activity.duration));
        if (retry && video.paused && (video.played.length > 0 || hasMediaActivity)) {
            resetRetry();
            return "\#(autoplayRetryCancelled)";
        }

        if (video.seeking || video.played.length === 0) {
            if (!retry || !video.paused || video.seeking || visibleVideos.length !== 1 ||
                video.readyState < HTMLMediaElement.HAVE_CURRENT_DATA || !canResume()) {
                resetRetry();
                return null;
            }

            const candidate = retry.candidate;
            if (candidate?.id !== autoplayResumeID || candidate.video !== video || candidate.source !== video.currentSrc) {
                if (!startAutoplay) {
                    retry.candidate = {
                        id: autoplayResumeID, video, source: video.currentSrc, readyAt: performance.now()
                    };
                }
                return null;
            }
            // Give Tubi time to start the verified programme itself.
            if (performance.now() - candidate.readyAt < 2000) return null;
            if (!startAutoplay) return "\#(autoplayRetryReady)";

            resetRetry();
            video.play().catch(() => {});
            return null;
        }
        resetRetry();
        if (startAutoplay) return null;

        let resumed = false;
        if (resumeSeconds > 0) {
            if (video.paused || !canResume()) return null;
            if (Math.abs(video.currentTime - resumeSeconds) > 1) video.currentTime = resumeSeconds;
            resumed = true;
        }
        return JSON.stringify({
            position: video.currentTime, duration: video.duration, paused: video.paused, ended: video.ended, resumed
        });
        """#
}
