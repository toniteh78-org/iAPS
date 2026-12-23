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
    }

    func pumpHistoryDidUpdate(_ events: [PumpHistoryEvent]) {
        // A bolus that was stopped is stored again with the corrected amount, so the amount is part of the key.
        let records = events.map { event -> (id: String, date: Date, item: PumpHistoryEvent) in
            let id = event.amount.map { "\(event.id)#\($0)" } ?? event.id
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

    private init() {
        on = store.bool(forKey: "rpt.cannula.on")
        days = store.object(forKey: "rpt.cannula.days") == nil ? 3 : min(3, max(2, store.integer(forKey: "rpt.cannula.days")))
        hours = min(23, max(0, store.integer(forKey: "rpt.cannula.hours")))
        again = store.object(forKey: "rpt.cannula.again") == nil ? true : store.bool(forKey: "rpt.cannula.again")
        quiet = store.object(forKey: "rpt.cannula.quiet") == nil ? true : store.bool(forKey: "rpt.cannula.quiet")
        _changed = Published(initialValue: store.object(forKey: "rpt.cannula.changed") as? Date)
        seen = store.object(forKey: "rpt.cannula.seen") as? Date
    }

    var interval: TimeInterval { Double(days * 24 + hours) * 3600 }
    var due: Date? { changed.map { $0.addingTimeInterval(interval) } }
    var next: Date? {
        guard on, let d = due else { return nil }
        return RptCannula.times(due: d, again: again, quiet: quiet, now: Date()).first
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
        if let c = changed, when < c.addingTimeInterval(-3600) { return }
        set(when)
    }

    func set(_ when: Date) {
        changed = when
        store.set(when, forKey: "rpt.cannula.changed")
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
        center.removePendingNotificationRequests(withIdentifiers: RptCannula.identifiers)
        guard on, let from = changed, let limit = due else { return }
        let l = RptLang(rawValue: store.string(forKey: "rpt.lang") ?? "") ?? .bg
        let list = RptCannula.times(due: limit, again: again, quiet: quiet, now: Date())
        for (i, when) in list.enumerated() where i < RptCannula.identifiers.count {
            let content = UNMutableNotificationContent()
            let age = RptCannula.age(when.timeIntervalSince(from), l)
            if when < limit {
                content.title = l.t("Смени канюлата преди лягане", "Katheter vor dem Schlafen wechseln", "Change the cannula before bed")
                content.body = l.t(
                    "Времето ѝ изтича през нощта, в \(RptFmt.time(limit)).", "Die Zeit läuft nachts um \(RptFmt.time(limit)) ab.",
                    "Its time runs out during the night, at \(RptFmt.time(limit))."
                )
            } else {
                content.title = l.t("Време е за смяна на канюлата", "Zeit für den Katheterwechsel", "Time to change the cannula")
                content.body = l.t("Сложена е преди \(age).", "Liegt seit \(age)", "In use for \(age).")
            }
            content.sound = .default
            content.threadIdentifier = "FreeAPS.report.cannula"
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, when.timeIntervalSinceNow), repeats: false)
            center.add(UNNotificationRequest(identifier: RptCannula.identifiers[i], content: content, trigger: trigger))
        }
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
