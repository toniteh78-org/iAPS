import Foundation

/// What is known about the connection to the pump on one day
struct PumpLinkDay: Codable, Identifiable {
    struct Event: Codable, Identifiable {
        enum Kind: String, Codable {
            /// The loop did not reach the pump, also not with the next tries
            case lost
            /// One of the next tries has reached it
            case saved
            /// The held connection was closed by the pump or by iOS
            case dropped
            /// The pump did not answer on the held connection, so iAPS has closed it and made it again
            case silent
            /// One signal stayed without an answer, the second one was answered: the held connection stayed open
            case missed
        }

        let at: Date
        var kind: Kind
        /// Saved: after how long. Dropped: how long it was open.
        var seconds: Double?
        var reason: Int?
        /// How strong the pump was received at that moment, in dBm
        var strength: Int?

        var id: String { "\(at.timeIntervalSince1970) \(kind.rawValue)" }
    }

    /// The numbers of a day before build 57, counted once from the log files
    struct Counted: Codable {
        let loops: Int
        let saved: Int
        let lost: Int
        let longest: Int
        let speed: Double?
    }

    /// 2027-01-01
    let id: String
    /// One letter for each loop: o = done, S = saved, L = lost
    var loops = ""
    var events: [Event] = []
    /// By hour: what the pump has sent while it was read, and how long that took
    var packets = [Int](repeating: 0, count: 24)
    var seconds = [Double](repeating: 0, count: 24)
    /// Loops with the held connection switched on
    var heldLoops = 0
    var build: String?
    var counted: Counted?

    var total: Int { counted?.loops ?? loops.count }
    var saved: Int { counted?.saved ?? loops.filter { $0 == "S" }.count }
    var lost: Int { counted?.lost ?? loops.filter { $0 == "L" }.count }
    /// The most lost loops one after the other
    var longest: Int { counted?.longest ?? loops.split(whereSeparator: { $0 != "L" }).map(\.count).max() ?? 0 }
    var percent: Double { total > 0 ? Double(total - lost) / Double(total) * 100 : 0 }

    /// Seconds for 100 packets
    var speed: Double? {
        if let counted { return counted.speed }
        let all = packets.reduce(0, +)
        return all > 0 ? seconds.reduce(0, +) / Double(all) * 100 : nil
    }

    func speed(hour: Int) -> Double? {
        guard packets.indices.contains(hour), seconds.indices.contains(hour), packets[hour] > 0 else { return nil }
        return seconds[hour] / Double(packets[hour]) * 100
    }

    /// The goal: at most five lost loops, and never two one after the other
    var isGood: Bool { lost <= Self.goal && longest <= 1 }
    var isHeld: Bool { total > 0 && heldLoops * 2 > total }

    static let goal = 5
    /// More seconds for 100 packets than this is a slow connection
    static let slow = 5.0
    /// The pump is received well down to the first, and weakly below the second, in dBm
    static let goodSignal = -70
    static let weakSignal = -85
}

/// How the pump is connected at this moment. Only the Dana tells it.
struct PumpLinkStatus {
    let isConnected: Bool
    let isHeld: Bool
    let releasedUntil: Date?
}

/// Watches the connection to the pump and keeps its history by days. It only listens to what iAPS and the Dana write into
/// the log: it never talks to the pump, and nothing of the algorithm reads it. Every failure here stays without effect.
///
/// Files: Documents/PumpLink/2027-01-01.json, one for each day. They are never deleted.
final class PumpLink {
    static let shared = PumpLink()

    struct Live {
        var since: Date?
        var lastAnswer: Date?
        /// Seconds for 100 packets when the pump was last read
        var speed: Double?
        /// How strong the pump is received, in dBm. Only the held connection measures it
        var strength: Int?
    }

    /// Set once, when the app starts
    var status: (() -> PumpLinkStatus?)?

    private let lock = NSLock()
    private var current = Live()
    private var readingSince: Date?
    private var packets = 0
    private var lastPacket: Date?
    /// When the held connection was given back on purpose, and when it was last closed without an answer
    private var releasedAt: Date?
    private var silentAt: Date?

    /// Everything below is used only on this queue
    private let queue = DispatchQueue(label: "PumpLink.queue", qos: .utility)
    private var today: PumpLinkDay?
    private let directory: URL

    private init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        directory = documents.appendingPathComponent("PumpLink", isDirectory: true)
    }

    var live: Live {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    // MARK: What the log says

    func read(_ message: String) {
        if message.contains("Receiving data: ") {
            received()
        } else if message.contains("Connected to pump!") {
            lock.lock()
            current.since = Date()
            lock.unlock()
        } else if message.hasPrefix("Dana - Hold: ") {
            held(message)
        } else if message.contains("Device disconnected, name") || message.contains("Failed to disconnect: ") {
            lock.lock()
            current.since = nil
            current.strength = nil
            lock.unlock()
        }
    }

    /// What the held connection tells about itself
    private func held(_ message: String) {
        let strength = Self.strength(in: message)
        if let strength {
            lock.lock()
            current.strength = strength
            lock.unlock()
        }

        let now = Date()
        let kind: PumpLinkDay.Event.Kind
        var wasOpen: TimeInterval?
        if message.hasPrefix("Dana - Hold: pump released") || message.hasPrefix("Dana - Hold: off") {
            lock.lock()
            releasedAt = now
            lock.unlock()
            return
        } else if message.hasPrefix("Dana - Hold: connection closed by iAPS") {
            // Closed on purpose, or already told by the line about the missing answer
            lock.lock()
            let known = [releasedAt, silentAt].compactMap { $0 }.max() ?? .distantPast
            lock.unlock()
            guard now.timeIntervalSince(known) > 10 else { return }
            kind = .silent
            wasOpen = Self.openSeconds(in: message)
        } else if message.hasPrefix("Dana - Hold: connection closed by the pump") {
            kind = .dropped
        } else if message.hasPrefix("Dana - Hold: no answer to the second signal")
            || message.hasPrefix("Dana - Hold: no answer after")
        {
            kind = .silent
        } else if message.hasPrefix("Dana - Hold: the second signal was answered") {
            kind = .missed
        } else {
            return
        }

        if kind == .silent {
            lock.lock()
            silentAt = now
            lock.unlock()
        }
        let open = kind == .missed ? nil : wasOpen ?? live.since.map { now.timeIntervalSince($0) }
        change(dayOf: now) {
            $0.events.append(PumpLinkDay.Event(at: now, kind: kind, seconds: open, strength: strength))
        }
    }

    /// "… open for 4198 s, …"
    private static func openSeconds(in message: String) -> TimeInterval? {
        guard let start = message.range(of: "open for "),
              let end = message.range(of: " s", range: start.upperBound ..< message.endIndex)
        else { return nil }
        return TimeInterval(message[start.upperBound ..< end.lowerBound])
    }

    /// "… signal strength -62 dBm"
    private static func strength(in message: String) -> Int? {
        guard let start = message.range(of: "signal strength "),
              let end = message.range(of: " dBm", range: start.upperBound ..< message.endIndex)
        else { return nil }
        return Int(message[start.upperBound ..< end.lowerBound])
    }

    private func received() {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        current.lastAnswer = now
        guard readingSince != nil else { return }
        packets += 1
        lastPacket = now
    }

    /// The pump is read before each loop, always the same way, so the time tells how good the connection is
    func readingStarted() {
        lock.lock()
        defer { lock.unlock() }
        readingSince = Date()
        packets = 0
        lastPacket = nil
    }

    /// With the held connection all packets are told only after the reading, so its end is given and not guessed
    func readingEnded(at end: Date) {
        lock.lock()
        let started = readingSince, count = packets
        let last = lastPacket.map { min($0, end) }
        let connected = current.since.flatMap { $0 < end ? $0 : nil }
        readingSince = nil
        guard let started, let last, count >= Self.fewestPackets else {
            lock.unlock()
            return
        }
        // Without the time until the pump was found
        let begin = max(started, connected ?? started)
        let time = max(last.timeIntervalSince(begin), 0)
        current.speed = time / Double(count) * 100
        lock.unlock()

        let hour = Calendar.current.component(.hour, from: last)
        change(dayOf: last) { day in
            day.packets[hour] += count
            day.seconds[hour] += time
        }
    }

    /// A shorter reading says nothing about the speed
    private static let fewestPackets = 40

    // MARK: Loops

    /// Called at the end of each loop. Only what has to do with the pump counts as lost.
    func loopEnded(start: Date, error: String?) {
        var reason: FailedLoop.Reason?
        if let error {
            reason = error.contains("The loop did not end") ? .noAnswer : FailedLoop.reason(error)
            guard reason?.isPump == true else { return }
        }
        let status = self.status?()
        let isHeld = status?.isHeld == true && (status?.releasedUntil ?? .distantPast) < start
        change(dayOf: start) { day in
            day.loops.append(reason == nil ? "o" : "L")
            if isHeld { day.heldLoops += 1 }
            if let reason { day.events.append(PumpLinkDay.Event(at: start, kind: .lost, reason: reason.rawValue)) }
        }
    }

    /// The last loop was lost, but one of the next tries has reached the pump
    func loopSaved(start: Date, after seconds: Int) {
        change(dayOf: start) { day in
            guard let index = day.events.lastIndex(where: { abs($0.at.timeIntervalSince(start)) < 0.5 && $0.kind == .lost }),
                  day.loops.last == "L"
            else { return }
            day.events[index].kind = .saved
            day.events[index].seconds = Double(seconds)
            day.loops.removeLast()
            day.loops.append("S")
        }
    }

    // MARK: The days

    /// Newest first
    func days(_ completion: @escaping ([PumpLinkDay]) -> Void) {
        queue.async {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: self.directory.path)) ?? []
            var found: [String: PumpLinkDay] = [:]
            for day in Self.counted { found[day.id] = day }
            for name in names where name.hasSuffix(".json") {
                let id = String(name.dropLast(5))
                if let today = self.today, today.id == id {
                    found[id] = today
                } else if case let .day(day) = self.load(id) {
                    found[id] = day
                }
            }
            let list = found.values.sorted { $0.id > $1.id }
            DispatchQueue.main.async { completion(list) }
        }
    }

    static func id(of date: Date) -> String { formatter.string(from: date) }
    static func date(of id: String) -> Date? { formatter.date(from: id) }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private enum Loaded {
        case none
        /// It is there but can't be read now, for example before the first unlock. Never write over it.
        case locked
        case day(PumpLinkDay)
    }

    private func change(dayOf date: Date, _ body: @escaping (inout PumpLinkDay) -> Void) {
        queue.async {
            let id = Self.id(of: date)
            var day: PumpLinkDay
            if let today = self.today, today.id == id {
                day = today
            } else {
                switch self.load(id) {
                case .locked: return
                case .none: day = PumpLinkDay(id: id)
                case let .day(stored): day = stored
                }
            }
            body(&day)
            day.build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            self.today = day
            self.save(day)
        }
    }

    private func url(_ id: String) -> URL { directory.appendingPathComponent(id + ".json") }

    private func load(_ id: String) -> Loaded {
        let url = self.url(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return .none }
        guard let data = try? Data(contentsOf: url) else { return .locked }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let day = try? decoder.decode(PumpLinkDay.self, from: data),
              day.packets.count == 24, day.seconds.count == 24
        else {
            // Kept beside the new one
            try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("bad"))
            return .none
        }
        return .day(day)
    }

    private func save(_ day: PumpLinkDay) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(day) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url(day.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// The days before build 57, counted from the log files in the same way
    private static let counted: [PumpLinkDay] = numbers.map { row -> PumpLinkDay in
        var day = PumpLinkDay(id: row.id)
        day.counted = PumpLinkDay.Counted(
            loops: row.loops,
            saved: row.saved,
            lost: row.lost,
            longest: row.longest,
            speed: row.speed
        )
        return day
    }

    private typealias Row = (id: String, loops: Int, saved: Int, lost: Int, longest: Int, speed: Double?)
    private static let numbers: [Row] = [
        ("2026-12-22", 265, 0, 13, 4, nil),
        ("2026-12-23", 273, 0, 12, 2, 4.4),
        ("2026-12-24", 254, 0, 6, 2, 3.4),
        ("2026-12-25", 251, 2, 13, 2, 3.8),
        ("2026-12-26", 284, 6, 6, 1, 3.8),
        ("2026-12-27", 258, 3, 0, 0, 3.8),
        ("2026-12-28", 279, 8, 7, 5, 3.8),
        ("2026-12-29", 243, 14, 4, 2, 4.1),
        ("2026-12-30", 279, 6, 0, 0, 3.6),
        ("2026-12-31", 280, 12, 7, 1, 4.0)
    ]
}
