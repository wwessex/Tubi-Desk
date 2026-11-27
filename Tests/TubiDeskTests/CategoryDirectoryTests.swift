import Foundation
import Testing
@testable import TubiDesk

struct CategoryDirectoryTests {
    @Test
    func extractsRegionalGroupsAndDeduplicatesResponsiveMarkup() throws {
        let html = """
        <html><body><nav><a href="/category/header">Site navigation</a></nav><main>
          <section><h2>Genres</h2><a href="/en-gb/category/sci_fi">Sci-fi &amp; Fantasy</a></section>
          <section><div><h2>Genres</h2></div>
            <a href="/en-gb/category/sci_fi#mobile">Duplicate</a>
            <a href="/category/horror">Horror</a>
            <a href="https://example.com/category/fake">External</a>
            <a href="/movies/123/example">Movie</a>
          </section>
          <section><h2>Hubs</h2><a href="/en-gb/hubs/cinema">Cinema</a></section>
        </main></body></html>
        """
        let sections = TubiCategorySection.parse(Data(html.utf8), relativeTo: TubiSite.categories)
        #expect(sections.map(\.title) == ["Genres", "Hubs"])
        #expect(sections.flatMap(\.items).map(\.title) == ["Sci-fi & Fantasy", "Horror", "Cinema"])
        #expect(sections.first?.items.first?.url.path() == "/en-gb/category/sci_fi")
    }
}
