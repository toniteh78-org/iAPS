import SwiftUI

// The colours and the glass of the watch screens. The watch is always dark.

enum WatchColor {
    static let insulin = Color(red: 0.25, green: 0.61, blue: 1)
    static let carbs = Color(red: 1, green: 0.84, blue: 0.04)
    static let fat = Color(red: 1, green: 0.62, blue: 0.04)
    static let protein = Color(red: 1, green: 0.47, blue: 0.61)
    static let inRange = Color(red: 0.19, green: 0.82, blue: 0.35)
    static let high = Color(red: 1, green: 0.62, blue: 0.04)
    static let low = Color(red: 1, green: 0.27, blue: 0.23)
    static let profile = Color(red: 0.75, green: 0.35, blue: 0.95)
    static let cannula = Color(red: 0.39, green: 0.82, blue: 1)
    static let old = Color(white: 0.47)

    // Deep colours, on which white text is easy to read: buttons with an action
    static let insulinButton = Color(red: 0.08, green: 0.43, blue: 0.92)
    static let carbsButton = Color(red: 0.87, green: 0.63, blue: 0)
    static let profileButton = Color(red: 0.62, green: 0.24, blue: 0.86)
    static let targetButton = Color(red: 0.08, green: 0.63, blue: 0.28)
    static let pumpButton = Color(red: 0.12, green: 0.47, blue: 0.59)

    // Bright colours for numbers on black
    static let inRangeNumber = Color(red: 0.24, green: 0.94, blue: 0.48)
    static let highNumber = Color(red: 1, green: 0.72, blue: 0.2)
    static let lowNumber = Color(red: 1, green: 0.48, blue: 0.44)
    static let profileNumber = Color(red: 0.85, green: 0.64, blue: 1)
    static let oldText = Color(red: 1, green: 0.47, blue: 0.43)
    static let label = Color(white: 0.8)
}

/// Black with two soft lights
struct WatchPage: View {
    let color: Color
    var strength = 0.42

    var body: some View {
        ZStack {
            Color.black
            light(color.opacity(strength), UnitPoint(x: 0.76, y: 0.12), 170)
            light(Color(red: 0.16, green: 0.27, blue: 0.59).opacity(0.62), UnitPoint(x: 0.15, y: 0.97), 180)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func light(_ color: Color, _ center: UnitPoint, _ radius: CGFloat) -> some View {
        RadialGradient(
            stops: [
                .init(color: color, location: 0),
                .init(color: color.opacity(0.75), location: 0.25),
                .init(color: color.opacity(0.35), location: 0.5),
                .init(color: color.opacity(0.1), location: 0.75),
                .init(color: .clear, location: 1)
            ],
            center: center,
            startRadius: 0,
            endRadius: radius
        )
    }
}

private struct WatchGlass<S: InsettableShape>: View {
    let shape: S
    let tint: Color
    let strength: Double

    var body: some View {
        shape
            .fill(tint.opacity(strength))
            .overlay {
                shape.fill(
                    LinearGradient(
                        stops: [.init(color: .white.opacity(0.22), location: 0), .init(color: .clear, location: 0.47)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(0.85), location: 0),
                            .init(color: .white.opacity(0.18), location: 0.5),
                            .init(color: .white.opacity(0.75), location: 1)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            }
    }
}

extension View {
    func watchGlass(_ radius: CGFloat = 16, tint: Color = .white, strength: Double = 0.09) -> some View {
        background {
            WatchGlass(shape: RoundedRectangle(cornerRadius: radius, style: .continuous), tint: tint, strength: strength)
        }
    }

    func watchCapsule(tint: Color = .white, strength: Double = 0.12) -> some View {
        background { WatchGlass(shape: Capsule(style: .continuous), tint: tint, strength: strength) }
    }
}

struct WatchBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(color).frame(width: max(5, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 5)
    }
}

enum WatchFormat {
    /// After this time a glucose is shown as old
    static let oldAfter: TimeInterval = 15 * 60

    static func number(_ value: Double, _ digits: Int, minimum: Int = 0) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = digits
        formatter.minimumFractionDigits = minimum
        return formatter.string(from: value as NSNumber) ?? "?"
    }

    static let units = NSLocalizedString(" U", comment: "Insulin unit")
    static let gram = NSLocalizedString(" g", comment: "gram of carbs")
    static let minutes = " " + NSLocalizedString("min", comment: "Short form for minutes")

    /// "1 h 20 min"
    static func duration(_ interval: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 2
        return formatter.string(from: max(interval, 60)) ?? ""
    }
}
