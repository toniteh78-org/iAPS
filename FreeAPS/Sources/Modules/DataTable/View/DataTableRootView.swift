import CoreData
import SwiftUI
import Swinject

extension DataTable {
    struct RootView: BaseView {
        let resolver: Resolver
        @StateObject var state: StateModel
        @Environment(\.colorScheme) var colorScheme
        @Environment(\.appPalette) private var palette

        @State private var isRemoveHistoryItemAlertPresented: Bool = false
        @State private var alertTitle: String = ""
        @State private var alertMessage: String = ""

        @State private var alertTreatmentToDelete: Treatment?
        @State private var alertGlucoseToDelete: Glucose?

        @State private var showExternalInsulin: Bool = false
        @State private var showFutureEntries: Bool = false // default to hide equivalents
        @State private var showManualGlucose: Bool = false
        @State private var editIsPresented: Bool = false
        @State private var isAmountUnconfirmed: Bool = true
        @State private var displayMicronutrients: Bool = false

        @FetchRequest(
            entity: Meals.entity(),
            sortDescriptors: [NSSortDescriptor(key: "actualDate", ascending: false)],
            predicate: NSCompoundPredicate(
                andPredicateWithSubpredicates: [
                    NSPredicate(format: "actualDate > %@", DateFilter.day.startDate),
                    NSPredicate(format: "actualDate < %@", Date.now as NSDate)
                ]
            )
        ) private var meals: FetchedResults<Meals>

        private var insulinFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 2
            return formatter
        }

        private var glucoseFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal

            if state.units == .mmolL {
                formatter.maximumFractionDigits = 1
                formatter.roundingMode = .halfUp
            } else {
                formatter.maximumFractionDigits = 0
            }
            return formatter
        }

        private var manualGlucoseFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            if state.units == .mmolL {
                formatter.maximumFractionDigits = 1
                formatter.roundingMode = .ceiling
            } else {
                formatter.maximumFractionDigits = 0
            }
            return formatter
        }

        private var dateFormatter: DateFormatter {
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            return formatter
        }

        private var hourFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 1
            return formatter
        }

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        var body: some View {
            HistoryPages(mode: state.mode) {
                Form { treatmentsList }
            } glucose: {
                Form { glucoseList }
            }
            .dynamicTypeSize(...DynamicTypeSize.large)
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarItems(trailing: Button("Close", action: state.hideModal))
            .sheet(isPresented: $showManualGlucose) {
                addGlucoseView
            }
            .sheet(isPresented: $showExternalInsulin, onDismiss: { if isAmountUnconfirmed { state.externalInsulinAmount = 0
                state.externalInsulinDate = Date() } }) {
                addExternalInsulinView
            }
            .sheet(isPresented: $editIsPresented) { edit }
        }

        private var treatmentsList: some View {
            List {
                HStack {
                    Button(action: { showExternalInsulin = true
                        state.externalInsulinDate = Date() }, label: {
                        HStack {
                            Image(systemName: "syringe")
                            Text("Add Insulin")
                                .foregroundColor(Color.secondary)
                                .font(.caption)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }).buttonStyle(.borderless)
                    Spacer()
                }

                HStack {
                    HStack {
                        Text("Total")
                        Text(insulinFormatter.string(from: (state.tdd.0 + state.tdd.1) as NSNumber) ?? "")
                        Text("U")
                    }
                    Spacer()
                    HStack {
                        Text(hourFormatter.string(from: state.tdd.2 as NSNumber) ?? "")
                        Text("h")
                    }
                }.foregroundStyle(.gray)

                HStack {
                    HStack {
                        Text("Today")
                        Text(insulinFormatter.string(from: (state.insulinToday.0 + state.insulinToday.1) as NSNumber) ?? "")
                        Text("U")
                    }
                    Spacer()
                    HStack {
                        Text(hourFormatter.string(from: state.insulinToday.2 as NSNumber) ?? "")
                        Text("h")
                    }
                }.foregroundStyle(.gray)

                if !state.treatments.isEmpty {
                    ForEach(state.treatments) { item in
                        treatmentView(item)
                    }
                } else {
                    HStack {
                        Text("No data.")
                    }
                }
            }
        }

        private var glucoseList: some View {
            List {
                HStack {
                    Button(
                        action: { showManualGlucose = true
                            state.manualGlucose = 0 },
                        label: { Image(systemName: "plus.circle.fill").foregroundStyle(.secondary)
                        }
                    ).buttonStyle(.borderless)
                    Text(state.units.rawValue).foregroundStyle(.secondary)
                    Spacer()
                    Text("Time").foregroundStyle(.secondary)
                }
                if !state.glucose.isEmpty {
                    ForEach(state.glucose) { item in
                        glucoseView(item, isManual: item.glucose)
                    }
                } else {
                    HStack {
                        Text("No data.")
                    }
                }
            }
        }

        var addGlucoseView: some View {
            let theme = AppTheme(palette, colorScheme)
            let limitLow: Decimal = state.units == .mmolL ? 0.8 : 14
            let limitHigh: Decimal = state.units == .mmolL ? 40 : 720

            return GlassEntry(title: "Add Glucose", page: .target, close: { showManualGlucose = false }) {
                GlassEntryNumber(
                    title: "New Glucose",
                    value: $state.manualGlucose,
                    formatter: manualGlucoseFormatter,
                    unit: state.units.rawValue,
                    color: theme.inRange,
                    textColor: theme.inRangeText
                )
                GlassAction(
                    title: NSLocalizedString("Save", comment: ""),
                    color: theme.insulin,
                    enabled: state.manualGlucose >= limitLow && state.manualGlucose <= limitHigh
                ) {
                    state.addManualGlucose()
                    isAmountUnconfirmed = false
                    showManualGlucose = false
                }
            }
        }

        /// This was entered on the watch
        private var watchSymbol: some View {
            Image(systemName: ActionSymbol.watch)
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Watch"))
        }

        @ViewBuilder private func treatmentView(_ item: Treatment) -> some View {
            VStack {
                if item.type == .carbs, let meal = filtered(id: item.id) {
                    HStack {
                        Image(systemName: "fork.knife.circle.fill").foregroundStyle(Color.loopYellow)

                        if let note = meal.note, !note.isEmpty {
                            Text(note)
                        } else {
                            Text("Meal")
                        }
                        if item.isFromWatch { watchSymbol }

                        Spacer()

                        Text(dateFormatter.string(from: item.date))
                            .moveDisabled(true)
                    }.padding(.bottom, 1)

                    // Horizontal adjustments
                    let leading: CGFloat = 28
                    let trailing: CGFloat = -100
                    let height: CGFloat = 15

                    if meal.carbs != 0 {
                        HStack(spacing: 0) {
                            Text("Carbs").frame(maxWidth: .infinity, alignment: .leading)
                            Text(item.amountText + NSLocalizedString(" g", comment: ""))
                                .frame(maxWidth: .infinity, alignment: .trailing).offset(x: trailing)
                        }
                        .frame(maxHeight: height)
                        .padding(.leading, leading)
                        .foregroundStyle(.secondary)
                    }

                    if meal.fat != 0 {
                        HStack(spacing: 0) {
                            Text("Fat").frame(maxWidth: .infinity, alignment: .leading)
                            Text(
                                (hourFormatter.string(from: (meal.fat ?? 0) as NSNumber) ?? "") +
                                    NSLocalizedString(" g", comment: "")
                            ).frame(maxWidth: .infinity, alignment: .trailing).offset(x: trailing)
                        }
                        .frame(maxHeight: height)
                        .padding(.leading, leading)
                        .foregroundStyle(.secondary)
                        .font(.callout)
                    }

                    if meal.protein != 0 {
                        HStack(spacing: 0) {
                            Text("Protein").frame(maxWidth: .infinity, alignment: .leading)
                            Text(
                                (hourFormatter.string(from: (meal.protein ?? 0) as NSNumber) ?? "") +
                                    NSLocalizedString(" g", comment: "")
                            ).frame(maxWidth: .infinity, alignment: .trailing).offset(x: trailing)
                        }
                        .frame(maxHeight: height)
                        .padding(.leading, leading)
                        .foregroundStyle(.secondary)
                        .font(.callout)
                    }

                    if meal.fiber != 0 {
                        HStack(spacing: 0) {
                            Text("Fiber").frame(maxWidth: .infinity, alignment: .leading)
                            Text(
                                (hourFormatter.string(from: (meal.fiber ?? 0) as NSNumber) ?? "") +
                                    NSLocalizedString(" g", comment: "")
                            ).frame(maxWidth: .infinity, alignment: .trailing).offset(x: trailing)
                        }
                        .frame(maxHeight: height)
                        .padding(.leading, leading)
                        .foregroundStyle(.secondary)
                        .font(.callout)
                    }

                    // MARK: Micronutrients

                    if !meal.micronutrientTotals.isEmpty {
                        Button {
                            displayMicronutrients.toggle()
                        } label: {
                            Label(
                                micronutrientTitle(meal.micronutrientTotals),
                                systemImage: "pills.fill"
                            )
                            .font(.caption.weight(.semibold))
                            .labelStyle(.titleAndIcon)
                            .padding(.vertical, 4)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.blue)

                        if displayMicronutrients {
                            let micros = typed(meals: meal.micronutrientTotals)
                            ForEach(micros, id: \.id) { micronutrient in
                                HStack(spacing: 0) {
                                    Text(NSLocalizedString(micronutrient.nutrient.displayName, comment: ""))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(
                                        (hourFormatter.string(from: micronutrient.value as NSNumber) ?? "") +
                                            micronutrient.unit
                                    )
                                    .frame(maxWidth: .infinity, alignment: .trailing).offset(x: trailing)
                                }
                                .padding(.leading, leading)
                                .font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }

                } else if item.type == .carbs {
                    HStack {
                        Image(systemName: "circle.fill").foregroundStyle(item.color)

                        Text(item.type.name)
                        Text(item.amountText).foregroundColor(.secondary)
                        if item.isFromWatch { watchSymbol }
                        Spacer()
                        Text(dateFormatter.string(from: item.date))
                            .moveDisabled(true)
                    }
                } else {
                    HStack {
                        if item.type == .bolus {
                            Image(systemName: "circle.fill").foregroundStyle(item.color)
                        } else {
                            Image(systemName: "circle.fill").foregroundStyle(item.color)
                        }
                        Text((item.isSMB ?? false) ? "SMB" : item.type.name)
                        Text(item.amountText).foregroundColor(.secondary)
                        if item.isFromWatch { watchSymbol }

                        if let duration = item.durationText {
                            Text(duration).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(dateFormatter.string(from: item.date))
                            .moveDisabled(true)
                    }
                }
            }.padding(.vertical, (item.type == .carbs || item.type == .bolus) ? 10 : 0)
                .swipeActions(edge: .leading) {
                    Button {
                        state.updateVariables(mealItem: item, complex: filtered(id: item.id))
                        editIsPresented.toggle()
                    }
                    label: { Label("Edit", systemImage: "pencil.line") }
                }.disabled(item.type != .carbs)
                .swipeActions {
                    Button(
                        "Delete",
                        systemImage: "trash.fill",
                        role: .none,
                        action: {
                            alertTreatmentToDelete = item

                            if item.type == .carbs {
                                alertTitle = "Delete Carbs?"
                                alertMessage = dateFormatter.string(from: item.date) + ", " + item.amountText
                            } else {
                                // item is insulin treatment; item.type == .bolus
                                alertTitle = "Delete Insulin?"
                                alertMessage = dateFormatter.string(from: item.date) + ", " + item.amountText

                                if item.isSMB ?? false {
                                    // Add text snippet, so that alert message is more descriptive for SMBs
                                    alertMessage += "SMB"
                                }
                            }

                            isRemoveHistoryItemAlertPresented = true
                        }
                    ).tint(.red)
                }.disabled(item.type == .tempBasal || item.type == .tempTarget || item.type == .resume || item.type == .suspend)
                .alert(
                    Text(NSLocalizedString(alertTitle, comment: "")),
                    isPresented: $isRemoveHistoryItemAlertPresented
                ) {
                    Button("Cancel", role: .cancel) {}
                    Button("Delete", role: .destructive) {
                        guard let treatmentToDelete = alertTreatmentToDelete else {
                            debug(.default, "Cannot unwrap alertTreatmentToDelete!")
                            return
                        }

                        if treatmentToDelete.type == .carbs {
                            state.deleteCarbs(treatmentToDelete, storage: filtered(id: treatmentToDelete.id))
                        } else {
                            state.deleteInsulin(treatmentToDelete)
                        }
                    }
                } message: {
                    Text("\n" + NSLocalizedString(alertMessage, comment: ""))
                }
        }

        var addExternalInsulinView: some View {
            let theme = AppTheme(palette, colorScheme)
            let isTooMuch = state.externalInsulinAmount > state.maxBolus

            return GlassEntry(title: "External Insulin", page: isTooMuch ? .warning : .bolus, close: {
                showExternalInsulin = false
                state.externalInsulinAmount = 0
            }) {
                GlassEntryNumber(
                    title: "Amount",
                    value: $state.externalInsulinAmount,
                    formatter: insulinFormatter,
                    unit: NSLocalizedString("U", comment: ""),
                    color: isTooMuch ? theme.low : theme.insulin,
                    textColor: isTooMuch ? theme.lowText : theme.insulinText,
                    numberColor: isTooMuch ? theme.lowText : nil
                )
                GlassGroup {
                    DatePicker("Date", selection: $state.externalInsulinDate, in: ...Date())
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(theme.label)
                        .frame(minHeight: 52)
                }
                if isTooMuch {
                    Text("⚠️ Warning! The entered insulin amount is greater than your Max Bolus setting!")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.lowText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10)
                }
                GlassAction(
                    title: NSLocalizedString("Log external insulin", comment: ""),
                    color: isTooMuch ? theme.low : theme.insulin,
                    enabled: state.externalInsulinAmount > 0 && state.externalInsulinAmount <= state.maxBolus * 3
                ) {
                    state.addExternalInsulin()
                    isAmountUnconfirmed = false
                    showExternalInsulin = false
                }
            }
        }

        @ViewBuilder private func glucoseView(_ item: Glucose, isManual: BloodGlucose) -> some View {
            HStack {
                Text(item.glucose.glucose.map {
                    (
                        isManual.type == GlucoseType.manual.rawValue ?
                            manualGlucoseFormatter :
                            glucoseFormatter
                    )
                    .string(from: Double(
                        state.units == .mmolL ? $0.asMmolL : Decimal($0)
                    ) as NSNumber)!
                } ?? "--")
                if isManual.type == GlucoseType.manual.rawValue {
                    Image(systemName: "drop.fill").symbolRenderingMode(.monochrome).foregroundStyle(.red)
                } else {
                    Text(item.glucose.direction?.symbol ?? "--")
                }
                Spacer()

                Text(dateFormatter.string(from: item.glucose.dateString))
            }
            .swipeActions {
                Button(
                    "Delete",
                    systemImage: "trash.fill",
                    role: .none,
                    action: {
                        alertGlucoseToDelete = item
                        let valueText = (
                            isManual.type == GlucoseType.manual.rawValue ?
                                manualGlucoseFormatter :
                                glucoseFormatter
                        ).string(from: Double(
                            state.units == .mmolL ? Double(item.glucose.value.asMmolL) : item.glucose.value
                        ) as NSNumber)! + " " + state.units.rawValue
                        alertTitle = "Delete Glucose?"
                        alertMessage = dateFormatter.string(from: item.glucose.dateString) + ", " + valueText
                        isRemoveHistoryItemAlertPresented = true
                    }
                ).tint(.red)
            }
            .alert(
                Text(NSLocalizedString(alertTitle, comment: "")),
                isPresented: $isRemoveHistoryItemAlertPresented
            ) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    guard let glucoseToDelete = alertGlucoseToDelete else {
                        print("Cannot unwrap alertTreatmentToDelete!")
                        return
                    }
                    state.deleteGlucose(glucoseToDelete)
                }
            } message: {
                Text("\n" + NSLocalizedString(alertMessage, comment: ""))
            }
        }

        private func micronutrientTitle(_ micros: [MicroNutrient: Decimal]) -> String {
            let count = micros.count
            guard count > 1 else {
                return "\(count) " + NSLocalizedString("Micronutrient", comment: "")
            }
            return "\(count) " + NSLocalizedString("Micronutrients", comment: "")
        }

        @ViewBuilder private var edit: some View {
            if let item = state.treatment {
                let theme = AppTheme(palette, colorScheme)

                GlassEntry(title: "Meal", closeTitle: "Cancel", page: .food, close: { editIsPresented = false }) {
                    GlassGroup {
                        TextField("Meal", text: $state.meal.note)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(theme.label)
                            .frame(minHeight: 50)
                    }
                    GlassGroup { macros(theme) }

                    if !state.meal.micronutrient.isEmpty {
                        GlassCaption(title: "Micronutrients")
                        GlassGroup { micros(theme) }
                    }

                    GlassAction(title: NSLocalizedString("Save", comment: ""), color: theme.insulin) {
                        editIsPresented.toggle()

                        /// To Do: Fix the saving. Not working properly
                        state.updateCarbs(
                            treatment: item,
                            computed: filtered(id: item.id)
                        )
                    }
                }
            }
        }

        @ViewBuilder private func macros(_ theme: AppTheme) -> some View {
            let gram = NSLocalizedString("g", comment: "")

            GlassEntryRow(
                title: NSLocalizedString("Carbs", comment: ""),
                color: theme.carbsText,
                value: $state.meal.carbs,
                formatter: hourFormatter,
                unit: gram,
                autofocus: true
            )
            GlassLine()
            GlassEntryRow(
                title: NSLocalizedString("Fat", comment: ""),
                color: theme.fatText,
                value: $state.meal.fat,
                formatter: hourFormatter,
                unit: gram
            )
            GlassLine()
            GlassEntryRow(
                title: NSLocalizedString("Protein", comment: ""),
                color: theme.proteinText,
                value: $state.meal.protein,
                formatter: hourFormatter,
                unit: gram
            )
            GlassLine()
            GlassEntryRow(
                title: NSLocalizedString("Fiber", comment: ""),
                color: theme.secondary,
                value: $state.meal.fiber,
                formatter: hourFormatter,
                unit: gram
            )
        }

        @ViewBuilder private func micros(_ theme: AppTheme) -> some View {
            ForEach(Array(state.meal.micronutrient.enumerated()), id: \.offset) { index, nutrient in
                if index > 0 { GlassLine() }
                GlassEntryRow(
                    title: NSLocalizedString(nutrient.substance.displayName, comment: ""),
                    color: theme.label,
                    value: Binding(
                        get: { state.meal.micronutrient[index].amount },
                        set: { newValue in state.meal.micronutrient[index].amount = newValue }
                    ),
                    formatter: hourFormatter,
                    unit: nutrient.substance.unit
                )
            }
        }

        private func filtered(id: String?) -> Meals? {
            guard let id else { return nil }

            return meals.first {
                $0.id == id
            }
        }

        private func typed(meals: [MicroNutrient: Decimal]) -> [MicroData] {
            meals.map { micro -> MicroData in
                MicroData(
                    nutrient: micro.key,
                    value: micro.value,
                    unit: micro.key.unit
                )
            }.sorted(by: { $0.value > $1.value })
        }
    }
}

/// Both lists stay ready, so a tap only shows the other one. The choice is kept here and not in the state:
/// a change of the state would build the long lists again, and the button stood still until that was done.
private struct HistoryPages<Treatments: View, Readings: View>: View {
    @State private var mode: DataTable.Mode
    /// The hidden list is built when the screen is already open
    @State private var isReady = false

    private let treatments: Treatments
    private let glucose: Readings

    init(
        mode: DataTable.Mode,
        @ViewBuilder treatments: () -> Treatments,
        @ViewBuilder glucose: () -> Readings
    ) {
        _mode = State(initialValue: mode)
        self.treatments = treatments()
        self.glucose = glucose()
    }

    var body: some View {
        VStack {
            GlassSegments(
                items: DataTable.Mode.allCases.map { ($0, $0.name) },
                selection: mode,
                height: 34
            ) { mode = $0 }
                .padding(.horizontal)

            ZStack {
                if isReady || mode == .treatments { page(treatments, isShown: mode == .treatments) }
                if isReady || mode == .glucose { page(glucose, isShown: mode == .glucose) }
            }
            // Only the choice moves, the list changes at once
            .animation(nil, value: mode)
        }
        .task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            isReady = true
        }
    }

    private func page<Page: View>(_ page: Page, isShown: Bool) -> some View {
        page
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
    }
}
