import Combine
import CoreData
import Foundation
import LoopKit
import LoopKitUI
import SwiftDate
import SwiftUI
import Swinject

protocol APSManager {
    func autotune() -> AnyPublisher<Autotune?, Never>
    func enactBolus(amount: Double, isSMB: Bool)
    var pumpDisplayState: CurrentValueSubject<PumpDisplayState?, Never> { get }
    var pumpName: CurrentValueSubject<String, Never> { get }
    var lastLoopDate: Date { get }
    var lastLoopDateSubject: PassthroughSubject<Date, Never> { get }
    var bolusProgress: CurrentValueSubject<Decimal?, Never> { get }
    var pumpExpiresAtDate: CurrentValueSubject<Date?, Never> { get }
    var isManualTempBasal: Bool { get }
    var bolusAmount: CurrentValueSubject<Decimal?, Never> { get }
    var temporaryData: TemporaryData { get set }
    var concentration: (concentration: Double, increment: Double) { get }
    func enactTempBasal(rate: Double, duration: TimeInterval)
    func makeProfiles() -> AnyPublisher<Bool, Never>
    func determineBasal() -> AnyPublisher<Bool, Never>
    func determineBasalSync()
    func iobSync() async -> Decimal?
    func roundBolus(amount: Decimal) -> Decimal
    var lastError: CurrentValueSubject<Error?, Never> { get }
    func cancelBolus()
    /// How the last cancelBolus() ended, as answered by the pump
    var bolusCancellation: PassthroughSubject<BolusCancellation, Never> { get }
    /// The stop of a bolus which is not settled yet, or has just ended
    var bolusStop: CurrentValueSubject<BolusStop?, Never> { get }
    /// The user has seen how it ended
    func dismissBolusStop()
    func enactAnnouncement(_ announcement: Announcement)
}

enum BolusCancellation {
    /// Confirmed by the pump. The given units only when the pump tells them.
    case stopped(delivered: Double?)
    case failed(String)
    /// There was no bolus to stop
    case notRunning
}

enum APSError: LocalizedError {
    case pumpError(Error)
    case invalidPumpState(message: String)
    case bolusInProgress(message: String)
    case glucoseError(message: String)
    case apsError(message: String)
    case deviceSyncError(message: String)
    case manualBasalTemp(message: String)
    case activeBolusViewBolus
    case activeBolusViewBasal
    case activeBolusViewBasalandBolus

    var errorDescription: String? {
        switch self {
        case let .pumpError(error):
            return "Pump error: \(error.localizedDescription)"
        case let .invalidPumpState(message):
            return "Error: Invalid Pump State: \(message)"
        case let .bolusInProgress(message):
            return "\(NSLocalizedString("Pump is Busy.", comment: "Pump Error")) \(NSLocalizedString(message, comment: "Pump Error Message"))"
        case let .glucoseError(message):
            return "Error: Invalid glucose: \(message)"
        case let .apsError(message):
            return "APS error: \(message)"
        case let .deviceSyncError(message):
            return "Sync error: \(message)"
        case let .manualBasalTemp(message):
            return "Manual Basal Temp : \(message)"
        case .activeBolusViewBolus:
            return "Suggested SMB not enacted while in Bolus View"
        case .activeBolusViewBasal:
            return "Suggested Temp Basal (when > 0) not enacted while in Bolus View"
        case .activeBolusViewBasalandBolus:
            return "Suggested Temp Basal (when > 0) and SMB not enacted while in Bolus View"
        }
    }
}

final class BaseAPSManager: APSManager, Injectable {
    private let processQueue = DispatchQueue(label: "BaseAPSManager.processQueue")
    @Injected() private var appCoordinator: AppCoordinator!
    @Injected() private var storage: FileStorage!
    @Injected() private var pumpHistoryStorage: PumpHistoryStorage!
    @Injected() private var alertHistoryStorage: AlertHistoryStorage!
    @Injected() private var glucoseStorage: GlucoseStorage!
    @Injected() private var tempTargetsStorage: TempTargetsStorage!
    @Injected() private var carbsStorage: CarbsStorage!
    @Injected() private var announcementsStorage: AnnouncementsStorage!
    @Injected() private var deviceDataManager: DeviceDataManager!
    @Injected() private var nightscout: NightscoutManager!
    @Injected() private var settingsManager: SettingsManager!
    @Injected() private var broadcaster: Broadcaster!
    @Injected() private var keychain: Keychain!
    private var scriptExecutor = WebViewScriptExecutor()

    @Persisted(key: "lastAutotuneDate") private var lastAutotuneDate = Date()
    @Persisted(key: "lastStartLoopDate") private var lastStartLoopDate: Date = .distantPast
    @Persisted(key: "lastLoopDate") var lastLoopDate: Date = .distantPast {
        didSet {
            lastLoopDateSubject.send(lastLoopDate)
        }
    }

    let coredataContext = CoreDataStack.shared.persistentContainer.newBackgroundContext()

    private var openAPS: OpenAPS!

    private var lifetime = Lifetime()

    private var backGroundTaskID: UIBackgroundTaskIdentifier?

    /// The loop which gets a second try, see "Second try" below
    @SyncAccess private var pumpRetry: PumpRetry? = nil
    /// Set while a second try is talking to the pump
    @SyncAccess private var pumpRetryStarted: Date? = nil
    /// The temp basal of the last loop is set, only its SMB can be missing
    @SyncAccess private var isTempBasalDone = false
    /// The loop which is running. A new one takes its place, and a late answer to the old one is not heard any more.
    @SyncAccess private var loopRun: AnyCancellable? = nil
    /// Its number, so that the watch over an old loop never ends a new one
    @SyncAccess private var loopNumber = 0
    /// The start of the last loop, when it failed because the pump did not take any connection. Nothing was sent then.
    @SyncAccess private var unreachedLoop: Date? = nil
    /// The last loop came from the pump, by a late call or after an unanswered SMB, and not from a new glucose value
    @SyncAccess private var isLoopAfterLateCall = false
    /// The day on which the clock of the pump was last set, and the tries of today
    @Persisted(key: "pumpClockSetDate") private var pumpClockSetDate: Date = .distantPast
    @SyncAccess private var pumpClockTryDay: Date = .distantPast
    @SyncAccess private var pumpClockTries = 0
    /// When something else than the loop has last given or changed insulin
    @SyncAccess private var otherDeliveryDate: Date = .distantPast

    private var pumpManager: PumpManagerUI? { deviceDataManager.pumpManager }

    @Persisted(key: "isManualTempBasal") var isManualTempBasal: Bool = false
    @Persisted(key: "temporary") var temporaryData = TemporaryData()

    let lastLoopDateSubject = PassthroughSubject<Date, Never>()
    let lastError = CurrentValueSubject<Error?, Never>(nil)
    let bolusProgress = CurrentValueSubject<Decimal?, Never>(nil)
    let bolusAmount = CurrentValueSubject<Decimal?, Never>(nil)
    let bolusCancellation = PassthroughSubject<BolusCancellation, Never>()
    let bolusStop = CurrentValueSubject<BolusStop?, Never>(nil)

    /// Set while a stop talks to the pump, only used on processQueue
    private var stopTry: UUID?
    private var stopTime: BackgroundTime?
    /// When the running bolus was started
    @SyncAccess private var bolusStarted: Date? = nil

    var pumpDisplayState: CurrentValueSubject<PumpDisplayState?, Never> {
        deviceDataManager.pumpDisplayState
    }

    var pumpName: CurrentValueSubject<String, Never> {
        deviceDataManager.pumpName
    }

    var pumpExpiresAtDate: CurrentValueSubject<Date?, Never> {
        deviceDataManager.pumpExpiresAtDate
    }

    var settings: FreeAPSSettings {
        get { settingsManager.settings }
        set { settingsManager.settings = newValue }
    }

    var concentration: (concentration: Double, increment: Double) {
        CoreDataStorage().insulinConcentration()
    }

    var override: Override? {
        CoreDataStack.shared.onViewContext { () -> Override? in
            guard let last = OverrideStorage().fetchLatestOverride().first, last.enabled else { return nil }
            return last
        }
    }

    init(resolver: Resolver) {
        injectServices(resolver)
        debug(.apsManager, "BaseAPSManager created: \(ObjectIdentifier(self))")
        openAPS = OpenAPS(
            storage: storage,
            glucoseStorage: glucoseStorage,
            nightscout: nightscout,
            pumpStorage: pumpHistoryStorage,
            scriptExecutor: scriptExecutor
        )
        subscribe()
        lastLoopDateSubject.send(lastLoopDate)
    }

    private func subscribe() {
        deviceDataManager.recommendsLoop
            // because of backfill, the recommendation might trigger before the backfill is received
            // debounce for 1 second to give the CGM a chance to send in the backfill
            .debounce(for: .seconds(1), scheduler: processQueue)
            .receive(on: processQueue)
            .sink { [weak self] in
                self?.loop()
            }
            .store(in: &lifetime)
        pumpManager?.addStatusObserver(self, queue: processQueue)

        deviceDataManager.pumpCalledLate
            .receive(on: processQueue)
            .sink { [weak self] in
                self?.pumpHasCalledLate()
            }
            .store(in: &lifetime)

        deviceDataManager.errorSubject
            .receive(on: processQueue)
            .map { APSError.pumpError($0) }
            .sink {
                self.processError($0)
            }
            .store(in: &lifetime)

        deviceDataManager.bolusTrigger
            .receive(on: processQueue)
            .sink { bolusing in
                if bolusing {
                    self.createBolusReporter()
                } else {
                    self.clearBolusReporter()
                }
            }
            .store(in: &lifetime)

        bolusAmount
            .compactMap { $0 }
            .sink { [weak self] _ in self?.bolusStarted = Date() }
            .store(in: &lifetime)

        // manage a manual Temp Basal from OmniPod - Force loop() after stop a temp basal or finished
        deviceDataManager.manualTempBasal
            .receive(on: processQueue)
            .sink { manualBasal in
                if manualBasal {
                    self.isManualTempBasal = true
                } else {
                    if self.isManualTempBasal {
                        self.isManualTempBasal = false
                        self.loop()
                    }
                }
            }
            .store(in: &lifetime)
    }

    // Loop entry point
    private func loop(betweenValues: Bool = false) {
        // check the last start of looping is more the loopInterval but the previous loop was completed
        if lastLoopDate > lastStartLoopDate {
            // A loop which the pump has asked for comes between two glucose values: the next value is not turned away for it
            let loopInterval = settingsManager.settings.allowOneMinuteLoop || isLoopAfterLateCall
                ? Config.loopIntervalOneMinute
                : Config.loopIntervalFiveMinutes
            guard Date().timeIntervalSince(lastStartLoopDate) >= loopInterval else {
                debug(.apsManager, "too close to do a loop : \(lastStartLoopDate)")
                return
            }
        }

        guard !appCoordinator.isLooping.value else {
            warning(.apsManager, "Loop already in progress. Skip recommendation.")
            return
        }

        if let started = pumpRetryStarted {
            guard Date().timeIntervalSince(started) >= Config.retryLimit else {
                warning(.apsManager, "Pump retry already in progress. Skip recommendation.")
                return
            }
            pumpRetryStarted = nil
        }
        cancelPumpRetry("a new loop starts")

        // start background time extension
        backGroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "Loop starting") { [self] in
            guard let backgroundTask = backGroundTaskID else { return }
            UIApplication.shared.endBackgroundTask(backgroundTask)
            self.backGroundTaskID = .invalid
        }

        debug(.apsManager, "Starting loop with a delay of \(UIApplication.shared.backgroundTimeRemaining.rounded())")
        FootprintLog.log("loop start")

        lastStartLoopDate = Date()
        isLoopAfterLateCall = betweenValues
        unreachedLoop = nil

        var previousLoop = [LoopStatRecord]()
        var interval: Double?

        coredataContext.performAndWait {
            let requestStats = LoopStatRecord.fetchRequest() as NSFetchRequest<LoopStatRecord>
            let sortStats = NSSortDescriptor(key: "end", ascending: false)
            requestStats.sortDescriptors = [sortStats]
            requestStats.fetchLimit = 1
            try? previousLoop = coredataContext.fetch(requestStats)

            if (previousLoop.first?.end ?? .distantFuture) < lastStartLoopDate {
                interval = roundDouble((lastStartLoopDate - (previousLoop.first?.end ?? Date())).timeInterval / 60, 1)
            }
        }

        var loopStatRecord = LoopStats(
            start: lastStartLoopDate,
            loopStatus: "Starting",
            interval: interval
        )

        appCoordinator.isLooping.send(true)
        isTempBasalDone = false
        watchLoop(start: loopStatRecord.start)

        loopRun = determineBasal()
            .replaceEmpty(with: false)
            .flatMap { [weak self] success -> AnyPublisher<Void, Error> in
                guard let self = self, success else {
                    return Fail(error: APSError.apsError(message: "Determine basal failed")).eraseToAnyPublisher()
                }

                // Open loop completed
                guard self.settings.closedLoop else {
                    self.nightscout.uploadStatus()
                    return Just(()).setFailureType(to: Error.self).eraseToAnyPublisher()
                }

                self.nightscout.uploadStatus()

                // Closed loop - enact suggested
                return self.enactSuggested()
            }
            .sink { [weak self] completion in
                guard let self = self else { return }
                loopStatRecord.end = Date()
                loopStatRecord.duration = self.roundDouble(
                    (loopStatRecord.end! - loopStatRecord.start).timeInterval / 60,
                    2
                )
                if case let .failure(error) = completion {
                    loopStatRecord.loopStatus = error.localizedDescription
                    self.loopCompleted(error: error, loopStatRecord: loopStatRecord)
                } else {
                    loopStatRecord.loopStatus = "Success"
                    self.loopCompleted(loopStatRecord: loopStatRecord)
                }
            } receiveValue: {}
    }

    // MARK: - A loop which does not end

    /// When the pump never answers, the loop would wait for it until iAPS is started again. By the clock, so that the
    /// time in which iAPS sleeps counts too.
    private func watchLoop(start: Date) {
        loopNumber += 1
        let number = loopNumber
        processQueue.asyncAfter(wallDeadline: .now() + Config.loopLimit) { [weak self] in
            guard let self, self.isStuck(number) else { return }
            // Just woken up: the answer may be on its way
            let slept = Date().timeIntervalSince(start) > Config.loopLimit + 5
            guard slept else { return self.endStuckLoop(number, start: start) }
            self.processQueue.asyncAfter(deadline: .now() + Config.loopLimitAfterSleep) { [weak self] in
                self?.endStuckLoop(number, start: start)
            }
        }
    }

    private func isStuck(_ number: Int) -> Bool { number == loopNumber && appCoordinator.isLooping.value }

    /// The loop counts as failed and the next one can start. Nothing is sent again.
    private func endStuckLoop(_ number: Int, start: Date) {
        guard isStuck(number) else { return }
        loopRun?.cancel()
        loopRun = nil
        warning(.apsManager, "Stuck loop: no end after \(Int(Date().timeIntervalSince(start))) s, it is ended now")
        let time = BackgroundTime(name: "Stuck loop") {}

        let end = { [weak self] in
            defer { time.end() }
            guard let self, self.isStuck(number) else { return }
            var record = LoopStats(start: start, loopStatus: "Starting", interval: nil)
            let now = Date()
            let error = APSError.apsError(message: "The loop did not end, no answer")
            record.end = now
            record.duration = self.roundDouble((now - start).timeInterval / 60, 2)
            record.loopStatus = error.localizedDescription
            self.loopCompleted(error: error, loopStatRecord: record)
        }

        guard isDana, pumpManager?.status.pumpStatus.bolusing != true else { return end() }
        PumpFailure.closeStuckConnection(of: pumpManager)

        let units = storage.retrieve(OpenAPS.Enact.suggested, as: Suggestion.self)?.units ?? 0
        guard isTempBasalDone, settings.closedLoop, units > 0 else { return end() }

        // It was waiting for an SMB. The pump is read first, so the next loop knows whether it was given.
        processQueue.asyncAfter(deadline: .now() + Config.retryDelayNotSent) { [weak self] in
            guard let self, self.isStuck(number) else { return time.end() }
            PumpFailure.readNow(self.pumpManager, on: self.processQueue) { isRead in
                debug(.apsManager, "Stuck loop: it waited for an SMB, pump \(isRead ? "read" : "not reached")")
                end()
            }
        }
    }

    // Loop exit point
    private func loopCompleted(error: Error? = nil, loopStatRecord: LoopStats) {
        FootprintLog.log("loop end")
        appCoordinator.isLooping.send(false)

        if let apsError = error {
            warning(.apsManager, "Loop failed with error: \(apsError.localizedDescription)")
//            TODO: [loopkit] was this necessary here? the task is ended at the end of this method

//            if let backgroundTask = backGroundTaskID {
//                UIApplication.shared.endBackgroundTask(backgroundTask)
//                backGroundTaskID = .invalid
//            }
            processError(apsError)
            loopStats(loopStatRecord: loopStatRecord, error: apsError)
            PumpLink.shared.loopEnded(start: loopStatRecord.start, error: apsError.localizedDescription)
            noteUnreachedLoop(start: loopStatRecord.start, after: apsError)
            planPumpRetry(after: apsError, loopStart: loopStatRecord.start)
        } else {
            debug(.apsManager, "Loop succeeded")
            lastLoopDate = Date()
            lastError.send(nil)
            loopStats(loopStatRecord: loopStatRecord, error: nil)
            PumpLink.shared.loopEnded(start: loopStatRecord.start, error: nil)
            setPumpClockIfQuiet()
        }

        if settings.closedLoop {
            reportEnacted(received: error == nil)
        }

        // end of the BG tasks
        if let backgroundTask = backGroundTaskID {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backGroundTaskID = .invalid
        }
    }

    private func verifyStatus() -> Error? {
        guard let pump = pumpManager else {
            return APSError.invalidPumpState(message: "Pump not set")
        }
        let status = pump.status.pumpStatus

        guard !status.bolusing, !(bolusStop.value?.isOpen ?? false) else {
            return APSError
                .bolusInProgress(
                    message: "Can't enact the new loop cycle recommendation, because a Bolus is in progress. Wait for next loop cycle"
                )
        }

        guard !status.suspended else {
            return APSError.invalidPumpState(message: "Pump suspended")
        }

        let reservoir = storage.retrieve(OpenAPS.Monitor.reservoir, as: Decimal.self) ?? 100
        guard reservoir >= 0 else {
            return APSError.invalidPumpState(message: "Reservoir is empty")
        }

        return nil
    }

    private func autosens() -> AnyPublisher<Bool, Never> {
        guard let autosens = storage.retrieve(OpenAPS.Settings.autosense, as: Autosens.self),
              (autosens.timestamp ?? .distantPast).addingTimeInterval(30.minutes.timeInterval) > Date()
        else {
            return openAPS.autosense()
                .map { $0 != nil }
                .eraseToAnyPublisher()
        }

        return Just(false).eraseToAnyPublisher()
    }

    func determineBasal() -> AnyPublisher<Bool, Never> {
        debug(.apsManager, "Start determine basal")
        guard let glucose = storage.retrieve(OpenAPS.Monitor.glucose, as: [BloodGlucose].self), glucose.isNotEmpty else {
            debug(.apsManager, "Not enough glucose data")
            processError(APSError.glucoseError(message: "Not enough glucose data"))
            return Just(false).eraseToAnyPublisher()
        }

        let lastGlucoseDate = glucoseStorage.latestDate() ?? .distantPast
        guard lastGlucoseDate > Date().addingTimeInterval(-12.minutes.timeInterval) else {
            debug(.apsManager, "Glucose data is stale")
            processError(APSError.glucoseError(message: "Glucose data is stale"))
            return Just(false).eraseToAnyPublisher()
        }

        let now = Date()
        let temp = currentTemp(date: now)
        let temporary = temporaryData
        temporaryData.forBolusView.carbs = 0

        let mainPublisher = makeProfiles()
            .flatMap { _ in self.autosens() }
            .flatMap { _ in self.dailyAutotune() }
            .flatMap { _ in
                self.openAPS.determineBasal(currentTemp: temp, clock: now, temporary: temporary, override: self.override) }
            .map { suggestion -> Bool in
                if let suggestion = suggestion {
                    DispatchQueue.main.async { [self] in
                        broadcaster.notify(SuggestionObserver.self, on: .main) {
                            $0.suggestionDidUpdate(suggestion)
                        }
                    }
                }

                return suggestion != nil
            }
            .eraseToAnyPublisher()

        if temp.duration == 0,
           settings.closedLoop,
           settingsManager.preferences.unsuspendIfNoTemp,
           let pump = pumpManager,
           pump.status.pumpStatus.suspended
        {
            return pump.resumeDelivery()
                .flatMap { _ in mainPublisher }
                .replaceError(with: false)
                .eraseToAnyPublisher()
        }

        return mainPublisher
    }

    func iobSync() async -> Decimal? {
        let sync = await openAPS.iobSync()
        guard let iobEntries = IOBTick0.parseArrayFromJSON(from: sync) else { return nil }

        return CoreDataStorage().saveInsulinData(iobEntries: iobEntries)
    }

    func determineBasalSync() {
        determineBasal().cancellable().store(in: &lifetime)
    }

    func makeProfiles() -> AnyPublisher<Bool, Never> {
        openAPS.makeProfiles(useAutotune: settings.useAutotune, settings: settings)
            .map { tunedProfile in
                if let basalProfile = tunedProfile?.basalProfile {
                    self.processQueue.async {
                        self.broadcaster.notify(BasalProfileObserver.self, on: self.processQueue) {
                            $0.basalProfileDidChange(basalProfile)
                        }
                    }
                }

                return tunedProfile != nil
            }
            .eraseToAnyPublisher()
    }

    func roundBolus(amount: Decimal) -> Decimal {
        guard let pump = pumpManager else { return amount }
        let rounded = Decimal(pump.roundToSupportedBolusVolume(units: Double(amount)))
        let maxBolus = Decimal(pump.roundToSupportedBolusVolume(units: Double(settingsManager.pumpSettings.maxBolus)))
        return min(rounded, maxBolus)
    }

    private var bolusReporter: DoseProgressReporter?

    func enactBolus(amount: Double, isSMB: Bool) {
        if let error = verifyStatus() {
            processError(error)
            processQueue.async {
                self.broadcaster.notify(BolusFailureObserver.self, on: self.processQueue) {
                    $0.bolusDidFail()
                }
            }
            return
        }

        guard let pump = pumpManager else { return }

        let roundedAmout = pump.roundToSupportedBolusVolume(units: amount / concentration.concentration)
        let standardInsulinAmount = pump.roundToSupportedBolusVolume(units: amount)
        otherDeliveryDate = Date()

        debug(.apsManager, "Enact bolus \(roundedAmout), manual \(!isSMB)")

        pump.enactBolus(units: roundedAmout, automatic: isSMB).sink { completion in
            if case let .failure(error) = completion {
                warning(.apsManager, "Bolus failed with error: \(error.localizedDescription)")
                self.processError(APSError.pumpError(error))
                if !isSMB {
                    self.processQueue.async {
                        self.broadcaster.notify(BolusFailureObserver.self, on: self.processQueue) {
                            $0.bolusDidFail()
                        }
                    }
                }
            } else {
                debug(.apsManager, "Bolus succeeded")
                if !isSMB {
                    self.determineBasal().sink { _ in }.store(in: &self.lifetime)
                }
                self.bolusProgress.send(0)
                self.bolusAmount.send(Decimal(standardInsulinAmount))
            }
        } receiveValue: { _ in }
            .store(in: &lifetime)
    }

    func cancelBolus() {
        processQueue.async { self.stopBolus() }
    }

    private func stopBolus() {
        // Again by hand: at once, not after the pause
        if let stop = bolusStop.value, stop.isOpen {
            tryToStop(stop.id)
            return
        }
        guard let pump = pumpManager, pump.status.pumpStatus.bolusing else {
            bolusCancellation.send(.notRunning)
            return
        }

        let amount = bolusAmount.value ?? 0
        let units = Double(truncating: amount as NSNumber) / max(concentration.concentration, 0.1)
        var stop = BolusStop(id: UUID(), amount: amount, started: bolusStarted ?? Date(), shortest: units * 12)
        // Nothing heard of it yet is not the same as nothing given
        stop.delivered = bolusProgress.value.flatMap { $0 > 0 ? min($0, 1) * amount : nil }
        bolusStop.send(stop)
        stopTime?.end()
        stopTime = BackgroundTime(name: "Bolus stop") {}
        tryToStop(stop.id)
    }

    /// Sends the stop. A Dana which does not confirm it gets it again until it does or the bolus is over.
    /// Stopping twice does no harm: then there is nothing to stop. Other pumps are only asked again by hand.
    private func tryToStop(_ id: UUID) {
        guard stopTry == nil, let stop = bolusStop.value, stop.id == id, stop.isOpen else { return }
        guard let pump = pumpManager else {
            endStop(id, .finished)
            return
        }
        guard Date() < latestEnd(of: stop), isDana || pump.status.pumpStatus.bolusing else {
            endStop(id, .finished)
            return
        }

        let number = stop.tries + 1
        let attempt = UUID()
        stopTry = attempt
        bolusStop.value?.tries = number
        debug(.apsManager, "Cancel bolus, try \(number)")
        otherDeliveryDate = Date()

        var delivered: Double?
        pump.cancelBolus()
            .receive(on: processQueue)
            .sink { [weak self] completion in
                guard let self, self.stopTry == attempt else { return }
                self.stopTry = nil
                switch completion {
                case .finished:
                    debug(.apsManager, "Bolus cancelled at try \(number)")
                    self.stopSucceeded(id, delivered: delivered, isFirst: number == 1)
                case let .failure(error):
                    self.stopFailed(id, error)
                }
            } receiveValue: { [weak self] dose in
                // The pump counts in its own units, with U200 one of them holds two
                delivered = dose?.deliveredUnits.map { $0 * (self?.concentration.concentration ?? 1) }
            }
            .store(in: &lifetime)

        // When another conversation with the pump has taken its place it is never answered
        processQueue.asyncAfter(deadline: .now() + Config.stopLimit) { [weak self] in
            guard let self, self.stopTry == attempt else { return }
            self.stopTry = nil
            self.stopFailed(id, APSError.deviceSyncError(message: "No answer to the stop of the bolus"))
        }
    }

    private func stopFailed(_ id: UUID, _ error: Error) {
        debug(.apsManager, "Bolus cancellation failed with error: \(error.localizedDescription)")
        processError(error)
        bolusCancellation.send(.failed(error.localizedDescription))
        guard var stop = bolusStop.value, stop.id == id, stop.isOpen else { return }

        let isFirst = stop.phase == .stopping
        stop.phase = .notStopped
        bolusStop.send(stop)
        if isFirst {
            broadcaster.notify(BolusStopObserver.self, on: processQueue) { $0.bolusStopDidFail(stop) }
        }

        guard isDana else {
            let left = max(latestEnd(of: stop).timeIntervalSinceNow, 0)
            processQueue.asyncAfter(deadline: .now() + left + 1) { [weak self] in self?.endStop(id, .finished) }
            return
        }
        processQueue.asyncAfter(deadline: .now() + Config.stopPause) { [weak self] in self?.tryToStop(id) }
    }

    private func stopSucceeded(_ id: UUID, delivered: Double?, isFirst: Bool) {
        bolusCancellation.send(.stopped(delivered: delivered))
        guard let stop = bolusStop.value, stop.id == id, stop.isOpen else { return }
        if let delivered {
            bolusStop.value?.delivered = Decimal(delivered)
        } else if !isFirst {
            // It went on while the pump was out of reach. How long is only known from its counter.
            bolusStop.value?.delivered = nil
        }
        endStop(id, .stopped)
    }

    /// Settled. The pump tells with the next connection what was really given.
    private func endStop(_ id: UUID, _ phase: BolusStop.Phase) {
        guard var stop = bolusStop.value, stop.id == id, stop.isOpen else { return }
        let end = Date()
        stop.phase = phase
        stop.ended = end
        if phase == .finished, (stop.delivered ?? 0) < stop.amount { stop.delivered = nil }
        bolusStop.send(stop)
        debug(.apsManager, "Stop of the bolus: \(phase) after \(stop.tries) tries, asked \(Int(end.timeIntervalSince(stop.started))) s ago")

        bolusReporter?.removeObserver(self)
        bolusReporter = nil
        bolusProgress.send(nil)
        if phase == .finished { bolusCancellation.send(.notRunning) }
        stopTime?.end()
        stopTime = nil
        broadcaster.notify(BolusStopObserver.self, on: processQueue) { $0.bolusStopDidEnd(stop) }

        if stop.delivered == nil { readDelivered(id, end) }
        // A stopped bolus needs no answer of the user
        if phase == .stopped { removeStop(id, after: stop.delivered == nil ? 600 : 10) }
    }

    /// Looks for a reading of the counter after the end, see PumpCounter
    private func readDelivered(_ id: UUID, _ end: Date) {
        guard let stop = bolusStop.value, stop.id == id, stop.delivered == nil,
              Date().timeIntervalSince(end) < 15 * 60,
              let before = PumpCounter.shared.lastReading(before: stop.started)
        else { return }

        guard let given = PumpCounter.shared.given(since: before, readAfter: end) else {
            processQueue.asyncAfter(deadline: .now() + 10) { [weak self] in self?.readDelivered(id, end) }
            return
        }
        // Some minutes of basal are in it too, so not more than the bolus
        var known = stop
        known.delivered = min(given, stop.amount)
        // The stop came too late
        if given > stop.amount - 0.05 { known.phase = .finished }
        bolusStop.send(known)
        debug(.apsManager, "Stop of the bolus: the pump has given \(known.delivered ?? 0) of \(stop.amount) U")
        broadcaster.notify(BolusStopObserver.self, on: processQueue) { $0.bolusStopDidEnd(known) }
        if known.phase == .stopped { removeStop(id, after: 60) }
    }

    private func removeStop(_ id: UUID, after seconds: TimeInterval) {
        processQueue.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, let stop = self.bolusStop.value, stop.id == id, !stop.isOpen else { return }
            self.bolusStop.send(nil)
        }
    }

    func dismissBolusStop() {
        processQueue.async {
            guard let stop = self.bolusStop.value, !stop.isOpen else { return }
            self.bolusStop.send(nil)
        }
    }

    private var isDana: Bool { PumpFailure.isKnown(for: pumpManager) }

    /// The slowest speed of the Dana is one minute for a unit
    private func latestEnd(of stop: BolusStop) -> Date {
        stop.started.addingTimeInterval(stop.shortest * 5 + 30)
    }

    func enactTempBasal(rate: Double, duration: TimeInterval) {
        if let error = verifyStatus() {
            processError(error)
            return
        }

        guard let pump = pumpManager else { return }

        // unable to do temp basal during manual temp basal 😁
        if isManualTempBasal {
            processError(APSError.manualBasalTemp(message: "Loop not possible during the manual basal temp"))
            return
        }

        let maxBasal = Double(settingsManager.pumpSettings.maxBasal)
        let rate = duration > 0 ? min(rate, maxBasal) : rate

        debug(.apsManager, "Enact temp basal \(rate) - \(duration)")
        otherDeliveryDate = Date()

        let concentration = self.concentration
        let deviceRate = pump.roundToSupportedBasalRate(unitsPerHour: rate / concentration.concentration)
        pump.enactTempBasal(unitsPerHour: deviceRate, for: duration) { error in
            if let error = error {
                debug(.apsManager, "Temp Basal failed with error: \(error.localizedDescription)")
                self.processError(APSError.pumpError(error))
            } else {
                debug(.apsManager, "Temp Basal succeeded")
                let temp = TempBasal(
                    duration: Int(duration / 60),
                    rate: Decimal(deviceRate * concentration.concentration),
                    temp: .absolute,
                    timestamp: Date()
                )
                self.storage.save(temp, as: OpenAPS.Monitor.tempBasal)
                if rate == 0, duration == 0 {
                    self.pumpHistoryStorage.saveCancelTempEvents()
                }
            }
        }
    }

    func dailyAutotune() -> AnyPublisher<Bool, Never> {
        guard settings.useAutotune else {
            return Just(false).eraseToAnyPublisher()
        }

        let now = Date()

        guard lastAutotuneDate.isBeforeDate(now, granularity: .day) else {
            return Just(false).eraseToAnyPublisher()
        }
        lastAutotuneDate = now

        return autotune().map { $0 != nil }.eraseToAnyPublisher()
    }

    func autotune() -> AnyPublisher<Autotune?, Never> {
        FootprintLog.log("autotune start")
        return openAPS.autotune()
            .handleEvents(receiveOutput: { _ in FootprintLog.log("autotune end") })
            .eraseToAnyPublisher()
    }

    func enactAnnouncement(_ announcement: Announcement) {
        guard let action = announcement.action else {
            warning(.apsManager, "Invalid Announcement action")
            return
        }

        guard let pump = pumpManager else {
            warning(.apsManager, "Pump is not set")
            return
        }

        debug(.apsManager, "Start enact announcement: \(action)")
        otherDeliveryDate = Date()

        let insulinConcentration = concentration

        switch action {
        case let .bolus(amount):
            if let error = verifyStatus() {
                processError(error)
                return
            }

            guard !activeBolusView() else {
                debug(.apsManager, "Not enacting while in Bolus View")
                processError(APSError.activeBolusViewBolus)
                return
            }

            let roundedAmount = pump.roundToSupportedBolusVolume(units: Double(amount) / insulinConcentration.concentration)

            pump.enactBolus(units: roundedAmount, activationType: .manualRecommendationAccepted) { error in
                if let error = error {
                    // warning(.apsManager, "Announcement Bolus failed with error: \(error.localizedDescription)")
                    switch error {
                    case .uncertainDelivery:
                        // Do not generate notification on uncertain delivery error
                        break
                    default:
                        // Do not generate notifications for automatic boluses that fail.
                        warning(.apsManager, "Announcement Bolus failed with error: \(error.localizedDescription)")
                    }

                } else {
                    debug(
                        .apsManager,
                        "Announcement Bolus succeeded."
                    )
                    self.announcementsStorage.storeAnnouncements([announcement], enacted: true)
                    self.bolusProgress.send(0)
                    self.bolusAmount.send(amount.roundBolusIncrements(increment: insulinConcentration.concentration / 0.05))
                }
            }
        case let .pump(pumpAction):
            switch pumpAction {
            case .suspend:
                if let error = verifyStatus() {
                    processError(error)
                    return
                }
                pump.suspendDelivery { error in
                    if let error = error {
                        debug(.apsManager, "Pump not suspended by Announcement: \(error.localizedDescription)")
                    } else {
                        debug(.apsManager, "Pump suspended by Announcement")
                        self.announcementsStorage.storeAnnouncements([announcement], enacted: true)
                        self.nightscout.uploadStatus()
                    }
                }
            case .resume:
                guard pump.status.pumpStatus.suspended else {
                    return
                }
                pump.resumeDelivery { error in
                    if let error = error {
                        warning(.apsManager, "Pump not resumed by Announcement: \(error.localizedDescription)")
                    } else {
                        debug(.apsManager, "Pump resumed by Announcement")
                        self.announcementsStorage.storeAnnouncements([announcement], enacted: true)
                        self.nightscout.uploadStatus()
                    }
                }
            }
        case let .looping(closedLoop):
            settings.closedLoop = closedLoop
            debug(.apsManager, "Closed loop \(closedLoop) by Announcement")
            announcementsStorage.storeAnnouncements([announcement], enacted: true)
        case let .tempbasal(rate, duration):
            if let error = verifyStatus() {
                processError(error)
                return
            }

            guard !activeBolusView() || (activeBolusView() && rate == 0) else {
                debug(.apsManager, "Not enacting while in Bolus View")
                processError(APSError.activeBolusViewBasal)
                return
            }

            // unable to do temp basal during manual temp basal 😁
            if isManualTempBasal {
                processError(APSError.manualBasalTemp(message: "Loop not possible during the manual basal temp"))
                return
            }
            guard !settings.closedLoop else {
                return
            }

            let roundedRate = pump.roundToSupportedBasalRate(unitsPerHour: Double(rate) / insulinConcentration.concentration)

            pump.enactTempBasal(unitsPerHour: roundedRate, for: TimeInterval(duration) * 60) { error in
                if let error = error {
                    warning(.apsManager, "Announcement TempBasal failed with error: \(error.localizedDescription)")
                } else {
                    debug(.apsManager, "Announcement TempBasal succeeded.")
                    self.announcementsStorage.storeAnnouncements([announcement], enacted: true)
                }
            }
        case let .meal(carbs, fat, protein, fiber):
            let date = announcement.createdAt.date
            let fibers = fiber != nil ? fiber : 0

            guard carbs > 0 || fat > 0 || protein > 0 || (fibers! > 0) else {
                return
            }

            let item = [CarbsEntry(
                id: UUID().uuidString,
                createdAt: date,
                actualDate: date,
                carbs: carbs,
                fat: fat,
                protein: protein,
                fiber: fiber,
                note: "Remote",
                enteredBy: "Nightscout operator",
                isFPU: false
            )]

            CoreDataStorage().saveMeal(item, now: date, savedToFile: true)
            carbsStorage.storeCarbs(item)

            announcementsStorage.storeAnnouncements([announcement], enacted: true)
            debug(
                .apsManager,
                "Remote Meal by Announcement succeeded. Carbs: \(carbs), fat: \(fat), protein: \(protein)."
            )
        case let .override(name):
            guard !name.isEmpty else { return }
            let storage = OverrideStorage()
            // Announcements are enacted off the main thread, and override objects belong to the view context, so
            // they are read and changed on that context's queue.
            CoreDataStack.shared.onViewContext {
                let lastActiveOveride = storage.fetchLatestOverride().first
                let isActive = lastActiveOveride?.enabled ?? false

                // Command to Cancel Active Override
                if name.lowercased() == "cancel", isActive {
                    if let activeOveride = lastActiveOveride {
                        let presetName = storage.isPresetName()
                        let nsString = presetName != nil ? presetName : activeOveride.percentage.formatted()

                        if let duration = storage.cancelProfile().duration {
                            nightscout.editOverride(nsString!, duration, activeOveride.date ?? Date.now)
                        }
                        announcementsStorage.storeAnnouncements([announcement], enacted: true)
                        debug(.apsManager, "Override Canceled by Announcement succeeded.")
                    }
                    return
                }

                guard storage.activatePresetAndUpload(named: name, nightscout: nightscout) != nil else { return }
                announcementsStorage.storeAnnouncements([announcement], enacted: true)
                debug(.apsManager, "Remote Override by Announcement succeeded.")
            }
        }
    }

    private func adjustForConcentration(_ rate: Decimal) -> Decimal {
        guard rate > 0 else { return rate }
        let setting = concentration
        guard setting.concentration != 1 else { return rate }

        return (rate * Decimal(setting.concentration)).roundBolusIncrements(increment: setting.increment)
    }

    private func currentTemp(date: Date) -> TempBasal {
        let defaultTemp = { () -> TempBasal in
            guard let temp = storage.retrieve(OpenAPS.Monitor.tempBasal, as: TempBasal.self) else {
                return TempBasal(duration: 0, rate: 0, temp: .absolute, timestamp: Date())
            }
            let delta = Int((date.timeIntervalSince1970 - temp.timestamp.timeIntervalSince1970) / 60)
            let duration = max(0, temp.duration - delta)
            return TempBasal(duration: duration, rate: temp.rate, temp: .absolute, timestamp: date)
        }()

        guard let state = pumpManager?.status.basalDeliveryState else { return defaultTemp }
        switch state {
        case .active:
            return TempBasal(duration: 0, rate: 0, temp: .absolute, timestamp: date)
        case let .tempBasal(dose):
            var rate = adjustForConcentration(Decimal(dose.unitsPerHour))
            // The same real rate as in the history. With two different rates the algorithm would cancel the temp basal.
            if isDana, let running = pumpHistoryStorage.followBasalProfile(at: date),
               abs(running.start.timeIntervalSince(dose.startDate)) < 1.5
            {
                rate = running.rate
            }
            let durationMin = max(0, Int((dose.endDate.timeIntervalSince1970 - date.timeIntervalSince1970) / 60))
            return TempBasal(duration: durationMin, rate: rate, temp: .absolute, timestamp: date)
        default:
            return defaultTemp
        }
    }

    private func enactSuggested(onlyBolus: Bool = false) -> AnyPublisher<Void, Error> {
        isTempBasalDone = onlyBolus

        guard let suggested = storage.retrieve(OpenAPS.Enact.suggested, as: Suggestion.self) else {
            return Fail(error: APSError.apsError(message: "Suggestion not found")).eraseToAnyPublisher()
        }

        guard Date().timeIntervalSince(suggested.deliverAt ?? .distantPast) < Config.eхpirationInterval else {
            return Fail(error: APSError.apsError(message: "Suggestion expired")).eraseToAnyPublisher()
        }

        guard let pump = pumpManager else {
            return Fail(error: APSError.apsError(message: "Pump not set")).eraseToAnyPublisher()
        }

        // unable to do temp basal during manual temp basal 😁
        if isManualTempBasal {
            return Fail(error: APSError.manualBasalTemp(message: "Loop not possible during the manual basal temp"))
                .eraseToAnyPublisher()
        }

        let insulinSetting = concentration

        let basalPublisher: AnyPublisher<Void, Error> = Deferred { () -> AnyPublisher<Void, Error> in
            if let error = self.verifyStatus() {
                return Fail(error: error).eraseToAnyPublisher()
            }

            guard let rate = suggested.rate, let duration = suggested.duration else {
                // It is OK, no temp required
                debug(.apsManager, "No temp required")
                return Just(()).setFailureType(to: Error.self)
                    .eraseToAnyPublisher()
            }

            guard !self.activeBolusView() || (self.activeBolusView() && rate == 0) else {
                if suggested.units != nil {
                    return Fail(error: APSError.activeBolusViewBasalandBolus).eraseToAnyPublisher()
                }
                return Fail(error: APSError.activeBolusViewBasal).eraseToAnyPublisher()
            }

            return pump.enactTempBasal(
                unitsPerHour: Double(rate) / insulinSetting.concentration,
                for: TimeInterval(duration * 60)
            )
            .map { _ in
                let temp = TempBasal(duration: duration, rate: rate, temp: .absolute, timestamp: Date())
                self.storage.save(temp, as: OpenAPS.Monitor.tempBasal)
                return ()
            }
            .eraseToAnyPublisher()
        }.eraseToAnyPublisher()

        let bolusPublisher: AnyPublisher<Void, Error> = Deferred { () -> AnyPublisher<Void, Error> in
            if let error = self.verifyStatus() {
                return Fail(error: error).eraseToAnyPublisher()
            }

            guard let units = suggested.units else {
                // It is OK, no bolus required
                debug(.apsManager, "No bolus required")
                return Just(()).setFailureType(to: Error.self)
                    .eraseToAnyPublisher()
            }

            guard !self.activeBolusView() else {
                return Fail(error: APSError.activeBolusViewBolus).eraseToAnyPublisher()
            }

            return pump.enactBolus(units: Double(units) / insulinSetting.concentration, automatic: true).map { _ in
                self.bolusProgress.send(0)
                self.bolusAmount.send(units)
                return ()
            }
            .eraseToAnyPublisher()
        }.eraseToAnyPublisher()

        guard !onlyBolus else { return bolusPublisher }

        return basalPublisher
            .handleEvents(receiveOutput: { [weak self] _ in self?.isTempBasalDone = true })
            .flatMap { [weak self] _ -> AnyPublisher<Void, Error> in
                guard let self, self.needsPauseBeforeBolus(suggested) else { return bolusPublisher }
                return self.pauseBeforeBolus().flatMap { bolusPublisher }.eraseToAnyPublisher()
            }
            .eraseToAnyPublisher()
    }

    // MARK: - Pause between temp basal and SMB

    /// The Dana often does not answer when the SMB comes less than a second after the temp basal of the same loop.
    /// Without a new temp basal there is nothing to wait for.
    private func needsPauseBeforeBolus(_ suggested: Suggestion) -> Bool {
        isDana && suggested.rate != nil && suggested.duration != nil && (suggested.units ?? 0) > 0
    }

    /// Nothing is calculated again. The bolus still makes its own checks afterwards, and it is not given
    /// when in the meantime somebody gave insulin by hand, opened the loop, or iOS put iAPS to sleep.
    private func pauseBeforeBolus() -> AnyPublisher<Void, Error> {
        let start = Date()
        debug(.apsManager, "SMB pause: \(Int(Config.pauseBeforeBolus)) s after the temp basal")

        return Just(())
            .delay(for: .seconds(Config.pauseBeforeBolus), scheduler: processQueue)
            .setFailureType(to: Error.self)
            .flatMap { [weak self] _ -> AnyPublisher<Void, Error> in
                guard let self else { return Empty().eraseToAnyPublisher() }
                if let reason = self.reasonAgainstBolus(pausedSince: start) {
                    debug(.apsManager, "SMB pause: no SMB, \(reason)")
                    return Fail(error: APSError.apsError(message: "SMB not enacted, \(reason)")).eraseToAnyPublisher()
                }
                return Just(()).setFailureType(to: Error.self).eraseToAnyPublisher()
            }
            .eraseToAnyPublisher()
    }

    private func reasonAgainstBolus(pausedSince start: Date) -> String? {
        if Date().timeIntervalSince(start) > Config.pauseBeforeBolus + Config.retryTolerance { return "iAPS was asleep" }
        if !settings.closedLoop { return "the loop is open" }
        if otherDeliveryDate > start { return "insulin was changed by hand" }
        return nil
    }

    // MARK: - Second try

    /// The Dana sometimes stops answering in the middle of a conversation and mostly recovers after some seconds.
    /// The same recommendation is then sent again instead of waiting five minutes for the next loop.
    /// Nothing is calculated again. A bolus is never sent again when the pump may have got it.
    private struct PumpRetry {
        let id = UUID()
        let loopStart: Date
        let deliverAt: Date
        let onlyBolus: Bool
        let attempt: Int
        let failure: PumpFailure
        let failedAt: Date
        let time: BackgroundTime

        /// A pump which has gone silent needs a rest, one which was not reached does not
        var delay: TimeInterval {
            attempt > 0 && failure == .notSent ? Config.retryDelayNotSent : Config.retryDelays[attempt]
        }
    }

    private func planPumpRetry(after error: Error, loopStart: Date, attempt: Int = 0) {
        guard settings.closedLoop, case let .pumpError(pumpError)? = error as? APSError else { return }

        // After the last try too, or the next loop starts on the silent connection.
        // Not while somebody gives insulin by hand
        if verifyStatus() == nil, otherDeliveryDate <= loopStart,
           PumpFailure.closeSilentConnection(of: pumpManager, after: pumpError)
        {
            debug(.apsManager, "Pump retry: the pump was connected but silent, connection closed")
        }

        let onlyBolus = isTempBasalDone
        guard let failure = PumpFailure(pumpError) else { return }
        guard failure == .notSent || !onlyBolus else {
            debug(.apsManager, "Pump retry: none, the pump may have got the bolus")
            checkUnansweredBolus(loopStart: loopStart)
            return
        }

        guard attempt < Config.retryDelays.count,
              let deliverAt = storage.retrieve(OpenAPS.Enact.suggested, as: Suggestion.self)?.deliverAt
        else { return }

        let retry = PumpRetry(
            loopStart: loopStart,
            deliverAt: deliverAt,
            onlyBolus: onlyBolus,
            attempt: attempt,
            failure: failure,
            failedAt: Date(),
            time: BackgroundTime(name: "Pump retry") { [weak self] in
                self?.cancelPumpRetry("no more time in the background")
            }
        )
        pumpRetry = retry
        debug(
            .apsManager,
            "Pump retry \(attempt + 1): \(onlyBolus ? "SMB" : "temp basal") again in \(Int(retry.delay)) s, \(failure)"
        )

        processQueue.asyncAfter(deadline: .now() + retry.delay) { [weak self] in
            self?.runPumpRetry(retry)
        }
    }

    private func runPumpRetry(_ retry: PumpRetry) {
        guard pumpRetry?.id == retry.id else { return }

        if let reason = reasonAgainst(retry) {
            cancelPumpRetry(reason)
            return
        }

        pumpRetryStarted = Date()
        debug(.apsManager, "Pump retry \(retry.attempt + 1): starting")

        enactSuggested(onlyBolus: retry.onlyBolus)
            .sink { [weak self] completion in
                defer { retry.time.end() }
                guard let self = self, self.pumpRetry?.id == retry.id else { return }
                self.pumpRetryStarted = nil
                self.pumpRetry = nil
                let seconds = Int(Date().timeIntervalSince(retry.failedAt))

                switch completion {
                case .finished:
                    debug(.apsManager, "Pump retry \(retry.attempt + 1): succeeded \(seconds) s after the failure")
                    self.unreachedLoop = nil
                    self.lastLoopDate = Date()
                    self.lastError.send(nil)
                    self.markLoopAsSucceeded(start: retry.loopStart)
                    PumpLink.shared.loopSaved(start: retry.loopStart, after: seconds)
                    self.reportEnacted(received: true)
                case let .failure(error):
                    warning(
                        .apsManager,
                        "Pump retry \(retry.attempt + 1): failed after \(seconds) s: \(error.localizedDescription)"
                    )
                    self.noteUnreachedLoop(start: retry.loopStart, after: error)
                    self.planPumpRetry(after: error, loopStart: retry.loopStart, attempt: retry.attempt + 1)
                }
            } receiveValue: {}
            .store(in: &lifetime)
    }

    /// Everything which must still be as it was when the loop failed
    private func reasonAgainst(_ retry: PumpRetry) -> String? {
        if Date().timeIntervalSince(retry.failedAt) > retry.delay + Config.retryTolerance { return "iAPS was asleep" }
        if !settings.closedLoop { return "the loop is open" }
        if appCoordinator.isLooping.value || lastStartLoopDate > retry.loopStart { return "a new loop has started" }
        if otherDeliveryDate > retry.loopStart { return "insulin was changed by hand" }
        if activeBolusView() { return "the bolus view is open" }
        if let error = verifyStatus() { return error.localizedDescription }
        let suggested = storage.retrieve(OpenAPS.Enact.suggested, as: Suggestion.self)
        if suggested?.deliverAt != retry.deliverAt { return "there is a new recommendation" }
        return nil
    }

    private func cancelPumpRetry(_ reason: String) {
        // One which already talks to the pump ends by itself
        guard let retry = pumpRetry, pumpRetryStarted == nil else { return }
        pumpRetry = nil
        debug(.apsManager, "Pump retry \(retry.attempt + 1): not done, \(reason)")
        retry.time.end()
    }

    private func markLoopAsSucceeded(start: Date) {
        coredataContext.performAndWait {
            let request = LoopStatRecord.fetchRequest() as NSFetchRequest<LoopStatRecord>
            request.predicate = NSPredicate(format: "start == %@", start as NSDate)
            request.fetchLimit = 1
            guard let record = try? self.coredataContext.fetch(request).first else { return }
            record.loopStatus = "Success"
            record.error = nil
            record.end = Date()
            try? self.coredataContext.save()
        }
    }

    // MARK: - An SMB without an answer

    /// The pump did not answer to the SMB, so nobody knows whether it was given. The old command is never sent again.
    /// When the SMB would be over, the pump is read. If its counter and its reservoir have not moved at all and its history
    /// has no new bolus, nothing was given, and a new loop calculates everything again instead of waiting for the next
    /// glucose value. In any other case nothing happens here. Once after a glucose value.
    private func checkUnansweredBolus(loopStart: Date) {
        let failedAt = Date()
        guard !isLoopAfterLateCall else {
            debug(.apsManager, "Unanswered SMB: not checked, this loop was already the second one")
            return
        }
        guard isDana, let pump = pumpManager,
              let units = storage.retrieve(OpenAPS.Enact.suggested, as: Suggestion.self)?.units, units > 0,
              let before = PumpCounter.shared.latest, before.reservoir != nil, before.date > loopStart
        else {
            debug(.apsManager, "Unanswered SMB: not checked, the counter before it is not known")
            return
        }
        let pumpUnits = Double(units) / max(concentration.concentration, 0.1)
        // The counter and the reservoir are shown in steps of 0.1, a smaller SMB could be missed in them
        guard pumpUnits > 0.099 else {
            debug(.apsManager, "Unanswered SMB: not checked, \(units) U is too small to be seen in the counter")
            return
        }
        let length = pump.estimatedDuration(toBolus: pumpUnits)
        let wait = length + Config.bolusCheckRest
        guard wait <= Config.bolusCheckLimit else {
            debug(.apsManager, "Unanswered SMB: not checked, it would take \(Int(length)) s")
            return
        }

        debug(.apsManager, "Unanswered SMB: \(units) U, the pump is read in \(Int(wait)) s")
        let time = BackgroundTime(name: "Unanswered SMB") {}
        processQueue.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return time.end() }
            if let reason = self.reasonAgainstNewLoop(after: loopStart) {
                debug(.apsManager, "Unanswered SMB: not checked, \(reason)")
                return time.end()
            }
            PumpFailure.readNow(self.pumpManager, on: self.processQueue) { [weak self] isRead in
                guard let self else { return time.end() }
                guard isRead else {
                    debug(.apsManager, "Unanswered SMB: the pump was not reached, nothing is sent")
                    return time.end()
                }
                // The history and the counter are written on other queues
                self.processQueue.asyncAfter(deadline: .now() + 1) { [weak self] in
                    defer { time.end() }
                    self?.loopAfterUnansweredBolus(loopStart: loopStart, failedAt: failedAt, before: before)
                }
            }
        }
    }

    private func loopAfterUnansweredBolus(
        loopStart: Date,
        failedAt: Date,
        before: (date: Date, units: Double, reservoir: Double?)
    ) {
        guard let after = PumpCounter.shared.latest, after.date > failedAt,
              let reservoirBefore = before.reservoir, let reservoirAfter = after.reservoir
        else {
            debug(.apsManager, "Unanswered SMB: no new counter, nothing is sent")
            return
        }
        debug(
            .apsManager,
            "Unanswered SMB: counter \(before.units) -> \(after.units) U, reservoir \(reservoirBefore) -> \(reservoirAfter) U"
        )
        let isUnmoved = abs(after.units - before.units) < 0.01 && abs(reservoirAfter - reservoirBefore) < 0.01
        let isInHistory = pumpHistoryStorage.recent().contains { event in
            (event.type == .bolus || event.type == .smb) && event.timestamp > before.date.addingTimeInterval(-5)
        }
        let isStillGiving = pumpManager?.status.pumpStatus.bolusing == true
        guard isUnmoved, !isInHistory, !isStillGiving else {
            debug(.apsManager, "Unanswered SMB: given or not sure, nothing is sent")
            return
        }
        if let reason = reasonAgainstNewLoop(after: loopStart) {
            debug(.apsManager, "Unanswered SMB: not given, but no loop, \(reason)")
            return
        }
        debug(.apsManager, "Unanswered SMB: not given, a new loop starts")
        loop(betweenValues: true)
    }

    // MARK: - Late call of the pump

    /// Only when nothing was sent. After a command without an answer the pump may have got the bolus.
    private func noteUnreachedLoop(start: Date, after error: Error) {
        guard case let .pumpError(pumpError)? = error as? APSError, PumpFailure(pumpError) == .notSent else {
            unreachedLoop = nil
            return
        }
        unreachedLoop = start
    }

    /// The Dana sometimes takes no connection for half a minute and then one some minutes later, when nobody waits for it
    /// any more. This wakes iAPS. Instead of waiting for the next glucose value the pump is read and a new loop starts.
    /// The old recommendation is not sent: everything is calculated again.
    private func pumpHasCalledLate() {
        guard let failed = unreachedLoop else { return }
        if let reason = reasonAgainstLateLoop(failed) {
            debug(.apsManager, "Late call of the pump: no loop, \(reason)")
            return
        }

        debug(.apsManager, "Late call of the pump: a new loop, the last one failed \(Int(Date().timeIntervalSince(failed))) s ago")
        let time = BackgroundTime(name: "Late call of the pump") {}
        // The Dana first closes the connection which came too late
        processQueue.asyncAfter(deadline: .now() + Config.retryDelayNotSent) { [weak self] in
            guard let self else { return time.end() }
            if let reason = self.reasonAgainstLateLoop(failed) {
                debug(.apsManager, "Late call of the pump: no loop, \(reason)")
                return time.end()
            }
            self.deviceDataManager.readPump { [weak self] in
                guard let self else { return time.end() }
                self.processQueue.async {
                    defer { time.end() }
                    if let reason = self.reasonAgainstLateLoop(failed) {
                        debug(.apsManager, "Late call of the pump: no loop, \(reason)")
                        return
                    }
                    self.loop(betweenValues: true)
                }
            }
        }
    }

    private func reasonAgainstLateLoop(_ failed: Date) -> String? {
        if unreachedLoop == nil { return "the last loop is done" }
        return reasonAgainstNewLoop(after: failed)
    }

    /// Everything which must still be as it was when the loop failed
    private func reasonAgainstNewLoop(after failed: Date) -> String? {
        if !settings.closedLoop { return "the loop is open" }
        if appCoordinator.isLooping.value || lastStartLoopDate > failed { return "a new loop has started" }
        if pumpRetry != nil || pumpRetryStarted != nil { return "the second try is on its way" }
        if otherDeliveryDate > failed { return "insulin was changed by hand" }
        if activeBolusView() { return "the bolus view is open" }
        return verifyStatus()?.localizedDescription
    }

    // MARK: - Clock of the pump

    /// Once a day, after a loop which had nothing to send, so that it never stands in the way of insulin.
    /// When it does not work, the next quiet loop tries again.
    private func setPumpClockIfQuiet() {
        let now = Date()
        let today = Calendar.current.startOfDay(for: now)
        guard pumpClockSetDate < today,
              now.timeIntervalSince(today) >= Config.clockAwayFromMidnight,
              Calendar.current.startOfDay(for: now.addingTimeInterval(Config.clockAwayFromMidnight)) == today,
              PumpClock.canBeSet(for: pumpManager),
              let suggested = storage.retrieve(OpenAPS.Enact.suggested, as: Suggestion.self),
              suggested.rate == nil, suggested.units == nil,
              pumpRetry == nil, pumpRetryStarted == nil,
              !activeBolusView(), verifyStatus() == nil
        else { return }

        if pumpClockTryDay != today {
            pumpClockTryDay = today
            pumpClockTries = 0
        }
        guard pumpClockTries < Config.clockTries else { return }
        pumpClockTries += 1

        let difference = PumpClock.difference(for: pumpManager).map { String(format: "%.0f", $0) } ?? "?"
        debug(.apsManager, "Pump clock: try \(pumpClockTries), difference before \(difference) s")
        let time = BackgroundTime(name: "Pump clock") {}
        PumpClock.set(for: pumpManager) { [weak self] error in
            defer { time.end() }
            if let error {
                debug(.apsManager, "Pump clock: not set, \(error.localizedDescription)")
                return
            }
            self?.pumpClockSetDate = Date()
            debug(.apsManager, "Pump clock: set")
        }
    }

    private func reportEnacted(received: Bool) {
        if let suggestion = storage.retrieve(OpenAPS.Enact.suggested, as: Suggestion.self), suggestion.deliverAt != nil {
            var enacted = suggestion
            enacted.timestamp = Date()
            enacted.recieved = received

            storage.save(enacted, as: OpenAPS.Enact.enacted)

            // Save to CoreData also. TO DO: Remove the JSON saving after some testing.
            // The previous loop's record belongs to the view context: read its date there, before going to ours.
            let previousTimestamp = CoreDataStack.shared.onViewContext { CoreDataStorage().fetchLastLoop()?.timestamp }
            coredataContext.perform {
                let saveLastLoop = LastLoop(context: self.coredataContext)
                saveLastLoop.iob = (enacted.iob ?? 0) as NSDecimalNumber
                saveLastLoop.cob = (enacted.cob ?? 0) as NSDecimalNumber
                saveLastLoop.timestamp = received ? enacted.timestamp : previousTimestamp ?? .distantPast
                try? self.coredataContext.save()
            }

            debug(.apsManager, "Suggestion enacted. Received: \(received)")
            DispatchQueue.main.async {
                self.broadcaster.notify(EnactedSuggestionObserver.self, on: .main) {
                    $0.enactedSuggestionDidUpdate(enacted)
                }
            }
            nightscout.uploadStatus()
            statistics()
        }
    }

    private func roundDecimal(_ decimal: Decimal, _ digits: Double) -> Decimal {
        let rounded = round(Double(decimal) * pow(10, digits)) / pow(10, digits)
        return Decimal(rounded)
    }

    private func roundDouble(_ double: Double, _ digits: Double) -> Double {
        let rounded = round(Double(double) * pow(10, digits)) / pow(10, digits)
        return rounded
    }

    private func medianCalculationDouble(array: [Double]) -> Double {
        guard !array.isEmpty else {
            return 0
        }
        let sorted = array.sorted()
        let length = array.count

        if length % 2 == 0 {
            return (sorted[length / 2 - 1] + sorted[length / 2]) / 2
        }
        return sorted[length / 2]
    }

    private func medianCalculation(array: [Int]) -> Double {
        guard !array.isEmpty else {
            return 0
        }
        let sorted = array.sorted()
        let length = array.count

        if length % 2 == 0 {
            return Double((sorted[length / 2 - 1] + sorted[length / 2]) / 2)
        }
        return Double(sorted[length / 2])
    }

    private func tir(_ array: [GlucoseReading]) -> (TIR: Double, hypos: Double, hypers: Double, normal_: Double) {
        let glucose = array
        let justGlucoseArray = glucose.compactMap({ each in Int(each.glucose as Int16) })
        let totalReadings = justGlucoseArray.count
        let highLimit = settings.high
        let lowLimit = settings.low
        let hyperArray = glucose.filter({ $0.glucose >= Int(highLimit) })
        let hyperReadings = hyperArray.compactMap({ each in each.glucose as Int16 }).count
        let hyperPercentage = Double(hyperReadings) / Double(totalReadings) * 100
        let hypoArray = glucose.filter({ $0.glucose <= Int(lowLimit) })
        let hypoReadings = hypoArray.compactMap({ each in each.glucose as Int16 }).count
        let hypoPercentage = Double(hypoReadings) / Double(totalReadings) * 100
        // Euglyccemic range
        let normalArray = glucose.filter({ $0.glucose >= 70 && $0.glucose <= 140 })
        let normalReadings = normalArray.compactMap({ each in each.glucose as Int16 }).count
        let normalPercentage = Double(normalReadings) / Double(totalReadings) * 100
        // TIR
        let tir = 100 - (hypoPercentage + hyperPercentage)
        return (
            roundDouble(tir, 1),
            roundDouble(hypoPercentage, 1),
            roundDouble(hyperPercentage, 1),
            roundDouble(normalPercentage, 1)
        )
    }

    private func glucoseStats(_ fetchedGlucose: [GlucoseReading])
        -> (ifcc: Double, ngsp: Double, average: Double, median: Double, sd: Double, cv: Double, readings: Double)
    {
        let glucose = fetchedGlucose
        // First date
        let last = glucose.last?.date ?? Date()
        // Last date (recent)
        let first = glucose.first?.date ?? Date()
        // Total time in days
        let numberOfDays = (first - last).timeInterval / 8.64E4
        let denominator = numberOfDays < 1 ? 1 : numberOfDays
        let justGlucoseArray = glucose.compactMap({ each in Int(each.glucose as Int16) })
        let sumReadings = justGlucoseArray.reduce(0, +)
        let countReadings = justGlucoseArray.count
        let glucoseAverage = Double(sumReadings) / Double(countReadings)
        let medianGlucose = medianCalculation(array: justGlucoseArray)
        var NGSPa1CStatisticValue = 0.0
        var IFCCa1CStatisticValue = 0.0

        NGSPa1CStatisticValue = (glucoseAverage + 46.7) / 28.7 // NGSP (%)
        IFCCa1CStatisticValue = 10.929 *
            (NGSPa1CStatisticValue - 2.152) // IFCC (mmol/mol)  A1C(mmol/mol) = 10.929 * (A1C(%) - 2.15)
        var sumOfSquares = 0.0

        for array in justGlucoseArray {
            sumOfSquares += pow(Double(array) - Double(glucoseAverage), 2)
        }
        var sd = 0.0
        var cv = 0.0
        // Avoid division by zero
        if glucoseAverage > 0 {
            sd = sqrt(sumOfSquares / Double(countReadings))
            cv = sd / Double(glucoseAverage) * 100
        }
        let conversionFactor = 0.0555
        let units = settings.units

        var output: (ifcc: Double, ngsp: Double, average: Double, median: Double, sd: Double, cv: Double, readings: Double)
        output = (
            ifcc: IFCCa1CStatisticValue,
            ngsp: NGSPa1CStatisticValue,
            average: glucoseAverage * (units == .mmolL ? conversionFactor : 1),
            median: medianGlucose * (units == .mmolL ? conversionFactor : 1),
            sd: sd * (units == .mmolL ? conversionFactor : 1), cv: cv,
            readings: Double(countReadings) / denominator
        )
        return output
    }

    private func loops(_ fetchedLoops: [LoopStatRecord]) -> Loops {
        let loops = fetchedLoops
        // First date
        let previous = loops.last?.end ?? Date()
        // Last date (recent)
        let current = loops.first?.start ?? Date()
        // Total time in days
        let totalTime = (current - previous).timeInterval / 8.64E4
        //
        let durationArray = loops.compactMap({ each in each.duration })
        let durationArrayCount = durationArray.count
        let durationAverage = durationArray.reduce(0, +) / Double(durationArrayCount) * 60
        let medianDuration = medianCalculationDouble(array: durationArray) * 60
        let max_duration = (durationArray.max() ?? 0) * 60
        let min_duration = (durationArray.min() ?? 0) * 60
        let successsNR = loops.compactMap({ each in each.loopStatus }).filter({ each in each!.contains("Success") }).count
        let errorNR = durationArrayCount - successsNR
        let total = Double(successsNR + errorNR) == 0 ? 1 : Double(successsNR + errorNR)
        let successRate: Double? = (Double(successsNR) / total) * 100
        let loopNr = totalTime <= 1 ? total : round(total / (totalTime != 0 ? totalTime : 1))
        let intervalArray = loops.compactMap({ each in each.interval as Double })
        let count = intervalArray.count != 0 ? intervalArray.count : 1
        let median_interval = medianCalculationDouble(array: intervalArray)
        let intervalAverage = intervalArray.reduce(0, +) / Double(count)
        let maximumInterval = intervalArray.max()
        let minimumInterval = intervalArray.min()

        // Loop errors
        let errorArray = loops.compactMap(\.error)
        let mostFrequentString = errorArray.mostFrequent()?.description ?? ""

        let output = Loops(
            loops: Int(loopNr),
            errors: errorNR,
            mostFrequentErrorType: errorArray.mostFrequent()?.description ?? "",
            mostFrequentErrorAmount: errorArray.filter({ $0 == mostFrequentString }).count,
            success_rate: roundDecimal(Decimal(successRate ?? 0), 1),
            avg_interval: roundDecimal(Decimal(intervalAverage), 1),
            median_interval: roundDecimal(Decimal(median_interval), 1),
            min_interval: roundDecimal(Decimal(minimumInterval ?? 0), 1),
            max_interval: roundDecimal(Decimal(maximumInterval ?? 0), 1),
            avg_duration: roundDecimal(Decimal(durationAverage), 1),
            median_duration: roundDecimal(Decimal(medianDuration), 1),
            min_duration: roundDecimal(Decimal(min_duration), 1),
            max_duration: roundDecimal(Decimal(max_duration), 1)
        )
        return output
    }

    // Add to statistics.JSON for upload to NS.
    private func statistics() {
        // statistics() runs off the main thread. What CoreDataStorage fetches belongs to the view context, so those
        // objects are only read inside onViewContext; plain values come out.
        let lastRun = CoreDataStack.shared.onViewContext { CoreDataStorage().fetchStats().first?.lastrun }
        versionCheack()
        let newVersion = UserDefaults.standard.bool(forKey: IAPSconfig.newVersion)
        // Only save and upload twice per day
        guard ((-1 * (lastRun ?? .distantPast).timeIntervalSinceNow.hours) > 10) || newVersion else {
            return
        }

        FootprintLog.log("statistics start")

        if settings.uploadStats {
            let units = settings.units
            let preferences = settingsManager.preferences

            // Carbs
            let carbTotal: Decimal = CoreDataStack.shared.onViewContext {
                CoreDataStorage().fetchMealData(interval: DateFilter.day.startDate)
                    .map({ carbs in carbs.carbs as? Decimal ?? 0 }).reduce(0, +)
            }

            // TDD
            let tddArray: [Decimal] = CoreDataStack.shared.onViewContext {
                CoreDataStorage().fetchTDD(interval: DateFilter.fourteenDays.startDate)
                    .map({ insulin in insulin.tdd as? Decimal ?? 0 })
            }
            var currentTDD: Decimal = 0
            var tddTotalAverage: Decimal = 0
            if !tddArray.isEmpty {
                currentTDD = tddArray[0]
                tddTotalAverage = tddArray.reduce(0, +) / Decimal(tddArray.count)
            }
            // As the pump counts it
            let pumpInsulin = PumpCounter.shared.current
            if let pumpInsulin { currentTDD = pumpInsulin.bolus + pumpInsulin.basal }
            if PumpCounter.shared.isUsedByAlgorithm {
                let totals = PumpCounter.shared.totals.map(\.units)
                if !totals.isEmpty { tddTotalAverage = Decimal(totals.reduce(0, +) / Double(totals.count)) }
            }

            var algo_ = "Oref0"

            if settings.autoisf {
                algo_ = "Auto ISF"
            } else if preferences.sigmoid, preferences.enableDynamicCR {
                algo_ = "Dynamic ISF + CR: Sigmoid"
            } else if preferences.sigmoid, !preferences.enableDynamicCR {
                algo_ = "Dynamic ISF: Sigmoid"
            } else if preferences.useNewFormula, preferences.enableDynamicCR {
                algo_ = "Dynamic ISF + CR: Logarithmic"
            } else if preferences.useNewFormula, !preferences.sigmoid,!preferences.enableDynamicCR {
                algo_ = "Dynamic ISF: Logarithmic"
            }

            let af = preferences.adjustmentFactor
            let insulin_type = preferences.curve
            let buildDate = Bundle.main.buildDate
            let version = Bundle.main.releaseVersionNumber
            let build = Bundle.main.buildVersionNumber

            // Read branch information from branch.txt instead of infoDictionary
            let branch = branch()
            let copyrightNotice_ = Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String ?? ""
            let pump_ = pumpManager?.localizedTitle ?? ""
//            let cgm = settings.cgm
            let file = OpenAPS.Monitor.statistics
            var iPa: Decimal = 75
            if preferences.useCustomPeakTime {
                iPa = preferences.insulinPeakTime
            } else if preferences.curve.rawValue == "rapid-acting" {
                iPa = 65
            } else if preferences.curve.rawValue == "ultra-rapid" {
                iPa = 50
            }
            // CGM Readings
            // One fetch, copied to plain values; the shorter periods are cut from it (newest first, as before).
            let glucose = CoreDataStorage().fetchGlucoseValues(interval: DateFilter.total.startDate) // Total
            let since: (NSDate) -> [GlucoseReading] = { start in
                glucose.filter { ($0.date ?? .distantPast) > start as Date }
            }
            let glucose_24 = since(DateFilter.day.startDate) // Day
            let glucose_7 = since(DateFilter.week.startDate) // Week
            let glucose_30 = since(DateFilter.month.startDate) // Month

            // First date
            let previous = glucose.last?.date ?? Date()
            // Last date (recent)
            let current = glucose.first?.date ?? Date()
            // Total time in days
            let numberOfDays = (current - previous).timeInterval / 8.64E4

            // Get glucose computations for every case
            let oneDayGlucose = glucoseStats(glucose_24)
            let sevenDaysGlucose = glucoseStats(glucose_7)
            let thirtyDaysGlucose = glucoseStats(glucose_30)
            let totalDaysGlucose = glucoseStats(glucose)

            let median = Durations(
                day: roundDecimal(Decimal(oneDayGlucose.median), 1),
                week: roundDecimal(Decimal(sevenDaysGlucose.median), 1),
                month: roundDecimal(Decimal(thirtyDaysGlucose.median), 1),
                total: roundDecimal(Decimal(totalDaysGlucose.median), 1)
            )

            let overrideHbA1cUnit = settings.overrideHbA1cUnit

            let hbs = Durations(
                day: ((units == .mmolL && !overrideHbA1cUnit) || (units == .mgdL && overrideHbA1cUnit)) ?
                    roundDecimal(Decimal(oneDayGlucose.ifcc), 1) : roundDecimal(Decimal(oneDayGlucose.ngsp), 1),
                week: ((units == .mmolL && !overrideHbA1cUnit) || (units == .mgdL && overrideHbA1cUnit)) ?
                    roundDecimal(Decimal(sevenDaysGlucose.ifcc), 1) : roundDecimal(Decimal(sevenDaysGlucose.ngsp), 1),
                month: ((units == .mmolL && !overrideHbA1cUnit) || (units == .mgdL && overrideHbA1cUnit)) ?
                    roundDecimal(Decimal(thirtyDaysGlucose.ifcc), 1) : roundDecimal(Decimal(thirtyDaysGlucose.ngsp), 1),
                total: ((units == .mmolL && !overrideHbA1cUnit) || (units == .mgdL && overrideHbA1cUnit)) ?
                    roundDecimal(Decimal(totalDaysGlucose.ifcc), 1) : roundDecimal(Decimal(totalDaysGlucose.ngsp), 1)
            )

            var oneDay_: (TIR: Double, hypos: Double, hypers: Double, normal_: Double) = (0.0, 0.0, 0.0, 0.0)
            var sevenDays_: (TIR: Double, hypos: Double, hypers: Double, normal_: Double) = (0.0, 0.0, 0.0, 0.0)
            var thirtyDays_: (TIR: Double, hypos: Double, hypers: Double, normal_: Double) = (0.0, 0.0, 0.0, 0.0)
            var totalDays_: (TIR: Double, hypos: Double, hypers: Double, normal_: Double) = (0.0, 0.0, 0.0, 0.0)
            // Get TIR computations for every case
            oneDay_ = tir(glucose_24)
            sevenDays_ = tir(glucose_7)
            thirtyDays_ = tir(glucose_30)
            totalDays_ = tir(glucose)

            let tir = Durations(
                day: roundDecimal(Decimal(oneDay_.TIR), 1),
                week: roundDecimal(Decimal(sevenDays_.TIR), 1),
                month: roundDecimal(Decimal(thirtyDays_.TIR), 1),
                total: roundDecimal(Decimal(totalDays_.TIR), 1)
            )
            let hypo = Durations(
                day: Decimal(oneDay_.hypos),
                week: Decimal(sevenDays_.hypos),
                month: Decimal(thirtyDays_.hypos),
                total: Decimal(totalDays_.hypos)
            )
            let hyper = Durations(
                day: Decimal(oneDay_.hypers),
                week: Decimal(sevenDays_.hypers),
                month: Decimal(thirtyDays_.hypers),
                total: Decimal(totalDays_.hypers)
            )
            let normal = Durations(
                day: Decimal(oneDay_.normal_),
                week: Decimal(sevenDays_.normal_),
                month: Decimal(thirtyDays_.normal_),
                total: Decimal(totalDays_.normal_)
            )
            let range = Threshold(
                low: units == .mmolL ? roundDecimal(settings.low.asMmolL, 1) :
                    roundDecimal(settings.low, 0),
                high: units == .mmolL ? roundDecimal(settings.high.asMmolL, 1) :
                    roundDecimal(settings.high, 0)
            )
            let TimeInRange = TIRs(
                TIR: tir,
                Hypos: hypo,
                Hypers: hyper,
                Threshold: range,
                Euglycemic: normal
            )
            let avgs = Durations(
                day: roundDecimal(Decimal(oneDayGlucose.average), 1),
                week: roundDecimal(Decimal(sevenDaysGlucose.average), 1),
                month: roundDecimal(Decimal(thirtyDaysGlucose.average), 1),
                total: roundDecimal(Decimal(totalDaysGlucose.average), 1)
            )
            let avg = Averages(Average: avgs, Median: median)
            // Standard Deviations
            let standardDeviations = Durations(
                day: roundDecimal(Decimal(oneDayGlucose.sd), 1),
                week: roundDecimal(Decimal(sevenDaysGlucose.sd), 1),
                month: roundDecimal(Decimal(thirtyDaysGlucose.sd), 1),
                total: roundDecimal(Decimal(totalDaysGlucose.sd), 1)
            )
            // CV = standard deviation / sample mean x 100
            let cvs = Durations(
                day: roundDecimal(Decimal(oneDayGlucose.cv), 1),
                week: roundDecimal(Decimal(sevenDaysGlucose.cv), 1),
                month: roundDecimal(Decimal(thirtyDaysGlucose.cv), 1),
                total: roundDecimal(Decimal(totalDaysGlucose.cv), 1)
            )
            let variance = Variance(SD: standardDeviations, CV: cvs)

            // Loops
            // Compute LoopStats for 24 hours. These records live in our own background context, so they are
            // fetched and read on its queue.
            let oneDayLoops = coredataContext.performAndWait { () -> Loops in
                var lsr = [LoopStatRecord]()
                let requestLSR = LoopStatRecord.fetchRequest() as NSFetchRequest<LoopStatRecord>
                requestLSR.predicate = NSPredicate(
                    format: "interval > 0 AND start > %@",
                    Date().addingTimeInterval(-24.hours.timeInterval) as NSDate
                )
                let sortLSR = NSSortDescriptor(key: "start", ascending: false)
                requestLSR.sortDescriptors = [sortLSR]
                try? lsr = coredataContext.fetch(requestLSR)
                return loops(lsr)
            }
            let loopstat = LoopCycles(
                loops: oneDayLoops.loops,
                errors: oneDayLoops.errors,
                mostFrequentErrorType: oneDayLoops.mostFrequentErrorType,
                mostFrequentErrorAmount: oneDayLoops.mostFrequentErrorAmount,
                readings: Int(oneDayGlucose.readings),
                success_rate: oneDayLoops.success_rate,
                avg_interval: oneDayLoops.avg_interval,
                median_interval: oneDayLoops.median_interval,
                min_interval: oneDayLoops.min_interval,
                max_interval: oneDayLoops.max_interval,
                avg_duration: oneDayLoops.avg_duration,
                median_duration: oneDayLoops.median_duration,
                min_duration: oneDayLoops.min_duration,
                max_duration: oneDayLoops.max_duration
            )

            // Insulin
            let insulinDistribution = CoreDataStack.shared
                .onViewContext { () -> (bolus: Decimal, tempBasal: Decimal, scheduledBasal: Decimal)? in
                    guard let latest = CoreDataStorage().fetchInsulinDistribution().first else { return nil }
                    return (
                        (latest.bolus ?? 0) as Decimal,
                        (latest.tempBasal ?? 0) as Decimal,
                        (latest.scheduledBasal ?? 0) as Decimal
                    )
                }
            var insulin = Ins(
                TDD: 0,
                bolus: 0,
                temp_basal: 0,
                scheduled_basal: 0,
                total_average: 0
            )

            insulin = Ins(
                TDD: roundDecimal(currentTDD, 2),
                bolus: pumpInsulin?.bolus ?? insulinDistribution?.bolus ?? 0,
                temp_basal: pumpInsulin?.basal ?? insulinDistribution?.tempBasal ?? 0,
                scheduled_basal: insulinDistribution?.scheduledBasal ?? 0,
                total_average: roundDecimal(tddTotalAverage, 1)
            )

            let hbA1cUnit = !overrideHbA1cUnit ? (units == .mmolL ? "mmol/mol" : "%") : (units == .mmolL ? "%" : "mmol/mol")

            let dailystat = Statistics(
                created_at: Date(),
                iPhone: UIDevice.current.getDeviceId,
                iOS: UIDevice.current.getOSInfo,
                Build_Version: version ?? "",
                Build_Number: build ?? "1",
                Branch: branch,
                CopyRightNotice: String(copyrightNotice_.prefix(32)),
                Build_Date: buildDate,
                Algorithm: algo_,
                AdjustmentFactor: af,
                Pump: pump_,
                CGM: KnownPlugins.cgmIdForStatistics(for: deviceDataManager.cgmManager) ?? "",
                insulinType: insulin_type.rawValue,
                peakActivityTime: iPa,
                Carbs_24h: carbTotal,
                GlucoseStorage_Days: Decimal(roundDouble(numberOfDays, 1)),
                Statistics: Stats(
                    Distribution: TimeInRange,
                    Glucose: avg,
                    HbA1c: hbs, Units: Units(Glucose: units.rawValue, HbA1c: hbA1cUnit),
                    LoopCycles: loopstat,
                    Insulin: insulin,
                    Variance: variance
                ),
                id: getIdentifier(),
                dob: settings.birthDate,
                sex: settings.sexSetting,
                Memory: MemoryMetricsService.shared.snapshot(full: true)
            )
            storage.save(dailystat, as: file)
            nightscout.uploadStatistics(dailystat: dailystat)
        } else {
            let json = BareMinimum(
                id: getIdentifier(),
                created_at: Date.now,
                Build_Version: Bundle.main.releaseVersionNumber ?? "UnKnown", Branch: branch(),
                Memory: MemoryMetricsService.shared.snapshot(full: false)
            )
            nightscout.uploadVersion(json: json)
        }
        FootprintLog.log("statistics end")
    }

    private func getIdentifier() -> String {
        var identfier = keychain.getValue(String.self, forKey: IAPSconfig.id) ?? ""
        guard identfier.count > 1 else {
            identfier = UUID().uuidString
            keychain.setValue(identfier, forKey: IAPSconfig.id)
            return identfier
        }
        return identfier
    }

    /// Daily version check: refresh when the stored one is older than 23 h, or when there is
    /// none yet (a fresh install used to wait for Settings to ask). fetchVersion allows one
    /// attempt an hour, so this cannot repeat on every loop while the server is unreachable,
    /// which the old "any loop in an even hour" gate did.
    private func versionCheack() {
        let lastDate = CoreDataStack.shared.onViewContext { CoreDataStorage().fetchVNr()?.date }
        if (lastDate ?? .distantPast) < Date.now.addingTimeInterval(-23.hours.timeInterval) {
            nightscout.fetchVersion()
        }
    }

    private func activeBolusView() -> Bool {
        let defaults = UserDefaults.standard
        return defaults.bool(forKey: IAPSconfig.inBolusView)
    }

    private func branch() -> String {
        Bundle.main.gitBranch ?? "Unknown"
    }

    private func loopStats(loopStatRecord: LoopStats, error: Error?) {
        coredataContext.performAndWait {
            let nLS = LoopStatRecord(context: self.coredataContext)
            nLS.start = loopStatRecord.start
            nLS.end = loopStatRecord.end ?? Date()
            nLS.loopStatus = loopStatRecord.loopStatus
            nLS.duration = loopStatRecord.duration ?? 0.0
            nLS.interval = loopStatRecord.interval ?? 0.0
            if let error = error {
                nLS.error = error.localizedDescription.string
            }

            try? self.coredataContext.save()
        }
    }

    private func processError(_ error: Error) {
        warning(.apsManager, "\(error.localizedDescription)")
        lastError.send(error)
    }

    private func createBolusReporter() {
        bolusReporter = pumpManager?.createBolusProgressReporter(reportingOn: processQueue)
        bolusReporter?.addObserver(self)
    }

    private func clearBolusReporter() {
        bolusReporter?.removeObserver(self)
        bolusReporter = nil
        processQueue.asyncAfter(deadline: .now() + 0.5) {
            // While it is being stopped the card stays, endStop() takes it away
            guard !(self.bolusStop.value?.isOpen ?? false) else { return }
            self.bolusProgress.send(nil)
        }
    }
}

private extension PumpManager {
    func enactTempBasal(unitsPerHour: Double, for duration: TimeInterval) -> AnyPublisher<DoseEntry?, Error> {
        Future { promise in
            self.enactTempBasal(unitsPerHour: unitsPerHour, for: duration) { error in
                if let error = error {
                    debug(.apsManager, "Temp basal failed: \(unitsPerHour) for: \(duration)")
                    promise(.failure(error))
                } else {
                    debug(.apsManager, "Temp basal succeeded: \(unitsPerHour) for: \(duration)")
                    promise(.success(nil))
                }
            }
        }
        .mapError { APSError.pumpError($0) }
        .eraseToAnyPublisher()
    }

    func enactBolus(units: Double, automatic: Bool) -> AnyPublisher<DoseEntry?, Error> {
        Future { promise in
            // convert automatic
            let automaticValue = automatic ? BolusActivationType.automatic : BolusActivationType.manualRecommendationAccepted

            self.enactBolus(units: units, activationType: automaticValue) { error in
                if let error = error {
                    debug(.apsManager, "Bolus failed: \(units)")
                    promise(.failure(error))
                } else {
                    debug(.apsManager, "Bolus succeeded: \(units)")
                    promise(.success(nil))
                }
            }
        }
        .mapError { APSError.pumpError($0) }
        .eraseToAnyPublisher()
    }

    func cancelBolus() -> AnyPublisher<DoseEntry?, Error> {
        Future { promise in
            self.cancelBolus { result in
                switch result {
                case let .success(dose):
                    debug(.apsManager, "Cancel Bolus succeeded")
                    promise(.success(dose))
                case let .failure(error):
                    debug(.apsManager, "Cancel Bolus failed")
                    promise(.failure(error))
                }
            }
        }
        .mapError { APSError.pumpError($0) }
        .eraseToAnyPublisher()
    }

    func suspendDelivery() -> AnyPublisher<Void, Error> {
        Future { promise in
            self.suspendDelivery { error in
                if let error = error {
                    promise(.failure(error))
                } else {
                    promise(.success(()))
                }
            }
        }
        .mapError { APSError.pumpError($0) }
        .eraseToAnyPublisher()
    }

    func resumeDelivery() -> AnyPublisher<Void, Error> {
        Future { promise in
            self.resumeDelivery { error in
                if let error = error {
                    promise(.failure(error))
                } else {
                    promise(.success(()))
                }
            }
        }
        .mapError { APSError.pumpError($0) }
        .eraseToAnyPublisher()
    }
}

extension BaseAPSManager: PumpManagerStatusObserver {
    func pumpManager(_: PumpManager, didUpdate status: PumpManagerStatus, oldStatus _: PumpManagerStatus) {
        let percent = Int((status.pumpBatteryChargeRemaining ?? 1) * 100)
        let battery = Battery(
            percent: percent,
            voltage: nil,
            string: percent > 10 ? .normal : .low,
            display: status.pumpBatteryChargeRemaining != nil
        )
        storage.save(battery, as: OpenAPS.Monitor.battery)
        storage.save(status.pumpStatus, as: OpenAPS.Monitor.status)
    }
}

extension BaseAPSManager: DoseProgressObserver {
    func doseProgressReporterDidUpdate(_ doseProgressReporter: DoseProgressReporter) {
        bolusProgress.send(Decimal(doseProgressReporter.progress.percentComplete))
        if let stop = bolusStop.value, stop.isOpen {
            let progress = min(Decimal(doseProgressReporter.progress.percentComplete), 1)
            bolusStop.value?.delivered = stop.amount * progress
        }
        if doseProgressReporter.progress.isComplete {
            if let stop = bolusStop.value { endStop(stop.id, .finished) }
            clearBolusReporter()
        }
    }
}

extension PumpManagerStatus {
    var pumpStatus: PumpStatus {
        let bolusing = bolusState != .noBolus
        let suspended = basalDeliveryState?.isSuspended ?? true
        let type = suspended ? StatusType.suspended : (bolusing ? .bolusing : .normal)
        return PumpStatus(status: type, bolusing: bolusing, suspended: suspended, timestamp: Date())
    }
}
