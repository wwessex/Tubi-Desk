// Ask the live document for a bounded timeline sample. No media URL leaves the document.
(({ id, duration, target, retry, start }) => {
    if (location.protocol !== "https:" || location.port ||
        !["tubitv.com", "www.tubitv.com"].includes(location.hostname) || window.__tubiDeskSuspended) return null;
    const pageID = url => url.origin === location.origin &&
        url.pathname.match(/^\/(?:[a-z]{2}-[a-z]{2}\/)?((?:movies|tv-shows)\/[0-9]+)(?:\/|$)/)?.[1];
    const canonical = document.querySelector('link[rel="canonical"]')?.href;
    if (!canonical || pageID(new URL(location.href)) !== id || pageID(new URL(canonical)) !== id) return null;

    const media = retry ? window.__tubiDeskResumeMedia : null;
    const reset = () => { if (media) media.candidate = null; };
    const adIndicator = [...document.querySelectorAll(
        'section [aria-label], section [role="status"], section [data-testid*="ad-countdown"]'
    )].some(node => node.getClientRects().length > 0 && (
        node.matches('[data-testid*="ad-countdown"]') ||
        /^(?:advertisement\b|ad(?:\s+(?:\d|break\b|remaining\b)|$)|publicité\b|anuncio\b)/i
            .test((node.getAttribute("aria-label") ?? node.textContent ?? "").trim())
    ));
    if (adIndicator) { reset(); return null; }

    const visible = Array.from(document.querySelectorAll("section video")).filter(video => {
        const rect = video.getBoundingClientRect();
        return ((rect.width > 0 && rect.height > 0) || document.pictureInPictureElement === video)
            && video.currentSrc;
    });
    const matchingDuration = value => Number.isFinite(value) && Math.abs(value - duration) <= 5;
    const candidates = visible.filter(video => matchingDuration(video.duration));
    if (candidates.length !== 1) { reset(); return null; }

    const video = candidates[0];
    const seekableAtTarget = () => {
        if (target <= 0 || video.ended || target >= video.duration - 2) return false;
        const seekable = video.seekable;
        for (let index = 0; index < seekable.length; index++) {
            if (seekable.start(index) <= target && target <= seekable.end(index)) return true;
        }
        return false;
    };
    const activity = media?.activity.get(video);
    const activeSource = activity?.source === video.currentSrc
        && (!Number.isFinite(activity.duration) || matchingDuration(activity.duration));
    if (media && video.paused && (video.played.length > 0 || activeSource)) {
        reset();
        return "retry-cancelled";
    }
    if (video.seeking || video.played.length === 0) {
        if (!media || !video.paused || video.seeking || visible.length !== 1
            || video.readyState < 2 || !seekableAtTarget()) { reset(); return null; }
        const candidate = media.candidate;
        if (candidate?.retry !== retry || candidate.video !== video || candidate.source !== video.currentSrc) {
            if (!start) media.candidate = { retry, video, source: video.currentSrc, at: performance.now() };
            return null;
        }
        if (performance.now() - candidate.at < 2000) return null;
        if (!start) return "retry-ready";
        reset();
        video.play().catch(() => {});
        return null;
    }

    reset();
    if (start) return null;
    let resumed = false;
    if (!video.paused && seekableAtTarget()) {
        if (Math.abs(video.currentTime - target) > 1) video.currentTime = target;
        resumed = true;
    }
    return {
        position: video.currentTime, duration: video.duration,
        paused: video.paused, ended: video.ended, resumed
    };
})
