import AppKit

let iconset = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height),
           cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func fill(_ path: CGPath, with paint: CGColor, in context: CGContext) {
    context.addPath(path)
    context.setFillColor(paint)
    context.fillPath()
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let background = CGGradient(colorsSpace: space, colors: [color(0x26395A), color(0x10172A)] as CFArray,
                            locations: [0, 1])!

func draw(_ context: CGContext) {
    let body = rounded(64, 64, 896, 896, 200)
    context.saveGState()
    context.addPath(body)
    context.clip()
    context.drawLinearGradient(background, start: CGPoint(x: 206, y: 950),
                               end: CGPoint(x: 813, y: 104), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()

    let shelf = rounded(171, 306, 682, 369, 112)
    fill(shelf, with: color(0x43577B), in: context)
    fill(rounded(179, 314, 666, 353, 104), with: color(0x202E47), in: context)

    for (x, hex) in [(CGFloat(226), UInt32(0x6489D5)), (426, 0x82B9FF), (626, 0xBA9EF1)] {
        fill(rounded(x, 438, 172, 169, 43), with: color(hex), in: context)
        fill(rounded(x + 13, 560, 146, 33, 16), with: color(0xFFFFFF, alpha: 0.18), in: context)
    }

    let center = CGPoint(x: 512, y: 371)
    let glow = CGGradient(colorsSpace: space, colors: [color(0x57EAC8, alpha: 0.9),
                                                       color(0x57EAC8, alpha: 0)] as CFArray,
                          locations: [0, 1])!
    context.drawRadialGradient(glow, startCenter: center, startRadius: 24, endCenter: center,
                               endRadius: 77, options: [.drawsBeforeStartLocation])
    context.setFillColor(color(0x83FFE2))
    context.fillEllipse(in: CGRect(x: center.x - 29, y: center.y - 29, width: 58, height: 58))
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        draw(context)
        let data = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        let suffix = scale == 2 ? "@2x" : ""
        try data.write(to: iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
