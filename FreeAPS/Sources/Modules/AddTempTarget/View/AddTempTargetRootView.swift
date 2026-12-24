import CoreData
import SwiftUI
import Swinject

extension AddTempTarget {
    struct RootView: BaseView {
        let resolver: Resolver
        @StateObject var state: StateModel

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        @State private var isNameShown = false
        @State private var isStopShown = false
        @State private var isRemoveShown = false
        @State private var presetToRemove: TempTarget?
        @State private var isDateChosen = false
        @State private var isTyping = false

        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.appPalette) private var palette

        @FetchRequest(
            entity: TempTargetsSlider.entity(),
            sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)]
        ) var isEnabledArray: FetchedResults<TempTargetsSlider>

        private var theme: AppTheme { AppTheme(palette, colorScheme) }

        /// The green of the buttons with white text
        private var green: Color { Color(red: 0.12, green: 0.62, blue: 0.29) }

        private var formatter: NumberFormatter {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 1
            return formatter
        }

        var body: some View {
            VStack(spacing: 0) {
                GlassHeader(title: "Temp Target") {
                    GlassPill(title: "Close", action: state.hideModal)
                } trailing: {
                    if isTyping {
                        GlassPill(title: "Done") { UIApplication.shared.endEditing() }
                    }
                }

                List {
                    if let active = state.active {
                        activeCard(active).glassListRow()
                    }

                    if !state.presets.isEmpty {
                        GlassCaption(title: "Ready targets").glassListRow(top: 2, bottom: 2)
                        ForEach(state.presets) { preset in
                            presetCard(preset)
                                .glassListRow(top: 4, bottom: 4)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button {
                                        presetToRemove = preset
                                        isRemoveShown = true
                                    } label: { Label("Delete", systemImage: "trash") }
                                        .tint(.red)
                                }
                        }
                    }

                    GlassCaption(title: "Own target").glassListRow(top: 2, bottom: 2)
                    if state.viewPercantage {
                        percentCard.glassListRow()
                        timeCard.glassListRow()
                    } else {
                        HStack(spacing: 11) {
                            targetCard
                            timeCard
                        }
                        .glassListRow()
                    }
                    optionsCard.glassListRow(bottom: 14)
                }
                .glassList()

                // Below the list, not over it: every row has to be reachable
                if isTyping { GlassKeyboardRow() } else { buttons }
            }
            .background { GlassPage(kind: .target) }
            .watchKeyboard($isTyping)
            .closesKeyboardOnTap()
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .navigationBarHidden(true)
            .onAppear {
                state.hbt = isEnabledArray.first?.hbt ?? 160
            }
            .sheet(isPresented: $isNameShown) {
                GlassNameSheet(
                    title: "Enter preset name",
                    name: $state.newPresetName,
                    color: green,
                    page: .target,
                    isAllowed: { _ in true },
                    save: {
                        state.save()
                        isNameShown = false
                    },
                    cancel: { isNameShown = false }
                )
            }
            .alert("Are you sure?", isPresented: $isRemoveShown, presenting: presetToRemove) { preset in
                Button("Delete", role: .destructive) { state.removePreset(id: preset.id) }
                Button("Cancel", role: .cancel) {}
            } message: { preset in
                Text("Delete preset \"\(preset.displayName)\"")
            }
        }

        // MARK: - Cards

        private func activeCard(_ target: TempTarget) -> some View {
            HStack(spacing: 12) {
                Image(systemName: "target")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(green)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(.white.opacity(theme.dark ? 0.9 : 1)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(NSLocalizedString("Active target", comment: "The active temporary target") + ": " + glucose(target))
                        .font(.system(size: 17.5, weight: .bold))
                        .foregroundStyle(theme.label)
                    Text(target.displayNameWithEndTime)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.inRangeText)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                Spacer(minLength: 6)
                Button { isStopShown = true } label: {
                    Text("Stop")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 92, height: 42)
                        .glassCapsule(tint: theme.low, strength: 0.9)
                        .contentShape(Capsule())
                }
                .buttonStyle(.borderless)
                .confirmationDialog(
                    "Cancel Temporary Target",
                    isPresented: $isStopShown,
                    titleVisibility: .visible
                ) {
                    Button("Stop", role: .destructive) { state.cancel() }
                    Button("Cancel", role: .cancel) {}
                }
            }
            .padding(14)
            .glassCard(26, tint: theme.inRange, strength: 0.42)
        }

        private func presetCard(_ preset: TempTarget) -> some View {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.displayName).font(.system(size: 17.5, weight: .semibold)).foregroundStyle(theme.label)
                    Text(GlassTime.length(preset.duration)).font(.system(size: 14)).foregroundStyle(theme.secondary)
                }
                Spacer(minLength: 6)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(number(preset)).font(.system(size: 25, weight: .bold)).foregroundStyle(theme.inRangeText)
                    Text(state.units.rawValue).font(.system(size: 13)).foregroundStyle(theme.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                GlassPlay(color: green) { state.enactPreset(id: preset.id) }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .glassCard(22)
        }

        private var targetCard: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text("Target").font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.inRangeText)
                GlassNumberField(value: $state.low, formatter: formatter, unit: state.units.rawValue, size: 38)
                    .frame(minHeight: 44)
                    .padding(.trailing, 32)
            }
            .padding(14)
            .glassCard(24, tint: theme.inRange, strength: 0.28)
        }

        private var timeCard: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text("Time").font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.label)
                GlassNumberField(
                    value: $state.duration,
                    formatter: formatter,
                    unit: NSLocalizedString("min", comment: "Short form for minutes"),
                    size: 38
                )
                .frame(minHeight: 44)
                .padding(.trailing, 22)
            }
            .padding(14)
            .glassCard(24)
        }

        private var percentCard: some View {
            VStack(spacing: 6) {
                HStack {
                    Text("Insulin").font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.insulinText)
                    Spacer()
                    Text(verbatim: state.percentage.formatted(.number) + " %")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(theme.label)
                }
                Slider(value: $state.percentage, in: 15 ... min(Double(state.maxValue * 100), 200), step: 1)
                    .tint(theme.insulin)
                // Only display target slider when not 100 %
                if state.percentage != 100 {
                    GlassLine()
                    HStack {
                        Text("Target Glucose").font(.system(size: 16, weight: .semibold)).foregroundStyle(theme.inRangeText)
                        Spacer()
                        Text(computedTarget)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(theme.label)
                    }
                    .padding(.top, 4)
                    Slider(value: $state.hbt, in: 101 ... 295, step: 1).tint(theme.inRange)
                }
            }
            .padding(15)
            .glassCard(24)
        }

        private var optionsCard: some View {
            GlassGroup {
                HStack {
                    Text("Beginning").font(.system(size: 16.5, weight: .medium)).foregroundStyle(theme.label)
                    Spacer(minLength: 8)
                    if isDateChosen {
                        DatePicker("Date", selection: $state.date).labelsHidden()
                        Button {
                            isDateChosen = false
                            state.date = Date()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 19))
                                .foregroundStyle(theme.secondary)
                                .frame(width: 34, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Now"))
                    } else {
                        Button { isDateChosen = true } label: {
                            Text("Now")
                                .font(.system(size: 16.5, weight: .semibold))
                                .foregroundStyle(theme.insulinText)
                                .frame(minWidth: 60, minHeight: 40, alignment: .trailing)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .frame(minHeight: 50)
                GlassLine()
                GlassToggleRow(
                    title: "With a percentage of insulin",
                    subtitle: "Experimental",
                    isOn: $state.viewPercantage
                )
            }
        }

        // MARK: - Buttons

        /// A target needs a time, and without a percentage also a glucose
        private var problem: String? {
            if !state.viewPercantage, state.low <= 0 {
                return NSLocalizedString("Enter the target", comment: "The glucose of a temporary target is missing")
            }
            if state.duration <= 0 {
                return NSLocalizedString("Enter the time", comment: "The length of a profile is missing")
            }
            return nil
        }

        private var buttons: some View {
            VStack(spacing: 9) {
                GlassAction(
                    title: problem ?? String(
                        format: NSLocalizedString("Start %1$@ for %2$@", comment: "Starts a profile or a target for a time"),
                        state.viewPercantage ? computedTarget :
                            (formatter.string(from: state.low as NSNumber) ?? "") + " " + state.units.rawValue,
                        GlassTime.length(state.duration)
                    ),
                    color: green,
                    enabled: problem == nil
                ) {
                    if !isDateChosen { state.date = Date() }
                    state.enact()
                }
                GlassAction(
                    title: NSLocalizedString("Save as a ready target", comment: ""),
                    color: theme.inRange,
                    textColor: theme.inRangeText,
                    look: .soft,
                    enabled: problem == nil
                ) { isNameShown = true }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 6)
        }

        // MARK: - Texts

        private var computedTarget: String {
            let target = state.computeTarget()
            return state.units == .mmolL ?
                "\(target.asMmolL.formatted(.number.grouping(.never).rounded().precision(.fractionLength(1)))) mmol/L" :
                "\(target.formatted(.number.grouping(.never).rounded().precision(.fractionLength(0)))) mg/dL"
        }

        private func number(_ target: TempTarget) -> String {
            func text(_ value: Decimal?) -> String {
                let value = value ?? 0
                return formatter.string(from: (state.units == .mmolL ? value.asMmolL : value) as NSNumber) ?? ""
            }
            let low = text(target.targetBottom)
            let high = text(target.targetTop)
            return low == high ? low : low + "–" + high
        }

        private func glucose(_ target: TempTarget) -> String {
            number(target) + " " + state.units.rawValue
        }
    }
}
