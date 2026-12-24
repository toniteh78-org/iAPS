import SwiftUI
import Swinject

extension AutotuneConfig {
    struct RootView: BaseView {
        let resolver: Resolver
        @StateObject var state: StateModel
        @State var replaceAlert = false

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        private var theme: AppTheme { AppTheme(palette, colorScheme) }

        private var isfFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 2
            return formatter
        }

        private var rateFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 2
            formatter.minimumFractionDigits = 2
            return formatter
        }

        private func roundToNearestBasalStep(_ value: Decimal) -> Decimal {
            let step = Decimal(0.05)
            let scaled = (value / step)
            let roundedDouble = (scaled as NSDecimalNumber).doubleValue.rounded()
            let rounded = roundedDouble * 0.05
            return Decimal(rounded)
        }

        private var dateFormatter: DateFormatter {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return formatter
        }

        private func matchingProfileEntry(forSuggestedIndex index: Int) -> BasalProfileEntry? {
            guard let autotune = state.autotune else { return nil }

            let suggested = autotune.basalProfile[index]
            let suggestedEnds: Int =
                (index + 1 < autotune.basalProfile.count)
                    ? autotune.basalProfile[index + 1].minutes
                    : 24 * 60

            return state.currentProfile.enumerated().first(where: { currentIndex, currentEntry in
                let nextOffset =
                    (currentIndex + 1 < state.currentProfile.count)
                        ? state.currentProfile[currentIndex + 1].minutes
                        : 24 * 60

                return currentEntry.minutes <= suggested.minutes && suggestedEnds <= nextOffset
            })?.element
        }

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        var body: some View {
            GlassForm {
                autotuneToggles
                runSection
                runningIndicator

                if let autotune = state.autotune, !state.running {
                    if !state.onlyAutotuneBasals {
                        carbAndSensitivitySection(autotune)
                    }

                    basalProfileSection(autotune)
                    deleteSection
                    saveSection
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .navigationTitle("Autotune")
            .navigationBarTitleDisplayMode(.automatic)
            .alert(Text("Are you sure?"), isPresented: $replaceAlert) {
                Button("Yes") {
                    state.replace()
                    replaceAlert.toggle()
                }
                Button("No") {
                    replaceAlert.toggle()
                }
            }
        }

        private var autotuneToggles: some View {
            Section {
                Toggle("Use Autotune", isOn: $state.useAutotune)
                if state.useAutotune {
                    Toggle("Only Autotune Basal Insulin", isOn: $state.onlyAutotuneBasals)
                }
            }
        }

        private var runSection: some View {
            Section {
                HStack {
                    Text("Last run")
                    Spacer()
                    Text(dateFormatter.string(from: state.publishedDate))
                }
                Button("Run now") {
                    state.run()
                }
            }
        }

        private var runningIndicator: some View {
            Section {
                if state.running {
                    HStack {
                        Text("Wait please").foregroundColor(.secondary)
                        Spacer()
                        ActivityIndicator(isAnimating: .constant(true), style: .medium)
                    }
                }
            }
        }

        private func carbAndSensitivitySection(_ autotune: Autotune) -> some View {
            Section {
                HStack {
                    Text("Carb ratio")
                    Spacer()
                    Text(isfFormatter.string(from: autotune.carbRatio as NSNumber) ?? "0")
                    Text("g/U").foregroundColor(.secondary)
                }
                HStack {
                    Text("Sensitivity")
                    Spacer()
                    if state.units == .mmolL {
                        Text(isfFormatter.string(from: autotune.sensitivity.asMmolL as NSNumber) ?? "0")
                    } else {
                        Text(isfFormatter.string(from: autotune.sensitivity as NSNumber) ?? "0")
                    }
                    Text(state.units.rawValue + "/U").foregroundColor(.secondary)
                }
            }
        }

        /// Hours in a row with the same rates. Both rates are rounded as in the texts.
        private struct BasalPart: Identifiable {
            let start: Int
            var end: Int
            let old: String?
            let new: String
            let rate: Decimal

            var id: Int { start }
        }

        private func basalParts(_ autotune: Autotune) -> [BasalPart] {
            var parts: [BasalPart] = []
            for index in autotune.basalProfile.indices {
                let entry = autotune.basalProfile[index]
                let end = index + 1 < autotune.basalProfile.count ? autotune.basalProfile[index + 1].minutes : 24 * 60
                var old: String?
                var rate = entry.rate

                if let current = matchingProfileEntry(forSuggestedIndex: index) {
                    let oldRate = roundToNearestBasalStep(current.rate)
                    rate = roundToNearestBasalStep(entry.rate)
                    let tolerance = Decimal(0.0001)
                    if abs(rate - oldRate) > tolerance {
                        old = rateFormatter.string(from: oldRate as NSNumber) ?? "0"
                    }
                }

                let new = rateFormatter.string(from: rate as NSNumber) ?? "0"
                if let last = parts.last, last.old == old, last.new == new, last.end == entry.minutes {
                    parts[parts.count - 1].end = end
                } else {
                    parts.append(BasalPart(start: entry.minutes, end: end, old: old, new: new, rate: rate))
                }
            }
            return parts
        }

        /// The basal which is valid now, for the dashed line
        private var currentPoints: [ScheduleChart.Point] {
            state.currentProfile.indices.map { index in
                let entry = state.currentProfile[index]
                return ScheduleChart.Point(
                    start: entry.minutes,
                    end: index + 1 < state.currentProfile.count ? state.currentProfile[index + 1].minutes : 24 * 60,
                    value: Double(truncating: roundToNearestBasalStep(entry.rate) as NSNumber)
                )
            }
        }

        private func basalProfileSection(_ autotune: Autotune) -> some View {
            let parts = basalParts(autotune)

            return Section(header: Text("Basal profile")) {
                VStack(alignment: .leading, spacing: 8) {
                    ScheduleChart(
                        points: parts.map {
                            ScheduleChart.Point(start: $0.start, end: $0.end, value: Double(truncating: $0.rate as NSNumber))
                        },
                        old: nil,
                        selected: nil,
                        now: nil,
                        color: theme.insulin,
                        text: { isfFormatter.string(from: $0 as NSNumber) ?? "" },
                        before: currentPoints,
                        changed: parts.indices.filter { parts[$0].old != nil }
                    )
                    .frame(height: 158)
                    legend
                }
                .padding(.vertical, 4)

                ForEach(parts) { part in basalRow(part) }

                basalTotal(autotune)
            }
        }

        private var legend: some View {
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    HStack(spacing: 3) {
                        ForEach(0 ..< 3, id: \.self) { _ in
                            Capsule().fill(theme.secondary).frame(width: 4, height: 2)
                        }
                    }
                    Text("Now")
                }
                HStack(spacing: 6) {
                    Capsule().fill(theme.insulin).frame(width: 18, height: 3)
                    Text("Autotune")
                }
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(theme.insulin.opacity(0.35)).frame(width: 18, height: 12)
                    Text("Changed")
                }
            }
            .font(.system(size: 14))
            .foregroundStyle(theme.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }

        private func basalRow(_ part: BasalPart) -> some View {
            let isChanged = part.old != nil

            return HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: clock(part.start) + " – " + clock(part.end))
                    .foregroundStyle(isChanged ? theme.label : theme.secondary)
                Spacer(minLength: 4)
                if let old = part.old {
                    Text(verbatim: old).font(.subheadline).strikethrough().foregroundStyle(theme.secondary)
                    Text(verbatim: "→").foregroundStyle(theme.secondary)
                }
                Text(verbatim: part.new)
                    .fontWeight(.bold)
                    .foregroundStyle(isChanged ? theme.insulinText : theme.label)
                    .layoutPriority(1)
                Text("U/hr").font(.footnote).foregroundStyle(theme.secondary)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background {
                // Over the tile of the row, which it covers completely
                if isChanged {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(theme.insulin.opacity(theme.dark ? 0.34 : 0.16))
                }
            }
            .listRowInsets(EdgeInsets())
            .accessibilityElement(children: .combine)
        }

        private func basalTotal(_ autotune: Autotune) -> some View {
            let total = autotune.basalProfile.reduce(Decimal(0)) { $0 + $1.rate }
            let roundedTotal = roundToNearestBasalStep(total)

            return HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Total").bold().foregroundStyle(theme.label)
                Spacer(minLength: 4)
                Text(rateFormatter.string(from: state.currentTotal as NSNumber) ?? "0")
                    .font(.subheadline)
                    .strikethrough()
                    .foregroundStyle(theme.secondary)
                Text(verbatim: "→").foregroundStyle(theme.secondary)
                Text(rateFormatter.string(from: roundedTotal as NSNumber) ?? "0")
                    .bold()
                    .foregroundStyle(theme.label)
                    .layoutPriority(1)
                Text("U/day").font(.footnote).foregroundStyle(theme.secondary)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }

        /// 24 hours, midnight at the end of the day is 00:00 too
        private func clock(_ minutes: Int) -> String {
            String(format: "%02d:%02d", minutes / 60 % 24, minutes % 60)
        }

        private var deleteSection: some View {
            Section {
                Button(role: .destructive) {
                    state.delete()
                } label: {
                    Text("Delete autotune data")
                }
            }
        }

        private var saveSection: some View {
            Section(header: Text("Save on Pump")) {
                Button("Save as your Normal Basal Rates") {
                    replaceAlert = true
                }
            }
        }
    }
}
