// Change layout around the site's existing video and controls. Keep the video node in place.
(mode => {
    if (location.protocol !== "https:" || location.port ||
        !["tubitv.com", "www.tubitv.com"].includes(location.hostname)) return false;
    const marker = "data-tubi-desk-stage";
    document.querySelectorAll("[" + marker + "]").forEach(node => node.removeAttribute(marker));
    document.getElementById("tubi-desk-stage-style")?.remove();
    if (mode === "browsing") return true;
    const films = Array.from(document.querySelectorAll("section video"))
        .filter(video => video.getBoundingClientRect().width > 0);
    const active = films.filter(video => !video.paused);
    const video = active.length === 1 ? active[0] : films.length === 1 ? films[0] : null;
    const stage = video?.closest("section");
    if (!stage || !stage.parentElement) return false;

    stage.setAttribute(marker, mode);
    const style = document.createElement("style");
    style.id = "tubi-desk-stage-style";
    style.textContent = `
        /* Hide branches outside the theatre stage while it is present. */
        :is(body, body *):has([data-tubi-desk-stage="theatre"])
            > :not([data-tubi-desk-stage], :has([data-tubi-desk-stage])) {
            display: none !important;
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
    return true;
})
