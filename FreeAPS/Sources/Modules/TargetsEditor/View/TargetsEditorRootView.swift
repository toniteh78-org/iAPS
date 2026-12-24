import SwiftUI
import Swinject

extension TargetsEditor {
    struct RootView: BaseView {
        let resolver: Resolver
        @StateObject var state: StateModel

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        private var theme: AppTheme { AppTheme(palette, colorScheme) }

        private var rateFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            return formatter
        }

        var body: some View {
            GlassSchedule(
                color: theme.inRange,
                textColor: theme.inRangeText,
                page: .target,
                times: state.timeValues,
                values: state.rateValues,
                unit: state.units.rawValue,
                text: text,
                saveTitle: NSLocalizedString("Save", comment: ""),
                prepare: state.validate,
                load: { state.items.map { ScheduleEntry(id: $0.id, time: $0.timeIndex, value: $0.lowIndex) } },
                store: { entries in state.items = entries.map { Item(lowIndex: $0.value, highIndex: $0.value, timeIndex: $0.time) } },
                save: {
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    state.save()
                }
            ) { EmptyView() }
            .navigationTitle("Target Glucose")
            .navigationBarTitleDisplayMode(.inline)
        }

        private func text(_ value: Decimal) -> String { rateFormatter.string(from: value as NSNumber) ?? "0" }
    }
}
