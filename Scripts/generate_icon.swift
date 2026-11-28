import Cocoa

func renderIcon(size: Int, to url: URL) {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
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
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }

    let inset = s * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = cardRect.width * 0.225

    let bgPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.04, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(bgPath)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colors = [
        NSColor(calibratedRed: 0.09, green: 0.14, blue: 0.24, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.14, green: 0.26, blue: 0.48, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.10, green: 0.17, blue: 0.30, alpha: 1.0).cgColor,
    ] as CFArray
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: cardRect.minX, y: cardRect.maxY), end: CGPoint(x: cardRect.maxX, y: cardRect.minY), options: [])

    let sheenRect = CGRect(x: cardRect.minX, y: cardRect.midY, width: cardRect.width, height: cardRect.height * 0.5)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.05).cgColor)
    ctx.fill(sheenRect)

    let paneH = cardRect.height * 0.54
    let paneY = cardRect.minY + cardRect.height * 0.20
    let paneR = s * 0.036

    let leftRect = CGRect(x: cardRect.minX - cardRect.width * 0.06, y: paneY + s * 0.02, width: cardRect.width * 0.24, height: paneH - s * 0.04)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.24).cgColor)
    ctx.addPath(CGPath(roundedRect: leftRect, cornerWidth: paneR, cornerHeight: paneR, transform: nil))
    ctx.fillPath()

    let rightRect = CGRect(x: cardRect.maxX - cardRect.width * 0.18, y: paneY + s * 0.02, width: cardRect.width * 0.24, height: paneH - s * 0.04)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.24).cgColor)
    ctx.addPath(CGPath(roundedRect: rightRect, cornerWidth: paneR, cornerHeight: paneR, transform: nil))
    ctx.fillPath()

    let midW = cardRect.width * 0.48
    let midRect = CGRect(x: cardRect.midX - midW * 0.5, y: paneY, width: midW, height: paneH)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.04, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.setFillColor(NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.0, alpha: 0.96).cgColor)
    ctx.addPath(CGPath(roundedRect: midRect, cornerWidth: paneR * 1.15, cornerHeight: paneR * 1.15, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()

    let dotY = midRect.maxY - s * 0.055
    let dotR = s * 0.013
    let dotColors: [NSColor] = [
        NSColor(calibratedRed: 1.0, green: 0.37, blue: 0.34, alpha: 1.0),
        NSColor(calibratedRed: 1.0, green: 0.74, blue: 0.18, alpha: 1.0),
        NSColor(calibratedRed: 0.16, green: 0.79, blue: 0.25, alpha: 1.0),
    ]
    for (i, c) in dotColors.enumerated() {
        let dx = midRect.minX + s * 0.045 + CGFloat(i) * (dotR * 3.1)
        ctx.setFillColor(c.cgColor)
        ctx.fillEllipse(in: CGRect(x: dx - dotR, y: dotY - dotR, width: dotR * 2, height: dotR * 2))
    }

    let pillW = midW * 0.46
    let pillH = s * 0.036
    let pillRect = CGRect(x: cardRect.midX - pillW * 0.5, y: midRect.maxY + s * 0.042, width: pillW, height: pillH)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.025, color: NSColor(calibratedRed: 0.35, green: 0.75, blue: 1.0, alpha: 0.9).cgColor)
    ctx.setFillColor(NSColor(calibratedRed: 0.34, green: 0.76, blue: 1.0, alpha: 1.0).cgColor)
    ctx.addPath(CGPath(roundedRect: pillRect, cornerWidth: pillH * 0.5, cornerHeight: pillH * 0.5, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.restoreGState()

    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.006))
    ctx.addPath(bgPath)
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()

    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: url)
}

guard CommandLine.arguments.count > 1 else { exit(1) }
let outURL = URL(fileURLWithPath: CommandLine.arguments[1])
renderIcon(size: 1024, to: outURL)
print("Generated 1024x1024 icon at \(outURL.path)")
