import CoreData
import SwiftUI

extension OverrideProfilesConfig {
    /// A new profile, or the change of a saved one
    struct EditorView: View {
        @ObservedObject var state: StateModel
        let presetToEdit: OverridePresets?
        @Binding var isShown: Bool

        @State private var isTyping = false
        @State private var showAlert = false
        @State private var alertString = ""
        @State private var isNameShown = false

        @Environment(\.managedObjectContext) var moc
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        @FetchRequest(
            entity: OverridePresets.entity(),
            sortDescriptors: [NSSortDescriptor(key: "name", ascending: true)], predicate: NSPredicate(
                format: "name != %@", "Empty" as String
            )
        ) var fetchedProfiles: FetchedResults<OverridePresets>

        private var theme: AppTheme { AppTheme(palette, colorScheme) }
        private var isEditing: Bool { presetToEdit != nil }
        private var highest: Double { state.extended_overrides ? 400 : 200 }

        private var wholeFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 0
            return formatter
        }

        private var glucoseFormatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = state.units == .mmolL ? 1 : 0
            formatter.roundingMode = .halfUp
            return formatter
        }

        var body: some View {
            VStack(spacing: 0) {
                GlassHeader(title: isEditing ? "Edit profile" : "New profile") {
                    GlassPill(title: "Back") {
                        UIApplication.shared.endEditing()
                        isShown = false
                    }
                } trailing: {
                    if isTyping {
                        GlassPill(title: "Done") { UIApplication.shared.endEditing() }
                    }
                }

                ScrollView {
                    VStack(spacing: 11) {
                        if isEditing { nameCard }
                        insulinCard
                        HStack(spacing: 11) {
                            timeCard
                            targetCard
                        }
                        GlassGroup {
                            GlassToggleRow(title: "Without an end", isOn: $state._indefinite)
                            GlassLine()
                            GlassToggleRow(title: "Change the target", isOn: $state.override_target)
                        }
                        pagesCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.immediately)

                // Below the list, not over it: every row has to be reachable
                if isTyping { GlassKeyboardRow() } else { buttons }
            }
            .background { GlassPage(kind: .profile) }
            .watchKeyboard($isTyping)
            .closesKeyboardOnTap()
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .navigationBarHidden(true)
            .alert(
                "Start Profile",
                isPresented: $showAlert,
                actions: { alertViewBuilder() }, message: { Text(alertString) }
            )
            .sheet(isPresented: $isNameShown) {
                GlassNameSheet(
                    title: "Profile Name",
                    name: $state.profileName,
                    color: theme.profile,
                    page: .profile,
                    isAllowed: { name in !name.isEmpty && !fetchedProfiles.contains { $0.name == name } },
                    save: {
                        state.settleMoreOptions()
                        state.savePreset()
                        isNameShown = false
                        isShown = false
                    },
                    cancel: { isNameShown = false }
                )
            }
        }

        // MARK: - Cards

        private var nameCard: some View {
            HStack(spacing: 10) {
                Text("Name").font(.system(size: 16, weight: .medium)).foregroundStyle(theme.secondary)
                TextField("Name", text: $state.profileName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(theme.label)
                    .multilineTextAlignment(.trailing)
                    .submitLabel(.done)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .glassCard(22)
        }

        private var percentage: Binding<Decimal> {
            Binding(
                get: { Decimal(state.percentage) },
                set: { state.percentage = Double(truncating: $0 as NSDecimalNumber) }
            )
        }

        private var insulinCard: some View {
            VStack(spacing: 2) {
                HStack {
                    Text("Insulin").font(.system(size: 17, weight: .semibold)).foregroundStyle(theme.profileText)
                    Spacer()
                    Text(rangeText).font(.system(size: 14)).foregroundStyle(theme.secondary)
                }
                GlassNumberField(
                    value: percentage,
                    formatter: wholeFormatter,
                    unit: "%",
                    size: 62,
                    color: state.percentage >= 130 ? theme.lowText : theme.label,
                    unitColor: state.percentage >= 130 ? theme.lowText : theme.profileText
                )
                Text(
                    NSLocalizedString("changes", comment: "The profile changes ISF, CR and basal") + " " +
                        Parts.names(
                            isf: state.isfAndCr || state.isf,
                            cr: state.isfAndCr || state.cr,
                            basal: state.isfAndCr || state.basal
                        )
                )
                .font(.system(size: 13.5))
                .foregroundStyle(theme.secondary)
            }
            .padding(15)
            .glassCard(26, tint: theme.profile, strength: 0.34)
        }

        private var rangeText: String {
            String(
                format: NSLocalizedString("from %1$d to %2$d", comment: "The lowest and the highest percentage"),
                10,
                Int(highest)
            )
        }

        private var timeCard: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text("Time").font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.label)
                if state._indefinite {
                    Button { state._indefinite = false } label: {
                        Text("no end")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(theme.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    GlassNumberField(
                        value: $state.duration,
                        formatter: wholeFormatter,
                        unit: NSLocalizedString("min", comment: "Short form for minutes"),
                        size: 38
                    )
                    .frame(minHeight: 44)
                    .padding(.trailing, 22)
                }
            }
            .padding(14)
            .glassCard(24)
        }

        private var targetCard: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text("Target").font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.inRangeText)
                if state.override_target {
                    GlassNumberField(
                        value: $state.target,
                        formatter: glucoseFormatter,
                        unit: state.units.rawValue,
                        size: 38
                    )
                    .frame(minHeight: 44)
                    .padding(.trailing, 32)
                } else {
                    Button { state.override_target = true } label: {
                        Text("stays the same")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(theme.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .glassCard(24, tint: theme.inRange, strength: state.override_target ? 0.28 : 0.1)
        }

        private var pagesCard: some View {
            GlassGroup {
                NavigationLink { SMBPage(state: state) } label: {
                    GlassLinkLabel(title: "SMB", value: smbText, titleColor: theme.profileText, detail: smbDetail)
                }
                GlassLine()
                NavigationLink { PartsPage(state: state) } label: {
                    GlassLinkLabel(title: "What is changed", subtitle: "ISF, CR, basal, Max IOB", value: partsText)
                }
                GlassLine()
                NavigationLink { EndPage(state: state, presetToEdit: presetToEdit) } label: {
                    GlassLinkLabel(title: "When it stops by itself", subtitle: "at a meal or a glucose", value: endText)
                }
                GlassLine()
                NavigationLink { AutoISFPage(state: state) } label: {
                    GlassLinkLabel(title: "Auto ISF", subtitle: "all of its settings", value: autoISFText)
                }
            }
            .buttonStyle(.plain)
        }

        /// SMB and UAM in the colours which they have in the chart
        private var smbDetail: Text {
            var text = AttributedString(NSLocalizedString("switching off, hours, SMB and UAM minutes", comment: ""))
            for (name, color) in [("SMB", theme.profileText), ("UAM", theme.uamText)] {
                if let range = text.range(of: name) {
                    text[range].foregroundColor = color
                    text[range].font = .system(size: 12.5, weight: .bold)
                }
            }
            return Text(text)
        }

        private var smbText: String {
            if state.smbIsOff {
                return state.smbIsAlwaysOff ? NSLocalizedString("SMB schedule", comment: "SMBs are off in chosen hours") :
                    NSLocalizedString("off", comment: "Is switched off")
            }
            return state.smbMinutes != state.defaultSmbMinutes || state.uamMinutes != state.defaultUamMinutes ?
                NSLocalizedString("other minutes", comment: "The SMB minutes are changed") :
                NSLocalizedString("on", comment: "Is switched on")
        }

        private var partsText: String {
            let parts = state.isfAndCr || (state.isf && state.cr && state.basal) ?
                NSLocalizedString("everything", comment: "ISF, CR and basal are changed") :
                Parts.names(isf: state.isf, cr: state.cr, basal: state.basal)
            return state.overrideMaxIOB ? parts + ", Max IOB" : parts
        }

        private var endText: String {
            let ends = [
                state.endWIthNewCarbs ? NSLocalizedString("meal", comment: "The profile ends with a meal") : nil,
                state.glucoseOverrideThresholdActive || state.glucoseOverrideThresholdActiveDown ?
                    NSLocalizedString("glucose", comment: "The profile ends with a glucose") : nil
            ].compactMap { $0 }
            if !ends.isEmpty { return ends.joined(separator: ", ") }
            if let next = fetchedProfiles.first(where: { $0.id == state.consecutivePresetID })?.name,
               state.consecutivePresetID != nil
            {
                return NSLocalizedString("then", comment: "Before the name of the next profile") + " " + next
            }
            return NSLocalizedString("no", comment: "It does not stop by itself")
        }

        private var autoISFText: String {
            guard state.overrideAutoISF else {
                return NSLocalizedString("stays the same", comment: "The profile does not change it")
            }
            return state.autoISFsettings.autoisf ? NSLocalizedString("on", comment: "Is switched on") :
                NSLocalizedString("off", comment: "Is switched off")
        }

        // MARK: - Buttons

        /// The reason why nothing can be started or saved, if there is one
        private var problem: String? {
            if state.percentage < 10 || state.percentage > highest {
                return NSLocalizedString("Insulin", comment: "") + ": " + rangeText + "%"
            }
            if !state._indefinite, state.duration < 1 {
                return NSLocalizedString("Enter the time", comment: "The length of a profile is missing")
            }
            return nil
        }

        private var startTitle: String {
            let percent = "\(Int(state.percentage.rounded()))%"
            if state._indefinite {
                return String(
                    format: NSLocalizedString("Start %@ without an end", comment: "Starts a profile, with its percentage"),
                    percent
                )
            }
            return String(
                format: NSLocalizedString("Start %1$@ for %2$@", comment: "Starts a profile or a target for a time"),
                percent,
                GlassTime.length(state.duration)
            )
        }

        private var buttons: some View {
            VStack(spacing: 9) {
                if let presetToEdit {
                    GlassAction(
                        title: problem ?? NSLocalizedString("Save", comment: ""),
                        color: theme.profile,
                        enabled: problem == nil && !state.profileName.isEmpty
                    ) {
                        state.settleMoreOptions()
                        save(presetToEdit)
                        isShown = false
                    }
                } else {
                    GlassAction(
                        title: problem ?? startTitle,
                        subtitle: NSLocalizedString("asks for a confirmation first", comment: ""),
                        color: theme.profile,
                        enabled: problem == nil && !unChanged()
                    ) { ask() }
                    GlassAction(
                        title: NSLocalizedString("Save as Profile", comment: ""),
                        color: theme.profile,
                        textColor: theme.profileText,
                        look: .soft,
                        enabled: problem == nil && !unChanged()
                    ) { isNameShown = true }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 6)
        }

        private func ask() {
            var text = "\(Int(state.percentage.rounded()))%, "
            text += state.duration > 0 && !state._indefinite ? GlassTime.length(state.duration) + "." :
                NSLocalizedString(" infinite duration.", comment: "")
            if state.override_target, state.target != 0 {
                let target = glucoseFormatter.string(from: state.target as NSNumber) ?? ""
                text += " " + NSLocalizedString("Target", comment: "") + ": " + target + " " + state.units.rawValue + "."
            }
            if state.smbIsOff {
                text += NSLocalizedString(
                    " SMBs are disabled either by schedule or during the entire duration.",
                    comment: ""
                )
            }
            text += "\n\n"
            text += NSLocalizedString(
                "Starting this override will change your Profiles and/or your Target Glucose used for looping during the entire selected duration. Tapping ”Start Profile” will start your new profile or edit your current active profile.",
                comment: ""
            )
            alertString = text
            showAlert = true
        }

        @ViewBuilder private func alertViewBuilder() -> some View {
            Button("Cancel", role: .cancel) { state.isEnabled = false }
            Button("Start Profile", role: .destructive) {
                state.settleMoreOptions()
                if state._indefinite { state.duration = 0 }
                state.isEnabled.toggle()
                state.saveSettings()
                state.hideModal()
            }
        }

        private func unChanged() -> Bool {
            let percentUnchanged = state.percentage == 100
            let targetUnchanged = !state.override_target || state.target == 0
            let smbUnchanged = !state.smbIsOff
            let maxIOBUnchanged = !state.overrideMaxIOB || state.maxIOB == 0
            let smbMinutesUnchanged = state.smbMinutes == state.defaultSmbMinutes
            let uamMinutesUnchanged = state.uamMinutes == state.defaultUamMinutes
            let autoISFUnchanged = !state.overrideAutoISF
            let glucoseOverrideUnchanged = !state.glucoseOverrideThresholdActive
            let consecutiveOverrideUnChanged = state.consecutivePresetID == nil

            return percentUnchanged && targetUnchanged && smbUnchanged && maxIOBUnchanged && smbMinutesUnchanged &&
                uamMinutesUnchanged && autoISFUnchanged && glucoseOverrideUnchanged && consecutiveOverrideUnChanged
        }

        private func save(_ preset: OverridePresets) {
            let saveOverride = preset

            saveOverride.duration = state.duration as NSDecimalNumber
            saveOverride.indefinite = state._indefinite
            saveOverride.percentage = state.percentage.rounded()
            saveOverride.smbIsOff = state.smbIsOff
            saveOverride.name = state.profileName
            saveOverride.emoji = state.emoji
            saveOverride.overrideAutoISF = state.overrideAutoISF
            if state.override_target {
                saveOverride.target = (
                    state.units == .mmolL
                        ? state.target.asMgdL
                        : state.target
                ) as NSDecimalNumber
            } else { saveOverride.target = 6 }

            saveOverride.advancedSettings = state.advancedSettings
            saveOverride.endWIthNewCarbs = state.endWIthNewCarbs
            saveOverride.isfAndCr = state.isfAndCr
            // Always, or a basal which was left out once would stay left out after everything is switched on
            saveOverride.isf = state.isfAndCr || state.isf
            saveOverride.cr = state.isfAndCr || state.cr
            saveOverride.basal = state.isfAndCr || state.basal

            if state.smbIsAlwaysOff {
                saveOverride.smbIsAlwaysOff = true
                saveOverride.start = state.start as NSDecimalNumber
                saveOverride.end = state.end as NSDecimalNumber
            } else { saveOverride.smbIsAlwaysOff = false }

            if !state.smbIsAlwaysOff {
                saveOverride.smbMinutes = state.smbMinutes as NSDecimalNumber
                saveOverride.uamMinutes = state.uamMinutes as NSDecimalNumber
            }
            saveOverride.overrideMaxIOB = state.overrideMaxIOB
            if state.overrideMaxIOB {
                saveOverride.maxIOB = state.maxIOB as NSDecimalNumber
            }

            saveOverride.glucoseOverrideThresholdActive = state.glucoseOverrideThresholdActive
            if state.glucoseOverrideThresholdActive {
                saveOverride.glucoseOverrideThreshold = state.glucoseOverrideThreshold as NSDecimalNumber
            }

            saveOverride.glucoseOverrideThresholdActiveDown = state.glucoseOverrideThresholdActiveDown
            if state.glucoseOverrideThresholdActiveDown {
                saveOverride.glucoseOverrideThresholdDown = state.glucoseOverrideThresholdDown as NSDecimalNumber
            }

            saveOverride.succeeding = state.consecutivePresetID == saveOverride.id ? nil : state.consecutivePresetID

            saveOverride.date = Date.now

            if state.overrideAutoISF {
                state.updateAutoISF(preset.id)
            }

            do {
                try moc.save()
            } catch {
                debug(.apsManager, "Failed to save \(moc.updatedObjects)")
            }
        }
    }

    // MARK: - Pages

    /// The frame of the pages below the editor
    private struct Page<Content: View>: View {
        let title: LocalizedStringKey
        @ViewBuilder let content: () -> Content

        @State private var isTyping = false
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            VStack(spacing: 0) {
                GlassHeader(title: title) {
                    GlassPill(title: "Back") {
                        UIApplication.shared.endEditing()
                        dismiss()
                    }
                } trailing: {
                    if isTyping {
                        GlassPill(title: "Done") { UIApplication.shared.endEditing() }
                    }
                }
                ScrollView {
                    VStack(spacing: 11) { content() }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.immediately)

                if isTyping { GlassKeyboardRow() }
            }
            .background { GlassPage(kind: .profile) }
            .watchKeyboard($isTyping)
            .closesKeyboardOnTap()
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .navigationBarHidden(true)
        }
    }

    private enum Digits {
        static let whole = formatter(0)
        static let one = formatter(1)
        static let two = formatter(2)
        static let three = formatter(3)

        private static func formatter(_ digits: Int) -> NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = digits
            return formatter
        }
    }

    struct SMBPage: View {
        @ObservedObject var state: StateModel

        var body: some View {
            Page(title: "SMB") {
                GlassGroup {
                    GlassToggleRow(title: "Disable SMBs", isOn: $state.smbIsOff)
                    if state.smbIsOff {
                        GlassLine()
                        GlassToggleRow(title: "Schedule when SMBs are Off", isOn: $state.smbIsAlwaysOff)
                        if state.smbIsAlwaysOff {
                            GlassLine()
                            GlassNumberRow(
                                title: "First Hour SMBs are Off (24 hours)",
                                value: $state.start,
                                formatter: Digits.whole,
                                unit: "hour"
                            )
                            GlassLine()
                            GlassNumberRow(
                                title: "Last Hour SMBs are Off (24 hours)",
                                value: $state.end,
                                formatter: Digits.whole,
                                unit: "hour"
                            )
                        }
                    }
                }
                GlassGroup {
                    GlassNumberRow(title: "SMB Minutes", value: $state.smbMinutes, formatter: Digits.whole, unit: "min")
                    GlassLine()
                    GlassNumberRow(title: "UAM SMB Minutes", value: $state.uamMinutes, formatter: Digits.whole, unit: "min")
                }
            }
        }
    }

    struct CurrentValues {
        var isf: Decimal?
        var cr: Decimal?
        var basal: Decimal?
    }

    struct PartsPage: View {
        @ObservedObject var state: StateModel

        @State private var now = CurrentValues()
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        private var theme: AppTheme { AppTheme(palette, colorScheme) }
        private var factor: Decimal { Decimal(state.percentage.rounded()) / 100 }

        var body: some View {
            Page(title: "What is changed") {
                (Text("Insulin") + Text(verbatim: " \(Int(state.percentage.rounded()))%"))
                    .font(.system(size: 14.5))
                    .foregroundStyle(theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 15)
                GlassGroup {
                    GlassToggleRow(
                        title: "ISF",
                        detail: detail(now.isf, isOn: state.isfAndCr || state.isf, digits: state.units == .mmolL ? 1 : 0) {
                            $0 / factor
                        },
                        isOn: state.partBinding(\.isf)
                    )
                    GlassLine()
                    GlassToggleRow(
                        title: "CR",
                        detail: detail(now.cr, isOn: state.isfAndCr || state.cr, digits: 1) { $0 / factor },
                        isOn: state.partBinding(\.cr)
                    )
                    GlassLine()
                    GlassToggleRow(
                        title: "Basal",
                        detail: detail(now.basal, isOn: state.isfAndCr || state.basal, digits: 2, unit: "U/hr") { $0 * factor },
                        isOn: state.partBinding(\.basal)
                    )
                }
                GlassGroup {
                    GlassToggleRow(title: "Override Max IOB", isOn: $state.overrideMaxIOB)
                    if state.overrideMaxIOB {
                        GlassLine()
                        GlassNumberRow(title: "Max IOB", value: $state.maxIOB, formatter: Digits.one, unit: "U")
                    }
                }
            }
            .onAppear { now = state.currentValues() }
        }

        /// "60 → 75", or "60 stays" when the profile leaves it alone. Only shown, nothing is calculated with it.
        private func detail(
            _ value: Decimal?,
            isOn: Bool,
            digits: Int,
            unit: String? = nil,
            change: (Decimal) -> Decimal
        ) -> Text? {
            guard let value, factor > 0 else { return nil }
            let number: (Decimal) -> String = { $0.formatted(.number.precision(.fractionLength(0 ... digits))) }
            let unitText = unit.map { " " + NSLocalizedString($0, comment: "") } ?? ""
            guard isOn else {
                return Text(verbatim: number(value) + unitText + " " + NSLocalizedString("stays", comment: "The profile leaves it"))
            }
            guard factor != 1 else { return Text(verbatim: number(value) + unitText) }
            return Text(verbatim: number(value) + " ")
                + Text(verbatim: "→ " + number(change(value))).bold().foregroundColor(theme.profileText)
                + Text(verbatim: unitText)
        }
    }

    struct EndPage: View {
        @ObservedObject var state: StateModel
        let presetToEdit: OverridePresets?

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        @FetchRequest(
            entity: OverridePresets.entity(),
            sortDescriptors: [NSSortDescriptor(key: "name", ascending: true)], predicate: NSPredicate(
                format: "name != %@", "Empty" as String
            )
        ) var fetchedProfiles: FetchedResults<OverridePresets>

        private var consecutiveProfiles: [OverridePresets] {
            fetchedProfiles.filter { preset in
                guard let editingPresetID = presetToEdit?.id else { return true }
                return preset.id != editingPresetID
            }
        }

        /// Only available when the other end-toggles are disabled.
        private var canBeFollowed: Bool {
            !state.endWIthNewCarbs && !state.glucoseOverrideThresholdActive &&
                !state.glucoseOverrideThresholdActiveDown && !consecutiveProfiles.isEmpty
        }

        var body: some View {
            Page(title: "When it stops by itself") {
                GlassGroup {
                    GlassToggleRow(title: "End the Override with next Meal", isOn: $state.endWIthNewCarbs)
                }
                GlassGroup {
                    GlassToggleRow(
                        title: "End the Override when Glucose is Trending Up",
                        isOn: $state.glucoseOverrideThresholdActive
                    )
                    if state.glucoseOverrideThresholdActive {
                        GlassLine()
                        GlassGlucoseRow(
                            title: "And when Glucose is higher than",
                            value: $state.glucoseOverrideThreshold,
                            units: $state.units
                        )
                    }
                }
                GlassGroup {
                    GlassToggleRow(
                        title: "End the Override when Glucose is Lower ...",
                        isOn: $state.glucoseOverrideThresholdActiveDown
                    )
                    if state.glucoseOverrideThresholdActiveDown {
                        GlassLine()
                        GlassGlucoseRow(
                            title: "... than",
                            value: $state.glucoseOverrideThresholdDown,
                            units: $state.units
                        )
                    }
                }
                if canBeFollowed { nextCard }
            }
            .onAppear {
                if state.consecutivePresetID == presetToEdit?.id {
                    state.consecutivePresetID = nil
                }
            }
        }

        private var nextCard: some View {
            let theme = AppTheme(palette, colorScheme)
            let none: String? = nil

            return GlassGroup {
                VStack(alignment: .leading, spacing: 4) {
                    Text("When run to completion schedule a consecutive override preset:")
                        .font(.system(size: 16.5, weight: .medium))
                        .foregroundStyle(theme.label)
                        .fixedSize(horizontal: false, vertical: true)
                    Picker("", selection: $state.consecutivePresetID) {
                        Text("No").tag(none)
                        ForEach(consecutiveProfiles, id: \.objectID) { preset in
                            if let name = preset.name {
                                Text(name).tag(preset.id)
                            }
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(theme.profileText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
            }
        }
    }

    struct AutoISFPage: View {
        @ObservedObject var state: StateModel

        var body: some View {
            Page(title: "Auto ISF") {
                GlassGroup {
                    GlassToggleRow(title: "Override Auto ISF", isOn: $state.overrideAutoISF)
                    if state.overrideAutoISF {
                        GlassLine()
                        GlassToggleRow(title: "Enable Auto ISF", isOn: $state.autoISFsettings.autoisf)
                    }
                }
                if state.overrideAutoISF, state.autoISFsettings.autoisf {
                    general
                    ratios
                    weights
                    b30
                    keto
                }
            }
        }

        private var general: some View {
            GlassGroup {
                GlassToggleRow(title: "Enable BG acceleration", isOn: $state.autoISFsettings.enableBGacceleration)
                GlassLine()
                GlassToggleRow(title: "Enable Auto CR", isOn: $state.autoISFsettings.autocr)
                GlassLine()
                GlassNumberRow(title: "Auto ISF Min", value: $state.autoISFsettings.autoisf_min, formatter: Digits.one)
                GlassLine()
                GlassNumberRow(title: "Auto ISF Max", value: $state.autoISFsettings.autoisf_max, formatter: Digits.one)
            }
        }

        private var ratios: some View {
            GlassGroup {
                GlassNumberRow(
                    title: "SMB Delivery Ratio Minimum",
                    value: $state.autoISFsettings.smbDeliveryRatioMin,
                    formatter: Digits.one
                )
                GlassLine()
                GlassNumberRow(
                    title: "SMB Delivery Ratio Maximum",
                    value: $state.autoISFsettings.smbDeliveryRatioMax,
                    formatter: Digits.one
                )
                GlassLine()
                GlassGlucoseRow(
                    title: "SMB Delivery Ratio BG Range",
                    value: $state.autoISFsettings.smbDeliveryRatioBGrange,
                    units: $state.units
                )
                GlassLine()
                GlassNumberRow(
                    title: "Max IOB Threshold Percent",
                    value: $state.autoISFsettings.iobThresholdPercent,
                    formatter: Digits.one
                )
            }
        }

        private var weights: some View {
            GlassGroup {
                GlassNumberRow(
                    title: "Duration Weight",
                    value: $state.autoISFsettings.autoISFhourlyChange,
                    formatter: Digits.one
                )
                GlassLine()
                GlassNumberRow(
                    title: "ISF weight for higher BG",
                    value: $state.autoISFsettings.higherISFrangeWeight,
                    formatter: Digits.two
                )
                GlassLine()
                GlassNumberRow(
                    title: "ISF weight for lower BG",
                    value: $state.autoISFsettings.lowerISFrangeWeight,
                    formatter: Digits.two
                )
                GlassLine()
                Group {
                    GlassNumberRow(
                        title: "ISF weight for postprandial BG rise",
                        value: $state.autoISFsettings.postMealISFweight,
                        formatter: Digits.three
                    )
                    GlassLine()
                    GlassNumberRow(
                        title: "ISF weight while BG accelerates",
                        value: $state.autoISFsettings.bgAccelISFweight,
                        formatter: Digits.two
                    )
                    GlassLine()
                    GlassNumberRow(
                        title: "ISF weight while BG decelerates",
                        value: $state.autoISFsettings.bgBrakeISFweight,
                        formatter: Digits.two
                    )
                }
            }
        }

        private var b30: some View {
            GlassGroup {
                GlassToggleRow(title: "Activate B30", isOn: $state.autoISFsettings.use_B30)
                if state.autoISFsettings.use_B30 {
                    GlassLine()
                    GlassNumberRow(
                        title: "Minimum Start Bolus size",
                        value: $state.autoISFsettings.iTime_Start_Bolus,
                        formatter: Digits.one
                    )
                    GlassLine()
                    GlassGlucoseRow(
                        title: "Target Level for B30 to be enacted",
                        value: $state.autoISFsettings.b30targetLevel,
                        units: $state.units
                    )
                    GlassLine()
                    GlassGlucoseRow(
                        title: "Upper BG limit",
                        value: $state.autoISFsettings.b30upperLimit,
                        units: $state.units
                    )
                    GlassLine()
                    Group {
                        GlassGlucoseRow(
                            title: "Upper Delta limit",
                            value: $state.autoISFsettings.b30upperdelta,
                            units: $state.units
                        )
                        GlassLine()
                        GlassNumberRow(
                            title: "B30 Basal rate increase factor",
                            value: $state.autoISFsettings.b30factor,
                            formatter: Digits.one
                        )
                        GlassLine()
                        GlassNumberRow(
                            title: "Duration of increased B30 basal rate",
                            value: $state.autoISFsettings.b30_duration,
                            formatter: Digits.one
                        )
                    }
                }
            }
        }

        private var keto: some View {
            GlassGroup {
                GlassToggleRow(title: "Enable Keto Protection", isOn: $state.autoISFsettings.ketoProtect)
                if state.autoISFsettings.ketoProtect {
                    GlassLine()
                    GlassToggleRow(title: "Variable Keto Protection", isOn: $state.autoISFsettings.variableKetoProtect)
                    GlassLine()
                    if state.autoISFsettings.variableKetoProtect {
                        GlassNumberRow(
                            title: "Safety TBR in %",
                            value: $state.autoISFsettings.ketoProtectBasalPercent,
                            formatter: Digits.one
                        )
                    } else {
                        GlassToggleRow(
                            title: "Enable Keto protection with pre-defined TBR",
                            isOn: $state.autoISFsettings.ketoProtectAbsolut
                        )
                        if state.autoISFsettings.ketoProtectAbsolut {
                            GlassLine()
                            GlassNumberRow(
                                title: "Absolute Safety TBR",
                                value: $state.autoISFsettings.ketoProtectBasalAbsolut,
                                formatter: Digits.two
                            )
                        }
                    }
                }
            }
        }
    }
}

// The old screen had a switch "More options". The new one has a page for each group, and the switch
// follows from what is chosen there. How a profile is saved and used stays the same.
extension OverrideProfilesConfig.StateModel {
    /// What was not in use while "More options" was off gets its usual value, so that the pages show only
    /// what is really in force.
    func prepareMoreOptions() {
        if !advancedSettings {
            smbMinutes = defaultSmbMinutes
            uamMinutes = defaultUamMinutes
            overrideMaxIOB = false
            endWIthNewCarbs = false
            if isf, cr, basal { isfAndCr = true }
        }
        // The calculation of the basal looks only at its own switch, so show the profile as it really works
        if isfAndCr, !basal {
            isf = true
            cr = true
            isfAndCr = false
        }
        if !overrideMaxIOB { maxIOB = defaultmaxIOB }
    }

    /// The switch of ISF, CR or basal. All three together are the old "Change ISF and CR and Basal".
    func partBinding(_ part: ReferenceWritableKeyPath<OverrideProfilesConfig.StateModel, Bool>) -> Binding<Bool> {
        Binding(
            get: { self.isfAndCr || self[keyPath: part] },
            set: { isOn in
                if self.isfAndCr {
                    self.isf = true
                    self.cr = true
                    self.basal = true
                }
                self[keyPath: part] = isOn
                self.isfAndCr = self.isf && self.cr && self.basal
            }
        )
    }

    /// ISF, CR and basal which are set for this time of the day, only to show them
    func currentValues() -> OverrideProfilesConfig.CurrentValues {
        let calendar = Calendar.current
        let date = Date()
        let minutes = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        let storage = provider.storage!
        var values = OverrideProfilesConfig.CurrentValues()

        if let saved = storage.retrieve(OpenAPS.Settings.insulinSensitivities, as: InsulinSensitivities.self),
           let isf = saved.sensitivities.last(where: { $0.offset <= minutes })?.sensitivity
        {
            values.isf = saved.units == units ? isf : units == .mmolL ? isf.asMmolL : isf.asMgdL
        }
        values.cr = storage.retrieve(OpenAPS.Settings.carbRatios, as: CarbRatios.self)?
            .schedule.last(where: { $0.offset <= minutes })?.ratio
        values.basal = storage.retrieve(OpenAPS.Settings.basalProfile, as: [BasalProfileEntry].self)?
            .last(where: { $0.minutes <= minutes })?.rate
        return values
    }

    /// Switches "More options" on when one of them is changed
    func settleMoreOptions() {
        if !isfAndCr || smbIsAlwaysOff || smbMinutes != defaultSmbMinutes || uamMinutes != defaultUamMinutes ||
            overrideMaxIOB || endWIthNewCarbs || glucoseOverrideThresholdActive || glucoseOverrideThresholdActiveDown
        {
            advancedSettings = true
        }
    }
}
