import AppKit

func drawIcon() {
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                            xRadius: 188, yRadius: 188)
    NSGradient(starting: NSColor(srgbRed: 0.08, green: 0.23, blue: 0.32, alpha: 1),
               ending: NSColor(srgbRed: 0.03, green: 0.66, blue: 0.61, alpha: 1))!
        .draw(in: tile, angle: 60)

    NSColor.white.set()
    NSBezierPath(ovalIn: NSRect(x: 353, y: 611, width: 172, height: 172)).fill()
    let back = NSBezierPath()
    back.move(to: NSPoint(x: 410, y: 518))
    back.curve(to: NSPoint(x: 457, y: 289), controlPoint1: NSPoint(x: 344, y: 439),
               controlPoint2: NSPoint(x: 412, y: 361))
    back.line(to: NSPoint(x: 666, y: 289))
    back.lineCapStyle = .round
    back.lineJoinStyle = .round
    back.lineWidth = 97
    back.stroke()

    NSColor(srgbRed: 0.66, green: 1, blue: 0.81, alpha: 1).setStroke()
    let check = NSBezierPath()
    check.move(to: NSPoint(x: 530, y: 496))
    check.line(to: NSPoint(x: 605, y: 426))
    check.line(to: NSPoint(x: 766, y: 614))
    check.lineCapStyle = .round
    check.lineJoinStyle = .round
    check.lineWidth = 68
    check.stroke()
}

for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let factor = CGFloat(pixels) / 1024
        NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
        drawIcon()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        let url = URL(fileURLWithPath: "build/PostureCoach.iconset/\(name)")
        try bitmap.representation(using: .png, properties: [:])!.write(to: url)
    }
}
