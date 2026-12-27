import WebKit

@MainActor
final class TubiPlayerPresentation: NSObject, WKScriptMessageHandler {
    private static let channel = "tubiDeskPresentation"
    weak var browser: TubiBrowser?

    static var script: WKUserScript {
        WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)
    }

    func register(in controller: WKUserContentController) {
        controller.add(self, contentWorld: .defaultClient, name: Self.channel)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let browser, message.webView === browser.webView, message.frameInfo.isMainFrame,
              let origin = message.frameInfo.request.url, TubiSite.isTubiURL(origin),
              let event = message.body as? String else { return }
        switch event {
        case "theatre": Task { await browser.toggleTheatre() }
        case "fullScreen": Task { await browser.togglePlayerFullScreen() }
        case "exit": Task { await browser.exitPlayerPresentation() }
        case "floatingUnavailable": Task { await browser.restoreUnavailableFloatingPlayer() }
        case "pip": Task { await browser.togglePictureInPicture() }
        case "pipOn": browser.updatePictureInPicture(true)
        case "pipOff": browser.updatePictureInPicture(false)
        default: break
        }
    }

    private static let controlLabels: String = {
        let labels = [
            "enterTheatre": String(localized: "Enter Theatre Mode"),
            "exitTheatre": String(localized: "Exit Theatre Mode"),
            "enterFullScreen": String(localized: "Enter Full Screen Video"),
            "exitFullScreen": String(localized: "Exit Full Screen Video"),
            "enterPiP": String(localized: "Enter Picture in Picture"),
            "exitPiP": String(localized: "Exit Picture in Picture"),
            "restore": String(localized: "Restore Window"),
        ]
        return (try? JSONEncoder().encode(labels)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }()

    static let source = #"""
    (() => {
        if (location.protocol !== "https:" || location.port ||
            !["tubitv.com", "www.tubitv.com"].includes(location.hostname)) return;
        const notify = event => window.webkit?.messageHandlers?.\#(channel)?.postMessage(event);
        const area = video => {
            const bounds = video.getBoundingClientRect();
            return bounds.width * bounds.height;
        };
        const inPiP = video => video && (video.webkitPresentationMode === "picture-in-picture" || document.pictureInPictureElement === video);
        const videos = () => Array.from(document.querySelectorAll("video"));
        const currentVideo = () => videos().find(inPiP) || videos().filter(video => area(video) > 0)
            .sort((first, second) => Number(first.paused) - Number(second.paused) || area(second) - area(first))[0];
        const player = () => currentVideo()?.closest("section");

        let layout = "browsing";
        let stagedVideo = null;
        let unavailableTimer = null;
        let exitFullScreenLabel = "";
        let stage = null;
        let layers = [];
        let style = null;
        let fullScreenLabel = null;
        const labels = \#(controlLabels);
        const buttonSelector = "button, [role='button']";
        const presentationAction = button => {
            // The icon identifies the command even if the site supplies a stale or missing label.
            const icon = button.querySelector("svg[data-test-id]")?.getAttribute("data-test-id");
            switch (icon) {
                case "icons-fullscreen-enter": case "icons-fullscreen-exit": return "fullScreen";
                case "icons-scale-up": case "icons-scale-down": return "theatre";
            }
            if (button.querySelector("svg[viewBox='0 0 24 24'] path[d='M4 9V7a3 3 0 0 1 3-3h12a3 3 0 0 1 3 3v8a3 3 0 0 1-3 3h-3']")) return "pip";
            if (icon) return null;
            if (fullScreenLabel?.button === button) return "fullScreen";
            const title = button === hoveredButton && hoverLabel ? hoverLabel.previous : button.getAttribute("title");
            const label = button.getAttribute("aria-label") || title || "";
            if (/^(?:enter |exit )?full[ -]?screen\b/i.test(label)) return "fullScreen";
            if (/^(?:enter |exit |toggle )?picture[ -]in[ -]picture\b/i.test(label)) return "pip";
            return null;
        };
        const playerButton = event => {
            const button = event.composedPath().find(node => node instanceof Element && node.matches(buttonSelector));
            return button && player()?.contains(button) ? button : null;
        };

        const installFullScreenIconStyle = () => {
            const iconStyle = document.createElement("style");
            // WebKit shows the SVG title on hover. Let the labelled button receive the pointer over its icon.
            iconStyle.textContent = `
                :is(button, [role="button"])[aria-label]
                    :is(svg[data-test-id="icons-fullscreen-enter"], svg[data-test-id="icons-fullscreen-exit"]) {
                    pointer-events: none !important;
                }
            `;
            document.head.append(iconStyle);
        };
        if (document.head) installFullScreenIconStyle();
        else addEventListener("DOMContentLoaded", installFullScreenIconStyle, { once: true });

        let hoveredButton = null;
        let hoverLabel = null;
        let tooltipLabel = null;
        const restoreLabel = (element, attribute, saved) => {
            if (saved.previous === null) element.removeAttribute(attribute);
            else element.setAttribute(attribute, saved.previous);
        };
        const restoreTooltip = () => {
            if (tooltipLabel && tooltipLabel.text.nodeValue === tooltipLabel.value) {
                tooltipLabel.text.nodeValue = tooltipLabel.previous;
            }
            tooltipLabel = null;
        };
        const clearHover = () => {
            hoverObserver.disconnect();
            restoreTooltip();
            if (hoverLabel && hoveredButton.getAttribute("title") === hoverLabel.value) {
                restoreLabel(hoveredButton, "title", hoverLabel);
            }
            hoverLabel = null;
            hoveredButton = null;
        };
        const updateHover = () => {
            if (!hoveredButton) return;
            if (!hoveredButton.isConnected || !player()?.contains(hoveredButton)) { clearHover(); return; }
            const action = presentationAction(hoveredButton);
            const label = action === "fullScreen" ? labels[layout === "fullScreen" ? "exitFullScreen" : "enterFullScreen"]
                : action === "theatre" ? labels[layout === "theatre" ? "exitTheatre" : "enterTheatre"]
                : action === "pip" ? labels[layout === "floating" ? "restore" : inPiP(currentVideo()) ? "exitPiP" : "enterPiP"]
                : null;
            if (!label) { clearHover(); return; }

            // Keep the site tooltip belonging to this button in sync. Some player variants use a title instead.
            const tooltip = (hoveredButton.getAttribute("aria-describedby") || "").split(/\s+/)
                .filter(Boolean).map(id => document.getElementById(id))
                .find(element => element?.getAttribute("role") === "tooltip");
            const walker = tooltip && document.createTreeWalker(tooltip, NodeFilter.SHOW_TEXT);
            const text = walker?.nextNode();
            if (tooltipLabel?.text !== text) restoreTooltip();
            if (text && !walker.nextNode() && text.nodeValue !== label) {
                const previous = tooltipLabel?.previous ?? text.nodeValue;
                tooltipLabel = { text, previous, value: label };
                text.nodeValue = label;
            }
            const title = hoveredButton.getAttribute("title");
            if (title !== null && title !== label) {
                hoverLabel = { previous: hoverLabel?.previous ?? title, value: label };
                hoveredButton.setAttribute("title", label);
            }
        };
        const hoverObserver = new MutationObserver(updateHover);
        const updateFullScreenLabel = layout => {
            if (fullScreenLabel && (layout !== "fullScreen" || !stage?.contains(fullScreenLabel.button))) {
                restoreLabel(fullScreenLabel.button, "aria-label", fullScreenLabel);
                fullScreenLabel = null;
            }
            if (fullScreenLabel || layout !== "fullScreen" || !exitFullScreenLabel) return;
            const button = Array.from(stage?.querySelectorAll(buttonSelector) || []).find(button =>
                presentationAction(button) === "fullScreen");
            if (button) {
                fullScreenLabel = { button, previous: button.getAttribute("aria-label") };
                button.setAttribute("aria-label", exitFullScreenLabel);
            }
        };
        const clearStage = () => {
            updateFullScreenLabel("browsing");
            stage?.removeAttribute("data-tubi-desk-stage");
            for (const layer of layers) layer.removeAttribute("data-tubi-desk-layer");
            layers = [];
            stage = null;
            stagedVideo = null;
            document.documentElement?.removeAttribute("data-tubi-desk-expanded");
            resizeObserver.disconnect();
        };
        const setStage = (video, stageLayout = layout) => {
            const player = video?.closest("section");
            if (!player) return false;
            clearStage();
            stage = player;
            stagedVideo = video;
            for (let layer = video.parentElement; layer && layer !== player; layer = layer.parentElement) {
                layer.setAttribute("data-tubi-desk-layer", "");
                layers.push(layer);
            }
            player.setAttribute("data-tubi-desk-stage", "");
            document.documentElement.setAttribute("data-tubi-desk-expanded", stageLayout);
            resizeObserver.observe(video);
            updateFullScreenLabel(layout);
            return true;
        };

        const cancelUnavailableTimer = () => {
            if (unavailableTimer !== null) clearTimeout(unavailableTimer);
            unavailableTimer = null;
        };
        const stageIsCurrent = () => stage?.isConnected && stagedVideo?.isConnected &&
            stagedVideo.parentElement === (layers[0] ?? stage) &&
            layers.every((layer, index) => layer.parentElement === (layers[index + 1] ?? stage));
        const stageHasVisibleVideo = () => stageIsCurrent() && area(stagedVideo) > 0;
        const refreshStage = () => {
            if (layout === "browsing" || stageHasVisibleVideo()) return;
            if (setStage(currentVideo())) {
                cancelUnavailableTimer();
                return;
            }
            clearStage();
            if (layout !== "floating" || unavailableTimer !== null) return;
            // Give Tubi time to replace the player before returning to the regular page.
            unavailableTimer = setTimeout(() => {
                unavailableTimer = null;
                if (layout === "floating" && !stageHasVisibleVideo() && !setStage(currentVideo())) {
                    notify("floatingUnavailable");
                }
            }, 1500);
        };
        const observer = new MutationObserver(() => {
            if (!stageIsCurrent()) refreshStage();
            updateFullScreenLabel(layout);
        });
        const resizeObserver = new ResizeObserver(refreshStage);

        const expand = (nextLayout, exitLabel) => {
            if (nextLayout === "browsing") {
                layout = nextLayout;
                observer.disconnect();
                cancelUnavailableTimer();
                clearStage();
                style?.remove();
                style = null;
                updateHover();
                return true;
            }
            if (!document.head) return false;
            if (stageIsCurrent()) {
                document.documentElement.setAttribute("data-tubi-desk-expanded", nextLayout);
            } else if (!setStage(currentVideo(), nextLayout)) {
                return false;
            }
            layout = nextLayout;
            exitFullScreenLabel = exitLabel;
            updateFullScreenLabel(layout);
            updateHover();
            if (style) return true;
            style = document.createElement("style");
            style.textContent = `
                html[data-tubi-desk-expanded] { overflow: hidden !important; background: #000 !important; }
                /* Raise the Theatre stage's stacking layers and preserve Tubi's advert layout. */
                html[data-tubi-desk-expanded="theatre"] body :has([data-tubi-desk-stage]) {
                    z-index: 2147483646 !important;
                }
                html[data-tubi-desk-expanded="fullScreen"]
                    :is(body, body :has([data-tubi-desk-stage])) > :not([data-tubi-desk-stage], :has([data-tubi-desk-stage])) {
                    display: none !important;
                }
                html[data-tubi-desk-expanded="floating"]
                    nav:has(svg[data-test-id="icons-menu"]):not([data-tubi-desk-stage] *, :has([data-tubi-desk-stage])) {
                    display: none !important;
                }
                [data-tubi-desk-stage] {
                    position: fixed !important; inset: 0 !important; z-index: 2147483646 !important;
                    width: 100% !important; height: 100% !important; max-width: none !important;
                    max-height: none !important; margin: 0 !important; padding: 0 !important;
                    box-sizing: border-box !important; background: #000 !important;
                }
                [data-tubi-desk-layer] { width: 100% !important; height: 100% !important; max-width: none !important; max-height: none !important; }
                [data-tubi-desk-stage] video { width: 100% !important; height: 100% !important; object-fit: contain !important; }
            `;
            document.head.append(style);
            observer.observe(document.documentElement, { childList: true, subtree: true });
            return true;
        };

        const canUseWebKitPiP = video => typeof video?.webkitSetPresentationMode === "function" &&
            video.webkitSupportsPresentationMode?.("picture-in-picture");
        const setWebKitPiP = async (video, entering) => {
            video.webkitSetPresentationMode(entering ? "picture-in-picture" : "inline");
            for (let attempt = 0; attempt < 20; attempt++) {
                if (inPiP(video) === entering) return entering ? "open" : "closed";
                await new Promise(resolve => setTimeout(resolve, 100));
            }
            return "unavailable";
        };
        const togglePiP = async () => {
            const video = currentVideo();
            if (!video) return "noVideo";
            try {
                if (inPiP(video)) {
                    if (document.pictureInPictureElement === video && typeof document.exitPictureInPicture === "function") {
                        await document.exitPictureInPicture();
                        return "closed";
                    }
                    if (typeof video.webkitSetPresentationMode === "function") return await setWebKitPiP(video, false);
                    return "unavailable";
                }
                if (video.disablePictureInPicture) return "disabled";

                if (document.pictureInPictureEnabled && typeof video.requestPictureInPicture === "function") {
                    try {
                        await video.requestPictureInPicture();
                        if (inPiP(video)) return "open";
                    } catch (error) {
                        if (error.name === "SecurityError") return "disabled";
                    }
                }
                if (canUseWebKitPiP(video)) return await setWebKitPiP(video, true);
            } catch (error) {
                if (error.name === "SecurityError") return "disabled";
            }
            return "unavailable";
        };

        const intercept = event => {
            event.preventDefault();
            event.stopImmediatePropagation();
        };
        const fullScreen = event => {
            if (!player()) return;
            intercept(event);
            notify("fullScreen");
        };
        addEventListener("click", event => {
            if (!event.isTrusted || event.button !== 0) return;
            const button = playerButton(event);
            if (!button) return;
            const action = presentationAction(button);
            if (!action) return;
            intercept(event);
            notify(action);
        }, true);
        addEventListener("pointerover", event => {
            const button = playerButton(event);
            if (button === hoveredButton) return;
            clearHover();
            if (!button || !presentationAction(button)) return;
            hoveredButton = button;
            hoverObserver.observe(document.documentElement, {
                subtree: true, childList: true, characterData: true, attributes: true, attributeFilter: ["aria-describedby"]
            });
            updateHover();
        }, true);
        addEventListener("pointerout", event => {
            if (hoveredButton && (event.relatedTarget instanceof Node && hoveredButton.contains(event.relatedTarget))) return;
            clearHover();
        }, true);
        addEventListener("keydown", event => {
            if (!event.isTrusted || event.metaKey || event.ctrlKey || event.altKey || event.repeat) return;
            const target = event.target;
            if (target instanceof Element && (target.isContentEditable || target.closest("input, textarea, select, [role='textbox']"))) return;
            if (event.key === "Escape" && layout !== "browsing") { intercept(event); notify("exit"); }
            if (event.key.toLowerCase() === "f") fullScreen(event);
            if (event.key.toLowerCase() === "t" && player()) { intercept(event); notify("theatre"); }
        }, true);

        const reportPiP = event => {
            updateHover();
            notify(inPiP(event.target) ? "pipOn" : "pipOff");
        };
        addEventListener("webkitpresentationmodechanged", reportPiP, true);
        addEventListener("enterpictureinpicture", reportPiP, true);
        addEventListener("leavepictureinpicture", reportPiP, true);
        globalThis.tubiDeskPresentation = Object.freeze({ expand, togglePiP });
    })();
    """#
}
