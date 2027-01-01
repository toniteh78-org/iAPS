import DanaKit
import Foundation
import LoopKit
import UIKit

/// Why a command to the pump failed, as far as it matters for a second try. Only the Dana tells it apart.
enum PumpFailure {
    /// There was no connection: the command was never sent
    case notSent
    /// The command was sent, but the pump did not answer. It may have been carried out.
    case noAnswer

    /// Only the Dana gets a command again by itself
    static func isKnown(for pump: PumpManager?) -> Bool { pump is DanaKitPumpManager }

    /// The Dana can be connected without ever answering. It then keeps this connection, and the next command is lost
    /// on it too. Closed here, the next try starts with a new one.
    /// Only after its own time has run out: with any other failure somebody else may be using the connection.
    static func closeSilentConnection(of pump: PumpManager?, after error: Error) -> Bool {
        guard let dana = pump as? DanaKitPumpManager,
              case let .connection(reason)? = error as? PumpManagerError,
              case let .noConnection(result)? = reason as? DanaKitPumpManagerError,
              case .timeout = result,
              dana.isBluetoothConnected
        else { return false }
        close(dana)
        return true
    }

    /// The same silence, seen before the time of the Dana has run out: connected, but the greeting is not finished.
    /// No command can be on its way then, each of them waits for the end of the greeting. The Dana reports the closed
    /// connection at once, so the next try or the loop starts sooner.
    /// Not while the pump is being set up, and not in the continuous mode, which reports nothing.
    static func closeUnansweredConnection(of pump: PumpManager?) -> Bool {
        guard let dana = pump as? DanaKitPumpManager,
              dana.isOnboarded,
              !dana.state.isUsingContinuousMode,
              dana.isBluetoothConnected,
              !dana.state.isConnected
        else { return false }
        close(dana)
        return true
    }

    /// For the window "Connection to the pump". Only looks.
    static func link(of pump: PumpManager?) -> PumpLinkStatus? {
        guard let dana = pump as? DanaKitPumpManager else { return nil }
        return PumpLinkStatus(
            isConnected: dana.isBluetoothConnected && dana.state.isConnected,
            isHeld: dana.state.isHoldingConnection,
            releasedUntil: dana.state.holdReleasedUntil
        )
    }

    /// Reads the pump at once: its history, its counter and its reservoir. The usual reading is skipped when the pump was
    /// reached less than four minutes ago. True only when the pump has answered, and called once in any case.
    static func readNow(_ pump: PumpManager?, on queue: DispatchQueue, completion: @escaping (Bool) -> Void) {
        guard let dana = pump as? DanaKitPumpManager, dana.isOnboarded, !dana.state.isUsingContinuousMode else {
            queue.async { completion(false) }
            return
        }
        var isDone = false
        // Only on the queue, so the answer and the end of the time can't both count
        let end: (Bool) -> Void = { isRead in
            guard !isDone else { return }
            isDone = true
            completion(isRead)
        }
        dana.syncPump { date in queue.async { end(date != nil) } }
        queue.asyncAfter(deadline: .now() + Config.pumpReadLimit) { end(false) }
    }

    /// Ends a conversation with the Dana which has got stuck, so that the next one starts with a new connection
    static func closeStuckConnection(of pump: PumpManager?) {
        guard let dana = pump as? DanaKitPumpManager, !dana.state.isUsingContinuousMode, dana.isBluetoothConnected else { return }
        close(dana)
    }

    /// The held connection stays open when a command is done. One which does not answer has to be closed in any case.
    private static func close(_ dana: DanaKitPumpManager) {
        dana.disconnect(dana.state.isHoldingConnection)
    }

    init?(_ error: Error) {
        guard let pumpError = error as? PumpManagerError else { return nil }

        let reason: LocalizedError?
        switch pumpError {
        case let .communication(error),
             let .connection(error):
            reason = error
        default:
            return nil
        }

        guard let danaError = reason as? DanaKitPumpManagerError else { return nil }
        switch danaError {
        case let .noConnection(result):
            switch result {
            case .busy,
                 .failure,
                 .timeout:
                self = .notSent
            default:
                // The pump asks for a new pairing, trying again does not help
                return nil
            }
        case .unknown:
            self = .noAnswer
        default:
            return nil
        }
    }
}

/// The clock of the Dana. Its own try after midnight is always refused, because it still reads the pump at that moment,
/// and it does not try again before the next night.
enum PumpClock {
    /// Only when the user has left the nightly synchronization of the Dana switched on
    static func canBeSet(for pump: PumpManager?) -> Bool {
        guard let dana = pump as? DanaKitPumpManager else { return false }
        return dana.isOnboarded && !dana.state.isUsingContinuousMode && dana.state.allowAutomaticTimeSync
    }

    /// How far the pump was ahead of the phone when it was last read, in seconds
    static func difference(for pump: PumpManager?) -> TimeInterval? {
        guard let state = (pump as? DanaKitPumpManager)?.state,
              let pumpTime = state.pumpTime,
              let readAt = state.pumpTimeSyncedAt
        else { return nil }
        return pumpTime.timeIntervalSince(readAt)
    }

    static func set(for pump: PumpManager?, completion: @escaping (Error?) -> Void) {
        guard let dana = pump as? DanaKitPumpManager else { return }
        dana.syncPumpTime(completion: completion)
    }
}

/// Time from iOS to finish something in the background. It is always given back, also when it runs out.
final class BackgroundTime {
    @SyncAccess private var id: UIBackgroundTaskIdentifier = .invalid

    init(name: String, whenOver: @escaping () -> Void) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            whenOver()
            self?.end()
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
