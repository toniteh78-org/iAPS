import SwiftUI

struct BGTextField: View {
    let placeholder: String
    @Binding var mgdlValue: Decimal
    @Binding var units: GlucoseUnits
    var isDisabled: Bool
    var liveEditing: Bool // when true: update the value as the user types; when false: only update the value when the user finishes typing (closes the keyboard)

    var clearsToZero: Bool // when true: the trash button also sets the value to 0

    @Environment(\.isGlassForm) private var isGlassForm

    init(
        _ placeholder: String,
        mgdlValue: Binding<Decimal>,
        units: Binding<GlucoseUnits>,
        isDisabled: Bool,
        liveEditing: Bool = false,
        clearsToZero: Bool = false
    ) {
        self.placeholder = placeholder
        _mgdlValue = mgdlValue
        _units = units
        self.isDisabled = isDisabled
        self.liveEditing = liveEditing
        self.clearsToZero = clearsToZero
    }

    private var mmolLFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        return formatter
    }

    private var mgdLFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter
    }

    private var displayValue: Binding<Decimal> {
        Binding(
            get: { units == .mmolL ? mgdlValue.asMmolL : mgdlValue },
            set: { newValue in mgdlValue = units == .mmolL ? newValue.asMgdL : newValue }
        )
    }

    var body: some View {
        HStack {
            DecimalTextField(
                placeholder,
                value: displayValue,
                formatter: units == .mmolL ? mmolLFormatter : mgdLFormatter,
                liveEditing: liveEditing,
                clearsToZero: clearsToZero
            )
            .disabled(isDisabled)

            // On the pages with tiles the unit stands under the name, see unitBelow
            if !isGlassForm {
                Text(units == .mmolL ? LocalizedStringKey("mmol/L") : LocalizedStringKey("mg/dL"))
                    .foregroundStyle(.secondary)
            }
        }
        // The name of the setting in front of it gets the rest of the width
        .layoutPriority(isGlassForm ? -1 : 0)
    }
}
