import SwiftUI

/// What has been sent to the phone, for the screen with the tick
struct WatchConfirmation {
    let symbol: String
    let color: Color
    let glow: Color
    /// While the phone has not answered yet
    let waiting: LocalizedStringKey
    let done: LocalizedStringKey
    let value: String
    let detail: String

    static func meal(carbs: Int, fat: Int, protein: Int) -> WatchConfirmation {
        func text(_ name: String, _ grams: Int) -> String? {
            grams > 0 ? NSLocalizedString(name, comment: "") + " \(grams)" + WatchFormat.gram : nil
        }
        let others = [text("Fat", fat), text("Protein", protein)].compactMap { $0 }
        return WatchConfirmation(
            symbol: ActionSymbol.food,
            color: WatchColor.carbs,
            glow: WatchColor.carbsButton,
            waiting: "Saving the food…",
            done: "Food saved",
            value: "\(carbs)" + WatchFormat.gram,
            detail: others.joined(separator: " · ")
        )
    }

    /// The phone has taken it. That the pump gives it is seen on the first screen.
    static func bolus(_ amount: Double) -> WatchConfirmation {
        WatchConfirmation(
            symbol: ActionSymbol.bolus,
            color: WatchColor.insulin,
            glow: WatchColor.insulinButton,
            waiting: "Sending…",
            done: "Bolus sent",
            value: WatchBolusText.units(amount) + WatchFormat.units,
            detail: NSLocalizedString("to the pump", comment: "Watch, below: Bolus sent 2.0 U")
        )
    }

    static func profile(_ presets: [OverridePresets_], id: String) -> WatchConfirmation {
        let isStop = id == "cancel"
        let preset = presets.first { isStop ? $0.until.map { $0 > Date() } ?? false : $0.id == id }
        return WatchConfirmation(
            symbol: ActionSymbol.profile,
            color: WatchColor.profileNumber,
            glow: WatchColor.profileButton,
            waiting: "Sending…",
            done: isStop ? "Profile stopped" : "Profile started",
            value: preset?.name ?? "",
            detail: isStop ? "" : text(preset?.percentage.map { "\($0)%" }, preset?.minutes)
        )
    }

    static func target(_ presets: [TempTargetWatchPreset], id: String) -> WatchConfirmation {
        let isStop = id == "cancel"
        let preset = presets.first { isStop ? $0.until.map { $0 > Date() } ?? false : $0.id == id }
        return WatchConfirmation(
            symbol: ActionSymbol.target,
            color: WatchColor.inRangeNumber,
            glow: WatchColor.targetButton,
            waiting: "Sending…",
            done: isStop ? "Target stopped" : "Target started",
            value: preset?.name ?? "",
            detail: isStop ? "" : text(preset?.value, preset?.minutes)
        )
    }

    private static func text(_ value: String?, _ minutes: Int?) -> String {
        let time = minutes.flatMap { $0 > 0 ? WatchFormat.duration(Double($0) * 60) : nil }
        return [value, time].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Waits for the phone, then says what was saved, sent or started. Without an answer it stays until it is closed.
struct ConfirmationView: View {
    let subject: WatchConfirmation?
    let success: Bool?
    let close: () -> Void

    var body: some View {
        Group {
            if success == false {
                failure
            } else {
                VStack(spacing: 3) {
                    if success == true { tick } else { waiting }
                    if let subject {
                        Text(success == true ? subject.done : subject.waiting)
                            .font(.system(size: 19, weight: .bold))
                            .padding(.top, 5)
                        if !subject.value.isEmpty {
                            Text(subject.value)
                                .font(.system(size: 25, weight: .bold))
                                .foregroundColor(subject.color)
                        }
                        if success == true, !subject.detail.isEmpty {
                            Text(subject.detail).font(.system(size: 13)).foregroundColor(WatchColor.label)
                        }
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            }
        }
        .multilineTextAlignment(.center)
        .foregroundColor(.white)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { WatchPage(color: glow, strength: 0.6) }
    }

    private var glow: Color {
        switch success {
        case .some(true): return WatchColor.targetButton
        case .some(false): return WatchColor.low
        case .none: return subject?.glow ?? .gray
        }
    }

    private var tick: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 34, weight: .bold))
            .frame(width: 70, height: 70)
            .watchCapsule(tint: WatchColor.inRange, strength: 0.85)
            .transition(.scale.combined(with: .opacity))
            .accessibilityHidden(true)
    }

    private var waiting: some View {
        ZStack {
            WaitingRing(color: subject?.color ?? .white)
            Image(systemName: subject?.symbol ?? "ellipsis")
                .font(.system(size: 26, weight: .semibold))
                .foregroundColor(subject?.color ?? .white)
        }
        .frame(width: 70, height: 70)
        .accessibilityHidden(true)
    }

    private var failure: some View {
        ScrollView {
            VStack(spacing: 5) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundColor(WatchColor.low)
                    .accessibilityHidden(true)
                Text("No confirmation")
                    .font(.system(size: 19, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                // No "Try again" here: a bolus which has arrived after all would be given twice
                Text("Look at the phone before you try again.").font(.system(size: 14, weight: .medium))
                Button(action: close) {
                    Text("Close")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .watchCapsule(tint: .white, strength: 0.2)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 5)
            }
        }
    }
}

private struct WaitingRing: View {
    let color: Color

    @State private var turns = false

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.18), lineWidth: 6)
            Circle()
                .trim(from: 0, to: 0.3)
                .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(turns ? 270 : -90))
                .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: turns)
        }
        .padding(3)
        .onAppear { turns = true }
    }
}

struct ConfirmationView_Previews: PreviewProvider {
    static var previews: some View {
        ConfirmationView(subject: .bolus(2), success: true, close: {})
        ConfirmationView(subject: .meal(carbs: 50, fat: 0, protein: 0), success: nil, close: {})
        ConfirmationView(subject: nil, success: false, close: {})
    }
}

struct BlinkingView: View {
    let count: UInt
    let size: CGFloat

    var body: some View {
        GeometryReader { geometry in
            ForEach(0 ..< Int(count)) { index in
                item(forIndex: index, in: geometry.size)
                    .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .animation(.none, value: false)
        .aspectRatio(contentMode: .fit)
        .onAppear {
            scale = 1
            opacity = 1
        }
    }

    @State var scale = 0.5
    @State var opacity = 0.25

    func animation(index: Int) -> Animation {
        Animation
            .default
            .repeatCount(.max, autoreverses: true)
            .delay(Double(index) / Double(count) / 2)
    }

    private func item(forIndex index: Int, in geometrySize: CGSize) -> some View {
        let angle = 2 * CGFloat.pi / CGFloat(count) * CGFloat(index)
        let x = (geometrySize.width / 2 - size / 2) * cos(angle)
        let y = (geometrySize.height / 2 - size / 2) * sin(angle)
        return Circle()
            .frame(width: size, height: size)
            .scaleEffect(scale)
            .opacity(opacity)
            .animation(animation(index: index), value: scale)
            .animation(animation(index: index), value: opacity)
            .offset(x: x, y: y)
    }
}
