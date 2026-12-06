import Foundation
import JavaScriptCore
import Testing
@testable import TubiDesk

@MainActor
struct TubiMyListTests {
    @Test
    func onlyTrustedAddToMyListActivationsOnMoviePagesNotifyTheApp() throws {
        let context = try #require(JSContext())
        context.evaluateScript("""
            class Element {
                constructor(label, disabled, share) { this.label = label; this.disabled = disabled; this.share = share; }
                matches(selector) { return selector.startsWith("button") || this.disabled; }
                getAttribute(name) { return name === "aria-label" ? this.label : null; }
                closest() {
                    return { querySelector: () => this.share && { getAttribute: () => this.share } };
                }
            }
            const location = {
                protocol: "https:", port: "", hostname: "tubitv.com",
                pathname: "/en-gb/movies/100048003/black-friday",
                get href() { return "https://tubitv.com" + this.pathname; },
            };
            const events = [];
            const window = { webkit: { messageHandlers: { tubiDeskMyList: { postMessage: url => events.push(url) } } } };
            let onClick;
            function addEventListener(type, handler, capture) { if (type === "click" && capture) onClick = handler; }
            function click(label, options = {}) {
                const event = { isTrusted: true, button: 0, share: "Share", ...options };
                event.composedPath = () => [{}, new Element(label, event.disabled ?? false, event.share)];
                onClick(event);
            }
            """)
        context.evaluateScript(TubiMyListBridge.source)
        context.evaluateScript("""
            click("Remove from My List");
            click("Add to My List", { isTrusted: false });
            click("Add to My List", { disabled: true });
            click("Add to My List", { button: 2 });
            click("Add to My List", { metaKey: true });
            click("Add to My List", { share: null });
            location.pathname = "/series/300000001/example";
            click("Add to My List");
            """)
        #expect(context.evaluateScript("events.length")?.toInt32() == 0)
        context.evaluateScript("""
            location.pathname = "/en-gb/movies/100048003/black-friday";
            click("Add to My List");
            location.pathname = "/es-mx/movies/42/ejemplo";
            click("Agregar a Mi Lista", { share: "Compartir" });
            location.pathname = "/fr-ca/movies/43/exemple";
            click("Ajouter à Ma liste", { share: "Partager" });
            """)
        #expect(context.evaluateScript("events")?.toArray() as? [String] == [
            "https://tubitv.com/en-gb/movies/100048003/black-friday",
            "https://tubitv.com/es-mx/movies/42/ejemplo",
            "https://tubitv.com/fr-ca/movies/43/exemple",
        ])
        #expect(context.exception == nil)
    }

    @Test
    func theBridgeAcceptsOnlyTheCurrentTubiMovie() throws {
        let page = try #require(URL(string: "https://tubitv.com/en-gb/movies/100048003/black-friday"))
        let queryVariant = try #require(URL(string: page.absoluteString + "?source=list"))
        let otherFilm = try #require(URL(string: "https://tubitv.com/en-gb/movies/100005510/black-friday"))
        let series = try #require(URL(string: "https://tubitv.com/series/300000001/example"))
        let external = try #require(URL(string: "https://tubitv.com.example.com/en-gb/movies/100048003/black-friday"))

        #expect(TubiMyListBridge.movie(for: queryVariant, currentURL: page)?.id == "movies/100048003")
        #expect(TubiMyListBridge.movie(for: otherFilm, currentURL: page) == nil)
        #expect(TubiMyListBridge.movie(for: external, currentURL: page) == nil)
        #expect(TubiMyListBridge.movie(for: series, currentURL: series) == nil)
        #expect(TubiMyListBridge.movie(for: page, currentURL: nil) == nil)
    }
}
