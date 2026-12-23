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
    @Published var isConfirmationViewActive = false {
        didSet {
            confirmationTimeout = nil
            if isConfirmationViewActive {
                confirmationTimeout = Just(())
                    .delay(for: 30, scheduler: DispatchQueue.main)
                    .sink {
                        WKInterfaceDevice.current().play(.retry)
                        self.isConfirmationViewActive = false
                    }
            }
        }
    }

    @Published var isConfirmationBolusViewActive = false
    @Published var confirmationSuccess: Bool?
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
        confirmationSuccess = nil
        isConfirmationViewActive = true
        isCarbsViewActive = false
        // The recommendation from before the meal is not valid any more
        lastUpdate = .distantPast
        let message: [String: Any] = ["carbs": carbs, "fat": fat, "protein": protein, "openBolus": openBolus]
        session.sendMessage(message, replyHandler: { reply in
            self.completionHandler(reply)
            if let ok = reply["confirmation"] as? Bool, ok, openBolus {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    self.isBolusViewActive = true
                }
            }
        }) { error in
            print(error.localizedDescription)
            DispatchQueue.main.async {
                self.confirmation(false)
            }
        }
    }

    func enactTempTarget(id: String) {
        confirmationSuccess = nil
        isConfirmationViewActive = true
        isTempTargetViewActive = false
        isOverridesViewActive = false
        session.sendMessage(["tempTarget": id], replyHandler: completionHandler) { error in
            print(error.localizedDescription)
            DispatchQueue.main.async {
                self.confirmation(false)
            }
        }
    }

    func enactOverride(id: String) {
        confirmationSuccess = nil
        isConfirmationViewActive = true
        isOverridesViewActive = false
        session.sendMessage(["override": id], replyHandler: completionHandler) { error in
            print(error.localizedDescription)
            DispatchQueue.main.async {
                self.confirmation(false)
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

        confirmationSuccess = nil
        isConfirmationViewActive = true
        session.sendMessage(["bolus": amount], replyHandler: completionHandler) { error in
            print(error.localizedDescription)
            DispatchQueue.main.async {
                self.confirmation(false)
            }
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

    private func completionHandler(_ reply: [String: Any]) {
        if let ok = reply["confirmation"] as? Bool {
            DispatchQueue.main.async {
                self.confirmation(ok)
            }
        } else {
            DispatchQueue.main.async {
                self.confirmation(false)
            }
        }
    }

    private func confirmation(_ ok: Bool) {
        WKInterfaceDevice.current().play(ok ? .success : .failure)
        withAnimation {
            confirmationSuccess = ok
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            withAnimation {
                self.isConfirmationViewActive = false
            }
        }
    }

    private func processState(_ state: WatchState) {
        let isNewGlucose = state.glucoseDate != glucoseDate || full?.glucose != state.glucose
        apply(state)
        lastUpdate = Date()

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

    func session(_: WCSession, didReceiveMessage _: [String: Any]) {}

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
        let quiet = state
        DispatchQueue.main.async {
            // It was on its way for a while and must not replace a newer one
            if let new = quiet.glucoseDate, let shown = self.glucoseDate, new <= shown { return }
            let update = self.lastUpdate
            self.processState(quiet)
            self.lastUpdate = update
        }
    }
}
