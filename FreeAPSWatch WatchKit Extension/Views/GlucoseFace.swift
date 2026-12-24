import SwiftUI

/// The large middle field of the watch face: glucose, arrow, change, age and the curve.
struct GlucoseFace: View {
    let state: WatchState?
    /// The moment for which the face is drawn. The system shows each entry at its own time.
    let date: Date

    /// Also made by the complication controller, which is not bound to the main actor
    nonisolated init(state: WatchState?, date: Date) {
        self.state = state
        self.date = date
    }

    private var age: TimeInterval? {
        state?.glucoseDate.map { date.timeIntervalSince($0) }
    }

    private var isOld: Bool { (age ?? .infinity) > WatchFormat.oldAfter }

    private var color: Color {
        guard !isOld else { return WatchColor.old }
        return WatchCurve.numberColor(state?.glucoseValue, state?.lowLimit, state?.highLimit)
    }

    private var ageText: String {
        guard let age else { return "--" }
        let minutes = max(Int(age / 60), 0)
        return minutes > 180 ? "> 3 " + NSLocalizedString("h", comment: "abbreviation for hours") :
            "\(minutes)" + WatchFormat.minutes
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .center, spacing: 6) {
                Text(state?.glucose ?? "--")
                    .font(.system(size: 44, weight: .heavy))
                    .monospacedDigit()
                    .foregroundColor(color)
                    .minimumScaleFactor(0.6)
                    // The curve may not take its height, only a long number makes it smaller
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: 35)
                    .layoutPriority(1)
                if isOld {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(NSLocalizedString("old", comment: "Live activity, the glucose reading is old"))
                        Text(ageText)
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(WatchColor.oldText)
                } else {
                    Text(state?.trend ?? "")
                        .font(.system(size: 23, weight: .heavy))
                        .foregroundColor(color)
                        .minimumScaleFactor(0.5)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(state?.delta ?? "").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                        Text(ageText).font(.system(size: 12, weight: .medium)).foregroundColor(WatchColor.label)
                    }
                    .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .frame(height: 37)

            WatchCurve(state: state, isOld: isOld)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Two hours back and an hour and a half ahead
struct WatchCurve: View {
    let state: WatchState?
    let isOld: Bool

    private static let back: Double = 2 * 3600
    private static let ahead: Double = 90 * 60

    static func color(_ glucose: Int?, _ low: Int?, _ high: Int?) -> Color {
        guard let glucose else { return .white }
        if glucose < low ?? 70 { return WatchColor.low }
        return glucose > high ?? 180 ? WatchColor.high : WatchColor.inRange
    }

    /// The same, brighter, for the number itself
    static func numberColor(_ glucose: Int?, _ low: Int?, _ high: Int?) -> Color {
        guard let glucose else { return .white }
        if glucose < low ?? 70 { return WatchColor.lowNumber }
        return glucose > high ?? 180 ? WatchColor.highNumber : WatchColor.inRangeNumber
    }

    var body: some View {
        GeometryReader { geo in
            let low = Double(state?.lowLimit ?? 70)
            let high = Double(state?.highLimit ?? 180)
            let readings = (state?.readings ?? []).sorted { $0.time < $1.time }
            let ahead = isOld ? [] : Array((state?.predictions ?? []).prefix(19).dropFirst())
            let now = readings.last?.time ?? 0
            let shown = readings.filter { $0.time >= now - Self.back }
            let all = shown.map { Double($0.glucose) } + ahead.map(Double.init)
            let bottom = min((all.min() ?? low) - 8, low - 10)
            let top = max((all.max() ?? high) + 8, high + 10)
            let x: (Double) -> CGFloat = { CGFloat(($0 + Self.back) / (Self.back + Self.ahead)) * geo.size.width }
            let y: (Double) -> CGFloat = { CGFloat(1 - ($0 - bottom) / max(top - bottom, 1)) * geo.size.height }

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(WatchColor.inRange.opacity(0.18))
                    .frame(width: geo.size.width, height: max(y(low) - y(high), 0))
                    .offset(y: y(high))

                ForEach(Array(zip(shown, shown.dropFirst()).enumerated()), id: \.offset) { _, pair in
                    if pair.1.time - pair.0.time < 16 * 60 {
                        Path { path in
                            path.move(to: CGPoint(x: x(pair.0.time - now), y: y(Double(pair.0.glucose))))
                            path.addLine(to: CGPoint(x: x(pair.1.time - now), y: y(Double(pair.1.glucose))))
                        }
                        .stroke(
                            isOld ? WatchColor.old :
                                Self.color((pair.0.glucose + pair.1.glucose) / 2, state?.lowLimit, state?.highLimit),
                            style: StrokeStyle(lineWidth: 2.4, lineCap: .round)
                        )
                    }
                }

                Path { path in
                    for (step, value) in ahead.enumerated() {
                        let point = CGPoint(x: x(Double(step + 1) * 300), y: y(Double(value)))
                        path.addEllipse(in: CGRect(x: point.x - 1.1, y: point.y - 1.1, width: 2.2, height: 2.2))
                    }
                }
                .fill(WatchColor.insulin)

                if let last = shown.last {
                    Circle()
                        .fill(isOld ? WatchColor.old : Self.color(last.glucose, state?.lowLimit, state?.highLimit))
                        .frame(width: 5.5, height: 5.5)
                        .padding(1.2)
                        .background(Circle().fill(Color.white))
                        .position(x: x(0), y: y(Double(last.glucose)))
                }
            }
        }
    }
}
