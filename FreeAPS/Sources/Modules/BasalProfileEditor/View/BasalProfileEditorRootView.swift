import SwiftUI
import Swinject

extension BasalProfileEditor {
    struct RootView: BaseView {
        let resolver: Resolver
        @StateObject var state: StateModel
        @Environment(\.dismiss) var dismiss

        @FetchRequest(
            entity: InsulinConcentration.entity(), sortDescriptors: [NSSortDescriptor(key: "date", ascending: true)]
        ) var concentration: FetchedResults<InsulinConcentration>

        let saveNewConcentration: Bool
        let coredataContext = CoreDataStack.shared.persistentContainer.viewContext

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        private var theme: AppTheme { AppTheme(palette, colorScheme) }

        private var rateFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            return formatter
        }

        /// Two digits, so that the rates stand below each other
        private var scheduleFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.minimumFractionDigits = 2
            formatter.maximumFractionDigits = 3
            return formatter
        }

        @State var set: Decimal = 1
        @State var saving = false
        @State var showAlert = false
        @State var clean = false

        init(
            resolver: Resolver,
            saveNewConcentration: Bool
        ) {
            self.resolver = resolver
            self.saveNewConcentration = saveNewConcentration
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        var body: some View {
            Group {
                if !saveNewConcentration {
                    basalProfileView
                } else {
                    GlassForm { concentrationView }
                        .onAppear { state.validate() }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .onAppear {
                set = Decimal(concentration.last?.concentration ?? 1)
            }
            .navigationTitle(saveNewConcentration ? "Insulin Concentration" : "Basal Profile")
            .navigationBarTitleDisplayMode(.inline)
        }

        private var basalProfileView: some View {
            GlassSchedule(
                color: theme.insulin,
                textColor: theme.insulinText,
                page: .bolus,
                times: state.timeValues,
                values: state.rateValues,
                unit: NSLocalizedString("U/hr", comment: ""),
                text: text,
                totalUnit: NSLocalizedString(" U", comment: "Insulin unit").trimmingCharacters(in: .whitespaces),
                saveTitle: NSLocalizedString("Save on Pump", comment: ""),
                isSaving: state.syncInProgress,
                isSaved: state.saved,
                prepare: state.validate,
                load: { state.items.map { ScheduleEntry(id: $0.id, time: $0.timeIndex, value: $0.rateIndex) } },
                store: { entries in
                    state.items = entries.map { Item(rateIndex: $0.value, timeIndex: $0.time) }
                    state.calcTotal()
                },
                save: state.save
            ) { EmptyView() }
        }

        private func text(_ value: Decimal) -> String { scheduleFormatter.string(from: value as NSNumber) ?? "0" }

        private var concentrationView: some View {
            Group {
                Section {
                    Text("U " + (rateFormatter.string(from: set * 100 as NSNumber) ?? ""))
                } header: { Text("Insulin Concentration") }

                Section {
                    GlassPicker("Insulin", selection: $set) {
                        Text("U100").tag(Decimal(1))
                        Text("U200").tag(Decimal(2))
                        if state.allowDilution {
                            Text("U50").tag(Decimal(0.5))
                            Text("U10").tag(Decimal(0.1))
                        }
                    }._onBindingChange($set) { _ in
                        clean = true
                    }
                } header: { Text("Change Insulin") }

                footer: {
                    let diluted = NSLocalizedString("Insulin diluted to", comment: "") + " \(set) * " +
                        NSLocalizedString("standard concentration:", comment: "") + " \(set * 100) " +
                        NSLocalizedString("units per ml", comment: "")
                    let standard = NSLocalizedString("Standard concentration (U 100)", comment: "")
                    let concentrated = NSLocalizedString("Insulin concentration increased to", comment: "") + " \(set) * " +
                        NSLocalizedString("standard concentration:", comment: "") + " \(set * 100) " +
                        NSLocalizedString("units per ml", comment: "")
                    Text(set < 1 ? diluted : set == 1 ? standard : concentrated)
                }

                Section {
                    HStack {
                        if state.syncInProgress {
                            ProgressView().padding(.trailing, 10)
                        }
                        Button {
                            showAlert.toggle()
                        }
                        label: {
                            Text(state.syncInProgress ? "Saving..." : "Save on Pump")
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                        .disabled(
                            state.syncInProgress || state.items
                                .isEmpty || set <= 0
                        )
                    }
                } footer: {
                    Text(
                        state.syncInProgress ? "" :
                            (saving && !state.saved) ? "Couldn't save to pump. Try again when pump isn't busy bolusing." :
                            (saving && state.saved && !clean) ? "Saved" : ""
                    )
                    .textCase(nil)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .foregroundStyle((saving && !state.saved) ? .red : .secondary) }
            }
            .alert(
                Text("Are you sure?"),
                isPresented: $showAlert
            ) {
                Button("No", role: .cancel) {}
                Button("Yes", role: .destructive) {
                    clean = false
                    saving = true
                    save()
                }
            } message: {
                Text("\n" + NSLocalizedString(
                    "Please verify that you have selected the correct insulin concentration before saving your settings.\n\nThe insulin vial or pen should indicate the concentration in units per milliliter (e.g., U100 indicates 100 units per milliliter, which is the standard concentration).\n\nAccurate selection is critical for proper dosing.",
                    comment: "Insulin alert message"
                ))
            }
        }

        private func save() {
            coredataContext.perform { [self] in
                let newConfiguration = InsulinConcentration(context: self.coredataContext)
                newConfiguration.concentration = Double(set)
                newConfiguration.incrementSetting = Double(state.settingsManager.preferences.bolusIncrement)
                newConfiguration.date = Date.now
                do { try self.coredataContext.save()
                } catch {
                    debug(.apsManager, "Insulin Concentration setting couldn't be saved to CoreData. Error: " + "\(error)")
                }
                self.state.save()
            }
        }
    }
}
