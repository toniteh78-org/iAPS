import Foundation

/// Remembers which boluses were asked for on the watch, because the pump does not know it. It is only read by the
/// history, to show a symbol. Nothing is calculated with it.
enum WatchBolusLog {
    struct Entry: Codable {
        let date: Date
        let amount: Double
    }

    private static let key = "watch.boluses"
    private static let kept: TimeInterval = 3 * 86400
    private static let lock = NSLock()

    static func add(_ amount: Double) {
        change { $0 + [Entry(date: Date(), amount: amount)] }
    }

    /// The pump has refused it, so that the next one from the phone is not taken for it
    static func removeFailed() {
        change { $0.filter { $0.date.timeIntervalSinceNow < -180 } }
    }

    /// The index of the boluses which came from the watch. Each request belongs to one bolus at most.
    static func matches(_ boluses: [(date: Date, amount: Double)]) -> Set<Int> {
        var found = Set<Int>()
        for entry in entries() {
            let best = boluses.indices
                .filter { index in
                    let delay = boluses[index].date.timeIntervalSince(entry.date)
                    // A stopped bolus is smaller than the one which was asked for
                    return !found.contains(index) && delay > -60 && delay < 180 && boluses[index].amount <= entry.amount + 0.051
                }
                .min { abs(boluses[$0].date.timeIntervalSince(entry.date)) < abs(boluses[$1].date.timeIntervalSince(entry.date)) }
            if let best { found.insert(best) }
        }
        return found
    }

    private static func entries() -> [Entry] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    private static func change(_ transform: ([Entry]) -> [Entry]) {
        lock.lock()
        defer { lock.unlock() }
        let new = transform(entries()).filter { $0.date.timeIntervalSinceNow > -kept }
        UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: key)
    }
}
