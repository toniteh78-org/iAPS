import ClockKit
import Combine
import Foundation
import SwiftUI
import WatchConnectivity

enum AwConfig: String, CaseIterable, Identifiable, Codable {
    var id: String { rawValue }
    case HR
    case BGTarget
    case steps
    case isf
    case override
}

class WatchStateModel: NSObject, ObservableObject {
    static let shared = WatchStateModel()

    var session: WCSession

    /// The whole last state, for the curve and the pump
    @Published var full: WatchState?

    @Published var glucose = "00"
    @Published var trend = "→"
    @Published var delta = "+00"
    @Published var lastLoopDate: Date?
    @Published var glucoseDate: Date?
    @Published var bolusIncrement: Decimal?
    @Published var maxCOB: Decimal?
    @Published var maxBolus: Decimal?
    @Published var bolusRecommended: Decimal?
    @Published var carbsRequired: Decimal?
    @Published var iob: Decimal?
    @Published var cob: Decimal?
    @Published var tempTargets: [TempTargetWatchPreset] = []
    @Published var overrides: [OverridePresets_] = []
    @Published var bolusAfterCarbs = true
    @Published var isCarbsViewActive = false
    @Published var isOverridesViewActive = false
    @Published var isTempTargetViewActive = false
    @Published var isBolusViewActive = false
    @Published var displayOnWatch: AwConfig = .BGTarget
    @Published var displayFatAndProteinOnWatch = false
    @Published var confirmBolusFaster = false
    @Published var useNewCalc = false
    @Published var eventualBG = ""
    @Published var profilesOrTempTargets = true
    @Published var watchButtons: WatchButtons = .both
    @Published var isConfirmationViewActive = false {
        didSet {
            confirmationTimeout = nil
            if isConfirmationViewActive {
                confirmationTimeout = Just(())
                    .delay(for: 30, scheduler: DispatchQueue.main)
                    .sink {
                        // Nobody knows whether it arrived. This stays on the screen until it is closed.
                        WKInterfaceDevice.current().play(.retry)
                        withAnimation { self.confirmationSuccess = false }
                    }
            }
        }
    }

    @Published var isConfirmationBolusViewActive = false

    /// The bolus which the pump is giving, and when it was last heard of
    @Published var bolus: WatchBolus?
    private var bolusDate: Date = .distantPast
    /// The bolus on the screen with the stop button
    @Published var bolusToStop: WatchBolus?
    @Published var bolusStop: BolusStop = .ready
    private var stopAttempt: UUID?

    enum BolusStop: Equatable {
        case ready
        case sending
        /// Confirmed by the pump
        case stopped(delivered: Double?, amount: Double?)
        /// The message has not reached the phone: the bolus goes on
        case noPhone
        /// The pump or its connection has refused
        case failed(String)
        /// Sent, but nothing came back
        case unknown
        case finished
    }

    @Published var confirmationSuccess: Bool?
    /// What has been sent, for the screen with the tick
    @Published private(set) var confirmationSubject: WatchConfirmation?
    /// Belongs to one message, so that a late answer never confirms the next one
    private var confirmationID: UUID?
    @Published var lastUpdate: Date = .distantPast
    @Published var timerDate = Date()
    @Published var pendingBolus: Double?
    @Published var isf: Decimal?
    @Published var override: String?
    @Published var target: Decimal?
    @Published var carbRatio: Decimal?
    @Published var eventualGlucose: Decimal?
    @Published var deltaBG: Decimal?
    @Published var minPredBG: Decimal?

    private var lifetime = Set<AnyCancellable>()
    private var confirmationTimeout: AnyCancellable?
    let timer = Timer.publish(every: 10, on: .main, in: .common).autoconnect()

    init(session: WCSession = .default) {
        self.session = session
        super.init()

        if let saved = Self.savedState() {
            // Shown until the phone answers. An old recommendation is never offered.
            var state = saved
            state.bolusRecommended = nil
            state.bolus = nil
            apply(state)
        }

        session.delegate = self
        session.activate()
    }

    // MARK: Saved state, also for the watch face

    private static let savedKey = "watch.lastState"

    static func savedState() -> WatchState? {
        UserDefaults.standard.data(forKey: savedKey).flatMap { try? JSONDecoder().decode(WatchState.self, from: $0) }
    }

    /// The glucose is too old to rely on
    var isGlucoseOld: Bool {
        timerDate.timeIntervalSince(glucoseDate ?? .distantPast) > WatchFormat.oldAfter
    }

    /// Only from a fresh answer of the phone and with a fresh glucose
    var freshRecommendation: Decimal? {
        guard useNewCalc, !isGlucoseOld, Date().timeIntervalSince(lastUpdate) < 60 else { return nil }
        return bolusRecommended
    }

    func addMeal(_ carbs: Int, fat: Int, protein: Int, openBolus: Bool) {
        let id = awaitConfirmation(.meal(carbs: carbs, fat: fat, protein: protein))
        isCarbsViewActive = false
        // The recommendation from before the meal is not valid any more
        lastUpdate = .distantPast
        let message: [String: Any] = ["carbs": carbs, "fat": fat, "protein": protein, "openBolus": openBolus]
        session.sendMessage(message, replyHandler: { reply in
            self.completionHandler(reply, id)
            if let ok = reply["confirmation"] as? Bool, ok, openBolus {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    self.isBolusViewActive = true
                }
            }
        }) { error in
            print(error.localizedDescription)
            DispatchQueue.main.async {
                self.confirmation(false, id)
            }
        }
    }

    func enactTempTarget(id: String) {
        let message = awaitConfirmation(.target(tempTargets, id: id))
        isTempTargetViewActive = false
        isOverridesViewActive = false
        session.sendMessage(["tempTarget": id], replyHandler: { self.completionHandler($0, message) }) { error in
            print(error.localizedDescription)
            DispatchQueue.main.async {
                self.confirmation(false, message)
            }
        }
    }

    func enactOverride(id: String) {
        let message = awaitConfirmation(.profile(overrides, id: id))
        isOverridesViewActive = false
        session.sendMessage(["override": id], replyHandler: { self.completionHandler($0, message) }) { error in
            print(error.localizedDescription)
            DispatchQueue.main.async {
                self.confirmation(false, message)
            }
        }
    }

    func addBolus(amount: Double) {
        // The confirmation is shown inside the bolus sheet, there it has the crown for itself
        pendingBolus = amount
        isConfirmationBolusViewActive = true
    }

    /// The sheet was closed or cancelled: nothing may be sent any more
    func forgetBolus() {
        pendingBolus = nil
        isConfirmationBolusViewActive = false
    }

    func enactBolus() {
        let amount = pendingBolus
        forgetBolus()
        guard let amount, amount > 0 else { return }
        isBolusViewActive = false

        let message = awaitConfirmation(.bolus(amount))
        session.sendMessage(["bolus": amount], replyHandler: { self.completionHandler($0, message) }) { error in
            print(error.localizedDescription)
            DispatchQueue.main.async {
                self.confirmation(false, message)
            }
        }
    }

    // MARK: The running bolus

    /// Not shown any more when the phone was silent for too long
    var runningBolus: WatchBolus? {
        timerDate.timeIntervalSince(bolusDate) < 300 ? bolus : nil
    }

    func openStop() {
        guard let bolus = runningBolus else { return }
        stopAttempt = nil
        bolusStop = .ready
        bolusToStop = bolus
    }

    func closeStop() {
        // A stop on its way is not taken back, only its answer is not shown
        stopAttempt = nil
        bolusToStop = nil
        bolusStop = .ready
    }

    func stopBolus() {
        guard let id = bolusToStop?.id, bolusStop != .sending else { return }
        WKInterfaceDevice.current().play(.click)

        guard session.activationState == .activated, session.isReachable else {
            finishStop(.noPhone)
            return
        }

        let attempt = UUID()
        stopAttempt = attempt
        bolusStop = .sending

        session.sendMessage(["stopBolus": id], replyHandler: { reply in
            DispatchQueue.main.async {
                guard self.stopAttempt == attempt else { return }
                self.finishStop(Self.result(reply))
            }
        }) { error in
            print(error.localizedDescription)
            let code = (error as? WCError)?.code
            let isUndelivered = code == .notReachable || code == .deliveryFailed || code == .sessionNotActivated
            DispatchQueue.main.async {
                guard self.stopAttempt == attempt else { return }
                self.finishStop(isUndelivered ? .noPhone : .unknown)
            }
        }

        // The phone answers after 25 seconds at the latest
        DispatchQueue.main.asyncAfter(deadline: .now() + 32) {
            guard self.stopAttempt == attempt, self.bolusStop == .sending else { return }
            self.finishStop(.unknown)
        }
    }

    private static func result(_ reply: [String: Any]) -> BolusStop {
        switch reply["stop"] as? String {
        case "stopped":
            return .stopped(delivered: reply["delivered"] as? Double, amount: reply["amount"] as? Double)
        case "failed":
            return .failed(reply["error"] as? String ?? "")
        case "finished":
            return .finished
        default:
            return .unknown
        }
    }

    private func finishStop(_ result: BolusStop) {
        if case .stopped = result {
            WKInterfaceDevice.current().play(.success)
        } else if result == .finished {
            WKInterfaceDevice.current().play(.click)
        } else {
            WKInterfaceDevice.current().play(.failure)
        }
        withAnimation { bolusStop = result }
    }

    private func bolusChanged(_ bolus: WatchBolus?) {
        self.bolus = bolus
        bolusDate = Date()
        timerDate = Date()

        // Follow it on the open screen, but never go over to another bolus
        guard let shown = bolusToStop, bolusStop == .ready else { return }
        if let bolus, bolus.id == shown.id {
            bolusToStop = bolus
        } else {
            bolusStop = .finished
        }
    }

    func requestState() {
        guard session.activationState == .activated else {
            session.activate()
            return
        }
        session.sendMessage(["stateRequest": true], replyHandler: nil) { error in
            print("WatchStateModel error: " + error.localizedDescription)
        }
    }

    // MARK: Background

    func refreshInBackground(_ completion: @escaping @MainActor() -> Void) {
        guard session.activationState == .activated, session.isReachable else {
            session.activate()
            reloadFace()
            DispatchQueue.main.async { completion() }
            return
        }
        var isDone = false
        let finish = {
            DispatchQueue.main.async {
                guard !isDone else { return }
                isDone = true
                completion()
            }
        }
        session.sendMessage(["stateRequest": true], replyHandler: { reply in
            if let data = reply["state"] as? Data { self.receive(data) }
            finish()
        }) { _ in finish() }
        // the system gives only a few seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { finish() }
    }

    private func receive(_ data: Data) {
        guard let state = try? JSONDecoder().decode(WatchState.self, from: data) else { return }
        DispatchQueue.main.async { self.processState(state) }
    }

    private func reloadFace() {
        let server = CLKComplicationServer.sharedInstance()
        server.activeComplications?.forEach { server.reloadTimeline(for: $0) }
    }

    private func completionHandler(_ reply: [String: Any], _ id: UUID) {
        let ok = reply["confirmation"] as? Bool ?? false
        DispatchQueue.main.async {
            self.confirmation(ok, id)
        }
    }

    /// Opens the screen which waits for the answer of the phone
    private func awaitConfirmation(_ subject: WatchConfirmation) -> UUID {
        let id = UUID()
        confirmationID = id
        confirmationSubject = subject
        confirmationSuccess = nil
        isConfirmationViewActive = true
        return id
    }

    private func confirmation(_ ok: Bool, _ id: UUID) {
        guard confirmationID == id else { return }
        confirmationTimeout = nil
        WKInterfaceDevice.current().play(ok ? .success : .failure)
        withAnimation {
            confirmationSuccess = ok
        }

        // Without a confirmation it stays until it is closed by hand
        guard ok else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            self.closeConfirmation(id)
        }
    }

    func closeConfirmation() {
        guard let id = confirmationID else {
            isConfirmationViewActive = false
            return
        }
        closeConfirmation(id)
    }

    private func closeConfirmation(_ id: UUID) {
        guard confirmationID == id else { return }
        confirmationID = nil
        withAnimation {
            isConfirmationViewActive = false
        }
    }

    /// isLive: straight from the phone, and not on its way for a while
    private func processState(_ state: WatchState, isLive: Bool = true) {
        let isNewGlucose = state.glucoseDate != glucoseDate || full?.glucose != state.glucose
        apply(state)
        lastUpdate = Date()
        if isLive { bolusChanged(state.bolus) }

        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: Self.savedKey)
        }
        if isNewGlucose { reloadFace() }
    }

    private func apply(_ state: WatchState) {
        full = state
        glucose = state.glucose ?? "?"
        trend = state.trend ?? "?"
        delta = state.delta ?? "?"
        glucoseDate = state.glucoseDate
        lastLoopDate = state.lastLoopDate
        bolusIncrement = state.bolusIncrement
        maxCOB = state.maxCOB
        maxBolus = state.maxBolus
        bolusRecommended = state.bolusRecommended
        carbsRequired = state.carbsRequired
        iob = state.iob
        cob = state.cob
        tempTargets = state.tempTargets
        overrides = state.overrides
        bolusAfterCarbs = state.bolusAfterCarbs ?? true
        eventualBG = state.eventualBG ?? ""
        displayOnWatch = state.displayOnWatch ?? .BGTarget
        displayFatAndProteinOnWatch = state.displayFatAndProteinOnWatch ?? false
        confirmBolusFaster = state.confirmBolusFaster ?? false
        profilesOrTempTargets = state.profilesOrTempTargets ?? true
        watchButtons = state.watchButtons ?? .both
        useNewCalc = state.useNewCalc ?? false
        isf = state.isf
        target = state.target
        carbRatio = state.carbRatio
        deltaBG = state.deltaBG
        minPredBG = state.minPredBG

        override = state.override
    }
}

extension WatchStateModel: WCSessionDelegate {
    func session(_: WCSession, activationDidCompleteWith state: WCSessionActivationState, error _: Error?) {
        print("WCSession activated: \(state == .activated)")
        requestState()
    }

    func session(_: WCSession, didReceiveMessage message: [String: Any]) {
        guard let data = message["runningBolus"] as? Data else { return }
        let bolus = data.isEmpty ? nil : try? JSONDecoder().decode(WatchBolus.self, from: data)
        DispatchQueue.main.async { self.bolusChanged(bolus) }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        print("WCSession Reachability: \(session.isReachable)")
    }

    func session(_: WCSession, didReceiveMessageData messageData: Data) {
        receive(messageData)
    }

    func session(_: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let data = userInfo["state"] as? Data { receiveQuietly(data) }
    }

    func session(_: WCSession, didReceiveApplicationContext context: [String: Any]) {
        if let data = context["state"] as? Data { receiveQuietly(data) }
    }

    /// Sent some time ago: good for the glucose, but its recommendation is not a fresh one
    private func receiveQuietly(_ data: Data) {
        guard var state = try? JSONDecoder().decode(WatchState.self, from: data) else { return }
        state.bolusRecommended = nil
        state.bolus = nil
        let quiet = state
        DispatchQueue.main.async {
            // It was on its way for a while and must not replace a newer one
            if let new = quiet.glucoseDate, let shown = self.glucoseDate, new <= shown { return }
            let update = self.lastUpdate
            self.processState(quiet, isLive: false)
            self.lastUpdate = update
        }
    }
}
