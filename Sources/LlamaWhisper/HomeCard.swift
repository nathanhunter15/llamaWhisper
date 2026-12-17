import SwiftUI

struct HomeCard: View {
    enum Kind {
        case memo, meeting, files, dictation
        var ink: Color {
            switch self {
            case .memo: Color(red: 0.85, green: 0.30, blue: 0.20)
            case .meeting: Color(red: 0.10, green: 0.52, blue: 0.41)
            case .files: Color(red: 0.36, green: 0.39, blue: 0.78)
            case .dictation: Color(red: 0.73, green: 0.44, blue: 0.06)
            }
        }
    }
    let kind: Kind
    let title: String
    let hint: String
    let compact: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover = false

    init(_ kind: Kind, _ title: String, _ hint: String, compact: Bool, action: @escaping () -> Void) {
        self.kind = kind
        self.title = title
        self.hint = hint
        self.compact = compact
        self.action = action
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button(action: action) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.system(size: compact ? 17 : 19, weight: .semibold))
                    Text(hint).font(.system(size: compact ? 12 : 13))
                        .foregroundStyle(Color.primary.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                CardDrawing(kind: kind)
                    .frame(width: compact ? 76 : 100, height: compact ? 76 : 100)
                    .scaleEffect(hover && !reduceMotion ? 1.045 : 1)
                    .accessibilityHidden(true)
            }
            .padding(.leading, compact ? 18 : 24).padding(.trailing, compact ? 10 : 18)
            .frame(maxWidth: .infinity).frame(height: compact ? 116 : 134)
            .background(kind.ink.opacity((scheme == .dark ? 0.22 : 0.10) + (hover ? 0.05 : 0)), in: shape)
            .overlay(shape.strokeBorder(kind.ink.opacity(hover ? 0.38 : 0.10)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.14), value: hover)
    }
}

private struct CardDrawing: View {
    let kind: HomeCard.Kind

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 100)
            let ink = kind.ink
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
            }
            func stroke(_ path: Path, _ width: CGFloat = 2.2) {
                context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            func fill(_ path: Path, _ color: Color = .white) {
                context.fill(path, with: .color(color))
            }
            func line(_ points: [(CGFloat, CGFloat)], _ width: CGFloat = 2.2) {
                var path = Path()
                path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                stroke(path, width)
            }
            func raised(_ path: Path, tint: Double = 0.06) {
                fill(path.offsetBy(dx: 3, dy: 4), ink.opacity(0.22))
                fill(path)
                fill(path, ink.opacity(tint))
                stroke(path)
            }
            func tilt(_ degrees: Double) {
                context.translateBy(x: 50, y: 50)
                context.rotate(by: .degrees(degrees))
                context.translateBy(x: -50, y: -50)
            }
            switch kind {
            case .memo:
                tilt(10)
                line([(49, 68), (49, 80)], 3)
                line([(36, 81), (62, 81)], 3)
                var holder = Path()
                holder.move(to: CGPoint(x: 26, y: 42))
                holder.addLine(to: CGPoint(x: 26, y: 46))
                holder.addArc(center: CGPoint(x: 49, y: 46), radius: 23, startAngle: .degrees(180),
                              endAngle: .zero, clockwise: true)
                holder.addLine(to: CGPoint(x: 72, y: 42))
                stroke(holder, 2.8)
                raised(box(34, 14, 30, 47, 15))
                for y: CGFloat in [29, 35, 41] {
                    line([(35, y), (41, y)])
                    line([(57, y), (63, y)])
                }
                line([(71, 24), (77, 18)])
                line([(74, 31), (84, 29)])
                line([(25, 30), (17, 27)])
            case .meeting:
                func bubble(_ x: CGFloat, _ y: CGFloat, right: Bool) {
                    let path = box(x, y, 53, 36, 11)
                    raised(path, tint: right ? 0.03 : 0.21)
                    let tail = right ? [(x+30, y+36), (x+42, y+45), (x+41, y+36)]
                                     : [(x+12, y+36), (x+11, y+45), (x+23, y+36)]
                    var triangle = Path()
                    triangle.addLines(tail.map { CGPoint(x: $0.0, y: $0.1) })
                    fill(triangle, .white)
                    fill(triangle, ink.opacity(right ? 0.03 : 0.21))
                    line(tail)
                }
                tilt(-5)
                bubble(12, 18, right: false)
                line([(25, 31), (51, 31)])
                line([(25, 38), (41, 38)])
                tilt(11)
                bubble(35, 40, right: true)
                for x: CGFloat in [49, 59, 69] { fill(box(x, 56, 5, 5, 2.5), ink) }
            case .files:
                tilt(-11)
                raised(box(21, 17, 46, 60, 7), tint: 0.22)
                tilt(20)
                raised(box(31, 20, 46, 61, 7))
                line([(40, 31), (55, 31)])
                line([(40, 37), (66, 37)])
                for (i, h) in [4, 11, 7, 20, 13, 7, 4].enumerated() {
                    let x = 39 + CGFloat(i) * 5
                    line([(x, 57 - CGFloat(h)/2), (x, 57 + CGFloat(h)/2)], 2.6)
                }
            case .dictation:
                tilt(-9)
                raised(box(18, 24, 65, 55, 12), tint: 0.34)
                let key = box(21, 18, 59, 51, 11)
                fill(key); fill(key, ink.opacity(0.06)); stroke(key)
                let text = Text("fn").font(.system(size: 25, weight: .medium, design: .rounded)).foregroundColor(ink)
                context.draw(text, at: CGPoint(x: 50, y: 44))
            }
        }
    }
}
