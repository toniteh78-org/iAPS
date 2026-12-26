import Foundation

/// What the pump itself has counted.
///
/// The Dana tells with every connection how much insulin it has given today. iAPS gets this number with the log
/// lines of the pump and keeps it here. The sum of 24 hours is then the one of the pump, basal included, and not
/// a sum of many temp basals which are rounded one by one.
///
/// Nothing in here changes a dose. `total` is shown, and only after ten days, when the average is made of the same
/// numbers, it replaces the old sum in the dynamic settings. So there is no jump.
final class PumpCounter {
    static let shared = PumpCounter()

    private struct Reading: Codable {
        let date: Date
        /// Units since midnight, as the pump counts them
        let units: Double
        let reservoir: Double?
    }

    /// What was given between two readings, in standard units
    private struct Part: Codable {
        let start: Date
        let end: Date
        let units: Double
    }

    struct Total: Codable {
        let date: Date
        let units: Double
    }

    private struct Store: Codable {
        var pump: String?
        var last: Reading?
        /// From here on nothing is missing
        var since: Date?
        var parts: [Part] = []
        /// The sum of 24 hours at each loop, thinned out
        var totals: [Total] = []
        var isUsedByAlgorithm = false
    }

    typealias Insulin = (bolus: Decimal, basal: Decimal, hours: Double)

    private let lock = NSRecursiveLock()
    private let queue = DispatchQueue(label: "PumpCounter.queue", qos: .utility)
    private var store = Store()
    private let file: URL?
    private var newest: Insulin?

    private init() {
        file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("pumpCounter.json")
        if let file, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Store.self, from: data) {
            store = saved
        }
    }

    // MARK: Readings

    /// Every log line of the pump comes along here. Only the one with the counter is used.
    func read(_ message: String, pump: String?) {
        guard message.contains("\"dailyTotalUnits\""),
              let units = Self.number("dailyTotalUnits", in: message), units >= 0
        else { return }
        let reservoir = Self.number("reservoirRemainingUnits", in: message).flatMap { $0 >= 0 ? $0 : nil }
        let reading = Reading(date: Date(), units: units, reservoir: reservoir)

        queue.async {
            // With U200 one unit of the pump holds two. Asked for outside of the lock.
            let concentration = CoreDataStorage().insulinConcentration().concentration
            self.add(reading, pump: pump, concentration: concentration > 0 ? concentration : 1)
        }
    }

    private static func number(_ key: String, in message: String) -> Double? {
        guard let name = message.range(of: "\"" + key + "\":") else { return nil }
        let digits = message[name.upperBound...]
            .drop(while: { $0 == " " })
            .prefix(while: { $0.isNumber || $0 == "." || $0 == "-" })
        return Double(String(digits))
    }

    private func add(_ reading: Reading, pump: String?, concentration: Double) {
        lock.lock()
        defer { lock.unlock() }

        guard let last = store.last, store.pump == pump, reading.date > last.date else {
            // Out of order, unless the clock of the phone was set back
            if let last = store.last, reading.date <= last.date, last.date.timeIntervalSince(reading.date) < 3600 { return }
            startNew(reading, pump: pump, concentration: concentration)
            save()
            return
        }

        let units = Self.given(from: last, to: reading)
        if units > 0 {
            store.parts.append(Part(start: last.date, end: reading.date, units: units * concentration))
        }
        store.last = reading

        let limit = reading.date.addingTimeInterval(-26 * 3600)
        store.parts.removeAll { $0.end < limit }
        if let since = store.since, since < limit { store.since = limit }
        save()
    }

    /// The first reading, or another pump. What the pump has given today belongs to today.
    private func startNew(_ reading: Reading, pump: String?, concentration: Double) {
        let midnight = Calendar.current.startOfDay(for: reading.date)
        let isOtherPump = store.last != nil
        store.pump = pump
        store.last = reading
        if isOtherPump {
            // Its counter also holds what was given somewhere else
            store.parts = []
            store.since = reading.date
        } else {
            store.since = midnight
            if reading.units > 0 {
                store.parts = [Part(start: midnight, end: reading.date, units: reading.units * concentration)]
            }
        }
    }

    /// The counter starts again at midnight of the pump. The last minutes before it are then only known from the
    /// reservoir, which falls by the same amount.
    private static func given(from last: Reading, to now: Reading) -> Double {
        let counted = now.units - last.units
        var fallen: Double?
        if let before = last.reservoir, let after = now.reservoir, before >= after { fallen = before - after }

        let isSameDay = Calendar.current.isDate(last.date, inSameDayAs: now.date)
        // Not yet midnight for the clock of the pump
        let isLate = !isSameDay && now.date.timeIntervalSince(last.date) < 3600 &&
            (fallen.map { abs($0 - counted) <= 0.15 } ?? false)
        if counted >= -0.001, isSameDay || isLate { return max(counted, 0) }

        // More than a day's worth in the gap would be a change of the reservoir
        let hours = now.date.timeIntervalSince(last.date) / 3600
        if let fallen, fallen >= now.units, fallen - now.units <= 10 + hours * 10 { return fallen }
        return now.units
    }

    private func save() {
        guard let file, let data = try? JSONEncoder().encode(store) else { return }
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func units(from start: Date, to end: Date) -> Double {
        store.parts.reduce(0) { sum, part in
            let overlap = min(part.end, end).timeIntervalSince(max(part.start, start))
            let length = part.end.timeIntervalSince(part.start)
            guard overlap > 0, length > 0 else { return sum }
            return sum + part.units * overlap / length
        }
    }

    // MARK: A stopped bolus

    /// The last time the counter was read before a date
    func lastReading(before date: Date) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        guard let last = store.last?.date else { return nil }
        if last <= date { return last }
        return store.parts.last { $0.end <= date }?.end
    }

    /// What the pump has given since a reading, when it was read again after `end`
    func given(since start: Date, readAfter end: Date) -> Decimal? {
        lock.lock()
        defer { lock.unlock() }
        guard let last = store.last?.date, last > end, let since = store.since, since <= start else { return nil }
        return Decimal(units(from: start, to: last))
    }

    // MARK: Sums

    /// The insulin of the last 24 hours, or since midnight
    func insulin(_ history: [PumpHistoryEvent], basal: [BasalProfileEntry], today: Bool = false) -> Insulin {
        lock.lock()
        defer { lock.unlock() }

        let now = Date()
        let from = today ? Calendar.current.startOfDay(for: now) : now.addingTimeInterval(-24 * 3600)
        let first = history.map(\.timestamp).min()
        let given = history.filter { ($0.amount ?? 0) > 0 && $0.timestamp > from && $0.timestamp <= now }
        let boluses = given.compactMap(\.amount).reduce(0, +)
        // By pen, the pump knows nothing of it
        let external = given.filter { $0.isExternal ?? false }.compactMap(\.amount).reduce(0, +)

        guard let last = store.last?.date, let since = store.since, last > from,
              now.timeIntervalSince(last) < 12 * 3600
        else {
            guard let first else { return (0, 0, 0) }
            let start = max(from, first)
            return (
                boluses,
                Decimal(Self.basal(history, schedule: basal, from: start, to: now)),
                max(now.timeIntervalSince(start) / 3600, 0)
            )
        }

        let start = max(from, since)
        var total = Decimal(units(from: start, to: last)) + external

        // Before the first reading
        var covered = start
        if from < start, let first, first < start {
            covered = max(from, first)
            total += given.filter { $0.timestamp <= start && !($0.isExternal ?? false) }.compactMap(\.amount).reduce(0, +)
            total += Decimal(Self.basal(history, schedule: basal, from: covered, to: start))
        }

        // After the last reading: a bolus at once, the basal only when the pump is out of reach
        total += given.filter { $0.timestamp > last && !($0.isExternal ?? false) }.compactMap(\.amount).reduce(0, +)
        if now.timeIntervalSince(last) > 15 * 60 {
            total += Decimal(Self.basal(history, schedule: basal, from: last, to: now))
        }

        return (boluses, max(total - boluses, 0), max(now.timeIntervalSince(covered) / 3600, 0))
    }

    /// Basal as rate times time, without rounding each temp basal. Without a temp basal the schedule runs.
    static func basal(_ history: [PumpHistoryEvent], schedule: [BasalProfileEntry], from: Date, to: Date) -> Double {
        guard to > from else { return 0 }

        let durations = Dictionary(
            history.filter { $0.type == .tempBasalDuration }.map { ($0.timestamp, $0.durationMin ?? 0) },
            uniquingKeysWith: { max($0, $1) }
        )
        let started = history.filter { $0.type == .tempBasal && $0.rate != nil }.sorted { $0.timestamp < $1.timestamp }
        var temps: [(start: Date, end: Date, rate: Double)] = []
        for (index, temp) in started.enumerated() {
            var end = temp.timestamp.addingTimeInterval(Double(durations[temp.timestamp] ?? 30) * 60)
            if index + 1 < started.count { end = min(end, started[index + 1].timestamp) }
            guard end > from, temp.timestamp < to else { continue }
            temps.append((temp.timestamp, end, Double(truncating: (temp.rate ?? 0) as NSNumber)))
        }

        var pauses: [(start: Date, end: Date)] = []
        for event in history.sorted(by: { $0.timestamp < $1.timestamp }) {
            if event.type == .pumpSuspend, pauses.last?.end != Date.distantFuture {
                pauses.append((start: event.timestamp, end: Date.distantFuture))
            } else if event.type == .pumpResume, let pause = pauses.last, pause.end == Date.distantFuture {
                pauses[pauses.count - 1].end = event.timestamp
            }
        }

        let entries = schedule.sorted { $0.minutes < $1.minutes }
        var limits: Set<Date> = [from, to]
        for temp in temps { limits.formUnion([temp.start, temp.end]) }
        for pause in pauses { limits.formUnion([pause.start, pause.end]) }
        var day = Calendar.current.startOfDay(for: from)
        while day < to {
            for entry in entries { limits.insert(day.addingTimeInterval(Double(entry.minutes) * 60)) }
            guard let next = Calendar.current.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        let dates = limits.filter { $0 >= from && $0 <= to }.sorted()
        var sum = 0.0
        var index = 0
        for (start, end) in zip(dates, dates.dropFirst()) {
            let middle = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
            if pauses.contains(where: { $0.start <= middle && middle < $0.end }) { continue }
            while index < temps.count, temps[index].end <= middle { index += 1 }
            let rate: Double
            if index < temps.count, temps[index].start <= middle {
                rate = temps[index].rate
            } else {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: middle)
                let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                let entry = entries.last(where: { $0.minutes <= minutes }) ?? entries.last
                rate = Double(truncating: (entry?.rate ?? 0) as NSNumber)
            }
            sum += rate * end.timeIntervalSince(start) / 3600
        }
        return sum
    }

    // MARK: Totals

    /// Kept at every loop
    func keep(_ insulin: Insulin) {
        let sum = Double(truncating: (insulin.bolus + insulin.basal) as NSNumber)
        let units = (sum * 1000).rounded() / 1000
        guard units > 0 else { return }

        lock.lock()
        defer { lock.unlock() }

        newest = insulin
        let now = Date()
        let calendar = Calendar.current
        var kept: [Total] = []
        for total in store.totals where now.timeIntervalSince(total.date) < 11 * 86400 {
            // The newest hours whole, then one in 25 minutes, and always the first of a day: it stands for the day before
            if let last = kept.last, now.timeIntervalSince(total.date) > 3 * 3600,
               total.date.timeIntervalSince(last.date) < 25 * 60, calendar.isDate(total.date, inSameDayAs: last.date)
            { continue }
            kept.append(total)
        }
        store.totals = kept + [Total(date: now, units: units)]

        if !store.isUsedByAlgorithm, let first = store.totals.first, now.timeIntervalSince(first.date) >= 10 * 86400 {
            store.isUsedByAlgorithm = true
            debug(.dynamic, "TDD of the pump: ten days are full, used by the dynamic settings from now on")
        }
        save()
        var counter = "never read"
        if let last = store.last { counter = "\(last.units) U today, read \(Int(now.timeIntervalSince(last.date))) s ago" }
        debug(.dynamic, "TDD of the pump: \(units) U; bolus: \(insulin.bolus) U; counter: \(counter)")
    }

    /// The sum of the last loop
    var current: Insulin? {
        lock.lock()
        defer { lock.unlock() }
        return newest
    }

    /// Newest first
    var totals: [Total] {
        lock.lock()
        defer { lock.unlock() }
        return store.totals.reversed()
    }

    var isUsedByAlgorithm: Bool {
        lock.lock()
        defer { lock.unlock() }
        return store.isUsedByAlgorithm
    }

    /// The totals for the dynamic settings, newest first. None as long as ten days are not full.
    func totalsForAlgorithm(since date: Date) -> [Total]? {
        guard isUsedByAlgorithm else { return nil }
        let recent = totals.filter { $0.date > date }
        return recent.isEmpty ? nil : recent
    }
}
