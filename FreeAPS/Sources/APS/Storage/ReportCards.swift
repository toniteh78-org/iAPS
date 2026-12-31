import SwiftUI
import Swinject
import UIKit

// Report module, cards of the overview. READ ONLY like the rest of the report.

// MARK: - Cards

enum RptCard: String, CaseIterable, Identifiable {
    case range
    case insulin
    case food
    case trend
    case loop
    case sets
    case compare
    case typical
    case timeline
    case real
    case boluses
    case values
    case goals

    var id: String { rawValue }

    func title(_ l: RptLang) -> String {
        switch self {
        case .range: return l.t("Време в диапазон", "Zeit im Zielbereich", "Time in range")
        case .insulin: return l.t("Инсулин", "Insulin", "Insulin")
        case .food: return l.t("Хранене и FPU", "Essen und FPE", "Food and FPU")
        case .trend: return l.t("Делник и уикенд", "Werktag und Wochenende", "Weekday and weekend")
        case .loop: return l.t("Затворен цикъл", "Closed Loop", "Closed loop")
        case .sets: return l.t("Канюла и резервоар", "Katheter und Reservoir", "Cannula and reservoir")
        case .compare: return l.t("Срещу предишния период", "Gegen den Zeitraum davor", "Against the previous period")
        case .typical: return l.t("Типичен ден", "Typischer Tag", "Typical day")
        case .timeline: return l.t("Графика на деня", "Tagesverlauf", "Day chart")
        case .real: return l.t("Зададено и реално", "Eingestellt und tatsächlich", "Set and real")
        case .boluses: return l.t("Болуси на ден", "Boli pro Tag", "Boluses per day")
        case .values: return l.t("Средни стойности", "Mittelwerte", "Average values")
        case .goals: return l.t("Цели и усмивки", "Ziele und Smileys", "Goals and smileys")
        }
    }

    /// The cards of the overview. Only their order can be changed.
    static let start: [RptCard] = [.range, .insulin, .food, .trend, .loop, .sets, .goals, .values]

    /// The saved order, without cards which are not part of the overview and with those which are missing.
    static func ordered(_ saved: [RptCard]) -> [RptCard] {
        var out: [RptCard] = []
        for c in saved + start where start.contains(c) && !out.contains(c) { out.append(c) }
        return out
    }
}

extension RptRange {
    /// The period directly before. For a month these are the same days of the month before.
    var previous: (first: Date, last: Date) {
        let cal = Calendar.current
        func add(_ d: Date, _ n: Int, _ c: Calendar.Component = .day) -> Date { cal.date(byAdding: c, value: n, to: d) ?? d }
        let before = add(first, -1)
        if period == .month {
            let start = add(first, -1, .month)
            return (first: start, last: min(before, add(start, dayCount - 1)))
        }
        return (first: add(first, -dayCount), last: before)
    }
}

// MARK: - Numbers for the cards

struct RptSpan {
    let end: Date
    let days: Double
}

struct RptBolusCount {
    let days: Int
    let manual: Double
    let manualUnits: Double
    let smb: Double
    let smbUnits: Double
    let stopped: [RptStopped]
}

struct RptLoopSum {
    let percent: Int
    let seconds: [RptPauseReason: Double]
}

struct RptCompareRow {
    let title: String
    let before: String
    let now: String
    let change: String
    /// 0 worse, 1 better, 2 neutral
    let score: Int
}

struct RptRealRow {
    let title: String
    let long: String
    let planned: Double
    let real: Double
    let raw: Double
    let text: (Double) -> String

    var percent: Int { planned > 0 ? Int(((real / planned - 1) * 100).rounded()) : 0 }
    var isFar: Bool { abs(percent) >= 10 }
    var signed: String { RptFacts.signed(Double(percent), 0, .en) + "%" }
}

/// Everything the cards need about one period. Cheap to create: it only sorts loaded days.
struct RptFacts {
    let days: [RptDay]
    let previous: [RptDay]
    let context: RptContext
    let sites: [RptSpan]
    let reservoirs: [RptSpan]

    init(all: [RptDay], range: RptRange, context: RptContext) {
        let first = range.first
        let last = range.last
        let before = range.previous
        days = all.filter { $0.date >= first && $0.date <= last }
        previous = all.filter { $0.date >= before.first && $0.date <= before.last }
        self.context = context
        sites = RptFacts.spans(all, .site, limit: 14, from: first, to: last)
        reservoirs = RptFacts.spans(all, .reservoir, limit: 30, from: first, to: last)
    }

    /// Days between two changes. The change that ends the span has to be inside the period.
    private static func spans(_ all: [RptDay], _ kind: RptEventKind, limit: Double, from: Date, to: Date) -> [RptSpan] {
        var out: [RptSpan] = []
        var before: Date?
        let cal = Calendar.current
        for e in all.flatMap({ $0.events }) where e.kind == kind {
            if let b = before {
                let days = e.date.timeIntervalSince(b) / 86400
                // Filled twice within an hour is one change. A very long span means that one was not recorded.
                if days < 1 / 24 { continue }
                let day = cal.startOfDay(for: e.date)
                if days <= limit, day >= from, day <= to { out.append(RptSpan(end: e.date, days: days)) }
            }
            before = e.date
        }
        return out
    }

    static func mean(_ spans: [RptSpan]) -> Double? {
        spans.isEmpty ? nil : spans.reduce(0) { $0 + $1.days } / Double(spans.count)
    }

    static func signed(_ v: Double, _ digits: Int, _ l: RptLang) -> String {
        let s = RptFmt.num(abs(v), digits, l)
        let unit = pow(10, Double(digits))
        if (v * unit).rounded() == 0 { return s }
        return (v > 0 ? "+" : "−") + s
    }

    /// Whole percentages that add up to 100.
    static func wholes(_ parts: [Double]) -> [Int] {
        let sum = parts.reduce(0, +)
        guard sum > 0 else { return parts.map { _ in 0 } }
        let exact = parts.map { $0 / sum * 100 }
        var out = exact.map { Int($0) }
        let order = exact.indices.sorted { exact[$0] - Double(out[$0]) > exact[$1] - Double(out[$1]) }
        for i in order.prefix(max(0, 100 - out.reduce(0, +))) { out[i] += 1 }
        return out
    }

    // MARK: Closed loop

    var loop: RptLoopSum? {
        let total = days.reduce(0) { $0 + $1.loopSeconds }
        guard total > 0 else { return nil }
        var sums: [RptPauseReason: Double] = [:]
        for p in days.flatMap({ $0.pauses }) { sums[p.reason, default: 0] += p.end.timeIntervalSince(p.start) }
        let lost = sums.values.reduce(0, +)
        let percent = Int((max(0, 1 - lost / total) * 100).rounded())
        return RptLoopSum(percent: lost > 60 ? min(99, percent) : percent, seconds: sums)
    }

    // MARK: Boluses

    var boluses: RptBolusCount? {
        let list = days.filter { !$0.basalRates.isEmpty || !$0.insulin.isEmpty }
        guard !list.isEmpty else { return nil }
        let n = Double(list.count)
        let doses = list.flatMap { $0.insulin }
        let manual = doses.filter { $0.kind == .bolus }
        let smb = doses.filter { $0.kind == .smb }
        return RptBolusCount(
            days: list.count,
            manual: Double(manual.count) / n, manualUnits: manual.reduce(0) { $0 + $1.units } / n,
            smb: Double(smb.count) / n, smbUnits: smb.reduce(0) { $0 + $1.units } / n,
            stopped: list.flatMap { $0.stopped }
        )
    }

    // MARK: Against the period before

    func compare(mmol: Bool, _ l: RptLang) -> [RptCompareRow] {
        let a = RptAverage(previous)
        let b = RptAverage(days)
        guard a.stat.samples > 0, b.stat.samples > 0 else { return [] }
        /// The change is calculated from the rounded values, so it always fits to what is printed.
        func row(_ title: String, _ x: Double, _ y: Double, _ digits: Int, _ unit: String, better: Int) -> RptCompareRow {
            let k = pow(10, Double(digits))
            let d = ((y * k).rounded() - (x * k).rounded()) / k
            let score = better == 0 || d == 0 ? 2 : (d > 0) == (better > 0) ? 1 : 0
            return RptCompareRow(
                title: title, before: RptFmt.num(x, digits, l) + unit, now: RptFmt.num(y, digits, l) + unit,
                change: RptFacts.signed(d, digits, l), score: score
            )
        }
        let g = mmol ? RptFmt.mgPerMmol : 1
        let low = l.t("Ниска под", "Niedrig unter", "Low, below") + " " + RptFmt.glucose(70, mmol: mmol, l)
        var out = [
            row(l.t("В диапазон", "Im Bereich", "In range"), a.stat.inRange, b.stat.inRange, 0, "%", better: 1),
            row(l.t("Средна глюкоза", "Mittlere Glukose", "Average glucose"), a.stat.avg / g, b.stat.avg / g, mmol ? 1 : 0, "", better: -1),
            row(low, a.stat.low, b.stat.low, 0, "%", better: -1),
            row(l.t("Вариация CV", "Variation CV", "Variation CV"), a.stat.cv, b.stat.cv, 0, "%", better: -1)
        ]
        if let x = a.total, let y = b.total {
            out.append(row(l.t("Инсулин на ден", "Insulin pro Tag", "Insulin per day"), x, y, 1, " U", better: 0))
        }
        return out
    }

    // MARK: Profile against reality

    func real(mmol: Bool, _ l: RptLang) -> [RptRealRow] {
        let f = context.insulinFactor
        var out: [RptRealRow] = []
        func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }

        // Only complete days, otherwise today would make the basal look too small.
        let full = days.filter { $0.basalRates.isEmpty || $0.basalRates.count >= 276 }.compactMap { $0.basalTotal }
        let rates = context.basal.map { (minute: $0.minute, value: $0.rate) }
        if let raw = RptContext.dayMean(rates).map({ $0 * 24 }), let now = mean(full) {
            let title = l.t("Базал на ден", "Basal pro Tag", "Basal per day")
            out.append(RptRealRow(title: title, long: title, planned: raw * f, real: now, raw: raw) { RptFmt.num($0, 1, l) + " U" })
        }
        let log = days.flatMap { $0.algo }
        if let raw = RptContext.dayMean(context.isf), let now = mean(log.map { $0.isf }.filter { $0 > 0 }) {
            out.append(RptRealRow(
                title: "ISF", long: l.t("ISF, 1 U сваля с", "ISF, 1 U senkt um", "ISF, 1 U lowers by"),
                planned: raw / f, real: now, raw: raw
            ) { RptFmt.glucose($0, mmol: mmol, l) + " " + RptFmt.unit(mmol) })
        }
        if let raw = RptContext.dayMean(context.cr), let now = mean(log.map { $0.cr }.filter { $0 > 0 }) {
            out.append(RptRealRow(
                title: "CR", long: l.t("CR, 1 U за", "CR, 1 U für", "CR, 1 U for"), planned: raw / f, real: now, raw: raw
            ) { RptFmt.num($0, 1, l) + " g" })
        }
        return out
    }
}

// MARK: - Three hour blocks

enum RptBlocks {
    static func isWeekend(_ d: RptDay) -> Bool {
        let w = Calendar.current.component(.weekday, from: d.date)
        return w == 1 || w == 7
    }

    static func values(_ d: RptDay, _ block: Int) -> [Double] {
        d.glucose.filter { min(7, Int(d.fraction($0.date) * 8)) == block }.map { $0.mgdl }
    }

    /// 10, 25, 50, 75 and 90 % for each of the eight blocks, nil without readings
    static func make(_ days: [RptDay]) -> [[Double]?] {
        var bins = [[Double]](repeating: [], count: 8)
        for d in days {
            for g in d.glucose { bins[min(7, Int(d.fraction(g.date) * 8))].append(g.mgdl) }
        }
        return bins.map { all -> [Double]? in
            guard !all.isEmpty else { return nil }
            let v = all.sorted()
            return [0.1, 0.25, 0.5, 0.75, 0.9].map { p in
                let k = Double(v.count - 1) * p
                let i = Int(k)
                return v[i] + (v[min(i + 1, v.count - 1)] - v[i]) * (k - Double(i))
            }
        }
    }
}

struct RptBlockSet {
    let days: [RptDay]
    let color: UIColor
}

extension RptPen {
    /// Boxes for every three hours. Returns the function from mg/dL to y.
    @discardableResult func blocks(
        _ sets: [RptBlockSet], _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ ink: RptInk
    ) -> (Double) -> Double {
        let bottom = 50.0
        let top = 270.0
        let toY: (Double) -> Double = { v in y + h - (min(top, max(bottom, v)) - bottom) / (top - bottom) * h }
        rect(x, toY(180), w, toY(70) - toY(180), ink.band, r: 4)
        let cell = w / 8
        let width = min(cell * 0.32, 22)
        for (n, s) in sets.enumerated() {
            let shift = sets.count == 1 ? 0.5 : (n == 0 ? 0.31 : 0.69)
            for (i, q) in RptBlocks.make(s.days).enumerated() {
                guard let q = q else { continue }
                let at = x + (Double(i) + shift) * cell
                line(at, toY(q[4]), at, toY(q[0]), s.color.withAlphaComponent(0.6), max(1, width * 0.11))
                let a = toY(q[3])
                rect(at - width / 2, a, width, max(3, toY(q[1]) - a), s.color, r: width * 0.3)
                rect(at - width / 2, toY(q[2]) - 1, width, 2, .white)
            }
        }
        return toY
    }

    /// Hours under the blocks.
    func blockHours(_ x: Double, _ y: Double, _ w: Double, _ ink: RptInk, size: Double) {
        for i in 0 ..< 8 {
            text(String(format: "%02d", i * 3), x + w * Double(i) / 8, y, size, .regular, ink.secondary, .center)
        }
    }
}

// MARK: - Parts of a card

private extension RptThemeKind {
    /// Weekend color, readable on every theme.
    var warm: UIColor { UIColor(red: 1, green: 0.58, blue: 0, alpha: 1) }
    var carbs: Color { self == .light ? Color(red: 0.84, green: 0.627, blue: 0) : Color(red: 1, green: 0.84, blue: 0.04) }
    var fat: Color { self == .light ? Color(red: 0.9, green: 0.47, blue: 0) : Color(red: 1, green: 0.62, blue: 0.2) }
    var protein: Color { self == .light ? Color(red: 0.784, green: 0.275, blue: 0.43) : Color(red: 1, green: 0.5, blue: 0.65) }
    var amber: Color { self == .light ? Color(red: 0.784, green: 0.43, blue: 0) : Color(red: 1, green: 0.757, blue: 0.27) }
    var good: Color { self == .light ? Color(red: 0.118, green: 0.557, blue: 0.243) : Color(ink.scoreText[2]) }
}

struct RptCardBox<Content: View>: View {
    let title: String
    let note: String
    let link: Bool
    let t: RptThemeKind
    let content: Content

    init(_ title: String, note: String = "", link: Bool = false, t: RptThemeKind, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.link = link
        self.t = t
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundColor(t.label)
                Spacer(minLength: 8)
                if !note.isEmpty { Text(note).font(.system(size: 13)).foregroundColor(t.secondary) }
                if link {
                    Image(systemName: "chevron.right").font(.system(size: 12.5, weight: .semibold)).foregroundColor(t.secondary)
                }
            }
            content
        }
        .padding(16)
        .rptCard(t)
        .contentShape(Rectangle())
    }
}

struct RptBar: View {
    let parts: [(Double, Color)]
    let t: RptThemeKind
    /// 0 means that the parts fill the whole width.
    var total = 0.0
    var height: CGFloat = 12

    var body: some View {
        let used = parts.filter { $0.0 > 0 }
        let sum = max(total, used.reduce(0) { $0 + $1.0 })
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                if total > 0 { Capsule().fill(Color.gray.opacity(0.18)) }
                HStack(spacing: 2) {
                    ForEach(Array(used.enumerated()), id: \.offset) { _, p in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(p.1)
                            .frame(width: max(3, (geo.size.width - CGFloat(used.count - 1) * 2) * CGFloat(p.0 / max(sum, 0.0001))))
                    }
                }
            }
        }
        .frame(height: height)
        .clipped()
    }
}

struct RptDotRow: View {
    let color: Color
    let title: String
    let value: String
    var extra = ""
    var strong = false
    let t: RptThemeKind

    var body: some View {
        HStack(spacing: 9) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(title).foregroundColor(t.label)
            Spacer(minLength: 8)
            Text(value).fontWeight(strong ? .semibold : .regular).foregroundColor(strong ? t.label : t.secondary)
            if !extra.isEmpty { Text(extra).foregroundColor(t.secondary).frame(width: 44, alignment: .trailing) }
        }
        .font(.system(size: 14.5))
        .monospacedDigit()
    }
}

struct RptBig: View {
    let value: String
    let title: String
    let color: Color
    let t: RptThemeKind

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 24, weight: .bold)).foregroundColor(color)
            Text(title).font(.system(size: 12.5)).foregroundColor(t.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Overview

struct RptOverviewTab: View {
    @ObservedObject var prefs: RptPrefs
    @ObservedObject var model: RptModel
    let range: RptRange

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    var body: some View {
        let f = RptFacts(all: model.days, range: range, context: model.context)
        let a = RptAverage(f.days)
        ForEach(prefs.cards) { c in card(c, f, a) }
    }

    private var daily: String {
        range.period == .day ? l.t("за деня", "am Tag", "of the day") : l.t("средно на ден", "Mittel pro Tag", "average per day")
    }

    @ViewBuilder private func card(_ c: RptCard, _ f: RptFacts, _ a: RptAverage) -> some View {
        switch c {
        case .range: RptRangeCard(a: a, l: l, t: t)
        case .insulin: RptInsulinCard(prefs: prefs, model: model, range: range, days: f.days, a: a, daily: daily)
        case .food: RptFoodCard(a: a, daily: daily, context: f.context, l: l, t: t)
        case .trend:
            NavigationLink { RptTrendView(prefs: prefs, model: model, range: range) } label: {
                RptTrendCard(days: f.days, mmol: prefs.mmol, l: l, t: t)
            }
            .buttonStyle(.plain)
        case .loop: RptLoopCard(sum: f.loop, l: l, t: t)
        case .sets:
            NavigationLink { RptSetView(prefs: prefs, model: model, range: range) } label: {
                RptSetsCard(f: f, chips: false, l: l, t: t)
            }
            .buttonStyle(.plain)
        case .compare: RptCompareCard(rows: f.compare(mmol: prefs.mmol, l), l: l, t: t)
        case .typical: RptTypicalCard(a: a, mmol: prefs.mmol, l: l, t: t)
        case .timeline: RptTimelineCard(prefs: prefs, days: f.days.filter { $0.hasData }).id(range.first)
        case .real:
            NavigationLink { RptRealView(prefs: prefs, model: model, range: range) } label: {
                RptRealCard(rows: f.real(mmol: prefs.mmol, l), l: l, t: t)
            }
            .buttonStyle(.plain)
        case .boluses:
            NavigationLink { RptSetView(prefs: prefs, model: model, range: range) } label: {
                RptBolusCard(sum: f.boluses, l: l, t: t)
            }
            .buttonStyle(.plain)
        case .values: RptValuesCard(a: a, mmol: prefs.mmol, l: l, t: t)
        case .goals: RptGoalsCard(a: a, days: f.days, goals: prefs.goals, l: l, t: t)
        }
    }
}

struct RptEmptyLine: View {
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        Text(RptText.noData(l)).font(.system(size: 14)).foregroundColor(t.secondary)
    }
}

struct RptRangeCard: View {
    let a: RptAverage
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        let z = a.stat.rounded
        let names = RptText.zoneNames(l)
        let ink = t.ink
        let inside = l.t("в диапазон", "im Bereich", "in range")
        HStack(spacing: 18) {
            RptCanvas { pen, _ in
                pen.ring(64, 64, 55, 15, a.stat.zones, ink)
                pen.text("\(z[2])%", 64, 72, 28, .bold, ink.label, .center)
                pen.text(inside, 64, 87, 10.5, .regular, ink.secondary, .center)
            }
            .frame(width: 128, height: 128)
            VStack(spacing: 7) {
                ForEach(0 ..< 5, id: \.self) { i in
                    HStack(spacing: 8) {
                        Circle().fill(Color(ink.zones[i])).frame(width: 9, height: 9)
                        Text(names[i]).foregroundColor(t.label).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        Text("\(z[i])%").fontWeight(.semibold).foregroundColor(t.label)
                    }
                    .font(.system(size: 14.5))
                }
            }
        }
        .padding(14)
        .rptCard(t)
    }
}

struct RptInsulinCard: View {
    @ObservedObject var prefs: RptPrefs
    @ObservedObject var model: RptModel
    let range: RptRange
    let days: [RptDay]
    let a: RptAverage
    let daily: String

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    private var parts: [(String, Double, Color)] {
        var out = [
            (l.t("Базал", "Basal", "Basal"), a.basal ?? 0, Color(t.ink.basal)),
            (RptText.manual(l), a.manual ?? 0, Color(t.ink.bolus)),
            (RptText.automatic(l), a.smb ?? 0, Color(t.ink.smb))
        ]
        if a.external > 0 {
            out.append((l.t("Външен инсулин (писалка)", "Externes Insulin (Pen)", "External insulin (pen)"), a.external, Color(t.warm)))
        }
        return out
    }

    var body: some View {
        RptCardBox(l.t("Инсулин", "Insulin", "Insulin"), note: daily, t: t) {
            if let total = a.total, total > 0 {
                let percent = RptFacts.wholes(parts.map { $0.1 })
                HStack(alignment: .firstTextBaseline) {
                    Text(RptFmt.num(total, 1, l) + " U").font(.system(size: 26, weight: .bold)).foregroundColor(t.label)
                    Spacer()
                    Text(l.t("общо", "gesamt", "total")).font(.system(size: 13)).foregroundColor(t.secondary)
                }
                RptBar(parts: parts.map { ($0.1, $0.2) }, t: t)
                ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                    RptDotRow(
                        color: p.2, title: p.0, value: RptFmt.num(p.1, 1, l) + " U", extra: "\(percent[i])%", strong: true, t: t
                    )
                }
                pumpRow
            } else { RptEmptyLine(l: l, t: t) }
        }
    }

    // MARK: Against the pump

    @ViewBuilder private var pumpRow: some View {
        if range.period == .day {
            if let day = days.first, let row = RptPumpRow(day) {
                let title = day.pump?.isClosed ?? false
                    ? l.t("По помпата", "Laut Pumpe", "By the pump")
                    : l.t("По помпата досега", "Laut Pumpe bisher", "By the pump so far")
                pumpLine(
                    title, value: RptText.pump(row.pump, row.isApproximate, l) + " U",
                    note: RptText.pumpScreen(row, l) + RptText.pumpDifference(row.difference, l), link: false
                )
            }
        } else {
            let compare = RptPumpCompare(days)
            if !compare.rows.isEmpty {
                NavigationLink { RptPumpCompareView(prefs: prefs, model: model, range: range) } label: {
                    pumpLine(
                        RptText.pumpDays(compare, l),
                        value: RptText.pump(compare.averagePump, compare.isApproximate, l) + " U",
                        note: RptText.pumpSameDays(compare, l), link: true
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func pumpLine(_ title: String, value: String, note: String, link: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Rectangle().fill(t.line).frame(height: 0.7).padding(.bottom, 7)
            HStack(spacing: 8) {
                Text(title).foregroundColor(t.label)
                Spacer(minLength: 8)
                Text(value).foregroundColor(t.label).monospacedDigit()
                if link {
                    Image(systemName: "chevron.right").font(.system(size: 12.5, weight: .semibold)).foregroundColor(t.secondary)
                }
            }
            .font(.system(size: 14.5, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Text(note).font(.system(size: 12.5)).foregroundColor(t.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .contentShape(Rectangle())
    }
}

/// The insulin of the report beside the counter of the pump, day by day or by weeks. Display only.
struct RptPumpCompareView: View {
    @ObservedObject var prefs: RptPrefs
    @ObservedObject var model: RptModel
    let range: RptRange
    @State private var openWeeks: Set<Date> = []

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    var body: some View {
        let compare = RptPumpCompare(model.list(range.first, range.last))
        ScrollView {
            VStack(spacing: 12) {
                Text(RptFmt.range(range.first, range.last, l)).font(.system(size: 14.5)).foregroundColor(t.secondary)
                if compare.rows.isEmpty {
                    RptMessage(text: RptText.noData(l), t: t)
                } else {
                    summary(compare)
                    // A month is always shown day by day
                    if range.dayCount > 31 { weekList(compare) } else { dayList(compare) }
                    notes(compare)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .navigationTitle(l.t("Сравнение с помпата", "Vergleich mit der Pumpe", "Against the pump"))
        .navigationBarTitleDisplayMode(.inline)
        .rptScreen(t)
        .task(id: range.first) { await model.ensure(from: range.first) }
    }

    // MARK: Sums

    private func summary(_ c: RptPumpCompare) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                big(RptFacts.signed(c.difference, 1, l) + " U", l.t("обща разлика", "Differenz gesamt", "total difference"))
                big(RptFacts.signed(c.percent, 1, l) + "%", l.t("от инсулина", "vom Insulin", "of the insulin"))
            }
            .padding(.bottom, 12)
            line(l.t("Отчет, общо", "Bericht, gesamt", "Report, total"), RptFmt.num(c.report, 1, l) + " U")
            line(l.t("Помпа, общо", "Pumpe, gesamt", "Pump, total"), RptText.pump(c.pump, c.isApproximate, l) + " U")
            line(
                l.t("Средно разминаване на ден", "Mittlere Abweichung pro Tag", "Average gap per day"),
                RptFmt.num(c.averageDistance, 1, l) + " U"
            )
            if let day = c.farthest, day.difference != 0 {
                line(
                    l.t("Най-голямо, ", "Größte, ", "Largest, ") + date(day.date),
                    RptFacts.signed(day.difference, 1, l) + " U", day.isFar ? t.amber : t.label
                )
            }
            line(
                l.t("Дни с число от помпата", "Tage mit Wert der Pumpe", "Days with a value of the pump"),
                "\(c.rows.count) " + l.t("от", "von", "of") + " \(c.days.count)"
            )
        }
        .padding(.horizontal, 16)
        .padding(.top, 15)
        .padding(.bottom, 7)
        .rptCard(t)
    }

    private func big(_ value: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 27, weight: .bold)).foregroundColor(t.label)
            Text(title).font(.system(size: 12.5)).foregroundColor(t.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ title: String, _ value: String, _ color: Color? = nil) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(t.line).frame(height: 0.7)
            HStack(spacing: 8) {
                Text(title).foregroundColor(t.label)
                Spacer(minLength: 8)
                Text(value).fontWeight(.semibold).foregroundColor(color ?? t.label).monospacedDigit()
            }
            .font(.system(size: 14.5))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.vertical, 8)
        }
    }

    // MARK: Lists

    private func dayList(_ c: RptPumpCompare) -> some View {
        VStack(spacing: 0) {
            header(l.t("Ден", "Tag", "Day"))
            ForEach(Array(c.known.reversed())) { dayRow($0) }
        }
        .padding(.vertical, 4)
        .rptCard(t)
    }

    private func weekList(_ c: RptPumpCompare) -> some View {
        VStack(spacing: 0) {
            header(l.t("Седмица", "Woche", "Week"))
            ForEach(c.weeks) { week in
                let isOpen = openWeeks.contains(week.id)
                Button {
                    if isOpen { openWeeks.remove(week.id) } else { openWeeks.insert(week.id) }
                } label: { weekRow(week.compare) }
                    .buttonStyle(.plain)
                if isOpen {
                    ForEach(Array(week.compare.days.reversed())) { dayRow($0).background(Color.gray.opacity(0.07)) }
                }
            }
        }
        .padding(.vertical, 4)
        .rptCard(t)
    }

    private func header(_ title: String) -> some View {
        columns(minHeight: 30, line: false) {
            Text(title)
        } report: {
            Text(l.t("Отчет", "Bericht", "Report"))
        } pump: {
            Text(l.t("Помпа", "Pumpe", "Pump"))
        } difference: {
            Text(l.t("Разлика", "Differenz", "Difference"))
        }
        .font(.system(size: 12.5))
        .foregroundColor(t.secondary)
    }

    @ViewBuilder private func dayRow(_ day: RptDay) -> some View {
        let isClosed = day.pump?.isClosed ?? false
        if isClosed, let row = RptPumpRow(day) {
            columns {
                name(day)
            } report: {
                Text(RptFmt.num(row.report, 1, l)).foregroundColor(t.label)
            } pump: {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(RptText.pump(row.pump, row.isApproximate, l)).foregroundColor(t.label)
                    if RptText.showsScreen(row) {
                        Text(RptFmt.num(row.screen, 1, l) + " " + l.t("на екрана", "am Display", "on screen"))
                            .font(.system(size: 11)).foregroundColor(t.secondary)
                    }
                }
            } difference: {
                Text(RptFacts.signed(row.difference, 1, l)).fontWeight(.bold).foregroundColor(row.isFar ? t.amber : t.label)
            }
        } else {
            VStack(spacing: 0) {
                Rectangle().fill(t.line).frame(height: 0.7)
                HStack(spacing: 8) {
                    name(day)
                    Spacer(minLength: 8)
                    Text(missing(day)).font(.system(size: 13.5)).foregroundColor(t.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
            }
        }
    }

    private func missing(_ day: RptDay) -> String {
        if Calendar.current.isDateInToday(day.date) { return l.t("денят още тече", "Tag läuft noch", "day still running") }
        return l.t("няма данни от помпата", "keine Daten der Pumpe", "no data of the pump")
    }

    @ViewBuilder private func weekRow(_ c: RptPumpCompare) -> some View {
        let first = c.days.first?.date ?? range.first
        let last = c.days.last?.date ?? first
        let title = Text(RptFmt.range(first, last, l, short: true)).font(.system(size: 14, weight: .semibold))
            .foregroundColor(t.label)
        if c.rows.isEmpty {
            columns { title } report: { Text("-") } pump: { Text("-") } difference: { Text("-") }
                .foregroundColor(t.secondary)
        } else {
            columns { title } report: {
                Text(RptFmt.num(c.averageReport, 1, l)).foregroundColor(t.label)
            } pump: {
                Text(RptText.pump(c.averagePump, c.isApproximate, l)).foregroundColor(t.label)
            } difference: {
                Text(RptFacts.signed(c.averageDifference, 1, l)).fontWeight(.bold)
                    .foregroundColor(c.rows.contains { $0.isFar } ? t.amber : t.label)
            }
        }
    }

    private func name(_ day: RptDay) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(date(day.date)).font(.system(size: 15, weight: .semibold)).foregroundColor(t.label)
            Text(weekday(day.date)).font(.system(size: 12.5)).foregroundColor(t.secondary)
        }
    }

    private func date(_ d: Date) -> String { RptFmt.range(d, d, l, short: true) }

    private func weekday(_ d: Date) -> String {
        let name = RptFmt.weekday(d, l)
        return l == .bg ? name.lowercased() : name
    }

    private func columns<A: View, B: View, C: View, D: View>(
        minHeight: CGFloat = 44, line: Bool = true,
        @ViewBuilder _ name: () -> A, @ViewBuilder report: () -> B,
        @ViewBuilder pump: () -> C, @ViewBuilder difference: () -> D
    ) -> some View {
        VStack(spacing: 0) {
            if line { Rectangle().fill(t.line).frame(height: 0.7) }
            HStack(spacing: 4) {
                name().frame(width: 100, alignment: .leading)
                report().frame(maxWidth: .infinity, alignment: .trailing)
                pump().frame(maxWidth: .infinity, alignment: .trailing)
                difference().frame(width: 68, alignment: .trailing)
            }
            .font(.system(size: 15))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 16)
            .frame(minHeight: minHeight)
        }
        .contentShape(Rectangle())
    }

    // MARK: Notes

    private func notes(_ c: RptPumpCompare) -> some View {
        var lines = [l.t(
            "Минус значи, че Отчет показва по-малко от помпата. Оранжево е разлика над 3%.",
            "Minus heißt, der Bericht zeigt weniger als die Pumpe. Orange ist eine Differenz über 3%.",
            "Minus means that the report shows less than the pump. Orange is a difference of more than 3%."
        )]
        if range.dayCount > 31 {
            lines.append(l.t(
                "Числата за седмица са средно на ден. Натисни седмица и виждаш дните ѝ.",
                "Die Werte einer Woche sind Mittel pro Tag. Woche antippen zeigt ihre Tage.",
                "The values of a week are averages per day. Tap a week to see its days."
            ))
        }
        if c.isApproximate {
            lines.append(l.t(
                "≈ значи, че числото на помпата не е точно от полунощ до полунощ.",
                "≈ heißt, der Wert der Pumpe gilt nicht genau von Mitternacht bis Mitternacht.",
                "≈ means that the value of the pump is not exactly from midnight to midnight."
            ))
        }
        if c.hasPen {
            lines.append(l.t(
                "Инсулинът от писалка не влиза в сравнението.", "Insulin aus dem Pen zählt hier nicht mit.",
                "Insulin from a pen is not part of the comparison."
            ))
        }
        return Text(lines.joined(separator: " ")).font(.system(size: 12.5)).foregroundColor(t.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

struct RptFoodCard: View {
    let a: RptAverage
    let daily: String
    let context: RptContext
    let l: RptLang
    let t: RptThemeKind

    private func g(_ v: Double) -> String { RptFmt.num(v, 0, l) + " g" }

    private var hasFood: Bool { a.carbs + a.fat + a.protein > 0 }

    var body: some View {
        RptCardBox(l.t("Хранене", "Essen", "Food"), note: daily, t: t) {
            if hasFood {
                HStack(spacing: 6) {
                    RptBig(value: g(a.carbs), title: l.t("Въглехидрати", "Kohlenhydrate", "Carbs"), color: t.carbs, t: t)
                    RptBig(value: g(a.fat), title: l.t("Мазнини", "Fett", "Fat"), color: t.fat, t: t)
                    RptBig(value: g(a.protein), title: l.t("Белтъчини", "Eiweiß", "Protein"), color: t.protein, t: t)
                }
                conversion
                HStack(alignment: .firstTextBaseline) {
                    Text(l.t("За алгоритъма общо", "Für den Algorithmus", "For the algorithm")).font(.system(size: 15, weight: .semibold))
                    Spacer(minLength: 8)
                    Text(RptText.foodSum(a, l)).font(.system(size: 16, weight: .bold)).monospacedDigit()
                }
                .foregroundColor(t.label)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                RptBar(parts: [(a.carbs, Color(t.ink.meal)), (a.fpuGrams, Color(t.ink.fpu))], t: t)
                HStack {
                    Text(l.t("въглехидрати", "Kohlenhydrate", "carbs"))
                    Spacer()
                    Text(l.t("от FPU", "aus FPE", "from FPU"))
                }
                .font(.system(size: 12))
                .foregroundColor(t.secondary)
            } else { RptEmptyLine(l: l, t: t) }
        }
    }

    private var arrow: some View {
        Image(systemName: "arrow.right").font(.system(size: 10, weight: .medium)).foregroundColor(t.secondary)
    }

    private func line(_ title: String, _ grams: Double, _ kcal: Double) -> some View {
        HStack(spacing: 6) {
            Text(title).foregroundColor(t.label)
            Spacer(minLength: 4)
            Text(g(grams)).fontWeight(.medium).foregroundColor(t.label)
            arrow
            Text(RptFmt.num(kcal, 0, l) + " kcal").foregroundColor(t.secondary)
            arrow
            Text(RptFmt.num(kcal / 100, 1, l) + " " + l.fpu).fontWeight(.semibold).foregroundColor(t.amber)
                .frame(width: 70, alignment: .trailing)
        }
        .font(.system(size: 14))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private var conversion: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(l.t("Как iAPS ги превръща във FPU", "So rechnet iAPS in FPE um", "How iAPS turns them into FPU"))
                .font(.system(size: 13.5, weight: .semibold)).foregroundColor(t.amber)
            line(l.t("Мазнини", "Fett", "Fat"), a.fat, a.fat * 9)
            line(l.t("Белтъчини", "Eiweiß", "Protein"), a.protein, a.protein * 4)
            Rectangle().fill(t.amber.opacity(0.3)).frame(height: 0.7)
            HStack(alignment: .firstTextBaseline) {
                Text(RptFmt.num(a.fpu, 1, l) + " " + l.fpu).font(.system(size: 23, weight: .bold)).foregroundColor(t.amber)
                Spacer(minLength: 8)
                Text("= " + g(a.fpuGrams) + " " + l.carbsShort).font(.system(size: 19, weight: .bold)).foregroundColor(t.label)
            }
            HStack {
                Text(daily)
                Spacer(minLength: 8)
                Text(factor)
            }
            .font(.system(size: 12))
            .foregroundColor(t.secondary)
        }
        .padding(13)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(t.ink.fpu).opacity(0.12)))
    }

    private var factor: String {
        context.fpuActive
            ? l.t("фактор", "Faktor", "factor") + " " + RptText.factor(context.fpuFactor, l)
            : l.t("сега е изключено в iAPS", "in iAPS jetzt aus", "now off in iAPS")
    }
}

struct RptTrendCard: View {
    let days: [RptDay]
    let mmol: Bool
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        RptCardBox(RptCard.trend.title(l), link: true, t: t) {
            RptTrendKey(l: l, t: t)
            RptTrendChart(sets: RptTrendChart.both(days, t), mmol: mmol, l: l, t: t).frame(height: 162)
        }
    }
}

struct RptTrendKey: View {
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Color(t.ink.curve)).frame(width: 9, height: 9)
            Text(l.t("делник", "Werktag", "weekday"))
            Circle().fill(Color(t.warm)).frame(width: 9, height: 9).padding(.leading, 8)
            Text(l.t("уикенд", "Wochenende", "weekend"))
        }
        .font(.system(size: 12.5))
        .foregroundColor(t.secondary)
    }
}

struct RptTrendChart: View {
    let sets: [RptBlockSet]
    let mmol: Bool
    let l: RptLang
    let t: RptThemeKind

    static let left = 30.0

    static func both(_ days: [RptDay], _ t: RptThemeKind) -> [RptBlockSet] {
        [
            RptBlockSet(days: days.filter { !RptBlocks.isWeekend($0) }, color: t.ink.curve),
            RptBlockSet(days: days.filter { RptBlocks.isWeekend($0) }, color: t.warm)
        ]
    }

    var body: some View {
        let ink = t.ink
        RptCanvas { pen, size in
            let x = RptTrendChart.left
            let w = Double(size.width) - x - 2
            let h = Double(size.height) - 22
            let toY = pen.blocks(sets, x, 2, w, h, ink)
            for v in [70.0, 180.0] {
                pen.text(RptFmt.glucose(v, mmol: mmol, l), x - 5, toY(v) + 4, 10, .regular, ink.secondary, .right)
            }
            pen.blockHours(x, h + 17, w, ink, size: 10.5)
        }
    }
}

struct RptLoopCard: View {
    let sum: RptLoopSum?
    let l: RptLang
    let t: RptThemeKind

    private func color(_ r: RptPauseReason) -> Color {
        switch r {
        case .connection: return t.secondary
        case .sensor: return Color(t.ink.bolus)
        case .suspended: return Color(t.warm)
        case .other: return Color(t.ink.smb)
        }
    }

    var body: some View {
        if let s = sum {
            let score = s.percent >= 90 ? 2 : s.percent >= 70 ? 1 : 0
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(RptCard.loop.title(l)).font(.system(size: 16, weight: .semibold)).foregroundColor(t.label)
                    Spacer()
                    Text("\(s.percent)%").font(.system(size: 26, weight: .bold)).foregroundColor(Color(t.ink.scoreText[score]))
                }
                RptBar(parts: [(Double(s.percent), Color(t.ink.scores[score]))], t: t, total: 100, height: 10)
                ForEach(RptPauseReason.allCases) { r in
                    if r != .other || (s.seconds[r] ?? 0) >= 60 {
                        RptDotRow(color: color(r), title: r.title(l), value: RptFmt.duration(s.seconds[r] ?? 0, l), t: t)
                    }
                }
            }
            .padding(16)
            .rptCard(t)
        } else {
            RptCardBox(RptCard.loop.title(l), t: t) { RptEmptyLine(l: l, t: t) }
        }
    }
}

struct RptSetsCard: View {
    let f: RptFacts
    let chips: Bool
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                half(l.t("Канюла", "Katheter", "Cannula"), f.sites, Color(t.ink.curve))
                half(l.t("Резервоар", "Reservoir", "Reservoir"), f.reservoirs, Color(t.ink.bolus))
            }
            RptSensorCard(isList: chips, l: l, t: t)
        }
        .contentShape(Rectangle())
    }

    private func half(_ title: String, _ spans: [RptSpan], _ color: Color) -> some View {
        let mean = RptFacts.mean(spans)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 14.5, weight: .semibold)).foregroundColor(t.label)
            Text(mean.map { RptFmt.num($0, 1, l) + " " + l.t("дни", "Tage", "days") } ?? "-")
                .font(.system(size: 23, weight: .bold)).foregroundColor(color)
            Text(mean == nil
                ? l.t("няма две смени", "keine zwei Wechsel", "no two changes yet")
                : l.t("средно", "Mittel", "average"))
                .font(.system(size: 12)).foregroundColor(t.secondary)
            if chips, !spans.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                    ForEach(Array(spans.suffix(12).enumerated()), id: \.offset) { _, s in
                        Text(RptFmt.num(s.days, 1, l)).font(.system(size: 12.5, weight: .medium)).foregroundColor(t.label)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(color.opacity(0.25)))
                    }
                }
                .padding(.top, 5)
                Text(l.t("всяка смяна поотделно", "jeder Wechsel einzeln", "every change")).font(.system(size: 11.5))
                    .foregroundColor(t.secondary)
            }
        }
        .padding(15)
        .rptCard(t)
    }
}

/// The sensor in use and the one before it, or the last ones as a list
struct RptSensorCard: View {
    let isList: Bool
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        let spans = RptSensor.spans
        if isList { list(Array(spans.suffix(12).reversed())) } else { now(spans) }
    }

    private func days(_ s: RptSensor.Span) -> String {
        RptFmt.num(s.days, 1, l) + " " + l.t("дни", "Tage", "days")
    }

    private func age(_ s: RptSensor.Span) -> String {
        RptCannula.age(Date().timeIntervalSince(s.start), l)
    }

    private func now(_ spans: [RptSensor.Span]) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(l.t("Сензор", "Sensor", "Sensor")).font(.system(size: 14.5, weight: .semibold)).foregroundColor(t.label)
                if let last = spans.last {
                    Text(age(last)).font(.system(size: 23, weight: .bold)).foregroundColor(t.good)
                    started(last)
                } else {
                    Text("-").font(.system(size: 23, weight: .bold)).foregroundColor(t.good)
                    Text(l.t("няма записан старт", "kein Start erfasst", "no start recorded"))
                        .font(.system(size: 12)).foregroundColor(t.secondary)
                }
            }
            Spacer(minLength: 4)
            if spans.count > 1 { before(spans[spans.count - 2]) }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rptCard(t)
    }

    private func started(_ s: RptSensor.Span) -> some View {
        let when = RptFmt.numeric(s.start) + " " + l.t("в", "um", "at") + " " + RptFmt.time(s.start)
        return HStack(spacing: 4) {
            Text(l.t("пуснат на", "gestartet am", "started on")).foregroundColor(t.secondary)
            Text(when).fontWeight(.semibold).foregroundColor(t.label)
        }
        .font(.system(size: 12.5))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func before(_ s: RptSensor.Span) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(l.t("предишният", "der vorige", "the one before")).font(.system(size: 12)).foregroundColor(t.secondary)
            Text(days(s)).font(.system(size: 16, weight: .semibold)).foregroundColor(t.label)
            Text(l.t("от", "vom", "from") + " " + RptFmt.numeric(s.start) + ", " + RptFmt.time(s.start))
                .font(.system(size: 12)).foregroundColor(t.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func list(_ spans: [RptSensor.Span]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(l.t("Сензори", "Sensoren", "Sensors")).font(.system(size: 14.5, weight: .semibold)).foregroundColor(t.label)
            if spans.isEmpty {
                Text(l.t("няма записан старт", "kein Start erfasst", "no start recorded"))
                    .font(.system(size: 13)).foregroundColor(t.secondary)
            }
            ForEach(Array(spans.enumerated()), id: \.offset) { _, s in
                Rectangle().fill(t.line).frame(height: 0.5)
                row(s)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .rptCard(t)
    }

    private func row(_ s: RptSensor.Span) -> some View {
        let isInUse = s.end == nil
        return HStack(spacing: 8) {
            Circle().fill(isInUse ? t.good : t.secondary.opacity(0.5)).frame(width: 8, height: 8)
            HStack(spacing: 4) {
                Text(RptFmt.numeric(s.start)).fontWeight(.semibold)
                Text(l.t("в", "um", "at") + " " + RptFmt.time(s.start))
            }
            .foregroundColor(t.label)
            Spacer(minLength: 4)
            Text(isInUse ? l.t("сега", "jetzt", "now") + ", " + age(s) : days(s))
                .fontWeight(isInUse ? .semibold : .regular)
                .foregroundColor(isInUse ? t.good : t.secondary)
        }
        .font(.system(size: 14.5))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }
}

struct RptCompareCard: View {
    let rows: [RptCompareRow]
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        RptCardBox(RptCard.compare.title(l), t: t) {
            if rows.isEmpty {
                Text(l.t(
                    "Няма данни за двата периода.", "Nicht für beide Zeiträume Daten vorhanden.", "No data for both periods."
                )).font(.system(size: 14)).foregroundColor(t.secondary)
            } else {
                line("", l.t("преди", "davor", "before"), l.t("сега", "jetzt", "now"), "", nil)
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    line(r.title, r.before, r.now, r.change, r.score)
                    if i < rows.count - 1 { Rectangle().fill(t.line).frame(height: 0.5) }
                }
            }
        }
    }

    private func line(_ a: String, _ b: String, _ c: String, _ d: String, _ score: Int?) -> some View {
        HStack(spacing: 4) {
            Text(a).font(.system(size: 14.5)).foregroundColor(t.label)
            Spacer(minLength: 2)
            Text(b).font(.system(size: score == nil ? 12.5 : 14)).foregroundColor(t.secondary).frame(width: 62, alignment: .trailing)
            Text(c).font(.system(size: score == nil ? 12.5 : 15, weight: score == nil ? .regular : .semibold))
                .foregroundColor(score == nil ? t.secondary : t.label).frame(width: 66, alignment: .trailing)
            Text(d).font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(score == 0 ? t.amber : score == 1 ? t.good : t.secondary)
                .frame(width: 46, alignment: .trailing)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

struct RptTypicalCard: View {
    let a: RptAverage
    let mmol: Bool
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        let ink = t.ink
        RptCardBox(RptCard.typical.title(l), t: t) {
            if a.stat.samples > 0 {
                RptCanvas { pen, size in
                    let w = Double(size.width) - 40
                    pen.grid(28, 0, w, 130, ink, step: 6)
                    let toY = pen.typical(a, 28, 0, w, 130, ink)
                    for v in [70.0, 180.0] {
                        pen.text(RptFmt.glucose(v, mmol: mmol, l), 24, toY(v) + 4, 10, .regular, ink.secondary, .right)
                    }
                    pen.hours(28, 146, w, ink, step: 6, size: 10.5)
                }
                .frame(height: 150)
            } else { RptEmptyLine(l: l, t: t) }
        }
    }
}

/// One day of the period with overrides and temporary targets as a colored background.
struct RptTimelineCard: View {
    @ObservedObject var prefs: RptPrefs
    let days: [RptDay]
    /// 0 is the newest day.
    @State private var back = 0

    init(prefs: RptPrefs, days: [RptDay]) {
        self.prefs = prefs
        self.days = days
    }

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    var body: some View {
        let at = min(back, max(0, days.count - 1))
        if days.isEmpty {
            RptCardBox(RptCard.timeline.title(l), t: t) { RptEmptyLine(l: l, t: t) }
        } else {
            let d = days[days.count - 1 - at]
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(RptFmt.long(d.date, l)).font(.system(size: 16, weight: .semibold)).foregroundColor(t.label)
                        Text(d.stat.samples > 0
                            ? "\(d.stat.rounded[2])% " + l.t("в диапазон", "im Bereich", "in range") : "-")
                            .font(.system(size: 13)).foregroundColor(t.secondary)
                    }
                    Spacer(minLength: 4)
                    if days.count > 1 {
                        arrow("chevron.left", at < days.count - 1) { back = at + 1 }
                        arrow("chevron.right", at > 0) { back = at - 1 }
                    }
                }
                chart(d).frame(height: 178)
            }
            .padding(16)
            .rptCard(t)
        }
    }

    private func arrow(_ name: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: name).font(.system(size: 16, weight: .semibold)).foregroundColor(t.accent)
                .frame(width: 38, height: 34).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!on)
        .opacity(on ? 1 : 0.3)
    }

    private func chart(_ d: RptDay) -> some View {
        let ink = t.ink
        let mmol = prefs.mmol
        let lang = l
        let target = l.t("Цел", "Ziel", "Target")
        return RptCanvas { pen, size in
            let x = 28.0
            let w = Double(size.width) - x - 6
            let base = 158.0
            func band(_ from: Date, _ to: Date, _ name: String, _ color: UIColor, _ y: Double) {
                let a = x + d.fraction(from) * w
                let b = x + d.fraction(to) * w
                pen.rect(a, 0, max(2, b - a), base, color.withAlphaComponent(0.17), r: 3)
                let half = Double((name as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 10)]).width) / 2 + 3
                pen.text(name, min(x + w - half, max(x + half, (a + b) / 2)), y, 9.5, .semibold, color, .center)
            }
            for o in d.overrides { band(o.start, o.end, o.title(lang), ink.smb, 11) }
            for v in d.targets { band(v.start, v.end, target + " " + RptFmt.glucose(v.target, mmol: mmol, lang), ink.bolus, 22) }
            let toY = pen.glucose(x, 28, w, 84, d.points, ink, width: 2.2)
            for v in [70.0, 180.0] {
                pen.text(RptFmt.glucose(v, mmol: mmol, lang), x - 4, toY(v) + 4, 10, .regular, ink.secondary, .right)
            }
            var free = -100.0
            for i in d.insulin {
                let at = x + d.fraction(i.date) * w
                if i.kind == .smb {
                    let h = min(24, max(3, i.units * 14))
                    pen.rect(at - 1, base - h, 2, h, ink.smb, r: 0.8)
                } else {
                    let h = min(34, max(4, i.units * 3.6))
                    pen.rect(at - 2.5, base - h, 5, h, ink.bolus, r: 1.5)
                    if at > free {
                        let right = at < x + w - 34
                        let used = pen.text(
                            RptFmt.num(i.units, 1, lang), right ? at + 5 : at - 5, base - h + 8, 10, .semibold, ink.bolus,
                            right ? .left : .right
                        )
                        free = at + used + 6
                    }
                }
            }
            pen.line(x, base, x + w, base, ink.line, 0.6)
            pen.hours(x, base + 15, w, ink, step: 6, size: 10.5)
        }
    }
}

struct RptRealCard: View {
    let rows: [RptRealRow]
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        RptCardBox(RptCard.real.title(l), link: true, t: t) {
            if rows.isEmpty { RptEmptyLine(l: l, t: t) } else {
                line("", l.t("зададено", "eingestellt", "set"), l.t("реално", "real", "real"), "", nil)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                    line(r.title, r.text(r.planned), r.text(r.real), r.signed, r.isFar)
                }
            }
        }
    }

    private func line(_ a: String, _ b: String, _ c: String, _ d: String, _ far: Bool?) -> some View {
        HStack(spacing: 4) {
            Text(a).font(.system(size: 14.5)).foregroundColor(t.label)
            Spacer(minLength: 2)
            Text(b).font(.system(size: far == nil ? 12.5 : 14)).foregroundColor(t.secondary).frame(width: 82, alignment: .trailing)
            Text(c).font(.system(size: far == nil ? 12.5 : 14.5, weight: far == nil ? .regular : .semibold))
                .foregroundColor(far == nil ? t.secondary : t.label).frame(width: 84, alignment: .trailing)
            Text(d).font(.system(size: 13.5, weight: .semibold)).foregroundColor(far == true ? t.amber : t.good)
                .frame(width: 46, alignment: .trailing)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.65)
    }
}

struct RptBolusCard: View {
    let sum: RptBolusCount?
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        RptCardBox(RptCard.boluses.title(l), link: true, t: t) {
            if let s = sum {
                HStack(spacing: 6) {
                    RptBig(value: RptFmt.num(s.manual, 1, l), title: l.t("Ръчни", "Manuell", "Manual"), color: Color(t.ink.bolus), t: t)
                    RptBig(value: RptFmt.num(s.smb, 1, l), title: l.t("Автоматични", "Automatisch", "Automatic"), color: Color(t.ink.smb), t: t)
                    RptBig(
                        value: "\(s.stopped.count)", title: l.t("Прекъснати общо", "Abgebrochen ges.", "Stopped, total"),
                        color: s.stopped.isEmpty ? t.secondary : Color(t.ink.error), t: t
                    )
                }
            } else { RptEmptyLine(l: l, t: t) }
        }
    }
}

struct RptValuesCard: View {
    let a: RptAverage
    let mmol: Bool
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        if a.stat.samples > 0 {
            RptRows(rows: [
                (
                    l.t("Средна глюкоза", "Mittlere Glukose", "Average glucose"),
                    RptFmt.glucose(a.stat.avg, mmol: mmol, l) + " " + RptFmt.unit(mmol)
                ),
                ("GMI", RptFmt.num(a.stat.gmi, 1, l) + "%"),
                (l.t("Вариация CV", "Variation CV", "Variation CV"), RptFmt.num(a.stat.cv, 0, l) + "%")
            ], t: t)
        } else {
            RptCardBox(RptCard.values.title(l), t: t) { RptEmptyLine(l: l, t: t) }
        }
    }
}

struct RptGoalsCard: View {
    let a: RptAverage
    let days: [RptDay]
    let goals: RptGoals
    let l: RptLang
    let t: RptThemeKind

    var body: some View {
        let shown = days.filter { $0.stat.samples > 0 }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(a.goalDays(goals))").font(.system(size: 36, weight: .bold)).foregroundColor(Color(t.ink.scoreText[2]))
                Text(l.t("от \(a.glucoseDays) дни в целта", "von \(a.glucoseDays) Tagen im Ziel", "of \(a.glucoseDays) days on target"))
                    .font(.system(size: 15, weight: .medium)).foregroundColor(t.label)
                Spacer()
                if let best = a.bestDay, shown.count > 1 {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(l.t("Най-добър ден", "Bester Tag", "Best day")).font(.system(size: 11.5)).foregroundColor(t.secondary)
                        Text(RptFmt.short(best.date, l) + " · " + RptFmt.num(best.stat.inRange, 0, l) + "%")
                            .font(.system(size: 15.5, weight: .semibold)).foregroundColor(t.label)
                    }
                }
            }
            if shown.count <= 7 {
                HStack(spacing: 0) {
                    ForEach(shown) { d in
                        VStack(spacing: 5) {
                            RptFace(score: d.stat.score(goals), theme: t)
                            Text(RptFmt.short(d.date, l)).font(.system(size: 11)).foregroundColor(t.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 10), spacing: 6) {
                    ForEach(shown) { d in RptFace(score: d.stat.score(goals), theme: t, size: 22) }
                }
            }
            Text(RptText.goal(goals, l)).font(.system(size: 12)).foregroundColor(t.secondary)
        }
        .padding(16)
        .rptCard(t)
    }
}

// MARK: - Order of the cards

struct RptArrangeSheet: View {
    @ObservedObject var prefs: RptPrefs
    @Environment(\.dismiss) private var dismiss

    private var l: RptLang { prefs.lang }

    var body: some View {
        NavigationView {
            List {
                Section {
                    ForEach(prefs.cards) { c in Text(c.title(l)) }
                        .onMove { prefs.cards.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text(l.t(
                        "Хвани картата за чертичките и я премести. Редът се запазва сам.",
                        "Fasse eine Karte an den Strichen und verschiebe sie. Die Reihenfolge bleibt gespeichert.",
                        "Hold a card by its lines and move it. The order is kept."
                    ))
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(l.t("Подреди картите", "Karten anordnen", "Arrange cards"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(l.t("Готово", "Fertig", "Done")) { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - Screens behind the cards

struct RptDetail<Content: View>: View {
    @ObservedObject var prefs: RptPrefs
    @ObservedObject var model: RptModel
    @Binding var range: RptRange
    let title: String
    let content: (RptFacts) -> Content
    @State private var export = false

    init(
        prefs: RptPrefs, model: RptModel, range: Binding<RptRange>, title: String,
        @ViewBuilder content: @escaping (RptFacts) -> Content
    ) {
        self.prefs = prefs
        self.model = model
        _range = range
        self.title = title
        self.content = content
    }

    var body: some View {
        let l = prefs.lang
        let t = prefs.theme
        ScrollView {
            VStack(spacing: 12) {
                RptStepper(title: range.title(l), forward: range.canMoveForward, t: t) { range.move($0) }
                if model.context.insulinFactor != 1 {
                    Text(RptText.realUnits(l)).font(.system(size: 12.5)).foregroundColor(t.secondary)
                }
                content(RptFacts(all: model.days, range: range, context: model.context))
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { export = true } label: { Image(systemName: "square.and.arrow.up") }
            }
        }
        .rptScreen(t)
        .task(id: range.first) { await model.ensure(from: range.first) }
        .sheet(isPresented: $export) { RptExportSheet(prefs: prefs, model: model, range: range) }
    }
}

enum RptTrendMode: Int, CaseIterable, Identifiable {
    case all
    case weekday
    case weekend
    case both

    var id: Int { rawValue }

    func title(_ l: RptLang) -> String {
        switch self {
        case .all: return l.t("Всички", "Alle", "All")
        case .weekday: return l.t("Делник", "Werktag", "Weekday")
        case .weekend: return l.t("Уикенд", "Wochenende", "Weekend")
        case .both: return l.t("Сравни", "Vergleich", "Compare")
        }
    }

    func pick(_ days: [RptDay]) -> [RptDay] {
        switch self {
        case .weekday: return days.filter { !RptBlocks.isWeekend($0) }
        case .weekend: return days.filter { RptBlocks.isWeekend($0) }
        default: return days
        }
    }
}

struct RptTrendView: View {
    @ObservedObject var prefs: RptPrefs
    @ObservedObject var model: RptModel
    @State var range: RptRange
    @State var mode: RptTrendMode = .both

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    var body: some View {
        RptDetail(prefs: prefs, model: model, range: $range, title: l.t("Тенденции", "Trends", "Trends")) { f in
            Picker("", selection: $mode) {
                ForEach(RptTrendMode.allCases) { Text($0.title(l)).tag($0) }
            }
            .pickerStyle(.segmented)
            chart(f.days)
            table(f.days)
        }
    }

    private func sets(_ days: [RptDay]) -> [RptBlockSet] {
        if mode == .both { return RptTrendChart.both(days, t) }
        return [RptBlockSet(days: mode.pick(days), color: mode == .weekend ? t.warm : t.ink.curve)]
    }

    private func chart(_ days: [RptDay]) -> some View {
        RptCardBox(l.t("Глюкоза на всеки 3 часа", "Glukose alle 3 Stunden", "Glucose every 3 hours"), t: t) {
            if mode == .both { RptTrendKey(l: l, t: t) }
            RptTrendChart(sets: sets(days), mmol: prefs.mmol, l: l, t: t)
                .frame(height: 230)
                .overlay(
                    HStack(spacing: 0) {
                        ForEach(0 ..< 8, id: \.self) { i in
                            NavigationLink {
                                RptBlockView(prefs: prefs, model: model, days: mode.pick(days), block: i)
                            } label: {
                                Color.clear.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.leading, CGFloat(RptTrendChart.left))
                )
            Text(l.t("Натисни блок и отваря дните в него", "Block antippen zeigt seine Tage", "Tap a block to see its days"))
                .font(.system(size: 12.5)).foregroundColor(t.secondary).frame(maxWidth: .infinity)
        }
    }

    private func table(_ days: [RptDay]) -> some View {
        let modes: [RptTrendMode] = mode == .both ? [.weekday, .weekend] : [mode]
        let list = modes.map { RptAverage($0.pick(days)) }
        func values(_ v: (RptAverage) -> String?) -> [String] { list.map { v($0) ?? "-" } }
        let inside = values { $0.stat.samples > 0 ? RptFmt.num($0.stat.inRange, 0, l) + "%" : nil }
        let glucose = values { $0.stat.samples > 0 ? RptFmt.glucose($0.stat.avg, mmol: prefs.mmol, l) : nil }
        let insulin = values { a in a.total.map { RptFmt.num($0, 1, l) + " U" } }
        let carbs = values { $0.carbs > 0 ? RptFmt.num($0.carbs, 0, l) + " g" : nil }
        let rows: [(String, [String])] = [
            (l.t("В диапазон", "Im Bereich", "In range"), inside),
            (l.t("Средна глюкоза", "Mittlere Glukose", "Average glucose"), glucose),
            (l.t("Инсулин на ден", "Insulin pro Tag", "Insulin per day"), insulin),
            (l.t("Въглехидрати", "Kohlenhydrate", "Carbs"), carbs)
        ]
        return VStack(spacing: 0) {
            line("", modes.map { $0.title(l) }, modes.map { $0 == .weekend ? Color(t.warm) : Color(t.ink.curve) })
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                Rectangle().fill(t.line).frame(height: 0.5).padding(.leading, 16)
                line(r.0, r.1, r.1.map { _ in t.label })
            }
        }
        .rptCard(t)
    }

    private func line(_ title: String, _ values: [String], _ colors: [Color]) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundColor(t.label)
            Spacer(minLength: 4)
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                Text(v).fontWeight(.semibold).foregroundColor(colors[i]).frame(width: 96, alignment: .trailing)
            }
        }
        .font(.system(size: 15.5))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// The days of one three hour block.
struct RptBlockView: View {
    @ObservedObject var prefs: RptPrefs
    @ObservedObject var model: RptModel
    let days: [RptDay]
    let block: Int

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    private struct Entry: Identifiable {
        let day: RptDay
        let stat: RptStat
        let low: Double
        let high: Double
        var id: Date { day.date }
    }

    private var entries: [Entry] {
        days.reversed().compactMap { d in
            let v = RptBlocks.values(d, block)
            guard let lo = v.min(), let hi = v.max() else { return nil }
            return Entry(day: d, stat: RptStat.make(v), low: lo, high: hi)
        }
    }

    private func g(_ v: Double) -> String { RptFmt.glucose(v, mmol: prefs.mmol, l) }

    var body: some View {
        let list = entries
        ScrollView {
            VStack(spacing: 12) {
                if list.isEmpty { RptMessage(text: RptText.noData(l), t: t) } else {
                    LazyVStack(spacing: 0) {
                        ForEach(list) { e in
                            NavigationLink { RptDayScreen(prefs: prefs, model: model, day: e.day) } label: { row(e) }
                                .buttonStyle(.plain)
                        }
                    }
                    .rptCard(t)
                }
            }
            .padding(16)
        }
        .navigationTitle(String(format: "%02d:00 - %02d:00", block * 3, block * 3 + 3))
        .navigationBarTitleDisplayMode(.inline)
        .rptScreen(t)
    }

    private func row(_ e: Entry) -> some View {
        let lowest = RptStat.zone(e.low)
        let highest = RptStat.zone(e.high)
        let zone = lowest < 2 ? lowest : highest
        return RptEventRow(
            color: Color(t.ink.zones[zone]), title: RptFmt.long(e.day.date, l),
            detail: "Ø " + g(e.stat.avg) + " · " + g(e.low) + " - " + g(e.high) + " " + RptFmt.unit(prefs.mmol),
            time: "\(e.stat.rounded[2])%", t: t, link: true
        )
    }
}

struct RptDayScreen: View {
    @ObservedObject var prefs: RptPrefs
    @ObservedObject var model: RptModel
    let day: RptDay

    var body: some View {
        ScrollView {
            VStack(spacing: 12) { RptDayDetail(prefs: prefs, model: model, day: day) }
                .padding(16)
        }
        .navigationTitle(RptFmt.long(day.date, prefs.lang))
        .navigationBarTitleDisplayMode(.inline)
        .rptScreen(prefs.theme)
    }
}

struct RptRealView: View {
    @ObservedObject var prefs: RptPrefs
    @ObservedObject var model: RptModel
    @State var range: RptRange

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    var body: some View {
        RptDetail(prefs: prefs, model: model, range: $range, title: RptCard.real.title(l)) { f in
            let rows = f.real(mmol: prefs.mmol, l)
            if rows.isEmpty { RptMessage(text: RptText.noData(l), t: t) } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    card(r, i == 0 ? Color(t.ink.curve) : i == 1 ? Color(t.ink.bolus) : t.carbs, f.context.insulinFactor != 1)
                }
                meaning(rows)
            }
        }
    }

    private func card(_ r: RptRealRow, _ color: Color, _ halved: Bool) -> some View {
        let top = max(r.planned, r.real) * 1.13
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(r.long).font(.system(size: 16, weight: .semibold)).foregroundColor(t.label)
                Spacer()
                Text(r.signed).font(.system(size: 14, weight: .semibold)).foregroundColor(r.isFar ? t.amber : t.good)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill((r.isFar ? t.amber : t.good).opacity(0.15)))
            }
            line(l.t("Зададено", "Eingestellt", "Set"), r.planned, top, Color.gray.opacity(0.7), r)
            line(l.t("Реално", "Tatsächlich", "Real"), r.real, top, color, r)
            if halved {
                Text(l.t("В iAPS стои ", "In iAPS steht ", "In iAPS: ") + r.text(r.raw)).font(.system(size: 12.5)).foregroundColor(t.secondary)
            }
        }
        .padding(16)
        .rptCard(t)
    }

    private func line(_ title: String, _ v: Double, _ top: Double, _ color: Color, _ r: RptRealRow) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 14)).foregroundColor(t.secondary).frame(width: 78, alignment: .leading)
            RptBar(parts: [(v, color)], t: t, total: top, height: 9)
            Text(r.text(v)).font(.system(size: 14.5, weight: .semibold)).foregroundColor(t.label).monospacedDigit()
                .frame(width: 92, alignment: .trailing)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private func meaning(_ rows: [RptRealRow]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(l.t("Какво значи", "Was das bedeutet", "What it means")).font(.system(size: 15.5, weight: .semibold)).foregroundColor(t.label)
            Text(RptText.realMeaning(rows, l)).font(.system(size: 14)).foregroundColor(t.secondary)
            Text(l.t(
                "Зададено е профилът, който сега е в iAPS. Само показва, нищо не се променя.",
                "Eingestellt ist das Profil, das jetzt in iAPS steht. Nur Anzeige, nichts wird geändert.",
                "Set is the profile that is in iAPS now. Display only, nothing is changed."
            )).font(.system(size: 12.5)).foregroundColor(t.secondary)
        }
        .padding(16)
        .rptCard(t)
    }
}

struct RptSetView: View {
    @ObservedObject var prefs: RptPrefs
    @ObservedObject var model: RptModel
    @State var range: RptRange

    private var l: RptLang { prefs.lang }
    private var t: RptThemeKind { prefs.theme }

    var body: some View {
        RptDetail(prefs: prefs, model: model, range: $range, title: RptText.bolusesAndSet(l)) { f in
            bolusCard(f.boluses)
            RptSetsCard(f: f, chips: true, l: l, t: t)
            RptCannulaCard(l: l, t: t, resolver: model.resolver)
        }
    }

    private func bolusCard(_ sum: RptBolusCount?) -> some View {
        RptCardBox(RptCard.boluses.title(l), note: l.t("средно", "Mittel", "average"), t: t) {
            if let s = sum {
                let whole = max(0.1, s.manualUnits + s.smbUnits)
                dose(RptText.manual(l), s.manual, s.manualUnits, whole, Color(t.ink.bolus))
                dose(RptText.automatic(l), s.smb, s.smbUnits, whole, Color(t.ink.smb))
                Rectangle().fill(t.line).frame(height: 0.5)
                HStack {
                    Text(l.t("Прекъснати болуси", "Abgebrochene Boli", "Stopped boluses")).font(.system(size: 15)).foregroundColor(t.label)
                    Spacer()
                    Text("\(s.stopped.count)").font(.system(size: 19, weight: .bold))
                        .foregroundColor(s.stopped.isEmpty ? t.secondary : Color(t.ink.error))
                }
                ForEach(Array(s.stopped.suffix(20).reversed().enumerated()), id: \.offset) { _, b in
                    Text(RptText.stopped(b, l)).font(.system(size: 13)).foregroundColor(t.secondary)
                }
            } else { RptEmptyLine(l: l, t: t) }
        }
    }

    private func dose(_ title: String, _ count: Double, _ units: Double, _ whole: Double, _ color: Color) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 15)).foregroundColor(t.label)
                Spacer(minLength: 4)
                Text(RptFmt.num(count, 1, l) + " " + l.t("пъти", "mal", "times")).font(.system(size: 13.5)).foregroundColor(t.secondary)
                Text(RptFmt.num(units, 1, l) + " U").font(.system(size: 15.5, weight: .semibold)).foregroundColor(color)
                    .frame(width: 66, alignment: .trailing)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            RptBar(parts: [(units, color)], t: t, total: whole, height: 9)
        }
    }
}

// MARK: - Texts

extension RptText {
    // MARK: Against the pump

    static func pump(_ units: Double, _ isApproximate: Bool, _ l: RptLang) -> String {
        (isApproximate ? "≈" : "") + RptFmt.num(units, 1, l)
    }

    /// With U200 the pump shows half of the real units
    static func showsScreen(_ row: RptPumpRow) -> Bool { abs(row.screen - row.pump) > 0.1 }

    static func pumpScreen(_ row: RptPumpRow, _ l: RptLang) -> String {
        guard showsScreen(row) else { return "" }
        let value = RptFmt.num(row.screen, 1, l)
        return l.t("На екрана ѝ пише \(value)\u{00A0}U. ", "Auf ihrem Display steht \(value)\u{00A0}U. ", "Its screen shows \(value)\u{00A0}U. ")
    }

    static func pumpDifference(_ difference: Double, _ l: RptLang) -> String {
        let value = RptFmt.num(abs(difference), 1, l)
        if difference == 0 { return l.t("Отчет показва същото", "Der Bericht zeigt dasselbe", "The report shows the same") }
        return difference < 0
            ? l.t("Отчет е с \(value)\u{00A0}U по-малко", "Der Bericht liegt \(value)\u{00A0}U darunter", "The report is \(value)\u{00A0}U lower")
            : l.t("Отчет е с \(value)\u{00A0}U повече", "Der Bericht liegt \(value)\u{00A0}U darüber", "The report is \(value)\u{00A0}U higher")
    }

    static func pumpDays(_ c: RptPumpCompare, _ l: RptLang) -> String {
        let title = l.t("По помпата", "Laut Pumpe", "By the pump")
        if c.rows.count == c.days.count { return title }
        return title + ", \(c.rows.count) " + l.t("от", "von", "of") + " \(c.days.count) " + l.t("дни", "Tagen", "days")
    }

    static func pumpSameDays(_ c: RptPumpCompare, _ l: RptLang) -> String {
        let all = RptFmt.num(c.averageReport, 1, l)
        let value = RptFmt.num(abs(c.averageDifference), 1, l)
        let start = l.t("За същите дни Отчет е \(all)\u{00A0}U, ", "An diesen Tagen zeigt der Bericht \(all)\u{00A0}U, ", "On these days the report shows \(all)\u{00A0}U, ")
        if c.averageDifference == 0 { return start + l.t("същото", "dasselbe", "the same") }
        return start + (c.averageDifference < 0
            ? l.t("с \(value)\u{00A0}U по-малко", "\(value)\u{00A0}U weniger", "\(value)\u{00A0}U less")
            : l.t("с \(value)\u{00A0}U повече", "\(value)\u{00A0}U mehr", "\(value)\u{00A0}U more"))
    }

    static func manual(_ l: RptLang) -> String { l.t("Ръчни болуси", "Manuelle Boli", "Manual boluses") }
    static func automatic(_ l: RptLang) -> String { l.t("Автоматични (SMB)", "Automatisch (SMB)", "Automatic (SMB)") }
    static func bolusesAndSet(_ l: RptLang) -> String { l.t("Болуси и сет", "Boli und Katheter", "Boluses and set") }

    /// 0,5 and 0,75 but never 0,50
    static func factor(_ v: Double, _ l: RptLang) -> String {
        RptFmt.num(v, abs((v * 10).rounded() - v * 10) < 0.001 ? 1 : 2, l)
    }

    /// 135 + 42 = 177 g, calculated from the rounded values
    static func foodSum(_ a: RptAverage, _ l: RptLang) -> String {
        let c = a.carbs.rounded()
        let f = a.fpuGrams.rounded()
        return RptFmt.num(c, 0, l) + " + " + RptFmt.num(f, 0, l) + " = " + RptFmt.num(c + f, 0, l) + " g"
    }

    static func stopped(_ b: RptStopped, _ l: RptLang) -> String {
        let when = RptFmt.short(b.date, l) + ", " + RptFmt.time(b.date)
        let a = RptFmt.num(b.planned, 1, l)
        let c = RptFmt.num(b.given, 1, l)
        return when + ": " + l.t(
            "зададени \(a) U, подадени \(c) U", "eingestellt \(a) U, abgegeben \(c) U", "set \(a) U, delivered \(c) U"
        )
    }

    static func realMeaning(_ rows: [RptRealRow], _ l: RptLang) -> String {
        let far = rows.filter { $0.isFar }
        guard !far.isEmpty else {
            return l.t(
                "Реалното е близо до профила.", "Die tatsächlichen Werte liegen nahe am Profil.", "The real values are close to the profile."
            )
        }
        let parts = far.map { r -> String in
            let more = r.percent > 0
            if r.title == "ISF" || r.title == "CR" {
                return more
                    ? l.t("\(r.title) излиза по-висок от профила: iAPS дава по-малко инсулин.",
                          "\(r.title) liegt über dem Profil: iAPS gibt weniger Insulin.",
                          "\(r.title) is above the profile: iAPS gives less insulin.")
                    : l.t("\(r.title) излиза по-нисък от профила: iAPS дава повече инсулин.",
                          "\(r.title) liegt unter dem Profil: iAPS gibt mehr Insulin.",
                          "\(r.title) is below the profile: iAPS gives more insulin.")
            }
            return more
                ? l.t("iAPS дава повече базал, отколкото е в профила.", "iAPS gibt mehr Basal als im Profil steht.",
                      "iAPS gives more basal than the profile holds.")
                : l.t("iAPS дава по-малко базал, отколкото е в профила.", "iAPS gibt weniger Basal als im Profil steht.",
                      "iAPS gives less basal than the profile holds.")
        }
        return parts.joined(separator: " ") + " " + l.t("Покажи го на лекаря.", "Zeig es dem Arzt.", "Show it to your doctor.")
    }
}
