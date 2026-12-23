import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift generate_icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let s = CGFloat(size)
    let inset = s * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: s * 0.19, yRadius: s * 0.19)

    // Deep slate-indigo gradient backdrop
    cg.saveGState()
    cardPath.addClip()
    let bgColors = [
        NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.22, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.13, green: 0.20, blue: 0.39, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.20, green: 0.36, blue: 0.62, alpha: 1.0).cgColor
    ] as CFArray
    let space = CGColorSpaceCreateDeviceRGB()
    if let grad = CGGradient(colorsSpace: space, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: s, y: s), options: [])
    }

    // Subtle top glow
    let glowColors = [
        NSColor(calibratedRed: 0.38, green: 0.68, blue: 1.0, alpha: 0.35).cgColor,
        NSColor(calibratedRed: 0.38, green: 0.68, blue: 1.0, alpha: 0.0).cgColor
    ] as CFArray
    if let glow = CGGradient(colorsSpace: space, colors: glowColors, locations: [0.0, 1.0]) {
        cg.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: s * 0.5, y: s * 0.68),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.5, y: s * 0.68),
            endRadius: s * 0.48,
            options: []
        )
    }
    cg.restoreGState()

    // Crisp rim stroke
    NSColor.white.withAlphaComponent(0.18).setStroke()
    cardPath.lineWidth = max(1, s * 0.012)
    cardPath.stroke()

    // Monitor stand
    let standW = s * 0.16
    let standH = s * 0.09
    let standRect = CGRect(x: (s - standW) / 2, y: s * 0.24, width: standW, height: standH)
    NSColor.white.withAlphaComponent(0.88).setFill()
    NSBezierPath(roundedRect: standRect, xRadius: s * 0.015, yRadius: s * 0.015).fill()

    let baseW = s * 0.30
    let baseH = s * 0.032
    let baseRect = CGRect(x: (s - baseW) / 2, y: s * 0.22, width: baseW, height: baseH)
    NSBezierPath(roundedRect: baseRect, xRadius: s * 0.016, yRadius: s * 0.016).fill()

    // Monitor outer bezel
    let bezelW = s * 0.64
    let bezelH = s * 0.44
    let bezelRect = CGRect(x: (s - bezelW) / 2, y: s * 0.33, width: bezelW, height: bezelH)
    let bezelPath = NSBezierPath(roundedRect: bezelRect, xRadius: s * 0.045, yRadius: s * 0.045)
    NSColor(calibratedWhite: 0.96, alpha: 0.95).setFill()
    bezelPath.fill()

    // Inner glowing screen
    let pad = s * 0.032
    let screenRect = bezelRect.insetBy(dx: pad, dy: pad)
    let screenPath = NSBezierPath(roundedRect: screenRect, xRadius: s * 0.024, yRadius: s * 0.024)
    cg.saveGState()
    screenPath.addClip()
    let screenColors = [
        NSColor(calibratedRed: 0.10, green: 0.45, blue: 0.88, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.28, green: 0.78, blue: 0.98, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 1.00, green: 0.86, blue: 0.48, alpha: 1.0).cgColor
    ] as CFArray
    if let sGrad = CGGradient(colorsSpace: space, colors: screenColors, locations: [0.0, 0.58, 1.0]) {
        cg.drawLinearGradient(
            sGrad,
            start: CGPoint(x: screenRect.minX, y: screenRect.minY),
            end: CGPoint(x: screenRect.maxX, y: screenRect.maxY),
            options: []
        )
    }
    cg.restoreGState()

    // Brightness sun accent in center of screen
    let sunR = s * 0.068
    let sunCenter = CGPoint(x: screenRect.midX, y: screenRect.midY)
    let sunRect = CGRect(x: sunCenter.x - sunR, y: sunCenter.y - sunR, width: sunR * 2, height: sunR * 2)
    NSColor.white.withAlphaComponent(0.95).setFill()
    NSBezierPath(ovalIn: sunRect).fill()

    // Rays
    NSColor.white.withAlphaComponent(0.90).setStroke()
    let rayPath = NSBezierPath()
    rayPath.lineWidth = max(1, s * 0.018)
    rayPath.lineCapStyle = .round
    for i in 0..<8 {
        let angle = CGFloat(i) * (.pi / 4.0)
        let r1 = sunR * 1.42
        let r2 = sunR * 1.92
        rayPath.move(to: CGPoint(x: sunCenter.x + cos(angle) * r1, y: sunCenter.y + sin(angle) * r1))
        rayPath.line(to: CGPoint(x: sunCenter.x + cos(angle) * r2, y: sunCenter.y + sin(angle) * r2))
    }
    rayPath.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (name, px) in specs {
    if let data = renderIcon(size: px) {
        try data.write(to: iconsetURL.appendingPathComponent(name))
    }
}
print("Generated iconset at \(iconsetURL.path)")
