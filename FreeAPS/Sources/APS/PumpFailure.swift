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
