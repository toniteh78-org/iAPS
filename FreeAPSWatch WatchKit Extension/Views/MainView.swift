import HealthKit
import SwiftDate
import SwiftUI

struct MainView: View {
    private enum Config {
        static let lag: TimeInterval = 30
    }

    @EnvironmentObject var state: WatchStateModel

    @State private var pulse = 0
    @State private var steps = 0
    @State private var isStarted = false
    @State private var isPumpActive = false
    /// Long press on the glucose: only the big number. Long press on the pulse: a bigger pulse.
    @State private var isOnlyGlucose = false
    @State private var isBigPulse = false

    private let healthStore = HKHealthStore()
    private let heartRateQuantity = HKUnit(from: "count/min")

    var body: some View {
        ZStack {
            NavigationStack {
                Group {
                    if isOnlyGlucose {
                        onlyGlucose
                    } else {
                        cards
                    }
                }
                .containerBackground(for: .navigation) { WatchPage(color: glucoseColor) }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { loopPill }
                }
                .navigationDestination(isPresented: $state.isOverridesViewActive) {
                    ProfilesView(isTargets: false).environmentObject(state)
                }
                .navigationDestination(isPresented: $state.isTempTargetViewActive) {
                    ProfilesView(isTargets: true).environmentObject(state)
                }
                .navigationDestination(isPresented: $isPumpActive) {
                    PumpView().environmentObject(state)
                }
            }

            if state.isConfirmationViewActive {
                ConfirmationView(
                    subject: state.confirmationSubject,
                    success: state.confirmationSuccess,
                    close: { state.closeConfirmation() }
                )
            }
        }
        .sheet(isPresented: $state.isCarbsViewActive) {
            CarbsView().environmentObject(state)
        }
        .sheet(isPresented: $state.isBolusViewActive) {
            BolusView().environmentObject(state)
        }
        .sheet(isPresented: Binding(
            get: { state.bolusToStop != nil },
            set: { if !$0 { state.closeStop() } }
        )) {
            StopBolusView().environmentObject(state)
        }
        .onReceive(state.timer) { date in
            state.timerDate = date
            state.requestState()
        }
        .onAppear {
            state.requestState()
            guard !isStarted else { return }
            isStarted = true
            start()
        }
    }

    // MARK: Loop

    private var isWaiting: Bool { state.timerDate.timeIntervalSince(state.lastUpdate) > 10 }

    private var loopPill: some View {
        HStack(spacing: 5) {
            if isWaiting {
                BlinkingView(count: 5, size: 2.5).frame(width: 11, height: 11)
            } else {
                Circle().stroke(loopColor, lineWidth: 3).frame(width: 8, height: 8)
            }
            Text(isWaiting ? NSLocalizedString("Updating...", comment: "") : loopText)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .watchCapsule()
        .fixedSize(horizontal: !isWaiting, vertical: true)
        .accessibilityElement(children: .combine)
    }

    // MARK: Cards

    private var cards: some View {
        ScrollView {
            VStack(spacing: 6) {
                glucoseCard
                if let bolus = state.runningBolus { bolusCard(bolus) }

                HStack(spacing: 5) {
                    valueCard("Insulin", number(state.iob), WatchFormat.units, WatchColor.insulin)
                    valueCard("Food", number(state.cob), WatchFormat.gram, WatchColor.carbs)
                }

                actions

                Button {
                    WKInterfaceDevice.current().play(.click)
                    isPumpActive = true
                } label: {
                    Text("Pump")
                        .font(.system(size: 15, weight: .bold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .watchCapsule(tint: WatchColor.pumpButton, strength: 1)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                values
            }
            .foregroundColor(.white)
            .padding(.horizontal, 2)
        }
    }

    private var glucoseCard: some View {
        HStack(spacing: 6) {
            Text(state.glucose)
                .font(.system(size: 38, weight: .heavy))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .foregroundColor(numberColor)
            VStack(spacing: 0) {
                Text(state.trend).font(.system(size: 17, weight: .heavy)).foregroundColor(numberColor)
                Text(state.delta).font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(state.isGlucoseOld ? WatchColor.old : .white)
            Spacer(minLength: 2)
            if state.isGlucoseOld {
                VStack(alignment: .trailing, spacing: 0) {
                    Text("old")
                    Text(glucoseAge)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(WatchColor.oldText)
            } else {
                chosen
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 56)
        .watchGlass(18, tint: glucoseColor, strength: state.isGlucoseOld ? 0.12 : 0.36)
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .onLongPressGesture(minimumDuration: 1) { toggleOnlyGlucose() }
    }

    /// The place on the right shows what is chosen in the watch settings on the iPhone
    @ViewBuilder private var chosen: some View {
        let value = shown(state.displayOnWatch)
        let isBig = isBigPulse && state.displayOnWatch == .HR

        VStack(alignment: .trailing, spacing: 0) {
            Text(value.title).font(.system(size: 11, weight: .medium)).foregroundColor(value.color)
            Text(value.text).font(.system(size: isBig ? 26 : 17, weight: .bold)).foregroundColor(.white)
        }
        .monospacedDigit()
        .minimumScaleFactor(0.7)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .onLongPressGesture(minimumDuration: 1) {
            if state.displayOnWatch == .HR { isBigPulse.toggle() } else { toggleOnlyGlucose() }
        }
    }

    /// The same word and colour above in the green card and below in the list
    private func shown(_ kind: AwConfig) -> (title: LocalizedStringKey, text: String, color: Color) {
        switch kind {
        case .HR:
            return ("Heart Rate", pulse > 0 ? "\(pulse)" : "--", WatchColor.lowNumber)
        case .BGTarget:
            return ("Expected", eventualText ?? "--", WatchColor.inRangeNumber)
        case .steps:
            return ("Steps", "\(steps)", WatchColor.inRangeNumber)
        case .isf:
            return ("ISF", state.isf.map { number($0) } ?? "--", WatchColor.inRangeNumber)
        case .override:
            return ("Profile", state.override ?? "--", WatchColor.profileNumber)
        }
    }

    /// All five, below the buttons. They only show something.
    private var values: some View {
        VStack(spacing: 5) {
            HStack(spacing: 5) {
                smallCard(.BGTarget)
                smallCard(.isf)
            }
            HStack(spacing: 5) {
                smallCard(.HR)
                smallCard(.steps)
                smallCard(.override)
            }
        }
    }

    private func smallCard(_ kind: AwConfig) -> some View {
        let value = shown(kind)
        return VStack(alignment: .leading, spacing: 0) {
            Text(value.title).font(.system(size: 12, weight: .medium)).foregroundColor(value.color)
            Text(value.text)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(kind == .BGTarget && state.isGlucoseOld ? WatchColor.old : .white)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
        .watchGlass(15)
        .accessibilityElement(children: .combine)
    }

    /// Opens the screen on which it can be stopped
    private func bolusCard(_ bolus: WatchBolus) -> some View {
        Button {
            WKInterfaceDevice.current().play(.click)
            state.openStop()
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Bolus").font(.system(size: 12, weight: .medium)).foregroundColor(WatchColor.label)
                    Text(WatchBolusText.givenOfAmount(bolus))
                        .font(.system(size: 17, weight: .bold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.6)
                    WatchBar(fraction: bolus.progress, color: .white)
                }
                Image(systemName: "stop.fill")
                    .font(.system(size: 16, weight: .bold))
                    .frame(width: 40, height: 40)
                    .watchCapsule(tint: WatchColor.low, strength: 0.85)
                    .accessibilityLabel(Text("Stop"))
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .watchGlass(18, tint: WatchColor.insulin, strength: 0.5)
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }

    private func valueCard(_ title: LocalizedStringKey, _ value: String, _ unit: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 12)).foregroundColor(WatchColor.label)
            Text(value + unit)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(color)
                .minimumScaleFactor(0.6)
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
        .watchGlass(15)
        .accessibilityElement(children: .combine)
    }

    // MARK: Actions

    private struct Action: Identifiable {
        let id: String
        let title: LocalizedStringKey
        let symbol: String
        let color: Color
        var until: Date?
        let open: () -> Void
    }

    private var bolusAndFood: [Action] {
        [
            Action(id: "bolus", title: "Bolus", symbol: ActionSymbol.bolus, color: WatchColor.insulinButton) {
                state.isBolusViewActive = true
            },
            Action(id: "food", title: "Food", symbol: ActionSymbol.food, color: WatchColor.carbsButton) {
                state.isCarbsViewActive = true
            }
        ]
    }

    /// Chosen in the watch settings on the iPhone
    private var profileAndTarget: [Action] {
        var list: [Action] = []
        if state.watchButtons != .target {
            let until = state.overrides.compactMap(\.until).filter { $0 > Date() }.min()
            list.append(Action(
                id: "profile",
                title: "Profile",
                symbol: until == nil ? ActionSymbol.profile : ActionSymbol.profileActive,
                color: WatchColor.profileButton,
                until: until
            ) { state.isOverridesViewActive = true })
        }
        if state.watchButtons != .profile {
            list.append(Action(
                id: "target",
                title: "Target",
                symbol: ActionSymbol.target,
                color: WatchColor.targetButton,
                until: state.tempTargets.compactMap(\.until).filter { $0 > Date() }.min()
            ) { state.isTempTargetViewActive = true })
        }
        return list
    }

    /// The words are there only when all of them fit in full size, or else all buttons have only their symbols
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            actionGrid(wordSize: 15)
            actionGrid(wordSize: 13.5)
            actionGrid(wordSize: nil)
        }
    }

    private func actionGrid(wordSize: CGFloat?) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 5) { ForEach(bolusAndFood) { actionButton($0, wordSize) } }
            HStack(spacing: 5) { ForEach(profileAndTarget) { actionButton($0, wordSize) } }
        }
    }

    private func actionButton(_ action: Action, _ wordSize: CGFloat?) -> some View {
        Button {
            WKInterfaceDevice.current().play(.click)
            action.open()
        } label: {
            ZStack {
                // Invisible: makes each button ask for the width of the longest one
                if let wordSize {
                    ForEach(bolusAndFood + profileAndTarget) { actionLabel($0, wordSize).hidden() }
                }
                actionLabel(action, wordSize)
            }
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, minHeight: 42)
            .watchCapsule(tint: action.color, strength: 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(action.title))
    }

    private func actionLabel(_ action: Action, _ wordSize: CGFloat?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: action.symbol)
                .resizable()
                .scaledToFit()
                .fontWeight(.semibold)
                .frame(width: wordSize == nil ? 23 : 17, height: wordSize == nil ? 23 : 17)
            VStack(spacing: -1) {
                if let wordSize {
                    Text(action.title)
                        .font(.system(size: wordSize, weight: .bold))
                        .lineLimit(1)
                        .fixedSize()
                }
                if let until = action.until { timeLeft(until) }
            }
        }
    }

    /// The time left of the active override or temp target
    private func timeLeft(_ until: Date) -> some View {
        Group {
            if until > Date().addingTimeInterval(48 * 3600) {
                Text("> 48h")
            } else {
                Text(until, style: .timer).monospacedDigit()
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .multilineTextAlignment(.center)
        .frame(width: 44)
    }

    // MARK: Only the number

    private var onlyGlucose: some View {
        VStack(spacing: 4) {
            Text(state.glucose)
                .font(.system(size: 72, weight: .heavy))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .foregroundColor(numberColor)
            HStack(spacing: 10) {
                Text(state.trend)
                Text(state.isGlucoseOld ? glucoseAge : state.delta)
            }
            .font(.system(size: 24, weight: .semibold))
        }
        .lineLimit(1)
        .foregroundColor(state.isGlucoseOld ? WatchColor.old : .white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 1) { toggleOnlyGlucose() }
    }

    private func toggleOnlyGlucose() {
        WKInterfaceDevice.current().play(.click)
        withAnimation { isOnlyGlucose.toggle() }
    }

    // MARK: Texts and colours

    private var eventualText: String? {
        let text = state.eventualBG.replacingOccurrences(of: "⇢ ", with: "")
        return text.isEmpty ? nil : text
    }

    private func number(_ value: Decimal?) -> String {
        WatchFormat.number(Double(truncating: (value ?? 0) as NSNumber), 2)
    }

    private var glucoseAge: String {
        guard let date = state.glucoseDate else { return "--" }
        let minutes = Int(state.timerDate.timeIntervalSince(date) / 60)
        return minutes > 1440 ? "--" : "\(max(minutes, 0))" + WatchFormat.minutes
    }

    private var glucoseColor: Color {
        guard !state.isGlucoseOld else { return Color(white: 0.45) }
        return WatchCurve.color(state.full?.glucoseValue, state.full?.lowLimit, state.full?.highLimit)
    }

    private var numberColor: Color {
        guard !state.isGlucoseOld else { return WatchColor.old }
        return WatchCurve.numberColor(state.full?.glucoseValue, state.full?.lowLimit, state.full?.highLimit)
    }

    private var loopText: String {
        guard state.lastLoopDate != nil else { return "--" }
        let minAgo = Int((Date().timeIntervalSince(state.lastLoopDate ?? .distantPast) - Config.lag) / 60) + 1
        if minAgo > 1440 {
            return "--"
        }
        return "\(minAgo) " + NSLocalizedString("min", comment: "Minutes ago since last loop")
    }

    private var loopColor: Color { WatchLoop.color(state.lastLoopDate) }

    // MARK: Health

    private func start() {
        autorizeHealthKit()
        startHeartRateQuery(quantityTypeIdentifier: .heartRate)
        startStepsQuery(quantityTypeIdentifier: .stepCount)
    }

    func autorizeHealthKit() {
        let healthKitTypes: Set = [
            HKObjectType.quantityType(forIdentifier: HKQuantityTypeIdentifier.stepCount)!,
            HKObjectType.quantityType(forIdentifier: HKQuantityTypeIdentifier.heartRate)!
        ]
        healthStore.requestAuthorization(toShare: healthKitTypes, read: healthKitTypes) { _, _ in }
    }

    private func startStepsQuery(quantityTypeIdentifier _: HKQuantityTypeIdentifier) {
        let type = HKQuantityType.quantityType(forIdentifier: .stepCount)!
        let now = Date()
        let startOfDay = Calendar.current.startOfDay(for: now)
        var interval = DateComponents()
        interval.day = 1
        let query = HKStatisticsCollectionQuery(
            quantityType: type,
            quantitySamplePredicate: nil,
            options: [.cumulativeSum],
            anchorDate: startOfDay,
            intervalComponents: interval
        )

        query.initialResultsHandler = { _, result, _ in
            var resultCount = 0.0
            guard let result = result else {
                self.steps = 0
                return
            }
            result.enumerateStatistics(from: startOfDay, to: now) { statistics, _ in

                if let sum = statistics.sumQuantity() {
                    // Get steps (they are of double type)
                    resultCount = sum.doubleValue(for: HKUnit.count())
                } // end if
                // Return
                self.steps = Int(resultCount)
            }
        }

        query.statisticsUpdateHandler = {
            _, statistics, _, _ in

            // If new statistics are available
            if let sum = statistics?.sumQuantity() {
                let resultCount = sum.doubleValue(for: HKUnit.count())
                // Return
                self.steps = Int(resultCount)
            } // end if
        }
        healthStore.execute(query)
    }

    private func startHeartRateQuery(quantityTypeIdentifier: HKQuantityTypeIdentifier) {
        let devicePredicate = HKQuery.predicateForObjects(from: [HKDevice.local()])
        let updateHandler: (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, Error?) -> Void = {
            _, samples, _, _, _ in
            guard let samples = samples as? [HKQuantitySample] else {
                return
            }
            self.process(samples, type: quantityTypeIdentifier)
        }
        let query = HKAnchoredObjectQuery(
            type: HKObjectType.quantityType(forIdentifier: quantityTypeIdentifier)!,
            predicate: devicePredicate,
            anchor: nil,
            limit: HKObjectQueryNoLimit,
            resultsHandler: updateHandler
        )
        query.updateHandler = updateHandler
        healthStore.execute(query)
    }

    private func process(_ samples: [HKQuantitySample], type: HKQuantityTypeIdentifier) {
        var lastHeartRate = 0.0
        for sample in samples {
            if type == .heartRate {
                lastHeartRate = sample.quantity.doubleValue(for: heartRateQuantity)
            }
            pulse = Int(lastHeartRate)
        }
    }
}

enum WatchLoop {
    static func color(_ lastLoopDate: Date?) -> Color {
        guard let lastLoopDate else {
            return .loopGray
        }
        let delta = Date().timeIntervalSince(lastLoopDate) - 30

        if delta <= 5.minutes.timeInterval {
            return .loopGreen
        } else if delta <= 10.minutes.timeInterval {
            return .loopYellow
        } else {
            return .loopRed
        }
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        let state = WatchStateModel()

        state.glucose = "221"
        state.delta = "+2"
        state.iob = 2.6
        state.cob = 2
        state.lastLoopDate = Date().addingTimeInterval(-200)
        state.glucoseDate = Date()

        return MainView().environmentObject(state)
    }
}
