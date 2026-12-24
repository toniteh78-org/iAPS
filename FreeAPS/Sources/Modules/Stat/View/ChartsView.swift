import Charts
import CoreData
import SwiftDate
import SwiftUI

struct ChartsView: View {
    @FetchRequest var fetchRequest: FetchedResults<Readings>

    @Binding var highLimit: Decimal
    @Binding var lowLimit: Decimal
    @Binding var units: GlucoseUnits
    /// The bar with low, in range and high stands beside the numbers instead of lying below the chart
    @Binding var standing: Bool

    private let conversionFactor = 0.0555

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private var theme: AppTheme { AppTheme(palette, colorScheme) }

    var body: some View {
        VStack(spacing: 14) {
            glucoseChart.frame(height: 180)
            if standing {
                HStack(spacing: 18) {
                    standingTIRchart.frame(height: 190)
                    VStack(alignment: .leading, spacing: 16) { groupedGlucose }
                }
            } else {
                lyingBar
                Rectangle().fill(theme.line).frame(height: 0.7)
                HStack(alignment: .firstTextBaseline, spacing: 8) { groupedGlucose }
            }
        }
        .padding(16)
        .glassCard(22)
    }

    init(
        filter: NSDate,
        _ highLimit: Binding<Decimal>,
        _ lowLimit: Binding<Decimal>,
        _ units: Binding<GlucoseUnits>,
        _ standing: Binding<Bool>
    ) {
        let request = NSFetchRequest<Readings>(entityName: "Readings")
    request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
    request.predicate = NSPredicate(format: "glucose > 0 AND date > %@", filter)
    // Load all values at once instead of one by one
    request.returnsObjectsAsFaults = false
    _fetchRequest = FetchRequest<Readings>(fetchRequest: request)
    _highLimit = highLimit
    _lowLimit = lowLimit
    _units = units
    _standing = standing
    }

    private struct Dot: Identifiable {
        let id: Int
        let date: Date
        let glucose: Int
    }

    /// Months of readings are far more dots than the screen has points and freeze the view.
    /// Every group keeps its lowest and highest reading and a few in between.
    /// The percentages are still calculated from all readings.
    private var dots: [Dot] {
        let all = fetchRequest.map { (date: $0.date ?? Date(), glucose: Int($0.glucose)) }
        func dot(_ i: Int) -> Dot { Dot(id: i, date: all[i].date, glucose: all[i].glucose) }
        let groups = 400
        guard all.count > groups * 5 else { return all.indices.map { dot($0) } }

        var out: [Dot] = []
        for g in 0 ..< groups {
            let first = all.count * g / groups
            let last = all.count * (g + 1) / groups - 1
            var low = first
            var high = first
            for i in first ... last {
                if all[i].glucose < all[low].glucose { low = i }
                if all[i].glucose > all[high].glucose { high = i }
            }
            let keep = Set([low, high, first, (first + last) / 2, (first + 3 * last) / 4])
            out.append(contentsOf: keep.sorted().map { dot($0) })
        }
        return out
    }

    var glucoseChart: some View {
        // Be aware of the low/lowLimit difference. lowLimit/highLimit is always in mg/dl, whereas low/high is configurable in settings
        let low = lowLimit * (units == .mmolL ? Decimal(conversionFactor) : 1)
        let high = highLimit * (units == .mmolL ? Decimal(conversionFactor) : 1)
        let readings = dots
        let count = fetchRequest.count
        // The symbol size when fewer readings are larger
        let sizeOfDataPoints: CGFloat = count < 20 ? 50 : count < 50 ? 35 : count > 2000 ? 5 : 15

        return Chart {
            RectangleMark(
                xStart: .value("Date", readings.last?.date ?? .now),
                xEnd: .value("Date", readings.first?.date ?? .now),
                yStart: .value("Low", Double(truncating: low as NSNumber)),
                yEnd: .value("High", Double(truncating: high as NSNumber))
            )
            .foregroundStyle(theme.inRange.opacity(0.15))
            ForEach(readings.filter({ $0.glucose > Int(highLimit) })) { item in
                PointMark(
                    x: .value("Date", item.date),
                    y: .value("High", Double(item.glucose) * (units == .mmolL ? self.conversionFactor : 1))
                )
                .foregroundStyle(theme.high)
                .symbolSize(sizeOfDataPoints)
            }
            ForEach(
                readings
                    .filter({
                        $0.glucose >= Int(lowLimit) && $0
                            .glucose <= Int(highLimit) })
            ) { item in
                PointMark(
                    x: .value("Date", item.date),
                    y: .value("In Range", Double(item.glucose) * (units == .mmolL ? conversionFactor : 1))
                )
                .foregroundStyle(theme.inRange)
                .symbolSize(sizeOfDataPoints)
            }
            ForEach(readings.filter({ $0.glucose < Int(lowLimit) })) { item in
                PointMark(
                    x: .value("Date", item.date),
                    y: .value("Low", Double(item.glucose) * (units == .mmolL ? conversionFactor : 1))
                )
                .foregroundStyle(theme.low)
                .symbolSize(sizeOfDataPoints)
            }
        }
        .chartYAxis {
            AxisMarks(
                values: [
                    0,
                    low,
                    high,
                    units == .mmolL ? 15 : 270
                ]
            )
        }
    }

    private var lyingBar: some View {
        let fetched = tir()
        let factor = units == .mmolL ? Decimal(conversionFactor) : 1
        let digits = units == .mmolL ? HomeFormat.mmol : HomeFormat.whole
        let low = HomeFormat.text(lowLimit * factor, digits)
        let high = HomeFormat.text(highLimit * factor, digits)

        return VStack(spacing: 7) {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(0 ..< 3, id: \.self) { index in
                        Rectangle()
                            .fill([theme.low, theme.inRange, theme.high][index])
                            .frame(width: geo.size.width * CGFloat(Double(truncating: fetched[index].decimal as NSNumber)) / 100)
                    }
                }
            }
            .frame(height: 13)
            .background(theme.track)
            .clipShape(Capsule())

            HStack(alignment: .top) {
                share("Low", fetched[0].decimal, "≤ " + low, theme.lowText, .leading)
                Spacer(minLength: 4)
                share("In Range", fetched[1].decimal, "> " + low + "  < " + high, theme.inRangeText, .center)
                Spacer(minLength: 4)
                share("High", fetched[2].decimal, "≥ " + high, theme.highText, .trailing)
            }
        }
    }

    private func share(
        _ title: String,
        _ percent: Decimal,
        _ limits: String,
        _ color: Color,
        _ alignment: HorizontalAlignment
    ) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(verbatim: NSLocalizedString(title, comment: "") + " " + HomeFormat.text(percent, HomeFormat.whole) + "%")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(color)
            Text(verbatim: limits).font(.system(size: 11.5, weight: .medium)).foregroundStyle(theme.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    var standingTIRchart: some View {
        let fetched = tir()
        let low = lowLimit * (units == .mmolL ? Decimal(conversionFactor) : 1)
        let high = highLimit * (units == .mmolL ? Decimal(conversionFactor) : 1)
        let fraction = units == .mmolL ? 1 : 0
        let data: [ShapeModel] = [
            .init(
                type: NSLocalizedString(
                    "Low",
                    comment: ""
                ) + " (≤ \(low.formatted(.number.grouping(.never).rounded().precision(.fractionLength(1)))))",
                percent: fetched[0].decimal
            ),
            .init(
                type: "> \(low.formatted(.number.precision(.fractionLength(fraction)))) - < \(high.formatted(.number.precision(.fractionLength(fraction))))",
                percent: fetched[1].decimal
            ),
            .init(
                type: NSLocalizedString(
                    "High",
                    comment: ""
                ) + " (≥ \(high.formatted(.number.grouping(.never).rounded().precision(.fractionLength(1)))))",
                percent: fetched[2].decimal
            )
        ]
        return Chart(data) { shape in
            BarMark(
                x: .value("Shape", shape.type),
                y: .value("Percentage", shape.percent)
            )
            .foregroundStyle(by: .value("Group", shape.type))
            .annotation(position: shape.percent > 19 ? .overlay : .automatic, alignment: .center) {
                Text(shape.percent == 0 ? "" : "\(shape.percent, format: .number.precision(.fractionLength(0)))")
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(
                format: Decimal.FormatStyle.Percent.percent.scale(1)
            )
        }
        .chartForegroundStyleScale([
            NSLocalizedString(
                "Low",
                comment: ""
            ) + " (≤ \(low.formatted(.number.grouping(.never).rounded().precision(.fractionLength(1)))))": .red,
            "> \(low.formatted(.number.precision(.fractionLength(fraction)))) - < \(high.formatted(.number.precision(.fractionLength(fraction))))": .green,
            NSLocalizedString(
                "High",
                comment: ""
            ) + " (≥ \(high.formatted(.number.grouping(.never).rounded().precision(.fractionLength(1)))))": .orange
        ])
    }

    /// The same fixed limits as before
    @ViewBuilder private var groupedGlucose: some View {
        let values = fetchRequest.map { Int($0.glucose) }
        if !values.isEmpty {
            let veryHigh = values.filter { $0 > Int(11 / 0.0555) }.count * 100 / values.count
            let normal = values.filter { $0 > Int(3.8 / 0.0555) && $0 < Int(7.9 / 0.0555) }.count * 100 / values.count
            let veryLow = values.filter { $0 < Int(3.3 / 0.0555) }.count * 100 / values.count

            group(units == .mmolL ? "< 3.3" : "< 59", veryLow, theme.lowText)
            group(units == .mmolL ? "3.9-7.8" : "70-140", normal, theme.inRangeText)
            group(units == .mmolL ? "> 11" : "> 198", veryHigh, theme.highText)
        }
    }

    private func group(_ limits: String, _ percent: Int, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Text(verbatim: limits).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.secondary)
            Text(verbatim: "\(percent)%").font(.system(size: 14.5, weight: .bold)).foregroundStyle(color)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: standing ? nil : .infinity)
    }

    private func tir() -> [(decimal: Decimal, string: String)] {
        let hypoLimit = Int(lowLimit)
        let hyperLimit = Int(highLimit)

        let glucose = fetchRequest

        let justGlucoseArray = glucose.compactMap({ each in Int(each.glucose as Int16) })
        let totalReadings = justGlucoseArray.count

        guard totalReadings > 0 else {
            return [
                (decimal: 0, string: "Low"),
                (decimal: 0, string: "NormaL"),
                (decimal: 0, string: "High"),
                (decimal: 0, string: "Very High"),
                (decimal: 0, string: "Very Low")
            ]
        }

        let hyperArray = glucose.filter({ $0.glucose >= hyperLimit })
        let hyperReadings = hyperArray.compactMap({ each in each.glucose as Int16 }).count
        let hyperPercentage = Double(hyperReadings) / Double(totalReadings) * 100

        let hypoArray = glucose.filter({ $0.glucose <= hypoLimit })
        let hypoReadings = hypoArray.compactMap({ each in each.glucose as Int16 }).count
        let hypoPercentage = Double(hypoReadings) / Double(totalReadings) * 100

        let veryHighArray = glucose.filter({ $0.glucose > 198 })
        let veryHighReadings = veryHighArray.compactMap({ each in each.glucose as Int16 }).count
        let veryHighPercentage = Double(veryHighReadings) / Double(totalReadings) * 100

        let veryLowArray = glucose.filter({ $0.glucose < 59 })
        let veryLowReadings = veryLowArray.compactMap({ each in each.glucose as Int16 }).count
        let veryLowPercentage = Double(veryLowReadings) / Double(totalReadings) * 100

        let tir = 100 - (hypoPercentage + hyperPercentage)

        var array: [(decimal: Decimal, string: String)] = []
        array.append((decimal: Decimal(hypoPercentage), string: "Low"))
        array.append((decimal: Decimal(tir), string: "NormaL"))
        array.append((decimal: Decimal(hyperPercentage), string: "High"))
        array.append((decimal: Decimal(veryHighPercentage), string: "Very High"))
        array.append((decimal: Decimal(veryLowPercentage), string: "Very Low"))

        return array
    }
}
