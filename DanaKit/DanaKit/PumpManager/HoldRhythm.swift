import Foundation

/// When the held connection sends its signal, without any bluetooth, so it can be tested on its own.
///
/// The pump closes a connection on which nothing happens for about two minutes, and iOS puts the app to sleep much
/// sooner, so that no signal can be sent. Each answer of the pump gives the app some seconds again. As soon as the app
/// was asleep although a signal was due, the signals follow each other so fast that the next answer comes before that.
struct HoldRhythm {
    static let calm: TimeInterval = 20
    static let fast: TimeInterval = 8

    /// Seconds until the next signal
    private(set) var interval = HoldRhythm.calm
    /// How often the app was asleep when a signal was due
    private(set) var sleeps = 0
    /// Failed connections one after the other
    private(set) var failures = 0

    /// A signal is due. Returns true when the app was asleep at that time.
    mutating func begin(late: TimeInterval) -> Bool {
        guard late > 5 else {
            return false
        }

        sleeps += 1
        interval = Self.fast
        return true
    }

    mutating func answered() {
        failures = 0
    }

    mutating func failed() {
        failures += 1
    }

    /// Seconds until the next try to connect: at once after a healthy connection, then less and less often
    var pause: TimeInterval {
        let pauses: [TimeInterval] = [1, 5, 15, 30, 60]
        return pauses[min(failures, pauses.count - 1)]
    }
}
