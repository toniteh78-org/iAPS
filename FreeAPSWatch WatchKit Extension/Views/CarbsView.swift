import SwiftUI

struct CarbsView: View {
    @EnvironmentObject var state: WatchStateModel

    // Selected nutrient
    enum Selection: Hashable {
        case carbs
        case fat
        case protein
    }

    @State private var selection: Selection = .carbs
    @State private var carbAmount = 0.0
    @State private var fatAmount = 0.0
    @State private var proteinAmount = 0.0
    @FocusState private var crown: Selection?

    private var isEmpty: Bool {
        carbAmount.rounded() <= 0 && fatAmount.rounded() <= 0 && proteinAmount.rounded() <= 0
    }

    var body: some View {
        VStack(spacing: 5) {
            row(.carbs, "Carbs", $carbAmount, maxCarbs, WatchColor.carbs)
            if state.displayFatAndProteinOnWatch {
                row(.fat, "Fat", $fatAmount, 240, WatchColor.fat)
                row(.protein, "Protein", $proteinAmount, 240, WatchColor.protein)
            } else {
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                Button { save(openBolus: false) } label: {
                    Text("Save")
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .watchCapsule(tint: Color(red: 0.11, green: 0.6, blue: 0.3), strength: 0.9)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button { save(openBolus: true) } label: {
                    Image("bolus", bundle: nil)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 20, height: 20)
                        .frame(width: 44, height: 40)
                        .watchCapsule(tint: WatchColor.insulin, strength: 0.5)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Bolus"))
            }
            .foregroundColor(.white)
            .disabled(isEmpty)
            .opacity(isEmpty ? 0.45 : 1)
        }
        .padding(.horizontal, 4)
        .background { WatchPage(color: WatchColor.carbs, strength: 0.36) }
        .onAppear { crown = .carbs }
    }

    private var maxCarbs: Double { Double(truncating: (state.maxCOB ?? 120) as NSNumber) }

    private func row(
        _ entry: Selection,
        _ title: LocalizedStringKey,
        _ amount: Binding<Double>,
        _ limit: Double,
        _ color: Color
    ) -> some View {
        let isSelected = selection == entry
        return HStack(spacing: 2) {
            if isSelected {
                step("minus") { amount.wrappedValue = max(amount.wrappedValue.rounded() - 5, 0) }
            }
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(isSelected ? .white : color)
                .minimumScaleFactor(0.55)
            Spacer(minLength: 2)
            Text(WatchFormat.number(amount.wrappedValue.rounded(), 0) + WatchFormat.gram)
                .font(.system(size: isSelected ? 20 : 17, weight: .bold))
                .monospacedDigit()
                .foregroundColor(.white)
                .minimumScaleFactor(0.7)
                .layoutPriority(1)
            if isSelected {
                step("plus") { amount.wrappedValue = min(amount.wrappedValue.rounded() + 5, limit) }
            }
        }
        .lineLimit(1)
        .padding(.leading, isSelected ? 2 : 10)
        .padding(.trailing, isSelected ? 2 : 10)
        .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 44)
        .watchGlass(14, tint: isSelected ? color : .white, strength: isSelected ? 0.42 : 0.09)
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .focusable(isSelected)
        .focused($crown, equals: entry)
        .focusEffectDisabled()
        .digitalCrownRotation(
            amount,
            from: 0,
            through: max(limit, 1),
            by: 1,
            sensitivity: .medium,
            isContinuous: false,
            isHapticFeedbackEnabled: true
        )
        .onTapGesture {
            selection = entry
            DispatchQueue.main.async { crown = entry }
        }
    }

    private func step(_ name: String, action: @escaping () -> Void) -> some View {
        Button {
            WKInterfaceDevice.current().play(.click)
            action()
        } label: {
            Image(systemName: name)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 30, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func save(openBolus: Bool) {
        WKInterfaceDevice.current().play(.click)
        state.addMeal(
            Int(min(carbAmount.rounded(), maxCarbs)),
            fat: Int(fatAmount.rounded()),
            protein: Int(proteinAmount.rounded()),
            openBolus: openBolus
        )
    }
}

struct CarbsView_Previews: PreviewProvider {
    static var previews: some View {
        let state = WatchStateModel()
        state.displayFatAndProteinOnWatch = true
        return CarbsView().environmentObject(state)
    }
}
