(() => {
    if (window !== window.top || location.protocol !== "https:" || location.port ||
        !["tubitv.com", "www.tubitv.com"].includes(location.hostname)) return;

    const activity = new WeakMap();
    window.__tubiDeskResumeMedia = { activity, candidate: null };
    for (const name of ["play", "playing", "pause"]) {
        addEventListener(name, event => {
            const video = event.target;
            if (video instanceof HTMLVideoElement && video.currentSrc) {
                activity.set(video, { source: video.currentSrc, duration: video.duration });
            }
        }, true);
    }

    const title = path => path.match(/^\/(?:[a-z]{2}-[a-z]{2}\/)?(movies|series|tv-shows)\/([0-9]+)(?:\/|$)/)
        ?.slice(1).join("/");
    const page = () => title(location.pathname) || location.pathname;
    let currentPage = page();
    let playbackAllowed = false;

    const syncPage = () => {
        const nextPage = page();
        if (nextPage !== currentPage) {
            currentPage = nextPage;
            playbackAllowed = false;
        }
    };

    const isPlayControl = path => path.some(element => {
        if (element instanceof HTMLVideoElement) return true;
        if (!(element instanceof Element) || !element.matches("button, [role='button']")) return false;
        const label = element.getAttribute("aria-label") || element.getAttribute("title") || element.textContent || "";
        return /^(?:play|resume|(?:watch|view) trailer|leer|lecture|reprendre|regarder|reproducir|continuar|reanudar|ver)(?:\s|$)/i.test(label.trim());
    });

    const isPlayerSurface = event => {
        const target = event.target;
        if (!title(location.pathname) || !(target instanceof Element) ||
            target.closest("a, button, input, [role='button'], [role='slider'], [role='menuitem']")) return false;
        const video = target.closest("section")?.querySelector("video");
        if (!video) return false;
        const rect = video.getBoundingClientRect();
        return event.clientX >= rect.left && event.clientX < rect.right &&
            event.clientY >= rect.top && event.clientY < rect.bottom;
    };

    const allowPlayerAction = event => {
        if (!event.isTrusted || event.button !== 0 ||
            event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return;
        syncPage();

        const path = event.composedPath();
        const link = path.find(element => element instanceof HTMLAnchorElement && element.hasAttribute("href"));
        if (link && (title(link.pathname) || link.pathname) !== currentPage) {
            playbackAllowed = false;
        } else if (isPlayControl(path) || isPlayerSurface(event)) {
            playbackAllowed = true;
        }
    };

    addEventListener("click", allowPlayerAction, true);
    addEventListener("pagehide", () => { playbackAllowed = false; }, true);

    addEventListener("keydown", event => {
        if (!event.isTrusted || event.defaultPrevented || event.metaKey || event.ctrlKey || event.altKey) return;
        syncPage();
        const target = event.target;
        if (target instanceof Element && (target.isContentEditable || target.closest("input, textarea, select, [role='textbox']"))) return;
        if ((event.key.toLowerCase() === "k" && title(location.pathname)) ||
            ([" ", "Enter"].includes(event.key) && isPlayControl(event.composedPath()))) {
            playbackAllowed = true;
        }
    }, true);

    const pauseAutomaticPlayback = event => {
        const media = event.target;
        if (!(media instanceof HTMLMediaElement)) return;
        syncPage();
        if ((window.__tubiDeskSuspended || (!window.__tubiDeskAutoplay && !playbackAllowed)) && !media.paused) media.pause();
    };

    addEventListener("play", pauseAutomaticPlayback, true);
    addEventListener("playing", pauseAutomaticPlayback, true);
})();
