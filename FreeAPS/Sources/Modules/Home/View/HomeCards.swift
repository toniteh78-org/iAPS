import Charts
import SwiftUI

// The cards below the chart. The numbers are the ones of the state, nothing is calculated anew.

/// Time in range of today
struct HomeTodayCard: View {
    let readings: [Readings]
    let low: Decimal
    let high: Decimal
    let loops: Int
    /// The readings of today, for each of which a loop is expected
    let loopReadings: Int
    let loopPercent: Double
    /// Average time between two loops, "5.1 min"
    let interval: String
    let failedLoops: [FailedLoop]
    let openReport: () -> Void

    @State var showsLoops = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private struct Part: Identifiable {
        let id: String
        let percent: Double
        let color: Color
    }

    var body: some View {
        let theme = AppTheme(palette, colorScheme)
        let parts = self.parts(theme)
        let inRange = parts.first { $0.id == "In Range" }?.percent ?? 0
        let outside = parts.filter { $0.id != "In Range" && $0.percent > 0 }
        let success = LoopSuccess(loops: loops, readings: loopReadings, percent: loopPercent, failed: failedLoops)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Today").font(.system(size: 16, weight: .bold)).foregroundStyle(theme.label)
                Spacer()
                Text(verbatim: "\(Int(inRange))% " + NSLocalizedString("in range", comment: "98 % in range"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(theme.inRangeText)
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(parts) { part in
                        Rectangle()
                            .fill(part.color)
                            .frame(width: geo.size.width * part.percent / 100)
                    }
                }
            }
            .frame(height: 12)
            .background(theme.track)
            .clipShape(Capsule())
            if !outside.isEmpty {
                Text(
                    verbatim: outside
                        .map { "\(Int($0.percent))% " + NSLocalizedString($0.id, comment: "").lowercased() }
                        .joined(separator: " · ")
                )
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.secondary)
            }

            HStack(alignment: .firstTextBaseline) {
                Text(
                    verbatim: NSLocalizedString("Loops", comment: "") + " \(success.done) " +
                        NSLocalizedString("of", comment: "") + " \(loopReadings) " +
                        NSLocalizedString("measurements", comment: "Loops 238 of 245 measurements")
                )
                .foregroundStyle(theme.label)
                Spacer(minLength: 12)
                Text(verbatim: success.percentText)
                    .fontWeight(.bold)
                    .foregroundStyle(success.textColor(theme))
            }
            .font(.system(size: 14, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.top, 2)
            GlassBar(fraction: success.percent / 100, color: success.color(theme), height: 10)
            if loops > 1 {
                Text(verbatim: intervalText)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.secondary)
            }
            buttons(success, theme)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .glassCard(22)
        .contentShape(Rectangle())
        .sheet(isPresented: $showsLoops) { HomeLoopsSheet(success: success, failed: failedLoops) }
    }

    private func errorsText(_ success: LoopSuccess) -> String {
        let text = success.errors.allSatisfy(\.reason.isPump) ?
            NSLocalizedString("without confirmation", comment: "Loops which the pump did not confirm") :
            NSLocalizedString("not finished", comment: "Loops")
        return String(success.errors.count) + " " + text
    }

    private func buttons(_ success: LoopSuccess, _ theme: AppTheme) -> some View {
        HStack(spacing: 8) {
            HomeCardButton(
                title: NSLocalizedString("Report", comment: ""),
                systemImage: "chart.bar.fill",
                tint: theme.insulin,
                color: theme.insulinText,
                isWide: success.errors.isEmpty,
                action: openReport
            )
            if !success.errors.isEmpty {
                HomeCardButton(
                    title: errorsText(success),
                    systemImage: "exclamationmark.triangle.fill",
                    tint: theme.high,
                    color: theme.highText
                ) { showsLoops = true }
            } else {
                HomeCardButton(
                    title: NSLocalizedString("None lost", comment: "All loops of today came to their end"),
                    systemImage: "checkmark.circle.fill",
                    tint: theme.inRange,
                    color: theme.inRangeText
                ) { showsLoops = true }
            }
        }
        .padding(.top, 2)
    }

    private var intervalText: String {
        NSLocalizedString("average interval", comment: "Between two loops") + " " + interval.replacingOccurrences(
            of: " min",
            with: " " + NSLocalizedString("min", comment: "Short form for minutes")
        )
    }

    /// The same limits and rounding as in the earlier card
    private func parts(_ theme: AppTheme) -> [Part] {
        let values = readings.map { Int($0.glucose) }
        guard !values.isEmpty else { return [] }
        func percent(_ isIncluded: (Int) -> Bool) -> Double {
            (Double(values.filter(isIncluded).count) / Double(values.count) * 100).rounded()
        }
        let veryHigh = percent { $0 > 197 }
        let veryLow = percent { $0 < 60 }
        let high = max(percent { $0 >= Int(self.high) } - veryHigh, 0)
        let low = max(percent { $0 <= Int(self.low) } - veryLow, 0)
        return [
            Part(id: "Very Low", percent: veryLow, color: theme.veryOut),
            Part(id: "Low", percent: low, color: theme.low),
            Part(id: "In Range", percent: max(100 - veryLow - low - high - veryHigh, 0), color: theme.inRange),
            Part(id: "High", percent: high, color: theme.high),
            Part(id: "Very High", percent: veryHigh, color: theme.veryOut)
        ]
    }
}

/// The glucose of the last 24 hours as small dots, in the header of the scrolled home screen
struct HomeMiniChart: View, Equatable {
    struct Point: Equatable {
        let date: Date
        /// mg/dL
        let glucose: Int
    }

    let points: [Point]
    let low: Decimal
    let high: Decimal

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    nonisolated static func == (lhs: HomeMiniChart, rhs: HomeMiniChart) -> Bool {
        lhs.points == rhs.points && lhs.low == rhs.low && lhs.high == rhs.high
    }

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        Canvas { context, size in
            let day: TimeInterval = 24 * 3600
            let start = Date.now.addingTimeInterval(-day)
            let shown = points.filter { $0.date >= start }
            let low = Double(truncating: self.low as NSNumber)
            let high = Double(truncating: self.high as NSNumber)
            let bottom = min(Double(shown.map(\.glucose).min() ?? 60), low) - 10
            let top = max(Double(shown.map(\.glucose).max() ?? 200), high) + 10
            func y(_ value: Double) -> CGFloat {
                CGFloat(1 - (value - bottom) / max(top - bottom, 1)) * size.height
            }

            context.fill(
                Path(roundedRect: CGRect(x: 0, y: y(high), width: size.width, height: max(y(low) - y(high), 0)), cornerRadius: 4),
                with: .color(theme.inRange.opacity(theme.dark ? 0.2 : 0.15))
            )

            var paths = [Path(), Path(), Path()]
            for point in shown {
                let value = Double(point.glucose)
                let place = CGPoint(x: CGFloat(point.date.timeIntervalSince(start) / day) * size.width, y: y(value))
                paths[value < low ? 0 : value < high ? 1 : 2]
                    .addEllipse(in: CGRect(x: place.x - 1.1, y: place.y - 1.1, width: 2.2, height: 2.2))
            }
            for (path, color) in zip(paths, [theme.low, theme.inRange, theme.high]) {
                context.fill(path, with: .color(color))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Active carbohydrates or active insulin in the last 24 hours
struct HomeActiveCard: View {
    enum Kind {
        case carbs
        case insulin
    }

    let kind: Kind
    let data: [IOBData]
    let current: Decimal?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)
        let negative = kind == .insulin && (current ?? 0) < 0

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(
                    kind == .carbs ? NSLocalizedString("Carbohydrates on Board", comment: "") :
                        NSLocalizedString("Insulin on Board", comment: "")
                )
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(kind == .carbs ? theme.carbsText : theme.insulinText)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                Spacer()
                Text(verbatim: value)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(negative ? theme.lowText : theme.label)
            }
            // Two hundred points in three layers: one finished picture for the scrolling
            chart(theme).frame(height: 150).padding(8).drawingGroup().padding(-8)
            Text("Last 24 hours")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.secondary)
        }
        .padding(18)
        .glassCard()
    }

    private var value: String {
        guard let current else { return "?" }
        return kind == .carbs ?
            HomeFormat.text(current, HomeFormat.whole) + NSLocalizedString(" g", comment: "gram of carbs") :
            HomeFormat.text(current, HomeFormat.one) + NSLocalizedString(" U", comment: "Insulin unit")
    }

    private struct Point: Identifiable {
        let id: Int
        let date: Date
        let value: Double
    }

    @ViewBuilder private func chart(_ theme: AppTheme) -> some View {
        let points = data.enumerated().map { index, item in
            Point(id: index, date: item.date, value: Double(truncating: (kind == .carbs ? item.cob : item.iob) as NSNumber))
        }
        let lowest = min(points.map(\.value).min() ?? 0, 0) * 1.2
        let highest = max((points.map(\.value).max() ?? 0) * 1.1, 1)
        let color = kind == .carbs ? theme.carbs : theme.insulin

        Chart {
            ForEach(points) { point in
                AreaMark(
                    x: .value("Time", point.date),
                    yStart: .value("Zero", 0),
                    yEnd: .value("Amount", max(point.value, 0)),
                    series: .value("Part", "above")
                )
                .foregroundStyle(color.opacity(0.3))
                LineMark(
                    x: .value("Time", point.date),
                    y: .value("Amount", max(point.value, 0)),
                    series: .value("Part", "line")
                )
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 2.4, lineCap: .round))
            }
            if lowest < 0 {
                // below zero it is red
                ForEach(points) { point in
                    AreaMark(
                        x: .value("Time", point.date),
                        yStart: .value("Zero", 0),
                        yEnd: .value("Amount", min(point.value, 0)),
                        series: .value("Part", "below")
                    )
                    .foregroundStyle(theme.low)
                }
            }
        }
        .chartYScale(domain: lowest ... highest)
        .chartXScale(domain: Date.now.addingTimeInterval(-24 * 3600) ... Date.now)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                AxisValueLabel(
                    format: .dateTime.hour(.defaultDigits(amPM: .omitted))
                        .locale(Locale(identifier: "sv")) // 24 hours
                )
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.secondary)
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(theme.line)
                AxisValueLabel()
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.secondary)
            }
        }
        .chartLegend(.hidden)
    }
}

struct HomeInsulinCard: View {
    let negativeMinutes: Int
    let comparedToYesterday: Decimal
    let comparedToAverage: Decimal
    let yesterday: Decimal
    let twoDaysAgo: Decimal
    let threeDaysAgo: Decimal
    let average: Decimal

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    var body: some View {
        let theme = AppTheme(palette, colorScheme)
        let longest = max(Double(truncating: max(yesterday, twoDaysAgo, threeDaysAgo) as NSNumber) * 1.08, 0.1)

        VStack(alignment: .leading, spacing: 14) {
            Text("Insulin").font(.system(size: 17, weight: .bold)).foregroundStyle(theme.insulinText)

            HStack(spacing: 8) {
                comparison(comparedToYesterday, NSLocalizedString("compared to yesterday", comment: "Insulin"), theme)
                comparison(comparedToAverage, NSLocalizedString("compared to average", comment: "Insulin"), theme)
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                day(NSLocalizedString("3 days ago", comment: ""), threeDaysAgo, longest, theme)
                day(NSLocalizedString("2 days ago", comment: ""), twoDaysAgo, longest, theme)
                day(NSLocalizedString("Yesterday", comment: ""), yesterday, longest, theme)
            }

            Rectangle().fill(theme.line).frame(height: 0.6)

            row(NSLocalizedString("Average of 10 days", comment: "Insulin"), units(average), theme.label, theme)
            if negativeMinutes > 0 {
                row(
                    NSLocalizedString("Time with negative insulin", comment: ""),
                    "\(negativeMinutes) " + NSLocalizedString("min", comment: "Short form for minutes"),
                    theme.lowText,
                    theme
                )
            }
        }
        .padding(18)
        .glassCard()
    }

    private func units(_ value: Decimal, sign: Bool = false) -> String {
        HomeFormat.text(value, sign ? HomeFormat.signedOne : HomeFormat.one) + NSLocalizedString(" U", comment: "Insulin unit")
    }

    private func comparison(_ value: Decimal, _ title: String, _ theme: AppTheme) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(units(value, sign: true))
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(value > 0 ? theme.highText : theme.inRangeText)
            Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(theme.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(18, tint: value > 0 ? theme.high : theme.inRange, strength: 0.24)
    }

    private func day(_ title: String, _ value: Decimal, _ longest: Double, _ theme: AppTheme) -> some View {
        GridRow {
            Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(theme.label).fixedSize()
            GlassBar(
                fraction: Double(truncating: value as NSNumber) / longest,
                color: theme.insulin.opacity(0.65),
                height: 16
            )
            Text(units(value))
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(theme.label)
                .fixedSize()
                .gridColumnAlignment(.trailing)
        }
    }

    private func row(_ title: String, _ value: String, _ color: Color, _ theme: AppTheme) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.label)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer()
            Text(value).font(.system(size: 16.5, weight: .bold)).foregroundStyle(color)
        }
    }
}

struct HomeMealsCard: View {
    let meals: MealData
    let individual: Individual
    let interval: DateFilter
    let choose: (DateFilter) -> Void

    @State private var showsAll = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private struct Nutrient: Identifiable {
        let id: String
        let name: String
        let value: String
        let progress: NutrientProgress
    }

    var body: some View {
        let theme = AppTheme(palette, colorScheme)
        let nutrients = self.nutrients

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Meals").font(.system(size: 17, weight: .bold)).foregroundStyle(theme.carbsText)
                Spacer()
                Text(
                    verbatim: NSLocalizedString("Servings", comment: "") + ": " +
                        whole(meals.averaged(meals.servings))
                )
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(theme.secondary)
            }
            .finishedPicture(room: 2)

            GlassSegments(
                items: [
                    (DateFilter.today, NSLocalizedString("Today", comment: "")),
                    (DateFilter.day, "24 " + NSLocalizedString("h", comment: "abbreviation for hours")),
                    (DateFilter.week, NSLocalizedString("Week", comment: "")),
                    (DateFilter.month, NSLocalizedString("Month", comment: ""))
                ],
                selection: interval,
                select: choose
            )

            HStack(alignment: .top, spacing: 4) {
                let gram = NSLocalizedString(" g", comment: "gram of carbs")
                number(whole(meals.averaged(meals.carbs)) + gram, NSLocalizedString("Carbs", comment: ""), theme.carbsText, theme)
                number(whole(meals.averaged(meals.fat)) + gram, NSLocalizedString("Fat", comment: ""), theme.fatText, theme)
                number(
                    whole(meals.averaged(meals.protein)) + gram,
                    NSLocalizedString("Protein", comment: ""),
                    theme.proteinText,
                    theme
                )
                number(whole(meals.averaged(meals.kcal)), "kcal", theme.label, theme)
            }
            .finishedPicture(room: 2)

            if meals.isAveraged {
                Text("Average per day")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.secondary)
            }

            if !nutrients.isEmpty {
                Rectangle().fill(theme.line).frame(height: 0.6)
                if showsAll {
                    // Small pictures of a few rows. The whole list as one picture was larger than the screen and
                    // a few frames were late when it came into view.
                    VStack(spacing: 14) {
                        ForEach(Array(stride(from: 0, to: nutrients.count, by: 4)), id: \.self) { first in
                            VStack(spacing: 14) {
                                ForEach(nutrients[first ..< min(first + 4, nutrients.count)]) { row($0, theme) }
                            }
                            .finishedPicture(room: 2)
                        }
                    }
                }
                Button {
                    withAnimation(.snappy) { showsAll.toggle() }
                } label: {
                    Text(verbatim: showsAll ? NSLocalizedString("Hide", comment: "") : moreTitle(nutrients.count))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.insulinText)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .glassCard()
    }

    private func whole(_ value: Decimal) -> String { HomeFormat.text(value, HomeFormat.whole) }

    private func moreTitle(_ count: Int) -> String {
        "\(count) " + (
            count == 1 ? NSLocalizedString("more nutrient", comment: "") : NSLocalizedString("more nutrients", comment: "")
        )
    }

    private func number(_ value: String, _ title: String, _ color: Color, _ theme: AppTheme) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 20, weight: .bold)).foregroundStyle(color)
            Text(title.lowercased()).font(.system(size: 11.5, weight: .medium)).foregroundStyle(theme.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity)
    }

    private func row(_ nutrient: Nutrient, _ theme: AppTheme) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 12) {
                Text(nutrient.name)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(theme.label)
                Spacer()
                Text(verbatim: "\(Int(nutrient.progress.percent.rounded()))%")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.secondary)
                Text(nutrient.value)
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(theme.label)
                    .frame(minWidth: 62, alignment: .trailing)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            GlassBar(fraction: nutrient.progress.percent / 100, color: nutrient.progress.color, height: 5.5)
        }
    }

    private func percent(_ nutrient: MicroNutrient, _ amount: Decimal) -> NutrientProgress {
        MicronutrientProgress.progress(
            nutrient: nutrient,
            amount: NSDecimalNumber(decimal: amount).doubleValue,
            age: individual.age,
            sex: individual.sex
        )
    }

    /// A small amount is not shown as zero beside its percent
    private func small(_ value: Decimal) -> String {
        if value >= 0.1 { return HomeFormat.text(value, HomeFormat.one) }
        return value >= 0.005 ? HomeFormat.text(value, HomeFormat.two) : "< " + HomeFormat.text(0.01, HomeFormat.two)
    }

    /// Protein, fat and fibre first, then the micronutrients, the best covered on top
    private var nutrients: [Nutrient] {
        var result: [Nutrient] = []
        let gram = " " + NSLocalizedString("g", comment: "")
        if meals.protein > 0 {
            let value = meals.averaged(meals.protein)
            result.append(Nutrient(
                id: "protein",
                name: NSLocalizedString("Protein", comment: ""),
                value: whole(value) + gram,
                progress: MicronutrientProgress.progress(
                    nutrient: .protein,
                    amount: NSDecimalNumber(decimal: value).doubleValue,
                    age: individual.age,
                    sex: individual.sex
                )
            ))
        }
        if meals.fat > 0 {
            // iAPS has no norm for fat. 70 g is the reference intake of the EU food labels (1169/2011, Annex XIII B).
            let value = meals.averaged(meals.fat)
            let percent = NSDecimalNumber(decimal: value).doubleValue / 70 * 100
            result.append(Nutrient(
                id: "fat",
                name: NSLocalizedString("Fat", comment: ""),
                value: whole(value) + gram,
                progress: NutrientProgress(
                    percent: percent,
                    color: NutrientProgressColor.color(nutrient: MacroNutrient.protein, percent: percent)
                )
            ))
        }
        if meals.fiber > 0 {
            let value = meals.averaged(meals.fiber)
            result.append(Nutrient(
                id: "fiber",
                name: NSLocalizedString("Fiber", comment: ""),
                value: whole(value) + gram,
                progress: MicronutrientProgress.progress(
                    nutrient: .fiber,
                    amount: NSDecimalNumber(decimal: value).doubleValue,
                    age: individual.age,
                    sex: individual.sex
                )
            ))
        }
        let micros = meals.micronutrients
            .filter { $0.value > 0 }
            .sorted { percent($0.key, $0.value).percent > percent($1.key, $1.value).percent }
        for (nutrient, amount) in micros {
            let value = meals.averaged(amount)
            result.append(Nutrient(
                id: nutrient.rawValue,
                name: NSLocalizedString(nutrient.displayName, comment: ""),
                value: small(value) + " " + NSLocalizedString(nutrient.unit, comment: ""),
                progress: percent(nutrient, value)
            ))
        }
        return result
    }
}
