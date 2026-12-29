import SwiftUI

/// What an alert is about. This file belongs to the iPhone app and to the live activity, so that a notification, the
/// button on the home screen and the strip on the lock screen have the same pictures.
enum AlertKind: String, Codable, Hashable {
    case carbs
    /// The time of the cannula is not over yet
    case cannula
    case cannulaOver
    case loop
    case bolus
    case low

    private var rgb: (Double, Double, Double) {
        switch self {
        case .carbs: return (224, 160, 0)
        case .cannula: return (30, 159, 184)
        case .cannulaOver,
             .low: return (255, 59, 48)
        case .loop: return (214, 47, 40)
        case .bolus: return (240, 138, 0)
        }
    }

    var color: Color { Color(.sRGB, red: rgb.0 / 255, green: rgb.1 / 255, blue: rgb.2 / 255, opacity: 1) }

    /// The ground of the strip on the lock screen, dark enough for white text
    var stripColor: Color {
        self == .carbs ? Color(.sRGB, red: 138 / 255, green: 98 / 255, blue: 0, opacity: 1) :
            Color(.sRGB, red: 168 / 255, green: 37 / 255, blue: 31 / 255, opacity: 1)
    }

    /// The pictures which come from the system
    var systemName: String? {
        switch self {
        case .carbs: return "fork.knife"
        case .bolus: return "syringe.fill"
        case .low: return "arrow.down"
        case .cannula,
             .cannulaOver,
             .loop: return nil
        }
    }

    /// The pictures which are drawn here, ready to be filled. Each part is filled on its own.
    func parts(in rect: CGRect) -> [Path] {
        switch self {
        case .cannula,
             .cannulaOver: return CannulaGlyph.parts(in: rect)
        case .loop: return LoopOffGlyph.parts(in: rect)
        default: return []
        }
    }
}

/// A patch with a port, the needle below it and the tube. In a field of 24 points.
enum CannulaGlyph {
    static func parts(in rect: CGRect) -> [Path] {
        let grid = GlyphGrid(rect, middle: CGPoint(x: 12, y: 12.6))
        var patch = Path()
        patch.addRoundedRect(
            in: CGRect(origin: grid.point(6.8, 5), size: CGSize(width: grid.size(10.4), height: grid.size(7.2))),
            cornerSize: CGSize(width: grid.size(2.4), height: grid.size(2.4))
        )
        var skin = Path()
        skin.move(to: grid.point(2.4, 13.8))
        skin.addLine(to: grid.point(21.6, 13.8))
        var needle = Path()
        needle.move(to: grid.point(12, 14.5))
        needle.addLine(to: grid.point(12, 22.8))
        var tube = Path()
        tube.move(to: grid.point(16.5, 8.6))
        tube.addCurve(to: grid.point(21.8, 3), control1: grid.point(19.9, 8.6), control2: grid.point(18.1, 3))
        return [patch, grid.line(skin, 2.6), grid.line(needle, 2.2), grid.line(tube, 2)]
    }
}

/// Two arrows of a circle with a stroke through them
enum LoopOffGlyph {
    static func parts(in rect: CGRect) -> [Path] {
        let grid = GlyphGrid(rect, middle: CGPoint(x: 12, y: 12))
        var upper = Path()
        upper.addArc(
            center: grid.point(12.32, 11.93), radius: grid.size(9),
            startAngle: .degrees(-37.1), endAngle: .degrees(-157.6), clockwise: true
        )
        var lower = Path()
        lower.addArc(
            center: grid.point(11.68, 12.07), radius: grid.size(9),
            startAngle: .degrees(142.9), endAngle: .degrees(22.4), clockwise: true
        )
        var stroke = Path()
        stroke.move(to: grid.point(3, 3))
        stroke.addLine(to: grid.point(21, 21))
        return [grid.line(upper, 2.6), grid.line(lower, 2.6), grid.line(stroke, 2.2)]
    }
}

private struct GlyphGrid {
    let rect: CGRect
    let middle: CGPoint
    let scale: CGFloat

    init(_ rect: CGRect, middle: CGPoint) {
        self.rect = rect
        self.middle = middle
        scale = min(rect.width, rect.height) / 24
    }

    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: rect.midX + (x - middle.x) * scale, y: rect.midY + (y - middle.y) * scale)
    }

    func size(_ value: CGFloat) -> CGFloat { value * scale }

    func line(_ path: Path, _ width: CGFloat) -> Path {
        path.strokedPath(StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round))
    }
}

/// The picture alone, in the colour of the text
struct AlertGlyph: View {
    let kind: AlertKind

    var body: some View {
        if let name = kind.systemName {
            Image(systemName: name).resizable().scaledToFit()
        } else {
            Canvas { context, size in
                for part in kind.parts(in: CGRect(origin: .zero, size: size)) {
                    context.fill(part, with: .foreground)
                }
            }
        }
    }
}

/// The time of the cannula as a ring around its picture
struct CannulaRing: View {
    let fraction: Double
    let color: Color
    let track: Color
    let size: CGFloat
    var lineWidth: CGFloat = 2.6

    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0.02), 1))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            AlertGlyph(kind: .cannula)
                .foregroundStyle(color)
                .frame(width: size * 0.62, height: size * 0.62)
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
    }
}
