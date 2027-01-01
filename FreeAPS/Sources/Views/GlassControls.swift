import SwiftUI

// Buttons, headers and number fields of the glass screens.

/// The row on top of a sheet: a button on each side and the title between them.
struct GlassHeader<Leading: View, Trailing: View>: View {
    let title: LocalizedStringKey
    /// With two lines a long title is seen whole between two buttons
    var lines = 1
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        ZStack {
            Text(title)
                .font(.system(size: 17.5, weight: .semibold))
                .foregroundStyle(AppTheme(palette, colorScheme).label)
                .lineLimit(lines)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, lines == 1 ? 100 : 112)
            HStack(spacing: 8) {
                leading()
                Spacer(minLength: 0)
                trailing()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }
}

/// A small capsule with a text, for the header
struct GlassPill: View {
    let title: LocalizedStringKey
    var systemImage: String?
    var tint: Color?
    var strength = 0.85
    var textColor: Color?
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 14, weight: .semibold))
                }
                Text(title).font(.system(size: 16, weight: .medium))
            }
            .foregroundStyle(
                textColor ?? (tint != nil && strength >= 0.8 ? .white : AppTheme(palette, colorScheme).label)
            )
            .lineLimit(1)
            .padding(.horizontal, 17)
            .frame(minHeight: 42)
            .glassCapsule(tint: tint, strength: strength)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A round button with a symbol
struct GlassRound: View {
    let systemImage: String
    var size: CGFloat = 42
    var color: Color?
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.4, weight: .medium))
                .foregroundStyle(color ?? AppTheme(palette, colorScheme).label)
                .frame(width: size, height: size)
                .glassCapsule()
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// The large button at the bottom of a screen
struct GlassAction: View {
    enum Look {
        /// coloured, white text
        case solid
        /// light, text in the colour
        case soft
    }

    let title: String
    var subtitle: String?
    let color: Color
    var textColor: Color?
    var look = Look.solid
    var enabled = true
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        Button(action: action) {
            VStack(spacing: 1) {
                Text(title)
                    .font(.system(size: 18.5, weight: .semibold))
                    .minimumScaleFactor(0.6)
                if let subtitle, enabled {
                    Text(subtitle).font(.system(size: 12)).opacity(0.85)
                }
            }
            .lineLimit(1)
            .foregroundStyle(!enabled ? theme.secondary.opacity(0.7) : look == .solid ? .white : textColor ?? color)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 56)
            .glassCapsule(
                tint: enabled ? color : Color.gray,
                strength: !enabled ? 0.28 : look == .solid ? 0.88 : 0.32
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// A large number which is typed with the keyboard, the unit stands right after it.
struct GlassNumberField: View {
    @Binding var value: Decimal
    let formatter: NumberFormatter
    let unit: String
    var size: CGFloat = 56
    var color: Color?
    var unitColor: Color?
    var autofocus = false
    var onBegin: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        ZStack {
            // An invisible copy of the number shows where the unit has to stand
            Text(verbatim: value == 0 ? "0" : formatter.string(from: value as NSNumber) ?? "0")
                .font(.system(size: size, weight: .bold))
                .lineLimit(1)
                .hidden()
                .overlay(alignment: .trailingLastTextBaseline) {
                    Text(unit)
                        .font(.system(size: max(size * 0.36, 13), weight: .medium))
                        .foregroundStyle(unitColor ?? theme.secondary)
                        .fixedSize()
                        .alignmentGuide(.trailing) { $0[.leading] - size * 0.12 }
                }
                .accessibilityHidden(true)

            DecimalTextField(
                "0",
                value: $value,
                textColor: UIColor(color ?? theme.label),
                textAlignment: .center,
                textFieldDidBeginEditing: onBegin,
                formatter: formatter,
                autofocus: autofocus,
                cleanInput: false,
                liveEditing: true,
                font: .systemFont(ofSize: size, weight: .bold)
            )
            .frame(height: size * 1.15)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A coloured square with a symbol in front of a row
struct GlassIcon: View {
    let systemImage: String
    let color: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 31, height: 31)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(color.opacity(0.17)))
            .accessibilityHidden(true)
    }
}

/// Tells whether the keyboard is on the screen
struct KeyboardWatcher: ViewModifier {
    @Binding var isShown: Bool

    func body(content: Content) -> some View {
        content
            .onReceive(Foundation.NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                withAnimation(.easeOut(duration: 0.2)) { isShown = true }
            }
            .onReceive(Foundation.NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation(.easeOut(duration: 0.2)) { isShown = false }
            }
    }
}

extension View {
    func watchKeyboard(_ isShown: Binding<Bool>) -> some View {
        modifier(KeyboardWatcher(isShown: isShown))
    }
}
