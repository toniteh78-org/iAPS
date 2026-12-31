import CoreData
import Foundation
import Swinject
import UIKit

// Report module, data part.
//
// READ ONLY. It reads the files of the archive in Documents/ReportArchive and makes plain copies of
// what iAPS already keeps in its database (glucose, meals, overrides, algorithm log, loop records).
// It never writes to iAPS storage, never saves a Core Data context and never calls the algorithm.

// MARK: - Language

enum RptLang: String, CaseIterable, Identifiable {
    case bg
    case de
    case en

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bg: return "Български"
        case .de: return "Deutsch"
        case .en: return "English"
        }
    }

    func t(_ bg: String, _ de: String, _ en: String) -> String {
        switch self {
        case .bg: return bg
        case .de: return de
        case .en: return en
        }
    }

    var locale: Locale {
        switch self {
        case .bg: return Locale(identifier: "bg_BG")
        case .de: return Locale(identifier: "de_DE")
        case .en: return Locale(identifier: "en_GB")
        }
    }

    var fpu: String { t("FPU", "FPE", "FPU") }
    var carbsShort: String { t("ВХ", "KH", "Carbs") }
}

// MARK: - Formatting

enum RptFmt {
    static let mgPerMmol = 18.0182

    static func num(_ v: Double, _ digits: Int, _ l: RptLang) -> String {
        String(format: "%.\(digits)f", locale: l.locale, v)
    }

    static func glucose(_ mg: Double, mmol: Bool, _ l: RptLang) -> String {
        mmol ? num(mg / mgPerMmol, 1, l) : num(mg, 0, l)
    }

    static func unit(_ mmol: Bool) -> String { mmol ? "mmol/L" : "mg/dL" }

    private static func text(_ d: Date, _ format: String, _ l: RptLang) -> String {
        let f = DateFormatter()
        f.locale = l.locale
        f.dateFormat = format
        return f.string(from: d)
    }

    static func time(_ d: Date) -> String { text(d, "HH:mm", .en) }

    static func long(_ d: Date, _ l: RptLang) -> String {
        let s = text(d, l == .de ? "EEEE, d. MMMM" : "EEEE, d MMMM", l)
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    static func weekday(_ d: Date, _ l: RptLang) -> String {
        let s = String(text(d, "EEE", l).replacingOccurrences(of: ".", with: "").prefix(3))
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    static func dayNumber(_ d: Date) -> String { text(d, "d", .en) }
    static func short(_ d: Date, _ l: RptLang) -> String { weekday(d, l) + " " + dayNumber(d) }
    static func month(_ d: Date, _ l: RptLang) -> String {
        let s = text(d, "LLLL yyyy", l)
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    static func year(_ d: Date) -> String { text(d, "yyyy", .en) }
    /// 05.03.1980, the same in every language
    static func birth(_ d: Date) -> String { text(d, "dd.MM.yyyy", .en) }
    static func numeric(_ d: Date) -> String { text(d, "d.MM", .en) }

    /// `last` is the last day that is part of the range.
    static func range(_ first: Date, _ last: Date, _ l: RptLang, short: Bool = false) -> String {
        let cal = Calendar.current
        let m = short ? "MMM" : "MMMM"
        if cal.isDate(first, inSameDayAs: last) { return text(last, "d \(m)", l) }
        if cal.isDate(first, equalTo: last, toGranularity: .month) {
            return text(first, "d", l) + " - " + text(last, "d \(m)", l)
        }
        return text(first, "d \(m)", l) + " - " + text(last, "d \(m)", l)
    }

    static func duration(_ seconds: TimeInterval, _ l: RptLang) -> String {
        let minutes = max(0, Int((seconds / 60).rounded()))
        let h = minutes / 60
        let m = minutes % 60
        let hs = l.t("ч", "Std.", "h")
        let ms = l.t("мин", "Min.", "min")
        if h == 0 { return "\(m) \(ms)" }
        return m == 0 ? "\(h) \(hs)" : "\(h) \(hs) \(m) \(ms)"
    }
}

// MARK: - Models

struct RptGlucose {
    let date: Date
    let mgdl: Double
}

enum RptMealKind: Int, CaseIterable, Identifiable {
    case breakfast
    case lunch
    case dinner
    case other

    var id: Int { rawValue }

    func title(_ l: RptLang) -> String {
        switch self {
        case .breakfast: return l.t("Закуска", "Frühstück", "Breakfast")
        case .lunch: return l.t("Обяд", "Mittagessen", "Lunch")
        case .dinner: return l.t("Вечеря", "Abendessen", "Dinner")
        case .other: return l.t("Друго", "Sonstiges", "Other")
        }
    }
}

struct RptMeal: Identifiable {
    let id: String
    let date: Date
    let created: Date
    var kind: RptMealKind = .other
    let carbs: Double
    let fat: Double
    let protein: Double
    let fiber: Double
    let note: String
    let micros: [MicroNutrient: Double]

    // Filled in once glucose and insulin of the day are known.
    var fpuGrams = 0.0
    var bolus = 0.0
    var smb3h = 0.0
    var before: Double?
    var peak: Double?
    var after3h: Double?

    var kcal: Double { carbs * 4 + protein * 4 + fat * 9 }
    /// 1 FPU = 100 kcal from fat and protein.
    var fpu: Double { (protein * 4 + fat * 9) / 100 }
}

struct RptDot {
    let date: Date
    let grams: Double
}

enum RptInsulinKind {
    case bolus
    case smb
    case external
}

struct RptInsulin {
    let date: Date
    let units: Double
    let kind: RptInsulinKind
}

enum RptEventKind: String, CaseIterable, Identifiable {
    case reservoir
    case site
    case battery
    case occlusion
    case connection
    case suspend
    case alarm

    var id: String { rawValue }

    /// Errors have their own switch in the PDF.
    var isError: Bool { self == .occlusion || self == .connection || self == .alarm }

    func title(_ l: RptLang) -> String {
        switch self {
        case .reservoir: return l.t("Резервоар", "Reservoir", "Reservoir")
        case .site: return l.t("Нов сет", "Neuer Katheter", "New set")
        case .battery: return l.t("Батерия", "Batterie", "Battery")
        case .occlusion: return l.t("Запушване", "Verstopfung", "Occlusion")
        case .connection: return l.t("Без връзка", "Keine Verbindung", "No connection")
        case .suspend: return l.t("Прекъсване", "Unterbrechung", "Suspended")
        case .alarm: return l.t("Други аларми", "Andere Alarme", "Other alarms")
        }
    }

    func eventTitle(_ l: RptLang) -> String {
        switch self {
        case .reservoir: return l.t("Нов резервоар", "Neues Reservoir", "New reservoir")
        case .occlusion: return l.t("Запушване на сета", "Katheter verstopft", "Set occlusion")
        case .connection: return l.t("Загубена връзка", "Verbindung verloren", "Connection lost")
        case .alarm: return l.t("Аларма", "Alarm", "Alarm")
        default: return title(l)
        }
    }
}

struct RptEvent {
    let date: Date
    let kind: RptEventKind
    var note: String = ""
    var duration: TimeInterval?

    func detail(_ l: RptLang) -> String {
        if let d = duration, d >= 30 { return RptFmt.duration(d, l) }
        return note
    }
}

struct RptOverride {
    let start: Date
    let end: Date
    let name: String
    let percent: Double
    let target: Double?

    func title(_ l: RptLang) -> String {
        (name.isEmpty ? "" : name + " ") + RptFmt.num(percent, 0, l) + "%"
    }
}

struct RptTempTarget {
    let start: Date
    let end: Date
    let target: Double
}

/// One loop cycle, copied from the log that iAPS keeps. ISF and target are always in mg/dL here.
struct RptAlgo {
    let date: Date
    let glucose: Double
    let isf: Double
    let cr: Double
    let ratio: Double
    let target: Double
    let iob: Double
    let cob: Double
    let rate: Double
    let smb: Double
}

struct RptIsfChange {
    let date: Date
    let fromIsf: Double
    let toIsf: Double
    let fromRatio: Double
    let toRatio: Double
}

/// Why the closed loop stood still.
enum RptPauseReason: Int, CaseIterable, Identifiable {
    case connection
    case sensor
    case suspended
    case other

    var id: Int { rawValue }

    func title(_ l: RptLang) -> String {
        switch self {
        case .connection: return l.t("Загубена връзка с помпата", "Keine Verbindung zur Pumpe", "No connection to the pump")
        case .sensor: return l.t("Без данни от сензора", "Keine Sensordaten", "No sensor data")
        case .suspended: return l.t("Помпата е спряна", "Pumpe angehalten", "Pump suspended")
        case .other: return l.t("Друга или неизвестна причина", "Andere oder unbekannte Ursache", "Other or unknown reason")
        }
    }
}

struct RptPause {
    let start: Date
    let end: Date
    let reason: RptPauseReason
}

/// A bolus that ended before the whole dose was given.
struct RptStopped {
    let date: Date
    let planned: Double
    let given: Double
}

// MARK: - Glucose statistics

struct RptGoals: Equatable {
    var minInRange = 70.0
    var maxLow = 4.0
}

struct RptStat {
    /// very low, low, in range, high, very high (percent)
    var zones: [Double] = [0, 0, 0, 0, 0]
    /// Number of readings. Not called count, because the formatter would turn "count > 0" into isEmpty.
    var samples = 0
    var avg = 0.0
    var sd = 0.0

    var cv: Double { avg > 0 ? sd / avg * 100 : 0 }
    var gmi: Double { 3.31 + 0.02392 * avg }
    var inRange: Double { zones[2] }
    var low: Double { zones[0] + zones[1] }

    /// Whole percentages that always add up to 100.
    var rounded: [Int] {
        guard samples > 0 else { return [0, 0, 0, 0, 0] }
        var out = zones.map { Int($0) }
        let rest = 100 - out.reduce(0, +)
        let order = zones.indices.sorted { zones[$0] - Double(out[$0]) > zones[$1] - Double(out[$1]) }
        for i in order.prefix(max(0, rest)) { out[i] += 1 }
        return out
    }

    /// 2 = goal reached, 1 = close, 0 = far away
    func score(_ g: RptGoals) -> Int {
        if inRange >= g.minInRange, low <= g.maxLow { return 2 }
        if inRange < g.minInRange - 10 || low > g.maxLow * 2 { return 0 }
        return 1
    }

    static func zone(_ mg: Double) -> Int {
        if mg < 54 { return 0 }
        if mg < 70 { return 1 }
        if mg <= 180 { return 2 }
        if mg <= 250 { return 3 }
        return 4
    }

    static func make(_ values: [Double]) -> RptStat {
        var s = RptStat()
        s.samples = values.count
        guard !values.isEmpty else { return s }
        let n = Double(values.count)
        s.avg = values.reduce(0, +) / n
        var counts = [0, 0, 0, 0, 0]
        var squares = 0.0
        for v in values {
            counts[zone(v)] += 1
            squares += (v - s.avg) * (v - s.avg)
        }
        s.sd = (squares / n).squareRoot()
        s.zones = counts.map { Double($0) / n * 100 }
        return s
    }
}

// MARK: - One day

struct RptPumpDay {
    /// In the units of the report
    let units: Double
    /// As the pump shows it on its screen
    let screen: Double
    let isApproximate: Bool
    let isClosed: Bool
}

struct RptDay: Identifiable {
    let date: Date
    var glucose: [RptGlucose] = []
    var meals: [RptMeal] = []
    var dots: [RptDot] = []
    var insulin: [RptInsulin] = []
    /// Delivered basal in U/h for each 5 minute step. Empty when it is not known.
    var basalRates: [Double] = []
    var basalTotal: Double?
    var bolusTotal: Double?
    var smbTotal: Double?
    var events: [RptEvent] = []
    var overrides: [RptOverride] = []
    var targets: [RptTempTarget] = []
    var algo: [RptAlgo] = []
    var stopped: [RptStopped] = []
    /// Seconds of the day that the loop records cover, 0 when there are none.
    var loopSeconds = 0.0
    var pauses: [RptPause] = []
    var stat = RptStat()
    /// What the pump itself has counted, nil when it is not known
    var pump: RptPumpDay?

    var id: Date { date }
    var end: Date { Calendar.current.date(byAdding: .day, value: 1, to: date) ?? date.addingTimeInterval(86400) }

    var hasData: Bool { !glucose.isEmpty || !meals.isEmpty || !insulin.isEmpty || !events.isEmpty || !algo.isEmpty }
    var carbs: Double { meals.reduce(0) { $0 + $1.carbs } }
    var fat: Double { meals.reduce(0) { $0 + $1.fat } }
    var protein: Double { meals.reduce(0) { $0 + $1.protein } }
    var fiber: Double { meals.reduce(0) { $0 + $1.fiber } }
    var kcal: Double { meals.reduce(0) { $0 + $1.kcal } }
    var fpu: Double { meals.reduce(0) { $0 + $1.fpu } }
    var fpuGrams: Double { meals.reduce(0) { $0 + $1.fpuGrams } }
    /// Injected with a pen or syringe. It is part of `bolusTotal`.
    var external: Double { insulin.reduce(0) { $0 + ($1.kind == .external ? $1.units : 0) } }
    var insulinTotal: Double? {
        guard let b = bolusTotal, let r = basalTotal else { return nil }
        return b + (smbTotal ?? 0) + r
    }

    var micros: [MicroNutrient: Double] {
        var out: [MicroNutrient: Double] = [:]
        for m in meals { for (k, v) in m.micros { out[k, default: 0] += v } }
        return out
    }

    /// Position inside the day, 0 to 1.
    func fraction(_ d: Date) -> Double {
        min(1, max(0, d.timeIntervalSince(date) / max(1, end.timeIntervalSince(date))))
    }

    func glucoseNear(_ d: Date, within seconds: TimeInterval = 1200) -> Double? {
        var best: RptGlucose?
        for g in glucose {
            if let b = best {
                if abs(g.date.timeIntervalSince(d)) < abs(b.date.timeIntervalSince(d)) { best = g }
            } else { best = g }
        }
        guard let b = best, abs(b.date.timeIntervalSince(d)) <= seconds else { return nil }
        return b.mgdl
    }

    /// ISF changes, compared with the precision that is shown.
    var isfChanges: [RptIsfChange] {
        var out: [RptIsfChange] = []
        guard algo.count > 1 else { return out }
        for i in 1 ..< algo.count {
            let a = algo[i - 1]
            let b = algo[i]
            guard a.isf > 0, b.isf > 0 else { continue }
            let changed = (a.isf / RptFmt.mgPerMmol * 10).rounded() != (b.isf / RptFmt.mgPerMmol * 10).rounded()
            if changed {
                out.append(RptIsfChange(date: b.date, fromIsf: a.isf, toIsf: b.isf, fromRatio: a.ratio, toRatio: b.ratio))
            }
        }
        return out
    }
}

// MARK: - Average of several days

struct RptAverage {
    let days: [RptDay]
    let stat: RptStat
    let carbs: Double
    let fat: Double
    let protein: Double
    let fiber: Double
    let kcal: Double
    let fpu: Double
    let fpuGrams: Double
    let basal: Double?
    let bolus: Double?
    let smb: Double?
    let total: Double?
    let external: Double
    let micros: [MicroNutrient: Double]

    init(_ all: [RptDay]) {
        let list = all.filter { $0.hasData }
        days = list
        stat = RptStat.make(list.flatMap { $0.glucose.map { $0.mgdl } })
        let food = list.filter { !$0.meals.isEmpty }
        func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
        func meanOpt(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }
        carbs = mean(food.map { $0.carbs })
        fat = mean(food.map { $0.fat })
        protein = mean(food.map { $0.protein })
        fiber = mean(food.map { $0.fiber })
        kcal = mean(food.map { $0.kcal })
        fpu = mean(food.map { $0.fpu })
        fpuGrams = mean(food.map { $0.fpuGrams })
        let known = list.filter { $0.insulinTotal != nil }
        basal = meanOpt(known.compactMap { $0.basalTotal })
        bolus = meanOpt(known.compactMap { $0.bolusTotal })
        smb = meanOpt(known.compactMap { $0.smbTotal })
        total = meanOpt(known.compactMap { $0.insulinTotal })
        external = mean(known.map { $0.external })
        let withMicros = food.map { $0.micros }.filter { !$0.isEmpty }
        var sums: [MicroNutrient: Double] = [:]
        for m in withMicros { for (k, v) in m { sums[k, default: 0] += v } }
        micros = sums.mapValues { $0 / Double(max(1, withMicros.count)) }
    }

    /// Boluses that were given by hand with the pump.
    var manual: Double? { bolus.map { max(0, $0 - external) } }

    func goalDays(_ g: RptGoals) -> Int { days.filter { $0.stat.samples > 0 && $0.stat.score(g) == 2 }.count }
    var glucoseDays: Int { days.filter { $0.stat.samples > 0 }.count }
    var bestDay: RptDay? { days.filter { $0.stat.samples > 0 }.max { $0.stat.inRange < $1.stat.inRange } }
    func events(_ kind: RptEventKind) -> Int { days.reduce(0) { $0 + $1.events.filter { $0.kind == kind }.count } }

    func meals(_ kind: RptMealKind) -> [(day: RptDay, meal: RptMeal)] {
        days.flatMap { d in d.meals.filter { $0.kind == kind }.map { (day: d, meal: $0) } }
    }

    /// Lowest, average and highest value of the algorithm log.
    func algoRange(_ value: (RptAlgo) -> Double) -> (Double, Double, Double)? {
        let v = days.flatMap { $0.algo.map(value) }.filter { $0 > 0 }
        guard let lo = v.min(), let hi = v.max() else { return nil }
        return (lo, v.reduce(0, +) / Double(v.count), hi)
    }

    /// Glucose of a typical day: one value per half hour for each requested percentile.
    func typicalDay(_ percentiles: [Double]) -> [[Double?]] {
        var bins = [[Double]](repeating: [], count: 48)
        for d in days {
            for g in d.glucose { bins[min(47, Int(d.fraction(g.date) * 48))].append(g.mgdl) }
        }
        let sorted = bins.map { $0.sorted() }
        return percentiles.map { p in
            sorted.map { v -> Double? in
                guard !v.isEmpty else { return nil }
                let k = Double(v.count - 1) * p
                let i = Int(k)
                let j = min(i + 1, v.count - 1)
                return v[i] + (v[j] - v[i]) * (k - Double(i))
            }
        }
    }
}

// MARK: - Against the pump

/// One day in the report beside the same day on the pump. Rounded as it is shown, so every sum fits to the list.
struct RptPumpRow: Identifiable {
    let date: Date
    /// Without insulin from a pen, the pump knows nothing of it
    let report: Double
    let pump: Double
    let screen: Double
    let isApproximate: Bool

    var id: Date { date }
    var difference: Double { RptPumpRow.tenth(report - pump) }
    var isFar: Bool { pump > 0 && abs(difference) / pump > 0.03 }

    static func tenth(_ v: Double) -> Double { (v * 10).rounded() / 10 }

    init?(_ day: RptDay) {
        guard let p = day.pump, let total = day.insulinTotal else { return nil }
        date = day.date
        report = RptPumpRow.tenth(total - day.external)
        pump = RptPumpRow.tenth(p.units)
        screen = p.screen
        isApproximate = p.isApproximate
    }
}

struct RptPumpCompare {
    /// Finished days with a number of the pump, oldest first
    let rows: [RptPumpRow]
    /// All days of the period
    let days: [RptDay]
    let hasPen: Bool

    init(_ all: [RptDay]) {
        days = all
        rows = all.filter { $0.pump?.isClosed ?? false }.compactMap { RptPumpRow($0) }
        hasPen = all.contains { $0.pump != nil && $0.external > 0 }
    }

    var report: Double { rows.reduce(0) { $0 + $1.report } }
    var pump: Double { rows.reduce(0) { $0 + $1.pump } }
    var difference: Double { RptPumpRow.tenth(report - pump) }
    var percent: Double { pump > 0 ? difference / pump * 100 : 0 }
    var isApproximate: Bool { rows.contains { $0.isApproximate } }

    /// Per day
    var averageReport: Double { rows.isEmpty ? 0 : RptPumpRow.tenth(report / Double(rows.count)) }
    var averagePump: Double { rows.isEmpty ? 0 : RptPumpRow.tenth(pump / Double(rows.count)) }
    var averageDifference: Double { RptPumpRow.tenth(averageReport - averagePump) }
    /// How far a day is away, up or down. The sum alone would hide that.
    var averageDistance: Double {
        rows.isEmpty ? 0 : rows.reduce(0) { $0 + abs($1.difference) } / Double(rows.count)
    }

    var farthest: RptPumpRow? { rows.max { abs($0.difference) < abs($1.difference) } }

    /// From the first day that the pump has counted
    var known: [RptDay] {
        guard let first = days.firstIndex(where: { $0.pump != nil }) else { return [] }
        return Array(days[first...])
    }

    /// Monday to Sunday, newest first
    var weeks: [RptPumpWeek] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Calendar.current.timeZone
        calendar.firstWeekday = 2
        let groups = Dictionary(grouping: known) { day in
            calendar.dateInterval(of: .weekOfYear, for: day.date)?.start ?? day.date
        }
        return groups.keys.sorted(by: >).map { RptPumpWeek(id: $0, compare: RptPumpCompare(groups[$0] ?? [])) }
    }
}

struct RptPumpWeek: Identifiable {
    let id: Date
    let compare: RptPumpCompare
}

struct RptWeek: Identifiable {
    let first: Date
    let last: Date
    let average: RptAverage
    var id: Date { first }

    /// Blocks of seven days that end with the last day of the period. Newest first.
    static func split(_ days: [RptDay]) -> [RptWeek] {
        var out: [RptWeek] = []
        var end = days.count
        while end > 0 {
            let start = max(0, end - 7)
            let part = Array(days[start ..< end])
            out.append(RptWeek(first: part[0].date, last: part[part.count - 1].date, average: RptAverage(part)))
            end = start
        }
        return out
    }
}

// MARK: - Nutrients

enum RptNutrients {
    static let vitamins: [MicroNutrient] = [
        .vitaminA, .vitaminB1, .vitaminB2, .vitaminB3, .vitaminB5, .vitaminB6, .vitaminB7,
        .vitaminB9, .vitaminB12, .vitaminC, .vitaminD, .vitaminE, .vitaminK
    ]
    static let minerals: [MicroNutrient] = [
        .calcium, .iron, .magnesium, .potassium, .zinc, .phosphorus, .copper, .manganese, .selenium, .iodine, .salt
    ]

    static func name(_ n: MicroNutrient, _ l: RptLang) -> String {
        let v = l.t("Витамин", "Vitamin", "Vitamin")
        switch n {
        case .vitaminA: return "\(v) A"
        case .vitaminB1: return "\(v) B1"
        case .vitaminB2: return "\(v) B2"
        case .vitaminB3: return "\(v) B3"
        case .vitaminB5: return "\(v) B5"
        case .vitaminB6: return "\(v) B6"
        case .vitaminB7: return "\(v) B7"
        case .vitaminB9: return l.t("Фолат B9", "Folat B9", "Folate B9")
        case .vitaminB12: return "\(v) B12"
        case .vitaminC: return "\(v) C"
        case .vitaminD: return "\(v) D"
        case .vitaminE: return "\(v) E"
        case .vitaminK: return "\(v) K"
        case .calcium: return l.t("Калций", "Kalzium", "Calcium")
        case .iron: return l.t("Желязо", "Eisen", "Iron")
        case .magnesium: return l.t("Магнезий", "Magnesium", "Magnesium")
        case .potassium: return l.t("Калий", "Kalium", "Potassium")
        case .zinc: return l.t("Цинк", "Zink", "Zinc")
        case .phosphorus: return l.t("Фосфор", "Phosphor", "Phosphorus")
        case .copper: return l.t("Мед", "Kupfer", "Copper")
        case .manganese: return l.t("Манган", "Mangan", "Manganese")
        case .selenium: return l.t("Селен", "Selen", "Selenium")
        case .iodine: return l.t("Йод", "Jod", "Iodine")
        case .salt: return l.t("Сол", "Salz", "Salt")
        }
    }

    static func amount(_ v: Double, _ l: RptLang) -> String {
        RptFmt.num(v, v >= 20 ? 0 : 1, l)
    }

    /// 0 orange, 1 mint, 2 green, 3 cyan, 4 yellow. Same limits as in iAPS.
    static func level(_ n: MicroNutrient, _ percent: Double) -> Int {
        if n.shouldLimitExcess {
            if percent < 20 { return 0 }
            if percent < 75 { return 3 }
            if percent <= 125 { return 1 }
            return percent <= 200 ? 4 : 0
        }
        if percent < 25 { return 0 }
        return percent < 75 ? 1 : 2
    }
}

struct RptPerson {
    var age = 35
    var sex: Sex = .secret

    /// The unit comes from the reference value. iAPS labels folate and biotin mg, but counts them in µg.
    func reference(_ n: MicroNutrient) -> (value: Double, unit: String) {
        let r = EFSAReferenceIntakes.value(for: n, age: age, sex: sex)
        return (value: r.value, unit: r.unit)
    }
}

// MARK: - What the builder needs from the settings

struct RptContext {
    /// Start minute of the day and rate.
    var basal: [(minute: Int, rate: Double)] = []
    /// ISF in mg/dL and the carb ratio, exactly as they stand in iAPS.
    var isf: [(minute: Int, value: Double)] = []
    var cr: [(minute: Int, value: Double)] = []
    var fpuFactor = 0.5
    /// New in 8.4.0: the conversion can be switched off in the FPU settings.
    var fpuActive = true
    var fpuCapHours = 8
    var fpuInterval = 30
    var fpuDelay = 60
    var person = RptPerson()
    /// 2 when U200 is in the pump, but iAPS is set to U100 with halved settings. Only for the report.
    var insulinFactor = 1.0

    /// iAPS converts by itself when its own concentration is not U100. Then nothing may be added here.
    static var iapsConverts: Bool { CoreDataStorage().insulinConcentration().concentration != 1 }

    func scheduledRate(minute: Int) -> Double {
        var rate = basal.last?.rate ?? 0
        for e in basal where e.minute <= minute { rate = e.rate }
        return rate
    }

    /// Average over 24 hours of values that start at a minute of the day.
    static func dayMean(_ list: [(minute: Int, value: Double)]) -> Double? {
        guard !list.isEmpty else { return nil }
        var sum = 0.0
        for step in 0 ..< 288 {
            var now = list[list.count - 1].value
            for e in list where e.minute <= step * 5 { now = e.value }
            sum += now
        }
        return sum / 288
    }

    static func make(_ resolver: Resolver) -> RptContext {
        var c = RptContext()
        if UserDefaults.standard.bool(forKey: "rpt.u200"), !iapsConverts { c.insulinFactor = 2 }
        if let storage = resolver.resolve(FileStorage.self),
           let list = storage.retrieve(OpenAPS.Settings.basalProfile, as: [BasalProfileEntry].self)
        {
            c.basal = list
                .map { (minute: $0.minutes, rate: NSDecimalNumber(decimal: $0.rate).doubleValue) }
                .sorted { $0.minute < $1.minute }
        }
        if let storage = resolver.resolve(FileStorage.self) {
            if let own = storage.retrieve(OpenAPS.Settings.insulinSensitivities, as: InsulinSensitivities.self) {
                let toMg = own.units == .mmolL ? RptFmt.mgPerMmol : 1
                c.isf = own.sensitivities
                    .map { (minute: $0.offset, value: NSDecimalNumber(decimal: $0.sensitivity).doubleValue * toMg) }
                    .sorted { $0.minute < $1.minute }
            }
            if let own = storage.retrieve(OpenAPS.Settings.carbRatios, as: CarbRatios.self) {
                c.cr = own.schedule
                    .map { (minute: $0.offset, value: NSDecimalNumber(decimal: $0.ratio).doubleValue) }
                    .sorted { $0.minute < $1.minute }
            }
        }
        if let s = resolver.resolve(SettingsManager.self)?.settings {
            c.fpuFactor = NSDecimalNumber(decimal: s.individualAdjustmentFactor).doubleValue
            c.fpuActive = s.fatProteinConversion
            c.fpuCapHours = max(1, s.timeCap)
            c.fpuInterval = max(1, s.minuteInterval)
            c.fpuDelay = s.delay
            let years = Calendar.current.dateComponents([.year], from: s.birthDate, to: Date()).year ?? 35
            c.person = RptPerson(age: years, sex: Sex.savedSettings(s.sexSetting))
        }
        return c
    }
}

// MARK: - Archive files

enum RptArchive {
    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func date(_ value: Any?) -> Date? {
        if let s = value as? String { return isoFrac.date(from: s) ?? iso.date(from: s) }
        if let n = value as? NSNumber {
            let v = n.doubleValue
            return Date(timeIntervalSince1970: v > 100_000_000_000 ? v / 1000 : v)
        }
        return nil
    }

    static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    /// Records of one kind. Only the monthly files (UTC) that can touch the period are opened.
    static func records(kind: String, from start: Date, to end: Date) -> [[String: Any]] {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ReportArchive", isDirectory: true),
            let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path)
        else { return [] }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM"
        let firstName = "\(kind)-\(f.string(from: start.addingTimeInterval(-2 * 86400))).jsonl"
        let lastName = "\(kind)-\(f.string(from: end)).jsonl"
        var out: [[String: Any]] = []
        for name in files.sorted() where name.hasPrefix(kind + "-") && name.hasSuffix(".jsonl") {
            guard name >= firstName, name <= lastName,
                  let text = try? String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
            else { continue }
            for line in text.split(separator: "\n") {
                guard let raw = line.data(using: .utf8),
                      let object = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
                      let data = object["data"] as? [String: Any]
                else { continue }
                out.append(data)
            }
        }
        return out
    }
}

// MARK: - iAPS database, fetch only

enum RptDatabase {
    /// Plain copies of saved rows. Dictionary results can not change the database.
    static func rows(
        _ context: NSManagedObjectContext,
        _ entity: String,
        _ keys: [String],
        dateKey: String,
        from start: Date,
        to end: Date
    ) -> [[String: Any]] {
        let request = NSFetchRequest<NSFetchRequestResult>(entityName: entity)
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = keys
        request.predicate = NSPredicate(format: "%K >= %@ AND %K < %@", dateKey, start as NSDate, dateKey, end as NSDate)
        request.sortDescriptors = [NSSortDescriptor(key: dateKey, ascending: true)]
        let result = try? context.fetch(request)
        return (result as? [[String: Any]]) ?? []
    }

    static func number(_ row: [String: Any], _ key: String) -> Double {
        (row[key] as? NSNumber)?.doubleValue ?? 0
    }
}

// MARK: - Builder

enum RptBuilder {
    private struct Temp {
        let start: Date
        let end: Date
        let rate: Double
    }

    static func build(from first: Date, to end: Date, context c: RptContext) -> [RptDay] {
        let cal = Calendar.current
        var days: [RptDay] = []
        var index: [Date: Int] = [:]
        var cursor = cal.startOfDay(for: first)
        while cursor < end {
            index[cursor] = days.count
            days.append(RptDay(date: cursor))
            guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        guard let start = days.first?.date else { return [] }
        func slot(_ d: Date) -> Int? { index[cal.startOfDay(for: d)] }

        let database = CoreDataStack.shared.persistentContainer.newBackgroundContext()
        database.performAndWait {
            readGlucose(&days, database, start, end, slot)
            readMeals(&days, database, start, end, slot)
            readAlgo(&days, database, start, end, slot)
            readOverrides(&days, database, start, end)
            readLoopErrors(&days, database, start, end, slot)
            readLoops(&days, database, start, end)
        }
        let firstPumpDay = readPump(&days, start, end, slot, c)
        database.performAndWait {
            readOldInsulin(&days, database, start, end, before: firstPumpDay, slot)
        }
        readTargets(&days, start, end)

        let archivedFPU = RptArchive.records(kind: "carbs", from: start, to: end)
            .filter { ($0["isFPU"] as? Bool) == true }
        var fpuByMeal: [Int: [RptDot]] = [:]
        for r in archivedFPU {
            guard let created = RptArchive.date(r["created_at"]),
                  let when = RptArchive.date(r["actualDate"]),
                  let grams = RptArchive.number(r["carbs"]), grams > 0
            else { continue }
            fpuByMeal[Int(created.timeIntervalSince1970), default: []].append(RptDot(date: when, grams: grams))
        }

        var allDots: [RptDot] = []
        for i in days.indices {
            for j in days[i].meals.indices {
                let m = days[i].meals[j]
                let key = Int(m.created.timeIntervalSince1970)
                let stored = (key - 2 ... key + 2).compactMap { fpuByMeal[$0] }.first
                let dots = stored ?? fpuDots(m, c)
                days[i].meals[j].fpuGrams = stored == nil
                    ? (c.fpuActive ? m.fpu * 10 * c.fpuFactor : 0)
                    : dots.reduce(0) { $0 + $1.grams }
                allDots.append(contentsOf: dots)
            }
        }
        for d in allDots {
            if let i = slot(d.date) { days[i].dots.append(d) }
        }

        if c.insulinFactor != 1 { for i in days.indices { scale(&days[i], c.insulinFactor) } }
        for i in days.indices { finish(&days, i) }

        let counted = PumpCounter.shared.days
        for i in days.indices {
            guard let day = counted[PumpCounter.key(days[i].date)] else { continue }
            days[i].pump = RptPumpDay(
                units: day.units * day.concentration * c.insulinFactor, screen: day.units,
                isApproximate: day.isApproximate, isClosed: day.isClosed
            )
        }
        return days
    }

    /// Real units: doses times the factor, everything "per unit" divided by it.
    private static func scale(_ d: inout RptDay, _ f: Double) {
        d.insulin = d.insulin.map { RptInsulin(date: $0.date, units: $0.units * f, kind: $0.kind) }
        d.basalRates = d.basalRates.map { $0 * f }
        d.basalTotal = d.basalTotal.map { $0 * f }
        d.bolusTotal = d.bolusTotal.map { $0 * f }
        d.smbTotal = d.smbTotal.map { $0 * f }
        d.stopped = d.stopped.map { RptStopped(date: $0.date, planned: $0.planned * f, given: $0.given * f) }
        d.algo = d.algo.map { a in
            RptAlgo(
                date: a.date, glucose: a.glucose, isf: a.isf / f, cr: a.cr / f, ratio: a.ratio, target: a.target,
                iob: a.iob * f, cob: a.cob, rate: a.rate * f, smb: a.smb * f
            )
        }
    }

    // MARK: Glucose

    private static func readGlucose(
        _ days: inout [RptDay], _ db: NSManagedObjectContext, _ start: Date, _ end: Date, _ slot: (Date) -> Int?
    ) {
        var taken = Set<Int>()
        func add(_ when: Date, _ value: Double) {
            guard value >= 20, let i = slot(when) else { return }
            // The same reading can be stored twice, so one value per 2.5 minutes is kept.
            guard taken.insert(Int(when.timeIntervalSince1970 / 150)).inserted else { return }
            days[i].glucose.append(RptGlucose(date: when, mgdl: value))
        }
        for r in RptDatabase.rows(db, "Readings", ["date", "glucose"], dateKey: "date", from: start, to: end) {
            if let when = r["date"] as? Date { add(when, RptDatabase.number(r, "glucose")) }
        }
        let known = Set(days.filter { $0.glucose.count > 12 }.map { $0.date })
        for r in RptArchive.records(kind: "glucose", from: start, to: end) {
            guard let when = RptArchive.date(r["dateString"]), let i = slot(when), !known.contains(days[i].date) else { continue }
            add(when, RptArchive.number(r["glucose"]) ?? RptArchive.number(r["sgv"]) ?? 0)
        }
        for i in days.indices { days[i].glucose.sort { $0.date < $1.date } }
    }

    // MARK: Meals

    private static func readMeals(
        _ days: inout [RptDay], _ db: NSManagedObjectContext, _ start: Date, _ end: Date, _ slot: (Date) -> Int?
    ) {
        let request = NSFetchRequest<NSManagedObject>(entityName: "Meals")
        request.predicate = NSPredicate(
            format: "savedToFile == YES AND actualDate >= %@ AND actualDate < %@", start as NSDate, end as NSDate
        )
        request.sortDescriptors = [NSSortDescriptor(key: "actualDate", ascending: true)]
        request.relationshipKeyPathsForPrefetching = ["micronutrient"]
        let items = (try? db.fetch(request)) ?? []
        for m in items {
            guard let when = m.value(forKey: "actualDate") as? Date, let i = slot(when) else { continue }
            func value(_ key: String) -> Double { (m.value(forKey: key) as? NSNumber)?.doubleValue ?? 0 }
            var micros: [MicroNutrient: Double] = [:]
            if let set = m.value(forKey: "micronutrient") as? NSSet {
                for case let item as NSManagedObject in set {
                    guard let type = item.value(forKey: "type") as? String,
                          let nutrient = MicroNutrient(rawValue: type),
                          let amount = item.value(forKey: "amount") as? NSNumber, amount.doubleValue > 0
                    else { continue }
                    micros[nutrient, default: 0] += amount.doubleValue
                }
            }
            let meal = RptMeal(
                id: m.objectID.uriRepresentation().absoluteString,
                date: when,
                created: (m.value(forKey: "createdAt") as? Date) ?? when,
                carbs: value("carbs"),
                fat: value("fat"),
                protein: value("protein"),
                fiber: value("fiber"),
                note: ((m.value(forKey: "note") as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                micros: micros
            )
            guard meal.kcal > 0 || !micros.isEmpty else { continue }
            days[i].meals.append(meal)
        }
        guard items.isEmpty else { return }
        for r in RptArchive.records(kind: "carbs", from: start, to: end) where (r["isFPU"] as? Bool) != true {
            guard let created = RptArchive.date(r["created_at"]) else { continue }
            let when = RptArchive.date(r["actualDate"]) ?? created
            guard let i = slot(when) else { continue }
            let meal = RptMeal(
                id: (r["_id"] as? String) ?? UUID().uuidString,
                date: when,
                created: created,
                carbs: RptArchive.number(r["carbs"]) ?? 0,
                fat: RptArchive.number(r["fat"]) ?? 0,
                protein: RptArchive.number(r["protein"]) ?? 0,
                fiber: RptArchive.number(r["fiber"]) ?? 0,
                note: (r["note"] as? String) ?? "",
                micros: [:]
            )
            if meal.kcal > 0 { days[i].meals.append(meal) }
        }
    }

    /// The same calculation that iAPS uses for its small FPU dots.
    static func fpuDots(_ m: RptMeal, _ c: RptContext) -> [RptDot] {
        let equivalents = m.fpu * 10 * c.fpuFactor
        guard c.fpuActive, equivalents > 0 else { return [] }
        let units = equivalents / 10
        let hours = units < 2 ? 3 : units < 3 ? 4 : units < 4 ? 5 : c.fpuCapHours
        var each = equivalents / Double(hours) / (60 / Double(c.fpuInterval))
        each = (each * 10).rounded() / 10
        guard each > 0.6 else { return [] }
        each = max(each, 1)
        var left = equivalents / each
        var when = m.date.addingTimeInterval(Double(c.fpuDelay) * 60)
        var out: [RptDot] = []
        while left > 0, out.count < 200 {
            out.append(RptDot(date: when, grams: each))
            when = when.addingTimeInterval(Double(c.fpuInterval) * 60)
            left -= 1
        }
        return out
    }

    // MARK: Algorithm log

    private static func readAlgo(
        _ days: inout [RptDay], _ db: NSManagedObjectContext, _ start: Date, _ end: Date, _ slot: (Date) -> Int?
    ) {
        let keys = ["date", "glucose", "isf", "cr", "ratio", "target", "iob", "cob", "rate", "smb", "mmol"]
        func mg(_ v: Double) -> Double { v < 20 ? v * RptFmt.mgPerMmol : v }
        for r in RptDatabase.rows(db, "Reasons", keys, dateKey: "date", from: start, to: end) {
            guard let when = r["date"] as? Date, let i = slot(when) else { continue }
            let isMmol = (r["mmol"] as? NSNumber)?.boolValue ?? false
            let isf = RptDatabase.number(r, "isf")
            let ratio = RptDatabase.number(r, "ratio")
            days[i].algo.append(RptAlgo(
                date: when,
                glucose: RptDatabase.number(r, "glucose"),
                isf: isMmol && isf < 20 ? isf * RptFmt.mgPerMmol : isf,
                cr: RptDatabase.number(r, "cr"),
                ratio: ratio > 0 ? ratio : 1,
                target: mg(RptDatabase.number(r, "target")),
                iob: RptDatabase.number(r, "iob"),
                cob: RptDatabase.number(r, "cob"),
                rate: RptDatabase.number(r, "rate"),
                smb: RptDatabase.number(r, "smb")
            ))
        }
    }

    // MARK: Overrides

    private static func readOverrides(_ days: inout [RptDay], _ db: NSManagedObjectContext, _ start: Date, _ end: Date) {
        var names: [String: String] = [:]
        let presets = NSFetchRequest<NSFetchRequestResult>(entityName: "OverridePresets")
        presets.resultType = .dictionaryResultType
        presets.propertiesToFetch = ["id", "name"]
        let presetRows = ((try? db.fetch(presets)) as? [[String: Any]]) ?? []
        for p in presetRows {
            if let id = p["id"] as? String, let name = p["name"] as? String { names[id] = name }
        }
        let keys = ["date", "enabled", "indefinite", "duration", "percentage", "target", "id"]
        // Three weeks earlier, so an override that is still running at the start is found too.
        let rows = RptDatabase.rows(
            db, "Override", keys, dateKey: "date", from: start.addingTimeInterval(-21 * 86400), to: end
        )
        let now = Date()
        for (n, r) in rows.enumerated() {
            guard (r["enabled"] as? NSNumber)?.boolValue == true, let from = r["date"] as? Date else { continue }
            var until = n + 1 < rows.count ? ((rows[n + 1]["date"] as? Date) ?? now) : now
            let minutes = RptDatabase.number(r, "duration")
            if (r["indefinite"] as? NSNumber)?.boolValue != true, minutes > 0 {
                until = min(until, from.addingTimeInterval(minutes * 60))
            }
            guard until.timeIntervalSince(from) >= 60 else { continue }
            let target = RptDatabase.number(r, "target")
            let item = RptOverride(
                start: from,
                end: until,
                name: names[(r["id"] as? String) ?? ""] ?? "",
                percent: RptDatabase.number(r, "percentage"),
                target: target > 6 ? (target < 20 ? target * RptFmt.mgPerMmol : target) : nil
            )
            for i in days.indices where item.start < days[i].end && item.end > days[i].date {
                days[i].overrides.append(item)
            }
        }
    }

    // MARK: Temporary targets (archive)

    private static func readTargets(_ days: inout [RptDay], _ start: Date, _ end: Date) {
        var list: [(date: Date, minutes: Double, target: Double)] = []
        for r in RptArchive.records(kind: "targets", from: start, to: end) {
            guard let when = RptArchive.date(r["created_at"]) else { continue }
            let bottom = RptArchive.number(r["targetBottom"]) ?? 0
            let top = RptArchive.number(r["targetTop"]) ?? bottom
            list.append((date: when, minutes: RptArchive.number(r["duration"]) ?? 0, target: (bottom + top) / 2))
        }
        list.sort { $0.date < $1.date }
        for (n, item) in list.enumerated() where item.minutes > 0 && item.target > 0 {
            var until = min(item.date.addingTimeInterval(item.minutes * 60), Date())
            if n + 1 < list.count { until = min(until, list[n + 1].date) }
            guard until.timeIntervalSince(item.date) >= 60 else { continue }
            let entry = RptTempTarget(
                start: item.date, end: until, target: item.target < 20 ? item.target * RptFmt.mgPerMmol : item.target
            )
            for i in days.indices where entry.start < days[i].end && entry.end > days[i].date {
                days[i].targets.append(entry)
            }
        }
    }

    // MARK: Loop errors

    private static let connectionWords = [
        "connect", "communicat", "bluetooth", "unreachable", "timeout", "timed out", "sync error",
        "verbind", "kommunikation", "връзка", "свърз"
    ]
    private static let occlusionWords = ["occlu", "okklu", "verstopf", "verschluss", "запуш", "оклуз", "непроход"]
    private static let batteryWords = ["batter", "батер"]

    private static func contains(_ text: String, _ words: [String]) -> Bool {
        let t = text.lowercased()
        return words.contains { t.contains($0) }
    }

    private static func readLoopErrors(
        _ days: inout [RptDay], _ db: NSManagedObjectContext, _ start: Date, _ end: Date, _ slot: (Date) -> Int?
    ) {
        let rows = RptDatabase.rows(db, "LoopStatRecord", ["start", "end", "error"], dateKey: "start", from: start, to: end)
        var open: Date?
        var last: Date?
        func close(_ until: Date) {
            if let from = open, let i = slot(from) {
                days[i].events.append(RptEvent(date: from, kind: .connection, duration: until.timeIntervalSince(from)))
            }
            open = nil
        }
        for r in rows {
            guard let when = r["start"] as? Date else { continue }
            let error = (r["error"] as? String) ?? ""
            // A long pause without any loop is a gap in the records, not one long lost connection.
            if let l = last, open != nil, when.timeIntervalSince(l) > 1800 { close(l) }
            if !error.isEmpty, contains(error, connectionWords) {
                if open == nil { open = when }
            } else {
                close(when)
            }
            last = when
        }
        if let l = last { close(l) }
    }

    // MARK: Closed loop

    /// iAPS writes one record per loop. More than 12 minutes without a successful one is a pause.
    /// Five minutes of it still belong to the last successful loop.
    private static func readLoops(_ days: inout [RptDay], _ db: NSManagedObjectContext, _ start: Date, _ end: Date) {
        let rows = RptDatabase.rows(
            db, "LoopStatRecord", ["start", "loopStatus", "error"], dateKey: "start",
            from: start.addingTimeInterval(-3600), to: end
        )
        guard let first = rows.first?["start"] as? Date else { return }
        let stamps = days.flatMap { $0.glucose.map { $0.date } }
        let now = min(Date(), end)
        var pauses: [RptPause] = []
        var last = first
        var errors: [String] = []

        func reason(_ from: Date, _ to: Date) -> RptPauseReason {
            let stops = errors.filter { contains($0, ["suspend", "unterbroch", "angehalten", "спрян"]) }.count
            let lost = errors.filter { contains($0, connectionWords) }.count
            if stops + lost > 0 { return stops >= lost ? .suspended : .connection }
            let slots = Set(stamps.filter { $0 >= from && $0 < to }.map { Int($0.timeIntervalSince1970 / 300) })
            return Double(slots.count) < to.timeIntervalSince(from) / 300 * 0.5 ? .sensor : .other
        }
        func close(_ until: Date) {
            if until.timeIntervalSince(last) > 720 {
                let from = last.addingTimeInterval(300)
                pauses.append(RptPause(start: from, end: until, reason: reason(from, until)))
            }
            last = until
            errors = []
        }

        var recorded = Set<Date>()
        for r in rows {
            guard let when = r["start"] as? Date else { continue }
            recorded.insert(Calendar.current.startOfDay(for: when))
            if ((r["loopStatus"] as? String) ?? "").contains("Success") { close(when) } else {
                errors.append((r["error"] as? String) ?? (r["loopStatus"] as? String) ?? "")
            }
        }
        close(now)

        for i in days.indices {
            let a = max(days[i].date, first)
            let b = min(days[i].end, now)
            guard b > a else { continue }
            let own = pauses.filter { $0.start < b && $0.end > a }
            // Several days without any record are unknown, not a broken loop.
            let unknown = !recorded.contains(days[i].date) && own.contains { $0.end.timeIntervalSince($0.start) > 3 * 86400 }
            guard !unknown else { continue }
            days[i].loopSeconds = b.timeIntervalSince(a)
            days[i].pauses = own.map { RptPause(start: max($0.start, a), end: min($0.end, b), reason: $0.reason) }
        }
    }

    // MARK: Pump (archive)

    /// Returns the first day that the archive covers completely.
    private static func readPump(
        _ days: inout [RptDay], _ start: Date, _ end: Date, _ slot: (Date) -> Int?, _ c: RptContext
    ) -> Date? {
        var order: [String] = []
        var records: [String: [String: Any]] = [:]
        var planned: [String: Double] = [:]
        for r in RptArchive.records(kind: "pump", from: start.addingTimeInterval(-86400), to: end) {
            guard let id = r["id"] as? String else { continue }
            if records[id] == nil { order.append(id) }
            records[id] = r // a corrected amount comes later and wins
            // The pump first reports the whole dose and at the end what was really given.
            if let amount = RptArchive.number(r["amount"]) { planned[id] = max(planned[id] ?? 0, amount) }
        }
        var firstDate: Date?
        var rates: [Date: Double] = [:]
        var durations: [Date: Double] = [:]
        var pauses: [(date: Date, on: Bool)] = []
        var alarms: [RptEvent] = []

        for id in order {
            guard let r = records[id], let when = RptArchive.date(r["timestamp"]), let type = r["_type"] as? String
            else { continue }
            firstDate = min(firstDate ?? when, when)
            switch type {
            case "TempBasal":
                rates[when] = RptArchive.number(r["rate"]) ?? 0
            case "TempBasalDuration":
                durations[when] = RptArchive.number(r["duration (min)"]) ?? 0
            case "PumpSuspend":
                pauses.append((date: when, on: true))
            case "PumpResume":
                pauses.append((date: when, on: false))
            case "Bolus", "Correction Bolus", "External Insulin", "Meal Bolus", "SMB", "Snack Bolus":
                let units = RptArchive.number(r["amount"]) ?? 0
                guard let i = slot(when) else { continue }
                if let whole = planned[id], whole - units > 0.09 {
                    days[i].stopped.append(RptStopped(date: when, planned: whole, given: units))
                }
                guard units > 0 else { continue }
                // A bolus from the menu of the pump is marked external too, but only that one has a duration.
                let external = type == "External Insulin" || ((r["isExternal"] as? Bool) == true && RptArchive.number(r["duration"]) == nil)
                let smb = type == "SMB" || (r["isSMB"] as? Bool) == true
                days[i].insulin.append(RptInsulin(date: when, units: units, kind: external ? .external : smb ? .smb : .bolus))
            case "Insulin Change", "Rewind":
                alarms.append(RptEvent(date: when, kind: .reservoir))
            case "Prime", "Site Change":
                alarms.append(RptEvent(date: when, kind: .site))
            case "Pump Battery Change", "PumpBattery":
                alarms.append(RptEvent(date: when, kind: .battery))
            case "PumpAlarm":
                let note = ((r["note"] as? String) ?? "").replacingOccurrences(of: "Alarm: ", with: "")
                let kind: RptEventKind = contains(note, occlusionWords) ? .occlusion
                    : contains(note, batteryWords) ? .battery
                    : contains(note, connectionWords) ? .connection : .alarm
                alarms.append(RptEvent(date: when, kind: kind, note: note))
            default:
                break
            }
        }

        // A cannula which only the user has entered. It is counted once when the pump has reported it too.
        let sites = alarms.filter { $0.kind == .site }.map { $0.date }
        for entered in RptCannula.enteredOnly(besides: sites) where entered >= start && entered < end {
            alarms.append(RptEvent(date: entered, kind: .site))
        }

        // The pump reports one alarm twice: at once and again with its history.
        alarms.sort { $0.date < $1.date }
        var previous: [RptEventKind: Date] = [:]
        for a in alarms {
            if let p = previous[a.kind], a.date.timeIntervalSince(p) < 600 { continue }
            previous[a.kind] = a.date
            if let i = slot(a.date) { days[i].events.append(a) }
        }

        pauses.sort { $0.date < $1.date }
        var stops: [Temp] = []
        var stopped: Date?
        for p in pauses {
            if p.on {
                if stopped == nil { stopped = p.date }
            } else if let from = stopped {
                stops.append(Temp(start: from, end: p.date, rate: 0))
                stopped = nil
            }
        }
        if let from = stopped { stops.append(Temp(start: from, end: Date(), rate: 0)) }
        for s in stops {
            if let i = slot(s.start) {
                days[i].events.append(RptEvent(date: s.start, kind: .suspend, duration: s.end.timeIntervalSince(s.start)))
            }
        }

        guard let archiveStart = firstDate else { return nil }
        let starts = rates.keys.sorted()
        var temps: [Temp] = []
        for (n, from) in starts.enumerated() {
            let planned = from.addingTimeInterval((durations[from] ?? 30) * 60)
            let until = n + 1 < starts.count ? min(planned, starts[n + 1]) : planned
            temps.append(Temp(start: from, end: until, rate: rates[from] ?? 0))
        }

        let cal = Calendar.current
        var firstFull: Date?
        let now = Date()
        var t = 0
        var s = 0
        for i in days.indices {
            let day = days[i].date
            guard day >= archiveStart || (cal.isDate(day, inSameDayAs: archiveStart) && archiveStart.timeIntervalSince(day) < 1800)
            else { continue }
            if firstFull == nil { firstFull = day }
            let hasRecords = temps.contains { $0.start < days[i].end && $0.end > day } || !days[i].insulin.isEmpty
            guard hasRecords, !c.basal.isEmpty else { continue }
            var list: [Double] = []
            var total = 0.0
            for step in 0 ..< 288 {
                let when = day.addingTimeInterval(Double(step) * 300 + 150)
                if when > now || when >= days[i].end { break }
                while t < temps.count, temps[t].end <= when { t += 1 }
                while s < stops.count, stops[s].end <= when { s += 1 }
                var rate = c.scheduledRate(minute: step * 5)
                if t < temps.count, temps[t].start <= when { rate = temps[t].rate }
                if s < stops.count, stops[s].start <= when { rate = 0 }
                list.append(rate)
                total += rate / 12
            }
            days[i].basalRates = list
            days[i].basalTotal = total
            days[i].bolusTotal = days[i].insulin.filter { $0.kind != .smb }.reduce(0) { $0 + $1.units }
            days[i].smbTotal = days[i].insulin.filter { $0.kind == .smb }.reduce(0) { $0 + $1.units }
        }
        return firstFull ?? days.last?.end
    }

    // MARK: Insulin before the archive existed

    /// iAPS saves its own 24 hour sums with every loop. The last one of a day stands for that day.
    private static func readOldInsulin(
        _ days: inout [RptDay], _ db: NSManagedObjectContext, _ start: Date, _ end: Date,
        before limit: Date?, _ slot: (Date) -> Int?
    ) {
        let until = limit ?? end
        guard until > start else { return }
        var last: [Int: (date: Date, bolus: Double, basal: Double)] = [:]
        for r in RptDatabase.rows(
            db, "InsulinDistribution", ["date", "bolus", "tempBasal"], dateKey: "date", from: start, to: until
        ) {
            guard let when = r["date"] as? Date, let i = slot(when) else { continue }
            last[i] = (date: when, bolus: RptDatabase.number(r, "bolus"), basal: RptDatabase.number(r, "tempBasal"))
        }
        for (i, v) in last where days[i].basalTotal == nil {
            // Only a value from the last two hours of the day covers that day.
            guard days[i].end.timeIntervalSince(v.date) < 7200, v.bolus + v.basal > 0 else { continue }
            let smb = min(v.bolus, days[i].algo.reduce(0) { $0 + $1.smb })
            days[i].basalTotal = v.basal
            days[i].smbTotal = smb
            days[i].bolusTotal = v.bolus - smb
        }
    }

    // MARK: Finish a day

    private static func finish(_ days: inout [RptDay], _ i: Int) {
        var d = days[i]
        d.stat = RptStat.make(d.glucose.map { $0.mgdl })
        d.events.sort { $0.date < $1.date }
        d.insulin.sort { $0.date < $1.date }
        d.stopped.sort { $0.date < $1.date }
        d.dots.sort { $0.date < $1.date }
        d.meals.sort { $0.date < $1.date }

        // The largest entry in each time window is the main meal, the rest is "other".
        let cal = Calendar.current
        func hour(_ m: RptMeal) -> Double {
            let p = cal.dateComponents([.hour, .minute], from: m.date)
            return Double(p.hour ?? 0) + Double(p.minute ?? 0) / 60
        }
        let windows: [(RptMealKind, Double, Double)] = [(.breakfast, 4, 11), (.lunch, 11, 16), (.dinner, 16, 23)]
        for (kind, lo, hi) in windows {
            let candidates = d.meals.indices.filter { hour(d.meals[$0]) >= lo && hour(d.meals[$0]) < hi }
            if let main = candidates.max(by: { d.meals[$0].kcal < d.meals[$1].kcal }) { d.meals[main].kind = kind }
        }

        // Glucose and insulin may run past midnight, so the next day is added.
        var glucose = d.glucose
        var insulin = d.insulin
        if i + 1 < days.count {
            glucose += days[i + 1].glucose.prefix(80)
            insulin += days[i + 1].insulin.filter { $0.date < d.end.addingTimeInterval(4 * 3600) }
        }
        func near(_ when: Date) -> Double? {
            glucose.min { abs($0.date.timeIntervalSince(when)) < abs($1.date.timeIntervalSince(when)) }
                .flatMap { abs($0.date.timeIntervalSince(when)) <= 1200 ? $0.mgdl : nil }
        }
        var used = Set<Int>()
        for j in d.meals.indices {
            let when = d.meals[j].date
            let until = when.addingTimeInterval(3 * 3600)
            d.meals[j].before = near(when)
            d.meals[j].after3h = near(until)
            d.meals[j].peak = glucose.filter { $0.date >= when && $0.date <= until }.map { $0.mgdl }.max()
            for (k, dose) in insulin.enumerated() {
                if dose.kind == .smb {
                    if dose.date >= when, dose.date < until { d.meals[j].smb3h += dose.units }
                } else if !used.contains(k), dose.date >= when.addingTimeInterval(-2700), dose.date < when.addingTimeInterval(3600) {
                    used.insert(k)
                    d.meals[j].bolus += dose.units
                }
            }
        }
        days[i] = d
    }
}

// MARK: - Settings (reads what iAPS already holds)

struct RptSettingsSection {
    let title: String
    let lines: [(String, String)]
}

enum RptSettingsCollector {
    private static func value(_ d: Decimal) -> Double { NSDecimalNumber(decimal: d).doubleValue }

    private static func start(_ s: String) -> String { String(s.prefix(5)) }

    /// Basal, ISF, carb ratio and target come first, in this order.
    /// `f` is 1 for the values exactly as they stand in iAPS and 2 for real units with U200.
    static func collect(resolver: Resolver, lang l: RptLang, mmol: Bool, factor f: Double = 1) -> [RptSettingsSection] {
        var out: [RptSettingsSection] = []
        let storage = resolver.resolve(FileStorage.self)
        let manager = resolver.resolve(SettingsManager.self)
        let unit = RptFmt.unit(mmol)
        let perUnit = l.t("на 1 U", "pro 1 U", "per 1 U")

        if let basal = storage?.retrieve(OpenAPS.Settings.basalProfile, as: [BasalProfileEntry].self), !basal.isEmpty {
            var lines: [(String, String)] = []
            var total = 0.0
            for (i, e) in basal.enumerated() {
                let next = i + 1 < basal.count ? basal[i + 1].minutes : 1440
                total += value(e.rate) * f * Double(next - e.minutes) / 60
                lines.append((start(e.start), RptFmt.num(value(e.rate) * f, 2, l) + " U/h"))
            }
            lines.append((l.t("Общо на ден", "Gesamt pro Tag", "Total per day"), RptFmt.num(total, 1, l) + " U"))
            out.append(RptSettingsSection(title: l.t("Базален профил", "Basalprofil", "Basal profile"), lines: lines))
        }

        if let isf = storage?.retrieve(OpenAPS.Settings.insulinSensitivities, as: InsulinSensitivities.self) {
            let factor = isf.units == .mmolL ? RptFmt.mgPerMmol : 1
            let lines = isf.sensitivities.map { e in
                (start(e.start), RptFmt.glucose(value(e.sensitivity) * factor / f, mmol: mmol, l) + " " + unit + " " + perUnit)
            }
            out.append(RptSettingsSection(
                title: l.t("Чувствителност (ISF)", "Empfindlichkeit (ISF)", "Sensitivity (ISF)"), lines: lines
            ))
        }

        if let cr = storage?.retrieve(OpenAPS.Settings.carbRatios, as: CarbRatios.self) {
            let lines = cr.schedule.map { e in
                (start(e.start), RptFmt.num(value(e.ratio) / f, 1, l) + " g " + perUnit)
            }
            out.append(RptSettingsSection(
                title: l.t("Въглехидратно съотношение (CR)", "KH-Faktor (CR)", "Carb ratio (CR)"), lines: lines
            ))
        }

        if let targets = storage?.retrieve(OpenAPS.Settings.bgTargets, as: BGTargets.self) {
            let factor = targets.units == .mmolL ? RptFmt.mgPerMmol : 1
            let lines = targets.targets.map { e -> (String, String) in
                let low = RptFmt.glucose(value(e.low) * factor, mmol: mmol, l)
                let high = RptFmt.glucose(value(e.high) * factor, mmol: mmol, l)
                return (start(e.start), (low == high ? low : low + " - " + high) + " " + unit)
            }
            out.append(RptSettingsSection(title: l.t("Целева глюкоза", "Zielglukose", "Target glucose"), lines: lines))
        }

        if let pump = manager?.pumpSettings {
            out.append(RptSettingsSection(
                title: l.t("Настройки на помпата", "Pumpeneinstellungen", "Pump settings"),
                lines: [
                    (l.t("Максимален болус", "Maximaler Bolus", "Max bolus"), "\(pump.maxBolus * Decimal(f)) U"),
                    (l.t("Максимален базал", "Maximale Basalrate", "Max basal"), "\(pump.maxBasal * Decimal(f)) U/h"),
                    (l.t("Действие на инсулина", "Insulinwirkdauer", "Insulin action"), "\(pump.insulinActionCurve) h"),
                    (
                        l.t("Концентрация в iAPS", "Konzentration in iAPS", "Concentration in iAPS"),
                        "U" + RptFmt.num(CoreDataStorage().insulinConcentration().concentration * 100, 0, l)
                    )
                ]
            ))
        }

        if let preferences = manager?.preferences {
            out.append(RptSettingsSection(
                title: l.t("Настройки на алгоритъма", "Algorithmus-Einstellungen", "Algorithm settings"),
                lines: properties(of: preferences)
            ))
        }

        let own = RptPresets(l: l, mmol: mmol, factor: f)
        let targets = resolver.resolve(TempTargetsStorage.self)?.presets() ?? []
        for section in [own.overrides(), own.targets(targets), own.meals()] where !section.lines.isEmpty { out.append(section) }

        // Passwords, tokens and keys are not in these settings, they are in the keychain of the iPhone.
        if let app = manager?.settings {
            out.append(RptSettingsSection(
                title: l.t("Настройки на приложението", "App-Einstellungen", "App settings"),
                lines: properties(of: app)
            ))
        }
        return out
    }

    private static func properties(of value: Any) -> [(String, String)] {
        var out: [(String, String)] = []
        for child in Mirror(reflecting: value).children {
            guard let label = child.label else { continue }
            var inner: Any = child.value
            let mirror = Mirror(reflecting: inner)
            if mirror.displayStyle == .optional {
                guard let first = mirror.children.first else { continue }
                inner = first.value
            }
            if let night = inner as? NightTimeConfiguration {
                let hours = String(format: "%02d:%02d - %02d:%02d", night.startHour, night.startMinute, night.endHour, night.endMinute)
                inner = night.enabled ? hours : "false"
            }
            // Not entered
            if let date = inner as? Date {
                guard date > Date(timeIntervalSince1970: -3_000_000_000) else { continue }
                inner = RptFmt.birth(date)
            }
            out.append((label, String("\(inner)".prefix(48))))
        }
        return out.sorted { $0.0 < $1.0 }
    }
}

/// The profiles, the targets and the foods that the user has saved. Only read.
struct RptPresets {
    let l: RptLang
    let mmol: Bool
    /// As in the collector: 2 for real units with U200
    let factor: Double

    private func objects(_ entity: String, sortedBy key: String) -> [NSManagedObject] {
        let context = CoreDataStack.shared.persistentContainer.viewContext
        let request = NSFetchRequest<NSManagedObject>(entityName: entity)
        request.sortDescriptors = [NSSortDescriptor(key: key, ascending: true)]
        return (try? context.fetch(request)) ?? []
    }

    private func number(_ o: NSManagedObject, _ key: String) -> Double { (o.value(forKey: key) as? NSNumber)?.doubleValue ?? 0 }
    private func flag(_ o: NSManagedObject, _ key: String) -> Bool { (o.value(forKey: key) as? NSNumber)?.boolValue ?? false }
    private func text(_ o: NSManagedObject, _ key: String) -> String { o.value(forKey: key) as? String ?? "" }
    private func glucose(_ mg: Double) -> String { RptFmt.glucose(mg, mmol: mmol, l) + " " + RptFmt.unit(mmol) }
    private func minutes(_ v: Double) -> String { RptFmt.num(v, 0, l) + " min" }

    // MARK: Override

    func overrides() -> RptSettingsSection {
        let all = objects("OverridePresets", sortedBy: "name").filter {
            let name = text($0, "name")
            return !name.isEmpty && name != "Empty"
        }
        var lines: [(String, String)] = []
        for o in all {
            let title = [text(o, "emoji"), text(o, "name")].filter { !$0.isEmpty }.joined(separator: " ")
            lines.append((title, RptFmt.num(number(o, "percentage"), 0, l) + " %"))
            for option in options(o, all) { lines.append(("   " + option.0, option.1)) }
        }
        return RptSettingsSection(title: l.t("Override профили", "Override-Profile", "Override profiles"), lines: lines)
    }

    private func options(_ o: NSManagedObject, _ all: [NSManagedObject]) -> [(String, String)] {
        var out: [(String, String)] = []
        // iAPS saves 6 or less when the profile leaves the target alone
        let target = number(o, "target")
        out.append((
            l.t("Цел", "Ziel", "Target"),
            target > 6 ? glucose(target) : l.t("остава същата", "bleibt gleich", "stays the same")
        ))
        let isEndless = flag(o, "indefinite") || number(o, "duration") == 0
        out.append((
            l.t("Срок", "Dauer", "Duration"),
            isEndless ? l.t("без край", "ohne Ende", "no end") : minutes(number(o, "duration"))
        ))
        let both = flag(o, "isfAndCr")
        let parts = [("ISF", both || flag(o, "isf")), ("CR", both || flag(o, "cr")), ("Basal", both || flag(o, "basal"))]
        let changed = parts.filter { $0.1 }.map { $0.0 }.joined(separator: ", ")
        out.append((l.t("Сменя", "Ändert", "Changes"), changed.isEmpty ? "-" : changed))
        out += smb(o)
        if flag(o, "overrideMaxIOB") { out.append(("Max IOB", RptFmt.num(number(o, "maxIOB") * factor, 1, l) + " U")) }
        out += ends(o, all)
        if flag(o, "overrideAutoISF") { out += autoISF(text(o, "id")) }
        return out
    }

    private func smb(_ o: NSManagedObject) -> [(String, String)] {
        var out: [(String, String)] = []
        if flag(o, "smbIsOff") {
            let hours = RptFmt.num(number(o, "start"), 0, l) + " - " + RptFmt.num(number(o, "end"), 0, l) + " h"
            out.append(("SMB", l.t("изключени", "aus", "off") + (flag(o, "smbIsAlwaysOff") ? ", " + hours : "")))
        }
        if flag(o, "advancedSettings") {
            out.append((l.t("SMB минути", "SMB-Minuten", "SMB minutes"), minutes(number(o, "smbMinutes"))))
            out.append((l.t("UAM SMB минути", "UAM-SMB-Minuten", "UAM SMB minutes"), minutes(number(o, "uamMinutes"))))
        }
        return out
    }

    private func ends(_ o: NSManagedObject, _ all: [NSManagedObject]) -> [(String, String)] {
        var out: [(String, String)] = []
        let title = l.t("Спира сам", "Endet von selbst", "Ends by itself")
        if flag(o, "endWIthNewCarbs") { out.append((title, l.t("при хранене", "bei einer Mahlzeit", "with a meal"))) }
        if flag(o, "glucoseOverrideThresholdActive") {
            out.append((title, l.t("над ", "über ", "above ") + glucose(number(o, "glucoseOverrideThreshold"))))
        }
        if flag(o, "glucoseOverrideThresholdActiveDown") {
            out.append((title, l.t("под ", "unter ", "below ") + glucose(number(o, "glucoseOverrideThresholdDown"))))
        }
        let next = text(o, "succeeding")
        if !next.isEmpty, let following = all.first(where: { text($0, "id") == next }) {
            out.append((l.t("След него", "Danach", "Then"), text(following, "name")))
        }
        return out
    }

    private func autoISF(_ id: String) -> [(String, String)] {
        guard let saved = objects("Auto_ISF", sortedBy: "date").last(where: { text($0, "id") == id }) else { return [] }
        return saved.entity.attributesByName.keys.sorted().filter { !["id", "date", "nightTime"].contains($0) }.map { key in
            let isSwitch = saved.entity.attributesByName[key]?.attributeType == .booleanAttributeType
            return (key, isSwitch ? "\(flag(saved, key))" : RptFmt.num(number(saved, key), 2, l))
        }
    }

    // MARK: Temp targets

    func targets(_ list: [TempTarget]) -> RptSettingsSection {
        let lines = list.map { target -> (String, String) in
            let value = NSDecimalNumber(decimal: target.targetBottom ?? target.targetTop ?? 0).doubleValue
            return (target.displayName, glucose(value) + ", " + minutes(NSDecimalNumber(decimal: target.duration).doubleValue))
        }
        return RptSettingsSection(title: l.t("Временни цели", "Temporäre Ziele", "Temp targets"), lines: lines)
    }

    // MARK: Saved foods

    func meals() -> RptSettingsSection {
        let lines = objects("Presets", sortedBy: "dish").compactMap { o -> (String, String)? in
            let name = text(o, "dish")
            guard !name.isEmpty, name != "Empty" else { return nil }
            return (name, nutrients(o))
        }
        return RptSettingsSection(title: l.t("Запазени храни", "Gespeicherte Speisen", "Saved foods"), lines: lines)
    }

    private func nutrients(_ o: NSManagedObject) -> String {
        let names = [
            (l.t("ВХ", "KH", "carbs"), "carbs"), (l.t("мазн.", "Fett", "fat"), "fat"),
            (l.t("белт.", "Eiweiß", "protein"), "protein"), (l.t("фибри", "Ballast", "fiber"), "fiber")
        ]
        let list = names.filter { $0.1 == "carbs" || number(o, $0.1) > 0 }
            .map { $0.0 + " " + RptFmt.num(number(o, $0.1), 1, l) }
            .joined(separator: ", ")
        let size = flag(o, "per100") ? l.t(" на 100", " pro 100", " per 100") : ""
        return list + " g" + size
    }
}
