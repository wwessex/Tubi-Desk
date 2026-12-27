// Change layout around the site's existing video and controls. Keep the video node in place.
(mode => {
    if (location.protocol !== "https:" || location.port ||
        !["tubitv.com", "www.tubitv.com"].includes(location.hostname)) return false;
    const marker = "data-tubi-desk-stage";
    const isDirectLiveChannel = () => mode === "theatre" &&
        /^\/(?:[a-z]{2}-[a-z]{2}\/)?live\/[0-9]+(?:\/|$)/i.test(location.pathname);
    const stageFor = video => (isDirectLiveChannel() ? video?.parentElement : video?.closest("section")) ?? null;
    const isPresentable = video => {
        const { width, height } = video.getBoundingClientRect();
        if (width <= 0) return false;
        if (mode !== "theatre") return true;
        if (height <= 0 || getComputedStyle(video).visibility !== "visible") return false;
        // Theatre Mode fades the body while waiting, including any newly mounted replacement.
        for (let layer = video; layer && layer !== document.body; layer = layer.parentElement) {
            if (getComputedStyle(layer).opacity === "0") return false;
        }
        return true;
    };
    const findVideo = () => {
        // The live controls layer is a sibling of the video, even when the controls have faded out.
        const selector = isDirectLiveChannel() ? "main div > video:has(~ div)" : "section video";
        const videos = Array.from(document.querySelectorAll(selector)).filter(isPresentable);
        const active = videos.filter(video => !video.paused);
        return active.length === 1 ? active[0] : videos.length === 1 ? videos[0] : null;
    };
    // Check the requested mode before dismantling the active presentation.
    let video = mode === "browsing" ? null : findVideo();
    let stage = stageFor(video);
    if (mode !== "browsing" && !stage?.parentElement) return false;

    const previousStyle = document.getElementById("tubi-desk-stage-style");
    previousStyle?.stopTrackingStage?.();
    previousStyle?.remove();
    document.querySelectorAll("[" + marker + "]").forEach(node => node.removeAttribute(marker));
    if (!stage) return true;

    stage.setAttribute(marker, mode);
    const style = document.createElement("style");
    style.id = "tubi-desk-stage-style";
    style.dataset.mode = mode;
    style.textContent = `
        html:has(head > #tubi-desk-stage-style[data-mode="theatre"]) {
            background: black !important;
            overflow: hidden !important;
        }
        /* Keep the page hidden while waiting for a replacement player without collapsing its layout. */
        html:has(head > #tubi-desk-stage-style[data-mode="theatre"]):not(:has([data-tubi-desk-stage="theatre"])) body {
            opacity: 0 !important;
        }
        /* Raise the stage's stacking layers and preserve the page layout used by Tubi's advert checks. */
        body :has([data-tubi-desk-stage="theatre"]) {
            z-index: 2147483000 !important;
        }
        [data-tubi-desk-stage] {
            position: fixed !important; inset: 0 !important;
            width: 100vw !important; height: 100vh !important;
            max-width: none !important; max-height: none !important;
            z-index: 2147483000 !important; margin: 0 !important; background: black !important;
        }
        [data-tubi-desk-stage] video {
            width: 100% !important; height: 100% !important; object-fit: contain !important;
        }
    `;
    document.head.append(style);

    if (mode === "theatre") {
        const refreshStage = () => {
            if (video?.isConnected && stage?.isConnected && stage === stageFor(video) &&
                stage.matches(isDirectLiveChannel() ? "main div" : "section") && isPresentable(video)) return;

            const nextVideo = findVideo();
            const nextStage = stageFor(nextVideo);
            if (stage !== nextStage) {
                stage?.removeAttribute(marker);
                stage = nextStage;
                stage?.setAttribute(marker, mode);
            }
            if (video !== nextVideo) {
                resizeObserver.disconnect();
                video = nextVideo;
                if (video) resizeObserver.observe(video);
            }
            if (stage) {
                delete style.dataset.stageMissingSince;
            } else {
                style.dataset.stageMissingSince ??= performance.now();
            }
        };
        const resizeObserver = new ResizeObserver(refreshStage);
        resizeObserver.observe(video);
        const observer = new MutationObserver(refreshStage);
        observer.observe(document.documentElement, { childList: true, subtree: true });
        document.addEventListener("loadedmetadata", refreshStage, true);
        style.theatreStageTimedOut = () => {
            // CSS visibility can change without a DOM mutation or a resize.
            refreshStage();
            const missingSince = style.dataset.stageMissingSince;
            return missingSince !== undefined && performance.now() - Number(missingSince) >= 8000;
        };
        style.stopTrackingStage = () => {
            resizeObserver.disconnect();
            observer.disconnect();
            document.removeEventListener("loadedmetadata", refreshStage, true);
            stage?.removeAttribute(marker);
        };
    }
    return true;
})
