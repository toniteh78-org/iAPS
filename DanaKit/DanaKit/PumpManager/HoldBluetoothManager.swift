import CoreBluetooth
import Foundation
import UIKit

/// TEST. Keeps the connection to the pump open after a command, so the next command does not have to connect first.
///
/// It is the normal mode (`InteractiveBluetoothManager`) with one difference: `disconnect` does not close a healthy
/// connection, and a small signal keeps it alive. Everything else, the deadlines included, is the normal mode:
/// - The connection has been closed by the pump or by iOS: the next command connects as usual.
/// - The connection is open but the pump is silent: it is closed before the command is sent, and the command connects
///   as usual. The check is a keep alive message, so no command which gives insulin is ever sent twice from here.
///
/// One signal without an answer does not end the connection: the pump gets a second one first, and only when that
/// one stays without an answer too the connection is closed and made again.
///
/// The signals and the new connections are the own work of this class. A command always comes first: while one is
/// running there is no own work, and one which comes during the own work waits until that is done, mostly a part of a
/// second. Nothing is sent during a bolus, and nothing while the delivery is suspended or the pump is released.
///
/// The log tells how long the pump keeps an idle connection and how strong it is received. All lines start with
/// "Hold:".
class HoldBluetoothManager: InteractiveBluetoothManager {
    @Locked private var policy = HoldPolicy()
    @Locked private var connectedAt: Date?
    @Locked private var lastAnswerAt: Date?
    @Locked private var isClosedByUs = false

    private var isBolusing: Bool {
        guard let state = pumpManager?.state else {
            return false
        }

        // bolusDose as well, since a status update during a bolus sets bolusState to noBolus
        return state.bolusDose != nil || state.bolusState == .inProgress || state.bolusState == .canceling
    }

    private struct Work {
        /// A signal or a new connection is on its way
        var own: UUID?
        /// Commands which are just beginning
        var commands = 0
        var waiting: [() -> Void] = []
    }

    @Locked private var work = Work()
    @Locked private var rhythm = HoldRhythm()
    @Locked private var nextSignal: DispatchWorkItem?
    @Locked private var dueAt: Date?
    /// The try to connect which is running, and when the last one has failed: one failed try counts once
    @Locked private var connectingAgain: UUID?
    @Locked private var lastFailedTry: Date?
    @Locked private var shownStrength: Int?
    @Locked private var shownStrengthAt: Date?
    private let signalQueue = DispatchQueue(label: "com.DanaKit.holdQueue", qos: .utility)
    private let awake = HoldBackgroundTime()

    /// What the user wants is kept in the state, so it survives a new start of the app
    private var currentPolicy: HoldPolicy {
        var current = policy
        current.releasedUntil = pumpManager?.state.holdReleasedUntil
        current.isSuspended = pumpManager?.state.basalDeliveryOrdinal == .suspended
        return current
    }

    /// The user has released the pump for a while. A running command closes the connection when it is done
    func releaseNow() {
        report("Hold: pump released by the user")

        guard !isBolusing, !isBusy, let peripheral, isConnected else {
            return
        }

        disconnect(peripheral, force: true)
    }

    /// The pump has confirmed that the delivery is suspended. From now on its buttons are free until the resume
    func releaseAfterSuspend() {
        report("Hold: pump released, the delivery is suspended")

        guard let peripheral, isConnected else {
            return
        }

        disconnect(peripheral, force: true)
    }

    override func ensureConnected(_ completion: @escaping (ConnectionResult) -> Void, _ identifier: String = #function) {
        let isWaiting = _work.mutate { work -> Bool in
            guard work.own == nil else {
                work.waiting.append { self.ensureConnected(completion, identifier) }
                return true
            }

            work.commands += 1
            return false
        }

        guard !isWaiting else {
            return
        }

        checkOpenConnection()
        connectOrReuse(completion, identifier)
        _work.mutate { $0.commands -= 1 }
    }

    private func connectOrReuse(_ completion: @escaping (ConnectionResult) -> Void, _ identifier: String) {
        if !isConnected, !isBusy {
            _policy.mutate { $0.isSuspect = false }
        }

        super.ensureConnected({ result in
            switch result {
            case .busy,
                 .success:
                break
            default:
                self._policy.mutate { $0.isSuspect = true }
            }

            completion(result)
        }, identifier)
    }

    override func writeMessage(_ packet: DanaKitBasePacket) throws -> (any DanaParsePacketProtocol) {
        do {
            let response = try super.writeMessage(packet)
            lastAnswerAt = Date.now
            return response
        } catch {
            // Not for "A command is already running": that one says nothing about the connection
            if (error as NSError).domain == PeripheralManager.timeoutErrorDomain {
                _policy.mutate { $0.isSuspect = true }
            }

            throw error
        }
    }

    override func disconnect(_ peripheral: CBPeripheral, force: Bool) {
        guard currentPolicy.shouldClose(force: force, now: Date.now) else {
            return
        }

        isClosedByUs = true
        super.disconnect(peripheral, force: force)
    }

    override func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectedAt = Date.now
        lastAnswerAt = nil
        isClosedByUs = false
        shownStrength = nil
        shownStrengthAt = nil

        super.centralManager(central, didConnect: peripheral)
        peripheralManager?.readSignalStrength()
        scheduleSignal(after: rhythm.interval)
    }

    override func centralManagerDidUpdateState(_ central: CBCentralManager) {
        super.centralManagerDidUpdateState(central)

        if central.state == .poweredOn {
            scheduleSignal(after: 1)
        }
    }

    override func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        let who = isClosedByUs ? "by iAPS" : "by the pump or iOS (\(error?.localizedDescription ?? "no reason given"))"
        report(
            "Hold: connection closed \(who), open for \(seconds(connectedAt)), last answer \(seconds(lastAnswerAt)) ago, \(strength)"
        )

        // One which ends at once is no healthy connection. A try of this class to connect counts it by itself
        if !isClosedByUs, !isCountedByTheTry, let connectedAt, Date.now.timeIntervalSince(connectedAt) < 10 {
            _rhythm.mutate { $0.failed() }
        }

        connectedAt = nil
        lastAnswerAt = nil
        isClosedByUs = false
        _policy.mutate { $0.isSuspect = false }

        super.centralManager(central, didDisconnectPeripheral: peripheral, error: error)
        scheduleSignal(after: rhythm.pause)
    }

    // MARK: The signal

    /// By the clock, so that a signal which is overdue is sent as soon as iOS wakes the app
    private func scheduleSignal(after seconds: TimeInterval) {
        let item = DispatchWorkItem { [weak self] in
            self?.signalIsDue()
        }

        let replaced = _nextSignal.mutate { next -> DispatchWorkItem? in
            let old = next
            next = item
            return old
        }
        replaced?.cancel()

        dueAt = Date.now.addingTimeInterval(seconds)
        signalQueue.asyncAfter(wallDeadline: .now() + seconds, execute: item)
    }

    private func signalIsDue() {
        // Switched off, or the pump was removed: another manager is in use
        guard let pumpManager, pumpManager.isUsing(self), manager.state == .poweredOn else {
            awake.end()
            return
        }

        let now = Date.now
        let current = currentPolicy
        guard current.isHoldWanted(now: now) else {
            awake.end()
            // After a suspend the resume itself ends with a closed connection, and that brings the next signal
            if !current.isSuspended, let until = current.releasedUntil {
                scheduleSignal(after: max(until.timeIntervalSince(now), 1))
            }
            return
        }

        let late = now.timeIntervalSince(dueAt ?? now)
        if _rhythm.mutate({ $0.begin(late: late) }) {
            report("Hold: the app was asleep, signal \(Int(late)) s late, now every \(Int(rhythm.interval)) s")
        }
        awake.renew()

        guard let id = beginOwnWork() else {
            // A command or a bolus keeps the connection alive by itself
            scheduleSignal(after: 3)
            return
        }

        if isConnected {
            sendSignal(id)
        } else {
            connectAgain(id)
        }
    }

    private func sendSignal(_ id: UUID) {
        if isSignalAnswered() {
            _rhythm.mutate { $0.answered() }
            showStrength()
        } else if policy.isSuspect, isConnected {
            // "A command is already running" does not come here: that one says nothing about the connection
            report("Hold: no answer to the signal, a second one is sent, \(strength)")
            peripheralManager?.readSignalStrength()

            if isSignalAnswered() {
                _policy.mutate { $0.isSuspect = false }
                _rhythm.mutate { $0.answered() }
                report("Hold: the second signal was answered, the connection stays open, \(strength)")
            } else if let peripheral, isConnected {
                report("Hold: no answer to the second signal, the connection is closed and made again, \(strength)")
                _rhythm.mutate { $0.failed() }
                disconnect(peripheral, force: true)
            }
        }

        scheduleSignal(after: rhythm.interval)
        endOwnWork(id)
    }

    private func isSignalAnswered() -> Bool {
        do {
            _ = try writeMessage(DanaGeneralKeepConnection())
            return true
        } catch {
            return false
        }
    }

    // MARK: The signal strength

    private var strength: String {
        guard let value = peripheralManager?.signalStrength else {
            return "signal strength unknown"
        }

        return "signal strength \(value) dBm"
    }

    /// Written into the log when it has changed, at least once a minute, and measured again for the next signal
    private func showStrength() {
        defer { peripheralManager?.readSignalStrength() }

        guard let value = peripheralManager?.signalStrength else {
            return
        }

        let now = Date.now
        if let shown = shownStrength, let at = shownStrengthAt, abs(shown - value) < 3, now.timeIntervalSince(at) < 60 {
            return
        }

        shownStrength = value
        shownStrengthAt = now
        report("Hold: signal strength \(value) dBm")
    }

    private var isCountedByTheTry: Bool {
        if connectingAgain != nil {
            return true
        }

        guard let lastFailedTry else {
            return false
        }

        return Date.now.timeIntervalSince(lastFailedTry) < 2
    }

    /// The same way to connect as for a command, but before one needs it
    private func connectAgain(_ id: UUID) {
        report("Hold: connecting again")
        connectingAgain = id

        connectOrReuse({ result in
            self.signalQueue.async {
                // The normal mode is free again only when this completion has returned
                let deadline = Date.now.addingTimeInterval(1)
                while self.isBusy, Date.now < deadline {
                    Thread.sleep(forTimeInterval: 0.01)
                }

                if case .success = result {
                    self._rhythm.mutate { $0.answered() }
                    self.scheduleSignal(after: self.rhythm.interval)
                } else {
                    self.lastFailedTry = Date.now
                    self._rhythm.mutate { $0.failed() }
                    self.scheduleSignal(after: self.rhythm.pause)
                }
                self.endConnectingAgain(id)
                self.endOwnWork(id)
            }
        }, #function)

        // Never keep a command waiting for longer than the normal mode takes to give up
        signalQueue.asyncAfter(wallDeadline: .now() + 35) { [weak self] in
            self?.endConnectingAgain(id)
            self?.endOwnWork(id)
        }
    }

    private func endConnectingAgain(_ id: UUID) {
        _connectingAgain.mutate { current in
            if current == id {
                current = nil
            }
        }
    }

    private func beginOwnWork() -> UUID? {
        guard !isBolusing, pumpManager?.state.bolusState == .noBolus else {
            return nil
        }

        return _work.mutate { work -> UUID? in
            guard work.own == nil, work.commands == 0, !isBusy else {
                return nil
            }

            let id = UUID()
            work.own = id
            return id
        }
    }

    private func endOwnWork(_ id: UUID) {
        let waiting = _work.mutate { work -> [() -> Void] in
            guard work.own == id else {
                return []
            }

            let waiting = work.waiting
            work.own = nil
            work.waiting = []
            return waiting
        }

        for command in waiting {
            DispatchQueue.global(qos: .userInitiated).async(execute: command)
        }
    }

    /// Makes sure that an open connection is used only when the pump still answers on it
    private func checkOpenConnection() {
        guard policy.shouldCheck(isConnected: isConnected, isBusy: isBusy, isBolusing: isBolusing) else {
            return
        }

        if !policy.isSuspect {
            let idle = seconds(lastAnswerAt)

            do {
                _ = try writeMessage(DanaGeneralKeepConnection())
                report("Hold: connection reused after \(idle) without a command")
                return
            } catch {
                guard policy.isSuspect else {
                    // Another command is using the connection right now
                    return
                }

                report("Hold: no answer after \(idle) without a command, \(strength)")
            }
        }

        guard let peripheral, isConnected else {
            return
        }

        disconnect(peripheral, force: true)

        // The normal mode forgets the pump when iOS confirms the disconnect. Connecting before that moment would lose
        // the new connection
        let deadline = Date.now.addingTimeInterval(2)
        while self.peripheral != nil, Date.now < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    private func seconds(_ date: Date?) -> String {
        guard let date else {
            return "? s"
        }

        return "\(Int(Date.now.timeIntervalSince(date))) s"
    }

    private func report(_ message: String) {
        log.info(message)
        pumpManager?.logDeviceCommunication("Dana - \(message)", type: .connection)
    }
}

/// Time from iOS, so that the app is not put to sleep between two signals. It is always given back.
private final class HoldBackgroundTime {
    @Locked private var id: UIBackgroundTaskIdentifier = .invalid

    deinit {
        end()
    }

    func renew() {
        let new = UIApplication.shared.beginBackgroundTask(withName: "Dana held connection") { [weak self] in
            self?.end()
        }
        give(back: _id.mutate { id -> UIBackgroundTaskIdentifier in
            let old = id
            id = new
            return old
        })
    }

    func end() {
        give(back: _id.mutate { id -> UIBackgroundTaskIdentifier in
            let old = id
            id = .invalid
            return old
        })
    }

    private func give(back old: UIBackgroundTaskIdentifier) {
        guard old != .invalid else {
            return
        }

        UIApplication.shared.endBackgroundTask(old)
    }
}
