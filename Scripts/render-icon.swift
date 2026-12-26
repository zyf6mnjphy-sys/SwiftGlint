import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
}

func sparkle(at center: CGPoint, radius: CGFloat, in context: CGContext) {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 0, y: radius))
    path.addQuadCurve(to: CGPoint(x: radius, y: 0), control: CGPoint(x: radius * 0.14, y: radius * 0.14))
    path.addQuadCurve(to: CGPoint(x: 0, y: -radius), control: CGPoint(x: radius * 0.14, y: -radius * 0.14))
    path.addQuadCurve(to: CGPoint(x: -radius, y: 0), control: CGPoint(x: -radius * 0.14, y: -radius * 0.14))
    path.addQuadCurve(to: CGPoint(x: 0, y: radius), control: CGPoint(x: -radius * 0.14, y: radius * 0.14))
    path.closeSubpath()
    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    context.setLineJoin(.round)
    context.setLineWidth(radius * 0.055)
    context.setFillColor(color(1, 0.98, 0.94))
    context.setStrokeColor(color(1, 0.98, 0.94))
    context.addPath(path)
    context.drawPath(using: .fillStroke)
    context.restoreGState()
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let unit = CGFloat(pixels) / 1024
        context.scaleBy(x: unit, y: unit)
        let tile = CGPath(roundedRect: CGRect(x: 88, y: 91, width: 848, height: 848),
                          cornerWidth: 191, cornerHeight: 191, transform: nil)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -13), blur: 27, color: color(0.15, 0.07, 0.25, 0.48))
        context.setFillColor(color(0.48, 0.26, 0.85))
        context.addPath(tile)
        context.fillPath()
        context.restoreGState()

        context.addPath(tile)
        context.clip()
        let gradient = CGGradient(colorsSpace: space, colors: [
            color(0.98, 0.54, 0.13), color(0.87, 0.30, 0.34), color(0.45, 0.23, 0.84)
        ] as CFArray, locations: [0, 0.48, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 120, y: 180), end: CGPoint(x: 890, y: 840),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.addPath(tile)
        context.setStrokeColor(color(1, 1, 1, 0.28))
        context.setLineWidth(5)
        context.strokePath()
        context.setShadow(offset: CGSize(width: 0, height: -9), blur: 18, color: color(0.46, 0.15, 0.42, 0.24))
        sparkle(at: CGPoint(x: 458, y: 488), radius: 228, in: context)
        sparkle(at: CGPoint(x: 686, y: 695), radius: 97, in: context)
        sparkle(at: CGPoint(x: 674, y: 344), radius: 56, in: context)

        let suffix = scale == 2 ? "@2x" : ""
        let url = output.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(destination) else { fatalError("Could not render \(url.lastPathComponent)") }
    }
}
