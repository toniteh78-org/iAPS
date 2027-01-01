import CoreBluetooth
import Foundation

/// TEST. Keeps the connection to the pump open after a command, so the next command does not have to connect first.
///
/// It is the normal mode (`InteractiveBluetoothManager`) with one difference: `disconnect` does not close a healthy
/// connection. Everything else, the deadlines included, is the normal mode:
/// - The connection has been closed by the pump or by iOS: the next command connects as usual.
/// - The connection is open but the pump is silent: it is closed before the command is sent, and the command connects
///   as usual. The check is a keep alive message, so no command which gives insulin is ever sent twice from here.
///
/// The log tells how long the pump keeps an idle connection. All lines start with "Hold:".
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
        checkOpenConnection()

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

        super.centralManager(central, didConnect: peripheral)
    }

    override func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        let who = isClosedByUs ? "by iAPS" : "by the pump or iOS (\(error?.localizedDescription ?? "no reason given"))"
        report("Hold: connection closed \(who), open for \(seconds(connectedAt)), last answer \(seconds(lastAnswerAt)) ago")

        connectedAt = nil
        lastAnswerAt = nil
        isClosedByUs = false
        _policy.mutate { $0.isSuspect = false }

        super.centralManager(central, didDisconnectPeripheral: peripheral, error: error)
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

                report("Hold: no answer after \(idle) without a command")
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
