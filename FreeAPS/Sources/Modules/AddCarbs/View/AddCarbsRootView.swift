import Combine
import CoreData
import OSLog
import SwiftUI
import Swinject

extension AddCarbs {
    struct RootView: BaseView {
        let resolver: Resolver
        let editMode: Bool
        let override: Bool
        let mode: MealMode.Mode
        @StateObject var state: StateModel
        @StateObject var foodSearchState = FoodSearchStateModel()

        @State var dish: String = ""
        @State var isPromptPresented = false
        @State var saved = false
        @State var pushed = false
        @State var button = false

        @State private var showAlert = false
        @State private var presentPresets = false
        @State private var string = ""
        @State private var showMicronutrients = false

        private enum Field {
            case carbs
            case fat
            case protein
        }

        @State private var isTyping = false
        @State private var field = Field.carbs
        @State private var isFinished = false

        // Food Search States
        @State private var showCancelConfirmation = false

        @State private var newPreset: (
            dish: String,
            carbs: Decimal,
            fat: Decimal,
            protein: Decimal,
            fiber: Decimal,
            micronutrient: [MicronutrientValue]
        ) = ("", 0, 0, 0, 0, [])

        @FetchRequest(
            entity: Presets.entity(),
            sortDescriptors: [NSSortDescriptor(key: "dish", ascending: true)], predicate:
            NSCompoundPredicate(
                andPredicateWithSubpredicates: [
                    NSPredicate(format: "dish != %@", " " as String),
                    NSPredicate(format: "dish != %@", "Empty" as String)
                ]
            )
        ) var carbPresets: FetchedResults<Presets>

        @Environment(\.managedObjectContext) var moc
        @Environment(\.colorScheme) var colorScheme
        @Environment(\.appPalette) private var palette
        @EnvironmentObject var mainState: Main.StateModel

        init(
            resolver: Resolver,
            editMode: Bool,
            override: Bool,
            mode: MealMode.Mode
        ) {
            self.resolver = resolver
            self.editMode = editMode
            self.override = override
            self.mode = mode
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        private static let formatter: NumberFormatter = {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 1
            return formatter
        }()

        private func format(_ value: Decimal) -> String {
            Self.formatter.string(from: value as NSNumber) ?? ""
        }

        var body: some View {
            content
                .background { GlassPage(kind: .food) }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .navigationBarHidden(true)
                .watchKeyboard($isTyping)
                .sheet(isPresented: $foodSearchState.showingSettings) {
                    FoodSearchSettingsView(state: state)
                }
                .sheet(isPresented: $isPromptPresented) { editView }
                .confirmationDialog(
                    NSLocalizedString("Discard Meal?", comment: "Discard Meal"),
                    isPresented: $showCancelConfirmation,
                    titleVisibility: .visible,
                    actions: cancelDialogActions,
                    message: { Text("Do you want to discard this meal?") }
                )
                .onAppear(perform: handleOnAppear)
                .onDisappear { mainState.shouldPreventModalDismiss = false }
                .onChange(of: shouldPreventDismiss) { syncDismissState() }
                .onChange(of: foodSearchState.showSavedFoods) { syncDismissState() }
                .onChange(of: carbPresets.count) { updateSavedFoods() }
                .sheet(isPresented: $foodSearchState.showNewSavedFoodEntry) { foodItemEditorSheet }
        }

        @ViewBuilder private var content: some View {
            VStack(spacing: 0) {
                header

                FoodSearchBar(rootState: state, state: foodSearchState)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)

                if foodSearchState.showingFoodSearch {
                    foodSearchView
                } else {
                    mealView
                }
            }
        }

        private var foodSearchView: some View {
            FoodSearchView(
                state: foodSearchState,
                offersBolus: offersBolus,
                onContinue: { food, image, date in handleFoodContinue(food, image, date: date, to: .bolus) },
                onSave: { food, image, date in handleFoodContinue(food, image, date: date, to: .save) },
                onHypoTreatment: hypoHandler,
                onPersist: saveOrUpdatePreset,
                onDelete: deletePreset
            )
        }

        @ViewBuilder private var foodItemEditorSheet: some View {
            FoodItemEditorSheet(
                existingItem: foodSearchState.newFoodEntryToEdit,
                title: NSLocalizedString("Add Food Manually", comment: ""),
                allExistingTags: Set(foodSearchState.savedFoods?.foodItems.flatMap { $0.tags ?? [] } ?? []),
                showTagsAndFavorite: true,
                onSave: { foodItem in
                    saveOrUpdatePreset(foodItem)
                    foodSearchState.showNewSavedFoodEntry = false
                    foodSearchState.newFoodEntryToEdit = nil
                },
                onCancel: {
                    foodSearchState.showNewSavedFoodEntry = false
                    foodSearchState.newFoodEntryToEdit = nil
                }
            )
        }

        /// "Skip Bolus screen after carbs" leaves only the saving. As in the original not while a meal is changed, or
        /// when it was opened from the bolus screen.
        private var offersBolus: Bool { !state.skipBolus || override || editMode }

        private var hypoHandler: ((FoodItemDetailed, UIImage?, Date?) -> Void)? {
            guard state.id != nil,
                  state.id != "None",
                  state.carbsRequired != nil else { return nil }

            return { food, _, date in
                button.toggle()
                guard button else { return }

                state.hypoTreatment = true
                state.addAIFood(override, fetch: editMode, food: food, date: date, to: .save)
            }
        }

        private var theme: AppTheme { AppTheme(palette, colorScheme) }

        private var header: some View {
            GlassHeader(title: foodSearchState.showSavedFoods ? "Saved Foods" : "Meal") {
                if foodSearchState.showSavedFoods {
                    GlassPill(title: "New", tint: theme.high) { foodSearchState.showNewSavedFoodEntry = true }
                } else {
                    GlassPill(title: "Cancel", action: handleDismissAction)
                    if foodSearchState.showingFoodSearch {
                        GlassRound(systemImage: "chevron.left") { foodSearchState.showingFoodSearch = false }
                            .accessibilityLabel(Text("Back"))
                    }
                }
            } trailing: {
                if foodSearchState.showSavedFoods {
                    GlassPill(title: "Done", action: handleDismissAction)
                } else {
                    GlassRound(systemImage: "gearshape") {
                        UIApplication.shared.endEditing()
                        foodSearchState.showingSettings = true
                    }
                    .accessibilityLabel(Text("Settings"))
                }
            }
        }

        @ViewBuilder private func cancelDialogActions() -> some View {
            Button("Discard", role: .destructive) {
                state.hideModal()
                if editMode { state.apsManager.determineBasalSync() }
            }
            Button("Cancel", role: .cancel) {}
        }

        // MARK: - Main Meal Section

        private var mealView: some View {
            ScrollView {
                VStack(spacing: 10) {
                    if let carbsReq = state.carbsRequired, state.carbs < carbsReq {
                        requiredCard(carbsReq)
                    }

                    carbsCard

                    if state.useFPUconversion {
                        HStack(spacing: 10) {
                            smallCard("Fat", $state.fat, .fat, theme.high, theme.fatText)
                            smallCard("Protein", $state.protein, .protein, pink, theme.proteinText)
                        }
                    }

                    if !isTyping {
                        detailsCard

                        if !empty, !saved {
                            Button(action: saveAsPreset) {
                                Text("Save as a dish")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(theme.fatText)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .glassCard(20)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { mealButtons }
            .sheet(isPresented: $showMicronutrients) {
                OtherNutritionSheet(
                    fiber: $state.fiber,
                    note: $state.note,
                    micronutrients: $state.micronutrient,
                    formatter: Self.formatter
                )
            }
        }

        private var pink: Color { Color(red: 1, green: 0.51, blue: 0.65) }

        private var gram: String {
            NSLocalizedString(" g", comment: "gram of carbs").trimmingCharacters(in: .whitespaces)
        }

        private func requiredCard(_ carbs: Decimal) -> some View {
            HStack {
                Text("Carbs required").font(.system(size: 16.5, weight: .bold))
                Spacer()
                Text(verbatim: format(carbs) + " " + gram).font(.system(size: 19, weight: .bold))
            }
            .foregroundStyle(theme.lowText)
            .padding(.horizontal, 18)
            .frame(minHeight: 50)
            .glassCard(20, tint: theme.low, strength: 0.28)
        }

        private var carbsCard: some View {
            VStack(spacing: 0) {
                HStack {
                    Text("Carbs").font(.system(size: 17, weight: .semibold)).foregroundStyle(theme.carbsText)
                    Spacer()
                    if state.carbs > state.maxCarbs {
                        // More than this is never stored
                        Text(verbatim: "max " + format(state.maxCarbs) + " " + gram)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(theme.lowText)
                    } else if fpuCarbs > 0 {
                        Text(verbatim: FPUPreview.text(fpuCarbs))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(theme.fatText)
                    }
                }
                GlassNumberField(
                    value: $state.carbs,
                    formatter: Self.formatter,
                    unit: gram,
                    size: 58,
                    unitColor: theme.carbsText,
                    autofocus: meal && !editMode,
                    onBegin: { field = .carbs }
                )
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 8)
            .glassCard(24, tint: Color(red: 1, green: 0.8, blue: 0.24), strength: theme.dark ? 0.45 : 0.5)
            .overlay { focusRing(.carbs, 24, theme.carbs) }
        }

        private func smallCard(
            _ title: LocalizedStringKey,
            _ value: Binding<Decimal>,
            _ kind: Field,
            _ tint: Color,
            _ textColor: Color
        ) -> some View {
            VStack(spacing: 0) {
                Text(title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(textColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                GlassNumberField(
                    value: value,
                    formatter: Self.formatter,
                    unit: gram,
                    size: 38,
                    onBegin: { field = kind }
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 6)
            .glassCard(22, tint: tint, strength: 0.28)
            .overlay { focusRing(kind, 22, textColor) }
        }

        @ViewBuilder private func focusRing(_ kind: Field, _ radius: CGFloat, _ color: Color) -> some View {
            if isTyping, field == kind {
                RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(color, lineWidth: 2)
            }
        }

        private var fpuCarbs: Decimal {
            FPUPreview.carbs(fat: state.fat, protein: state.protein, settings: state.settingsManager.settings)
        }

        private var detailsCard: some View {
            VStack(spacing: 0) {
                timeRow.frame(minHeight: 48)
                if state.mealViewMicronutrients {
                    Rectangle().fill(theme.line).frame(height: 0.6)
                    otherNutritionButton.frame(minHeight: 48)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 3)
            .glassCard(22)
        }

        private var otherNutritionButton: some View {
            Button {
                showMicronutrients = true
            } label: {
                HStack {
                    Text("Note, fiber, vitamins")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(theme.label)
                    Spacer()
                    Text(otherNutritionSummary)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.secondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }

        private var otherNutritionSummary: String {
            let hasFiber = state.fiber > 0
            let microCount = state.micronutrient.count

            switch (hasFiber, microCount > 0) {
            case (false, false):
                return state.note

            case (true, false):
                return NSLocalizedString("Fiber", comment: "")

            case (false, true):
                return String(format: NSLocalizedString("%d micros", comment: "Micros count"), microCount)

            case (true, true):
                return String(format: NSLocalizedString("Fiber • %d", comment: "Fiber and micros count"), microCount)
            }
        }

        private var timeRow: some View {
            HStack(spacing: 10) {
                Text("Meal time").font(.system(size: 16, weight: .medium)).foregroundStyle(theme.label)
                Spacer()
                if !pushed {
                    Button { pushed = true } label: {
                        Text("Now")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(theme.insulinText)
                            .frame(minWidth: 60, minHeight: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    minutesButton(-15)
                    DatePicker("Time", selection: $state.date, displayedComponents: [.hourAndMinute])
                        .labelsHidden()
                    minutesButton(15)
                }
            }
        }

        private func minutesButton(_ minutes: Int) -> some View {
            Button {
                state.date = state.date.addingTimeInterval(TimeInterval(minutes * 60))
            } label: {
                Text(verbatim: minutes < 0 ? "−15" : "+15")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.insulinText)
                    .frame(width: 44, height: 34)
                    .glassCapsule()
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }

        // MARK: - Buttons

        private var green: Color { Color(red: 0.18, green: 0.62, blue: 0.33) }

        private var offersHypoTreatment: Bool {
            guard let profile = state.id, profile != "None" else { return false }
            return state.carbs > 0 && state.carbsRequired != nil
        }

        /// Only the first press counts
        private func finish(hypo: Bool = false, to destination: StateModel.Destination) {
            guard !isFinished, !empty else { return }
            isFinished = true
            UIApplication.shared.endEditing()
            state.hypoTreatment = hypo
            state.add(override, fetch: editMode, to: destination)
        }

        private var mealButtons: some View {
            VStack(spacing: 12) {
                if isTyping {
                    HStack(spacing: 10) {
                        GlassRound(systemImage: "trash", size: 54) {
                            switch field {
                            case .carbs: state.carbs = 0
                            case .fat: state.fat = 0
                            case .protein: state.protein = 0
                            }
                        }
                        .accessibilityLabel(Text("Delete"))
                        GlassAction(
                            title: NSLocalizedString("Save the food", comment: ""),
                            color: green,
                            enabled: !empty && !isFinished
                        ) { finish(to: .save) }
                        GlassRound(systemImage: "keyboard.chevron.compact.down", size: 54, color: theme.insulinText) {
                            UIApplication.shared.endEditing()
                        }
                        .accessibilityLabel(Text("Hide"))
                    }
                } else {
                    if offersHypoTreatment {
                        GlassAction(
                            title: NSLocalizedString("Fast carbs", comment: "Hypo treatment"),
                            subtitle: NSLocalizedString("treats a low, without a bolus", comment: "Hypo treatment"),
                            color: Color(red: 0.88, green: 0.24, blue: 0.2),
                            enabled: !isFinished
                        ) { finish(hypo: true, to: .save) }
                    }
                    GlassAction(
                        title: NSLocalizedString("Save the food", comment: ""),
                        subtitle: NSLocalizedString("the algorithm does the rest", comment: "Below: Save the food"),
                        color: green,
                        enabled: !empty && !isFinished
                    ) { finish(to: .save) }
                    if state.carbs > 0, offersBolus {
                        GlassAction(
                            title: NSLocalizedString("To the bolus", comment: "Button") + "  ›",
                            color: theme.insulin,
                            textColor: theme.insulinText,
                            look: .soft,
                            enabled: !isFinished
                        ) { finish(to: .bolus) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }

        private struct OtherNutritionSheet: View {
            @Binding var fiber: Decimal
            @Binding var note: String
            @Binding var micronutrients: [MicronutrientValue]

            let formatter: NumberFormatter

            @State private var selected = MicroNutrient.allCases.first!
            @State private var amount: Decimal = 0

            @Environment(\.dismiss) private var dismiss
            @Environment(\.colorScheme) private var colorScheme
            @Environment(\.appPalette) private var palette

            private var theme: AppTheme { AppTheme(palette, colorScheme) }

            private var sortedNutrients: [MicroNutrient] {
                MicroNutrient.allCases.sorted { $0.displayName < $1.displayName }
            }

            var body: some View {
                VStack(spacing: 0) {
                    GlassHeader(title: "Other") {
                        EmptyView()
                    } trailing: {
                        GlassPill(title: "Done", tint: Color(red: 0.18, green: 0.62, blue: 0.33)) { dismiss() }
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            title("Note")
                            TextField("Meal", text: $note)
                                .font(.system(size: 16.5, weight: .medium))
                                .foregroundStyle(theme.label)
                                .padding(.horizontal, 18)
                                .frame(minHeight: 54)
                                .glassCard(22)

                            VStack(spacing: 0) {
                                Text("Fiber")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(theme.inRangeText)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                GlassNumberField(
                                    value: $fiber,
                                    formatter: formatter,
                                    unit: NSLocalizedString("g", comment: ""),
                                    size: 48
                                )
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .glassCard(22, tint: Color(red: 0.55, green: 0.8, blue: 0.3), strength: 0.3)

                            if !micronutrients.isEmpty {
                                title("Micronutrients")
                                list
                            }

                            title("Add")
                            adding
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
                .background { GlassPage(kind: .food) }
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            }

            private func title(_ text: LocalizedStringKey) -> some View {
                Text(text)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(theme.secondary)
                    .padding(.leading, 16)
                    .padding(.top, 6)
            }

            private var list: some View {
                let values = micronutrients.sorted { $0.name < $1.name }
                return VStack(spacing: 0) {
                    ForEach(values) { value in
                        HStack(spacing: 10) {
                            Circle().fill(value.substance.badgeColor).frame(width: 13, height: 13)
                            Text(NSLocalizedString(value.name, comment: ""))
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(theme.label)
                            Spacer()
                            Text(value.formattedAmount)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(theme.label)
                            Button {
                                micronutrients.removeAll { $0.substance == value.substance }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(theme.low)
                                    .frame(width: 36, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Delete"))
                        }
                        if value.id != values.last?.id {
                            Rectangle().fill(theme.line).frame(height: 0.6).padding(.leading, 23)
                        }
                    }
                }
                .padding(.leading, 18)
                .padding(.trailing, 8)
                .padding(.vertical, 4)
                .glassCard(22)
            }

            private var adding: some View {
                VStack(spacing: 10) {
                    HStack {
                        Picker("Nutrient", selection: $selected) {
                            ForEach(sortedNutrients, id: \.self) { nutrient in
                                Text(NSLocalizedString(nutrient.displayName, comment: "")).tag(nutrient)
                            }
                        }
                        .labelsHidden()
                        .tint(theme.insulinText)
                        Spacer()
                        DecimalTextField("0", value: $amount, formatter: formatter, liveEditing: true, clearsToZero: true)
                            .frame(maxWidth: 90)
                        Text(selected.unit).foregroundStyle(theme.secondary)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 56)
                    .glassCard(22)

                    GlassAction(
                        title: NSLocalizedString("Add Micronutrient", comment: ""),
                        color: theme.insulin,
                        textColor: theme.insulinText,
                        look: .soft,
                        enabled: amount > 0
                    ) { addOrUpdate() }
                }
            }

            private func addOrUpdate() {
                var dict = Dictionary(uniqueKeysWithValues: micronutrients.map { ($0.substance, $0) })
                dict[selected] = MicronutrientValue(substance: selected, amount: amount, amountPer100: 0)
                micronutrients = dict.values
                    .filter { $0.amount > 0 || $0.amountPer100 > 0 }
                    .sorted { $0.name < $1.name }
                amount = 0
            }
        }

        @ViewBuilder private func proteinAndFat() -> some View {
            HStack {
                Text("Fat").foregroundColor(.blue)
                Spacer()
                DecimalTextField(
                    "0",
                    value: $state.fat,
                    formatter: Self.formatter,
                    autofocus: false,
                    liveEditing: true
                )
                Text("grams").foregroundColor(.secondary)
            }
            HStack {
                Text("Protein").foregroundColor(.green)
                Spacer()
                DecimalTextField(
                    "0",
                    value: $state.protein,
                    formatter: Self.formatter,
                    autofocus: false,
                    liveEditing: true
                )
                Text("grams").foregroundColor(.secondary)
            }
        }

        private var otherSummary: some View {
            let hasFiber = state.fiber > 0
            let microCount = state.micronutrient.count

            return Text(summaryText(hasFiber: hasFiber, microCount: microCount))
        }

        private func summaryText(
            hasFiber: Bool,
            microCount: Int
        ) -> String {
            switch (hasFiber, microCount > 0) {
            case (false, false):
                return state.note

            case (true, false):
                return "Fiber"

            case (false, true):
                return "\(microCount) micros"

            case (true, true):
                return "Fiber • \(microCount)"
            }
        }

        @ViewBuilder private func macroRow(
            title: LocalizedStringKey,
            value: Binding<Decimal>,
            color: Color,
            bold: Bool = false
        ) -> some View {
            HStack {
                Text(title)
                    .foregroundStyle(color)
                    .fontWeight(bold ? .semibold : .regular)

                Spacer()

                DecimalTextField(
                    "0",
                    value: value,
                    formatter: Self.formatter,
                    autofocus: false,
                    liveEditing: true
                )

                Text("grams")
                    .foregroundStyle(.secondary)
            }
        }

        // MARK: - Helper Functions

        private var meal: Bool {
            mode == .meal
        }

        private var hasUnsavedFoodSearchResults: Bool {
            foodSearchState.showingFoodSearch && foodSearchState.searchResultsState.nonDeletedItems.isNotEmpty
        }

        // Opens an edit-and-save View
        private func saveAsPreset() {
            foodSearchState.newFoodEntryToEdit = FoodItemDetailed(
                name: "New",
                nutrition: .perServing(
                    values: [
                        .carbs: state.carbs,
                        .protein: state.protein,
                        .fat: state.fat,
                        .fiber: state.fiber
                    ],
                    servingsMultiplier: 1.0
                ),
                micronutrient: state.micronutrient,
                source: .manual
            )

            foodSearchState.showNewSavedFoodEntry = true
            saved.toggle()
        }

        private func handleFoodContinue(
            _ food: FoodItemDetailed,
            _: UIImage?,
            date: Date?,
            to destination: StateModel.Destination
        ) {
            button.toggle()
            guard button else { return }

            state.hypoTreatment = false
            state.addAIFood(override, fetch: editMode, food: food, date: date, to: destination)
        }

        private func handleOnAppear() {
            syncDismissState()

            state.loadEntries(editMode)
            addMissingFoodIDs()
            updateSavedFoods()

            guard !meal else { return }

            switch mode {
            case .image:
                showFoodSearch(.camera)
            case .barcode:
                showFoodSearch(.barcodeScanner)
            case .presets:
                foodSearchState.showingFoodSearch = true
                foodSearchState.showSavedFoods = true
            case .voice:
                showFoodSearch(.voiceInput)
            default:
                break
            }
        }

        private func syncDismissState() {
            mainState.shouldPreventModalDismiss = shouldPreventDismiss
        }

        private func showFoodSearch(_ route: FoodSearchRoute) {
            foodSearchState.foodSearchRoute = route
            foodSearchState.showingFoodSearch = true
        }

        // Transform Presets to FoodItemDetailed
        private func transformPresetsToFoodItems(_ presets: FetchedResults<Presets>) -> [FoodItemDetailed] {
            presets.compactMap { preset -> FoodItemDetailed? in
                FoodItemDetailed.fromPreset(preset: preset)
            }
        }

        private func addMissingFoodIDs() {
            let noId = carbPresets.filter { $0.foodID == nil }
            if noId.isNotEmpty {
                for preset in noId {
                    preset.foodID = UUID()
                }
                do {
                    try moc.save()
                } catch {
                    print("Couldn't save presets after adding IDs: \(error.localizedDescription)")
                }
            }
        }

        // Update savedFoods when presets change
        private func updateSavedFoods() {
            let foodItems = transformPresetsToFoodItems(carbPresets)
            foodSearchState.savedFoods = FoodItemGroup(
                foodItems: foodItems,
                briefDescription: nil,
                overallDescription: nil,
                diabetesConsiderations: nil,
                source: .database,
                barcode: nil,
                textQuery: nil
            )
        }

        // MARK: - Food Search Section

        private func saveOrUpdatePreset(_ food: FoodItemDetailed) {
            guard food.name.isNotEmpty else { return }

            let existingPreset = carbPresets.first(where: { preset in
                preset.foodID == food.id
            })

            let preset = existingPreset ?? Presets(context: moc)

            food.updatePreset(preset: preset)

            do {
                try moc.save()
                updateSavedFoods()
            } catch {
                print("Couldn't save " + (preset.dish ?? "new preset."))
            }
        }

        private func deletePreset(_ food: FoodItemDetailed) {
            // Find preset by food ID
            if let presetToDelete = carbPresets.first(where: { preset in
                preset.foodID == food.id
            }) {
                moc.delete(presetToDelete)
                do {
                    try moc.save()
                } catch {
                    debug(.apsManager, "Couldn't delete meal preset for food: \(food.name).")
                }
            }
        }

        private var empty: Bool {
            state.carbs <= 0 &&
                state.fat <= 0 &&
                state.protein <= 0 &&
                state.fiber <= 0 &&
                state.micronutrient.allSatisfy { $0.amount <= 0 }
        }

        private var presetView: some View {
            Form {
                Section {} header: { back }

                if !empty {
                    Section {
                        Button {
                            addfromCarbsView()
                        }
                        label: {
                            HStack {
                                Text("Save as Preset")
                                Spacer()
                                Text(
                                    "[Carbs: \(format(state.carbs)), Fat: \(format(state.fat)), Protein: \(format(state.protein))]"
                                )
                            }
                        }.frame(maxWidth: .infinity, alignment: .center)
                            .listRowBackground(Color(.systemBlue)).tint(.white)
                    }
                    header: { Text("Save") }
                }

                let filtered = carbPresets.filter { !($0.dish ?? "").isEmpty && ($0.dish ?? "Empty") != "Empty" }
                    .removeDublicates()
                if filtered.count > 4 {
                    Section {
                        TextField("Search", text: $string)
                    } header: { Text("Search") }
                }
                let data = string.isEmpty ? filtered : carbPresets
                    .filter { ($0.dish ?? "").localizedCaseInsensitiveContains(string) }

                Section {
                    ForEach(data, id: \.self) { preset in
                        presetsList(for: preset)
                    }.onDelete(perform: delete)
                } header: {
                    HStack {
                        Text("Saved Food")
                        Button {
                            state.presetToEdit = Presets(context: moc)
                            newPreset = (NSLocalizedString("New", comment: ""), 0, 0, 0, 0, [])
                            state.edit = true
                        } label: { Image(systemName: "plus").font(.system(size: 22)) }
                            .buttonStyle(.borderless).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            .sheet(isPresented: $state.edit, content: { editView })
            .environment(\.colorScheme, colorScheme)
        }

        private var back: some View {
            Button { reset() }
            label: { Image(systemName: "chevron.backward").font(.system(size: 22)).padding(5) }
                .foregroundStyle(.primary)
                .buttonBorderShape(.circle)
                .buttonStyle(.borderedProminent)
                .tint(colorScheme == .light ? Color.white.opacity(0.5) : Color(.systemGray5))
                .offset(x: -10)
        }

        @ViewBuilder private func presetsList(for preset: Presets) -> some View {
            let dish = preset.dish ?? ""

            if !preset.hasChanges {
                HStack {
                    VStack(alignment: .leading) {
                        Text(dish)
                        HStack {
                            Text("Carbs")
                            Text("\(preset.carbs ?? 0)")
                            Spacer()
                            Text("Fat")
                            Text("\(preset.fat ?? 0)")
                            Spacer()
                            Text("Protein")
                            Text("\(preset.protein ?? 0)")
                        }.foregroundStyle(.secondary).font(.caption).padding(.top, 2)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        state.selection = preset
                        state.addU(state.selection)
                        reset()
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            state.edit = true
                            state.presetToEdit = preset
                            update()
                        } label: {
                            Label("Edit", systemImage: "pencil.line")
                        }
                    }
                }
            }
        }

        private func delete(at offsets: IndexSet) {
            for index in offsets {
                let preset = carbPresets[index]
                moc.delete(preset)
            }
            do {
                try moc.save()
            } catch {
                debug(.apsManager, "Couldn't delete meal preset at \(offsets).")
            }
        }

        private func save() {
            if let preset = state.presetToEdit {
                preset.dish = newPreset.dish
                preset.carbs = newPreset.carbs as NSDecimalNumber
                preset.fat = newPreset.fat as NSDecimalNumber
                preset.protein = newPreset.protein as NSDecimalNumber
                preset.fiber = newPreset.fiber as NSDecimalNumber

                try? preset.replaceMicronutrients(
                    with: newPreset.micronutrient.map {
                        (
                            name: $0.substance.coreDataName,
                            type: $0.substance.coreDataType,
                            unit: $0.substance.unit,
                            amount: $0.amount,
                            per100: false
                        )
                    },
                    context: moc
                )

            } else if !disabled {
                let preset = Presets(context: moc)
                preset.foodID = UUID()
                preset.carbs = newPreset.carbs as NSDecimalNumber
                preset.fat = newPreset.fat as NSDecimalNumber
                preset.protein = newPreset.protein as NSDecimalNumber
                preset.fiber = newPreset.fiber as NSDecimalNumber
                preset.dish = newPreset.dish
                preset.per100 = false

                try? preset.replaceMicronutrients(
                    with: newPreset.micronutrient.map {
                        (
                            name: $0.substance.coreDataName,
                            type: $0.substance.coreDataType,
                            unit: $0.substance.unit,
                            amount: $0.amount,
                            per100: false
                        )
                    },
                    context: moc
                )
            }

            if moc.hasChanges {
                do {
                    try moc.save()
                } catch {
                    debug(.apsManager, "Failed to save \(moc.updatedObjects)")
                }
            }

            state.edit = false
            isPromptPresented.toggle()
        }

        private func update() {
            newPreset.dish = state.presetToEdit?.dish ?? ""
            newPreset.carbs = (state.presetToEdit?.carbs ?? 0) as Decimal
            newPreset.fat = (state.presetToEdit?.fat ?? 0) as Decimal
            newPreset.protein = (state.presetToEdit?.protein ?? 0) as Decimal
            newPreset.fiber = (state.presetToEdit?.fiber ?? 0) as Decimal
            newPreset.micronutrient = state.presetToEdit?.micronutrientValuesTyped() ?? []
        }

        private func addfromCarbsView() {
            newPreset = (
                state.note,
                state.carbs.rounded(to: 1),
                state.fat.rounded(to: 1),
                state.protein.rounded(to: 1),
                state.fiber.rounded(to: 1),
                state.micronutrient
            )

            state.edit = true
        }

        private func reset() {
            presentPresets = false
            string = ""
        }

        private var disabled: Bool {
            let isDefaultName = newPreset.dish == NSLocalizedString("New", comment: "")
            let hasNoMacros = newPreset.carbs + newPreset.fat + newPreset.protein <= 0
            let hasNoMicros = newPreset.micronutrient.isEmpty

            return newPreset.dish.isEmpty || (isDefaultName && hasNoMacros && hasNoMicros)
        }

        /// Determines if the view should prevent interactive dismissal (swipe down)
        private var shouldPreventDismiss: Bool {
            // Prevent dismiss if showing saved foods OR if there are unsaved changes
            if foodSearchState.showSavedFoods {
                return true // Block swipe when saved foods are shown
            } else if hasUnsavedFoodSearchResults {
                return true // Block swipe when there are unsaved food search results
            } else {
                return false // Allow swipe in other cases
            }
        }

        /// Handles the dismiss action from the Cancel/Done button
        private func handleDismissAction() {
            // If showing saved foods, just close them
            if foodSearchState.showSavedFoods {
                withAnimation(.easeInOut(duration: 0.3)) {
                    foodSearchState.showSavedFoods = false
                }
                return
            }

            // If there are unsaved food search results, show confirmation
            if hasUnsavedFoodSearchResults {
                showCancelConfirmation = true
                return
            }

            // Otherwise, just dismiss
            state.hideModal()
            if editMode { state.apsManager.determineBasalSync() }
        }

        private var editView: some View {
            Form {
                Section {
                    HStack {
                        TextField("", text: $newPreset.dish)
                    }
                    HStack {
                        Text("Carbs").foregroundStyle(.secondary)
                        Spacer()
                        DecimalTextField("0", value: $newPreset.carbs, formatter: Self.formatter, liveEditing: true)
                    }
                    HStack {
                        Text("Fat").foregroundStyle(.secondary)
                        Spacer()
                        DecimalTextField("0", value: $newPreset.fat, formatter: Self.formatter, liveEditing: true)
                    }
                    HStack {
                        Text("Protein").foregroundStyle(.secondary)
                        Spacer()
                        DecimalTextField("0", value: $newPreset.protein, formatter: Self.formatter, liveEditing: true)
                    }
                } header: { Text("Saved Food") }

                Section {
                    Button { save() }
                    label: { Text("Save") }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .listRowBackground(!disabled ? Color(.systemBlue) : Color(.systemGray4))
                        .tint(.white)
                        .disabled(disabled)
                }
            }.environment(\.colorScheme, colorScheme)
        }
    }

    private struct MicronutrientEntrySheet: View {
        @Binding var values: [MicronutrientValue]

        let formatter: NumberFormatter

        @Environment(\.dismiss) private var dismiss

        @State private var selected = MicroNutrient.allCases.first!
        @State private var amount: Decimal = 0

        private var sortedNutrients: [MicroNutrient] {
            MicroNutrient.allCases.sorted { $0.displayName < $1.displayName }
        }

        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        Picker("Nutrient", selection: $selected) {
                            ForEach(sortedNutrients, id: \.self) { nutrient in
                                Text(nutrient.displayName)
                                    .tag(nutrient)
                            }
                        }

                        HStack {
                            Text("Amount")
                            Spacer()

                            DecimalTextField(
                                "0",
                                value: $amount,
                                formatter: formatter,
                                autofocus: false,
                                liveEditing: true
                            )

                            Text(selected.unit)
                                .foregroundStyle(.secondary)
                        }

                        Button {
                            addOrUpdate()
                        } label: {
                            Text("Add Micronutrient")
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                        .disabled(amount <= 0)
                    }

                    if !values.isEmpty {
                        Section("Added") {
                            ForEach(values.sorted { $0.name < $1.name }) { value in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(value.name)
                                        Text(value.substance.coreDataType.capitalized)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    Text(value.formattedAmount)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .onDelete(perform: delete)
                        }
                    }
                }
                .navigationTitle("Micronutrients")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") {
                            dismiss()
                        }
                    }
                }
            }
        }

        private func addOrUpdate() {
            var dict = Dictionary(
                uniqueKeysWithValues: values.map { ($0.substance, $0) }
            )

            dict[selected] = MicronutrientValue(
                substance: selected,
                amount: amount,
                amountPer100: 0
            )

            values = dict.values
                .filter { $0.amount > 0 || $0.amountPer100 > 0 }
                .sorted { $0.name < $1.name }

            amount = 0
        }

        private func delete(at offsets: IndexSet) {
            let sortedValues = values.sorted { $0.name < $1.name }
            let substancesToDelete = offsets.map { sortedValues[$0].substance }

            values.removeAll { substancesToDelete.contains($0.substance) }
        }
    }
}
