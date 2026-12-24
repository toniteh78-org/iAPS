import CoreData
import SwiftDate
import SwiftUI

struct StatsView: View {
    @FetchRequest var fetchRequest: FetchedResults<LoopStatRecord>
    @FetchRequest var fetchRequestReadings: FetchedResults<Readings>

    @Binding var highLimit: Decimal
    @Binding var lowLimit: Decimal
    @Binding var units: GlucoseUnits
    @Binding var overrideUnit: Bool

    private let conversionFactor = 0.0555

    /// What the numbers depend on, see `Equatable` below.
    private let from: Date
    private let settings: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private var theme: AppTheme { AppTheme(palette, colorScheme) }

    var body: some View {
        VStack(spacing: 12) {
            glucoseCards
            loops
        }
    }

    // MARK: Parts

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 4) { content() }
            .padding(.horizontal, 10)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity)
            .glassCard(22)
    }

    private func value(_ title: LocalizedStringKey, _ text: String) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.secondary)
            Text(verbatim: text).font(.system(size: 18, weight: .bold)).monospacedDigit().foregroundStyle(theme.label)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity)
    }

    private func number(_ value: Double, _ digits: Int) -> String {
        value.formatted(.number.grouping(.never).rounded().precision(.fractionLength(digits)))
    }

    init(
        filter: NSDate,
        _ highLimit: Binding<Decimal>,
        _ lowLimit: Binding<Decimal>,
        _ units: Binding<GlucoseUnits>,
        _ overrideUnit: Binding<Bool>
    ) {
        // Load all values at once instead of one by one
        let loops = NSFetchRequest<LoopStatRecord>(entityName: "LoopStatRecord")
        loops.sortDescriptors = [NSSortDescriptor(key: "start", ascending: false)]
        loops.predicate = NSPredicate(format: "start > %@", filter)
        loops.returnsObjectsAsFaults = false
        _fetchRequest = FetchRequest<LoopStatRecord>(fetchRequest: loops)

        let readings = NSFetchRequest<Readings>(entityName: "Readings")
        readings.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        readings.predicate = NSPredicate(format: "glucose > 0 AND date > %@", filter)
        readings.returnsObjectsAsFaults = false
        _fetchRequestReadings = FetchRequest<Readings>(fetchRequest: readings)

        from = filter as Date
        settings = "\(highLimit.wrappedValue) \(lowLimit.wrappedValue) \(units.wrappedValue) \(overrideUnit.wrappedValue)"

        _highLimit = highLimit
        _lowLimit = lowLimit
        _units = units
        _overrideUnit = overrideUnit
    }

    var loops: some View {
        let loops = fetchRequest
        // First loop date
        let previous = (loops.last?.start ?? Date.now).addingTimeInterval(-5.minutes.timeInterval)
        // Time in days
        let days = -1 * previous.timeIntervalSinceNow / 8.64E4
        // Calculations
        let durationArray = loops.compactMap({ each in each.duration })
        let medianDuration = medianCalculationDouble(array: durationArray)
        let successsNR = loops.compactMap({ each in each.loopStatus }).filter({ each in each!.contains("Success") }).count
        let loopCount = loops.compactMap({ each in each.loopStatus }).count
        let successRate: Double? = (Double(successsNR) / max(Double(loopCount), 1)) * 100
        let intervalAverage = -1 * (previous.timeIntervalSinceNow / 60) / max(Double(loopCount), 1)

        // Round
        let loopsPerDay = round(Double(loopCount) / max(days, 1))

        let nonCompleted = loopCount - successsNR

        return VStack(spacing: 12) {
            card {
                value("Loops", loopsPerDay.formatted())
                value("Interval", number(intervalAverage, 1) + " " + NSLocalizedString("min", comment: ""))
                value("Takes", number(medianDuration * 60, 1) + " " + NSLocalizedString("sec", comment: "Short form for seconds"))
                value(
                    "Success rate",
                    ((successRate ?? 100) / 100).formatted(.percent.grouping(.never).rounded().precision(.fractionLength(1)))
                )
            }
            if nonCompleted > 0 { errors(nonCompleted) }
        }
    }

    private func medianCalculation(array: [Int]) -> Double {
        guard !array.isEmpty else {
            return 0
        }
        let sorted = array.sorted()
        let length = array.count

        if length % 2 == 0 {
            return Double((sorted[length / 2 - 1] + sorted[length / 2]) / 2)
        }
        return Double(sorted[length / 2])
    }

    private func medianCalculationDouble(array: [Double]) -> Double {
        guard !array.isEmpty else {
            return 0
        }
        let sorted = array.sorted()
        let length = array.count

        if length % 2 == 0 {
            return (sorted[length / 2 - 1] + sorted[length / 2]) / 2
        }
        return sorted[length / 2]
    }

    @ViewBuilder private func errors(_ nonCompleted: Int) -> some View {
        let errors = fetchRequest.compactMap(\.error)
        if errors.isNotEmpty {
            let mostFrequent = errors.mostFrequent()?.description ?? ""
            let mostFrequentCount = errors.filter({ $0 == mostFrequent }).count

            VStack(alignment: .leading, spacing: 5) {
                Text(
                    verbatim: NSLocalizedString("Most Frequent Error", comment: "Loop Statistics pop-up") +
                        " (\(mostFrequentCount) " + NSLocalizedString("of", comment: "") + " \(nonCompleted))"
                )
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.secondary)
                Text(verbatim: mostFrequent)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(theme.label)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Success = Started / Completed (loops)")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .glassCard(22)
        }
    }

    private var glucoseCards: some View {
        let useUnit: GlucoseUnits = (units == .mmolL && overrideUnit) ? .mgdL :
            (units == .mgdL && overrideUnit || units == .mmolL) ? .mmolL : .mgdL
        let stats = glucoseStats()
        // First date
        let previous = fetchRequestReadings.last?.date ?? Date()
        // Days
        let numberOfDays = -1 * previous.timeIntervalSinceNow / 8.64E4
        let digits = units == .mmolL ? 1 : 0

        return VStack(spacing: 12) {
            card {
                value("HbA1C", useUnit == .mmolL ? number(stats.ifcc, 1) : number(stats.ngsp, 1) + " %")
                value("SD", number(stats.sd, digits))
                value("CV", number(stats.cv, 0))
                value("Days", number(numberOfDays, 1))
            }
            card {
                value(numberOfDays < 1 ? "Measurements" : "Meas. / 24 h", number(stats.readings, 0))
                value("Mean", number(stats.average, digits))
                value("Median", number(stats.median, digits))
                // The fourth column stays empty, so the numbers stand below each other
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
        }
    }

    private func glucoseStats()
        -> (ifcc: Double, ngsp: Double, average: Double, median: Double, sd: Double, cv: Double, readings: Double)
    {
        let glucose = fetchRequestReadings
        // First date
        let previous = glucose.last?.date ?? Date()
        // Last date (recent)
        let current = glucose.first?.date ?? Date()
        // Total time in days
        let numberOfDays = (current - previous).timeInterval / 8.64E4

        let denominator = numberOfDays < 1 ? 1 : numberOfDays

        let justGlucoseArray = glucose.compactMap({ each in Int(each.glucose as Int16) })
        let sumReadings = justGlucoseArray.reduce(0, +)
        let countReadings = justGlucoseArray.count

        guard countReadings > 0 else {
            return (ifcc: 0, ngsp: 0, average: 0, median: 0, sd: 0, cv: 0, readings: 0)
        }

        let glucoseAverage = Double(sumReadings) / Double(countReadings)
        let medianGlucose = medianCalculation(array: justGlucoseArray)

        var NGSPa1CStatisticValue = 0.0
        var IFCCa1CStatisticValue = 0.0

        if numberOfDays > 0 {
            NGSPa1CStatisticValue = (glucoseAverage + 46.7) / 28.7 // NGSP (%)
            IFCCa1CStatisticValue = 10.929 *
                (NGSPa1CStatisticValue - 2.152) // IFCC (mmol/mol)  A1C(mmol/mol) = 10.929 * (A1C(%) - 2.15)
        }
        var sumOfSquares = 0.0

        for array in justGlucoseArray {
            sumOfSquares += pow(Double(array) - Double(glucoseAverage), 2)
        }
        var sd = 0.0
        var cv = 0.0

        // Avoid division by zero
        if glucoseAverage > 0 {
            sd = sqrt(sumOfSquares / Double(countReadings))
            cv = sd / Double(glucoseAverage) * 100
        }

        var output: (ifcc: Double, ngsp: Double, average: Double, median: Double, sd: Double, cv: Double, readings: Double)
        output = (
            ifcc: IFCCa1CStatisticValue,
            ngsp: NGSPa1CStatisticValue,
            average: glucoseAverage * (units == .mmolL ? conversionFactor : 1),
            median: medianGlucose * (units == .mmolL ? conversionFactor : 1),
            sd: sd * (units == .mmolL ? conversionFactor : 1), cv: cv,
            readings: Double(countReadings) / denominator
        )
        return output
    }
}

extension Collection {
    /**
     Returns the most frequent element in the collection.
     */
    func mostFrequent() -> Element? where Element: Hashable {
        reduce(into: [:]) { $0[$1, default: 0] += 1 }.max(by: { $0.1 < $1.1 })?.key
    }
}

/// Closing the page must not calculate months of data again. New readings still update the view.
extension StatsView: Equatable {
    nonisolated static func == (lhs: StatsView, rhs: StatsView) -> Bool {
        lhs.settings == rhs.settings && abs(lhs.from.timeIntervalSince(rhs.from)) < 300
    }
}
