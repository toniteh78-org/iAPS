import SwiftUI
import Swinject

extension ISFEditor {
    struct RootView: BaseView {
        let resolver: Resolver
        @StateObject var state: StateModel

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        private var theme: AppTheme { AppTheme(palette, colorScheme) }

        private var rateFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 2
            return formatter
        }

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        var body: some View {
            GlassSchedule(
                color: theme.profile,
                textColor: theme.profileText,
                page: .profile,
                times: state.timeValues,
                values: state.rateValues,
                unit: state.units.rawValue + "/U",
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
                            Text("Calculated Sensitivity")
                            Spacer()
                            if state.units == .mmolL {
                                Text(rateFormatter.string(from: autotune.sensitivity.asMmolL as NSNumber) ?? "0")
                            } else {
                                Text(rateFormatter.string(from: autotune.sensitivity as NSNumber) ?? "0")
                            }
                            Text(state.units.rawValue + "/U").foregroundColor(.secondary)
                        }
                    }
                }
                if let newISF = state.autosensISF {
                    Section(
                        header: !state.settingsManager.preferences
                            .useNewFormula ? Text("Autosens") : Text("Dynamic Sensitivity")
                    ) {
                        let ratio = state.provider.suggestion?.sensitivityRatio ?? 0
                        let isf = state.provider.sensitivity
                        HStack {
                            Text("Sensitivity Ratio")
                            Spacer()
                            Text(
                                rateFormatter
                                    .string(
                                        from:
                                        ratio
                                            as NSNumber
                                    ) ?? "1"
                            )
                        }
                        HStack {
                            Text("Calculated Sensitivity")
                            Spacer()
                            Text(
                                rateFormatter
                                    .string(from: isf ?? 0) ?? ""
                            )
                            Text(state.units.rawValue + "/U").foregroundColor(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Insulin Sensitivities")
            .navigationBarTitleDisplayMode(.inline)
        }

        private func text(_ value: Decimal) -> String { rateFormatter.string(from: value as NSNumber) ?? "0" }
    }
}
