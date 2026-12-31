import Charts
import CoreData
import SpriteKit
import SwiftDate
import SwiftUI
import Swinject

extension Home {
    struct RootView: BaseView {
        let resolver: Resolver

        @StateObject var state: StateModel
        @State private var tilesWidth: CGFloat = 0
        @State var showCancelAlert = false
        @State var showCancelTTAlert = false
        @State var showExpirationAlert = false
        @State var triggerUpdate = false
        @State var animateTIR = Date.distantPast
        @State var showBolusActiveAlert = false
        @State var displayAutoHistory = false
        @State var displayDynamicHistory = false
        @State private var showsCannula = false
        /// Not observed here: only the small header follows it, so scrolling does not rebuild the whole screen
        @State private var scrollZone = HomeScrollZone()

        @Environment(\.managedObjectContext) var moc
        @Environment(\.sizeCategory) private var fontSize
        @Environment(\.colorScheme) var colorScheme
        @Environment(\.usesBottomBar) private var usesBottomBar
        @Environment(\.appPalette) private var palette

        private var theme: AppTheme { AppTheme(palette, colorScheme) }

        @FetchRequest(
            entity: Override.entity(),
            sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)]
        ) var fetchedPercent: FetchedResults<Override>

        @FetchRequest(
            entity: OverridePresets.entity(),
            sortDescriptors: [NSSortDescriptor(key: "name", ascending: true)], predicate: NSPredicate(
                format: "name != %@", "" as String
            )
        ) var fetchedProfiles: FetchedResults<OverridePresets>

        @FetchRequest(
            entity: Auto_ISF.entity(),
            sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)]
        ) var fetchedAISF: FetchedResults<Auto_ISF>

        @FetchRequest(
            entity: TempTargets.entity(),
            sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)]
        ) var sliderTTpresets: FetchedResults<TempTargets>

        @FetchRequest(
            entity: TempTargetsSlider.entity(),
            sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)]
        ) var enactedSliderTT: FetchedResults<TempTargetsSlider>

        @FetchRequest(
            entity: Onboarding.entity(),
            sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)]
        ) var onboarded: FetchedResults<Onboarding>

        /// The stored version checks; a new row means the notice must be recomputed.
        @FetchRequest(
            entity: VNr.entity(),
            sortDescriptors: [NSSortDescriptor(key: "date", ascending: false)]
        ) var storedVersionChecks: FetchedResults<VNr>

        private let numberFormatter: NumberFormatter = {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 2
            return formatter
        }()

        private let dateFormatter: DateFormatter = {
            let dateFormatter = DateFormatter()
            dateFormatter.timeStyle = .short
            return dateFormatter
        }()

        private var spriteScene: SKScene {
            let scene = SnowScene()
            scene.scaleMode = .resizeFill
            scene.backgroundColor = .clear
            return scene
        }

        @Environment(\.scenePhase) private var scenePhase

        init(resolver: Resolver) {
            self.resolver = resolver
            _state = StateObject(wrappedValue: StateModel(resolver: resolver))
        }

        private var glucose: HomeGlucose {
            HomeGlucose(
                reading: state.recentGlucose,
                delta: state.glucoseDelta,
                units: state.data.units,
                low: state.data.lowGlucose,
                high: state.data.highGlucose,
                alarm: state.alarm,
                alwaysUseColors: state.alwaysUseColors,
                displayDelta: state.displayDelta
            )
        }

        private func heavyImpact() {
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        }

        /// Tap: the sensor, or the snooze while an alarm is on. Long press: the other one.
        private func glucoseGestures<Content: View>(_ content: Content) -> some View {
            content
                .onTapGesture {
                    if state.alarm == nil {
                        state.openCGM()
                    } else {
                        state.showModal(for: .snooze)
                    }
                }
                .onLongPressGesture {
                    heavyImpact()
                    if state.alarm == nil {
                        state.showModal(for: .snooze)
                    } else {
                        state.openCGM()
                    }
                }
                .accessibilityAddTraits(.isButton)
        }

        /// Tap: the status. Long press: run a loop.
        private func loopGestures<Content: View>(_ content: Content) -> some View {
            content
                .onTapGesture { state.isStatusPopupPresented.toggle() }
                .onLongPressGesture {
                    heavyImpact()
                    state.runLoop()
                }
                .accessibilityAddTraits(.isButton)
        }

        private var loopStatus: some View {
            HomeLoopStatus(
                suggestion: state.data.suggestion,
                enactedSuggestion: state.enactedSuggestion,
                closedLoop: state.closedLoop,
                isLooping: state.isLooping,
                lastLoopDate: state.lastLoopDate,
                manualTempBasal: state.manualTempBasal
            )
        }

        private var header: some View {
            ZStack(alignment: .top) {
                glucoseGestures(HomeDrop(glucose: glucose))
                    .padding(.top, 6)

                if let delta = glucose.deltaText {
                    Text(delta)
                        .font(.system(size: 19, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(theme.secondary)
                        .offset(x: 84, y: 50)
                }

                HStack(alignment: .top) {
                    loopGestures(
                        loopStatus
                            .padding(.horizontal, 14)
                            .frame(minWidth: 76, minHeight: 38)
                            .glassCapsule()
                            .contentShape(Capsule())
                    )
                    Spacer()
                    if state.displaySAGE || state.displayExpiration, let start = state.recentGlucose?.sessionStartDate {
                        glucoseGestures(
                            HomeSensorPill(
                                start: start,
                                sensorDays: state.sensorDays,
                                displayExpiration: state.displayExpiration
                            )
                            .padding(.horizontal, 14)
                            .frame(minHeight: 38)
                            .glassCapsule()
                            .contentShape(Capsule())
                        )
                    }
                }

                if hasCannula {
                    HomeCannulaPill(isOpen: showsCannula) {
                        withAnimation(.snappy(duration: 0.25)) { showsCannula.toggle() }
                    }
                    // Just above the battery and as wide as it
                    .frame(width: max((tilesWidth - 3 * 8) / 4, 76))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 80)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .top)
        }

        private var tiles: some View {
            HStack(spacing: 8) {
                let cob = state.data.suggestion?.cob
                let iob = state.data.iob
                HomeTile(
                    title: NSLocalizedString("Food", comment: ""),
                    value: cob.map { HomeFormat.text($0, HomeFormat.whole) } ?? "?",
                    unit: NSLocalizedString(" g", comment: "gram of carbs").trimmingCharacters(in: .whitespaces),
                    fraction: part(cob ?? 0, of: state.maxCOB),
                    color: theme.carbs
                )
                HomeTile(
                    title: NSLocalizedString("Insulin", comment: ""),
                    value: iob.map { HomeFormat.text($0, HomeFormat.one) } ?? "?",
                    unit: NSLocalizedString(" U", comment: "Insulin unit").trimmingCharacters(in: .whitespaces),
                    fraction: part(abs(iob ?? 0), of: state.maxIOB),
                    color: (iob ?? 0) < 0 ? theme.low : theme.insulin,
                    valueColor: (iob ?? 0) < 0 ? theme.lowText : nil
                )
                HomePumpTiles(
                    reservoir: state.reservoir,
                    battery: state.battery,
                    pumpName: state.pumpName,
                    expiresAt: state.pumpExpiresAtDate,
                    timeZone: state.timeZone,
                    hideBadge: state.settingsManager.settings.hideInsulinBadge,
                    needsConnection: needsConnection
                )
                .onTapGesture { openPump() }
            }
            .environment(\.homeTileTitleSize, HomeTileTitle.size(tileTitles, rowWidth: tilesWidth))
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { tilesWidth = geo.size.width }
                        .onChange(of: geo.size.width) { tilesWidth = geo.size.width }
                }
            }
        }

        /// A pod or a patch has none
        private var hasCannula: Bool {
            state.pumpExpiresAtDate == nil && !state.pumpName.contains("Omni") && !state.pumpName.contains("Medtrum")
        }

        private var tileTitles: [String] {
            [
                NSLocalizedString("Food", comment: ""),
                NSLocalizedString("Insulin", comment: ""),
                NSLocalizedString("Reservoir", comment: "Home tile"),
                NSLocalizedString(state.pumpExpiresAtDate == nil ? "Battery" : "Time left", comment: "")
            ]
        }

        private func part(_ value: Decimal, of whole: Decimal) -> Double {
            Double(truncating: value as NSNumber) / max(Double(truncating: whole as NSNumber), 1)
        }

        private var needsConnection: Bool {
            guard let pumpManager = state.deviceDataManager.pumpManager else { return false }
            return !pumpManager.isOnboarded
        }

        private func openPump() {
            if state.pumpDisplayState != nil {
                state.setupPump = true
            }
        }

        var tempBasalString: String {
            guard let tempRate = state.tempRate else {
                return "?" + NSLocalizedString(" U/hr", comment: "Unit per hour with space")
            }
            let rateString = numberFormatter.string(from: tempRate as NSNumber) ?? "0"
            var manualBasalString = ""

            if state.apsManager.isManualTempBasal {
                manualBasalString = NSLocalizedString(
                    " Manual",
                    comment: "Manual Temp basal"
                )
            }
            return rateString + NSLocalizedString(" U/hr", comment: "Unit per hour with space") + manualBasalString
        }

        private var eventualText: String {
            guard let eventual = state.eventualBG else { return "?" }
            return state.data.units == .mmolL ?
                HomeFormat.text(eventual.asMmolL, HomeFormat.one) : "\(eventual)"
        }

        /// Under the tiles: basal, ISF, expected glucose and the profile are always there.
        /// Above them the running bolus or a pump which does not work.
        private var statusRow: some View {
            VStack(spacing: 10) {
                if showsBolusCard {
                    bolusCard
                } else if needsConnection || state.pumpSuspended {
                    problemRow
                }
                infoRow
            }
        }

        private var showsBolusCard: Bool {
            state.bolusStop != nil || (state.bolusProgress != nil && state.bolusAmount != nil)
        }

        /// A new bolus is more important than how the last one ended
        @ViewBuilder private var bolusCard: some View {
            if let stop = state.bolusStop, stop.isOpen || state.bolusProgress == nil {
                HomeBolusStopCard(stop: stop, stopAgain: { state.cancelBolus() }, seen: { state.dismissBolusStop() })
            } else if let progress = state.bolusProgress, let amount = state.bolusAmount {
                HomeBolusCard(progress: progress, amount: amount) { state.cancelBolus() }
            }
        }

        private var problemRow: some View {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(theme.low)
                Text(needsConnection ? "Re-connect pump!" : "Pump suspended")
                    .font(.system(size: 16.5, weight: .bold))
                    .foregroundStyle(theme.lowText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 6)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .glassCard(20, tint: theme.low, strength: 0.34)
            .contentShape(Rectangle())
            .onTapGesture { openPump() }
        }

        /// The same three values are always at the same place. An active profile has a row of its own above them.
        private var infoRow: some View {
            VStack(spacing: 8) {
                if let row = activeRow { row }
                tempBasalRow
                HStack(alignment: .top, spacing: 8) {
                    column(
                        NSLocalizedString("Basal", comment: ""), tempBasalString, theme.insulinText, .leading
                    )
                    column("ISF", "÷ " + ratioText, theme.ratio, .center)
                    column(
                        NSLocalizedString("Expected", comment: ""), eventualText, theme.label, .trailing
                    )
                }
                .padding(.horizontal, 8)
            }
            .padding(8)
            .glassCard(18)
            .contentShape(Rectangle())
            // The history of the ratio opens from the whole line
            .onTapGesture { openRatioHistory() }
        }

        private func column(_ title: String, _ value: String, _ color: Color, _ alignment: HorizontalAlignment) -> some View {
            VStack(alignment: alignment, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(theme.secondary)
                Text(value).font(.system(size: 16.5, weight: .bold)).foregroundStyle(color)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
        }

        private var ratioText: String {
            HomeFormat.text(state.data.suggestion?.sensitivityRatio ?? 1, HomeFormat.two)
        }

        private func openRatioHistory() {
            if (state.autoisf && !disabled()) || enabled() {
                displayAutoHistory.toggle()
            } else {
                displayDynamicHistory.toggle()
            }
        }

        /// The active profile, or else the temporary target
        private var activeRow: AnyView? {
            if let override = fetchedPercent.first, override.enabled {
                return profileRow(
                    systemImage: ActionSymbol.profile,
                    text: profileText(override),
                    combined: fetchedProfiles.contains { $0.id == override.succeeding } && override.succeeding != nil,
                    color: theme.profile,
                    textColor: theme.profileText,
                    end: overrideEnd(override),
                    showsTime: true
                ) { state.showModal(for: .overrideProfilesConfig) }.asAny()
            }
            if let target = state.tempTarget {
                return profileRow(
                    systemImage: ActionSymbol.target,
                    text: target.displayNameWithEndTime,
                    combined: false,
                    color: theme.inRange,
                    textColor: theme.inRangeText,
                    end: nil,
                    showsTime: false
                ) { state.showModal(for: .addTempTarget) }.asAny()
            }
            return nil
        }

        /// Only with an open loop: a closed one changes the temp basal all the time
        @ViewBuilder private var tempBasalRow: some View {
            if !state.closedLoop, !state.pumpSuspended, state.tempRate != nil, let end = state.tempBasalEnd {
                TimelineView(.everyMinute) { timeline in
                    if end > timeline.date {
                        profileRow(
                            systemImage: "clock",
                            text: NSLocalizedString("Temp Basal", comment: "") + " " + tempBasalString,
                            combined: false,
                            color: theme.insulin,
                            textColor: theme.insulinText,
                            end: end,
                            showsTime: true
                        ) { state.showModal(for: .manualTempBasal) }
                    }
                }
            }
        }

        private func overrideEnd(_ override: Override) -> Date? {
            let minutes = Double(truncating: override.duration ?? 0)
            guard !override.indefinite, minutes > 0, let start = override.date else { return nil }
            return start.addingTimeInterval(minutes * 60)
        }

        private func profileRow(
            systemImage: String,
            text: String,
            combined: Bool,
            color: Color,
            textColor: Color,
            end: Date?,
            showsTime: Bool,
            action: @escaping () -> Void
        ) -> some View {
            Button(action: action) {
                HStack(spacing: 7) {
                    ActionPicture(name: systemImage, fontSize: 15).foregroundStyle(textColor)
                    Text(text)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(theme.label)
                        .layoutPriority(1)
                    if combined {
                        Image(systemName: "person.2.fill").font(.system(size: 12)).foregroundStyle(textColor)
                    }
                    Spacer(minLength: 6)
                    if showsTime {
                        TimelineView(.everyMinute) { timeline in
                            Text(timeLeft(end, timeline.date))
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(textColor)
                        }
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 13)
                .frame(maxWidth: .infinity, minHeight: 36)
                .glassCapsule(tint: color, strength: 0.34)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }

        private func timeLeft(_ end: Date?, _ now: Date) -> String {
            guard let end else { return NSLocalizedString("no end", comment: "An override without an end") }
            let minutes = max(Int((end.timeIntervalSince(now) / 60).rounded(.up)), 0)
            let hour = " " + NSLocalizedString("h", comment: "abbreviation for hours")
            let minute = " " + NSLocalizedString("min", comment: "Short form for minutes")
            let time = minutes >= 60 ?
                "\(minutes / 60)" + hour + (minutes % 60 > 0 ? " \(minutes % 60)" + minute : "") :
                "\(minutes)" + minute
            return NSLocalizedString("left", comment: "Before the time that is left") + " " + time
        }

        private func profileText(_ override: Override) -> String {
            let percent = HomeFormat.text(Decimal(override.percentage), HomeFormat.whole) + "%"
            if override.isPreset {
                // Hypo Treatment is not actually a preset
                guard let profile = fetchedProfiles.first(where: { $0.id == override.id }) else {
                    return NSLocalizedString("Hypo", comment: "Short name of the hypo treatment profile")
                }
                if let name = profile.name, name != "EMPTY", !name.isEmpty, name != "\u{0022}\u{0022}" {
                    return name + (override.percentage != 100 && !name.contains(percent) ? " " + percent : "")
                }
            }
            if override.percentage != 100 { return percent }
            if override.smbIsOff {
                // switched off all the time, or only in chosen hours
                return !override.smbIsAlwaysOff ?
                    NSLocalizedString("No ", comment: "No as in no SMBs") + "SMB" :
                    NSLocalizedString("SMB schedule", comment: "SMBs are off in chosen hours")
            }
            return NSLocalizedString("Override", comment: "")
        }

        var mainChart: some View {
            ZStack {
                if state.animatedBackground {
                    SpriteView(scene: spriteScene, options: [.allowsTransparency])
                        .ignoresSafeArea()
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                }
                MainChartView(data: state.data, triggerUpdate: $triggerUpdate)
            }
            .contentShape(Rectangle())
            .modal(for: .dataTable, from: self)
        }

        private func chartCard(_ geo: GeometryProxy) -> some View {
            VStack(spacing: 10) {
                GlassSegmentsFirst(
                    items: [2, 4, 6, 12, 24].map { ($0, "\($0) " + NSLocalizedString("h", comment: "abbreviation for hours")) },
                    selection: state.hours,
                    // The chart is drawn when the button has arrived, or it stops the button half way
                    wait: 0.3,
                    select: { state.hours = $0 }
                )
                .contextMenu {
                    ForEach([3, 9], id: \.self) { value in
                        Button("\(value) " + NSLocalizedString("hours", comment: "")) { state.hours = value }
                    }
                    Button("UI/UX Settings") { state.showModal(for: .uiConfig) }
                }

                mainChart
                    .frame(height: max(300, (geo.size.height + geo.safeAreaInsets.top) * 0.37))

                ChartLegend(data: state.data)
            }
            .padding(12)
            .glassCard()
        }

        private var todayCard: some View {
            HomeTodayCard(
                readings: state.readings,
                low: state.data.lowGlucose,
                high: state.data.highGlucose,
                loops: state.loopStatistics.0,
                loopReadings: state.loopStatistics.1,
                loopPercent: state.loopStatistics.2,
                interval: state.loopStatistics.3,
                failedLoops: state.failedLoops,
                openReport: openReport
            )
            .modifier(HomeBusyBlur(isOn: animateTIRView))
            .overlay { if animateTIRView { animation.asAny() } }
            .onTapGesture(perform: openReport)
        }

        private func openReport() {
            timeIsNowTIR()
            state.showModal(for: .statistics)
        }

        private var insulinCard: some View {
            HomeInsulinCard(
                negativeMinutes: state.neg,
                comparedToYesterday: state.tddChange,
                comparedToAverage: state.tddAverage,
                yesterday: state.tddYesterday,
                twoDaysAgo: state.tdd2DaysAgo,
                threeDaysAgo: state.tdd3DaysAgo,
                average: state.tddActualAverage
            )
        }

        private var mealsCard: some View {
            HomeMealsCard(
                meals: state.mealData,
                individual: state.individual,
                interval: state.selectedMealInterval
            ) { interval in
                state.selectedMealInterval = interval
                state.setupMeals()
            }
        }

        /// The small header, when the large one is scrolled away. A running bolus can always be stopped.
        /// The header is always there and only becomes visible: to build it in the middle of a scroll costs frames.
        private func pinnedHeader(_ zone: Int) -> some View {
            let bolusIsPinned = zone > 1 && showsBolusCard
            let glucoseIsPinned = zone > 0 && !state.skipGlucoseChart
            let isPinned = bolusIsPinned || glucoseIsPinned

            return ZStack(alignment: .top) {
                if !state.skipGlucoseChart || bolusIsPinned {
                    pinnedCards(showsBolus: bolusIsPinned)
                        .opacity(isPinned ? 1 : 0)
                        .allowsHitTesting(isPinned)
                        .accessibilityHidden(!isPinned)
                }
                if !isPinned, scrollZone.isScrolled { topShade }
            }
        }

        private func pinnedCards(showsBolus: Bool) -> some View {
            VStack(spacing: 8) {
                if !state.skipGlucoseChart { smallHeader }
                if showsBolus { bolusCard }
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background {
                LinearGradient(
                    stops: [
                        .init(color: theme.page, location: 0),
                        .init(color: theme.page.opacity(0.92), location: 0.75),
                        .init(color: theme.page.opacity(0), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea(edges: .top)
            }
        }

        /// Under the clock and the battery, so the cards don't run through them
        private var topShade: some View {
            LinearGradient(
                stops: [
                    .init(color: theme.page, location: 0),
                    .init(color: theme.page.opacity(0.94), location: 0.8),
                    .init(color: theme.page.opacity(0), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .top)
            .frame(height: 8)
            .allowsHitTesting(false)
            .transition(.opacity)
        }

        private var smallHeader: some View {
            VStack(spacing: 0) {
                smallHeaderRow
                HomeMiniChart(
                    points: state.data.glucose.compactMap { reading in
                        reading.glucose.map { HomeMiniChart.Point(date: reading.dateString, glucose: $0) }
                    },
                    low: state.data.lowGlucose,
                    high: state.data.highGlucose
                )
                .equatable()
                .frame(height: 34)
                .padding(.bottom, 10)
            }
            .padding(.horizontal, 18)
            .glassCard(25, tint: theme.dark ? nil : .white, strength: 0.7)
        }

        private var smallHeaderRow: some View {
            ZStack {
                HStack {
                    loopGestures(loopStatus.frame(minHeight: 50).contentShape(Rectangle()))
                    Spacer()
                    Text(verbatim: iobAndCob)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(theme.label)
                }
                glucoseGestures(
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(glucose.text)
                            .font(.system(size: 27, weight: .bold))
                            .foregroundStyle(glucose.color(theme))
                        if let delta = glucose.deltaText {
                            Text(delta).font(.system(size: 15, weight: .semibold)).foregroundStyle(theme.secondary)
                        }
                    }
                    .monospacedDigit()
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                )
            }
            .lineLimit(1)
        }

        private var iobAndCob: String {
            let iob = state.data.iob.map { HomeFormat.text($0, HomeFormat.one) } ?? "?"
            let cob = state.data.suggestion?.cob.map { HomeFormat.text($0, HomeFormat.whole) } ?? "?"
            return iob + NSLocalizedString(" U", comment: "Insulin unit") + " · " + cob +
                NSLocalizedString(" g", comment: "gram of carbs")
        }

        private func enabled() -> Bool {
            guard let or = fetchedPercent.first, or.enabled else { return false }
            guard let aisf = fetchedAISF.first(where: { $0.id == or.id }) else { return false }
            return aisf.autoisf
        }

        private func disabled() -> Bool {
            guard let or = fetchedPercent.first, or.enabled else { return false }
            guard let aisf = fetchedAISF.first(where: { $0.id == or.id }) else { return false }
            return !aisf.autoisf
        }

        private var animateTIRView: Bool {
            -1 * animateTIR.timeIntervalSinceNow < 1.5
        }

        private func timeIsNowTIR() {
            animateTIR = Date.now
        }

        private var animation: any View {
            ActivityIndicator(isAnimating: .constant(true), style: .large)
        }

        private func mainContent(_ geo: GeometryProxy) -> some View {
            ScrollView {
                VStack(spacing: 10) {
                    versionBanner
                    header
                    tiles
                    if showsCannula, hasCannula {
                        HomeCannulaCard { withAnimation(.snappy(duration: 0.25)) { showsCannula = false } }
                            .transition(.opacity)
                    }
                    statusRow
                    chartCard(geo)

                    if !state.readings.isEmpty { todayCard }

                    if state.carbData > 0 {
                        HomeActiveCard(kind: .carbs, data: state.iobData, current: state.data.suggestion?.cob)
                    }
                    if !state.iobData.isEmpty {
                        HomeActiveCard(kind: .insulin, data: state.iobData, current: state.data.iob)
                    }

                    // Numbers, bars and three glass surfaces: moved as one finished picture
                    insulinCard
                        .environment(\.flatGlass, false)
                        .finishedPicture(room: 18)
                    mealsCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                // Only a zone is reported, so the view is not rebuilt for every scrolled point.
                .onGeometryChange(for: Int.self) { proxy in
                    HomeScrollZone.band(proxy.frame(in: .named("HomeScrollView")).minY)
                } action: { band in
                    scrollZone.move(to: band)
                }
            }
            .environment(\.flatGlass, true)
            .scrollIndicators(.hidden)
            .coordinateSpace(name: "HomeScrollView")
            .overlay(alignment: .top) {
                HomeZoneReader(zone: scrollZone) { pinnedHeader($0) }
            }
            .background { GlassPage(kind: .home) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }

        var body: some View {
            GeometryReader { geo in
                actionBarLayout(
                    for: mainContent(geo),
                    isOverride: fetchedPercent.first?.enabled ?? false,
                    isTarget: state.tempTarget != nil,
                    free: geo.safeAreaInsets.bottom
                )
                .onChange(of: storedVersionChecks.first?.date) {
                    state.refreshVersionNotice()
                }
                .onChange(of: scenePhase) {
                    switch scenePhase {
                    case .active:
                        state.startTimer()
                        checkBuildExpiration()
                        state.refreshVersionNotice()
                    case .background,
                         .inactive:
                        state.stopTimer()
                    default:
                        break
                    }
                }
            }
            .onAppear {
                RptCannula.shared.refresh(resolver)
                checkBuildExpiration()
                // After the expiration check, so the chained alert binding below sees it first.
                state.refreshVersionNotice()
            }
            .alert(
                BuildExpirationManager.shared.alertTitle,
                isPresented: $showExpirationAlert
            ) {
                Button("OK", role: .cancel) {}
                Button("More Info") {
                    if let url = URL(string: "https://github.com/Artificial-Pancreas/iAPS/releases") {
                        UIApplication.shared.open(url)
                    }
                }
            } message: {
                Text(BuildExpirationManager.shared.alertMessage)
            }
            .alert(
                NSLocalizedString("Update available", comment: "Title of the newer-release alert on Home"),
                // Held back while the build-expiration alert is up: two alerts flagged in the same
                // cycle would leave one unpresented with its binding still true. Once the expiration
                // alert is dismissed this binding turns true and the version alert follows.
                isPresented: Binding(
                    get: { state.showVersionAlert && !showExpirationAlert },
                    // Acknowledged only by the buttons: SwiftUI also writes false when it tears the alert
                    // down because the getter turned false, and that must not count as seen.
                    set: { _ in }
                )
            ) {
                Button(NSLocalizedString("Later", comment: "Dismiss the newer-release alert"), role: .cancel) {
                    state.acknowledgeVersionAlert()
                }
                Button(NSLocalizedString("What's new", comment: "Open the release highlights page")) {
                    state.acknowledgeVersionAlert()
                    // The page leads with the releases this build has not run yet.
                    var components = URLComponents(string: "https://open-iaps.app/whats-new")
                    components?.queryItems = [URLQueryItem(name: "from", value: state.versionNumber)]
                    if let url = components?.url {
                        UIApplication.shared.open(url)
                    }
                }
            } message: {
                Text(String(
                    format: NSLocalizedString(
                        "iAPS %@ is available. You are running %@. Releases carry dosing and safety fixes; see what changed before you update.",
                        comment: "Body of the newer-release alert, %1$@ new version, %2$@ running version"
                    ),
                    state.newerVersion ?? "", state.versionNumber
                ))
            }
            .navigationTitle("Home")
            .navigationBarHidden(true)
            .ignoresSafeArea(.keyboard)
            .sheet(isPresented: $displayAutoHistory) {
                AutoISFHistoryView(units: state.data.units)
                    .environment(\.colorScheme, colorScheme)
            }
            .sheet(isPresented: $displayDynamicHistory) {
                DynamicHistoryView(units: state.data.units)
                    .environment(\.colorScheme, colorScheme)
            }
            .popup(isPresented: state.isStatusPopupPresented, alignment: .bottom, direction: .bottom) {
                popup
                    .padding()
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.popUpGray)
                    )
                    .onTapGesture {
                        state.isStatusPopupPresented = false
                    }
                    .gesture(
                        DragGesture(minimumDistance: 10, coordinateSpace: .local)
                            .onEnded { value in
                                if value.translation.height < 0 {
                                    state.isStatusPopupPresented = false
                                }
                            }
                    )
            }
        }

        /// A thin strip under the header while a newer release is published: tap to open
        /// Settings (where the version line lives), × to hide it until the next release.
        @ViewBuilder private var versionBanner: some View {
            if state.showVersionBanner, let newer = state.newerVersion {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.circle.fill")
                    Text(String(
                        format: NSLocalizedString(
                            "iAPS %@ is available. You are running %@.",
                            comment: "Home banner, %1$@ new version, %2$@ running version"
                        ),
                        newer, state.versionNumber
                    ))
                        .font(.footnote)
                        .lineLimit(2)
                    Spacer()
                    Button { state.dismissVersionBanner() } label: {
                        Image(systemName: "xmark").font(.footnote.bold())
                    }
                    .accessibilityLabel(NSLocalizedString("Dismiss", comment: "Hide the newer-release banner"))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundColor(.white)
                .glassCard(16, tint: .orange, strength: 0.9)
                .contentShape(Rectangle())
                .onTapGesture { state.showModal(for: .settings) }
            }
        }

        private func checkBuildExpiration() {
            let manager = BuildExpirationManager.shared
            guard manager.shouldShowAlert else { return }
            manager.markAlertShown()
            showExpirationAlert = true
        }

        private var popup: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(state.statusTitle).font(.suggestionHeadline).foregroundColor(.white)
                    .padding(.bottom, 4)
                if let suggestion = state.data.suggestion {
                    TagCloudView(tags: suggestion.reasonParts).animation(.none, value: false)

                    Text(suggestion.reasonConclusion.capitalizingFirstLetter()).font(.suggestionSmallParts)
                        .foregroundColor(.white)
                } else {
                    Text("No suggestion found").font(.suggestionHeadline).foregroundColor(.white)
                }
                if let errorMessage = state.errorMessage, let date = state.errorDate {
                    Text(NSLocalizedString("Status at", comment: "") + " " + dateFormatter.string(from: date))
                        .foregroundColor(.white)
                        .font(.suggestionError)
                        .padding(.bottom, 4)
                        .padding(.top, 8)
                    Text(errorMessage).font(.suggestionError).fontWeight(.semibold).foregroundColor(.orange)
                } else if let suggestion = state.data.suggestion, (suggestion.bg ?? 100) == 400 {
                    Text("Invalid CGM reading (HIGH).").font(.suggestionError).bold().foregroundColor(.loopRed).padding(.top, 8)
                    Text("SMBs and High Temps Disabled.").font(.suggestionParts).foregroundColor(.white).padding(.bottom, 4)
                }
            }
        }

        // Tab bar buttons
        @ViewBuilder private func actionBarLayout<Content: View>(
            for content: Content,
            isOverride: Bool,
            isTarget: Bool,
            free: CGFloat
        ) -> some View {
            if #available(iOS 27.1, *) {
                ToolbarEdgeActionBarLayout(
                    content: content,
                    verticalBar: { verticalActionBar(isOverride: isOverride, isTarget: isTarget) },
                    bottomBar: { bottomActionBar(isOverride: isOverride, isTarget: isTarget, free: free) }
                )
            } else {
                content
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        bottomActionBar(isOverride: isOverride, isTarget: isTarget, free: free)
                    }
            }
        }

        private func verticalActionBar(isOverride: Bool, isTarget: Bool) -> some View {
            VStack(spacing: 20) {
                actionBarItems(isOverride: isOverride, isTarget: isTarget)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .background(.bar, in: RoundedRectangle(cornerRadius: 16))
        }

        private func bottomActionBar(isOverride: Bool, isTarget: Bool, free: CGFloat) -> some View {
            // With an open loop there are six buttons, which need a gap of their own
            HStack(spacing: state.allowManualTemp ? 6 : 0) {
                actionBarItems(isOverride: isOverride, isTarget: isTarget)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, state.allowManualTemp ? 8 : 5)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity)
            // Solid bar under the cards, always visible.
            .background { theme.bar.ignoresSafeArea(edges: .bottom) }
            .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 0.6) }
            .offset(y: barShift(free))
        }

        /// The buttons stand 18 points above the edge of the screen, just over the line of the iPhone. Only the picture
        /// moves down, by what the system keeps free there. Never ask the window for it here: in build 55 that was done
        /// while the screen was drawn, and the home screen stopped following its values.
        private func barShift(_ free: CGFloat) -> CGFloat { max(0, free - 14) }

        /// A coloured button with a white symbol and its name, like the buttons of the watch. What is running has
        /// a ring around its button. In the vertical bar there is place only for the symbol.
        private func tab<Symbol: View>(
            _ title: LocalizedStringKey,
            color: Color,
            active: Bool = false,
            action: @escaping () -> Void,
            @ViewBuilder symbol: () -> Symbol
        ) -> some View {
            let picture = symbol()
            return Button(action: action) {
                Group {
                    if usesBottomBar {
                        VStack(spacing: 3) {
                            picture
                            Text(title)
                                .font(.system(size: state.allowManualTemp ? 11 : 12, weight: .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .padding(.horizontal, state.allowManualTemp ? 2 : 3)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: 62)
                        .frame(height: state.allowManualTemp ? 51 : 56)
                        .background { tile(color, active: active) }
                    } else {
                        picture
                            .foregroundStyle(.primary)
                            .frame(width: 46, height: 30)
                            .background { Capsule().fill(Color.primary.opacity(active ? 0.18 : 0)) }
                    }
                }
                .frame(maxWidth: usesBottomBar ? .infinity : 46)
                .contentShape(Rectangle())
            }
        }

        private func tile(_ color: Color, active: Bool) -> some View {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            return shape
                .fill(color)
                .overlay {
                    shape.fill(LinearGradient(
                        stops: [.init(color: .white.opacity(0.22), location: 0), .init(color: .clear, location: 0.47)],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                }
                .shadow(color: .black.opacity(active ? 0 : 0.13), radius: 1, y: 1)
                .overlay {
                    if active {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(color, lineWidth: 2)
                            .padding(-4)
                            .shadow(color: color.opacity(0.6), radius: 5)
                    }
                }
        }

        private func symbol(_ systemName: String) -> some View {
            let size: CGFloat = usesBottomBar ? (state.allowManualTemp ? 26 : 28) : 23
            return ActionPicture(name: systemName)
                .fontWeight(usesBottomBar ? .semibold : .medium)
                .frame(width: size, height: size)
        }

        private func carbTabItem() -> some View {
            tab("Meal", color: ActionColor.food) { showAddCarbs(mode: .meal) } symbol: {
                symbol(ActionSymbol.food)
                    .overlay(alignment: .topTrailing) {
                        carbRequirementBadge.offset(x: usesBottomBar ? 22 : 14, y: usesBottomBar ? -11 : -7)
                    }
            }
            .contextMenu {
                carbModeButton("Meal Presets", systemImage: "menucard", mode: .presets)
                carbModeButton("Barcode", systemImage: "barcode.viewfinder", mode: .barcode)
                if state.ai {
                    carbModeButton("AI Image Analysis", systemImage: "photo.badge.magnifyingglass", mode: .image)
                    carbModeButton("Voice Input", systemImage: "mic.fill", mode: .voice)
                }
                carbModeButton("Add Meal", systemImage: "birthday.cake", mode: .meal)
            }
        }

        @ViewBuilder private var carbRequirementBadge: some View {
            if let carbsReq = state.carbsRequired {
                Text(numberFormatter.string(from: carbsReq as NSNumber) ?? "")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .fixedSize()
                    .padding(.horizontal, 5)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(Capsule().fill(Color.red))
            }
        }

        private func bolusTabItem() -> some View {
            let bolusInProgress = state.bolusProgress != nil

            return tab("Bolus", color: ActionColor.bolus, active: bolusInProgress) {
                if bolusInProgress {
                    showBolusActiveAlert = true
                } else {
                    state.showModal(for: .bolus(waitForSuggestion: state.useCalc, fetch: false))
                }
            } symbol: {
                symbol(ActionSymbol.bolus)
            }
            .confirmationDialog("Bolus already in Progress", isPresented: $showBolusActiveAlert) {
                Button("Bolus already in Progress!", role: .destructive) {
                    showBolusActiveAlert = false
                }
            }
        }

        private func manualTempTabItem() -> some View {
            tab("Temp", color: ActionColor.bolus) {
                state.showModal(for: .manualTempBasal)
            } symbol: {
                // This button is only there with an open loop, so it has the size of the six
                Image("bolus1")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: usesBottomBar ? 26 : 22, height: usesBottomBar ? 26 : 22)
            }
        }

        private func profileTabItem(isOverride: Bool) -> some View {
            tab("Profile", color: ActionColor.profile, active: isOverride) {
                if isOverride {
                    showCancelAlert.toggle()
                } else {
                    state.showModal(for: .overrideProfilesConfig)
                }
            } symbol: {
                symbol(ActionSymbol.profile)
            }
            .confirmationDialog("Cancel Profile Override", isPresented: $showCancelAlert) {
                Button("Cancel Profile Override", role: .destructive) {
                    state.cancelProfile()
                    triggerUpdate.toggle()
                }
            }
            // Give the long press precedence over the button's normal tap action.
            .highPriorityGesture(
                LongPressGesture()
                    .onEnded { _ in
                        state.showModal(for: .overrideProfilesConfig)
                    }
            )
        }

        private func tempTargetTabItem(isTarget: Bool) -> some View {
            tab("Target", color: ActionColor.target, active: isTarget) {
                if isTarget {
                    showCancelTTAlert.toggle()
                } else {
                    state.showModal(for: .addTempTarget)
                }
            } symbol: {
                symbol(ActionSymbol.target)
            }
            .confirmationDialog("Cancel Temporary Target", isPresented: $showCancelTTAlert) {
                Button("Cancel Temporary Target", role: .destructive) {
                    state.cancelTempTarget()
                }
            }
            // As for the profile: the long press comes before the tap of the button
            .highPriorityGesture(
                LongPressGesture().onEnded { _ in state.showModal(for: .addTempTarget) }
            )
        }

        private func settingsTabItem() -> some View {
            tab("More", color: ActionColor.settings) {
                state.showModal(for: .settings)
            } symbol: {
                symbol(ActionSymbol.settings)
            }
        }

        private func showAddCarbs(mode: MealMode.Mode) {
            state.showModal(for: .addCarbs(editMode: false, override: false, mode: mode))
        }

        private func carbModeButton(_ title: String, systemImage: String, mode: MealMode.Mode) -> some View {
            Button { showAddCarbs(mode: mode) } label: {
                Label(title, systemImage: systemImage)
            }
        }

        @ViewBuilder private func actionBarItems(isOverride: Bool, isTarget: Bool) -> some View {
            if state.carbButton {
                carbTabItem()
                    .accessibilityLabel("Add Carbs")
            }

            bolusTabItem()
                .accessibilityLabel(state.bolusProgress == nil ? "Bolus" : "Bolus in Progress")

            if state.allowManualTemp {
                manualTempTabItem()
                    .accessibilityLabel("Manual Temporary Basal")
            }

            if state.profileButton {
                profileTabItem(isOverride: isOverride)
                    .accessibilityLabel(isOverride ? "Cancel Profile Override" : "Profile Override")
            }

            if state.useTargetButton {
                tempTargetTabItem(isTarget: isTarget)
                    .accessibilityLabel(isTarget ? "Cancel Temporary Target" : "Temporary Target")
            }

            settingsTabItem()
                .accessibilityLabel("Settings")
        }
    }
}

/// How far the home screen is scrolled. Between two limits nothing changes, so the header can't flicker.
final class HomeScrollZone: ObservableObject {
    /// 0: the top is seen, 1: the glucose is scrolled away, 2: the bolus card too
    @Published private(set) var value = 0
    @Published private(set) var isScrolled = false

    static func band(_ position: CGFloat) -> Int {
        if position < -240 { return 5 }
        if position < -205 { return 4 }
        if position < -140 { return 3 }
        if position < -110 { return 2 }
        return position < -12 ? 1 : 0
    }

    func move(to band: Int) {
        let next: Int
        switch band {
        case 5: next = 2
        case 4: next = max(value, 1)
        case 3: next = 1
        case 2: next = min(value, 1)
        default: next = 0
        }
        guard next != value || isScrolled != (band > 0) else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            if next != value { value = next }
            if isScrolled != (band > 0) { isScrolled = band > 0 }
        }
    }
}

private struct HomeZoneReader<Content: View>: View {
    @ObservedObject var zone: HomeScrollZone
    @ViewBuilder let content: (Int) -> Content

    var body: some View { content(zone.value) }
}

/// No blur at all while nothing is loading
private struct HomeBusyBlur: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        if isOn { content.blur(radius: 2) } else { content }
    }
}
