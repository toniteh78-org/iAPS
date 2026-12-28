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
        dana.disconnect()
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
        dana.disconnect()
        return true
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
