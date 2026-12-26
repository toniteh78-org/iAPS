import Foundation

/// A bolus which was asked to stop by hand, from the phone or the watch, until it is known how it ended.
/// The card of the bolus shows it. A failed stop must not look like a stopped bolus.
struct BolusStop: Equatable {
    enum Phase: Equatable {
        /// The first try is on its way to the pump
        case stopping
        /// The pump did not confirm it, iAPS tries again
        case notStopped
        /// Confirmed by the pump
        case stopped
        /// It went on to its end
        case finished
    }

    let id: UUID
    /// In standard units
    let amount: Decimal
    let started: Date
    /// The pump can't be faster than this, in seconds
    let shortest: TimeInterval
    var phase: Phase = .stopping
    var tries = 0
    /// Only what the pump has told. Nothing is estimated.
    var delivered: Decimal?
    var ended: Date?

    var isOpen: Bool { phase == .stopping || phase == .notStopped }

    /// The pump has confirmed the stop so late that the bolus may have been over already
    var isUncertain: Bool {
        guard phase == .stopped, delivered == nil, let ended else { return false }
        return ended.timeIntervalSince(started) >= shortest
    }
}

protocol BolusStopObserver {
    /// After the first try, once
    func bolusStopDidFail(_ stop: BolusStop)
    func bolusStopDidEnd(_ stop: BolusStop)
}
