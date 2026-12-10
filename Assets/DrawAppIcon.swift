import AppKit
import SwiftUI

let iconset = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func squircle(_ rect: CGRect, radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
}

func fill(_ path: CGPath, with paint: CGColor, in context: CGContext) {
    context.addPath(path)
    context.setFillColor(paint)
    context.fillPath()
}

func stroke(_ path: CGPath, color paint: CGColor, lineWidth: CGFloat, in context: CGContext) {
    context.addPath(path)
    context.setStrokeColor(paint)
    context.setLineWidth(lineWidth)
    context.strokePath()
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let backgroundGradient = CGGradient(
    colorsSpace: space,
    colors: [color(0x273D63), color(0x0F172A)] as CFArray,
    locations: [0, 1]
)!
let shelfGradient = CGGradient(
    colorsSpace: space,
    colors: [color(0x263858, alpha: 0.92), color(0x18243A, alpha: 0.92)] as CFArray,
    locations: [0, 1]
)!

let miniIcons: [(x: CGFloat, topHex: UInt32, bottomHex: UInt32)] = [
    (250, 0x74A2F5, 0x4A74CA),
    (434, 0x9AD2FF, 0x5AA3F5),
    (618, 0xCCAFF9, 0x9676DE)
]

func draw(_ context: CGContext, scaleFactor: CGFloat) {
    // 1. 底板：macOS HIG 标准网格 824x824，圆角 824 * 0.225 = 185.4
    let bodyRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let body = squircle(bodyRect, radius: 185.4)

    // 底部极轻微自然投影（阴影参数需乘以 scaleFactor 以适配不同分辨率）
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -12 * scaleFactor),
        blur: 26 * scaleFactor,
        color: color(0x000000, alpha: 0.30)
    )
    fill(body, with: color(0x0F172A), in: context)
    context.restoreGState()

    // 底板深海蓝渐变 + 内边缘细微高光描边
    context.saveGState()
    context.addPath(body)
    context.clip()
    context.drawLinearGradient(
        backgroundGradient,
        start: CGPoint(x: 240, y: 924),
        end: CGPoint(x: 784, y: 100),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    stroke(body, color: color(0xFFFFFF, alpha: 0.12), lineWidth: 3, in: context)
    context.restoreGState()

    // 2. Dock 托盘：严格居中（中心 512, 512）
    let shelfRect = CGRect(x: 192, y: 338, width: 640, height: 348)
    let shelf = squircle(shelfRect, radius: 104)

    context.saveGState()
    context.addPath(shelf)
    context.clip()
    context.drawLinearGradient(
        shelfGradient,
        start: CGPoint(x: 512, y: 686),
        end: CGPoint(x: 512, y: 338),
        options: []
    )
    context.restoreGState()
    stroke(shelf, color: color(0xFFFFFF, alpha: 0.18), lineWidth: 3.5, in: context)

    // 3. 三个 Dock 小应用图标（柔和渐变 + 轻微底部投影 + 内高光边框）
    for item in miniIcons {
        let iconRect = CGRect(x: item.x, y: 468, width: 156, height: 156)
        let iconPath = squircle(iconRect, radius: 36)

        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -4 * scaleFactor),
            blur: 10 * scaleFactor,
            color: color(0x000000, alpha: 0.28)
        )
        fill(iconPath, with: color(item.bottomHex), in: context)
        context.restoreGState()

        let iconGradient = CGGradient(
            colorsSpace: space,
            colors: [color(item.topHex), color(item.bottomHex)] as CFArray,
            locations: [0, 1]
        )!
        context.saveGState()
        context.addPath(iconPath)
        context.clip()
        context.drawLinearGradient(
            iconGradient,
            start: CGPoint(x: item.x, y: 624),
            end: CGPoint(x: item.x, y: 468),
            options: []
        )
        stroke(iconPath, color: color(0xFFFFFF, alpha: 0.24), lineWidth: 2.5, in: context)
        context.restoreGState()
    }

    // 4. 底部青绿色发光指示灯（位于托盘底 338 与小图标底 468 正中）
    let center = CGPoint(x: 512, y: 403)
    let outerGlow = CGGradient(
        colorsSpace: space,
        colors: [
            color(0x57EAC8, alpha: 0.55),
            color(0x57EAC8, alpha: 0.16),
            color(0x57EAC8, alpha: 0)
        ] as CFArray,
        locations: [0, 0.45, 1]
    )!
    context.drawRadialGradient(
        outerGlow,
        startCenter: center, startRadius: 0,
        endCenter: center, endRadius: 90,
        options: [.drawsBeforeStartLocation]
    )

    let innerGlow = CGGradient(
        colorsSpace: space,
        colors: [color(0x83FFE2, alpha: 0.95), color(0x83FFE2, alpha: 0)] as CFArray,
        locations: [0, 1]
    )!
    context.drawRadialGradient(
        innerGlow,
        startCenter: center, startRadius: 14,
        endCenter: center, endRadius: 46,
        options: [.drawsBeforeStartLocation]
    )

    let dotRect = CGRect(x: center.x - 25, y: center.y - 25, width: 50, height: 50)
    let dotGradient = CGGradient(
        colorsSpace: space,
        colors: [color(0xE4FFF9), color(0x6CF2D1)] as CFArray,
        locations: [0, 1]
    )!
    context.saveGState()
    context.addEllipse(in: dotRect)
    context.clip()
    context.drawRadialGradient(
        dotGradient,
        startCenter: CGPoint(x: center.x, y: center.y + 8), startRadius: 2,
        endCenter: center, endRadius: 26,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let scaleFactor = CGFloat(pixels) / 1024
        let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.scaleBy(x: scaleFactor, y: scaleFactor)
        draw(context, scaleFactor: scaleFactor)
        let data = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        let suffix = scale == 2 ? "@2x" : ""
        try data.write(to: iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
