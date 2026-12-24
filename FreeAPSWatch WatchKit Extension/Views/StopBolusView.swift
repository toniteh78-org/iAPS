import SwiftUI

enum WatchBolusText {
    static func units(_ value: Double) -> String {
        WatchFormat.number(value, 2, minimum: 1)
    }

    /// "1,2 of 3,0 U", or only the percentage while the amount is not known
    static func givenOfAmount(_ bolus: WatchBolus) -> String {
        guard bolus.amount > 0 else { return "\(Int((bolus.progress * 100).rounded()))%" }
        return units(given(bolus)) + " " + ofAmount(bolus.amount)
    }

    static func ofAmount(_ amount: Double) -> String {
        NSLocalizedString("of", comment: "Given 1.2 of 3.0 U") + " " + units(amount) + WatchFormat.units
    }

    /// Rounded down to 0.05, never more than was really given
    static func given(_ bolus: WatchBolus) -> Double {
        (bolus.amount * bolus.progress * 20 + 0.000001).rounded(.down) / 20
    }
}

/// The running bolus with its stop button. "Stopped" stands here only after the pump has confirmed it.
struct StopBolusView: View {
    @EnvironmentObject var state: WatchStateModel

    var body: some View {
        content
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { WatchPage(color: pageColor) }
    }

    private var pageColor: Color {
        switch state.bolusStop {
        case .ready,
             .sending: return WatchColor.insulin
        case .stopped: return WatchColor.inRange
        case .finished: return Color(white: 0.45)
        case .unknown: return WatchColor.high
        case .failed,
             .noPhone: return WatchColor.low
        }
    }

    @ViewBuilder private var content: some View {
        switch state.bolusStop {
        case .ready,
             .sending:
            running
        case let .stopped(delivered, amount):
            message(
                "checkmark.circle.fill",
                WatchColor.inRange,
                "Stopped",
                givenText(delivered, amount),
                NSLocalizedString("the pump has confirmed", comment: "The bolus is stopped"),
                canRetry: false
            )
        case .noPhone:
            message(
                "exclamationmark.circle.fill",
                WatchColor.low,
                "NOT stopped",
                NSLocalizedString("No connection to the phone. Stop it there.", comment: "The bolus goes on"),
                nil,
                canRetry: true
            )
        case let .failed(error):
            message(
                "exclamationmark.circle.fill",
                WatchColor.low,
                "NOT stopped",
                NSLocalizedString("The pump did not confirm it.", comment: "The bolus goes on"),
                error.isEmpty ? nil : error,
                canRetry: true
            )
        case .unknown:
            message(
                "questionmark.circle.fill",
                WatchColor.high,
                "No confirmation",
                NSLocalizedString("Look at the phone or the pump.", comment: "It is not known whether the bolus is stopped"),
                nil,
                canRetry: true
            )
        case .finished:
            message(
                "checkmark.circle.fill",
                Color(white: 0.7),
                "Finished",
                NSLocalizedString("This bolus is not running any more.", comment: ""),
                nil,
                canRetry: false
            )
        }
    }

    /// Dana does not tell how much was given. Nothing is guessed then.
    private func givenText(_ delivered: Double?, _ amount: Double?) -> String {
        guard let delivered, let amount else {
            return NSLocalizedString("The given amount is on the phone.", comment: "")
        }
        let given = NSLocalizedString("given", comment: "Given 1.2 of 3.0 U")
        return given + " " + WatchBolusText.units(delivered) + " " + WatchBolusText.ofAmount(amount)
    }

    // MARK: Running

    private var isSending: Bool { state.bolusStop == .sending }

    private var running: some View {
        VStack(spacing: 6) {
            if let bolus = state.bolusToStop {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.2), lineWidth: 8)
                    Circle()
                        .trim(from: 0, to: bolus.progress)
                        .stroke(WatchColor.insulin, style: StrokeStyle(lineWidth: 8))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text(
                            bolus.amount > 0 ? WatchBolusText.units(WatchBolusText.given(bolus)) :
                                "\(Int((bolus.progress * 100).rounded()))%"
                        )
                        .font(.system(size: 30, weight: .bold))
                        .monospacedDigit()
                        if bolus.amount > 0 {
                            Text(WatchBolusText.ofAmount(bolus.amount)).font(.system(size: 13))
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(12)
                    .opacity(isSending ? 0.6 : 1)
                }
                .padding(4)
                .frame(maxHeight: .infinity)
            }

            Button { state.stopBolus() } label: {
                HStack(spacing: 8) {
                    if isSending {
                        ProgressView().frame(width: 18, height: 18)
                    } else {
                        Image(systemName: "stop.fill").font(.system(size: 17, weight: .bold))
                    }
                    Text(isSending ? LocalizedStringKey("Stopping…") : LocalizedStringKey("Stop"))
                        .font(.system(size: 19, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .watchCapsule(tint: WatchColor.low, strength: isSending ? 0.35 : 0.85)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isSending)
        }
        .padding(.horizontal, 6)
    }

    // MARK: Result

    private func message(
        _ image: String,
        _ color: Color,
        _ title: LocalizedStringKey,
        _ text: String,
        _ detail: String?,
        canRetry: Bool
    ) -> some View {
        ScrollView {
            VStack(spacing: 5) {
                Image(systemName: image)
                    .font(.system(size: 40, weight: .bold))
                    .foregroundColor(color)
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 21, weight: .bold))
                Text(text).font(.system(size: 15, weight: .medium))
                if let detail {
                    Text(detail).font(.system(size: 12)).foregroundColor(WatchColor.label)
                }
                Button {
                    if canRetry { state.stopBolus() } else { state.closeStop() }
                } label: {
                    Text(canRetry ? LocalizedStringKey("Try again") : LocalizedStringKey("Done"))
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .watchCapsule(tint: canRetry ? WatchColor.low : .white, strength: canRetry ? 0.85 : 0.2)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 5)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 6)
        }
    }
}
