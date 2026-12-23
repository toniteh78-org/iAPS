import SwiftUI

struct BolusView: View {
    @EnvironmentObject var state: WatchStateModel

    @State private var steps = 0.0
    /// Changed by hand: a new recommendation does not replace it
    @State private var isTouched = false
    @FocusState private var hasCrown: Bool

    private var increment: Decimal {
        let value = state.bolusIncrement ?? 0.1
        return value > 0 ? value : 0.1
    }

    private var maxSteps: Double {
        let limit = Double(truncating: (state.maxBolus ?? 5) as NSNumber) / Double(truncating: increment as NSNumber)
        return max((limit + 0.000001).rounded(.down), 0)
    }

    /// Always whole steps of the pump and never over the limit
    private var amount: Decimal {
        Decimal(Int(min(max(steps.rounded(), 0), maxSteps))) * increment
    }

    private func text(_ value: Decimal) -> String {
        let digits = increment > 0.05 ? 1 : 2
        return WatchFormat.number(Double(truncating: value as NSNumber), digits, minimum: digits)
    }

    var body: some View {
        // Not a Group: its onDisappear would also run when the confirmation comes
        ZStack {
            if state.isConfirmationBolusViewActive {
                BolusConfirmationView()
            } else {
                choose
            }
        }
        .background { WatchPage(color: WatchColor.insulin) }
        .onDisappear { state.forgetBolus() }
    }

    private var choose: some View {
        VStack(spacing: 3) {
            GeometryReader { geo in
                let size = min(geo.size.height, geo.size.width - 74)
                HStack(spacing: 5) {
                    round("minus") { steps = max(steps.rounded() - 1, 0) }
                    ring.frame(width: size, height: size)
                    round("plus") { steps = min(steps.rounded() + 1, maxSteps) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Group {
                if let recommended = state.freshRecommendation {
                    Text(NSLocalizedString("recommended", comment: "Watch, bolus") + " " + text(recommended) + WatchFormat.units)
                } else {
                    Text(verbatim: " ")
                }
            }
            .font(.system(size: 12))
            .foregroundColor(Color(red: 0.56, green: 0.78, blue: 1))
            .lineLimit(1)
            .minimumScaleFactor(0.7)

            Button {
                WKInterfaceDevice.current().play(.click)
                state.addBolus(amount: Double(truncating: amount as NSNumber))
            } label: {
                Text("Give Bolus")
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .watchCapsule(tint: Color(red: 0.08, green: 0.39, blue: 0.9), strength: 0.9)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(amount <= 0)
            .opacity(amount <= 0 ? 0.45 : 1)
        }
        .padding(.horizontal, 4)
        .onAppear {
            useRecommendation()
            hasCrown = true
        }
        .onChange(of: state.lastUpdate) { _ in useRecommendation() }
    }

    private func useRecommendation() {
        guard !isTouched, state.pendingBolus == nil else { return }
        let value = Double(truncating: ((state.freshRecommendation ?? 0) / increment) as NSNumber)
        steps = min(max(value.rounded(), 0), maxSteps)
    }

    private var ring: some View {
        let part = maxSteps > 0 ? min(steps.rounded() / maxSteps, 1) : 0
        return ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(Color(white: 0.2), style: StrokeStyle(lineWidth: 8, lineCap: .butt))
                .rotationEffect(.degrees(135))
                .padding(4)
            Circle()
                .trim(from: 0, to: 0.75 * part)
                .stroke(WatchColor.insulin, style: StrokeStyle(lineWidth: 8, lineCap: .butt))
                .rotationEffect(.degrees(135))
                .padding(4)
            VStack(spacing: -1) {
                Text(text(amount))
                    .font(.system(size: 30, weight: .bold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                Text("units").font(.system(size: 11)).foregroundColor(WatchColor.label)
                    .minimumScaleFactor(0.6)
            }
            .lineLimit(1)
            .foregroundColor(.white)
            .padding(15)
        }
        .contentShape(Circle())
        .focusable(true)
        .focused($hasCrown)
        .focusEffectDisabled()
        .digitalCrownRotation(
            Binding(
                get: { steps },
                set: { new in
                    if abs(new - steps) > 0.001 { isTouched = true }
                    steps = new
                }
            ),
            from: 0,
            through: max(maxSteps, 1),
            by: 1,
            sensitivity: .medium,
            isContinuous: false,
            isHapticFeedbackEnabled: true
        )
    }

    private func round(_ name: String, action: @escaping () -> Void) -> some View {
        Button {
            WKInterfaceDevice.current().play(.click)
            isTouched = true
            action()
        } label: {
            Image(systemName: name)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 32, height: 32)
                .watchCapsule()
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

struct BolusView_Previews: PreviewProvider {
    static var previews: some View {
        let state = WatchStateModel()
        state.bolusRecommended = 3
        state.bolusIncrement = 0.05
        return BolusView().environmentObject(state)
    }
}
