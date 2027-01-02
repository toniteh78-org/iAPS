import ActivityKit
import Foundation
import Swinject
import UIKit

extension LiveActivityAttributes.ContentState {
    static func formatGlucose(_ value: Int, mmol: Bool, forceSign: Bool) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        if mmol {
            formatter.minimumFractionDigits = 1
            formatter.maximumFractionDigits = 1
        }
        if forceSign {
            formatter.positivePrefix = formatter.plusSign
        }
        formatter.roundingMode = .halfUp

        return formatter
            .string(from: mmol ? value.asMmolL as NSNumber : NSNumber(value: value)) ?? ""
    }

    static func formatter(_ string: NSNumber) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        return formatter.string(from: string) ?? ""
    }

    static func carbFormatter(_ string: NSNumber) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: string) ?? ""
    }

    init?(
        new bg: Readings?,
        prev: Readings?,
        mmol: Bool,
        suggestion: Suggestion,
        iob: Decimal?,
        loopDate: Date,
        readings: [Readings]?,
        predictions: Predictions?,
        showChart: Bool,
        watchChart: Bool,
        watchPredictions: Bool,
        watchDelta: Bool,
        watchEventual: Bool,
        chartLowThreshold: Int,
        chartHighThreshold: Int,
        transparency: Double,
        strip: LiveActivityAttributes.Strip?
    ) {
        guard let glucose = bg?.glucose else {
            return nil
        }

        let formattedBG = Self.formatGlucose(Int(glucose), mmol: mmol, forceSign: false)
        let trendString = bg?.direction
        let change = Self.formatGlucose(Int((bg?.glucose ?? 0) - (prev?.glucose ?? 0)), mmol: mmol, forceSign: true)
        let cobString = Self.carbFormatter((suggestion.cob ?? 0) as NSNumber)
        let iobString = Self.formatter((iob ?? 0) as NSNumber)
        let eventual = Self.formatGlucose(suggestion.eventualBG ?? 100, mmol: mmol, forceSign: false)
        let mmol = mmol

        let activityPredictions: LiveActivityAttributes.ActivityPredictions?
        if let predictions = predictions, let bgDate = bg?.date {
            func createPoints(from values: [Int]?) -> LiveActivityAttributes.ValueSeries? {
                let prefixToTake = 24
                if let values = values {
                    let dates = values.dropFirst().indices.prefix(prefixToTake).map {
                        bgDate.addingTimeInterval(TimeInterval($0 * 5 * 60))
                    }
                    let clampedValues = values.dropFirst().prefix(prefixToTake).map { Int16(clamping: $0) }
                    return LiveActivityAttributes.ValueSeries(dates: dates, values: clampedValues)
                } else {
                    return nil
                }
            }

            let converted = LiveActivityAttributes.ActivityPredictions(
                iob: createPoints(from: predictions.iob),
                zt: createPoints(from: predictions.zt),
                cob: createPoints(from: predictions.cob),
                uam: createPoints(from: predictions.uam)
            )
            activityPredictions = converted
        } else {
            activityPredictions = nil
        }

        let preparedReadings: LiveActivityAttributes.ValueSeries? = {
            guard let readings else { return nil }
            let validReadings = readings.compactMap { reading -> (Date, Int16)? in
                guard let date = reading.date else { return nil }
                return (date, reading.glucose)
            }

            let dates = validReadings.map(\.0)
            let values = validReadings.map(\.1)

            return LiveActivityAttributes.ValueSeries(dates: dates, values: values)
        }()

        self.init(
            bg: formattedBG,
            direction: trendString,
            change: change,
            date: bg?.date ?? Date.now,
            iob: iobString,
            cob: cobString,
            loopDate: loopDate,
            eventual: eventual,
            mmol: mmol,
            readings: preparedReadings,
            predictions: activityPredictions,
            showChart: showChart,
            watchChart: watchChart,
            watchPredictions: watchPredictions,
            watchDelta: watchDelta,
            watchEventual: watchEventual,
            chartLowThreshold: Int16(clamping: chartLowThreshold),
            chartHighThreshold: Int16(clamping: chartHighThreshold),
            glucose: glucose,
            transparency: transparency,
            strip: strip
        )
    }
}

private struct ActiveActivity {
    let activity: Activity<LiveActivityAttributes>
    let startDate: Date

    /// iOS still shows this activity, so it can be updated from the background
    var isVisible: Bool {
        activity.activityState == .active || activity.activityState == .stale
    }

    /// Also the limit for an activity which iOS calls active although it is no longer on the screen
    static let hour: TimeInterval = 60 * 60
    static let fewMinutes: TimeInterval = 5 * 60

    func needsRecreation(after age: TimeInterval = ActiveActivity.hour) -> Bool {
        switch activity.activityState {
        case .dismissed,
             .ended,
             .stale:
            return true
        case .active: break
        @unknown default:
            return true
        }

        return -startDate.timeIntervalSinceNow > age
    }
}

final class LiveActivityBridge: Injectable, ObservableObject, SettingsObserver {
    @Injected() private var settingsManager: SettingsManager!
    @Injected() private var storage: FileStorage!
    @Injected() private var broadcaster: Broadcaster!

    private let coreDataStorage = CoreDataStorage()

    private let activityAuthorizationInfo = ActivityAuthorizationInfo()
    @Published private(set) var systemEnabled: Bool

    private var settings: FreeAPSSettings {
        settingsManager.settings
    }

    private var knownSettings: FreeAPSSettings?

    private var currentActivity: ActiveActivity?
    /// the updates run one after the other, so two of them can never end each other's activity
    @MainActor private var pending: Task<Void, Never>?
    private var latestGlucose: Readings?
    private var loopDate: Date?
    private var suggestion: Suggestion?
    private var iob: Decimal?

    init(resolver: Resolver) {
        systemEnabled = activityAuthorizationInfo.areActivitiesEnabled

        injectServices(resolver)
        broadcaster.register(SuggestionObserver.self, observer: self)
        broadcaster.register(EnactedSuggestionObserver.self, observer: self)
        broadcaster.register(PumpHistoryObserver.self, observer: self)

        Foundation.NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { _ in
            self.forceActivityUpdate()
        }

        Foundation.NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { _ in
            // iOS does not tell when the island was swiped away, so opening the app always brings a new one
            self.forceActivityUpdate(olderThan: ActiveActivity.fewMinutes)
        }

        // The strip goes or comes at once, also when it was answered from a notification
        for name in [Notification.Name.cannulaDidChange, .carbsDidPostpone] {
            Foundation.NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                self.forceActivityUpdate(force: true)
            }
        }

        knownSettings = settings
        broadcaster.register(SettingsObserver.self, observer: self)

        monitorForLiveActivityAuthorizationChanges()
    }

    func settingsDidChange(_ newSettings: FreeAPSSettings) {
        if let knownSettings = self.knownSettings {
            if newSettings.useLiveActivity != knownSettings.useLiveActivity ||
                newSettings.liveActivityChart != knownSettings.liveActivityChart ||
                newSettings.liveActivityChartShowPredictions != knownSettings.liveActivityChartShowPredictions ||
                newSettings.liveActivityWatchChart != knownSettings.liveActivityWatchChart ||
                newSettings.liveActivityWatchPredictions != knownSettings.liveActivityWatchPredictions ||
                newSettings.liveActivityWatchDelta != knownSettings.liveActivityWatchDelta ||
                newSettings.liveActivityTransparency != knownSettings.liveActivityTransparency
            {
                print("live activity settings changed")
                forceActivityUpdate(force: true)
            }
        }
        knownSettings = newSettings
    }

    private func monitorForLiveActivityAuthorizationChanges() {
        Task {
            for await activityState in activityAuthorizationInfo.activityEnablementUpdates {
                if activityState != systemEnabled {
                    await MainActor.run {
                        systemEnabled = activityState
                    }
                }
            }
        }
    }

    /// creates and tries to present a new activity update from the current Suggestion values if live activities are enabled in settings
    /// Ends existing live activities if live activities are not enabled in settings
    private func forceActivityUpdate(force: Bool = false, olderThan age: TimeInterval = ActiveActivity.hour) {
        // just before app resigns active, show a new activity
        // only do this if there is no current activity or the current activity is older than 1h
        if settings.useLiveActivity {
            if force || currentActivity?.needsRecreation(after: age) ?? true,
               let suggestion = storage.retrieveFile(OpenAPS.Enact.suggested, as: Suggestion.self)
            {
                show(suggestion, loopDate: lastLoopDate(for: suggestion), olderThan: age)
            }
        } else {
            enqueue { await self.endActivity() }
        }
    }

    private func enqueue(_ work: @escaping @MainActor() async -> Void) {
        Task { @MainActor in
            let previous = self.pending
            self.pending = Task { @MainActor in
                await previous?.value
                await work()
            }
        }
    }

    /// The app is often relaunched in the background, where iOS does not allow a new activity.
    /// The one already on the lock screen is therefore taken over, instead of being ended as unknown.
    @MainActor private func adoptExistingActivity() {
        if let currentActivity {
            if currentActivity.isVisible { return }
            debug(.service, "Live activity is gone: \(currentActivity.activity.activityState)")
        }
        currentActivity = Activity<LiveActivityAttributes>.activities
            .map { ActiveActivity(activity: $0, startDate: $0.attributes.startDate) }
            .filter(\.isVisible)
            .max { $0.startDate < $1.startDate }
    }

    /// attempts to present this live activity state, creating a new activity if none exists yet
    @MainActor private func pushUpdate(
        _ state: LiveActivityAttributes.ContentState,
        olderThan age: TimeInterval = ActiveActivity.hour
    ) async {
        adoptExistingActivity()

        if let currentActivity {
            if currentActivity.needsRecreation(after: age), UIApplication.shared.applicationState == .active {
                // activity is old. The new one replaces it only when iOS has accepted it
                if await startActivity(state) { return }
            }
            await currentActivity.activity.update(content(for: state))
            await endActivities(except: currentActivity.activity.id)
        } else {
            _ = await startActivity(state)
        }
    }

    /// Starts a new activity and removes the previous ones. Leaves everything as it is if iOS refuses.
    @MainActor private func startActivity(_ state: LiveActivityAttributes.ContentState) async -> Bool {
        do {
            // always push a non-stale content as the first update
            // pushing a stale content as the first content results in the activity not being shown at all
            // we want it shown though even if it is iniially stale, as we expect new BG readings to become available soon, which should then be displayed
            let settings = self.settings
            let nonStale = ActivityContent(
                state: LiveActivityAttributes.ContentState(
                    bg: "--",
                    direction: nil,
                    change: "--",
                    date: Date.now,
                    iob: "--",
                    cob: "--",
                    loopDate: Date.now, eventual: "--", mmol: false,
                    readings: nil,
                    predictions: nil,
                    showChart: settings.liveActivityChart,
                    watchChart: settings.liveActivityWatchChart,
                    watchPredictions: settings.liveActivityWatchPredictions,
                    watchDelta: settings.liveActivityWatchDelta,
                    watchEventual: settings.liveActivityWatchEventual,
                    chartLowThreshold: Int16(clamping: (settings.low as NSDecimalNumber).intValue),
                    chartHighThreshold: Int16(clamping: (settings.high as NSDecimalNumber).intValue),
                    transparency: settings.liveActivityTransparency
                ),
                staleDate: Date.now.addingTimeInterval(60)
            )

            let activity = try Activity.request(
                attributes: LiveActivityAttributes(startDate: Date.now),
                content: nonStale,
                pushType: nil
            )

            currentActivity = ActiveActivity(activity: activity, startDate: Date.now)
            debug(.service, "Live activity started")

            // then show the actual content
            await activity.update(content(for: state))
            await endActivities(except: activity.id)
            return true
        } catch {
            debug(.service, "Live activity not started: \(error)")
            return false
        }
    }

    private func content(
        for state: LiveActivityAttributes.ContentState
    ) -> ActivityContent<LiveActivityAttributes.ContentState> {
        let encodedLength = (try? JSONEncoder().encode(state))?.count ?? 0
        // the age is counted from the glucose reading, not from the moment of the update
        let staleDate = max(
            state.date.addingTimeInterval(LiveActivityAttributes.staleInterval),
            Date.now.addingTimeInterval(5)
        )

        if encodedLength > 4 * 1024 { // size limit
            print(
                "live activity payload maximum size exceeded: \(encodedLength) bytes, updating live activity without predictions"
            )
            return ActivityContent(state: state.withoutPredictions(), staleDate: staleDate)
        }
        return ActivityContent(state: state, staleDate: staleDate)
    }

    /// for the Shortcuts action, which cannot see the resolver: AppIntents has a type of the same name
    @MainActor static func refresh() async {
        await FreeAPSApp.resolver.resolve(LiveActivityBridge.self)?.restart()
    }

    /// Starts the activity anew, also while the app is in the background. iOS allows that only from an intent.
    @MainActor func restart() async {
        guard settings.useLiveActivity,
              let suggestion = storage.retrieveFile(OpenAPS.Enact.suggested, as: Suggestion.self),
              let state = makeState(for: suggestion, loopDate: lastLoopDate(for: suggestion))
        else { return }

        await pending?.value
        if await !startActivity(state) {
            await pushUpdate(state)
        }
    }

    @MainActor private func endActivities(except id: String) async {
        for activity in Activity<LiveActivityAttributes>.activities where activity.id != id {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// ends all live activities immediateny
    @MainActor private func endActivity() async {
        if let currentActivity {
            debug(.service, "Live activity ended, it is turned off in the settings")
            await currentActivity.activity.end(nil, dismissalPolicy: .immediate)
            self.currentActivity = nil
        }

        // end any other activities
        for unknownActivity in Activity<LiveActivityAttributes>.activities {
            await unknownActivity.end(nil, dismissalPolicy: .immediate)
        }
    }
}

extension LiveActivityBridge: SuggestionObserver, EnactedSuggestionObserver, PumpHistoryObserver {
    func pumpHistoryDidUpdate(_: [PumpHistoryEvent]) {
        iob = coreDataStorage.fetchInsulinData(interval: DateFilter.oneHour.startDate).first?.iob
    }

    func enactedSuggestionDidUpdate(_ suggestion: Suggestion) {
        show(
            suggestion,
            loopDate: (suggestion.recieved ?? false) ? (suggestion.timestamp ?? .distantPast) :
                (coreDataStorage.fetchLastLoop()?.timestamp ?? .distantPast)
        )
    }

    func suggestionDidUpdate(_ suggestion: Suggestion) {
        show(suggestion, loopDate: lastLoopDate(for: suggestion))
    }

    private func lastLoopDate(for suggestion: Suggestion) -> Date {
        settings.closedLoop ? (coreDataStorage.fetchLastLoop()?.timestamp ?? .distantPast) :
            (suggestion.timestamp ?? .distantPast)
    }

    private func show(_ suggestion: Suggestion, loopDate: Date, olderThan age: TimeInterval = ActiveActivity.hour) {
        guard settings.useLiveActivity else {
            if !Activity<LiveActivityAttributes>.activities.isEmpty {
                enqueue { await self.endActivity() }
            }
            return
        }
        defer { self.suggestion = suggestion }

        guard let state = makeState(for: suggestion, loopDate: loopDate) else { return }
        enqueue { await self.pushUpdate(state, olderThan: age) }
    }

    private func makeState(for suggestion: Suggestion, loopDate: Date) -> LiveActivityAttributes.ContentState? {
        let settings = self.settings
        let glucose = coreDataStorage.fetchGlucose(interval: DateFilter.threeHours.startDate)
        let prev = glucose.count > 1 ? glucose[1] : glucose.first

        return LiveActivityAttributes.ContentState(
            new: glucose.first,
            prev: prev,
            mmol: settings.units == .mmolL,
            suggestion: suggestion,
            iob: suggestion.iob,
            loopDate: loopDate,
            readings: settings.liveActivityChart ? glucose : nil,
            predictions: settings.liveActivityChart && settings.liveActivityChartShowPredictions ? suggestion.predictions : nil,
            showChart: settings.liveActivityChart,
            watchChart: settings.liveActivityWatchChart,
            watchPredictions: settings.liveActivityWatchPredictions,
            watchDelta: settings.liveActivityWatchDelta,
            watchEventual: settings.liveActivityWatchEventual,
            chartLowThreshold: Int(settings.low),
            chartHighThreshold: Int(settings.high),
            transparency: settings.liveActivityTransparency,
            strip: strip(for: suggestion, last: glucose.first, before: prev, loopDate: loopDate)
        )
    }

    /// One at a time: the needed carbs, then a loop which is missing, then the cannula
    private func strip(
        for suggestion: Suggestion, last: Readings?, before: Readings?, loopDate: Date
    ) -> LiveActivityAttributes.Strip? {
        if settings.carbsRequiredAlert, !CarbsPause.isOn,
           let carbs = suggestion.carbsReq, carbs >= settings.carbsRequiredThreshold
        {
            let change = Int(last?.glucose ?? 0) - Int(before?.glucose ?? 0)
            return LiveActivityAttributes.Strip(
                kind: .carbs,
                title: String(
                    format: NSLocalizedString("Eat %d g", comment: "Carbs required"), Int(truncating: carbs as NSNumber)
                ),
                detail: change < 0 ? NSLocalizedString("falling", comment: "The glucose") :
                    change > 0 ? NSLocalizedString("rising", comment: "The glucose") : ""
            )
        }

        let minutes = Date().timeIntervalSince(loopDate) / 60
        if settings.closedLoop, minutes >= 20, minutes < 24 * 60 {
            return LiveActivityAttributes.Strip(
                kind: .loop,
                title: NSLocalizedString("No loop", comment: "Live activity"),
                detail: minutes < 120 ? "\(Int(minutes)) " + NSLocalizedString("min", comment: "Short form for minutes") :
                    RptCannula.lateText(Int(minutes / 60))
            )
        }

        let cannula = RptCannula.shared
        if cannula.isCalling, let due = cannula.due {
            let late = Int(Date().timeIntervalSince(due) / 3600)
            return LiveActivityAttributes.Strip(
                kind: .cannulaOver,
                title: NSLocalizedString("Cannula", comment: ""),
                detail: late > 0 ?
                    String(format: NSLocalizedString("late %@", comment: "The cannula"), RptCannula.lateText(late)) : ""
            )
        }
        return nil
    }
}
