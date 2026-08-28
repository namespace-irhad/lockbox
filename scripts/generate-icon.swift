import AppKit

let outputDirectory = "macos/Lockbox/Assets.xcassets/AppIcon.appiconset"
let files: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

func rgb(_ hex: UInt32) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: 1
    )
}

func lockMask() -> CGImage {
    let source = NSBitmapImageRep(data: try! Data(
        contentsOf: URL(fileURLWithPath: "scripts/original-icon.png")
    ))!
    let width = source.pixelsWide
    let height = source.pixelsHigh
    var gray = [UInt8](repeating: 0, count: width * height)
    for y in 0..<height {
        for x in 0..<width {
            let color = source.colorAt(x: x, y: y)!
            let alpha = max(0, min(1, (color.redComponent - 0.30) / (0.80 - 0.30)))
            gray[y * width + x] = UInt8(alpha * 255)
        }
    }
    let provider = CGDataProvider(data: Data(gray) as CFData)!
    return CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 8,
        bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: true,
        intent: .defaultIntent
    )!
}

let mask = lockMask()

func draw(size s: CGFloat) {
    let margin = s * 0.098
    let shape = NSRect(x: margin, y: margin, width: s - 2 * margin, height: s - 2 * margin)
    let radius = shape.width * 0.225

    let squircle = NSBezierPath(roundedRect: shape, xRadius: radius, yRadius: radius)
    NSGradient(colors: [rgb(0xF4F6F9), rgb(0xD9DDE3), rgb(0xBFC6CF)])!
        .draw(in: squircle, angle: -90)

    let sheen = NSBezierPath(roundedRect: shape, xRadius: radius, yRadius: radius)
    NSGradient(
        colors: [NSColor.white.withAlphaComponent(0.5), NSColor.white.withAlphaComponent(0)],
        atLocations: [0, 0.45],
        colorSpace: .sRGB
    )!.draw(in: sheen, angle: -70)

    NSColor.white.withAlphaComponent(0.55).setStroke()
    let inner = NSBezierPath(
        roundedRect: shape.insetBy(dx: s * 0.004, dy: s * 0.004),
        xRadius: radius - s * 0.004,
        yRadius: radius - s * 0.004
    )
    inner.lineWidth = s * 0.008
    inner.stroke()

    let context = NSGraphicsContext.current!.cgContext
    context.saveGState()
    let lockScale = shape.width / s
    let lockRect = CGRect(
        x: (s - s * lockScale) / 2,
        y: (s - s * lockScale) / 2,
        width: s * lockScale,
        height: s * lockScale
    )
    context.clip(to: lockRect, mask: mask)
    let gradient = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [rgb(0x46525F).cgColor, rgb(0x232B35).cgColor] as CFArray,
        locations: [0, 1]
    )!
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: s / 2, y: lockRect.maxY),
        end: CGPoint(x: s / 2, y: lockRect.minY),
        options: []
    )
    context.restoreGState()

    context.saveGState()
    let patch = CGRect(
        x: s / 2 - s * 0.06,
        y: s * 0.32,
        width: s * 0.12,
        height: s * 0.19
    )
    context.clip(to: patch)
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: s / 2, y: lockRect.maxY),
        end: CGPoint(x: s / 2, y: lockRect.minY),
        options: []
    )
    context.restoreGState()

    guard s > 32 else { return }
    let holeRadius = s * 0.036
    let holeCenter = NSPoint(x: s / 2, y: s * 0.425)
    let hole = NSBezierPath(
        ovalIn: NSRect(
            x: holeCenter.x - holeRadius,
            y: holeCenter.y - holeRadius,
            width: holeRadius * 2,
            height: holeRadius * 2
        )
    )
    NSGradient(colors: [rgb(0xF2F4F7), rgb(0xC9CFD7)])!.draw(in: hole, angle: -90)
}

for (name, pixels) in files {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(size: CGFloat(pixels))
    NSGraphicsContext.restoreGraphicsState()
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: "\(outputDirectory)/\(name)"))
    print("wrote \(name)")
}
