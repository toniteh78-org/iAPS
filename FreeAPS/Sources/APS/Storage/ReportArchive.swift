import Foundation
import Swinject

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
