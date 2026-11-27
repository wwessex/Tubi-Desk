import AppKit
import SwiftUI

enum DeskTheme {
    static let background = Color(red: 0.052, green: 0.049, blue: 0.075)
    static let surface = Color(red: 0.098, green: 0.091, blue: 0.138)
    static let accent = Color(red: 0.78, green: 0.68, blue: 1)
    static let actionFill = Color(red: 0.36, green: 0.24, blue: 0.63)
    static let border = Color.white.opacity(0.11)
}

enum Artwork: String, CaseIterable {
    case cinema
    case horror
    case thriller
    case scienceFiction = "science-fiction"
    case cultClassics = "cult-classics"

    @MainActor private static let images: [Artwork: NSImage] = {
        let bundle = Bundle.main.url(forResource: "TubiDesk_TubiDesk", withExtension: "bundle")
            .flatMap(Bundle.init(url:)) ?? .module
        return Dictionary(uniqueKeysWithValues: allCases.compactMap { art -> (Artwork, NSImage)? in
            guard let url = bundle.url(forResource: art.rawValue, withExtension: "jpg"),
                  let image = NSImage(contentsOf: url) else { return nil }
            return (art, image)
        })
    }()

    @MainActor var image: NSImage? { Self.images[self] }
}

struct ArtworkImage: View {
    let artwork: Artwork

    var body: some View {
        GeometryReader { geometry in
            if let image = artwork.image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
            }
        }
        .accessibilityHidden(true)
    }
}
