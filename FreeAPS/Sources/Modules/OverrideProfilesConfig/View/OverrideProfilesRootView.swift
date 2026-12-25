import CoreData
import SwiftUI
import Swinject

extension OverrideProfilesConfig {
    struct RootView: BaseView {
        let resolver: Resolver

        @StateObject var state: StateModel
        @State private var isEditorShown = false
        @State private var presetToEdit: OverridePresets?
        @State private var isStopShown = false

        @Environment(\.managedObjectContext) var moc
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        @FetchRequest(
            entity: OverridePresets.entity(),
            sortDescriptors: [NSSortDescriptor(key: "name", ascending: true)], predicate: NSPredicate(
                format: "name != %@", "Empty" as String
            )
        ) var fetchedProfiles: FetchedResults<OverridePresets>

        @FetchRequest(
            entity: Auto_ISF.entity(),
            sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)]
        ) var fetchedSettings: FetchedResults<Auto_ISF>

        @FetchRequest(
            entity: Override.entity(),
            sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)]
        ) var fetchedOverrides: FetchedResults<Override>

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        private var theme: AppTheme { AppTheme(palette, colorScheme) }

        private var presets: [OverridePresets] {
            fetchedProfiles.uniqued(on: \.id).filter { !($0.name ?? "").isEmpty }
        }

        private var active: Override? {
            guard let latest = fetchedOverrides.first, latest.enabled else { return nil }
            return latest
        }

        var body: some View {
            VStack(spacing: 0) {
                GlassHeader(title: "Profiles") {
                    GlassPill(title: "Close", action: state.hideModal)
                } trailing: {
                    GlassPill(title: "New ", tint: theme.profile) { openNew() }
                }

                List {
                    if let active {
                        activeCard(active).glassListRow()
                    }

                    if !presets.isEmpty {
                        GlassCaption(title: "Ready profiles").glassListRow(top: 2, bottom: 2)
                    }

                    ForEach(presets, id: \.objectID) { preset in
                        presetCard(preset)
                            .glassListRow()
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) { remove(preset) } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .leading) {
                                Button { open(preset) } label: {
                                    Label("Edit", systemImage: "pencil.line")
                                }
                                .tint(theme.profile)
                            }
                    }

                    Text(
                        presets.isEmpty ?
                            LocalizedStringKey("There are no profiles yet. Make one with New.") :
                            LocalizedStringKey("Tap a card to change it.\nSwipe left to delete it.")
                    )
                    .font(.system(size: 13.5))
                    .foregroundStyle(theme.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .glassListRow()
                }
                .glassList()
            }
            .background { GlassPage(kind: .profile) }
            .background {
                NavigationLink(isActive: $isEditorShown) {
                    EditorView(state: state, presetToEdit: presetToEdit, isShown: $isEditorShown)
                } label: { EmptyView() }
                    .hidden()
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .navigationBarHidden(true)
        }

        // MARK: - The active profile

        private func activeCard(_ override: Override) -> some View {
            VStack(spacing: 10) {
                HStack(spacing: 11) {
                    Image(systemName: "person.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(theme.profile)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(.white.opacity(theme.dark ? 0.9 : 1)))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Active now").font(.system(size: 13, weight: .medium)).foregroundStyle(theme.profileText)
                        Text(name(override))
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(theme.label)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 8)
                    Text(percentText(override.percentage))
                        .font(.system(size: 31, weight: .bold))
                        .foregroundStyle(override.percentage >= 130 ? theme.lowText : theme.profileText)
                }

                HStack(spacing: 14) {
                    TimelineView(.everyMinute) { timeline in
                        VStack(alignment: .leading, spacing: 5) {
                            if let end = self.end(override), let start = override.date {
                                GlassBar(
                                    fraction: max(timeline.date.timeIntervalSince(start), 0) / max(
                                        end.timeIntervalSince(start),
                                        1
                                    ),
                                    color: theme.profile,
                                    height: 7
                                )
                                Text(
                                    NSLocalizedString("left", comment: "Before the time that is left") + " " +
                                        GlassTime.length(max(Int((end.timeIntervalSince(timeline.date) / 60).rounded(.up)), 0))
                                )
                            } else {
                                Text("no end")
                            }
                        }
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.label)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Button { isStopShown = true } label: {
                        Text("Stop")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 108, height: 42)
                            .glassCapsule(tint: theme.low, strength: 0.9)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.borderless)
                    .confirmationDialog(
                        "Cancel Profile Override",
                        isPresented: $isStopShown,
                        titleVisibility: .visible
                    ) {
                        Button("Stop", role: .destructive) { stop() }
                        Button("Cancel", role: .cancel) {}
                    }
                }
            }
            .padding(15)
            .glassCard(26, tint: theme.profile, strength: 0.34)
        }

        private func end(_ override: Override) -> Date? {
            let minutes = Double(truncating: override.duration ?? 0)
            guard !override.indefinite, minutes > 0, let start = override.date else { return nil }
            return start.addingTimeInterval(minutes * 60)
        }

        private func name(_ override: Override) -> String {
            if override.isPreset {
                // Hypo Treatment is not actually a preset
                guard let preset = presets.first(where: { $0.id == override.id }) else {
                    return NSLocalizedString("Hypo", comment: "Short name of the hypo treatment profile")
                }
                return preset.name ?? ""
            }
            return NSLocalizedString("Custom", comment: "")
        }

        private func stop() {
            // Stops the profile and corrects its length in Nightscout, as the home screen does
            OverrideStorage().cancelActiveOverrideInNightscout(state.ns)
        }

        // MARK: - The presets

        private func presetCard(_ preset: OverridePresets) -> some View {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(preset.name ?? "")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(theme.label)
                        Spacer(minLength: 6)
                        Text(percentText(preset.percentage))
                            .font(.system(size: 23, weight: .bold))
                            .foregroundStyle(preset.percentage >= 130 ? theme.lowText : theme.insulinText)
                    }
                    FlowLayout(spacing: 6) {
                        ForEach(chips(preset), id: \.text) { chip in
                            GlassChip(text: chip.text, color: chip.color, textColor: chip.textColor)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { open(preset) }
                .accessibilityAddTraits(.isButton)

                GlassPlay(color: theme.profile) {
                    state.selectProfile(id_: preset.id ?? "")
                    state.hideModal()
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .glassCard(24)
        }

        private struct Chip {
            let text: String
            let color: Color
            let textColor: Color
        }

        private func chips(_ preset: OverridePresets) -> [Chip] {
            var chips: [Chip] = []
            func add(_ text: String, _ color: Color, _ textColor: Color) {
                chips.append(Chip(text: text, color: color, textColor: textColor))
            }

            let target = (preset.target ?? 0) as Decimal
            if target > 10 {
                add(glucose(target), theme.inRange, theme.inRangeText)
            }

            let minutes = (preset.duration ?? 0) as Decimal
            add(
                preset.indefinite || minutes <= 0 ? NSLocalizedString("no end", comment: "An override without an end") :
                    GlassTime.length(minutes),
                .gray,
                theme.secondary
            )

            if preset.smbIsOff {
                add(
                    preset.smbIsAlwaysOff ? NSLocalizedString("SMB schedule", comment: "SMBs are off in chosen hours") :
                        NSLocalizedString("without SMB", comment: "A property of a profile"),
                    theme.profile,
                    theme.profileText
                )
            }

            if preset.percentage != 100, !preset.isfAndCr, !(preset.isf && preset.cr && preset.basal) {
                let parts = Parts.names(isf: preset.isf, cr: preset.cr, basal: preset.basal)
                add(NSLocalizedString("only", comment: "Only ISF, CR or basal is changed") + " " + parts, .gray, theme.secondary)
            }

            if preset.advancedSettings {
                if preset.overrideMaxIOB, let maxIOB = preset.maxIOB {
                    add("Max IOB " + decimalText(maxIOB as Decimal), theme.insulin, theme.insulinText)
                }
                if !preset.smbIsOff {
                    let smb = (preset.smbMinutes ?? 0) as Decimal
                    let uam = (preset.uamMinutes ?? 0) as Decimal
                    if smb != state.defaultSmbMinutes {
                        add("SMB " + GlassTime.length(smb), theme.insulin, theme.insulinText)
                    }
                    if uam != state.defaultUamMinutes {
                        add("UAM " + GlassTime.length(uam), theme.insulin, theme.insulinText)
                    }
                }
                if preset.endWIthNewCarbs {
                    add(NSLocalizedString("until the meal", comment: "A property of a profile"), theme.carbs, theme.carbsText)
                }
            }

            if preset.glucoseOverrideThresholdActive {
                add("↗ > " + glucose((preset.glucoseOverrideThreshold ?? 100) as Decimal), theme.high, theme.highText)
            }
            if preset.glucoseOverrideThresholdActiveDown {
                add("< " + glucose((preset.glucoseOverrideThresholdDown ?? 90) as Decimal), theme.low, theme.lowText)
            }

            if preset.overrideAutoISF, let settings = fetchedSettings.first(where: { $0.id == preset.id }) {
                add(
                    "Auto ISF " + (
                        settings.autoisf ? NSLocalizedString("on", comment: "Is switched on") :
                            NSLocalizedString("off", comment: "Is switched off")
                    ),
                    settings.autoisf ? theme.inRange : .gray,
                    settings.autoisf ? theme.inRangeText : theme.secondary
                )
                for text in autoISFTexts(settings) {
                    add(text, theme.ratio, theme.ratio)
                }
            }

            if let succeeding = preset.succeeding, let next = presets.first(where: { $0.id == succeeding })?.name {
                add(NSLocalizedString("then", comment: "Before the name of the next profile") + " " + next, theme.profile, theme.profileText)
            }
            return chips
        }

        /// The values of Auto ISF in this profile, only those which differ from the usual settings
        private func autoISFTexts(_ settings: Auto_ISF) -> [String] {
            let usual = state.currentSettings
            var texts: [String] = []

            func onOff(_ name: String, _ value: Bool, _ usual: Bool) {
                guard value != usual else { return }
                texts.append(
                    name + " " + (
                        value ? NSLocalizedString("on", comment: "Is switched on") :
                            NSLocalizedString("off", comment: "Is switched off")
                    )
                )
            }
            func number(_ name: String, _ value: NSDecimalNumber?, _ usual: Decimal, digits: Int = 2, end: String = "") {
                guard let value = value as Decimal?, value.rounded(to: 3) != usual.rounded(to: 3) else { return }
                texts.append(name + " " + HomeFormat.text(value, HomeFormat.number(digits)) + end)
            }

            onOff("Auto CR", settings.autocr, usual.autocr)
            guard settings.autoisf else { return texts }

            number("Min", settings.autoisf_min, usual.autoisf_min)
            number("Max", settings.autoisf_max, usual.autoisf_max)
            onOff("B30", settings.use_B30, usual.use_B30)
            onOff("Keto", settings.ketoProtect, usual.ketoProtect)
            onOff("Accel", settings.enableBGacceleration, usual.enableBGacceleration)
            number("SMB IOB", settings.iobThresholdPercent, usual.iobThresholdPercent, digits: 0, end: "%")

            let least = (settings.smbDeliveryRatioMin ?? 0.5) as Decimal
            let most = (settings.smbDeliveryRatioMax ?? 0.5) as Decimal
            if least != usual.smbDeliveryRatioMin || most != usual.smbDeliveryRatioMax {
                texts.append(
                    "SMB ratio " + HomeFormat.text(least, HomeFormat.two) + "-" + HomeFormat.text(most, HomeFormat.two)
                )
            }
            if let range = settings.smbDeliveryRatioBGrange as Decimal?,
               range.rounded(to: 2) != usual.smbDeliveryRatioBGrange.rounded(to: 2)
            {
                texts.append("SMB Range " + glucose(range))
            }

            number("low", settings.lowerISFrangeWeight, usual.lowerISFrangeWeight, digits: 3)
            number("high", settings.higherISFrangeWeight, usual.higherISFrangeWeight, digits: 3)
            if settings.enableBGacceleration {
                number("accel", settings.bgAccelISFweight, usual.bgAccelISFweight, digits: 3)
                number("brake", settings.bgBrakeISFweight, usual.bgBrakeISFweight, digits: 3)
            }
            number("dura", settings.autoISFhourlyChange, usual.autoISFhourlyChange, digits: 3)
            number("pp", settings.postMealISFweight, usual.postMealISFweight, digits: 3)
            return texts
        }

        private func glucose(_ mgdl: Decimal) -> String {
            let value = state.units == .mmolL ? mgdl.asMmolL : mgdl
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = state.units == .mmolL ? 1 : 0
            return (formatter.string(from: value as NSNumber) ?? "") + " " + state.units.rawValue
        }

        private func decimalText(_ value: Decimal) -> String {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 1
            return formatter.string(from: value as NSNumber) ?? ""
        }

        private func percentText(_ percentage: Double) -> String {
            "\(Int(percentage.rounded()))%"
        }

        // MARK: - Actions

        private func openNew() {
            // Nothing of a preset which was edited before may stay in the new profile
            state.isPreset = false
            state.profileName = ""
            state.consecutivePresetID = nil
            state.smbIsAlwaysOff = false
            state.start = 0
            state.end = 23
            state.isf = true
            state.cr = true
            state.basal = true
            state.savedSettings(edit: false, identifier: nil)
            state.prepareMoreOptions()
            presetToEdit = nil
            isEditorShown = true
        }

        private func open(_ preset: OverridePresets) {
            state.savedSettings(edit: true, identifier: preset.id)
            state.prepareMoreOptions()
            presetToEdit = preset
            isEditorShown = true
        }

        private func remove(_ preset: OverridePresets) {
            moc.delete(preset)
            do {
                try moc.save()
            } catch {
                debug(.apsManager, "Couldn't delete the profile preset.")
            }
        }
    }

    /// "ISF, CR, Basal": the parts which a profile changes
    enum Parts {
        static func names(isf: Bool, cr: Bool, basal: Bool) -> String {
            let names = [
                isf ? "ISF" : nil,
                cr ? "CR" : nil,
                basal ? NSLocalizedString("Basal", comment: "") : nil
            ].compactMap { $0 }
            return names.isEmpty ? NSLocalizedString("nothing", comment: "No part is changed") : names.joined(separator: ", ")
        }
    }
}
