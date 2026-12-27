import SwiftUI

// The look of the glass screens. All colours of these screens are here, in one place.

private struct AppPaletteKey: EnvironmentKey {
    static let defaultValue = AppPalette.glass
}

extension EnvironmentValues {
    var appPalette: AppPalette {
        get { self[AppPaletteKey.self] }
        set { self[AppPaletteKey.self] = newValue }
    }
}

private struct FlatGlassKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Each glass surface is drawn once into one picture. A long screen then only moves finished pictures
    /// while scrolling, instead of blending gradients, rims and shadows again for every frame.
    var flatGlass: Bool {
        get { self[FlatGlassKey.self] }
        set { self[FlatGlassKey.self] = newValue }
    }
}

private extension Color {
    init(_ red: Int, _ green: Int, _ blue: Int) {
        self.init(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, opacity: 1)
    }
}

struct AppTheme {
    let palette: AppPalette
    let dark: Bool

    init(_ palette: AppPalette, _ scheme: ColorScheme) {
        self.palette = palette
        dark = scheme == .dark
    }

    private var original: Bool { palette == .original }

    // Text
    var label: Color { dark ? Color(244, 244, 248) : Color(20, 20, 24) }
    var secondary: Color { dark ? Color(165, 165, 178) : Color(110, 110, 120) }
    var track: Color { dark ? Color(118, 118, 128).opacity(0.4) : Color(118, 118, 128).opacity(0.17) }
    var line: Color { dark ? Color(74, 74, 86) : Color(205, 205, 214) }

    // Insulin
    var insulin: Color { original ? .insulin : dark ? Color(10, 132, 255) : Color(0, 122, 255) }
    var insulinText: Color { original ? .insulin : dark ? Color(96, 165, 255) : Color(0, 110, 240) }

    // Carbohydrates
    var carbs: Color { original ? .loopYellow : Color(240, 165, 0) }
    var carbsText: Color { original ? label : dark ? Color(255, 210, 90) : Color(120, 84, 0) }
    /// The name under the button for a meal, yellow in every variant
    var mealText: Color { dark ? Color(255, 210, 90) : Color(120, 84, 0) }
    var fatText: Color { original ? insulinText : dark ? Color(255, 170, 80) : Color(214, 118, 0) }
    var proteinText: Color { original ? inRangeText : dark ? Color(255, 125, 165) : Color(205, 62, 108) }

    // Glucose. Red is danger and green is in range in every variant.
    var high: Color { Color(255, 149, 0) }
    var highText: Color { dark ? Color(255, 170, 70) : Color(214, 118, 0) }
    var inRange: Color { Color(52, 199, 89) }
    var inRangeText: Color { dark ? Color(88, 220, 125) : Color(28, 140, 62) }
    var low: Color { dark ? Color(255, 69, 58) : Color(255, 59, 48) }
    var lowText: Color { dark ? Color(255, 120, 110) : Color(205, 45, 40) }
    var veryOut: Color { Color(190, 30, 40) }

    // Others
    var profile: Color { Color(175, 82, 222) }
    var profileText: Color { dark ? Color(212, 155, 255) : Color(130, 45, 180) }
    var ratio: Color { dark ? Color(90, 210, 230) : Color(20, 125, 145) }
    var zt: Color { original ? Color("ZT") : dark ? Color(125, 105, 245) : Color(104, 84, 230) }
    var uam: Color { original ? Color("UAM") : Color(255, 112, 67) }
    var uamText: Color { dark ? Color(255, 145, 110) : Color(204, 80, 36) }
    var settings: Color { dark ? Color(165, 165, 178) : Color(110, 110, 118) }
    var bar: Color { dark ? Color(26, 26, 33) : Color(249, 249, 252) }

    /// Rows of a list, which cannot have a glass surface of their own
    var row: Color { dark ? Color(58, 58, 72).opacity(0.78) : Color.white.opacity(0.66) }

    var page: Color {
        dark ? Color(13, 13, 19) : original ? Color(232, 232, 238) : Color(243, 243, 248)
    }
}

/// The two soft lights behind the glass.
struct GlassPage: View {
    enum Kind {
        case home
        case food
        case bolus
        case warning
        case profile
        case target

        var lights: (Color, Color) {
            switch self {
            case .home: return (Color(190, 205, 255), Color(150, 225, 200))
            case .food: return (Color(255, 196, 60), Color(255, 190, 120))
            case .bolus: return (Color(90, 170, 255), Color(120, 150, 255))
            case .warning: return (Color(255, 130, 120), Color(120, 150, 255))
            case .profile: return (Color(200, 140, 255), Color(120, 150, 255))
            case .target: return (Color(110, 225, 150), Color(130, 190, 255))
            }
        }
    }

    var kind: Kind = .home

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)
        let strength: (Double, Double) = theme.dark ? (0.24, 0.13) :
            palette == .glass ? (0.42, 0.26) : palette == .calm ? (0.16, 0.10) : (0, 0)

        GeometryReader { geo in
            ZStack {
                theme.page
                if strength.0 > 0 {
                    light(kind.lights.0, strength.0, UnitPoint(x: 0.82, y: 0.10), geo.size.width)
                    light(kind.lights.1, strength.1, UnitPoint(x: 0.05, y: 0.87), geo.size.width * 1.1)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func light(_ color: Color, _ opacity: Double, _ center: UnitPoint, _ radius: CGFloat) -> some View {
        RadialGradient(
            stops: [
                .init(color: color.opacity(opacity), location: 0),
                .init(color: color.opacity(opacity * 0.78), location: 0.25),
                .init(color: color.opacity(opacity * 0.37), location: 0.5),
                .init(color: color.opacity(opacity * 0.1), location: 0.75),
                .init(color: color.opacity(0), location: 1)
            ],
            center: center,
            startRadius: 0,
            endRadius: radius
        )
    }
}

/// A glass surface: a tinted ground, a gleam on top, a light rim and a soft shadow.
struct GlassSurface<S: InsettableShape>: View {
    let shape: S
    var tint: Color?
    /// How much of the tint is seen. From 0.8 up the surface is a coloured button.
    var strength: Double = 0.3

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette
    @Environment(\.flatGlass) private var isFlat

    /// Room for the shadow around the surface, which would be cut off at the edge of the picture
    private static var shadowRoom: CGFloat { 18 }

    var body: some View {
        if isFlat {
            surface
                .padding(Self.shadowRoom)
                .drawingGroup()
                .padding(-Self.shadowRoom)
        } else {
            surface
        }
    }

    private var surface: some View {
        let dark = colorScheme == .dark
        let solid = tint != nil && strength >= 0.8

        // The shadow belongs to the ground alone and is drawn once with it. A shadow around the finished
        // surface was computed anew for every frame while scrolling.
        let shadow = ShadowStyle.drop(
            color: dark ? .black.opacity(0.4) : Color(40, 40, 80).opacity(0.17),
            radius: 6,
            y: 4
        )

        return ZStack {
            if solid, let tint {
                shape.fill(tint.opacity(0.92).shadow(shadow))
                if palette == .calm { shape.fill(Color.gray.opacity(0.22)) }
            } else {
                shape.fill(ground(dark).shadow(shadow))
                if let tint, palette != .original {
                    let share = dark ? 0.14 + strength * 0.62 : strength * (palette == .calm ? 0.45 : 1)
                    shape.fill(tint.opacity(share))
                }
            }
            shape.fill(
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(dark ? (solid ? 0.22 : 0.12) : 0.27), location: 0),
                        .init(color: .white.opacity(0), location: 0.47)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
        .overlay {
            shape.strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(dark ? 0.5 : 0.95), location: 0),
                        .init(color: .white.opacity(dark ? 0.1 : 0.25), location: 0.5),
                        .init(color: .white.opacity(dark ? 0.4 : 0.9), location: 1)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
        }
    }

    private func ground(_ dark: Bool) -> Color {
        guard dark else { return Color.white.opacity(tint == nil ? 0.62 : 0.82) }
        return (tint == nil ? Color(58, 58, 72) : Color(32, 32, 40)).opacity(0.78)
    }
}

extension View {
    func glassCard(_ radius: CGFloat = 24, tint: Color? = nil, strength: Double = 0.3, isFlat: Bool = false) -> some View {
        background {
            GlassSurface(
                shape: RoundedRectangle(cornerRadius: radius, style: .continuous),
                tint: tint,
                strength: strength
            )
            .flatGlass(isFlat)
        }
    }

    func glassCapsule(tint: Color? = nil, strength: Double = 0.3, isFlat: Bool = false) -> some View {
        background {
            GlassSurface(shape: Capsule(style: .continuous), tint: tint, strength: strength)
                .flatGlass(isFlat)
        }
    }

    /// Only this surface, while the views on it keep what they have
    private func flatGlass(_ isFlat: Bool) -> some View {
        transformEnvironment(\.flatGlass) { if isFlat { $0 = true } }
    }
}

/// The row of choices with a white glass pill under the chosen one.
struct GlassSegments<Value: Hashable>: View {
    let items: [(value: Value, title: String)]
    let selection: Value
    var height: CGFloat = 28
    let select: (Value) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette
    @Namespace private var pill

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        HStack(spacing: 0) {
            ForEach(items, id: \.value) { item in
                let chosen = item.value == selection
                Button {
                    withAnimation(.snappy(duration: 0.25)) { select(item.value) }
                } label: {
                    Text(item.title)
                        .font(.system(size: 13, weight: chosen ? .bold : .medium))
                        .foregroundStyle(theme.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: height)
                        .background {
                            if chosen {
                                Capsule(style: .continuous)
                                    .fill(theme.dark ? Color(108, 108, 126) : .white)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(Rectangle())
                }
                // Each choice is a button of its own, also in the row of a list
                .buttonStyle(SegmentStyle())
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(2)
        .background {
            Capsule(style: .continuous)
                .fill(theme.dark ? Color(24, 24, 31).opacity(0.75) : Color(225, 227, 236).opacity(0.6))
        }
    }
}

/// The same row of choices for a choice with much work behind it, such as a setting which is written to a file.
/// The pill moves at once and the work follows. The last choice is always carried out, also when the screen is closed.
struct GlassSegmentsFirst<Value: Hashable>: View {
    let items: [(value: Value, title: String)]
    let selection: Value
    var height: CGFloat = 28
    /// How long the work waits. 0.3 is the time of the whole movement.
    let wait: TimeInterval
    let select: (Value) -> Void

    private final class Last {
        var number = 0
    }

    @State private var chosen: Value?
    @State private var last = Last()

    var body: some View {
        GlassSegments(items: items, selection: chosen ?? selection, height: height) { value in
            chosen = value
            let last = self.last
            last.number += 1
            let number = last.number
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                // Only the last of several quick taps counts
                guard number == last.number else { return }
                select(value)
            }
        }
        // Changed somewhere else, or carried out: the real value is shown again
        .onChange(of: selection) { chosen = nil }
    }
}

private struct SegmentStyle: ButtonStyle {
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension View {
    /// Drawn once into one picture, so that a scroll only moves it. For cards with many small parts.
    func finishedPicture(room: CGFloat = 0) -> some View {
        padding(room).drawingGroup().padding(-room)
    }
}

/// A thin bar which is filled to a part of its width.
struct GlassBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 5

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(AppTheme(palette, colorScheme).track)
                if fraction > 0 {
                    Capsule().fill(color).frame(width: max(height, geo.size.width * min(fraction, 1)))
                }
            }
        }
        .frame(height: height)
    }
}
