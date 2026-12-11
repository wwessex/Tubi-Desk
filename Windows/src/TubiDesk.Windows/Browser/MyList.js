(() => {
    if (window !== window.top || location.protocol !== "https:" || location.port ||
        !["tubitv.com", "www.tubitv.com"].includes(location.hostname)) return;

    const addLabels = new Set(["Add to My List", "Agregar a Mi Lista", "Ajouter à Ma liste"]);
    const shareLabels = new Set(["Share", "Compartir", "Partager"]);
    addEventListener("click", event => {
        if (!event.isTrusted || event.button !== 0 || event.metaKey || event.ctrlKey ||
            event.altKey || event.shiftKey ||
            !/^\/(?:[a-z]{2}-[a-z]{2}\/)?movies\/[0-9]+(?:\/|$)/.test(location.pathname)) return;
        const button = event.composedPath().find(element =>
            element instanceof Element && element.matches("button, [role='button']"));
        if (!button || button.matches(":disabled, [aria-disabled='true']") ||
            !addLabels.has(button.getAttribute("aria-label"))) return;
        // Recommendation cards also have a list button. Only the title action row includes Share.
        const share = button.closest("div")?.querySelector("button[aria-haspopup='dialog'][aria-label]");
        if (!shareLabels.has(share?.getAttribute("aria-label"))) return;
        window.chrome.webview.postMessage({ kind: "myList", nonce: TOKEN, address: location.href });
    }, true);
})();
