import SwiftUI

@main
struct Preview {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let icon = try Data(contentsOf: URL(fileURLWithPath: "build/PostureCoach.iconset/icon_512x512.png"))
        let sample = Assessment(factors: [
            Factor(title: "머리 기울기", score: 75, reason: "머리가 살짝 기울어져 보여요."),
            Factor(title: "턱 방향", score: 75, reason: "얼굴의 각도로 보아 턱이 살짝 들린 듯해요.", estimated: true),
            Factor(title: "머리와 어깨 정렬", score: nil, reason: "정면에서는 앞뒤 위치를 확인하기 어려워요."),
            Factor(title: "어깨 균형", score: 50, reason: "한쪽 어깨가 높아 보여요."),
            Factor(title: "몸통 쏠림", score: 100, reason: "몸통이 중앙에 있어요.")
        ], observation: "머리가 살짝 기울고 한쪽 어깨가 올라가 보여요.",
           tip: "양쪽 어깨에 힘을 빼고 편하게 내려 보세요.")
        let monitor = Monitor(capture: { icon }, analyze: { _, _ in sample },
                              detect: { _ in true }, defaults: nil)
        monitor.consent = true
        monitor.checkNow()
        while monitor.running { await Task.yield() }

        let frame = NSRect(x: 0, y: 0, width: 800, height: 1100)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let view = NSHostingView(rootView: Dashboard(monitor: monitor).background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = view
        view.frame = frame
        view.layoutSubtreeIfNeeded()
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 1100,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            throw CocoaError(.fileWriteUnknown)
        }
        view.cacheDisplay(in: frame, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: URL(fileURLWithPath: "build/preview.png"))
    }
}
