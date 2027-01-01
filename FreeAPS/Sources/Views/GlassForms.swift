import SwiftUI

// Rows, chips and cards for the glass screens with settings: profiles, targets and "More".

/// The small text above a group of cards
struct GlassCaption: View {
    let title: LocalizedStringKey

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        Text(title)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(AppTheme(palette, colorScheme).secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 10)
            .padding(.top, 6)
    }
}

/// A small coloured capsule with a property of a profile
struct GlassChip: View {
    let text: String
    let color: Color
    let textColor: Color

    var body: some View {
        Text(text)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(textColor)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(minHeight: 24)
            .background(Capsule(style: .continuous).fill(color.opacity(0.17)))
    }
}

struct GlassLine: View {
    var leading: CGFloat = 0

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        Rectangle()
            .fill(AppTheme(palette, colorScheme).line.opacity(0.7))
            .frame(height: 0.7)
            .padding(.leading, leading)
    }
}

/// Rows on one glass card
struct GlassGroup<Content: View>: View {
    var isFlat = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, 15)
            .padding(.vertical, 3)
            .glassCard(22, isFlat: isFlat)
    }
}

struct GlassToggleRow: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    /// A line with its own colours in place of the subtitle
    var detail: Text?
    @Binding var isOn: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 16.5, weight: .medium)).foregroundStyle(theme.label)
                if let subtitle {
                    Text(subtitle).font(.system(size: 12.5)).foregroundStyle(theme.secondary)
                }
                if let detail {
                    detail.font(.system(size: 14.5)).foregroundStyle(theme.secondary).monospacedDigit()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .tint(theme.inRange)
        .padding(.vertical, 8)
        .frame(minHeight: 48)
    }
}

/// A name on the left, its unit below it, and a number, typed with the keyboard, on the right
struct GlassNumberRow: View {
    let title: LocalizedStringKey
    @Binding var value: Decimal
    let formatter: NumberFormatter
    var unit: LocalizedStringKey?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 16.5, weight: .medium)).foregroundStyle(theme.label)
                if let unit {
                    Text(unit).font(.system(size: 14)).foregroundStyle(theme.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
            Spacer(minLength: 8)
            DecimalTextField("0", value: $value, formatter: formatter, liveEditing: true)
                .environment(\.isGlassForm, true)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 48)
    }
}

/// The same for a glucose, which is kept in mg/dL and shown in the unit of the user
struct GlassGlucoseRow: View {
    let title: LocalizedStringKey
    @Binding var value: Decimal
    @Binding var units: GlucoseUnits

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 16.5, weight: .medium)).foregroundStyle(theme.label)
                Text(verbatim: units.rawValue).font(.system(size: 14)).foregroundStyle(theme.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
            Spacer(minLength: 8)
            BGTextField("0", mgdlValue: $value, units: $units, isDisabled: false, liveEditing: true)
                .environment(\.isGlassForm, true)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 48)
    }
}

/// The content of a row which opens another page
struct GlassLinkLabel: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    var value: String?
    var titleColor: Color?
    /// A line with its own colours in place of the subtitle
    var detail: Text?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 16.5, weight: titleColor == nil ? .medium : .bold))
                    .foregroundStyle(titleColor ?? theme.label)
                if let subtitle {
                    Text(subtitle).font(.system(size: 12.5)).foregroundStyle(theme.secondary)
                }
                if let detail {
                    detail.font(.system(size: 12.5)).foregroundStyle(theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(.system(size: 15))
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.secondary.opacity(0.7))
        }
        .padding(.vertical, 8)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}

/// The round start button of a preset
struct GlassPlay: View {
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "play.fill")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .offset(x: 1)
                .frame(width: 44, height: 44)
                .glassCapsule(tint: color, strength: 0.9)
                .contentShape(Circle())
        }
        // Not plain: in a list only the button itself may react, not the whole row
        .buttonStyle(.borderless)
        .accessibilityLabel(Text("Start"))
    }
}

/// A window in which something is entered: a button to leave at the top and below it the cards
struct GlassEntry<Content: View>: View {
    let title: LocalizedStringKey
    var closeTitle: LocalizedStringKey = "Close"
    let page: GlassPage.Kind
    let close: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var isTyping = false

    var body: some View {
        VStack(spacing: 0) {
            GlassHeader(title: title, lines: 2) {
                GlassPill(title: closeTitle, action: close)
            } trailing: {
                if isTyping {
                    GlassPill(title: "Done") { UIApplication.shared.endEditing() }
                }
            }
            ScrollView {
                VStack(spacing: 11) { content() }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        .background { GlassPage(kind: page) }
        .watchKeyboard($isTyping)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// The main number of such a window
struct GlassEntryNumber: View {
    let title: LocalizedStringKey
    @Binding var value: Decimal
    let formatter: NumberFormatter
    let unit: String
    let color: Color
    let textColor: Color
    var numberColor: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(textColor)
            GlassNumberField(
                value: $value,
                formatter: formatter,
                unit: unit,
                size: 56,
                color: numberColor,
                autofocus: true
            )
        }
        .padding(15)
        .glassCard(26, tint: color, strength: 0.3)
    }
}

/// One of several numbers of such a window, with its unit behind it. All units get the same room.
struct GlassEntryRow: View {
    let title: String
    let color: Color
    @Binding var value: Decimal
    let formatter: NumberFormatter
    let unit: String
    var autofocus = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: title)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Spacer(minLength: 8)
            DecimalTextField(
                "0",
                value: $value,
                formatter: formatter,
                autofocus: autofocus,
                liveEditing: true,
                clearsToZero: true
            )
            .environment(\.isGlassForm, true)
            Text(verbatim: unit)
                .font(.system(size: 15))
                .foregroundStyle(AppTheme(palette, colorScheme).secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 28, alignment: .leading)
        }
        .padding(.vertical, 7)
        .frame(minHeight: 50)
    }
}

/// Asks for the name of a new preset
struct GlassNameSheet: View {
    let title: LocalizedStringKey
    @Binding var name: String
    let color: Color
    let page: GlassPage.Kind
    let isAllowed: (String) -> Bool
    let save: () -> Void
    let cancel: () -> Void

    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        VStack(spacing: 14) {
            GlassHeader(title: title) {
                GlassPill(title: "Cancel", action: cancel)
            } trailing: {
                EmptyView()
            }
            TextField("Name", text: $name)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(theme.label)
                .focused($isFocused)
                .submitLabel(.done)
                .padding(.horizontal, 16)
                .frame(minHeight: 56)
                .glassCard(20)
                .padding(.horizontal, 16)
            GlassAction(
                title: NSLocalizedString("Save", comment: ""),
                color: color,
                enabled: isAllowed(name),
                action: save
            )
            .padding(.horizontal, 16)
            Spacer(minLength: 0)
        }
        .background { GlassPage(kind: page) }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .presentationDetents([.height(270), .medium])
        .onAppear { isFocused = true }
    }
}

/// A page of the settings. The rows stay exactly as they are, each one only gets a tile of its own.
struct GlassForm<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        Form {
            Group { content() }
                .listRowBackground(GlassTile())
                .listRowSeparator(.hidden)
        }
        .listRowSpacing(7)
        .scrollContentBackground(.hidden)
        .background { GlassPage(kind: .home) }
        .environment(\.isGlassForm, true)
    }
}

/// Below the list while a number is typed: the same arrow as in Food and Bolus
struct GlassKeyboardRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        HStack {
            Spacer()
            GlassRound(
                systemImage: "keyboard.chevron.compact.down",
                size: 54,
                color: AppTheme(palette, colorScheme).insulinText
            ) { UIApplication.shared.endEditing() }
                .accessibilityLabel(Text("Hide"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

extension View {
    /// The unit of a number under the name of the setting. Beside the number it pushed the field to the left,
    /// each unit by another width.
    func unitBelow(_ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            self
            Text(verbatim: unit).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

/// The surface of one row
struct GlassTile: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(
                LinearGradient(
                    colors: theme.dark ? [Color(white: 0.27).opacity(0.85), Color(white: 0.2).opacity(0.75)] :
                        [.white.opacity(0.96), .white.opacity(0.66)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
    }
}

/// A menu whose value stands in a field with an arrow, the name in front of it
struct GlassPicker<Name: View, Selection: Hashable, Content: View>: View {
    @Binding var selection: Selection
    let label: Name
    let content: () -> Content

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    init(selection: Binding<Selection>, label: Name, @ViewBuilder content: @escaping () -> Content) {
        _selection = selection
        self.label = label
        self.content = content
    }

    var body: some View {
        HStack(spacing: 8) {
            label
            Spacer(minLength: 0)
            Picker(selection: $selection, label: label) { content() }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(AppTheme(palette, colorScheme).insulinText)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.tertiarySystemFill)))
        }
    }
}

extension GlassPicker where Name == Text {
    init(_ title: LocalizedStringKey, selection: Binding<Selection>, @ViewBuilder content: @escaping () -> Content) {
        self.init(selection: selection, label: Text(title), content: content)
    }
}

private struct GlassFormKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// On the pages with tiles the numbers stand in fields of their own
    var isGlassForm: Bool {
        get { self[GlassFormKey.self] }
        set { self[GlassFormKey.self] = newValue }
    }
}

extension View {
    /// A card as a row of a list, so that it can be swiped
    func glassListRow(top: CGFloat = 5, bottom: CGFloat = 5) -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: top, leading: 16, bottom: bottom, trailing: 16))
    }

    func glassList() -> some View {
        listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .environment(\.defaultMinListRowHeight, 10)
    }

    /// A tap anywhere next to the number closes the keyboard. Buttons and switches still work with the same tap.
    func closesKeyboardOnTap() -> some View {
        background(KeyboardCloser().accessibilityHidden(true))
    }
}

private struct KeyboardCloser: UIViewRepresentable {
    func makeUIView(context _: Context) -> CloserView { CloserView() }
    func updateUIView(_: CloserView, context _: Context) {}

    final class CloserView: UIView, UIGestureRecognizerDelegate {
        private weak var screen: UIView?

        private lazy var tap: UITapGestureRecognizer = {
            let tap = UITapGestureRecognizer(target: self, action: #selector(close))
            tap.cancelsTouchesInView = false
            tap.delaysTouchesEnded = false
            tap.delegate = self
            return tap
        }()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable) required init?(coder _: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            screen?.removeGestureRecognizer(tap)
            screen = window == nil ? nil : ownScreen
            screen?.addGestureRecognizer(tap)
        }

        /// The view of the screen this belongs to, not the whole window
        private var ownScreen: UIView? {
            var responder: UIResponder? = self
            while let current = responder {
                if let controller = current as? UIViewController { return controller.view }
                responder = current.next
            }
            return nil
        }

        @objc private func close() {
            screen?.endEditing(true)
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // A tap in a number moves the cursor or goes to another number
            var view = touch.view
            while let current = view {
                if current is UITextField || current is UITextView { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(
            _: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

/// Times and lengths on the glass screens
enum GlassTime {
    /// "2 h 30 min"
    static func length(_ minutes: Int) -> String {
        let hour = "\u{00A0}" + NSLocalizedString("h", comment: "abbreviation for hours")
        let minute = "\u{00A0}" + NSLocalizedString("min", comment: "Short form for minutes")
        guard minutes >= 60 else { return "\(minutes)" + minute }
        return "\(minutes / 60)" + hour + (minutes % 60 > 0 ? " \(minutes % 60)" + minute : "")
    }

    static func length(_ minutes: Decimal) -> String {
        length(Int(truncating: minutes as NSDecimalNumber))
    }
}
