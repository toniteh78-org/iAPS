import CoreData
import SwiftUI

// One bolus screen for all three ways of calculating. The calculation itself is in Bolus.StateModel and is
// not changed here: the screen shows its recommendation and gives the confirmed amount back to it.

extension Bolus {
    struct GlassView: View {
        let waitForSuggestion: Bool
        /// A meal waits to be saved together with the bolus
        let fetch: Bool
        let meal: Meals?

        @ObservedObject var state: StateModel

        /// The amount which was typed. Without it the recommendation is shown.
        @State private var typed: Decimal?
        /// Only exactly this amount can be given
        @State private var confirmed: Decimal?
        @State private var isTyping = false
        @State private var showsCalculation = false
        /// The parts of the calculation instead of the chart. Without a tap: only with much insulin on board.
        @State private var choosesBreakdown: Bool?
        @State private var remoteBolus: String?
        @State private var isFinished = false

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        private var theme: AppTheme { AppTheme(palette, colorScheme) }

        private static let amountFormatter: NumberFormatter = {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 2
            formatter.minimumFractionDigits = 1
            return formatter
        }()

        private let unit = NSLocalizedString(" U", comment: "Insulin unit")

        // MARK: Amount

        private var hasRecommendation: Bool {
            guard state.useCalc, !state.waitForSuggestion else { return false }
            return state.eventualBG ? state.suggestion != nil : true
        }

        private var amount: Decimal {
            typed ?? (hasRecommendation ? state.insulinCalculated : 0)
        }

        private var isConfirmed: Bool { confirmed != nil && confirmed == amount && !isNotAllowed }

        private var isTooMuch: Bool { amount > state.maxBolus }

        /// The same limits as before
        private var isNotAllowed: Bool {
            amount <= 0 || isTooMuch || amount < state.minBolus || amount < state.bolusIncrement
        }

        private func text(_ value: Decimal) -> String {
            (Self.amountFormatter.string(from: value as NSNumber) ?? "?") + unit
        }

        private var amountBinding: Binding<Decimal> {
            Binding(
                get: { amount },
                set: { new in
                    // The field reports its number also when the keyboard closes. Only a real change counts.
                    guard new != amount else { return }
                    typed = new
                    confirmed = nil
                }
            )
        }

        // MARK: Actions

        private func give() {
            guard isConfirmed, let confirmed, !isFinished else { return }
            if state.useCalc, let remote = state.remoteBolus() {
                remoteBolus = remote
                return
            }
            deliver(confirmed)
        }

        private func deliver(_ amount: Decimal) {
            guard !isFinished else { return }
            isFinished = true
            state.amount = amount
            // asks for Face ID or the code, if that is set, and then gives the bolus
            state.add()
            // If the unlock was refused the screen is still here and can be used again
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { isFinished = false }
        }

        private func saveOnly() {
            guard !isFinished else { return }
            isFinished = true
            state.amount = 0
            if state.useCalc {
                state.save()
                state.showModal(for: nil)
                if !state.eventualBG, state.currentBG == 0, state.manualGlucose != 0 {
                    state.addManualGlucose()
                }
            } else {
                state.hideModal()
                if fetch { state.saveMeal() }
            }
        }

        private func close() {
            state.hideModal()
            state.notActive()
            if fetch, state.useCalc { state.apsManager.determineBasalSync() }
        }

        private func openMeal() {
            if fetch {
                state.backToCarbsView(override: false, editMode: true)
            } else {
                state.backToCarbsView(override: true, editMode: false)
            }
        }

        // MARK: Body

        var body: some View {
            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(spacing: 12) {
                        if state.useCalc, !isTyping { forecast }
                        if state.useCalc, !state.eventualBG, state.currentBG == 0 { missingGlucose }
                        if fetch { mealCard }
                        amountCard
                        if state.useCalc, !isTyping { options }
                        oldLoop
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { buttons }
            .background { GlassPage(kind: isTooMuch ? .warning : .bolus) }
            .watchKeyboard($isTyping)
            .navigationBarHidden(true)
            .interactiveDismissDisabled(state.useCalc)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .onAppear {
                state.viewActive()
                guard state.useCalc else { return }
                state.waitForCarbs = fetch
                state.waitForSuggestionInitial = waitForSuggestion
                state.waitForSuggestion = waitForSuggestion
                if !state.eventualBG { state.insulinCalculated = state.calculateInsulin() }
                state.start()
            }
            .onDisappear { state.notActive() }
            // A new recommendation is a new amount and has to be confirmed again
            .onChange(of: amount) { if confirmed != amount { confirmed = nil } }
            .sheet(isPresented: $showsCalculation) { calculation }
            .alert(
                "A Remote Bolus Was Just Delivered!",
                isPresented: Binding(get: { remoteBolus != nil }, set: { if !$0 { remoteBolus = nil } })
            ) {
                Button("Bolus", role: .destructive) {
                    if let confirmed, isConfirmed { deliver(confirmed) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(remoteBolus ?? "")
            }
        }

        private var header: some View {
            GlassHeader(title: "Bolus") {
                if fetch {
                    GlassPill(title: "Food", systemImage: "chevron.left") { openMeal() }
                } else {
                    GlassPill(title: "Cancel") { close() }
                }
            } trailing: {
                if fetch {
                    GlassRound(systemImage: "xmark") { close() }
                        .accessibilityLabel(Text("Cancel"))
                } else {
                    GlassPill(
                        title: "Food",
                        systemImage: "fork.knife",
                        tint: theme.carbs,
                        strength: 0.32,
                        textColor: theme.carbsText
                    ) { openMeal() }
                }
            }
        }

        // MARK: Cards

        @ViewBuilder private var forecast: some View {
            if state.waitForSuggestion {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Please wait").foregroundStyle(theme.secondary)
                }
                .font(.system(size: 15, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 90)
                .glassCard()
            } else if state.predictions != nil || showsBreakdown {
                BolusForecast(
                    past: state.pastGlucose,
                    predictions: state.displayPredictions ? state.predictions : nil,
                    eventual: state.evBG,
                    units: state.units,
                    low: state.lowLimit,
                    high: state.highLimit,
                    target: state.target / state.conversion,
                    showsChart: state.displayPredictions,
                    breakdown: showsBreakdown ? breakdown : nil
                )
                .padding(18)
                .glassCard()
            } else {
                Text("No Predictions. Failed loop suggestion.")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(theme.highText)
                    .multilineTextAlignment(.center)
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .glassCard()
            }
        }

        private var missingGlucose: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text("New Glucose Missing").font(.system(size: 15, weight: .semibold)).foregroundStyle(theme.highText)
                HStack {
                    Text("Glucose").font(.system(size: 16, weight: .medium)).foregroundStyle(theme.label)
                    Spacer()
                    BGTextField(
                        "0",
                        mgdlValue: $state.manualGlucose,
                        units: $state.units,
                        isDisabled: false,
                        liveEditing: true,
                        clearsToZero: true
                    )
                    .frame(maxWidth: 160)
                }
            }
            .padding(18)
            .glassCard(tint: theme.high, strength: 0.2)
            .onChange(of: state.manualGlucose) { state.insulinCalculated = state.calculateInsulin() }
        }

        private var mealCard: some View {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: "fork.knife").font(.system(size: 17, weight: .medium)).foregroundStyle(theme.carbs)
                    Text(verbatim: gram(meal?.carbs)).font(.system(size: 16.5, weight: .bold)).foregroundStyle(theme.label)
                    let equivalents = FPUPreview.carbs(
                        fat: meal?.fat as Decimal? ?? 0,
                        protein: meal?.protein as Decimal? ?? 0,
                        settings: state.settingsManager.settings
                    )
                    if equivalents > 0 {
                        Text(verbatim: FPUPreview.text(equivalents))
                            .font(.system(size: 15))
                            .foregroundStyle(theme.secondary)
                    }
                    Spacer(minLength: 4)
                    Button { openMeal() } label: {
                        Text("Change").font(.system(size: 15, weight: .medium)).foregroundStyle(theme.insulinText)
                    }
                    .buttonStyle(.plain)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                if let note = meal?.note, !note.isEmpty {
                    Text(note).font(.system(size: 13)).foregroundStyle(theme.secondary).lineLimit(2)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 54)
            .glassCard(18, tint: theme.carbs, strength: 0.3)
        }

        private func gram(_ value: NSDecimalNumber?) -> String {
            HomeFormat.text(value as Decimal? ?? 0, HomeFormat.one) + NSLocalizedString(" g", comment: "gram of carbs")
        }

        private var amountCard: some View {
            VStack(spacing: 10) {
                HStack {
                    Text("Insulin")
                        .foregroundStyle(isTooMuch ? theme.lowText : isConfirmed ? theme.insulinText : theme.secondary)
                    Spacer()
                    recommendation
                }
                .font(.system(size: 16, weight: .medium))

                if hasRecommendation { onBoardRow }

                GlassNumberField(
                    value: amountBinding,
                    formatter: Self.amountFormatter,
                    unit: unit.trimmingCharacters(in: .whitespaces),
                    size: 78,
                    color: isTooMuch ? theme.lowText : isConfirmed || isTyping ? theme.label : theme.secondary.opacity(0.75),
                    autofocus: !state.useCalc
                )

                confirmation
            }
            .padding(18)
            .glassCard(
                28,
                tint: isTooMuch ? theme.low : isConfirmed ? theme.insulin : nil,
                strength: isTooMuch ? 0.28 : 0.36
            )
            .overlay {
                if isTyping {
                    RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(theme.insulin, lineWidth: 2)
                }
            }
        }

        // MARK: Insulin on board

        /// The insulin on board with which the calculation was made
        private var onBoard: Decimal { -state.iobInsulinReduction }

        /// At least half of the recommended bolus is already on board
        private var isMuchOnBoard: Bool {
            state.insulinCalculated > 0 && onBoard > 0 && onBoard * 2 >= state.insulinCalculated
        }

        private var showsBreakdown: Bool { hasRecommendation && (choosesBreakdown ?? isMuchOnBoard) }

        private var onBoardRow: some View {
            Button {
                if isTyping {
                    UIApplication.shared.endEditing()
                    choosesBreakdown = true
                } else {
                    choosesBreakdown = !showsBreakdown
                }
            } label: {
                HStack(spacing: 12) {
                    pair("On board", onBoard)
                    pair("Algo wants", state.insulinRequired)
                    Spacer(minLength: 0)
                    Image(systemName: showsBreakdown && !isTyping ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isMuchOnBoard ? theme.highText : theme.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .padding(.horizontal, 13)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isMuchOnBoard ? theme.high.opacity(0.27) : theme.track.opacity(0.7))
                }
                .overlay {
                    if isMuchOnBoard {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(theme.high, lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }

        private func pair(_ title: LocalizedStringKey, _ value: Decimal) -> some View {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(isMuchOnBoard ? theme.label : theme.secondary)
                Text(verbatim: HomeFormat.text(value, BolusBreakdown.amount) + unit)
                    .font(.system(size: 15.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(isMuchOnBoard ? theme.highText : theme.label)
            }
        }

        /// Only for showing. Both ways are calculated from the numbers of the state, which itself is not changed.
        /// The amount of the way in use is always the recommended one.
        private var breakdown: BolusBreakdown {
            let reading = state.manualGlucose > 0 ?
                (state.units == .mmolL ? state.manualGlucose.asMmolL : state.manualGlucose) : state.currentBG
            let glucose = state.isf == 0 || reading == 0 ? 0 : (reading - state.target) / state.isf
            let trend = state.deltaBG == 0 ? 0 : state.fifteenMinInsulin
            let parts = state.wholeCobInsulin + state.iobInsulinReduction + glucose + trend
            let predicted = state.isf == 0 ? 0 : max((state.evBG - state.target) / state.isf, 0)
            let factor = state.fraction * (state.useFattyMealCorrectionFactor ? state.fattyMealFactor : 1)

            func bolus(_ insulin: Decimal) -> Decimal {
                if state.minimumPrediction, state.minPredBG < state.threshold { return 0 }
                let step = state.minBolus
                guard step > 0 else { return 0 }
                let rounded = Decimal(round(Double(truncating: (insulin * factor / step) as NSNumber))) * step
                return min(max(rounded, 0), state.maxBolus)
            }

            return BolusBreakdown(
                carbs: state.wholeCobInsulin,
                onBoard: state.iobInsulinReduction,
                glucose: glucose,
                trend: trend,
                target: state.target,
                isf: state.isf,
                insulin: state.eventualBG ? predicted : parts,
                factor: factor,
                byPrediction: state.eventualBG ? state.insulinCalculated :
                    state.suggestion == nil ? nil : bolus(predicted),
                without: state.eventualBG ? bolus(parts) : state.insulinCalculated,
                isMuchOnBoard: isMuchOnBoard,
                units: state.units
            )
        }

        @ViewBuilder private var recommendation: some View {
            if state.useCalc {
                if state.waitForSuggestion {
                    ProgressView()
                } else if hasRecommendation {
                    Button {
                        typed = nil
                        confirmed = nil
                    } label: {
                        Text(
                            verbatim: NSLocalizedString("Recommended", comment: "Bolus") + " " + text(state.insulinCalculated)
                        )
                        .foregroundStyle(theme.insulinText)
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        @ViewBuilder private var confirmation: some View {
            if isTooMuch {
                notice(
                    NSLocalizedString("Above the maximum bolus", comment: "") + " " + text(state.maxBolus),
                    theme.lowText,
                    theme.low
                )
            } else if amount > 0, isNotAllowed {
                notice(
                    NSLocalizedString("The smallest bolus is", comment: "") + " " +
                        text(max(state.minBolus, state.bolusIncrement)),
                    theme.highText,
                    theme.high
                )
            } else {
                Button {
                    if isConfirmed {
                        confirmed = nil
                    } else if !isNotAllowed {
                        confirmed = amount
                        UIApplication.shared.endEditing()
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: isConfirmed ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 26))
                            .foregroundStyle(isConfirmed ? theme.insulin : theme.secondary)
                        Text(
                            verbatim: (
                                isConfirmed ? NSLocalizedString("Confirmed", comment: "The bolus amount") :
                                    NSLocalizedString("Confirm", comment: "The bolus amount")
                            ) + " " + text(amount)
                        )
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isConfirmed ? theme.insulinText : theme.secondary)
                        Spacer()
                        if isConfirmed {
                            Text("Remove").font(.system(size: 15)).foregroundStyle(theme.secondary)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 56)
                    .glassCapsule(tint: isConfirmed ? theme.insulin : .white, strength: isConfirmed ? 0.18 : theme.dark ? 0.02 : 0.7)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isNotAllowed)
                .opacity(isNotAllowed ? 0.5 : 1)
            }
        }

        private func notice(_ text: String, _ textColor: Color, _ tint: Color) -> some View {
            Text(verbatim: text)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(textColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 56)
                .glassCapsule(tint: tint, strength: 0.2)
        }

        private var options: some View {
            HStack(spacing: 12) {
                if !state.waitForSuggestion, state.eventualBG ? state.suggestion != nil : true {
                    Button { showsCalculation = true } label: {
                        Label("Calculations", systemImage: "info.circle")
                            .font(.system(size: 15.5, weight: .medium))
                            .foregroundStyle(theme.insulinText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .glassCard(20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if state.fattyMeals {
                    Toggle(isOn: $state.useFattyMealCorrectionFactor) {
                        Text("Fatty Meal")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(theme.label)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .glassCard(20)
                    .onChange(of: state.useFattyMealCorrectionFactor) {
                        state.insulinCalculated = state.calculateInsulin()
                    }
                }
            }
        }

        @ViewBuilder private var oldLoop: some View {
            if state.useCalc, -state.loopDate.timeIntervalSinceNow / 60 > state.loopReminder, state.lastLoop() != nil {
                VStack(spacing: 3) {
                    Text(
                        verbatim: NSLocalizedString("Last loop", comment: "Bolus screen") + ": " +
                            "\(Int(-state.loopDate.timeIntervalSinceNow / 60)) " +
                            NSLocalizedString("min", comment: "Short form for minutes")
                    )
                    .font(.system(size: 15.5, weight: .semibold))
                    Text("Give or cancel the bolus, so that the next loop can run.")
                        .font(.system(size: 12.5))
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(theme.highText)
                .padding(12)
                .frame(maxWidth: .infinity)
                .glassCard(18, tint: theme.high, strength: 0.24)
            }
        }

        // MARK: Buttons

        private var buttons: some View {
            VStack(spacing: 12) {
                if isTyping {
                    HStack(spacing: 10) {
                        GlassRound(systemImage: "trash", size: 54) {
                            typed = 0
                            confirmed = nil
                        }
                        .accessibilityLabel(Text("Delete"))
                        if fetch {
                            GlassAction(
                                title: NSLocalizedString("Save only the food", comment: ""),
                                color: green
                            ) { saveOnly() }
                        } else {
                            Spacer()
                        }
                        GlassRound(systemImage: "keyboard.chevron.compact.down", size: 54, color: theme.insulinText) {
                            UIApplication.shared.endEditing()
                        }
                        .accessibilityLabel(Text("Hide"))
                    }
                } else {
                    GlassAction(
                        title: isConfirmed ? NSLocalizedString("Give", comment: "Give the bolus") + " " + text(amount) :
                            NSLocalizedString("Give bolus", comment: ""),
                        subtitle: fetch ? NSLocalizedString("and save the food", comment: "") : nil,
                        color: Color(red: 0.08, green: 0.45, blue: 0.94),
                        enabled: isConfirmed && !isFinished
                    ) { give() }

                    if fetch {
                        GlassAction(
                            title: NSLocalizedString("Save only the food", comment: ""),
                            color: isConfirmed ? theme.inRange : green,
                            textColor: theme.inRangeText,
                            look: isConfirmed ? .soft : .solid
                        ) { saveOnly() }
                    } else if state.useCalc, !state.eventualBG, state.currentBG == 0, state.manualGlucose != 0 {
                        GlassAction(
                            title: NSLocalizedString("Save only the glucose", comment: ""),
                            color: green
                        ) { saveOnly() }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }

        private var green: Color { Color(red: 0.18, green: 0.62, blue: 0.33) }

        // MARK: Calculation

        private var calculation: some View {
            VStack(spacing: 0) {
                GlassHeader(title: "Calculations") {
                    EmptyView()
                } trailing: {
                    GlassPill(title: "Close") { showsCalculation = false }
                }
                ScrollView {
                    VStack(spacing: 14) {
                        if state.eventualBG {
                            formula
                        } else {
                            IllustrationView(data: $state.data)
                        }
                    }
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                    .glassCard()
                    .padding(16)
                }
            }
            .background { GlassPage(kind: .bolus) }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }

        private var formula: some View {
            let digits = state.units == .mmolL ? HomeFormat.one : HomeFormat.whole
            return VStack(alignment: .leading, spacing: 12) {
                line("Eventual Glucose", HomeFormat.text(state.evBG, digits), state.units.rawValue)
                line("Target Glucose", HomeFormat.text(state.target, digits), state.units.rawValue)
                line(
                    "ISF",
                    HomeFormat.text(state.isf, HomeFormat.one),
                    state.units.rawValue + NSLocalizedString("/U", comment: "Insulin unit")
                )
                Divider()
                Text("(Eventual Glucose - Target) / ISF").italic().foregroundStyle(theme.secondary)
                if state.insulin > 0 {
                    line("Insulin", text(state.insulin), "")
                    if state.fraction != 1 {
                        line("Factor", state.fraction.formatted(), "")
                    }
                }
                line("Recommended", text(state.insulinCalculated), "")
                    .fontWeight(.bold)
                Divider()
                if state.evBG < state.target {
                    Text("Eventual Glucose is lower than your target glucose. No insulin recommended.")
                        .foregroundStyle(theme.lowText)
                } else if state.minimumPrediction, state.minPredBG < state.threshold {
                    Text("Minimum Predicted Glucose is lower than your glucose threshold. No insulin recommended.")
                        .foregroundStyle(theme.lowText)
                } else {
                    Text("Carbs and previous insulin are included in the eventual glucose prediction.")
                        .foregroundStyle(theme.secondary)
                }
            }
            .font(.system(size: 15))
            .foregroundStyle(theme.label)
            .padding(.horizontal, 18)
        }

        private func line(_ title: LocalizedStringKey, _ value: String, _ unit: String) -> some View {
            HStack(spacing: 5) {
                Text(title)
                Spacer()
                Text(value).monospacedDigit()
                if !unit.isEmpty { Text(unit).foregroundStyle(theme.secondary) }
            }
        }
    }
}

/// The carbohydrates which the storage will create from fat and protein. Only shown, never stored from here.
enum FPUPreview {
    static func carbs(fat: Decimal, protein: Decimal, settings: FreeAPSSettings) -> Decimal {
        guard settings.fatProteinConversion, fat > 0 || protein > 0 else { return 0 }
        return (protein * 4 + fat * 9) / 10 * settings.individualAdjustmentFactor
    }

    static func text(_ carbs: Decimal) -> String {
        "+ " + HomeFormat.text(carbs, HomeFormat.whole) + NSLocalizedString(" g", comment: "gram of carbs") + " " +
            NSLocalizedString("from FPU", comment: "+ 15 g from FPU")
    }
}

/// All parts of the calculation, of the predictions and of the calculator together
struct BolusBreakdown {
    let carbs: Decimal
    let onBoard: Decimal
    let glucose: Decimal
    let trend: Decimal
    /// target and ISF in the unit of the user
    let target: Decimal
    let isf: Decimal
    /// before the factor
    let insulin: Decimal
    let factor: Decimal
    /// nil: there is no prediction
    let byPrediction: Decimal?
    let without: Decimal
    let isMuchOnBoard: Bool
    let units: GlucoseUnits

    static let amount = HomeFormat.number(2, minimum: 1)
    static let signed = HomeFormat.number(2, sign: true, minimum: 1)
}

struct BolusBreakdownView: View {
    let parts: BolusBreakdown

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private let unit = NSLocalizedString(" U", comment: "Insulin unit")

    var body: some View {
        let theme = AppTheme(palette, colorScheme)

        VStack(spacing: 7) {
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 0) {
                    row("Carbs", theme.carbsText, signed(parts.carbs), theme)
                    row("On board", theme.insulinText, signed(parts.onBoard), theme, isMarked: parts.isMuchOnBoard)
                    row("Glucose", theme.inRangeText, signed(parts.glucose), theme)
                    row("Trend", theme.profileText, signed(parts.trend), theme)
                }
                VStack(spacing: 0) {
                    row(
                        "Target",
                        theme.secondary,
                        HomeFormat.text(parts.target, parts.units == .mmolL ? HomeFormat.mmol : HomeFormat.whole),
                        theme
                    )
                    row("ISF", theme.secondary, HomeFormat.text(parts.isf, HomeFormat.one), theme)
                    row("Insulin", theme.secondary, HomeFormat.text(parts.insulin, HomeFormat.two), theme)
                    row("Factor", theme.secondary, "× " + HomeFormat.text(parts.factor, HomeFormat.two), theme)
                }
            }
            Rectangle().fill(theme.line).frame(height: 0.7)
            HStack(spacing: 8) {
                result("By the prediction", parts.byPrediction, theme)
                Spacer(minLength: 4)
                result("Without it", parts.without, theme)
            }
            .padding(.horizontal, 6)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private func signed(_ value: Decimal) -> String {
        value == 0 ? "0" : HomeFormat.text(value, BolusBreakdown.signed)
    }

    private func row(
        _ title: LocalizedStringKey,
        _ color: Color,
        _ value: String,
        _ theme: AppTheme,
        isMarked: Bool = false
    ) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(color)
            Spacer(minLength: 2)
            Text(verbatim: value)
                .font(.system(size: 14.5, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(theme.label)
        }
        .padding(.horizontal, 6)
        .frame(height: 25)
        .background {
            if isMarked {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(theme.high.opacity(0.3))
            }
        }
    }

    private func result(_ title: LocalizedStringKey, _ value: Decimal?, _ theme: AppTheme) -> some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 14.5, weight: .medium)).foregroundStyle(theme.label)
            Text(verbatim: value.map { HomeFormat.text($0, HomeFormat.two) + unit } ?? "–")
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(theme.insulinText)
        }
    }
}

/// The last two hours and the predictions
struct BolusForecast: View {
    struct Reading: Equatable {
        let date: Date
        let glucose: Int
    }

    /// newest last, mg/dL
    let past: [Reading]
    let predictions: Predictions?
    /// already in the unit of the user
    let eventual: Decimal
    let units: GlucoseUnits
    let low: Decimal
    let high: Decimal
    /// mg/dL
    let target: Decimal
    let showsChart: Bool
    /// Shown at the place of the chart
    var breakdown: BolusBreakdown?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appPalette) private var palette

    private var theme: AppTheme { AppTheme(palette, colorScheme) }

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if let last = past.last {
                    Text(verbatim: value(last.glucose))
                        .font(.system(size: 29, weight: .bold))
                        .foregroundStyle(textColor(last.glucose))
                    if past.count > 1 {
                        Text(verbatim: change(last.glucose - past[past.count - 2].glucose))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(theme.secondary)
                    }
                }
                Spacer()
                Text(
                    verbatim: NSLocalizedString("expected", comment: "Live activity, eventual glucose") + " " +
                        HomeFormat.text(eventual, units == .mmolL ? HomeFormat.mmol : HomeFormat.whole)
                )
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundStyle(theme.label)
            }
            .monospacedDigit()

            if let breakdown {
                BolusBreakdownView(parts: breakdown).frame(height: 142, alignment: .top)
            } else if showsChart {
                chart.frame(height: 118)
                legend.frame(height: 16)
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 0) {
            entry("IOB", theme.insulin)
            Spacer(minLength: 6)
            entry("ZT", theme.zt)
            Spacer(minLength: 6)
            entry("COB", theme.carbs)
            Spacer(minLength: 6)
            entry("UAM", theme.uam)
            Spacer(minLength: 6)
            entry(NSLocalizedString("Target", comment: ""), theme.inRange)
        }
    }

    private func entry(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(verbatim: name).font(.system(size: 12, weight: .semibold)).foregroundStyle(theme.secondary)
        }
        .lineLimit(1)
    }

    private func value(_ glucose: Int) -> String {
        units == .mmolL ? HomeFormat.text(glucose.asMmolL, HomeFormat.mmol) : "\(glucose)"
    }

    private func change(_ delta: Int) -> String {
        units == .mmolL ? HomeFormat.text(delta.asMmolL, HomeFormat.signedMmol) :
            HomeFormat.text(Decimal(delta), HomeFormat.signedWhole)
    }

    private func textColor(_ glucose: Int) -> Color {
        Decimal(glucose) < low ? theme.lowText : Decimal(glucose) < high ? theme.inRangeText : theme.highText
    }

    private func color(_ glucose: Double) -> Color {
        glucose < Double(truncating: low as NSNumber) ? theme.low :
            glucose < Double(truncating: high as NSNumber) ? theme.inRange : theme.high
    }

    private var lines: [(values: [Int], color: Color)] {
        [
            (predictions?.iob ?? [], theme.insulin),
            (predictions?.zt ?? [], theme.zt),
            (predictions?.cob ?? [], theme.carbs),
            (predictions?.uam ?? [], theme.uam)
        ]
    }

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter
    }()

    private var chart: some View {
        GeometryReader { geo in
            let now = past.last?.date ?? .now
            let back: TimeInterval = 2 * 3600
            let ahead = max(Double(lines.map(\.values.count).max() ?? 0) * 300, 3600)
            let width = geo.size.width - 30
            let height = geo.size.height - 20
            let all = past.map(\.glucose) + lines.flatMap(\.values)
            let bottom = Double(min(all.min() ?? 60, 60) - 10)
            let top = Double(max(all.max() ?? 200, Int(truncating: high as NSNumber) + 20) + 10)
            let x: (TimeInterval) -> CGFloat = { CGFloat(($0 + back) / (back + ahead)) * width }
            let y: (Double) -> CGFloat = { CGFloat(1 - ($0 - bottom) / max(top - bottom, 1)) * height }
            let upper = y(Double(truncating: high as NSNumber))
            let lower = y(Double(truncating: low as NSNumber))
            let goal = y(Double(truncating: target as NSNumber))

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(theme.inRange.opacity(0.16))
                    .frame(width: width, height: max(lower - upper, 0))
                    .offset(y: upper)

                if goal > 0, goal < height {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: goal))
                        path.addLine(to: CGPoint(x: width, y: goal))
                    }
                    .stroke(theme.inRange.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }

                Path { path in
                    path.move(to: CGPoint(x: x(0), y: 0))
                    path.addLine(to: CGPoint(x: x(0), y: height))
                }
                .stroke(theme.secondary.opacity(0.6), lineWidth: 1)

                ForEach(lines.indices, id: \.self) { index in
                    Path { path in
                        for (step, value) in lines[index].values.enumerated() where step > 0 {
                            let point = CGPoint(x: x(Double(step) * 300), y: y(Double(value)))
                            path.addEllipse(in: CGRect(x: point.x - 1.5, y: point.y - 1.5, width: 3, height: 3))
                        }
                    }
                    .fill(lines[index].color)
                }

                ForEach(Array(zip(past, past.dropFirst()).enumerated()), id: \.offset) { _, pair in
                    if pair.1.date.timeIntervalSince(pair.0.date) < 16 * 60 {
                        Path { path in
                            path.move(to: CGPoint(x: x(pair.0.date.timeIntervalSince(now)), y: y(Double(pair.0.glucose))))
                            path.addLine(to: CGPoint(x: x(pair.1.date.timeIntervalSince(now)), y: y(Double(pair.1.glucose))))
                        }
                        .stroke(
                            color(Double(pair.0.glucose + pair.1.glucose) / 2),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round)
                        )
                    }
                }

                if let last = past.last {
                    Circle().fill(Color.white).frame(width: 11, height: 11)
                        .overlay { Circle().fill(color(Double(last.glucose))).frame(width: 8, height: 8) }
                        .position(x: x(0), y: y(Double(last.glucose)))
                }

                Group {
                    Text(verbatim: value(Int(truncating: high as NSNumber))).position(x: width + 16, y: upper)
                    Text(verbatim: value(Int(truncating: low as NSNumber))).position(x: width + 16, y: lower)
                    Text(verbatim: Self.time.string(from: now.addingTimeInterval(-back)))
                        .fixedSize()
                        .position(x: 17, y: height + 12)
                    Text(NSLocalizedString("now", comment: "Live activity, below the chart"))
                        .fixedSize()
                        .position(x: x(0), y: height + 12)
                    Text(verbatim: Self.time.string(from: now.addingTimeInterval(ahead)))
                        .fixedSize()
                        .position(x: width - 17, y: height + 12)
                }
                .font(.system(size: 11))
                .foregroundStyle(theme.secondary)
            }
        }
    }
}
