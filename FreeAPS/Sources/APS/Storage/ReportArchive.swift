import Combine
import Foundation
import LoopKit
import Swinject
import UserNotifications

/// Report archive, stage 1. Read-only listener.
///
/// It only receives copies of data that iAPS has ALREADY stored (glucose, pump history, carbs, temp targets)
/// and appends them to its own files in Documents/ReportArchive. It never writes to an iAPS
/// storage, never touches Core Data and never calls the algorithm. Every failure is swallowed,
/// so the archive can not influence dosing.
///
/// Files: one JSON line per record, one file per kind and month, e.g. glucose-2026-12.jsonl
final class ReportArchive: NewGlucoseObserver, PumpHistoryObserver, CarbsObserver, TempTargetsObserver {
    /// Strong reference: the broadcaster keeps observers weakly.
    private(set) static var shared: ReportArchive?

    private let queue = DispatchQueue(label: "ReportArchive.queue", qos: .utility)
    private let directory: URL
    private let encoder: JSONEncoder
    private var seen: [String: Set<String>] = [:]

    init(resolver: Resolver) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        directory = docs.appendingPathComponent("ReportArchive", isDirectory: true)

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .customISO8601
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder = enc

        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        writeInfoIfMissing()

        ReportArchive.shared = self
        RptCannula.shared.start()
        // iAPS itself keeps the sensor starts of the last 30 days
        let known = resolver.resolve(FileStorage.self)?
            .retrieve(OpenAPS.Monitor.cgmState, as: [NigtscoutTreatment].self) ?? []
        RptSensor.add(known.filter { $0.eventType == .nsSensorChange }.compactMap { $0.createdAt })

        if let broadcaster = resolver.resolve(Broadcaster.self) {
            broadcaster.register(NewGlucoseObserver.self, observer: self)
            broadcaster.register(PumpHistoryObserver.self, observer: self)
            broadcaster.register(CarbsObserver.self, observer: self)
            broadcaster.register(TempTargetsObserver.self, observer: self)
        }
    }

    // MARK: - Observers (called on iAPS queues, we only hand the copy to our own queue)

    func newGlucoseStored(_ glucose: [BloodGlucose]) {
        let records = glucose.map { (id: $0.id, date: $0.dateString, item: $0) }
        archive(records, kind: "glucose")
        RptSensor.add(glucose.compactMap { $0.sessionStartDate })
    }

    func pumpHistoryDidUpdate(_ events: [PumpHistoryEvent]) {
        // A bolus that was stopped is stored again with the corrected amount, so the amount is part of the key.
        // The same for a temp basal that ended early because the pump was suspended: its duration gets shorter.
        let records = events.map { event -> (id: String, date: Date, item: PumpHistoryEvent) in
            let id = event.amount.map { "\(event.id)#\($0)" }
                ?? event.durationMin.map { "\(event.id)#\($0)min" }
                ?? event.id
            return (id: id, date: event.timestamp, item: event)
        }
        archive(records, kind: "pump")
        RptCannula.shared.pumpHistory(events)
    }

    func carbsDidUpdate(_ carbs: [CarbsEntry]) {
        let records = carbs.map { entry -> (id: String, date: Date, item: CarbsEntry) in
            let id = entry.id ?? "\(Int(entry.createdAt.timeIntervalSince1970))-\(entry.carbs)-\(entry.isFPU == true ? "fpu" : "c")"
            return (id: id, date: entry.createdAt, item: entry)
        }
        archive(records, kind: "carbs")
    }

    func tempTargetsDidUpdate(_ targets: [TempTarget]) {
        let records = targets.map { target -> (id: String, date: Date, item: TempTarget) in
            let id = "\(Int(target.createdAt.timeIntervalSince1970))-\(target.duration)"
            return (id: id, date: target.createdAt, item: target)
        }
        archive(records, kind: "targets")
    }

    // MARK: - Writing

    private func archive<T: Encodable>(_ records: [(id: String, date: Date, item: T)], kind: String) {
        guard !records.isEmpty else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            var linesByFile: [String: Data] = [:]
            let saved = ISO8601DateFormatter().string(from: Date())

            for record in records {
                let fileName = self.fileName(kind: kind, date: record.date)
                if self.seen[fileName] == nil {
                    self.seen[fileName] = self.loadIds(from: self.directory.appendingPathComponent(fileName))
                }
                if self.seen[fileName]?.contains(record.id) == true { continue }

                guard
                    let idData = try? self.encoder.encode(record.id),
                    let savedData = try? self.encoder.encode(saved),
                    let itemData = try? self.encoder.encode(record.item)
                else { continue }

                var line = Data("{\"id\":".utf8)
                line.append(idData)
                line.append(Data(",\"saved\":".utf8))
                line.append(savedData)
                line.append(Data(",\"data\":".utf8))
                line.append(itemData)
                line.append(Data("}\n".utf8))

                linesByFile[fileName, default: Data()].append(line)
                self.seen[fileName]?.insert(record.id)
            }

            for (fileName, data) in linesByFile {
                // leading newline protects against a half written last line after a crash
                var block = Data("\n".utf8)
                block.append(data)
                do {
                    try self.append(block, to: self.directory.appendingPathComponent(fileName))
                } catch {
                    // forget the ids so the next update retries these records
                    self.seen[fileName] = nil
                    debug(.service, "ReportArchive: write failed for \(fileName): \(error)")
                }
            }
        }
    }

    private func append(_ data: Data, to url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(
                atPath: url.path,
                contents: nil,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            )
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        _ = try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    private func loadIds(from url: URL) -> Set<String> {
        guard
            let data = try? Data(contentsOf: url),
            let text = String(data: data, encoding: .utf8)
        else { return [] }

        var ids = Set<String>()
        for line in text.split(separator: "\n") {
            guard
                let lineData = line.data(using: .utf8),
                let object = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
                let id = object["id"] as? String
            else { continue }
            ids.insert(id)
        }
        return ids
    }

    private func fileName(kind: String, date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let parts = calendar.dateComponents([.year, .month], from: date)
        let year = parts.year ?? 1970
        let month = parts.month ?? 1
        return "\(kind)-\(year)-\(String(format: "%02d", month)).jsonl"
    }

    private func writeInfoIfMissing() {
        let url = directory.appendingPathComponent("info.json")
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        let started = ISO8601DateFormatter().string(from: Date())
        let text = "{\"archiveStartedAt\":\"\(started)\",\"format\":1}\n"
        try? Data(text.utf8).write(to: url, options: .atomic)
    }
}

// MARK: - Sensor starts

/// When each sensor was started, as its transmitter tells with every reading. A restart is a new start.
/// Only for the report. Kept for good, iAPS itself forgets a start after 30 days.
enum RptSensor {
    struct Span {
        let start: Date
        /// The start of the next one, nil for the sensor in use
        let end: Date?

        var days: Double { (end ?? Date()).timeIntervalSince(start) / 86400 }
    }

    private static let key = "rpt.sensor.starts"
    /// The time of one and the same start moves a little from reading to reading
    private static let sameStart: TimeInterval = 1800
    private static let lock = NSLock()

    static func add(_ dates: [Date]) {
        guard !dates.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }

        var list = stored
        let now = Date()
        for date in dates where date < now.addingTimeInterval(300) && date > now.addingTimeInterval(-400 * 86400) {
            if list.contains(where: { abs($0.timeIntervalSince(date)) < sameStart }) { continue }
            list.append(date)
        }
        guard list.count > stored.count else { return }
        UserDefaults.standard.set(list.sorted(), forKey: key)
        debug(.service, "Report: \(list.count) sensor starts, the last at \(list.max() ?? now)")
    }

    private static var stored: [Date] { UserDefaults.standard.array(forKey: key) as? [Date] ?? [] }

    /// Oldest first, the last one is in use
    static var spans: [Span] {
        let list = stored.sorted()
        return list.enumerated().map { Span(start: $1, end: $0 + 1 < list.count ? list[$0 + 1] : nil) }
    }

    /// Those which were in use in a period
    static func spans(from first: Date, to end: Date) -> [Span] {
        spans.filter { $0.start < end && ($0.end ?? .distantFuture) > first }
    }
}

// MARK: - Reminder for the infusion set

/// Counts the time since the last cannula and plans local notifications. It reads the pump history only,
/// it never talks to the pump and has nothing to do with dosing. Its own values live in UserDefaults.
final class RptCannula: ObservableObject {
    static let shared = RptCannula()

    private static let identifiers = (0 ..< 12).map { "FreeAPS.report.cannula.\($0)" }
    private let store = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()

    @Published var on: Bool {
        didSet {
            store.set(on, forKey: "rpt.cannula.on")
            if on { center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in } }
            schedule()
        }
    }

    @Published var days: Int {
        didSet {
            store.set(days, forKey: "rpt.cannula.days")
            schedule()
        }
    }

    @Published var hours: Int {
        didSet {
            store.set(hours, forKey: "rpt.cannula.hours")
            schedule()
        }
    }

    /// Every four hours until the pump reports a new cannula.
    @Published var again: Bool {
        didSet {
            store.set(again, forKey: "rpt.cannula.again")
            schedule()
        }
    }

    /// Nothing between 22:00 and 07:00.
    @Published var quiet: Bool {
        didSet {
            store.set(quiet, forKey: "rpt.cannula.quiet")
            schedule()
        }
    }

    @Published private(set) var changed: Date?
    /// The newest change that the pump itself has reported.
    private var seen: Date?
    /// Nothing calls for a change before this time
    @Published private(set) var postponed: Date?
    /// Nothing calls for a change until there is a new cannula
    @Published private(set) var isDismissed = false

    /// The pump and the user mean the same change when they are not further apart
    private static let sameChange: TimeInterval = 6 * 3600
    /// The pictures of the notifications are drawn here, and not while the screen waits
    private let queue = DispatchQueue(label: "RptCannula.queue", qos: .utility)
    /// Only the newest plan is carried out
    private var plan = 0

    private init() {
        on = store.bool(forKey: "rpt.cannula.on")
        days = store.object(forKey: "rpt.cannula.days") == nil ? 3 : min(3, max(2, store.integer(forKey: "rpt.cannula.days")))
        hours = min(23, max(0, store.integer(forKey: "rpt.cannula.hours")))
        again = store.object(forKey: "rpt.cannula.again") == nil ? true : store.bool(forKey: "rpt.cannula.again")
        quiet = store.object(forKey: "rpt.cannula.quiet") == nil ? true : store.bool(forKey: "rpt.cannula.quiet")
        _changed = Published(initialValue: store.object(forKey: "rpt.cannula.changed") as? Date)
        seen = store.object(forKey: "rpt.cannula.seen") as? Date
        _postponed = Published(initialValue: store.object(forKey: "rpt.cannula.postponed") as? Date)
        _isDismissed = Published(initialValue: store.bool(forKey: "rpt.cannula.dismissed"))
    }

    var interval: TimeInterval { Double(days * 24 + hours) * 3600 }
    var due: Date? { changed.map { $0.addingTimeInterval(interval) } }
    var next: Date? {
        guard on, let d = due else { return nil }
        return plannedTimes(d).first
    }

    /// The time is over and the user has not answered yet
    var isCalling: Bool {
        guard on, !isDismissed, let due, due <= Date() else { return false }
        return (postponed ?? .distantPast) <= Date()
    }

    private func plannedTimes(_ due: Date) -> [Date] {
        guard !isDismissed else { return [] }
        let now = Date()
        guard let postponed, postponed > now else {
            return RptCannula.times(due: due, again: again, quiet: quiet, now: now)
        }
        // Again when the chosen time is over, then every four hours as always. Out of the quiet hours into the morning.
        let hour = Calendar.current.component(.hour, from: postponed)
        let first = quiet && (hour >= 22 || hour < 7) ? RptCannula.morning(after: postponed) : postponed
        return RptCannula.times(due: first, again: again, quiet: quiet, now: now)
    }

    private static func morning(after date: Date) -> Date {
        Calendar.current.nextDate(after: date, matching: DateComponents(hour: 7, minute: 0), matchingPolicy: .nextTime) ?? date
    }

    func start() { DispatchQueue.main.async { self.schedule() } }

    // MARK: When was it changed

    /// Called with every update of the pump history. Dana reports the filling of the cannula as prime.
    func pumpHistory(_ events: [PumpHistoryEvent]) {
        let changes = events.filter { $0.type == .prime || $0.type == .nsSiteChange }.map { $0.timestamp }
        guard let when = changes.max() else { return }
        DispatchQueue.main.async { self.pumpReported(when) }
    }

    /// Main thread. A change that the user has entered by hand is only replaced by a newer one.
    func pumpReported(_ when: Date) {
        guard when <= Date().addingTimeInterval(300) else { return }
        if let s = seen, when <= s.addingTimeInterval(60) { return }
        seen = when
        store.set(when, forKey: "rpt.cannula.seen")
        // The same change was entered by hand: the time of the pump counts, and it is one change
        let isEntered = RptCannula.byHand.contains { abs($0.timeIntervalSince(when)) <= RptCannula.sameChange }
        if isEntered { removeByHand(near: when) }
        if let c = changed, when < c.addingTimeInterval(isEntered ? -RptCannula.sameChange : -3600) { return }
        set(when)
    }

    /// "I changed it", wherever it was pressed: the home screen, a notification on the phone or the watch, the report.
    func changedByHand(_ when: Date) {
        removeByHand(near: when)
        store.set(RptCannula.byHand + [when], forKey: RptCannula.byHandKey)
        set(when)
    }

    /// The changes which only the user has entered, for the statistics of the report
    static var byHand: [Date] { UserDefaults.standard.array(forKey: byHandKey) as? [Date] ?? [] }
    private static let byHandKey = "rpt.cannula.byHand"

    /// Those which the pump has not reported too
    static func enteredOnly(besides reported: [Date]) -> [Date] {
        byHand.filter { entered in !reported.contains { abs($0.timeIntervalSince(entered)) <= sameChange } }
    }

    private func removeByHand(near when: Date) {
        store.set(
            RptCannula.byHand.filter { abs($0.timeIntervalSince(when)) > RptCannula.sameChange },
            forKey: RptCannula.byHandKey
        )
    }

    // MARK: Later

    func postpone(until date: Date) {
        postponed = date
        store.set(date, forKey: "rpt.cannula.postponed")
        center.removeDeliveredNotifications(withIdentifiers: RptCannula.identifiers)
        schedule()
    }

    /// Seven in the morning, when the quiet hours are over
    static func tomorrow(_ now: Date = Date()) -> Date {
        let calendar = Calendar.current
        // After midnight "tomorrow" is the coming morning
        let isNight = calendar.component(.hour, from: now) < 4
        let day = isNight ? now : calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86400)
        return calendar.date(bySettingHour: 7, minute: 0, second: 0, of: day) ?? day
    }

    /// No call and no notification any more for this cannula. Its time is still shown.
    func dismiss() {
        isDismissed = true
        store.set(true, forKey: "rpt.cannula.dismissed")
        center.removeDeliveredNotifications(withIdentifiers: RptCannula.identifiers)
        schedule()
    }

    private func set(_ when: Date) {
        changed = when
        store.set(when, forKey: "rpt.cannula.changed")
        postponed = nil
        store.removeObject(forKey: "rpt.cannula.postponed")
        isDismissed = false
        store.set(false, forKey: "rpt.cannula.dismissed")
        center.removeDeliveredNotifications(withIdentifiers: RptCannula.identifiers)
        schedule()
    }

    /// The date that the Dana driver remembers itself, or the last one in the archive.
    func refresh(_ resolver: Resolver) {
        if let date = resolver.resolve(DeviceDataManager.self)?.pumpManager?.rawState["cannulaDate2"] as? Date {
            pumpReported(date)
        }
        guard changed == nil else { return }
        DispatchQueue.global(qos: .utility).async {
            let now = Date()
            let found = RptArchive.records(kind: "pump", from: now.addingTimeInterval(-14 * 86400), to: now)
                .filter { ["Prime", "Site Change"].contains(($0["_type"] as? String) ?? "") }
                .compactMap { RptArchive.date($0["timestamp"]) }
                .max()
            if let when = found { DispatchQueue.main.async { self.pumpReported(when) } }
        }
    }

    // MARK: Notifications

    private func schedule() {
        Foundation.NotificationCenter.default.post(name: .cannulaDidChange, object: nil)
        center.removePendingNotificationRequests(withIdentifiers: RptCannula.identifiers)
        plan += 1
        guard on, let from = changed, let limit = due else { return }
        let number = plan
        let interval = self.interval
        let list = Array(plannedTimes(limit).prefix(RptCannula.identifiers.count))
        queue.async {
            for (i, when) in list.enumerated() {
                let content = RptCannula.content(when, from: from, limit: limit, interval: interval)
                DispatchQueue.main.async {
                    // The cannula was changed in the meantime
                    guard number == self.plan else { return }
                    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, when.timeIntervalSinceNow), repeats: false)
                    self.center.add(
                        UNNotificationRequest(identifier: RptCannula.identifiers[i], content: content, trigger: trigger)
                    ) { error in
                        if let error { debug(.service, "Cannula reminder: not planned, \(error.localizedDescription)") }
                    }
                }
            }
            if let first = list.first { debug(.service, "Cannula reminder: \(list.count) planned, the first at \(first)") }
        }
    }

    private static func content(_ when: Date, from: Date, limit: Date, interval: TimeInterval) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        let age = short(when.timeIntervalSince(from))
        if when < limit {
            content.title = NSLocalizedString("Change the cannula before bed", comment: "Notification")
            content.body = String(
                format: NSLocalizedString("Its time runs out during the night, at %@.", comment: "The cannula"), RptFmt.time(limit)
            )
        } else {
            let late = Int(when.timeIntervalSince(limit) / 3600)
            content.title = NSLocalizedString("Change the cannula", comment: "Notification")
            content.body = late > 0 ?
                String(format: NSLocalizedString("%1$@, overdue by %2$@", comment: "The cannula"), age, lateText(late)) :
                String(format: NSLocalizedString("%@, its time is over", comment: "The cannula"), age)
        }
        content.sound = .default
        content.threadIdentifier = "FreeAPS.report.cannula"
        content.categoryIdentifier = NotificationReply.cannulaCategory
        let picture = NotificationPicture(
            kind: when < limit ? .cannula : .cannulaOver,
            title: age,
            detail: String(
                format: when < limit ? NSLocalizedString("the limit is %@", comment: "The cannula") :
                    NSLocalizedString("the limit was %@", comment: "The cannula"),
                long(interval)
            ),
            fraction: CGFloat(when.timeIntervalSince(from) / max(interval, 1))
        )
        if let attachment = picture.attachment() { content.attachments = [attachment] }
        return content
    }

    /// "2 h"
    static func lateText(_ hours: Int) -> String {
        "\(hours) " + NSLocalizedString("h", comment: "abbreviation for hours")
    }

    /// "2d 4h", for a small place
    static func short(_ seconds: TimeInterval) -> String {
        let hours = max(Int((seconds + 30) / 3600), 0)
        return hours >= 24 ?
            String(format: NSLocalizedString("%1$dd %2$dh", comment: "Days and hours, short"), hours / 24, hours % 24) :
            String(format: NSLocalizedString("%dh", comment: "Hours, short"), hours)
    }

    /// "2 days 4 h"
    static func long(_ seconds: TimeInterval) -> String {
        let hours = max(Int((seconds + 30) / 3600), 0)
        let days = hours / 24
        let rest = hours % 24
        let hoursText = "\(rest) " + NSLocalizedString("h", comment: "abbreviation for hours")
        guard days > 0 else { return hoursText }
        let daysText = "\(days) " +
            (days == 1 ? NSLocalizedString("day", comment: "One day") : NSLocalizedString("days", comment: ""))
        return rest == 0 ? daysText : daysText + " " + hoursText
    }

    /// The first reminder comes when the time is over, the others every four hours after it. In the quiet
    /// hours nothing comes: the first one moves to 21:00 of the evening before, the others to 07:00.
    static func times(due: Date, again: Bool, quiet: Bool, now: Date) -> [Date] {
        let cal = Calendar.current
        func night(_ d: Date) -> Bool {
            let h = cal.component(.hour, from: d)
            return h >= 22 || h < 7
        }
        func at(_ hour: Int, _ d: Date) -> Date { cal.date(bySettingHour: hour, minute: 0, second: 0, of: d) ?? d }
        func morning(_ d: Date) -> Date {
            let today = at(7, d)
            return today > d ? today : at(7, cal.date(byAdding: .day, value: 1, to: d) ?? d)
        }
        var when = due
        if quiet, night(due) {
            let evening = at(21, due)
            when = evening <= due ? evening : at(21, cal.date(byAdding: .day, value: -1, to: due) ?? due)
            if when <= now, due > now { when = morning(due) }
        }
        var out: [Date] = []
        let wanted = again ? identifiers.count : 1
        for _ in 0 ..< 600 {
            if out.count == wanted { break }
            if when > now { out.append(when) } else if !again { break }
            when = when.addingTimeInterval(4 * 3600)
            if quiet, night(when) { when = morning(when) }
        }
        return out
    }

    static func age(_ seconds: TimeInterval, _ l: RptLang) -> String {
        let all = max(0, Int(seconds / 3600))
        let d = all / 24
        let h = all % 24
        let hs = "\(h) " + l.t("ч", "Std.", "h")
        guard d >= 1 else { return hs }
        let ds = "\(d) " + l.t(d == 1 ? "ден" : "дни", "T.", "d")
        return h == 0 ? ds : ds + " " + hs
    }
}
