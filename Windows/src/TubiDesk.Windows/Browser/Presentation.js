// Change layout around the site's existing video and controls. Keep the video node in place.
(mode => {
    if (location.protocol !== "https:" || location.port ||
        !["tubitv.com", "www.tubitv.com"].includes(location.hostname)) return false;
    const marker = "data-tubi-desk-stage";
    const isDirectLiveChannel = () => mode === "theatre" &&
        /^\/(?:[a-z]{2}-[a-z]{2}\/)?live\/[0-9]+(?:\/|$)/i.test(location.pathname);
    const findStage = () => {
        const live = isDirectLiveChannel();
        // The live controls layer is a sibling of the video, even when the controls have faded out.
        const videos = Array.from(document.querySelectorAll(live ? "main div > video:has(~ div)" : "section video"))
            .filter(video => video.getBoundingClientRect().width > 0);
        const active = videos.filter(video => !video.paused);
        const video = active.length === 1 ? active[0] : videos.length === 1 ? videos[0] : null;
        return (live ? video?.parentElement : video?.closest("section")) ?? null;
    };
    // Check the requested mode before dismantling the active presentation.
    let stage = mode === "browsing" ? null : findStage();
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
            if (stage?.isConnected && stage.matches(isDirectLiveChannel() ? "main div" : "section") &&
                stage.querySelector("video")) return;
            stage?.removeAttribute(marker);
            stage = findStage();
            if (stage) {
                stage.setAttribute(marker, mode);
                delete style.dataset.stageMissingSince;
            } else {
                style.dataset.stageMissingSince ??= performance.now();
            }
        };
        const observer = new MutationObserver(refreshStage);
        observer.observe(document.documentElement, { childList: true, subtree: true });
        document.addEventListener("loadedmetadata", refreshStage, true);
        style.stopTrackingStage = () => {
            observer.disconnect();
            document.removeEventListener("loadedmetadata", refreshStage, true);
            stage?.removeAttribute(marker);
        };
    }
    return true;
})
