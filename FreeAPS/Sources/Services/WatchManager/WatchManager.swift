import Foundation
import SwiftDate
import Swinject
import WatchConnectivity

protocol WatchManager {}

final class BaseWatchManager: NSObject, WatchManager, Injectable {
    private let session: WCSession
    private var state = WatchState()
    private let processQueue = DispatchQueue(label: "BaseWatchManager.processQueue")

    @Injected() private var broadcaster: Broadcaster!
    @Injected() private var settingsManager: SettingsManager!
    @Injected() private var apsManager: APSManager!
    @Injected() private var storage: FileStorage!
    @Injected() private var carbsStorage: CarbsStorage!
    @Injected() private var tempTargetsStorage: TempTargetsStorage!
    @Injected() private var garmin: GarminManager!
    @Injected() private var nightscout: NightscoutManager!

    let coreDataStorage = CoreDataStorage()

    private var lifetime = Lifetime()

    // What was last sent to the watch face, only used on processQueue
    private var faceDate: Date?
    private var faceSent: Date = .distantPast
    private var faceGlucose: Int?

    // The running bolus and the stop from the watch, only used on processQueue
    private var bolusAmount: Double?
    private var bolusUpdated: Date = .distantPast
    private var bolusSent: Date = .distantPast
    private var ignoreBolusEnd: Date = .distantPast
    private var stopAttempt: UUID?
    private var stopReplies: [([String: Any]) -> Void] = []

    private var formatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter
    }

    init(resolver: Resolver, session: WCSession = .default) {
        self.session = session
        super.init()
        injectServices(resolver)

        if WCSession.isSupported() {
            session.delegate = self
            session.activate()
        }

        broadcaster.register(GlucoseObserver.self, observer: self)
        broadcaster.register(SuggestionObserver.self, observer: self)
        broadcaster.register(SettingsObserver.self, observer: self)
        broadcaster.register(PumpHistoryObserver.self, observer: self)
        broadcaster.register(PumpSettingsObserver.self, observer: self)
        broadcaster.register(BasalProfileObserver.self, observer: self)
        broadcaster.register(TempTargetsObserver.self, observer: self)
        broadcaster.register(CarbsObserver.self, observer: self)
        broadcaster.register(EnactedSuggestionObserver.self, observer: self)
        broadcaster.register(PumpBatteryObserver.self, observer: self)
        broadcaster.register(PumpReservoirObserver.self, observer: self)
        broadcaster.register(BolusFailureObserver.self, observer: self)
        followBolus()
        // Changed on the phone or from a notification: the watch shows the same at once
        Foundation.NotificationCenter.default.publisher(for: .cannulaDidChange)
            .sink { [weak self] _ in self?.configureState() }
            .store(in: &lifetime)
        garmin.stateRequet = { [weak self] () -> Data in
            guard let self = self, let data = try? JSONEncoder().encode(self.state.withoutGlassFields) else {
                warning(.service, "Cannot encode watch state")
                return Data()
            }
            return data
        }

        configureState()
    }

    private func configureState() {
        processQueue.async {
            let overrideStorage = OverrideStorage()

            // This runs on processQueue, while everything fetched from CoreData here belongs to the view context
            // (main thread). Managed objects are therefore only read inside onViewContext, and plain values
            // are what comes out.
            let reason = CoreDataStack.shared
                .onViewContext { () -> (isf: Decimal, target: Decimal, carbRatio: Decimal, minPredBG: Decimal)? in
                    guard let reason = CoreDataStorage().fetchReason() else { return nil }
                    return (
                        (reason.isf ?? 15) as Decimal,
                        (reason.target ?? 100) as Decimal,
                        (reason.cr ?? 30) as Decimal,
                        (reason.minPredBG ?? 0) as Decimal
                    )
                }

            if let reason = reason {
                self.state.isf = reason.isf
                self.state.target = reason.target
                self.state.carbRatio = reason.carbRatio
                self.state.minPredBG = reason.minPredBG
            }

            self.state.eventualGlucose = Decimal(self.suggestion?.eventualBG ?? 0)

            let readings = self.coreDataStorage.fetchGlucoseValues(interval: DateFilter.twoHours.startDate)
            let glucoseValues = self.glucoseText(readings)
            self.state.glucose = glucoseValues.glucose
            self.state.trend = glucoseValues.trend
            self.state.delta = glucoseValues.delta
            self.state.trendRaw = self.convertTrendToDirectionText(trend: glucoseValues.trend)
            self.state.glucoseDate = readings.first?.date ?? .distantPast
            self.state.glucoseDateInterval = self.state.glucoseDate.map {
                guard $0.timeIntervalSince1970 > 0 else { return 0 }
                return UInt64($0.timeIntervalSince1970)
            }
            self.state.lastLoopDate = self.enactedSuggestion?.recieved == true ? self.enactedSuggestion?.deliverAt : self
                .apsManager.lastLoopDate
            self.state.lastLoopDateInterval = self.state.lastLoopDate.map {
                guard $0.timeIntervalSince1970 > 0 else { return 0 }
                return UInt64($0.timeIntervalSince1970)
            }
            self.state.bolusIncrement = self.settingsManager.preferences.bolusIncrement
            self.state.maxCOB = self.settingsManager.preferences.maxCOB
            self.state.maxBolus = self.settingsManager.pumpSettings.maxBolus
            self.state.carbsRequired = self.suggestion?.carbsReq

            let useNewCalc = self.settingsManager.settings.useCalc
            self.state.useNewCalc = useNewCalc

            self.state.iob = self.suggestion?.iob
            self.state.cob = self.suggestion?.cob
            self.state.tempTargets = self.tempTargetsStorage.presets()
                .map { target -> TempTargetWatchPreset in
                    let untilDate = self.tempTargetsStorage.current().flatMap { currentTarget -> Date? in
                        guard currentTarget.id == target.id else { return nil }
                        let date = currentTarget.endsAt
                        return date > Date() ? date : nil
                    }
                    return TempTargetWatchPreset(
                        name: target.displayName,
                        id: target.id,
                        description: self.descriptionForTarget(target),
                        until: untilDate,
                        minutes: Int(truncating: target.duration as NSNumber),
                        value: self.valueOfTarget(target)
                    )
                }

            let overrides = CoreDataStack.shared.onViewContext { () -> (list: [OverridePresets_], percentage: String) in
                let latest = overrideStorage.fetchLatestOverride().first

                var list = overrideStorage.fetchProfiles()
                    .map { preset -> OverridePresets_ in
                        let untilDate = latest.flatMap { currentOverride -> Date? in
                            guard currentOverride.id == preset.id, currentOverride.enabled else { return nil }

                            let duration = Double(currentOverride.duration ?? 0)
                            let overrideDate: Date = currentOverride.date ?? Date.now

                            let date = duration == 0 ? Date.distantFuture : overrideDate.addingTimeInterval(duration * 60)
                            return date > Date.now ? date : nil
                        }

                        return OverridePresets_(
                            name: preset.name ?? "",
                            id: preset.id ?? "",
                            until: untilDate,
                            description: self.description(preset),
                            minutes: preset.indefinite ? 0 : (preset.duration as NSNumber?)?.intValue ?? 0,
                            percentage: Int(preset.percentage.rounded()),
                            target: self.valueOfTarget((preset.target ?? 0) as Decimal)
                        )
                    }
                // Is there an active override but no preset?
                if let last = latest, last.enabled, !list.contains(where: { $0.until != nil }) {
                    let duration = Double(last.duration ?? 0)
                    let overrideDate: Date = last.date ?? Date.now
                    let date_ = duration == 0 ? Date.distantFuture : overrideDate.addingTimeInterval(duration * 60)
                    let date = date_ > Date.now ? date_ : nil

                    list.append(
                        OverridePresets_(
                            name: "custom",
                            id: last.id ?? "",
                            until: date,
                            description: self.description(last),
                            percentage: Int(last.percentage.rounded()),
                            target: self.valueOfTarget((last.target ?? 0) as Decimal)
                        )
                    )
                }

                let percentage = (latest?.enabled ?? false) ?
                    "\((latest?.percentage ?? 100).formatted(.number)) %" : "100 %"
                return (list, percentage)
            }
            self.state.overrides = overrides.list

            self.state.bolusAfterCarbs = !self.settingsManager.settings.skipBolusScreenAfterCarbs
            self.state.displayOnWatch = self.settingsManager.settings.displayOnWatch
            self.state.displayFatAndProteinOnWatch = self.settingsManager.settings.displayFatAndProteinOnWatch
            self.state.confirmBolusFaster = self.settingsManager.settings.confirmBolusFaster
            self.state.profilesOrTempTargets = self.settingsManager.settings.profilesOrTempTargets
            self.state.watchButtons = self.settingsManager.settings.watchButtons

            let eBG = self.eventualBGString()
            self.state.eventualBG = eBG.map { "⇢ " + $0 }
            self.state.eventualBGRaw = eBG

            self.state.override = overrides.percentage

            if useNewCalc {
                self.state.deltaBG = self.getDeltaBG(readings)
                self.state.bolusRecommended = self.roundBolus(max(self.roundBolus(max(self.newBolusCalc(delta: readings), 0)), 0))
            } else {
                self.state.bolusRecommended = 0
            }

            self.addGlassFields(readings)
            self.sendState()
        }
    }

    /// Only for showing on the Apple Watch: curve, limits and pump
    private func addGlassFields(_ readings: [GlucoseReading]) {
        state.glucoseValue = readings.first.map { Int($0.glucose) }
        state.lowLimit = Int(truncating: settingsManager.settings.low as NSNumber)
        state.highLimit = Int(truncating: settingsManager.settings.high as NSNumber)
        state.readings = readings.prefix(40).compactMap { reading -> WatchReading? in
            guard let date = reading.date else { return nil }
            return WatchReading(time: date.timeIntervalSince1970.rounded(), glucose: Int(reading.glucose))
        }
        state.predictions = suggestion?.predictions?.iob.map { Array($0.prefix(20)) }

        if let reservoir = storage.retrieve(OpenAPS.Monitor.reservoir, as: Decimal.self) {
            let concentration = coreDataStorage.insulinConcentration().concentration
            let isPlenty = reservoir == Decimal(0xDEAD_BEEF)
            state.reservoir = isPlenty ? 300 : Double(truncating: reservoir as NSNumber)
            state.reservoirText = isPlenty ? "\(Int(50 * concentration))+" :
                formatter.string(from: (reservoir * Decimal(concentration)) as NSNumber)
        } else {
            state.reservoir = nil
            state.reservoirText = nil
        }
        state.battery = storage.retrieve(OpenAPS.Monitor.battery, as: Battery.self)?.percent

        // RptCannula is changed on the main thread, which is where the view context runs its blocks
        let cannula = CoreDataStack.shared.onViewContext { (RptCannula.shared.changed, RptCannula.shared.interval) }
        state.cannulaDate = cannula.0
        state.cannulaLimit = cannula.1
    }

    /// The watch face. The system allows 50 of these transfers in a day, so they are spread until midnight and
    /// only a low glucose or a fast change goes out earlier.
    private func updateFace(_ data: Data) {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let date = state.glucoseDate, date > Date().addingTimeInterval(-15 * 60), date != faceDate
        else { return }
        faceDate = date

        // Waits for the next start of the watch app, a newer one replaces it
        try? session.updateApplicationContext(["state": data])

        guard session.isComplicationEnabled, !session.isReachable else { return }
        let left = session.remainingComplicationUserInfoTransfers
        guard left > 0 else { return }

        let now = Date()
        let midnight = Calendar.current.startOfDay(for: now.addingTimeInterval(86400))
        let pause = midnight.timeIntervalSince(now) / Double(max(left - 8, 1))
        let since = now.timeIntervalSince(faceSent)

        let glucose = state.glucoseValue ?? 0
        let isLow = glucose < state.lowLimit ?? 70
        let isFast = faceGlucose.map { abs($0 - glucose) >= 15 } ?? true
        guard since >= max(pause, 270) || (since >= 270 && (isLow || isFast)) else { return }

        faceSent = now
        faceGlucose = glucose
        session.transferCurrentComplicationUserInfo(["state": data])
    }

    // MARK: - The running bolus

    private func followBolus() {
        apsManager.bolusProgress
            .receive(on: processQueue)
            .sink { [weak self] progress in self?.bolusDidProgress(progress) }
            .store(in: &lifetime)

        apsManager.bolusAmount
            .dropFirst()
            .receive(on: processQueue)
            .sink { [weak self] amount in
                guard let self, let amount else { return }
                self.bolusAmount = Double(truncating: amount as NSNumber)
                guard self.state.bolus != nil else { return }
                self.state.bolus?.amount = self.bolusAmount ?? 0
                self.sendBolus()
            }
            .store(in: &lifetime)

        apsManager.bolusCancellation
            .receive(on: processQueue)
            .sink { [weak self] result in self?.bolusDidStop(result) }
            .store(in: &lifetime)
    }

    private func bolusDidProgress(_ progress: Decimal?) {
        guard let progress else {
            // While it is being stopped the progress ends before the pump has answered, and after a failed stop
            // it ends although the bolus goes on.
            guard state.bolus != nil, stopAttempt == nil, Date() > ignoreBolusEnd else { return }
            endBolus()
            return
        }

        let fraction = min(max(Double(truncating: progress as NSNumber), 0), 1)
        bolusUpdated = Date()
        if state.bolus == nil {
            state.bolus = WatchBolus(id: UUID().uuidString, amount: bolusAmount ?? 0, progress: fraction)
            sendBolus()
        } else {
            state.bolus?.progress = fraction
            if Date().timeIntervalSince(bolusSent) >= 1 { sendBolus() }
        }
    }

    private func endBolus() {
        state.bolus = nil
        bolusAmount = nil
        sendBolus()
    }

    private func sendBolus() {
        guard session.activationState == .activated, session.isReachable else { return }
        bolusSent = Date()
        // Empty data: no bolus is running
        let data = state.bolus.flatMap { try? JSONEncoder().encode($0) } ?? Data()
        session.sendMessage(["runningBolus": data], replyHandler: nil) { error in
            debug(.service, "Cannot send the bolus to the watch: \(error.localizedDescription)")
        }
    }

    /// Stops only the bolus which the watch has shown. The watch is answered when the pump has answered.
    private func stopBolus(_ id: String, reply: @escaping ([String: Any]) -> Void) {
        guard state.bolus?.id == id else {
            reply(["stop": "finished"])
            return
        }
        stopReplies.append(reply)
        guard stopAttempt == nil else { return } // already on its way to the pump

        let attempt = UUID()
        stopAttempt = attempt
        debug(.service, "Stop of the bolus asked by the watch")
        DispatchQueue.main.async { self.apsManager.cancelBolus() }

        processQueue.asyncAfter(deadline: .now() + 25) {
            guard self.stopAttempt == attempt else { return }
            self.stopAttempt = nil
            self.answerStop(["stop": "unknown"])
        }
    }

    private func bolusDidStop(_ result: BolusCancellation) {
        let amount = state.bolus?.amount ?? 0
        stopAttempt = nil

        switch result {
        case let .stopped(delivered):
            endBolus()
            var answer: [String: Any] = ["stop": "stopped"]
            if let delivered, amount > 0 {
                answer["delivered"] = delivered
                answer["amount"] = amount
            }
            answerStop(answer)
        case let .failed(error):
            // The bolus goes on: it keeps its id and can be stopped again
            ignoreBolusEnd = Date().addingTimeInterval(2)
            answerStop(["stop": "failed", "error": error])
        case .notRunning:
            if state.bolus != nil { endBolus() }
            answerStop(["stop": "finished"])
        }
    }

    private func answerStop(_ answer: [String: Any]) {
        let replies = stopReplies
        stopReplies = []
        replies.forEach { $0(answer) }
    }

    private func getDeltaBG(_ glucose: [GlucoseReading]) -> Decimal? {
        guard let lastGlucose = glucose.first, glucose.count >= 4 else { return nil }
        return Decimal(lastGlucose.glucose + glucose[1].glucose) / 2 -
            (Decimal(glucose[3].glucose + glucose[2].glucose) / 2)
    }

    private func roundBolus(_ amount: Decimal) -> Decimal {
        // Account for increments (don't use the APSManager function as that gets too slow)
        let bolusIncrement = settingsManager.preferences.bolusIncrement
        return Decimal(round(Double(amount / bolusIncrement))) * bolusIncrement
    }

    private func sendState() {
        dispatchPrecondition(condition: .onQueue(processQueue))
        // Nothing was heard of it for a long time
        if state.bolus != nil, stopAttempt == nil, Date().timeIntervalSince(bolusUpdated) > 600 { endBolus() }

        guard let data = try? JSONEncoder().encode(state) else {
            warning(.service, "Cannot encode watch state")
            return
        }

        if let garminData = try? JSONEncoder().encode(state.withoutGlassFields) {
            garmin.sendState(garminData)
        }
        updateFace(data)

        guard session.isReachable else { return }
        session.sendMessageData(data, replyHandler: nil) { error in
            warning(.service, "Cannot send message to watch", error: error)
        }
    }

    private func glucoseText(_ glucose: [GlucoseReading]) -> (glucose: String, trend: String, delta: String) {
        let glucoseValue = glucose.first?.glucose ?? 0

        guard !glucose.isEmpty else { return ("--", "--", "--") }

        let delta = glucose.count >= 2 ? glucoseValue - glucose[1].glucose : nil

        let units = settingsManager.settings.units
        let glucoseText = glucoseFormatter
            .string(from: Double(
                units == .mmolL ? Decimal(glucoseValue).asMmolL : Decimal(glucoseValue)
            ) as NSNumber)!

        let directionText = glucose.first?.direction ?? "↔︎"
        let deltaText = delta
            .map {
                self.deltaFormatter
                    .string(from: Double(
                        units == .mmolL ? Decimal($0).asMmolL : Decimal($0)
                    ) as NSNumber)!
            } ?? "--"

        return (glucoseText, directionText, deltaText)
    }

    private func descriptionForTarget(_ target: TempTarget) -> String {
        let units = settingsManager.settings.units

        var low = target.targetBottom
        var high = target.targetTop
        if units == .mmolL {
            low = low?.asMmolL
            high = high?.asMmolL
        }

        let description =
            "\(targetFormatter.string(from: (low ?? 0) as NSNumber)!) - \(targetFormatter.string(from: (high ?? 0) as NSNumber)!)" +
            " for \(targetFormatter.string(from: target.duration as NSNumber)!) min"

        return description
    }

    /// "110" or "80–120"
    private func valueOfTarget(_ target: TempTarget) -> String {
        let low = target.targetBottom ?? 0
        let high = target.targetTop ?? low
        let isMmol = settingsManager.settings.units == .mmolL
        let text = { (value: Decimal) in
            self.targetFormatter.string(from: (isMmol ? value.asMmolL : value) as NSNumber) ?? ""
        }
        return low == high ? text(low) : text(low) + "–" + text(high)
    }

    /// The target of an override. Up to 6 means that it does not change the target.
    private func valueOfTarget(_ target: Decimal) -> String? {
        guard target > 6 else { return nil }
        let value = settingsManager.settings.units == .mmolL ? target.asMmolL : target
        return glucoseFormatter.string(from: value as NSNumber)
    }

    private func eventualBGString() -> String? {
        guard let eventualBG = suggestion?.eventualBG else {
            return nil
        }
        let units = settingsManager.settings.units
        return eventualFormatter.string(
            from: (units == .mmolL ? eventualBG.asMmolL : Decimal(eventualBG)) as NSNumber
        )!
    }

    private func convertTrendToDirectionText(trend: String) -> String {
        switch trend {
        case "↑↑↑":
            return Direction.tripleUp.rawValue
        case "↑↑":
            return Direction.doubleUp.rawValue
        case "↑":
            return Direction.singleUp.rawValue
        case "↗︎":
            return Direction.fortyFiveUp.rawValue
        case "→":
            return Direction.flat.rawValue
        case "↘︎":
            return Direction.fortyFiveDown.rawValue
        case "↓":
            return Direction.singleDown.rawValue
        case "↓↓↓":
            return Direction.tripleDown.rawValue
        case "↓↓":
            return Direction.doubleDown.rawValue
        default:
            return Direction.notComputable.rawValue
        }
    }

    private func newBolusCalc(delta: [GlucoseReading]) -> Decimal {
        var conversion: Decimal = 1
        // Settings etc
        if settingsManager.settings.units == .mmolL {
            conversion = 0.0555
        }
        let useEventual = settingsManager.settings.eventualBG
        let useMinPredBG = settingsManager.settings.minumimPrediction
        let isf = state.isf ?? 15
        let target = state.target ?? 100
        let carbRatio = state.carbRatio ?? 30
        let deltaBG = getDeltaBG(delta) ?? 0
        let eventualGlucose = (state.eventualGlucose ?? 0) * conversion

        let currentGlucose = delta.first != nil ? (delta.first?.glucose ?? 0) : 0
        let fraction = settingsManager.settings.overrideFactor
        let minPredBG = state.minPredBG ?? 0

        var threshold = settingsManager.preferences.threshold_setting
        threshold = max(target - 0.5 * (target - 40 * conversion), threshold * conversion)
        let bg = Decimal(delta.first?.glucose ?? 0) * conversion

        var targetDifferenceInsulin: Decimal = 0

        var insulinCalculated: Decimal = 0
        var insulin: Decimal = 0 // Oref0
        var wholeCalc: Decimal = 0

        // Use either the eventual glucose prediction or just the Swift code
        if useEventual {
            if eventualGlucose > target {
                // Use Oref0 predictions{
                insulin = (eventualGlucose - target) / isf
            } else { insulin = 0 }
        } else {
            let targetDifference = bg - target
            targetDifferenceInsulin = isf == 0 ? 0 : targetDifference / isf
        }

        // more or less insulin because of bg trend in the last 15 minutes
        let fifteenMinInsulin = isf == 0 ? 0 : (deltaBG * conversion) / isf

        let cob = state.cob ?? 0
        let iob = state.iob ?? 0
        let maxBolus = settingsManager.pumpSettings.maxBolus

        // determine whole COB for which we want to dose insulin for and then determine insulin for wholeCOB
        let wholeCobInsulin = carbRatio != 0 ? cob / carbRatio : 0

        // determine how much the calculator reduces/ increases the bolus because of IOB
        let iobInsulinReduction = (-1) * iob

        // adding everything together
        if deltaBG != 0 {
            wholeCalc = (targetDifferenceInsulin + iobInsulinReduction + wholeCobInsulin + fifteenMinInsulin)
        } else {
            if currentGlucose == 0 {
                wholeCalc = (iobInsulinReduction + wholeCobInsulin)
            } else {
                wholeCalc = (targetDifferenceInsulin + iobInsulinReduction + wholeCobInsulin)
            }
        }

        // apply custom factor at the end of the calculations
        insulinCalculated = !useEventual ? wholeCalc * fraction : insulin * fraction

        // A blend of Oref0 predictions and the Swift calculator {
        if useMinPredBG, minPredBG < threshold {
            if useEventual { insulinCalculated = 0 }
            return 0
        }

        // Account for increments (Don't use the apsManager function as that gets much too slow)
        insulinCalculated = roundBolus(insulinCalculated)
        // 0 up to maxBolus
        insulinCalculated = min(max(insulinCalculated, 0), maxBolus)
        return insulinCalculated
    }

    private func description(_ preset: OverridePresets) -> String {
        let rawtarget = (preset.target ?? 0) as Decimal

        let targetValue = settingsManager.settings.units == .mmolL ? rawtarget.asMmolL : rawtarget
        let target: String = rawtarget > 6 ? glucoseFormatter.string(from: targetValue as NSNumber) ?? "" : ""

        let percentage = preset.percentage != 100 ? preset.percentage.formatted() + "%" : ""
        let string = (preset.target ?? 0) as Decimal > 6 && !percentage.isEmpty ? target + " " + settingsManager.settings.units
            .rawValue + ", " + percentage : target + percentage
        return string
    }

    private func description(_ override: Override) -> String {
        let rawtarget = (override.target ?? 0) as Decimal

        let targetValue = settingsManager.settings.units == .mmolL ? rawtarget.asMmolL : rawtarget
        let target: String = rawtarget > 6 ? glucoseFormatter.string(from: targetValue as NSNumber) ?? "" : ""

        let percentage = override.percentage != 100 ? (formatter.string(from: override.percentage as NSNumber) ?? "") + "%" : ""
        let string = (override.target ?? 0) as Decimal > 6 && !percentage.isEmpty ? target + " " + settingsManager.settings.units
            .rawValue + ", " + percentage : target + percentage
        return string
    }

    private var glucoseFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        if settingsManager.settings.units == .mmolL {
            formatter.minimumFractionDigits = 1
            formatter.maximumFractionDigits = 1
        }
        formatter.roundingMode = .halfUp
        return formatter
    }

    private var eventualFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        return formatter
    }

    private var deltaFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        formatter.positivePrefix = "+"
        return formatter
    }

    private var targetFormatter: NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        return formatter
    }

    private var suggestion: Suggestion? {
        storage.retrieve(OpenAPS.Enact.suggested, as: Suggestion.self)
    }

    private var enactedSuggestion: Suggestion? {
        storage.retrieve(OpenAPS.Enact.enacted, as: Suggestion.self)
    }
}

extension BaseWatchManager: WCSessionDelegate {
    func sessionDidBecomeInactive(_: WCSession) {}

    func sessionDidDeactivate(_: WCSession) {}

    func session(_: WCSession, activationDidCompleteWith state: WCSessionActivationState, error _: Error?) {
        debug(.service, "WCSession is activated: \(state == .activated)")
    }

    func session(_: WCSession, didReceiveMessage message: [String: Any]) {
        debug(.service, "WCSession got message: \(message)")

        if let stateRequest = message["stateRequest"] as? Bool, stateRequest {
            processQueue.async {
                self.sendState()
            }
        }
    }

    func session(_: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        debug(.service, "WCSession got message with reply handler: \(message)")

        // Asked by the watch in the background, for the watch face
        if let stateRequest = message["stateRequest"] as? Bool, stateRequest {
            processQueue.async {
                guard let data = try? JSONEncoder().encode(self.state) else {
                    replyHandler([:])
                    return
                }
                replyHandler(["state": data])
            }
            return
        }

        if let bolusID = message["stopBolus"] as? String {
            processQueue.async { self.stopBolus(bolusID, reply: replyHandler) }
            return
        }

        if let carbs = message["carbs"] as? Double,
           let fat = message["fat"] as? Double,
           let protein = message["protein"] as? Double,
           carbs > 0 || fat > 0 || protein > 0
        {
            carbsStorage.storeCarbs(
                [CarbsEntry(
                    id: UUID().uuidString,
                    createdAt: Date(),
                    actualDate: nil,
                    carbs: Decimal(carbs),
                    fat: Decimal(fat),
                    protein: Decimal(protein),
                    fiber: nil,
                    note: nil,
                    enteredBy: CarbsEntry.watch,
                    isFPU: false
                )]
            )

            // The watch says whether its bolus screen comes next
            let opensBolus = message["openBolus"] as? Bool ?? !settingsManager.settings.skipBolusScreenAfterCarbs
            if !opensBolus {
                apsManager.determineBasalSync()
                replyHandler(["confirmation": true])
                return
            } else {
                apsManager.determineBasal()
                    .sink { _ in
                        replyHandler(["confirmation": true])
                    }
                    .store(in: &lifetime)
                return
            }
        }

        if let tempTargetID = message["tempTarget"] as? String {
            if var preset = tempTargetsStorage.presets().first(where: { $0.id == tempTargetID }) {
                preset.createdAt = Date()
                tempTargetsStorage.storeTempTargets([preset])
                replyHandler(["confirmation": true])
                return
            } else if tempTargetID == "cancel" {
                let entry = TempTarget(
                    name: TempTarget.cancel,
                    createdAt: Date(),
                    targetTop: 0,
                    targetBottom: 0,
                    duration: 0,
                    enteredBy: TempTarget.manual,
                    reason: TempTarget.cancel
                )
                tempTargetsStorage.storeTempTargets([entry])
                replyHandler(["confirmation": true])
                return
            }
        }

        if let overrideID = message["override"] as? String {
            let storage = OverrideStorage()
            // WCSession calls this on its own queue, and the override objects belong to the view context, so
            // they are read and changed on that context's queue. nil = not an override command we know.
            let confirmed = CoreDataStack.shared.onViewContext { () -> Bool? in
                if let preset = storage.fetchProfiles().first(where: { $0.id == overrideID }) {
                    preset.date = Date.now

                    storage.activatePresetAndUpload(preset, nightscout: nightscout)
                    return true
                } else if overrideID == "cancel" {
                    if let activeOveride = storage.fetchLatestOverride().first, activeOveride.enabled {
                        let presetName = storage.isPresetName()
                        let nsString = presetName != nil ? presetName : activeOveride.percentage.formatted()

                        if let duration = storage.cancelProfile().duration {
                            nightscout.editOverride(nsString!, duration, activeOveride.date ?? Date.now)
                            return true
                        }
                    }
                    return false
                }
                return nil
            }
            if let confirmed = confirmed {
                replyHandler(["confirmation": confirmed])
                if confirmed {
                    configureState()
                }
                return
            }
        }

        if let bolus = message["bolus"] as? Double, bolus > 0 {
            WatchBolusLog.add(bolus)
            apsManager.enactBolus(amount: bolus, isSMB: false)
            replyHandler(["confirmation": true])
            return
        }

        replyHandler(["confirmation": false])
    }

    func session(_: WCSession, didReceiveMessageData _: Data) {}

    func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable {
            processQueue.async {
                self.sendState()
            }
        }
    }
}

extension BaseWatchManager:
    GlucoseObserver,
    SuggestionObserver,
    SettingsObserver,
    PumpHistoryObserver,
    PumpSettingsObserver,
    BasalProfileObserver,
    TempTargetsObserver,
    CarbsObserver,
    EnactedSuggestionObserver,
    PumpBatteryObserver,
    PumpReservoirObserver,
    BolusFailureObserver
{
    func bolusDidFail() {
        WatchBolusLog.removeFailed()
    }

    func glucoseDidUpdate(_: [BloodGlucose]) {
        configureState()
    }

    func suggestionDidUpdate(_: Suggestion) {
        configureState()
    }

    func settingsDidChange(_: FreeAPSSettings) {
        configureState()
    }

    func pumpHistoryDidUpdate(_: [PumpHistoryEvent]) {
        // TODO:
    }

    func pumpSettingsDidChange(_: PumpSettings) {
        configureState()
    }

    func basalProfileDidChange(_: [BasalProfileEntry]) {
        // TODO:
    }

    func tempTargetsDidUpdate(_: [TempTarget]) {
        configureState()
    }

    func carbsDidUpdate(_: [CarbsEntry]) {
        // TODO:
    }

    func enactedSuggestionDidUpdate(_: Suggestion) {
        configureState()
    }

    func pumpBatteryDidChange(_: Battery) {
        // TODO:
    }

    func pumpReservoirDidChange(_: Decimal) {
        // TODO:
    }
}
