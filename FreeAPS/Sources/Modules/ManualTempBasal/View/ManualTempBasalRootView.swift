import SwiftUI
import Swinject

extension ManualTempBasal {
    struct RootView: BaseView {
        let resolver: Resolver
        @StateObject var state: StateModel

        private var formatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 2
            return formatter
        }

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        private func durationText(_ minutes: Double) -> String {
            let whole = Int(minutes)
            return "\(whole / 60) " + NSLocalizedString("h", comment: "") + " " +
                String(format: "%02d ", whole % 60) + NSLocalizedString("min", comment: "Short form for minutes")
        }

        var body: some View {
            let theme = AppTheme(palette, colorScheme)

            GlassEntry(title: "Manual Temp Basal", page: .bolus, close: state.hideModal) {
                GlassEntryNumber(
                    title: "Amount",
                    value: $state.rate,
                    formatter: formatter,
                    unit: NSLocalizedString("U/hr", comment: ""),
                    color: theme.insulin,
                    textColor: theme.insulinText
                )
                GlassGroup {
                    GlassPicker("Duration", selection: $state.durationIndex) {
                        ForEach(0 ..< state.durationValues.count, id: \.self) { index in
                            Text(verbatim: durationText(state.durationValues[index])).tag(index)
                        }
                    }
                    .font(.system(size: 17, weight: .medium))
                    .frame(minHeight: 52)
                }
                GlassAction(title: NSLocalizedString("Enact", comment: ""), color: theme.insulin) { state.enact() }
                GlassAction(
                    title: NSLocalizedString("Cancel Temp Basal", comment: ""),
                    color: theme.low,
                    textColor: theme.lowText,
                    look: .soft
                ) { state.cancel() }
            }
            .navigationBarHidden(true)
            .alert(
                Text("Max Basal Exceeded"),
                isPresented: $state.maxBasalExceeded
            ) {
                Button("OK") { state.maxBasalExceeded = false }
            } message: {
                Text(
                    String(
                        format: NSLocalizedString(
                            "The rate %.2f U/hr exceeds your Max Basal setting of %.2f U/hr.",
                            comment: "Alert message when manual temp basal rate exceeds Max Basal"
                        ),
                        Double(state.rate),
                        Double(state.settingsManager.pumpSettings.maxBasal)
                    )
                )
            }
        }
    }
}
