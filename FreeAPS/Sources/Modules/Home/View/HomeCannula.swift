import SwiftUI

// The cannula on the home screen: a button above the battery with its age, and the card which opens from it.
// Both only show and answer RptCannula, the same reminder as in the notifications, on the watch and in the report.

private struct CannulaState {
    let used: TimeInterval?
    let interval: TimeInterval
    let isCalling: Bool

    init(_ cannula: RptCannula, _ now: Date) {
        used = cannula.changed.map { max(now.timeIntervalSince($0), 0) }
        interval = max(cannula.interval, 1)
        isCalling = cannula.isCalling
    }

    var left: TimeInterval { interval - (used ?? 0) }
    var isOver: Bool { used != nil && left <= 0 }
    /// The last six hours, as on the watch and in the report
    var isSoon: Bool { used != nil && left <= 6 * 3600 }

    func color(_ theme: AppTheme) -> Color {
        guard used != nil else { return theme.secondary }
        if isOver { return theme.low }
        if isSoon { return theme.high }
        return theme.dark ? Color(red: 0.25, green: 0.78, blue: 0.88) : Color(red: 0.12, green: 0.62, blue: 0.72)
    }
}

/// Always there. Orange for the last six hours, red when the time is over, and glowing until the user has answered.
struct HomeCannulaPill: View {
    let isOpen: Bool
    let action: () -> Void

    @ObservedObject private var cannula = RptCannula.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    init(isOpen: Bool, action: @escaping () -> Void) {
        self.isOpen = isOpen
        self.action = action
    }

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            // The first entry is the full minute before now
            pill(CannulaState(cannula, max(timeline.date, Date())))
        }
    }

    private func pill(_ state: CannulaState) -> some View {
        let theme = AppTheme(palette, colorScheme)
        let color = state.color(theme)
        // Postponed or removed: only the ring stays red
        let isTinted = state.isOver ? state.isCalling : state.isSoon

        return Button(action: action) {
            HStack(spacing: 6) {
                CannulaRing(fraction: (state.used ?? 0) / state.interval, color: color, track: theme.track, size: 23)
                Text(state.used.map { RptCannula.short($0) } ?? "--")
                    .font(.system(size: 14.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(theme.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38)
            .glassCapsule(tint: isTinted ? color : nil, strength: 0.34)
            .background { if state.isCalling, !isOpen { HomeCannulaGlow(color: color) } }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(NSLocalizedString("Cannula", comment: "")))
        .accessibilityValue(Text(state.used.map { RptCannula.long($0) } ?? "--"))
    }
}

/// Swells and fades slowly
private struct HomeCannulaGlow: View {
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isBright = false

    var body: some View {
        ZStack {
            Capsule().fill(color.opacity(0.4)).padding(-5).blur(radius: 7)
            Capsule().fill(color.opacity(0.22)).padding(-5)
        }
        .opacity(isBright || reduceMotion ? 1 : 0.15)
        .animation(reduceMotion ? nil : .easeInOut(duration: 1.2).repeatForever(autoreverses: true), value: isBright)
        .onAppear { isBright = true }
        .allowsHitTesting(false)
    }
}

/// Opens below the tiles
struct HomeCannulaCard: View {
    let close: () -> Void

    @ObservedObject private var cannula = RptCannula.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    init(close: @escaping () -> Void) {
        self.close = close
    }

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            card(CannulaState(cannula, max(timeline.date, Date())))
        }
    }

    private func card(_ state: CannulaState) -> some View {
        let theme = AppTheme(palette, colorScheme)
        let color = state.color(theme)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                CannulaRing(
                    fraction: (state.used ?? 0) / state.interval, color: color, track: theme.track, size: 34, lineWidth: 3.2
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        state.isOver ? NSLocalizedString("Time to change the cannula", comment: "") :
                            NSLocalizedString("Cannula", comment: "")
                    )
                    .font(.system(size: 16.5, weight: .bold))
                    .foregroundStyle(theme.label)
                    Text(detail(state))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(theme.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .padding(.bottom, 2)

            button(
                NSLocalizedString("I changed it", comment: "The cannula"), .white,
                tint: Color(red: 0.16, green: 0.63, blue: 0.32), strength: 0.92
            ) { cannula.changedByHand(Date()) }

            // With much time left there is nothing to postpone
            if state.isSoon {
                Text(NSLocalizedString("Postpone", comment: "The change of the cannula"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.secondary)
                    .padding(.horizontal, 4)
                    .padding(.bottom, -5)
                HStack(spacing: 8) {
                    button(NSLocalizedString("1 hour", comment: ""), theme.insulinText) {
                        cannula.postpone(until: Date().addingTimeInterval(3600))
                    }
                    button(NSLocalizedString("4 hours", comment: ""), theme.insulinText) {
                        cannula.postpone(until: Date().addingTimeInterval(4 * 3600))
                    }
                    button(NSLocalizedString("Until tomorrow", comment: ""), theme.insulinText) {
                        cannula.postpone(until: RptCannula.tomorrow())
                    }
                }
                button(NSLocalizedString("Remove for this cannula", comment: ""), theme.lowText) { cannula.dismiss() }
            }
        }
        .padding(14)
        .glassCard(20, tint: state.isSoon ? color : nil, strength: 0.2)
    }

    private func detail(_ state: CannulaState) -> String {
        guard let used = state.used, let due = cannula.due else {
            return NSLocalizedString("No change recorded yet", comment: "The cannula")
        }
        let age = String(format: NSLocalizedString("In use for %@", comment: "The cannula"), RptCannula.long(used))
        guard !state.isOver else { return age }
        return age + " · " + String(
            format: NSLocalizedString("To be changed %@", comment: "The cannula"),
            due.formatted(.dateTime.weekday(.abbreviated).hour().minute())
        )
    }

    private func button(
        _ title: String, _ color: Color, tint: Color? = nil, strength: Double = 0.3, action: @escaping () -> Void
    ) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            action()
            close()
        } label: {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 46)
                .glassCapsule(tint: tint, strength: strength)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
