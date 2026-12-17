import SwiftUI

struct PostureGuide: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 300, size.height / 210)
            context.translateBy(x: (size.width - 300 * scale) / 2, y: (size.height - 210 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            let dark = scheme == .dark
            let ink = dark ? Color(red: 0.75, green: 0.87, blue: 0.94) : Color(red: 0.12, green: 0.23, blue: 0.32)
            let accent = dark ? Color.mint : Color(red: 0.02, green: 0.47, blue: 0.46)
            let shirt = Color(red: 0.08, green: 0.64, blue: 0.61)
            let skin = Color(red: 0.95, green: 0.71, blue: 0.53)
            let hair = Color(red: 0.11, green: 0.18, blue: 0.25)
            let furniture = ink.opacity(0.55)

            func line(_ points: [CGPoint], _ color: Color, _ width: CGFloat, dashed: Bool = false) {
                var path = Path()
                path.addLines(points)
                context.stroke(path, with: .color(color),
                               style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round,
                                                  dash: dashed ? [3, 4] : []))
            }

            func dot(_ center: CGPoint, _ radius: CGFloat, _ color: Color) {
                let rect = CGRect(x: center.x - radius, y: center.y - radius,
                                  width: 2 * radius, height: 2 * radius)
                context.fill(Path(ellipseIn: rect), with: .color(color))
            }

            func label(_ title: String, at position: CGPoint, to target: CGPoint) {
                let end = CGPoint(x: target.x, y: position.y + 10)
                line([CGPoint(x: position.x, y: end.y), end, target], accent.opacity(0.72), 1)
                dot(target, 3.4, .white)
                dot(target, 2.2, accent)
                let text = Text(title).font(.system(size: 11, weight: .semibold)).foregroundColor(ink)
                context.draw(text, at: position)
            }

            let p = CGPoint.init(x:y:) as (CGFloat, CGFloat) -> CGPoint
            dot(p(153, 106), 89, accent.opacity(0.055))
            line([p(43, 193), p(270, 193)], ink.opacity(0.22), 1.5)

            // Desk, display and keyboard.
            line([p(233, 109), p(233, 190)], furniture, 6)
            line([p(145, 106), p(257, 106)], ink, 6)
            line([p(210, 61), p(221, 65), p(221, 100), p(204, 100), p(235, 100)], furniture, 4)
            line([p(209, 36), p(205, 83)], ink, 7)
            line([p(204, 38), p(201, 80)], shirt, 2)
            line([p(153, 101), p(186, 100)], furniture, 3)

            // Lumbar support and swivel base.
            line([p(79, 76), p(89, 135), p(115, 140), p(115, 177)], furniture, 6)
            line([p(85, 187), p(115, 177), p(144, 187)], furniture, 5)
            for x: CGFloat in [85, 144] { dot(p(x, 189), 4, ink) }
            line([p(80, 71), p(86, 108)], ink, 12)
            line([p(92, 139), p(149, 139)], ink, 10)

            // Feet, lower leg and thigh.
            line([p(173, 174), p(173, 186), p(192, 188)], skin, 8)
            line([p(171, 185), p(183, 188), p(196, 189)], ink, 8)
            line([p(173, 174), p(172, 124), p(111, 122)], ink, 15)
            line([p(109, 122), p(154, 124)], ink, 23)

            // Neck, profile and hair.
            line([p(108, 44), p(108, 62)], skin, 12)
            dot(p(109, 36), 15, skin)
            line([p(119, 35), p(125, 41), p(119, 41), p(118, 48), p(110, 46)], skin, 5)
            var fringe = Path()
            fringe.move(to: p(102, 49))
            fringe.addCurve(to: p(94, 25), control1: p(96, 46), control2: p(88, 35))
            fringe.addCurve(to: p(125, 24), control1: p(99, 14), control2: p(114, 20))
            fringe.addQuadCurve(to: p(113, 31), control: p(124, 31))
            fringe.addLine(to: p(107, 40))
            fringe.closeSubpath()
            context.fill(fringe, with: .color(hair))
            dot(p(105, 39), 3.3, skin)
            dot(p(119, 36), 1.25, hair)
            line([p(130, 36), p(202, 36)], accent, 1.2, dashed: true)

            var torso = Path()
            torso.move(to: p(97, 116))
            torso.addCurve(to: p(102, 56), control1: p(95, 92), control2: p(83, 62))
            torso.addQuadCurve(to: p(124, 73), control: p(121, 52))
            torso.addLine(to: p(128, 114))
            torso.addQuadCurve(to: p(97, 116), control: p(116, 120))
            context.fill(torso, with: .color(shirt))
            line([p(111, 82), p(114, 98), p(156, 95), p(165, 98)], skin, 9)
            line([p(109, 67), p(112, 86)], Color(red: 0.03, green: 0.48, blue: 0.48), 16)

            label("어깨 힘 빼기", at: p(42, 40), to: p(103, 62))
            label("등받이 지지", at: p(40, 93), to: p(86, 103))
            label("화면 위는 눈높이", at: p(243, 14), to: p(209, 36))
            label("발바닥은 바닥에", at: p(256, 150), to: p(190, 188))
        }
        .accessibilityLabel("앉은 자세 예시. 화면 위쪽은 눈높이에 맞추고 어깨 힘을 빼세요. 등을 등받이에 기대고 발바닥은 바닥에 편하게 두세요.")
    }
}
