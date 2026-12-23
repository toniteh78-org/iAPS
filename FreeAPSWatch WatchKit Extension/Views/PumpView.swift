import SwiftUI

struct PumpView: View {
    @EnvironmentObject var state: WatchStateModel

    var body: some View {
        ScrollView {
            VStack(spacing: 5) {
                reservoir
                cannula
                battery
                loop
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle(Text("Pump"))
        .containerBackground(for: .navigation) { WatchPage(color: Color(red: 0.2, green: 0.55, blue: 0.65)) }
    }

    /// Orange as on the phone: when 200 units would be filled to less than a seventh
    private var reservoir: some View {
        let amount = state.full?.reservoir
        let emptyPart = 1 - ((amount ?? 0) + 10) * 1.2 / 200
        return row(
            "Reservoir",
            state.full?.reservoirText.map { $0 + WatchFormat.units } ?? "--",
            (amount ?? 0) / 300,
            amount == nil ? WatchColor.old : emptyPart > 0.85 ? WatchColor.high : WatchColor.insulin
        )
    }

    private var cannula: some View {
        let used = state.full?.cannulaDate.map { max(state.timerDate.timeIntervalSince($0), 0) }
        let limit = max(state.full?.cannulaLimit ?? 3 * 86400, 1)
        let left = limit - (used ?? 0)
        return row(
            "Cannula",
            used.map { WatchFormat.number($0 / 86400, 1, minimum: 1) + " " + NSLocalizedString("days", comment: "") } ?? "--",
            (used ?? 0) / limit,
            used == nil ? WatchColor.old : left <= 0 ? WatchColor.low : left <= 6 * 3600 ? WatchColor.high : WatchColor.cannula
        )
    }

    private var battery: some View {
        let percent = state.full?.battery
        return row(
            "Battery",
            percent.map { "\($0)%" } ?? "--",
            Double(percent ?? 0) / 100,
            percent == nil ? WatchColor.old :
                (percent ?? 0) <= 10 ? WatchColor.low : (percent ?? 0) <= 20 ? WatchColor.high : WatchColor.inRange
        )
    }

    private var loop: some View {
        let age = state.lastLoopDate.map { max(state.timerDate.timeIntervalSince($0), 0) }
        let isKnown = (age ?? .infinity) < 86400
        return row(
            "Loop",
            isKnown ? "\(Int((age ?? 0) / 60))" + WatchFormat.minutes : "--",
            isKnown ? 1 : 0,
            isKnown ? WatchLoop.color(state.lastLoopDate) : WatchColor.old
        )
    }

    private func row(_ title: LocalizedStringKey, _ value: String, _ fraction: Double, _ color: Color) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(title).font(.system(size: 14)).foregroundColor(.white.opacity(0.9))
                Spacer(minLength: 4)
                Text(value).font(.system(size: 17, weight: .bold)).foregroundColor(color)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            WatchBar(fraction: fraction, color: color)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 44)
        .watchGlass(16)
        .accessibilityElement(children: .combine)
    }
}
