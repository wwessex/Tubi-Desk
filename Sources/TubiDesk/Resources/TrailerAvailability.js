((titleID) => {
    if (typeof titleID !== "string") return false;
    const title = /^\/(?:[a-z]{2}-[a-z]{2}\/)?movies\/([1-9][0-9]*)(?:\/|$)/;
    const matchesTitle = url => url?.protocol === "https:" && !url.port &&
        ["tubitv.com", "www.tubitv.com"].includes(url.hostname) && title.exec(url.pathname)?.[1] === titleID;
    const canonical = document.querySelector('link[rel="canonical"]')?.href;
    if (!matchesTitle(location) || !canonical || !matchesTitle(new URL(canonical))) return false;

    // Tubi renders this badge on the title itself. A synopsis, recommendation or
    // paused/absent video is insufficient evidence that the trailer is unavailable.
    const unavailable = new Set(["content unavailable", "contenu indisponible", "contenido no disponible"]);
    return Array.from(document.querySelectorAll(".web-attributes__badges > *")).some(badge =>
        badge.getClientRects().length > 0 && getComputedStyle(badge).visibility === "visible" &&
        unavailable.has(badge.innerText.trim().replace(/\s+/g, " ").toLowerCase()));
})
