import SwiftUI

@main
struct Preview {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let illustration = try portrait()
        let sample = Assessment(factors: [
            Factor(title: "머리 기울기", score: 75, reason: "머리가 살짝 기울어져 보여요."),
            Factor(title: "턱 방향", score: 75, reason: "얼굴의 각도로 보아 턱이 살짝 들린 듯해요.", estimated: true),
            Factor(title: "머리와 어깨 정렬", score: nil, reason: "정면에서는 앞뒤 위치를 확인하기 어려워요."),
            Factor(title: "어깨 균형", score: 50, reason: "한쪽 어깨가 높아 보여요."),
            Factor(title: "몸통 쏠림", score: 100, reason: "몸통이 중앙에 있어요."),
            Factor(title: "어깨 말림", score: 75, reason: "어깨선이 안쪽으로 살짝 모인 듯해요.", estimated: true),
            Factor(title: "상체 굽힘", score: nil, reason: "정면에서는 상체가 앞으로 얼마나 굽었는지 판단하기 어려워요.")
        ], observation: "머리가 살짝 기울고 한쪽 어깨가 올라가 보여요.",
           tip: "양쪽 어깨에 힘을 빼고 편하게 내려 보세요.")
        let monitor = Monitor(capture: { illustration }, analyze: { _, _ in sample },
                              detect: { image in
                                  let rect = CGRect(x: 0.18, y: 0.02, width: 0.64, height: 0.98)
                                  return try PersonDetector.crop(image, rect: rect)
                              }, defaults: nil)
        monitor.consent = true
        monitor.checkNow()
        while monitor.running { await Task.yield() }

        let frame = NSRect(x: 0, y: 0, width: 820, height: 1340)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let view = NSHostingView(rootView: Dashboard(monitor: monitor).environment(\.displayScale, 2).environment(\.controlActiveState, .key).background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = view
        view.frame = frame
        view.layoutSubtreeIfNeeded()
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(frame.width * 2), pixelsHigh: Int(frame.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            throw CocoaError(.fileWriteUnknown)
        }
        bitmap.size = frame.size
        view.cacheDisplay(in: frame, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: URL(fileURLWithPath: "build/preview.png"))
    }
}

// Entirely fictional portrait. Coordinates use a top-left origin.
private func portrait() throws -> Data {
    let image = NSImage(size: NSSize(width: 800, height: 450), flipped: true) { bounds in
        let c = NSGraphicsContext.current!.cgContext
        func color(_ rgb: Int) -> CGColor {
            NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1).cgColor
        }
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ fill: Int, _ r: CGFloat = 0) {
            c.setFillColor(color(fill))
            c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
                             cornerWidth: r, cornerHeight: r, transform: nil))
            c.fillPath()
        }
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ fill: Int) {
            c.setFillColor(color(fill))
            c.fillEllipse(in: CGRect(x: x, y: y, width: w, height: h))
        }
        func move(_ x: CGFloat, _ y: CGFloat) { c.move(to: CGPoint(x: x, y: y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { c.addLine(to: CGPoint(x: x, y: y)) }
        func arc(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat) {
            c.addQuadCurve(to: CGPoint(x: a, y: b), control: CGPoint(x: x, y: y))
        }
        func fill(_ rgb: Int) { c.setFillColor(color(rgb)); c.fillPath() }
        func stroke(_ rgb: Int, _ width: CGFloat) {
            c.setStrokeColor(color(rgb)); c.setLineWidth(width); c.setLineCap(.round); c.strokePath()
        }
        let navy = 0x19354B, skin = 0xF7BD91, shadow = 0xDF886C, teal = 0x197E7F
        // Window, distant skyline, and wall shelves.
        box(0, 0, 800, 450, 0xDDEDE6)
        box(0, 0, 204, 314, 0xF9FCF6)
        box(0, 0, 192, 300, 0xBDE7EB)
        oval(115, 56, 46, 46, 0xFFF5D7)
        for (i, h) in [112, 78, 135, 85, 99].enumerated() {
            box(CGFloat(i * 40), CGFloat(300 - h), 40, CGFloat(h), 0x9DCDC9)
        }
        box(78, 0, 10, 300, 0xF9FCF6)
        box(0, 128, 194, 10, 0xF9FCF6)
        box(0, 300, 222, 14, 0xFEFAEA, 4)
        box(566, 166, 234, 13, 0xB18F71, 3)
        box(600, 83, 18, 83, 0x628E9C, 2)
        box(618, 95, 21, 71, 0xF7AB70, 2)
        box(639, 76, 16, 90, 0x618583, 2)
        box(619, 108, 19, 5, 0xFFEACA)
        oval(690, 110, 64, 56, 0xFAF7E7)
        box(708, 95, 28, 30, 0xFAF7E7, 4)
        box(0, 397, 800, 53, 0xC9A37E)
        // Plant and chair.
        move(117, 346); arc(129, 283, 94, 218); stroke(0x397B68, 5)
        move(115, 314); arc(48, 317, 39, 251); arc(102, 247, 115, 314); fill(0x377A6F)
        move(118, 299); arc(126, 236, 190, 230); arc(187, 290, 118, 299); fill(0x599B79)
        move(111, 255); arc(62, 229, 80, 181); arc(131, 191, 111, 255); fill(0x27857C)
        box(78, 334, 82, 63, 0xD57D58, 13)
        box(71, 327, 96, 17, 0xEE986A, 5)
        box(229, 202, 346, 280, 0x416273, 49)
        box(244, 215, 316, 280, 0x304F61, 41)
        // Sweater and asymmetric shoulders.
        move(166, 455); line(185, 357); arc(191, 304, 245, 298)
        line(355, 281); line(454, 285); line(579, 331); arc(611, 342, 620, 383)
        line(642, 455); fill(teal)
        move(166, 455); line(185, 357); arc(190, 308, 242, 302)
        arc(210, 328, 213, 368); line(200, 455); fill(0x29958D)
        move(256, 455); arc(263, 407, 244, 360); arc(271, 386, 277, 455); fill(0x136568)
        move(552, 455); arc(552, 401, 581, 367); line(570, 455); fill(0x136568)
        oval(329, 264, 143, 79, 0x115F66)
        move(361, 208); line(439, 208); line(443, 278); line(460, 287)
        arc(409, 374, 341, 284); line(358, 275); fill(skin)
        move(361, 208); line(440, 212); line(441, 263); arc(400, 296, 358, 274); fill(shadow)
        move(344, 301); arc(393, 373, 461, 301); stroke(0x42A79C, 5)
        // Tilt the head about the base of the neck.
        c.translateBy(x: 403, y: 243); c.rotate(by: -0.12); c.translateBy(x: -403, y: -243)
        oval(302, 39, 199, 174, navy)
        oval(300, 145, 38, 55, shadow); oval(469, 145, 38, 55, shadow)
        move(325, 110); arc(398, 25, 482, 108); line(479, 173)
        arc(475, 237, 421, 254); arc(403, 262, 382, 254)
        arc(331, 235, 326, 176); fill(skin)
        move(325, 169); arc(285, 108, 307, 75); arc(314, 45, 347, 46)
        arc(380, 5, 444, 34); arc(514, 44, 487, 156)
        arc(470, 138, 460, 94); arc(431, 117, 387, 118)
        arc(410, 104, 411, 87); arc(376, 120, 335, 124); fill(navy)
        move(328, 84); arc(353, 37, 421, 52); arc(375, 48, 328, 84); fill(0x3B586B)
        for x: CGFloat in [368, 437] {
            move(x - 17, 142); arc(x, 134, x + 13, 141); stroke(navy, 6)
            oval(x - 6, 155, 12, 16, navy)
            oval(x - 3, 157, 4, 4, 0xFFFFFF)
        }
        oval(342, 179, 27, 13, 0xED987B); oval(437, 179, 27, 13, 0xED987B)
        move(401, 168); line(395, 187); arc(400, 191, 408, 188); stroke(0xCA785D, 4)
        move(384, 209); arc(402, 219, 421, 207); stroke(0x9B5148, 4)
        return true
    }
    guard let data = image.tiffRepresentation else { throw CocoaError(.fileWriteUnknown) }
    return data
}
