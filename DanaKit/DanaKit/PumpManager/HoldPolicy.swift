import Foundation

/// The decisions of `HoldBluetoothManager`, without any bluetooth, so they can be tested on their own.
/// A schedule (only at night, only during the day) belongs here: it only has to answer `isHoldWanted` with false
/// for the hours without the held connection.
struct HoldPolicy {
    /// The last command got no answer, or the last attempt to connect failed
    var isSuspect = false
    /// The user has released the pump, to use its buttons
    var releasedUntil: Date?
    /// The delivery is suspended: the pump stays free until it is resumed
    var isSuspended = false

    func isHoldWanted(now: Date) -> Bool {
        guard !isSuspended else {
            return false
        }

        guard let releasedUntil else {
            return true
        }

        return now >= releasedUntil
    }

    /// A command is done and asks to disconnect. True: close the connection, exactly as without the held connection
    func shouldClose(force: Bool, now: Date) -> Bool {
        force || isSuspect || !isHoldWanted(now: now)
    }

    /// Before a command: does the open connection have to prove that the pump still answers?
    /// Never during a bolus, since the pump does not accept a new connection until that bolus is done
    func shouldCheck(isConnected: Bool, isBusy: Bool, isBolusing: Bool) -> Bool {
        isConnected && !isBusy && !isBolusing
    }
}
