import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let colourSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func colour(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 255) / 255,
        green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255,
        alpha: alpha
    )
}

func gradient(_ colours: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: colourSpace, colors: colours as CFArray, locations: nil)!
}

func tile(_ box: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawIcon(pixels: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: colourSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)

    let shell = tile(CGRect(x: 89, y: 89, width: 846, height: 846), radius: 192)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -15), blur: 38, color: colour(0x06040e, alpha: 0.55))
    context.setFillColor(colour(0x211627))
    context.addPath(shell)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(shell)
    context.clip()
    context.drawLinearGradient(
        gradient([colour(0x372445), colour(0x181123), colour(0x100d1a)]),
        start: CGPoint(x: 220, y: 980), end: CGPoint(x: 770, y: 60),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.drawRadialGradient(
        gradient([colour(0xa56dd2, alpha: 0.40), colour(0xa56dd2, alpha: 0)]),
        startCenter: CGPoint(x: 300, y: 765), startRadius: 0,
        endCenter: CGPoint(x: 300, y: 765), endRadius: 580, options: []
    )
    context.setStrokeColor(colour(0xefd1ff, alpha: 0.24))
    context.setLineWidth(12)
    context.addPath(shell)
    context.strokePath()
    context.restoreGState()

    let screen = tile(CGRect(x: 229, y: 293, width: 566, height: 438), radius: 100)
    context.saveGState()
    context.addPath(screen)
    context.clip()
    context.drawLinearGradient(
        gradient([colour(0x120b1d), colour(0x2d1a39)]),
        start: CGPoint(x: 320, y: 731), end: CGPoint(x: 747, y: 293),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()
    context.saveGState()
    context.setLineWidth(30)
    context.addPath(screen)
    context.replacePathWithStrokedPath()
    context.clip()
    context.drawLinearGradient(
        gradient([colour(0xddbaf3), colour(0x766087), colour(0x4d355d)]),
        start: CGPoint(x: 230, y: 750), end: CGPoint(x: 805, y: 275),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()

    let play = CGMutablePath()
    play.move(to: CGPoint(x: 441, y: 600))
    play.addQuadCurve(to: CGPoint(x: 470, y: 617), control: CGPoint(x: 441, y: 633))
    play.addLine(to: CGPoint(x: 616, y: 532))
    play.addQuadCurve(to: CGPoint(x: 616, y: 492), control: CGPoint(x: 650, y: 512))
    play.addLine(to: CGPoint(x: 470, y: 407))
    play.addQuadCurve(to: CGPoint(x: 441, y: 424), control: CGPoint(x: 441, y: 391))
    play.closeSubpath()

    context.saveGState()
    context.setShadow(offset: .zero, blur: 48, color: colour(0xf6b671, alpha: 0.35))
    context.setFillColor(colour(0xf6b671))
    context.addPath(play)
    context.fillPath()
    context.restoreGState()
    context.addPath(play)
    context.clip()
    context.drawLinearGradient(
        gradient([colour(0xffdf9e), colour(0xf2a568)]),
        start: CGPoint(x: 453, y: 625), end: CGPoint(x: 600, y: 416),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    return context.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw CocoaError(.fileWriteUnknown)
    }
}

let iconSet = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for size in [16, 32, 128, 256, 512] {
    try writePNG(drawIcon(pixels: size), to: iconSet.appendingPathComponent("icon_\(size)x\(size).png"))
    try writePNG(drawIcon(pixels: size * 2), to: iconSet.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
