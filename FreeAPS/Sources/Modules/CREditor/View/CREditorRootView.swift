import SwiftUI
import Swinject

extension CREditor {
    struct RootView: BaseView {
        let resolver: Resolver
        @StateObject var state: StateModel

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        private var theme: AppTheme { AppTheme(palette, colorScheme) }

        private var rateFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            return formatter
        }

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        var body: some View {
            GlassSchedule(
                color: theme.high,
                textColor: theme.highText,
                page: .food,
                times: state.timeValues,
                values: state.rateValues,
                unit: NSLocalizedString("g/U", comment: ""),
                text: text,
                saveTitle: NSLocalizedString("Save", comment: ""),
                prepare: state.validate,
                load: { state.items.map { ScheduleEntry(id: $0.id, time: $0.timeIndex, value: $0.rateIndex) } },
                store: { entries in state.items = entries.map { Item(rateIndex: $0.value, timeIndex: $0.time) } },
                save: {
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    state.save()
                }
            ) {
                if let autotune = state.autotune, !state.settingsManager.settings.onlyAutotuneBasals {
                    Section(header: Text("Autotune")) {
                        HStack {
                            Text("Calculated Ratio")
                            Spacer()
                            Text(rateFormatter.string(from: autotune.carbRatio as NSNumber) ?? "0")
                            Text("g/U").foregroundColor(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Carb Ratios")
            .navigationBarTitleDisplayMode(.inline)
        }

        private func text(_ value: Decimal) -> String { rateFormatter.string(from: value as NSNumber) ?? "0" }
    }
}
